import hashlib
import json
import os
import secrets
import sqlite3
from contextlib import contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DB = Path(os.getenv("RECRUITER_DB", ROOT / "data" / "recruiter.sqlite3"))
DEMO = os.getenv("RECRUITER_DEMO", "1") == "1"

SCHEMA = """
CREATE TABLE IF NOT EXISTS users (
    id INTEGER PRIMARY KEY, login TEXT UNIQUE NOT NULL, password TEXT NOT NULL,
    role TEXT NOT NULL CHECK(role IN ('hr','admin'))
);
CREATE TABLE IF NOT EXISTS sessions (
    token TEXT PRIMARY KEY, user_id INTEGER NOT NULL REFERENCES users ON DELETE CASCADE,
    expires INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS knowledge (
    id INTEGER PRIMARY KEY, title TEXT NOT NULL, kind TEXT NOT NULL,
    body TEXT NOT NULL, version INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE IF NOT EXISTS jobs (
    id INTEGER PRIMARY KEY, owner INTEGER NOT NULL REFERENCES users ON DELETE CASCADE,
    version INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE IF NOT EXISTS job_versions (
    job_id INTEGER NOT NULL REFERENCES jobs ON DELETE CASCADE, version INTEGER NOT NULL,
    title TEXT NOT NULL, body TEXT NOT NULL, criteria TEXT NOT NULL,
    sources TEXT NOT NULL, PRIMARY KEY(job_id,version)
);
CREATE TABLE IF NOT EXISTS candidates (
    id INTEGER PRIMARY KEY, job_id INTEGER NOT NULL REFERENCES jobs ON DELETE CASCADE,
    name TEXT NOT NULL, filename TEXT NOT NULL, original BLOB NOT NULL,
    version INTEGER NOT NULL DEFAULT 1,
    decision TEXT NOT NULL DEFAULT 'Не рассмотрен', note TEXT NOT NULL DEFAULT ''
);
CREATE TABLE IF NOT EXISTS resume_versions (
    candidate_id INTEGER NOT NULL REFERENCES candidates ON DELETE CASCADE,
    version INTEGER NOT NULL, body TEXT NOT NULL, PRIMARY KEY(candidate_id,version)
);
CREATE TABLE IF NOT EXISTS analyses (
    id INTEGER PRIMARY KEY, candidate_id INTEGER NOT NULL REFERENCES candidates ON DELETE CASCADE,
    job_version INTEGER NOT NULL, resume_version INTEGER NOT NULL,
    status TEXT NOT NULL, score REAL, result TEXT, error TEXT, model TEXT,
    prompt_version TEXT, updated TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE(candidate_id,job_version,resume_version)
);
CREATE TABLE IF NOT EXISTS demo_analyses (
    id TEXT PRIMARY KEY NOT NULL,
    result TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS hr_analysis_decisions (
    analysis_id TEXT PRIMARY KEY NOT NULL REFERENCES demo_analyses(id) ON DELETE CASCADE,
    decision TEXT NOT NULL,
    note TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS hr_batch_items (
    job_id INTEGER NOT NULL REFERENCES jobs ON DELETE CASCADE,
    batch_id TEXT NOT NULL,
    position INTEGER NOT NULL,
    filename TEXT NOT NULL,
    analysis_id INTEGER UNIQUE REFERENCES analyses ON DELETE CASCADE,
    saved_id TEXT UNIQUE,
    error TEXT,
    PRIMARY KEY(job_id,batch_id,position)
);
"""

KNOWLEDGE_KINDS = ("Описание отдела", "Обязанности", "Условия работы")

