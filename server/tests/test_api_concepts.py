import asyncio
import json

import pytest
from fastapi.testclient import TestClient

from hausplaner import main as main_mod
from hausplaner.ai.prompts import program_block
from hausplaner.ai.providers import Completion
from hausplaner.engine.compass import Direction
from hausplaner.engine.concept import room_sides
from hausplaner.fixtures import load_fixture
from hausplaner.main import create_app
from hausplaner.model.schema import Layout, Rect
from hausplaner.settings import Settings

AUTH = {"Authorization": "Bearer geheim"}
PROGRAM = load_fixture("referenz-eg")[1]
PROGRAM_JSON = PROGRAM.model_dump(mode="json", by_alias=True)


def concept(i: int, width: int = 12000, depth: int = 10000, **over) -> dict:
    base = {
        "title": f"Idee {i}",
        "idea": "Eine Idee.",
        "envelopeWidthMm": width,
        "envelopeDepthMm": depth,
        "cutouts": [],
        "facade": [],
        "relationships": [],
    }
    base.update(over)
    return base


FOUR = {
    "concepts": [
        concept(1),
        concept(2, 11000, 10000),
        concept(3, 10500, 10000),
        concept(4, 11500, 9500),
    ]
}


class FakeAI:
    id = "fake"
    label = "fake"
    model = "fake-model"

    def __init__(self, text: str, delay: float = 0):
        self.text = text
        self.delay = delay
        self.calls: list[dict] = []

    async def complete(self, system, prompt, cache_prefix=None) -> Completion:
        self.calls.append({"system": system, "prompt": prompt, "cache_prefix": cache_prefix})
        if self.delay:
            await asyncio.sleep(self.delay)
        return Completion(text=self.text, model=self.model, input_tokens=100, output_tokens=50)


def client(ai: FakeAI | None) -> TestClient:
    providers = {"fake": ai} if ai else {}
    return TestClient(create_app(Settings.from_env({"APP_TOKEN": "geheim"}), providers))


def post(c, **extra):
    return c.post("/v1/plan/concepts", json={"program": PROGRAM_JSON, **extra}, headers=AUTH)


def test_concepts_happy_path():
    r = post(client(FakeAI(json.dumps(FOUR))))
    assert r.status_code == 200, r.text
    body = r.json()
    # Ideen, die eine Pflicht-Regel verletzen (Raum ohne Außenwand), fallen weg.
    assert 3 <= len(body["results"]) <= 4
    assert len(body["results"]) + len(body["dropped"]) == 4
    for res in body["results"]:
        assert res["status"] == "OK"
        assert not any(w["must"] and w["met"] is False for w in res["wishes"])
        assert res["candidate"]["report"]["valid"] is True
        assert res["envelope"]["widthMm"] > 0
        assert res["concept"]["title"]
    assert all("Pflicht" in d for d in body["dropped"])
    assert body["usage"]["outputTokens"] > 0
    assert body["usage"]["provider"] == "fake"


def test_concepts_single_ai_call():
    ai = FakeAI(json.dumps(FOUR))
    post(client(ai), brief="Familie mit zwei Kindern")
    assert len(ai.calls) == 1
    assert ai.calls[0]["cache_prefix"] == program_block(PROGRAM, "Familie mit zwei Kindern")


def test_concepts_infeasible_concept_kept_with_reason():
    data = {"concepts": [concept(1), concept(2, 6000, 6000), concept(3, 10500, 10000)]}
    r = post(client(FakeAI(json.dumps(data))))
    assert r.status_code == 200
    results = r.json()["results"]
    assert len(results) == 3
    bad = results[-1]  # Gescheiterte Ideen stehen am Ende.
    assert bad["status"] == "INFEASIBLE"
    assert bad["candidate"] is None
    assert bad["message"]


