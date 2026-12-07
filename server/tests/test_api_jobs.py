"""Lange Aufgaben als Hintergrund-Job: starten, abfragen, Ergebnis abholen."""

import json
import time

from fastapi.testclient import TestClient

import hausplaner.main as main_mod
from hausplaner.settings import Settings
from hausplaner.main import create_app
from tests.test_api_concepts import AUTH, FOUR, PROGRAM_JSON, FakeAI


def client(ai: FakeAI) -> TestClient:
    return TestClient(create_app(Settings.from_env({"APP_TOKEN": "geheim"}), {"fake": ai}))


def wait(c: TestClient, job_id: str):
    for _ in range(600):
        r = c.get(f"/v1/jobs/{job_id}", headers=AUTH)
        if r.status_code != 202:
            return r
        time.sleep(0.1)
    raise AssertionError("Job wurde nicht fertig")


def test_job_runs_concepts_once_and_keeps_the_result():
    ai = FakeAI(json.dumps(FOUR))
    with client(ai) as c:
        r = c.post("/v1/jobs", json={"path": "/v1/plan/concepts", "body": {"program": PROGRAM_JSON}}, headers=AUTH)
        assert r.status_code == 202, r.text
        job_id = r.json()["jobId"]
        done = wait(c, job_id)
        assert done.status_code == 200
        assert len(done.json()["results"]) >= 3
        # Das Ergebnis bleibt abrufbar, und die KI wurde nur einmal gefragt.
        assert c.get(f"/v1/jobs/{job_id}", headers=AUTH).json() == done.json()
        assert len(ai.calls) == 1


def test_job_passes_errors_through():
    with client(FakeAI("kein JSON")) as c:
        r = c.post("/v1/jobs", json={"path": "/v1/plan/concepts", "body": {"program": PROGRAM_JSON}}, headers=AUTH)
        done = wait(c, r.json()["jobId"])
        assert done.status_code == 502 and done.json()["error"]


def test_job_needs_token_known_path_and_known_id():
    with client(FakeAI(json.dumps(FOUR))) as c:
        body = {"path": "/v1/plan/concepts", "body": {"program": PROGRAM_JSON}}
        assert c.post("/v1/jobs", json=body).status_code == 401
        assert c.post("/v1/jobs", json={"path": "/v1/ai/complete", "body": {}}, headers=AUTH).status_code == 400
        assert c.get("/v1/jobs/gibt-es-nicht", headers=AUTH).status_code == 404
        assert c.get("/v1/jobs/gibt-es-nicht").status_code == 401


def test_expired_job_is_gone(monkeypatch):
    with client(FakeAI(json.dumps(FOUR))) as c:
        r = c.post("/v1/jobs", json={"path": "/v1/plan/concepts", "body": {"program": PROGRAM_JSON}}, headers=AUTH)
        job_id = r.json()["jobId"]
        wait(c, job_id)
        monkeypatch.setattr(main_mod, "JOB_TTL_S", 0)
        assert c.get(f"/v1/jobs/{job_id}", headers=AUTH).status_code == 404