SEED = [
    ('Backend-разработчик', 'Обязанности', 'Проектировать и развивать серверную часть клиентских сервисов: заявки, статусы и уведомления. Описывать контракты REST API, согласовывать изменения с frontend-командой и проверять обратную совместимость. Проектировать таблицы, готовить миграции и разбирать медленные запросы. Покрывать бизнес-сценарии тестами, участвовать в ревью и расследовать сбои по журналам.'),
    ('Frontend-разработчик', 'Обязанности', 'Развивать интерфейс личного кабинета и панели сотрудников. Собирать доступные формы, обрабатывать ожидание ответа, пустые состояния и ошибки сервера. Согласовывать контракты API, проверять сценарии на разных размерах экрана и поддерживать общие компоненты. Покрывать ключевые пользовательские действия тестами и исправлять проблемы, найденные в эксплуатации.'),
    ('Инженер по тестированию', 'Обязанности', 'Составлять сценарии для вакансий, пользовательских прав, загрузки документов и обработки ошибок. Проверять веб-интерфейс и API на тестовых данных. Фиксировать шаги, ожидаемый и фактический результат, приоритет и окружение. Поддерживать регрессионный набор и проверять исправления перед выпуском.'),
    ('Портал заказов', 'Описание отдела', 'Команда портала заказов развивает внутреннюю систему для операторов. В ней сотрудники принимают заявки клиентов, уточняют состав заказа, меняют статус и сверяют историю действий. В команде работают аналитик, разработчики и инженер по тестированию. Изменения проходят ревью и проверяются на учебных заказах перед выпуском.'),
    ('Контроль качества', 'Обязанности', 'Вести список рисков релиза и согласовывать критерии приёмки с аналитиком и разработчиками. Проверять новую функциональность, регрессию и обработку отказов. Готовить сводку дефектов и подтверждать исправления на конкретной версии приложения.'),
    ('Аналитик данных', 'Обязанности', 'Собирать требования к отчётам, согласовывать определения показателей и проверять историю расчётов. Строить выборки по событиям, находить расхождения и объяснять их продуктовой команде. Поддерживать витрины и панели, документировать источники и ограничения данных.'),
    ('DevOps-инженер', 'Обязанности', 'Поддерживать процессы сборки и доставки веб-сервисов. Настраивать окружения, управлять конфигурациями и контролировать доступ к ним. Развивать мониторинг и оповещения, проверять резервное копирование и готовить воспроизводимые инструкции по восстановлению и откату.'),
    ('Системный аналитик', 'Обязанности', 'Разбирать пользовательские сценарии с владельцем продукта. Описывать потоки данных, состояния, правила доступа и ответы на ошибки. Согласовывать API и критерии приёмки между разработкой и тестированием. Поддерживать требования и схемы в актуальном состоянии после изменений.'),
    ('Мобильный разработчик', 'Обязанности', 'Развивать мобильный клиент личного кабинета. Реализовывать вход, список заявок и подробности заказа, обрабатывать нестабильную сеть и временные ошибки. Интегрировать API, поддерживать адаптивную вёрстку и проверять сборки Android и iOS перед передачей на тестирование.'),
    ('Панель продуктовой аналитики', 'Описание отдела', 'Команда продуктовой аналитики отвечает за сбор и качество событий личного кабинета и цифровых каналов. Она помогает продуктовым командам понимать, где пользователи передают заявки, встречают ошибки и прекращают сценарий. Основные результаты работы — согласованные метрики, воспроизводимые выборки и панели с понятными оговорками по данным.'),
    ('Личный кабинет клиента', 'Описание отдела', 'Команда личного кабинета сопровождает клиентский путь от входа до завершения заявки. Пользователи создают обращения, следят за статусом и получают уведомления. Команда развивает веб-интерфейс, мобильный клиент и серверное API. Приоритеты — понятные состояния, стабильность интеграций и доступность ключевых сценариев.'),
    ('Платформа развёртывания', 'Описание отдела', 'Платформенная команда поддерживает инфраструктуру, на которой работают веб-продукты компании. Она отвечает за сборки, тестовые среды, развёртывание, наблюдаемость и восстановление после сбоев. Вместе с продуктовыми командами она планирует выпуски и стандартизирует повторяемые операции.'),
    ('Проектирование API', 'Обязанности', 'Зафиксировать назначение эндпоинтов, схемы запросов и ответов, правила доступа и коды ошибок. Подготовить примеры типовых и пограничных сценариев. Согласовать изменения с клиентской командой и обновить описание API при выпуске.'),
    ('Автоматизация регрессии', 'Обязанности', 'Подготовить вымышленные контрольные данные и создать воспроизводимые проверки приоритетных сценариев. Запускать набор перед выпуском, анализировать нестабильные тесты и отдельно сообщать о дефектах продукта. Сохранять результаты проверок вместе с версией сборки.'),
    ('Анализ качества данных', 'Обязанности', 'Проверять полноту, уникальность и согласованность событий и витрин. Для каждого отклонения указывать затронутые поля, период и влияние на отчёты. Согласовывать исправления с владельцами источников и перепроверять данные после обновления.'),
    ('Поддержка выпуска', 'Обязанности', 'Проверять готовность сборки, настройки окружений и инструкции запуска. Координировать пробный запуск, сопоставлять журналы и показатели сервиса до и после обновления. Зафиксировать способ отката и проверить восстановление на отдельной копии данных.'),
    ('Удалённый формат', 'Условия работы', 'Полная занятость, пятидневная рабочая неделя. Работа удалённо. В начале недели команда согласует приоритеты, а большую часть обсуждений ведёт письменно. Рабочее оборудование предоставляется, условия по зарплате обсуждаются на интервью.'),
    ('Гибридный формат', 'Условия работы', 'Полная занятость, график 5/2. Часть дней команда встречается в офисе для планирования и совместных обсуждений, остальные дни можно работать удалённо. Конкретный график согласуется при выходе, зарплата обсуждается по итогам интервью.'),
    ('Адаптация в команде', 'Условия работы', 'На период адаптации назначается наставник. Первые задачи выполняются в тестовой среде с ревью. Команда предоставляет доступы, знакомит с проектом и проводит короткие встречи для обсуждения вопросов и обратной связи.'),
]