def test_concepts_unresolvable_concept_is_dropped():
    data = {"concepts": [concept(1), concept(2, 30000, 10000), concept(3, 10500, 10000)]}
    r = post(client(FakeAI(json.dumps(data))))
    assert r.status_code == 200
    body = r.json()
    assert len(body["results"]) == 2
    assert len(body["dropped"]) == 1


def test_concepts_invalid_json():
    r = post(client(FakeAI("Keine Ahnung")))
    assert r.status_code == 502
    assert r.json() == {"error": "Die KI-Antwort war kein gültiges JSON."}


def test_concepts_without_key():
    r = post(client(None))
    assert r.status_code == 503
    assert r.json() == {"error": "Auf dem Server ist noch kein KI-API-Schlüssel hinterlegt."}


def test_concepts_ai_timeout(monkeypatch):
    monkeypatch.setitem(
        main_mod.TIME_LIMITS, "api", main_mod.TIME_LIMITS["api"]._replace(concepts_ai_s=0.1)
    )
    r = post(client(FakeAI(json.dumps(FOUR), delay=2)))
    assert r.status_code == 504
    assert r.json() == {"error": "Die KI hat nicht rechtzeitig geantwortet. Bitte nochmal versuchen."}


def test_concepts_brief_truncated():
    ai = FakeAI(json.dumps(FOUR))
    post(client(ai), brief="§" * 5000)
    call = ai.calls[0]
    post(client(ai), brief="§" * 9000)
    assert (ai.calls[0]["cache_prefix"]).count("§") == 5000, "übliche Länge bleibt vollständig"
    assert (ai.calls[1]["cache_prefix"]).count("§") == 6000


def test_concepts_needs_token():
    c = client(FakeAI(json.dumps(FOUR)))
    r = c.post("/v1/plan/concepts", json={"program": PROGRAM_JSON})
    assert r.status_code == 401


def test_concepts_count_out_of_range():
    r = post(client(FakeAI(json.dumps(FOUR))), count=9)
    assert r.status_code == 422


def test_concepts_tiny_envelope_dropped_others_kept():
    data = {"concepts": [concept(1, 200, 10000), concept(2), concept(3, 10500, 10000)]}
    r = post(client(FakeAI(json.dumps(data))))
    assert r.status_code == 200, r.text
    body = r.json()
    assert [res["concept"]["title"] for res in body["results"]] == ["Idee 2", "Idee 3"]
    assert len(body["dropped"]) == 1
    assert "Idee 1" in body["dropped"][0] and "zu klein" in body["dropped"][0]


def test_concepts_bad_relation_and_tiny_envelope_drop_only_themselves():
    separate = [{"from": "wohnen", "to": "kueche", "type": "separate", "priority": "preferred"}]
    data = {"concepts": [
        concept(1),
        concept(2, 12500, 10000, relationships=separate),
        concept(3, 200, 10000),
    ]}
    r = post(client(FakeAI(json.dumps(data))))
    assert r.status_code == 200, r.text
    body = r.json()
    assert [res["concept"]["title"] for res in body["results"]] == ["Idee 1"]
    assert len(body["dropped"]) == 2


def test_concepts_results_clamped_to_count():
    five = {"concepts": FOUR["concepts"] + [concept(5, 13500, 10000)]}
    r = post(client(FakeAI(json.dumps(five))), count=3)
    assert r.status_code == 200, r.text
    assert len(r.json()["results"]) == 3


def test_concepts_ask_the_ai_for_spare_ideas():
    ai = FakeAI(json.dumps(FOUR))
    post(client(ai), count=4)
    assert "Entwirf 6 verschiedene Ideen" in ai.calls[0]["prompt"]


def test_concepts_unregistered_provider_message_is_neutral():
    r = post(client(FakeAI(json.dumps(FOUR))), provider="claude-cli")
    assert r.status_code == 503
    assert r.json() == {"error": main_mod.PROVIDER_NOT_SET_UP}
    assert main_mod.PROVIDER_NOT_SET_UP == (
        "Dieser KI-Zugang ist auf dem Server nicht eingerichtet. Details stehen in der "
        "Server-Anleitung (API-Schlüssel oder Abo-Login)."
    )


