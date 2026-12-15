from uuid import UUID, uuid4
import asyncio
import hmac
import json
import os
import re
import secrets
from contextlib import asynccontextmanager, suppress
from pathlib import Path
from typing import Annotated, Literal

from fastapi import Depends, FastAPI, File, Form, HTTPException, Request, UploadFile
from fastapi.concurrency import run_in_threadpool
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import Response
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from fastapi.staticfiles import StaticFiles
from pydantic import StringConstraints, BaseModel, ConfigDict, Field

from . import ai
import ai_module

from . import demo_analysis as saved
from .files import MAX_BYTES, MAX_TEXT, extract, make_docx
from .storage import DEMO, KNOWLEDGE_KINDS, ROOT, connect, hash_password, initialize

DECISIONS = Literal["Не рассмотрен", "Пригласить", "Отказать", "Требует уточнения"]


def not_found():
    raise HTTPException(404, "Запись не найдена.")


def job_for(db, job_id, user):
    row = db.execute(
        "SELECT j.*,v.title,v.body,v.criteria,v.sources FROM jobs j JOIN job_versions v "
        "ON j.id=v.job_id AND j.version=v.version WHERE j.id=? AND j.owner=?", (job_id, user["id"])
    ).fetchone()
    return row or not_found()


def candidate_for(db, candidate_id, user):
    row = db.execute(
        "SELECT c.id,c.job_id,c.name,c.filename,c.version,c.decision,c.note,r.body,j.version AS job_version "
        "FROM candidates c JOIN jobs j ON j.id=c.job_id JOIN resume_versions r ON "
        "r.candidate_id=c.id AND r.version=c.version WHERE c.id=? AND j.owner=?", (candidate_id, user["id"])
    ).fetchone()
    return row or not_found()


def job_json(row):
    data = dict(row)
    for key in ("criteria", "sources"):
        data[key] = json.loads(data[key])
    return data


def result_json(row):
    data = dict(row)
    data["result"] = json.loads(data["result"]) if data["result"] else None
    return data


async def worker(wake):
    while True:
        wake.clear()
        with connect() as db:
            db.execute("BEGIN IMMEDIATE")
            task = db.execute(
                "SELECT a.id,a.candidate_id,a.job_version,v.criteria,v.body AS vacancy,r.body,c.job_id,"
                "c.name,j.owner,b.saved_id FROM analyses a JOIN candidates c ON c.id=a.candidate_id "
                "JOIN jobs j ON j.id=c.job_id LEFT JOIN hr_batch_items b ON b.analysis_id=a.id "
                "JOIN job_versions v ON v.job_id=c.job_id AND v.version=a.job_version "
                "JOIN resume_versions r ON r.candidate_id=c.id AND r.version=a.resume_version "
                "WHERE a.status='queued' ORDER BY a.id LIMIT 1"
            ).fetchone()
            if task:
                db.execute("UPDATE analyses SET status='running',updated=CURRENT_TIMESTAMP WHERE id=?", (task["id"],))
        if task is None:
            await wake.wait()
            continue
        try:
            if task["saved_id"] is not None:
                await asyncio.to_thread(publish_batch_analysis, task)
                continue
            score, result = await ai.analyze(json.loads(task["criteria"]), task["body"])
            with connect() as db:
                db.execute("UPDATE analyses SET status='done',score=?,result=?,updated=CURRENT_TIMESTAMP WHERE id=?",
                           (score, json.dumps(result, ensure_ascii=False), task["id"]))
        except Exception as exc:
            message = "Анализ прерван. Повторите попытку."
            if isinstance(exc, ai.AIError):
                message = str(exc)
            elif isinstance(exc, HTTPException) and isinstance(exc.detail, str):
                message = exc.detail
            with connect() as db:
                db.execute("UPDATE analyses SET status='error',error=?,updated=CURRENT_TIMESTAMP WHERE id=?", (message, task["id"]))


@asynccontextmanager
async def lifespan(app):
    initialize()
    app.state.wake = asyncio.Event()
    task = asyncio.create_task(worker(app.state.wake))
    try:
        yield
    finally:
        task.cancel()
        with suppress(asyncio.CancelledError):
            await task


