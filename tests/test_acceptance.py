import asyncio
import json
import os
import tempfile
import time
import unittest
from pathlib import Path
from threading import Event
from unittest.mock import patch
from uuid import uuid4

from fastapi import HTTPException
from fastapi.testclient import TestClient

from server import ai, storage
from server import demo_analysis as saved
from server.backup import backup
from server.main import app
from tests.control_data import JOBS, build


def login(client, username, password):
    response = client.post("/api/login", json={"login": username, "password": password})
    return {"Authorization": "Bearer " + response.json()["token"]}


class Acceptance(unittest.TestCase):
    def test_hr_candidate_reanalysis_keeps_previous_review(self):
        with tempfile.TemporaryDirectory() as temporary, patch.object(
            storage, "DB", Path(temporary) / "revisions.sqlite3"
        ), TestClient(app) as client:
            hr = login(client, "hr", "RecruiterDemo2026!")
            job = client.post("/api/jobs", headers=hr, json={
                "title": "Python", "body": "Python",
                "criteria": [{"text": "Python", "weight": 2, "required": True}],
            }).json()["id"]
            root = f"/api/hr/jobs/{job}"
            first = client.post(root + "/analyses", headers=hr, json={
                "candidate_name": "Анна Орлова", "resume_text": "Работаю с SQL.",
            }).json()
            candidate = root + f"/candidates/{first['analysis_id']}"
            decision = {"decision": "Пригласить", "note": "Спросить про Docker"}
            self.assertEqual(client.put(candidate + "/decision", headers=hr, json=decision).status_code, 200)

            broken = client.post(candidate + "/reanalyze", headers=hr,
                                 files={"resume": ("broken.pdf", b"Not a PDF.")})
            self.assertEqual(broken.status_code, 422)
            self.assertEqual(client.get(root + "/candidates", headers=hr).json()[0]["decision"],
                             "Пригласить")

            resume = {"resume": ("new.txt", "Пишу на Python.".encode())}
            response = client.post(candidate + "/reanalyze", headers=hr, files=resume)
            self.assertEqual(response.status_code, 200, response.text)
            revision = response.json()
            current = revision["candidate"]
            self.assertEqual(client.get(root + "/candidates", headers=hr).json(), [current])
            self.assertEqual(current["candidate_name"], "Анна Орлова")
            self.assertEqual(current["candidate_id"], first["analysis_id"])
            self.assertNotEqual(current["score_percent"], first["score_percent"])
            self.assertEqual((current["decision"], current["note"]), ("Не рассмотрен", ""))
            history = client.get(candidate + "/history", headers=hr).json()
            self.assertEqual(history[0], current)
            self.assertEqual(history[1]["note"], decision["note"])
            self.assertEqual(history[1]["decision"], decision["decision"])
            self.assertEqual(history[1]["score_percent"], first["score_percent"])
            previous = client.get("/api/hr/analyses/" + first["analysis_id"], headers=hr).json()
            self.assertEqual(previous["resume_text"], "Работаю с SQL.")
            self.assertEqual(client.post(candidate + "/reanalyze", headers=hr, files=resume).status_code, 409)
            self.assertEqual(client.put(candidate + "/decision", headers=hr, json=decision).status_code, 409)

    def test_hr_batch_uses_background_queue_and_saved_results(self):
        started = Event()
        release = Event()
        fail_once = True
        prepare = saved.prepare_saved_analysis

        def delayed_analysis(payload, **kwargs):
            nonlocal fail_once
            if payload.candidate_name == "Анна Орлова":
                started.set()
                if not release.wait(5):
                    raise TimeoutError("Test did not release queue")
            elif fail_once:
                fail_once = False
                raise HTTPException(502, "Временная ошибка ИИ.")
            return prepare(payload, **kwargs)

        with (
            tempfile.TemporaryDirectory() as temporary,
            patch.object(storage, "DB", Path(temporary) / "batch.sqlite3"),
            patch.object(saved, "prepare_saved_analysis", side_effect=delayed_analysis),
        ):
            with TestClient(app) as client:
                hr = login(client, "hr", "RecruiterDemo2026!")
                job = client.post("/api/jobs", headers=hr, json={
                    "title": "Python", "body": "Python",
                    "criteria": [{"text": "Python", "weight": 2, "required": True}],
                }).json()["id"]
                root = f"/api/hr/jobs/{job}"
                route = f"{root}/batches/{uuid4()}"
                files = [
                    ("files", ("first.txt", b"Original text.")),
                    ("files", ("broken.pdf", b"Not a PDF.")),
                    ("files", ("anonymous.txt", b"Worked with Python.")),
                ]
                data = {"drafts": json.dumps({"0": "Анна Орлова — разработчик\nПишу на Python."})}

                def wait_for_statuses(expected):
                    deadline = time.monotonic() + 8
                    while True:
                        batch = client.get(route, headers=hr).json()
                        statuses = [item["status"] for item in batch["items"]]
                        if statuses == expected:
                            return batch
                        self.assertLess(time.monotonic(), deadline, batch)
                        time.sleep(.025)

                try:
                    response = client.post(route, headers=hr, files=files, data=data)
                    self.assertEqual(response.status_code, 200, response.text)
                    self.assertEqual(
                        [item["status"] for item in response.json()["items"]],
                        ["queued", "invalid", "queued"],
                    )
                    self.assertTrue(started.wait(5))
                    active = wait_for_statuses(["running", "invalid", "queued"])
                    self.assertEqual(client.get(root + "/batch", headers=hr).json(), active)
                    self.assertEqual(client.post(route, headers=hr, files=files, data=data).json(), active)
                finally:
                    release.set()

                wait_for_statuses(["done", "invalid", "error"])
                self.assertEqual(client.post(route + "/retry", headers=hr).status_code, 200)
                batch = wait_for_statuses(["done", "invalid", "done"])
                rows = client.get(root + "/candidates", headers=hr).json()
                self.assertEqual(len(rows), 2)
                self.assertEqual({row["candidate_name"] for row in rows},
                                 {"Анна Орлова", "Неизвестный кандидат 1"})
                key = batch["items"][0]["analysis_id"]
                result = client.get(f"/api/hr/analyses/{key}", headers=hr).json()
                self.assertIn("Пишу на Python.", result["resume_text"])
                self.assertEqual(len(client.get("/api/hr/analyses", headers=hr).json()), 2)
                self.assertEqual(client.delete("/api/hr/analyses", headers=hr).status_code, 204)
                cleared = client.get(route, headers=hr).json()
                self.assertEqual(cleared["items"][0]["status"], "done")
                self.assertIsNone(cleared["items"][0]["analysis_id"])

    def test_demo(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            database = root / "work.sqlite3"
            fixtures = root / "fixtures"
            manifest = build(fixtures)
            with patch.object(storage, "DB", database):
                with TestClient(app) as client:
                    self.assertEqual(client.get("/api/jobs").status_code, 401)
                    hr = login(client, "hr", "RecruiterDemo2026!")
                    admin = login(client, "admin", "RecruiterAdmin2026!")
                    self.assertEqual(client.get("/api/users", headers=hr).status_code, 403)
                    self.assertEqual(client.post("/api/users", headers=admin, json={
                        "login": "other", "password": "OtherDemoPass2026!", "role": "hr",
                    }).status_code, 200)
                    other = login(client, "other", "OtherDemoPass2026!")
                    entries = client.get("/api/knowledge", headers=hr).json()
                    self.assertEqual(len(entries), len(storage.SEED))
                    demo_jobs = client.get("/api/jobs", headers=hr).json()
                    self.assertEqual(len(demo_jobs), 7)
                    self.assertTrue(all(job["criteria"] and job["sources"] for job in demo_jobs))
                    self.assertEqual(client.get("/api/jobs", headers=other).json(), [])
                    self.assertEqual(client.put("/api/knowledge/1", headers=hr, json={}).status_code, 403)
                    response = client.put("/api/knowledge/1", headers=admin, json={
                        "title": entries[0]["title"], "kind": entries[0]["kind"], "body": entries[0]["body"],
                    })
                    self.assertEqual(response.status_code, 200)
                    draft = client.post("/api/generate", headers=hr, json={
                        "role": "Разработчик", "level": "Junior", "ids": [1],
                    }).json()
                    self.assertEqual(draft["sources"], [{"id": 1, "version": 2}])
                    self.assertIn("[Укажите зарплату", draft["body"])
                    self.assertNotIn("Обязательные требования", draft["body"])
                    self.assertEqual(client.post("/api/knowledge", headers=admin, json={
                        "title": "Проверка", "kind": "Обязанности",
                        "body": "Обязательные требования:\nPython",
                    }).status_code, 422)
                    export = client.post("/api/docx", headers=hr, json={
                        "title": draft["title"], "body": draft["body"],
                    })
                    self.assertTrue(export.content.startswith(b"PK"))
                    for vacancy, terms in JOBS.items():
                        matches = [row for row in manifest if row[0] == vacancy]
                        job = {
                            "title": vacancy, "body": "\n".join(terms), "criteria": [],
                            "sources": draft["sources"],
                        }
                        job_id = client.post("/api/jobs", json=job, headers=hr).json()["id"]
                        route = f"/api/jobs/{job_id}"
                        self.assertEqual(client.get(route + "/candidates", headers=other).status_code, 404)
                        for sample in [name for _, name, _, _, _ in matches][:3]:
                            imported = client.post("/api/extract", headers=hr,
                                                   files={"file": (sample, (fixtures / sample).read_bytes())})
                            self.assertEqual(imported.status_code, 200)
                        uploads = client.post(route + "/candidates", headers=hr, files=[
                            ("files", (name, (fixtures / name).read_bytes()))
                            for name in [item[1] for item in matches] + ["broken.pdf", "no-text.pdf", "oversize.txt"]
                        ]).json()
                        self.assertEqual(sum("error" in row for row in uploads), 3)
                        ids = [row["id"] for row in uploads if "id" in row]
                        self.assertEqual(client.get(f"/api/candidates/{ids[0]}", headers=other).status_code, 404)
                        payload = {"ids": ids}
                        self.assertEqual(client.post(route + "/analyze", headers=hr, json=payload).status_code, 422)
                        job["criteria"] = client.post("/api/suggest", headers=hr, json={"body": job["body"]}).json()
                        job["criteria"][1].update(weight=1, required=False)
                        self.assertEqual(client.put(route, headers=hr, json=job).status_code, 200)
                        candidate_path = f"/api/candidates/{ids[0]}"
                        decision = {"decision": "Требует уточнения", "note": "Проверить проект"}
                        self.assertEqual(client.put(candidate_path + "/decision", headers=hr, json=decision).status_code, 200)
                        for _ in range(2):
                            self.assertEqual(client.post(route + "/analyze", headers=hr, json=payload).status_code, 200)
                        deadline = time.monotonic() + 10
                        while True:
                            rows = client.get(route + "/candidates", headers=hr).json()
                            if all(row["status"] == "done" for row in rows):
                                break
                            self.assertLess(time.monotonic(), deadline, rows)
                            time.sleep(.03)
                        expected = {name: score for _, name, _, _, score in matches}
                        self.assertEqual({r["filename"]: round(r["score"]) for r in rows}, expected)
                        record = client.get(candidate_path, headers=hr).json()
                        self.assertEqual(record["decision"], decision["decision"])
                        self.assertEqual(len(record["history"]), 1)
                        self.assertEqual(client.put(candidate_path, headers=hr, json={
                            "name": record["name"], "body": record["body"] + "\nEdited",
                        }).status_code, 200)
                        job["body"] += "\nEdited"
                        client.put(route, headers=hr, json=job)
                        self.assertTrue(all(row["status"] == "stale" for row in client.get(route + "/candidates", headers=hr).json()))
                with patch("server.backup.DB", database):
                    snapshot = backup(root / "backups")
                with patch.object(storage, "DB", snapshot):
                    with TestClient(app) as client:
                        self.assertEqual(len(client.get("/api/jobs", headers=hr).json()), len(demo_jobs) + 2)
                        self.assertEqual(client.delete(candidate_path, headers=hr).status_code, 200)
                        self.assertEqual(client.get(candidate_path, headers=hr).status_code, 404)

    def test_weighting_and_evidence(self):
        criteria = [{"text": text, "weight": weight, "required": weight == 2}
                    for text, weight in zip(["Python", "SQL", "Docker"], [2, 2, 1])]
        response = {
            "criteria": [
                {"id": 1, "status": "подтверждено", "reason": "Разработка", "quote": "Python API"},
                {"id": 2, "status": "частично подтверждено", "reason": "Только курс", "quote": "курс SQL"},
                {"id": 3, "status": "не подтверждено", "reason": "Нет подтверждения", "quote": ""},
            ], "matches": [], "gaps": [], "questions": [], "summary": "Результат по резюме.",
        }
        resume = "Email: fictional@example.org\nPython API, курс SQL"
        with patch.object(ai, "DEMO", False), patch.object(ai, "ask", return_value=response) as provider:
            score, _ = asyncio.run(ai.analyze(criteria, resume))
            self.assertEqual(score, 60)
            self.assertNotIn("fictional@example.org", provider.call_args.args[1]["resume"])
            response["criteria"][0]["quote"] = "несуществующая цитата"
            with self.assertRaises(ai.AIError):
                asyncio.run(ai.analyze(criteria, resume))