@pytest.mark.parametrize(
    "provider_id,expected",
    [
        ("claude-cli", (110, 270, 65, 90)),
        ("codex-cli", (110, 270, 65, 90)),
        ("anthropic", (45, 140, 30, 50)),
        ("openai", (45, 140, 30, 50)),
        ("fake", (45, 140, 30, 50)),
    ],
)
def test_time_limits_per_provider(provider_id, expected):
    limits = main_mod.time_limits(provider_id)
    assert (
        limits.concepts_ai_s, limits.concepts_total_s, limits.refine_ai_s, limits.refine_total_s
    ) == expected


def test_concepts_cli_provider_gets_longer_ai_timeout(monkeypatch):
    # Mit Abo-Anbieter gilt die CLI-Zeile der Tabelle, nicht die API-Zeile.
    monkeypatch.setitem(
        main_mod.TIME_LIMITS, "api", main_mod.TIME_LIMITS["api"]._replace(concepts_ai_s=0.1)
    )
    ai = FakeAI(json.dumps(FOUR), delay=0.3)
    ai.id = "claude-cli"
    c = TestClient(create_app(Settings.from_env({"APP_TOKEN": "geheim"}), {"claude-cli": ai}))
    assert post(c).status_code == 200
    assert post(client(FakeAI(json.dumps(FOUR), delay=0.3))).status_code == 504


# MARK: Gesamtkonzept (Haus und Garten zusammen)

OUTDOOR = {
    "streetSide": "bottom", "wishes": ["Terrasse", "Pool"], "style": "Natürlich",
    "driveway": {"xMm": PROGRAM.plot.width_mm - 5000, "yMm": PROGRAM.plot.depth_mm - 5000,
                 "widthMm": 3000, "depthMm": 5000},
}


def test_concepts_without_outdoor_stay_as_before():
    ai = FakeAI(json.dumps(FOUR))
    body = post(client(ai)).json()
    assert all(res["outdoor"] is None for res in body["results"])
    assert "outdoor" not in ai.calls[0]["prompt"]


def test_concepts_with_outdoor_place_the_garden():
    data = json.loads(json.dumps(FOUR))
    data["concepts"][0]["outdoor"] = [{"kind": "terrace", "name": "Abendterrasse", "size": "small", "side": "W"}]
    data["concepts"][0]["hedges"] = ["N"]
    ai = FakeAI(json.dumps(data))
    r = post(client(ai), outdoor=OUTDOOR)
    assert r.status_code == 200, r.text
    results = r.json()["results"]
    assert len(results) >= 3
    assert "Gesamtkonzept" in ai.calls[0]["prompt"]
    by_title = {res["concept"]["title"]: res for res in results}
    first = by_title["Idee 1"]["outdoor"]
    assert [p["name"] for p in first["result"]["placed"]] == ["Abendterrasse"]
    assert first["hedges"] == ["top"] and first["hedgeDirections"] == ["N"]
    assert first["elements"][0]["kind"] == "terrace"
    # Ohne Gartenangaben der KI gelten die Wünsche: Terrasse und Pool.
    other = next(res for res in results if res["concept"]["title"] != "Idee 1")
    kinds = [e["kind"] for e in other["outdoor"]["elements"]]
    assert kinds == ["terrace", "pool"]
    for res in results:
        assert res["outdoor"]["paths"], "Weg zur Haustür fehlt"
        assert res["candidate"]["report"]["valid"] is True