app = FastAPI(title="ИИ-Рекрутер", version="0.1.0", lifespan=lifespan)
app.add_middleware(
    CORSMiddleware,
    allow_origins=[
        "http://localhost:53144",
        *(origin.strip().rstrip("/") for origin in os.getenv("RECRUITER_ALLOWED_ORIGINS", "").split(",")
          if origin.strip()),
    ],
    allow_methods=["GET", "POST", "PUT", "DELETE"],
    allow_headers=["Content-Type", "Authorization"],
)
bearer = HTTPBearer(auto_error=False)


def token_hash(token):
    import hashlib
    return hashlib.sha256(token.encode()).hexdigest()


def current_user(credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)]):
    if credentials:
        with connect() as db:
            row = db.execute(
                "SELECT u.id,u.login,u.role FROM sessions s JOIN users u ON u.id=s.user_id "
                "WHERE s.token=? AND s.expires>unixepoch()", (token_hash(credentials.credentials),)
            ).fetchone()
            if row:
                return dict(row)
    raise HTTPException(401, "Войдите в приложение.")


def hr(user: Annotated[dict, Depends(current_user)]):
    if user["role"] != "hr":
        raise HTTPException(403, "Действие доступно HR-специалисту.")
    return user


def admin(user: Annotated[dict, Depends(current_user)]):
    if user["role"] != "admin":
        raise HTTPException(403, "Действие доступно администратору.")
    return user


User = Annotated[dict, Depends(current_user)]
HR = Annotated[dict, Depends(hr)]
Admin = Annotated[dict, Depends(admin)]


class Input(BaseModel):
    model_config = ConfigDict(str_strip_whitespace=True, extra="forbid")


class Login(Input):
    login: str = Field(min_length=1, max_length=100)
    password: Annotated[str, StringConstraints(strip_whitespace=False, min_length=1, max_length=256)]


class Account(Login):
    role: Literal["hr", "admin"] = "hr"


class Body(Input):
    body: str = Field(min_length=1, max_length=MAX_TEXT)


class Draft(Body):
    title: str = Field(min_length=1, max_length=200)


class Source(Input):
    id: int
    version: int


class Job(Draft):
    criteria: list[ai.Criterion] = Field(max_length=50)
    sources: list[Source] = Field(default_factory=list, max_length=30)


class Resume(Body):
    name: str = Field(min_length=1, max_length=200)


class Decision(Input):
    decision: DECISIONS
    note: str = Field(default="", max_length=3000)


class Batch(Input):
    ids: list[int] = Field(min_length=1, max_length=20)
    consent: bool = False


class Entry(Draft):
    kind: Literal["Описание отдела", "Обязанности", "Условия работы"]


class Generation(Input):
    role: str = Field(min_length=1, max_length=200)
    level: str = Field(min_length=1, max_length=100)
    ids: list[int] = Field(min_length=1, max_length=30)
    extra: str = Field(default="", max_length=4000)


@app.get("/api/info")
def info():
    return {"demo": DEMO, "model": ai.MODEL, "version": app.version,
            "resume_external": ai_module.load_settings().mode == "live"}


@app.post("/api/login")
def login(payload: Login):
    with connect() as db:
        user = db.execute("SELECT * FROM users WHERE login=?", (payload.login,)).fetchone()
        stored = user["password"] if user else "0" * 32 + ":" + "0" * 128
        salt = stored.split(":")[0]
        if not hmac.compare_digest(hash_password(payload.password, salt), stored) or not user:
            raise HTTPException(401, "Проверьте логин и пароль.")
        token = secrets.token_urlsafe(32)
        db.execute("INSERT INTO sessions VALUES(?,?,unixepoch()+43200)", (token_hash(token), user["id"]))
        return {"token": token, "login": user["login"], "role": user["role"]}


@app.post("/api/logout")
def logout(user: User, credentials: Annotated[HTTPAuthorizationCredentials, Depends(bearer)]):
    with connect() as db:
        db.execute("DELETE FROM sessions WHERE token=?", (token_hash(credentials.credentials),))
    return {}


@app.get("/api/users")
def users(user: Admin):
    with connect() as db:
        return [dict(row) for row in db.execute("SELECT id,login,role FROM users ORDER BY login")]


@app.post("/api/users")
def create_user(payload: Account, user: Admin):
    with connect() as db:
        cursor = db.execute("INSERT OR IGNORE INTO users(login,password,role) VALUES(?,?,?)",
                            (payload.login, hash_password(payload.password), payload.role))
        if not cursor.rowcount:
            raise HTTPException(409, "Этот логин уже используется.")
        return {"id": cursor.lastrowid}