@contextmanager
def connect():
    DB.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(DB, timeout=5)
    connection.row_factory = sqlite3.Row
    connection.execute("PRAGMA foreign_keys=ON")
    try:
        with connection:
            yield connection
    finally:
        connection.close()


def hash_password(password, salt=None):
    salt = salt or secrets.token_hex(16)
    digest = hashlib.scrypt(password.encode(), salt=bytes.fromhex(salt), n=16384, r=8, p=1)
    return f"{salt}:{digest.hex()}"


def seed_demo_vacancies(db):
    owner = db.execute("SELECT id FROM users WHERE login='hr'").fetchone()["id"]
    catalog = {(row["title"], row["kind"]): {"id": row["id"], "version": row["version"]}
               for row in db.execute("SELECT id,title,kind,version FROM knowledge")}
    vacancies = json.loads(Path(__file__).with_name("demo_vacancies.json").read_text(encoding="utf-8"))
    for vacancy in vacancies:
        sources = [catalog[tuple(material)] for material in vacancy["source_materials"]]
        job_id = db.execute("INSERT INTO jobs(owner) VALUES(?)", (owner,)).lastrowid
        db.execute(
            "INSERT INTO job_versions(job_id,version,title,body,criteria,sources) VALUES(?,1,?,?,?,?)",
            (job_id, vacancy["title"], vacancy["body"],
             json.dumps(vacancy["criteria"], ensure_ascii=False), json.dumps(sources)),
        )


def initialize():
    with connect() as db:
        db.execute("PRAGMA journal_mode=WAL")
        db.executescript(SCHEMA)
        db.execute("BEGIN IMMEDIATE")
        if not any(column["name"] == "owner_id" for column in db.execute("PRAGMA table_info(demo_analyses)")):
            db.execute("ALTER TABLE demo_analyses ADD COLUMN owner_id INTEGER REFERENCES users(id) ON DELETE CASCADE")
        if not any(column["name"] == "candidate_root_id" for column in db.execute("PRAGMA table_info(demo_analyses)")):
            db.execute("ALTER TABLE demo_analyses ADD COLUMN candidate_root_id TEXT REFERENCES demo_analyses(id) ON DELETE CASCADE")
        db.execute(
            "UPDATE knowledge SET kind=CASE WHEN kind='Проект' THEN 'Описание отдела' ELSE 'Обязанности' END, "
            "version=version+1 WHERE kind IN ('Роль','Задача','Проект')"
        )
        db.execute("CREATE INDEX IF NOT EXISTS demo_analyses_owner ON demo_analyses(owner_id)")
        db.execute("CREATE INDEX IF NOT EXISTS demo_analyses_candidate ON demo_analyses(candidate_root_id)")
        db.execute("UPDATE analyses SET status='error',error='Сервер перезапустился. Повторите анализ.' WHERE status IN ('queued','running')")
        db.execute("DELETE FROM sessions WHERE expires <= unixepoch()")
        if not db.execute("SELECT 1 FROM users LIMIT 1").fetchone():
            if DEMO:
                for login, password, role in [
                    ("hr", "RecruiterDemo2026!", "hr"), ("admin", "RecruiterAdmin2026!", "admin")
                ]:
                    db.execute("INSERT INTO users(login,password,role) VALUES(?,?,?)", (login, hash_password(password), role))
                db.executemany("INSERT INTO knowledge(title,kind,body) VALUES(?,?,?)", SEED)
                seed_demo_vacancies(db)
            else:
                password = os.getenv("RECRUITER_ADMIN_PASSWORD", "")
                if len(password) < 12:
                    raise RuntimeError("Укажите RECRUITER_ADMIN_PASSWORD длиной от 12 символов.")
                db.execute("INSERT INTO users(login,password,role) VALUES('admin',?,'admin')", (hash_password(password),))