def test_concepts_move_the_house_inside_the_building_window():
    plot = PROGRAM.plot
    window = {"xMm": 1000, "yMm": 1000, "widthMm": plot.width_mm - 2000, "depthMm": plot.depth_mm - 2000}
    r = post(client(FakeAI(json.dumps(FOUR))), outdoor={**OUTDOOR, "buildable": window, "freePlacement": True})
    assert r.status_code == 200, r.text
    for res in r.json()["results"]:
        env = res["envelope"]
        assert env["xMm"] >= 1000 and env["yMm"] >= 1000
        assert env["xMm"] + env["widthMm"] <= plot.width_mm - 1000
        assert env["yMm"] + env["depthMm"] <= plot.depth_mm - 1000
        assert res["candidate"]["report"]["valid"] is True
        for room in res["candidate"]["layout"]["rooms"]:
            assert env["xMm"] <= room["xMm"] and room["xMm"] + room["widthMm"] <= env["xMm"] + env["widthMm"]


def test_concepts_keep_the_house_where_the_owners_put_it():
    plot = PROGRAM.plot
    window = {"xMm": 1000, "yMm": 1000, "widthMm": plot.width_mm - 2000, "depthMm": plot.depth_mm - 2000}
    r = post(client(FakeAI(json.dumps(FOUR))), outdoor={**OUTDOOR, "buildable": window})
    assert r.status_code == 200, r.text
    results = r.json()["results"]
    assert results
    for res in results:
        assert not any("gerückt" in note for note in res["outdoor"]["notes"])


def test_concepts_report_checked_wishes():
    wishes = [{"id": "kueche-essen", "kind": "adjacent", "label": "Küche am Wohnbereich", "must": True,
               "rooms": ["kitchen"], "others": ["living"]}]
    ai = FakeAI(json.dumps(FOUR))
    r = post(client(ai), requirements=wishes)
    assert r.status_code == 200, r.text
    assert "Pflicht (jede Idee erfüllt alle): Küche am Wohnbereich" in ai.calls[0]["prompt"]
    for res in r.json()["results"]:
        if res["candidate"] is None:
            continue
        own = next(w for w in res["wishes"] if w["id"] == "kueche-essen")
        assert own["met"] is True and own["rule"] is False
        assert any(w["rule"] for w in res["wishes"])


def test_concepts_with_carport_keep_it_outside_the_house():
    ai = FakeAI(json.dumps(FOUR))
    r = post(client(ai), outdoor={**OUTDOOR, "carport": True})
    assert r.status_code == 200, r.text
    results = r.json()["results"]
    assert results
    assert "Carport steht außerhalb des Hauses" in ai.calls[0]["prompt"]
    assert '"type":"garage"' not in ai.calls[0]["cache_prefix"]
    drive = OUTDOOR["driveway"]
    for res in results:
        assert not any(room["id"] == "garage" for room in res["candidate"]["layout"]["rooms"])
        carports = [p for p in res["outdoor"]["result"]["placed"] if p["kind"] == "carport"]
        assert len(carports) == 1
        rect = carports[0]["rect"]
        assert rect["yMm"] + rect["depthMm"] == drive["yMm"], "direkt hinter der Einfahrt"
        assert rect["xMm"] == drive["xMm"]


def test_concepts_redirect_a_living_wish_on_a_non_garden_side():
    # Haus am hinteren Rand, Straße unten: Garten liegt nur vorn (Süden). "Wohnen nach Norden" der KI
    # wird zur Gartenseite umgelenkt; ohne Gesamtkonzept bleibt der Wunsch, wie er ist.
    wish = {"roomId": "wohnen", "side": "N", "priority": "preferred"}
    data = {"concepts": [concept(i, facade=[wish]) for i in range(1, 5)]}
    outdoor = {"streetSide": "bottom"}

    def living_sides(**extra):
        r = post(client(FakeAI(json.dumps(data))), **extra)
        assert r.status_code == 200, r.text
        results = [res for res in r.json()["results"] if res["candidate"]]
        assert results
        return [
            room_sides(
                Layout.model_validate(res["candidate"]["layout"]), Rect.model_validate(res["envelope"]), 0
            )["wohnen"]
            for res in results
        ]

    assert all(Direction.N in sides for sides in living_sides())
    assert all(Direction.S in sides for sides in living_sides(outdoor=outdoor))