@app.delete("/api/users/{user_id}")
def remove_user(user_id: int, user: Admin):
    if user_id == user["id"]:
        raise HTTPException(409, "Удалить текущую учётную запись нельзя.")
    with connect() as db:
        if not db.execute("DELETE FROM users WHERE id=?", (user_id,)).rowcount:
            not_found()
    return {}


def material_body(entry: Entry):
    if ai.has_requirement_section(entry.title) or ai.has_requirement_section(entry.body):
        raise HTTPException(422, "Требования к кандидату добавляются в редакторе вакансии.")
    return entry.body


@app.get("/api/knowledge")
def knowledge(user: User):
    with connect() as db:
        rows = [dict(row) for row in db.execute("SELECT * FROM knowledge ORDER BY id")]
        return rows if user["role"] == "admin" else [row for row in rows if row["kind"] in KNOWLEDGE_KINDS]


@app.post("/api/knowledge")
def create_entry(payload: Entry, user: Admin):
    with connect() as db:
        cursor = db.execute("INSERT INTO knowledge(title,kind,body) VALUES(?,?,?)", (payload.title, payload.kind, material_body(payload)))
        return {"id": cursor.lastrowid}


@app.put("/api/knowledge/{entry_id}")
def update_entry(entry_id: int, payload: Entry, user: Admin):
    with connect() as db:
        cursor = db.execute("UPDATE knowledge SET title=?,kind=?,body=?,version=version+1 WHERE id=?",
                            (payload.title, payload.kind, material_body(payload), entry_id))
        if not cursor.rowcount:
            not_found()
    return {}


@app.delete("/api/knowledge/{entry_id}")
def delete_entry(entry_id: int, user: Admin):
    with connect() as db:
        if not db.execute("DELETE FROM knowledge WHERE id=?", (entry_id,)).rowcount:
            not_found()
    return {}


@app.post("/api/generate")
async def generate(payload: Generation, user: HR):
    with connect() as db:
        entries = []
        for entry_id in dict.fromkeys(payload.ids):
            row = db.execute("SELECT * FROM knowledge WHERE id=?", (entry_id,)).fetchone()
            if row is None or row["kind"] not in KNOWLEDGE_KINDS:
                not_found()
            entries.append(dict(row))
    try:
        return await ai.generate(payload.role, payload.level, entries, payload.extra)
    except ai.AIError as exc:
        raise HTTPException(502, str(exc)) from None


@app.post("/api/docx")
def docx(payload: Draft, user: HR):
    return Response(make_docx(payload.title, payload.body),
                    media_type="application/vnd.openxmlformats-officedocument.wordprocessingml.document")


@app.post("/api/suggest")
async def suggest(payload: Body, user: HR):
    try:
        return await ai.suggest(payload.body)
    except ai.AIError as exc:
        raise HTTPException(502, str(exc)) from None


def read_upload(upload):
    name = Path((upload.filename or "файл").replace("\\", "/")).name
    raw = upload.file.read(MAX_BYTES + 1)
    return name, raw, extract(name, raw)


@app.post("/api/extract")
def extract_job(user: HR, file: Annotated[UploadFile, File()]):
    try:
        name, _, body = read_upload(file)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from None
    return {"filename": name, "body": body}


@app.get("/api/jobs")
def jobs(user: HR):
    with connect() as db:
        return [job_json(row) for row in db.execute(
            "SELECT j.id,j.version,v.title,v.body,v.criteria,v.sources,"
            "(SELECT count(*) FROM candidates c WHERE c.job_id=j.id) AS count "
            "FROM jobs j JOIN job_versions v ON j.id=v.job_id AND j.version=v.version "
            "WHERE j.owner=? ORDER BY j.id DESC", (user["id"],)
        )]


def save_version(db, job_id, version, payload):
    db.execute("INSERT INTO job_versions VALUES(?,?,?,?,?,?)",
               (job_id, version, payload.title, payload.body,
                json.dumps([item.model_dump() for item in payload.criteria], ensure_ascii=False),
                json.dumps([item.model_dump() for item in payload.sources])))


@app.post("/api/jobs")
def create_job(payload: Job, user: HR):
    with connect() as db:
        cursor = db.execute("INSERT INTO jobs(owner) VALUES(?)", (user["id"],))
        save_version(db, cursor.lastrowid, 1, payload)
        return {"id": cursor.lastrowid}


