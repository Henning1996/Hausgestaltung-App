import json

from fastapi.testclient import TestClient

from hausplaner.fixtures import load_fixture
from hausplaner.main import create_app
from hausplaner.settings import Settings

AUTH = {"Authorization": "Bearer geheim"}


def client() -> TestClient:
    return TestClient(create_app(Settings.from_env({"APP_TOKEN": "geheim"}), {}))


def klein() -> dict:
    return client().get("/v1/plan/fixtures/klein", headers=AUTH).json()


def test_fixture_endpoints():
    c = client()
    r = c.get("/v1/plan/fixtures", headers=AUTH)
    assert r.status_code == 200
    ids = [f["id"] for f in r.json()]
    assert ids == sorted(ids) and "klein" in ids and "referenz-eg" in ids
    assert all(f["name"] for f in r.json())
    assert c.get("/v1/plan/fixtures/klein", headers=AUTH).json()["schemaVersion"] == "1.0"
    r = c.get("/v1/plan/fixtures/gibt-es-nicht", headers=AUTH)
    assert r.status_code == 404
    assert r.json() == {"error": "Nicht gefunden."}


def test_validate_endpoint_returns_report():
    c = client()
    program = klein()
    layout = {
        "rooms": [
            {"id": "wohnen", "xMm": 0, "yMm": 0, "widthMm": 7000, "depthMm": 5000},
            {"id": "kueche", "xMm": 7000, "yMm": 0, "widthMm": 3000, "depthMm": 4000},
            {"id": "buero", "xMm": 0, "yMm": 5000, "widthMm": 4000, "depthMm": 3000},
        ]
    }
    r = c.post("/v1/plan/validate", json={"program": program, "layout": layout}, headers=AUTH)
    assert r.status_code == 200
    body = r.json()
    assert body["valid"] is True
    assert body["results"]
    assert "ruleId" in body["results"][0]


def test_validate_with_previous_and_locked():
    c = client()
    program = klein()
    layout = {"rooms": [{"id": "wohnen", "xMm": 0, "yMm": 0, "widthMm": 7000, "depthMm": 5000}]}
    moved = {"rooms": [{"id": "wohnen", "xMm": 500, "yMm": 0, "widthMm": 7000, "depthMm": 5000}]}
    r = c.post(
        "/v1/plan/validate",
        json={"program": program, "layout": moved, "previousLayout": layout, "lockedIds": ["wohnen"]},
        headers=AUTH,
    )
    assert r.status_code == 200
    assert r.json()["valid"] is False


def test_solve_endpoint_returns_candidates():
    r = client().post("/v1/plan/solve", json={"program": klein()}, headers=AUTH)
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "OK"
    assert body["candidates"]
    assert body["candidates"][0]["report"]["valid"] is True
    assert "rooms" in body["candidates"][0]["layout"]


def test_invalid_program_gives_422_german_error():
    program = klein()
    program["rooms"].append(dict(program["rooms"][0]))
    r = client().post("/v1/plan/solve", json={"program": program}, headers=AUTH)
    assert r.status_code == 422
    assert r.json() == {"error": "Raum-ID 'wohnen' kommt mehrfach vor."}


def test_english_pydantic_error_becomes_german():
    program = klein()
    program["rooms"][0]["targetAreaM2"] = -1
    r = client().post("/v1/plan/solve", json={"program": program}, headers=AUTH)
    assert r.status_code == 422
    assert r.json()["error"].startswith("Ungültige Eingabe bei „program.rooms.0.targetAreaM2“: ")


def test_invalid_json_and_non_object():
    c = client()
    r = c.post("/v1/plan/solve", content=b"{kaputt", headers=AUTH)
    assert r.status_code == 400
    assert r.json() == {"error": "Die Anfrage ist kein gültiges JSON."}
    r = c.post("/v1/plan/solve", json=[1], headers=AUTH)
    assert r.status_code == 400


def test_engine_endpoints_require_token():
    c = client()
    assert c.post("/v1/plan/validate", json={}).status_code == 401
    assert c.post("/v1/plan/solve", json={}).status_code == 401
    assert c.get("/v1/plan/fixtures").status_code == 401
    assert c.get("/v1/plan/fixtures/klein").status_code == 401


def test_candidate_limit_enforced():
    c = client()
    for extra in ({"candidates": 9}, {"candidates": 0}, {"timeLimitS": 31}, {"timeLimitS": 0}):
        r = c.post("/v1/plan/solve", json={"program": klein(), **extra}, headers=AUTH)
        assert r.status_code == 422, extra
        assert r.json()["error"]


def _rooms(n):
    return [
        {"id": f"r{i}", "name": f"R{i}", "type": "other", "targetAreaM2": 10}
        for i in range(n)
    ]


def test_too_many_rooms_is_422_german():
    program = klein()
    program["rooms"] = _rooms(51)
    r = client().post("/v1/plan/solve", json={"program": program}, headers=AUTH)
    assert r.status_code == 422
    assert "50 Räume" in r.json()["error"]


def test_too_many_relationships_and_layout_rooms_and_sizes_are_422():
    c = client()
    program = klein()
    program["relationships"] = [
        {"from": "wohnen", "to": "kueche", "type": "adjacent", "priority": "preferred"}
    ] * 201
    assert c.post("/v1/plan/solve", json={"program": program}, headers=AUTH).status_code == 422
    layout = {"rooms": [{"id": f"r{i}", "xMm": 0, "yMm": 0, "widthMm": 1000, "depthMm": 1000} for i in range(101)]}
    r = c.post("/v1/plan/validate", json={"program": klein(), "layout": layout}, headers=AUTH)
    assert r.status_code == 422
    program = klein()
    program["plot"]["widthMm"] = 200001
    assert c.post("/v1/plan/solve", json={"program": program}, headers=AUTH).status_code == 422
    program = klein()
    program["envelope"]["xMm"] = -200001
    assert c.post("/v1/plan/solve", json={"program": program}, headers=AUTH).status_code == 422


def test_infinity_and_negative_tolerance_are_422_not_500():
    c = client()
    program = klein()
    program["rooms"][0]["targetAreaM2"] = float("inf")
    r = c.post("/v1/plan/solve", content=json.dumps({"program": program}), headers=AUTH)
    assert r.status_code == 422
    program = klein()
    program["rooms"][0]["areaTolerancePct"] = -1
    assert c.post("/v1/plan/solve", json={"program": program}, headers=AUTH).status_code == 422
    program = klein()
    program["rooms"][0]["minWidthMm"] = -1
    assert c.post("/v1/plan/solve", json={"program": program}, headers=AUTH).status_code == 422


def _solve_error(mutate) -> str:
    program = klein()
    mutate(program)
    r = client().post("/v1/plan/solve", json={"program": program}, headers=AUTH)
    assert r.status_code == 422
    return r.json()["error"]


def test_pydantic_errors_are_german():
    def area_zero(p):
        p["rooms"][0]["targetAreaM2"] = 0

    def no_envelope(p):
        del p["envelope"]

    def extra(p):
        p["bogus"] = 1

    def bad_id(p):
        p["rooms"][0]["id"] = "Wohnen 1"

    for mutate, expected in (
        (area_zero, "größer als 0"),
        (no_envelope, "fehlt"),
        (extra, "nicht erlaubt"),
        (bad_id, "ungültiges Format"),
    ):
        msg = _solve_error(mutate)
        assert msg.startswith("Ungültige Eingabe bei „")
        assert expected in msg
        for english in ("Input should", "Field required", "Extra inputs", "String should"):
            assert english not in msg