@app.put("/api/jobs/{job_id}")
def update_job(job_id: int, payload: Job, user: HR):
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        previous = job_json(job_for(db, job_id, user))
        if any(previous[key] != value for key, value in payload.model_dump().items()):
            version = previous["version"] + 1
            save_version(db, job_id, version, payload)
            db.execute("UPDATE jobs SET version=? WHERE id=?", (version, job_id))
    return {}


@app.delete("/api/jobs/{job_id}")
def delete_job(job_id: int, user: HR):
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        job_for(db, job_id, user)
        db.execute(
            "DELETE FROM demo_analyses WHERE owner_id=? AND json_extract(result,'$.job_id')=?",
            (user["id"], job_id),
        )
        db.execute("DELETE FROM jobs WHERE id=?", (job_id,))
    return {}


@app.get("/api/jobs/{job_id}/candidates")
def candidates(job_id: int, user: HR):
    with connect() as db:
        job_for(db, job_id, user)
        return [dict(row) for row in db.execute(
            "SELECT c.id,c.name,c.filename,c.version,c.decision,c.note,a.score,a.error,a.model,"
            "CASE WHEN a.id IS NOT NULL THEN a.status WHEN EXISTS(SELECT 1 FROM analyses h WHERE h.candidate_id=c.id) "
            "THEN 'stale' ELSE 'new' END AS status, a.result "
            "FROM candidates c JOIN jobs j ON j.id=c.job_id LEFT JOIN analyses a ON a.candidate_id=c.id "
            "AND a.job_version=j.version AND a.resume_version=c.version WHERE j.id=? ORDER BY c.id DESC", (job_id,)
        )]


@app.post("/api/jobs/{job_id}/candidates")
def upload(job_id: int, user: HR, files: Annotated[list[UploadFile], File()]):
    if not 1 <= len(files) <= 20:
        raise HTTPException(422, "Загрузите от 1 до 20 резюме за раз.")
    with connect() as db:
        job_for(db, job_id, user)
    items = []
    for file in files:
        try:
            name, raw, body = read_upload(file)
        except ValueError as exc:
            items.append({"filename": file.filename, "error": str(exc)})
            continue
        with connect() as db:
            db.execute("BEGIN IMMEDIATE")
            job_for(db, job_id, user)
            cursor = db.execute("INSERT INTO candidates(job_id,name,filename,original) VALUES(?,?,?,?)",
                                (job_id, Path(name).stem[:200] or "Кандидат", name, raw))
            db.execute("INSERT INTO resume_versions VALUES(?,1,?)", (cursor.lastrowid, body))
            items.append({"filename": name, "id": cursor.lastrowid})
    return items


@app.get("/api/candidates/{candidate_id}")
def candidate(candidate_id: int, user: HR):
    with connect() as db:
        row = candidate_for(db, candidate_id, user)
        analyses = db.execute("SELECT * FROM analyses WHERE candidate_id=? ORDER BY id DESC", (candidate_id,))
        return {**dict(row), "history": [result_json(item) for item in analyses]}


@app.put("/api/candidates/{candidate_id}")
def update_candidate(candidate_id: int, payload: Resume, user: HR):
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        previous = candidate_for(db, candidate_id, user)
        version = previous["version"]
        if payload.body != previous["body"]:
            version += 1
            db.execute("INSERT INTO resume_versions VALUES(?,?,?)", (candidate_id, version, payload.body))
        db.execute("UPDATE candidates SET name=?,version=? WHERE id=?", (payload.name, version, candidate_id))
    return {}


@app.put("/api/candidates/{candidate_id}/decision")
def decide(candidate_id: int, payload: Decision, user: HR):
    with connect() as db:
        candidate_for(db, candidate_id, user)
        db.execute("UPDATE candidates SET decision=?,note=? WHERE id=?", (payload.decision, payload.note, candidate_id))
    return {}


@app.delete("/api/candidates/{candidate_id}")
def delete_candidate(candidate_id: int, user: HR):
    with connect() as db:
        candidate_for(db, candidate_id, user)
        db.execute("DELETE FROM candidates WHERE id=?", (candidate_id,))
    return {}


@app.post("/api/jobs/{job_id}/analyze")
async def enqueue(job_id: int, payload: Batch, user: HR, request: Request):
    if not DEMO and not payload.consent:
        raise HTTPException(422, "Подтвердите передачу текста внешнему ИИ.")
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        job = job_for(db, job_id, user)
        if not json.loads(job["criteria"]):
            raise HTTPException(422, "Добавьте и сохраните подтверждённые критерии вакансии.")
        for candidate_id in dict.fromkeys(payload.ids):
            row = candidate_for(db, candidate_id, user)
            if row["job_id"] != job_id:
                not_found()
            db.execute(
                "INSERT INTO analyses(candidate_id,job_version,resume_version,status,model,prompt_version) "
                "VALUES(?,?,?,'queued',?,?) ON CONFLICT(candidate_id,job_version,resume_version) "
                "DO UPDATE SET status='queued',error=NULL,model=excluded.model,prompt_version=excluded.prompt_version,"
                "updated=CURRENT_TIMESTAMP WHERE analyses.status='error'",
                (candidate_id, job["version"], row["version"], ai.MODEL, ai.TEMPLATE)
            )
    request.app.state.wake.set()
    return {}


@app.post("/api/hr/analyses", response_model=saved.SavedAnalysis, status_code=201)
def create_hr_analysis(payload: saved.AnalysisInput, user: HR):
    return saved.create_saved_analysis(payload, user["id"])


@app.post("/api/hr/job-criteria", response_model=list[ai.Criterion])
def suggest_hr_job_criteria(payload: Body, user: HR):
    try:
        suggestions = ai_module.suggest_criteria(payload.body)
    except ai_module.AIModuleError as exc:
        raise HTTPException(exc.http_status, exc.message) from None
    return [{key: item[key] for key in ("text", "required", "weight")} for item in suggestions]


class JobAnalysisInput(Input):
    consent: bool = False
    resume_text: str = Field(min_length=1, max_length=MAX_TEXT)
    candidate_name: str = Field(default="", max_length=120)


def resume_name(text):
    lines = [line.strip() for line in text.splitlines() if line.strip()][:8]
    label = re.compile(r"^(?:ф\.?\s*и\.?\s*о\.?|имя|name)\s*[:–—-]\s*", re.I)
    heading = re.compile(r"^(?:резюме|curriculum vitae|resume|cv)(?:\s|:|$)", re.I)
    named_lines = [label.sub("", line, count=1) for line in lines if label.match(line)]
    for line in named_lines + [line for line in lines[:3] if not heading.match(line)]:
        name = re.split(r"\s+[-–—]\s+", line, maxsplit=1)[0].strip()
        words = name.split()
        if len(name) <= 120 and 2 <= len(words) <= 3 and all(
            word[0].isupper() and all(char.isalpha() or char == "-" for char in word)
            for word in words
        ):
            return name
    return ""


def publish_batch_analysis(task):
    payload = saved.AnalysisInput(
        resume_text=task["body"],
        candidate_name=resume_name(task["body"]),
        vacancy_text=task["vacancy"],
        criteria=[{"id": f"c{i}", **criterion}
                  for i, criterion in enumerate(json.loads(task["criteria"]), 1)],
    )
    result = saved.prepare_saved_analysis(
        payload, job_id=task["job_id"], job_version=task["job_version"],
        analysis_id=UUID(task["saved_id"]),
    )
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        if not db.execute("SELECT 1 FROM analyses WHERE id=?", (task["id"],)).fetchone():
            return
        saved.insert_saved_analysis(db, result, task["owner"])
        db.execute(
            "UPDATE analyses SET status='done', score=?, result=?, updated=CURRENT_TIMESTAMP WHERE id=?",
            (result.score_percent, result.model_dump_json(), task["id"]),
        )
        db.execute("UPDATE candidates SET name=? WHERE id=?", (result.candidate_name, task["candidate_id"]))


def batch_snapshot(db, job_id, batch_id):
    return {
        "id": batch_id,
        "items": [dict(row) for row in db.execute(
            """
            SELECT b.position,b.filename,COALESCE(a.status,'invalid') AS status,
                   COALESCE(a.error,b.error) AS error,c.name AS candidate_name,a.score AS score_percent,
                   d.id AS analysis_id
            FROM hr_batch_items b
            LEFT JOIN analyses a ON a.id=b.analysis_id
            LEFT JOIN candidates c ON c.id=a.candidate_id
            LEFT JOIN demo_analyses d ON d.id=b.saved_id
            WHERE b.job_id=? AND b.batch_id=? ORDER BY b.position
            """,
            (job_id, batch_id),
        )],
    }


def stage_hr_batch(job_id, batch_id, user, files, drafts, consent):
    if ai_module.load_settings().mode == "live" and not consent:
        raise HTTPException(422, "Подтвердите передачу текста внешнему ИИ.")
    if not 1 <= len(files) <= 20:
        raise HTTPException(422, "Загрузите от 1 до 20 резюме за раз.")
    with connect() as db:
        job_for(db, job_id, user)
        existing = batch_snapshot(db, job_id, batch_id)
        if existing["items"]:
            return existing
    positions = {str(i) for i in range(len(files))}
    try:
        edits = json.loads(drafts)
        if not isinstance(edits, dict) or any(
            key not in positions or not isinstance(value, str)
            for key, value in edits.items()
        ):
            raise ValueError()
    except ValueError:
        raise HTTPException(422, "Не удалось прочитать правки резюме.") from None
    prepared = []
    for position, file in enumerate(files):
        try:
            filename, raw, body = read_upload(file)
            body = edits.get(str(position), body).strip()
            if not 1 <= len(body) <= MAX_TEXT:
                raise ValueError("Текст должен содержать от 1 до 30 000 символов.")
            prepared.append((filename, raw, body, None))
        except ValueError as exc:
            prepared.append((file.filename or "Файл", None, None, str(exc)))

    model = ai_module.load_settings().model
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        job = job_for(db, job_id, user)
        existing = batch_snapshot(db, job_id, batch_id)
        if existing["items"]:
            return existing
        if not json.loads(job["criteria"]):
            raise HTTPException(422, "Добавьте и сохраните подтверждённые критерии вакансии.")
        for position, (filename, raw, body, error) in enumerate(prepared):
            analysis_id = result_id = None
            if error is None:
                candidate_id = db.execute(
                    "INSERT INTO candidates(job_id,name,filename,original) VALUES(?,?,?,?)",
                    (job_id, filename, filename, raw),
                ).lastrowid
                db.execute("INSERT INTO resume_versions VALUES(?,1,?)", (candidate_id, body))
                analysis_id = db.execute(
                    "INSERT INTO analyses(candidate_id,job_version,resume_version,status,model,prompt_version) "
                    "VALUES(?,?,1,'queued',?,?)",
                    (candidate_id, job["version"], model, ai.TEMPLATE),
                ).lastrowid
                result_id = str(uuid4())
            db.execute("INSERT INTO hr_batch_items VALUES(?,?,?,?,?,?,?)",
                       (job_id, batch_id, position, filename, analysis_id, result_id, error))
        return batch_snapshot(db, job_id, batch_id)


@app.post("/api/hr/jobs/{job_id}/batches/{batch_id}")
async def submit_hr_batch(job_id: int, batch_id: UUID, user: HR, request: Request,
                          files: Annotated[list[UploadFile], File()],
                          drafts: Annotated[str, Form()] = "{}",
                          consent: Annotated[bool, Form()] = False):
    batch = await run_in_threadpool(stage_hr_batch, job_id, str(batch_id), user, files, drafts, consent)
    request.app.state.wake.set()
    return batch


@app.get("/api/hr/jobs/{job_id}/batch")
def latest_hr_batch(job_id: int, user: HR):
    with connect() as db:
        job_for(db, job_id, user)
        row = db.execute(
            "SELECT batch_id FROM hr_batch_items WHERE job_id=? ORDER BY rowid DESC LIMIT 1", (job_id,)
        ).fetchone()
        return batch_snapshot(db, job_id, row["batch_id"]) if row else None


@app.get("/api/hr/jobs/{job_id}/batches/{batch_id}")
def get_hr_batch(job_id: int, batch_id: UUID, user: HR):
    with connect() as db:
        job_for(db, job_id, user)
        batch = batch_snapshot(db, job_id, str(batch_id))
        return batch if batch["items"] else not_found()


@app.post("/api/hr/jobs/{job_id}/batches/{batch_id}/retry")
async def retry_hr_batch(job_id: int, batch_id: UUID, user: HR, request: Request,
                         consent: Annotated[bool, Form()] = False):
    if ai_module.load_settings().mode == "live" and not consent:
        raise HTTPException(422, "Подтвердите передачу текста внешнему ИИ.")
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        job_for(db, job_id, user)
        batch = batch_snapshot(db, job_id, str(batch_id))
        if not batch["items"]:
            not_found()
        db.execute(
            "UPDATE analyses SET status='queued',error=NULL,updated=CURRENT_TIMESTAMP WHERE status='error' "
            "AND id IN (SELECT analysis_id FROM hr_batch_items WHERE job_id=? AND batch_id=?)",
            (job_id, str(batch_id)),
        )
        batch = batch_snapshot(db, job_id, str(batch_id))
    request.app.state.wake.set()
    return batch


@app.post("/api/hr/jobs/{job_id}/analyses", response_model=saved.SavedAnalysis, status_code=201)
def analyze_hr_job(job_id: int, payload: JobAnalysisInput, user: HR):
    if ai_module.load_settings().mode == "live" and not payload.consent:
        raise HTTPException(422, "Подтвердите передачу текста внешнему ИИ.")
    with connect() as db:
        job = job_json(job_for(db, job_id, user))
    analysis = saved.AnalysisInput(
        resume_text=payload.resume_text,
        candidate_name=payload.candidate_name.strip() or resume_name(payload.resume_text),
        vacancy_text=job["body"],
        criteria=[{"id": f"c{index}", **criterion} for index, criterion in enumerate(job["criteria"], 1)],
    )
    result = saved.prepare_saved_analysis(analysis, job_id=job_id, job_version=job["version"])
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        job_for(db, job_id, user)
        saved.insert_saved_analysis(db, result, user["id"])
    return result


def hr_candidate_rows(db, job, owner_id, *, root=None):
    rows = db.execute(
        """
        WITH versions AS (
            SELECT a.id AS analysis_id,
                   COALESCE(a.candidate_root_id, a.id) AS candidate_id,
                   COALESCE(json_extract(a.result, '$.candidate_name'), '') AS candidate_name,
                   json_extract(a.result, '$.score_percent') AS score_percent,
                   json_array_length(a.result, '$.unconfirmed_required') AS missing_required,
                   CASE WHEN json_extract(a.result, '$.job_version') = ?
                        THEN 'ready' ELSE 'outdated' END AS status,
                   COALESCE(d.decision, 'Не рассмотрен') AS decision,
                   COALESCE(d.note, '') AS note,
                   a.rowid AS saved_order,
                   ROW_NUMBER() OVER (
                       PARTITION BY COALESCE(a.candidate_root_id, a.id) ORDER BY a.rowid DESC
                   ) AS revision
              FROM demo_analyses a
              LEFT JOIN hr_analysis_decisions d ON d.analysis_id = a.id
             WHERE a.owner_id = ? AND json_extract(a.result, '$.job_id') = ?
               AND (? IS NULL OR a.candidate_root_id = ? OR a.id = ?)
        )
        SELECT analysis_id,candidate_id,candidate_name,score_percent,missing_required,status,decision,note
          FROM versions WHERE ? IS NOT NULL OR revision = 1 ORDER BY saved_order DESC
        """,
        (job["version"], owner_id, job["id"], root, root, root, root),
    )
    return [dict(row) for row in rows]


def hr_candidate_root(db, job_id, owner_id, analysis_id):
    row = db.execute(
        "SELECT COALESCE(candidate_root_id,id) FROM demo_analyses "
        "WHERE id=? AND owner_id=? AND json_extract(result, '$.job_id')=?",
        (str(analysis_id), owner_id, job_id),
    ).fetchone()
    return row[0] if row else not_found()


def require_current_analysis(versions, analysis_id):
    if not versions or versions[0]["analysis_id"] != str(analysis_id):
        raise HTTPException(409, "У кандидата уже есть новый анализ. Откройте список кандидатов заново.")


@app.get("/api/hr/jobs/{job_id}/candidates")
def hr_job_candidates(job_id: int, user: HR):
    with connect() as db:
        return hr_candidate_rows(db, job_for(db, job_id, user), user["id"])


@app.delete("/api/hr/jobs/{job_id}/candidates/{analysis_id}")
def delete_hr_candidate(job_id: int, analysis_id: UUID, user: HR):
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        job_for(db, job_id, user)
        root = hr_candidate_root(db, job_id, user["id"], analysis_id)
        db.execute(
            "DELETE FROM candidates WHERE job_id=? AND id IN ("
            "SELECT a.candidate_id FROM analyses a JOIN hr_batch_items b ON b.analysis_id=a.id "
            "WHERE b.job_id=? AND b.saved_id=?)",
            (job_id, job_id, root),
        )
        db.execute(
            "DELETE FROM demo_analyses WHERE owner_id=? AND json_extract(result,'$.job_id')=? "
            "AND (id=? OR candidate_root_id=?)",
            (user["id"], job_id, root, root),
        )
    return {}


@app.get("/api/hr/jobs/{job_id}/candidates/{analysis_id}/history")
def hr_candidate_history(job_id: int, analysis_id: UUID, user: HR):
    with connect() as db:
        job = job_for(db, job_id, user)
        root = hr_candidate_root(db, job_id, user["id"], analysis_id)
        return hr_candidate_rows(db, job, user["id"], root=root)


@app.post("/api/hr/jobs/{job_id}/candidates/{analysis_id}/reanalyze")
def reanalyze_hr_candidate(job_id: int, analysis_id: UUID, user: HR,
                           resume: Annotated[UploadFile, File()],
                           consent: Annotated[bool, Form()] = False):
    owner_id = user["id"]
    if ai_module.load_settings().mode == "live" and not consent:
        raise HTTPException(422, "Подтвердите передачу текста внешнему ИИ.")
    with connect() as db:
        job = job_json(job_for(db, job_id, user))
        root = hr_candidate_root(db, job_id, owner_id, analysis_id)
        versions = hr_candidate_rows(db, job, owner_id, root=root)
        require_current_analysis(versions, analysis_id)
    try:
        _, _, body = read_upload(resume)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from None
    payload = saved.AnalysisInput(
        resume_text=body,
        candidate_name=versions[0]["candidate_name"],
        vacancy_text=job["body"],
        criteria=[{"id": f"c{i}", **criterion}
                  for i, criterion in enumerate(job["criteria"], 1)],
    )
    result = saved.prepare_saved_analysis(payload, job_id=job_id, job_version=job["version"])
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        current_job = job_for(db, job_id, user)
        require_current_analysis(hr_candidate_rows(db, current_job, owner_id, root=root), analysis_id)
        saved.insert_saved_analysis(db, result, owner_id, candidate_root_id=root)
        current = hr_candidate_rows(db, current_job, owner_id, root=root)[0]
    return {"candidate": current, "result": result}


@app.put("/api/hr/jobs/{job_id}/candidates/{analysis_id}/decision")
def save_hr_analysis_decision(job_id: int, analysis_id: UUID, payload: Decision, user: HR):
    with connect() as db:
        db.execute("BEGIN IMMEDIATE")
        job = job_for(db, job_id, user)
        root = hr_candidate_root(db, job_id, user["id"], analysis_id)
        require_current_analysis(hr_candidate_rows(db, job, user["id"], root=root), analysis_id)
        db.execute(
            """
            INSERT INTO hr_analysis_decisions (analysis_id, decision, note)
            VALUES (?, ?, ?)
            ON CONFLICT(analysis_id) DO UPDATE SET decision=excluded.decision, note=excluded.note
            """,
            (str(analysis_id), payload.decision, payload.note),
        )
    return payload


@app.get("/api/hr/analyses", response_model=list[saved.AnalysisHistoryItem])
def hr_history(user: HR):
    return saved.analysis_history_for(user["id"])


@app.delete("/api/hr/analyses", status_code=204)
def clear_hr_history(user: HR):
    saved.clear_analysis_history_for(user["id"])


@app.post("/api/hr/analyses/resume-text")
def extract_hr_resume(user: HR, file: UploadFile = File(...)):
    return saved.extract_resume_text(file)


@app.get("/api/hr/analyses/{analysis_id}", response_model=saved.SavedAnalysis)
def get_hr_analysis(analysis_id: UUID, user: HR):
    return saved.get_analysis_for(analysis_id, user["id"])


if DEMO and os.getenv("RECRUITER_PUBLIC_DEMO", "1") == "1":
    app.include_router(saved.router)

web = Path(os.getenv("RECRUITER_WEB", ROOT / "client" / "build" / "web"))
if (web / "index.html").is_file():
    app.mount("/", StaticFiles(directory=web, html=True), name="web")
