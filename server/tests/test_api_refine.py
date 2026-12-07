import asyncio
import json

from fastapi.testclient import TestClient

from hausplaner import main as main_mod
from hausplaner.ai.prompts import program_block, refine_prompt
from hausplaner.ai.providers import Completion
from hausplaner.engine.compass import Direction
from hausplaner.engine.concept import Concept, room_sides
from hausplaner.engine.validate import validate
from hausplaner.fixtures import load_fixture
from hausplaner.main import create_app
from hausplaner.model.schema import Layout, PlacedRoom
from hausplaner.settings import Settings

AUTH = {"Authorization": "Bearer geheim"}
PROGRAM = load_fixture("referenz-eg")[1]
PROGRAM_JSON = PROGRAM.model_dump(mode="json", by_alias=True)
ENVELOPE_JSON = PROGRAM.envelope.model_dump(mode="json", by_alias=True)
CONCEPT = {
    "title": "Kompakt",
    "idea": "Rechteck, Wohnen nach Norden.",
    "envelopeWidthMm": 12000,
    "envelopeDepthMm": 10000,
    "cutouts": [],
    "facade": [],
    "relationships": [],
}


def _layout(rects: dict[str, tuple[int, int, int, int]]) -> Layout:
    return Layout(rooms=[
        PlacedRoom(id=rid, x_mm=x, y_mm=y, width_mm=w, depth_mm=d) for rid, (x, y, w, d) in rects.items()
    ])


# Ausgangsstand: fester Grundriss des Referenzprogramms, den das Überarbeiten ohne Änderung genau so
# zurückgibt (früher ein Solver-Lauf beim Import – dessen Ergebnis hing von Zeit und Regeln ab).
LAYOUT = _layout({
    "wohnen": (2500, 3500, 5500, 6000), "kueche": (2500, 0, 3500, 3500),
    "speisekammer": (6000, 1500, 2000, 2000), "wc": (6000, 0, 2000, 1500),
    "diele": (8000, 500, 2000, 6000), "buero-1": (10000, 0, 3000, 4000),
    "hauswirtschaft": (10000, 4000, 3000, 2500), "buero-2": (8000, 6500, 4000, 3000),
})
LAYOUT_JSON = LAYOUT.model_dump(mode="json", by_alias=True)
# Ausgangsstand für Wünsche, die vom Vorlayout abhängen (Büro nach Osten, Garage unten), von Hand
# geprüft: Ostseite und Unterkante sind von Büro 1, Diele und Hauswirtschaft aus erreichbar.
PINNED = _layout({
    "wohnen": (2500, 3500, 5500, 6500), "kueche": (2500, 0, 3500, 3500),
    "speisekammer": (6000, 1500, 2000, 2000), "wc": (6000, 0, 2000, 1500),
    "diele": (8000, 0, 2500, 6000), "buero-1": (10500, 0, 3500, 3500),
    "hauswirtschaft": (10500, 3500, 4000, 2000), "buero-2": (8000, 6000, 3000, 4000),
})
PINNED_JSON = PINNED.model_dump(mode="json", by_alias=True)
INFEASIBLE_PINS = "Mit diesen festgehaltenen Räumen passt der Rest nicht – lös eine Festhaltung oder ändere den Wunsch."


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
        return Completion(text=self.text, model=self.model, input_tokens=120, output_tokens=40)


def client(ai: FakeAI | None) -> TestClient:
    providers = {"fake": ai} if ai else {}
    return TestClient(create_app(Settings.from_env({"APP_TOKEN": "geheim"}), providers))


def post(c, **extra):
    body = {
        "program": PROGRAM_JSON,
        "concept": CONCEPT,
        "envelope": ENVELOPE_JSON,
        "layout": LAYOUT_JSON,
        **extra,
    }
    return c.post("/v1/plan/refine", json=body, headers=AUTH)


def rects(layout_json: dict) -> dict[str, tuple]:
    return {
        r["id"]: (r["xMm"], r["yMm"], r["widthMm"], r["depthMm"]) for r in layout_json["rooms"]
    }


INPUT = rects(LAYOUT_JSON)


def test_refine_without_wish_needs_no_key():
    r = post(client(None), pinned=["wohnen", "kueche"])
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["usage"] is None
    assert body["status"] == "OK"
    assert len(body["candidates"]) == 2
    assert body["concept"] == CONCEPT
    assert body["envelope"] == ENVELOPE_JSON
    assert body["cutouts"] == []
    for cand in body["candidates"]:
        got = rects(cand["layout"])
        assert got["wohnen"] == INPUT["wohnen"]
        assert got["kueche"] == INPUT["kueche"]
        assert cand["report"]["valid"] is True
    one, two = (rects(c["layout"]) for c in body["candidates"])
    changed = [rid for rid in one.keys() | two.keys() if one.get(rid) != two.get(rid)]
    assert len(changed) >= 2


def test_refine_first_proposal_stays_close():
    r = post(client(None))
    body = r.json()
    assert body["status"] == "OK"
    assert rects(body["candidates"][0]["layout"]) == INPUT


def test_refine_with_wish_uses_ai_once():
    changed = {**CONCEPT, "facade": [{"roomId": "buero-1", "side": "E", "priority": "preferred"}]}
    ai = FakeAI(json.dumps({"concept": changed, "explanation": "Küche nach Osten gelegt."}))
    r = post(client(ai), pinned=["wohnen"], wish="Büro nach Osten", brief="Zwei Homeoffices",
             layout=PINNED_JSON)
    assert r.status_code == 200, r.text
    body = r.json()
    assert len(ai.calls) == 1
    call = ai.calls[0]
    assert call["cache_prefix"] == program_block(PROGRAM, "Zwei Homeoffices")
    assert "Büro nach Osten" in call["prompt"]
    state = call["prompt"].split("Antwortformat")[0]
    assert "x_mm" not in call["prompt"] and "xMm" not in state
    coords = {str(v) for rid, (x, y, w, d) in rects(PINNED_JSON).items() for v in (x, y) if v not in (0, 500, 3000, 10000, 12000)}
    assert not [c for c in coords if c in call["prompt"]]
    assert body["explanation"] == "Küche nach Osten gelegt."
    assert body["concept"]["facade"] == changed["facade"]
    assert body["usage"] == {
        "inputTokens": 120, "outputTokens": 40, "provider": "fake", "model": "fake-model",
    }
    assert body["status"] == "OK"
    first = body["candidates"][0]["layout"]
    sides = room_sides(Layout.model_validate(first), PROGRAM.envelope, 0)
    assert Direction.E in sides["buero-1"]
    assert rects(first)["wohnen"] == rects(PINNED_JSON)["wohnen"]


def test_start_layouts_are_valid():
    assert validate(PROGRAM, LAYOUT).valid
    assert validate(PROGRAM, PINNED).valid


def test_refine_accepts_partial_answer():
    answer = {
        "explanation": "Büro an die Ostseite.",
        "facade": [{"roomId": "buero-1", "side": "E", "priority": "preferred"}],
        "relationships": [],
    }
    r = post(client(FakeAI(json.dumps(answer))), wish="Büro nach Osten")
    body = r.json()
    assert r.status_code == 200, r.text
    assert body["concept"]["title"] == CONCEPT["title"]
    assert body["concept"]["facade"] == answer["facade"]
    assert body["notes"] == []


def test_refine_explanation_truncated():
    ai = FakeAI(json.dumps({"concept": CONCEPT, "explanation": "x" * 500}))
    body = post(client(ai), wish="Mehr Licht").json()
    assert len(body["explanation"]) == 300


def test_refine_invalid_answer_keeps_concept():
    bad = {**CONCEPT, "facade": [{"roomId": "sauna", "side": "S", "priority": "preferred"}]}
    ai = FakeAI(json.dumps({"concept": bad, "explanation": "Sauna nach Süden."}))
    r = post(client(ai), wish="Sauna nach Süden")
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["concept"] == CONCEPT
    assert body["explanation"] == ""
    assert len(body["notes"]) == 1
    assert body["notes"][0].startswith("Den Wunsch konnte ich nicht umsetzen: ")
    assert "sauna" in body["notes"][0]
    assert body["usage"]["provider"] == "fake"
    assert body["status"] == "OK"


def test_refine_non_json_answer_keeps_concept():
    body = post(client(FakeAI("Keine Ahnung")), wish="Mehr Licht").json()
    assert body["concept"] == CONCEPT
    assert body["notes"] == [
        "Den Wunsch konnte ich nicht umsetzen: Die KI-Antwort war kein gültiges JSON."
    ]


def test_refine_keeps_envelope_when_pinned_room_would_fall_out():
    # Die Räume am rechten Rand des Ausgangsstands würden bei einer schmaleren Hülle herausfallen.
    right = max(x + w for x, _, w, _ in INPUT.values())
    narrow = (right - ENVELOPE_JSON["xMm"]) // 500 * 500 - 1000
    smaller = {**CONCEPT, "envelopeWidthMm": narrow,
               "facade": [{"roomId": "buero-1", "side": "E", "priority": "preferred"}]}
    ai = FakeAI(json.dumps({"concept": smaller, "explanation": "Kleiner gebaut."}))
    pinned = [rid for rid, (x, _, w, _) in INPUT.items() if x + w == right]
    assert pinned
    r = post(client(ai), pinned=pinned, wish="Kleiner")
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["envelope"] == ENVELOPE_JSON
    assert body["concept"]["envelopeWidthMm"] == 12000
    assert body["concept"]["facade"] == smaller["facade"]
    assert "Die Hausform habe ich gelassen, weil festgehaltene Räume sonst außerhalb lägen." in body["notes"]


def test_refine_infeasible_with_pins():
    layout = {"rooms": [
        {"id": "wohnen", "xMm": 4500, "yMm": 0, "widthMm": 7000, "depthMm": 5000},
        {"id": "buero-2", "xMm": 8000, "yMm": 2000, "widthMm": 4000, "depthMm": 3000},
    ]}
    r = post(client(None), layout=layout, pinned=["wohnen", "buero-2"])
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["status"] == "INFEASIBLE"
    assert body["message"] == INFEASIBLE_PINS
    assert body["candidates"] == []


def test_refine_unknown_pinned_id():
    r = post(client(None), pinned=["sauna"])
    assert r.status_code == 400
    assert r.json() == {"error": "Festgehaltener Raum 'sauna' kommt im Grundriss nicht vor."}


def test_refine_wish_without_key():
    r = post(client(None), wish="Mehr Licht")
    assert r.status_code == 503
    assert r.json() == {"error": "Auf dem Server ist noch kein KI-API-Schlüssel hinterlegt."}


def test_refine_ai_timeout(monkeypatch):
    monkeypatch.setitem(
        main_mod.TIME_LIMITS, "api", main_mod.TIME_LIMITS["api"]._replace(refine_ai_s=0.1)
    )
    r = post(client(FakeAI(json.dumps({"concept": CONCEPT}), delay=2)), wish="Mehr Licht")
    assert r.status_code == 504


def test_refine_wish_too_long():
    r = post(client(None), wish="x" * 1001)
    assert r.status_code == 422


def test_refine_needs_token():
    r = client(None).post("/v1/plan/refine", json={})
    assert r.status_code == 401


def test_refine_prompt_has_wish_pins_sides_but_no_coordinates():
    concept = Concept.model_validate(CONCEPT)
    sides = room_sides(LAYOUT, PROGRAM.envelope, 0)
    prompt = refine_prompt(concept, sides, ["wohnen", "kueche"], "Küche nach Süden")
    assert "Küche nach Süden" in prompt
    assert '"festgehalten":["wohnen","kueche"]' in prompt
    for rid, dirs in sides.items():
        assert f'"{rid}":{json.dumps([d.value for d in dirs])}'.replace(" ", "") in prompt
    for room in LAYOUT.rooms:
        for v in (room.x_mm, room.y_mm):
            if v not in (0, 500, 3000, 10000, 12000):
                assert str(v) not in prompt
    state, schema = prompt.split("Antwortformat")
    assert "xMm" not in state
    assert "Festgehaltene Räume bleiben genau dort" in state
    answer = json.loads(schema.split("\n")[1])
    assert set(answer) == {"concept", "explanation"}
    assert {"envelopeWidthMm", "envelopeDepthMm", "cutouts", "facade", "relationships",
            "title", "idea"} <= set(answer["concept"])
    Concept.model_validate(answer["concept"])


def test_refine_prompt_sends_current_concept_without_pins():
    concept = Concept.model_validate({
        **CONCEPT,
        "cutouts": [{"xMm": 0, "yMm": 0, "widthMm": 3000, "depthMm": 3000}],
        "facade": [{"roomId": "wohnen", "side": "S", "priority": "preferred"}],
    })
    prompt = refine_prompt(concept, {}, [], "Hof größer")
    state = prompt.split("Antwortformat")[0]
    assert '"aussparungen":[{"xMm":0,"yMm":0,"widthMm":3000,"depthMm":3000}]' in state
    assert '"fassade":[{"roomId":"wohnen","side":"S","priority":"preferred"}]' in state
    assert CONCEPT["idea"] in state
    assert "Festgehaltene Räume bleiben genau dort" not in state



def test_refine_tiny_envelope_ignores_wish_with_note():
    tiny = {**CONCEPT, "envelopeWidthMm": 200}
    ai = FakeAI(json.dumps({"concept": tiny, "explanation": "Winzig."}))
    r = post(client(ai), wish="Ganz klein")
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["concept"] == CONCEPT
    assert body["explanation"] == ""
    assert body["envelope"] == ENVELOPE_JSON
    assert len(body["notes"]) == 1
    assert body["notes"][0].startswith("Den Wunsch konnte ich nicht umsetzen: ")
    assert "zu klein" in body["notes"][0]
    assert body["status"] == "OK"


def test_refine_null_concept_uses_top_level_fields():
    answer = {
        "concept": None,
        "explanation": "Büro an die Ostseite.",
        "facade": [{"roomId": "buero-1", "side": "E", "priority": "preferred"}],
    }
    r = post(client(FakeAI(json.dumps(answer))), wish="Büro nach Osten")
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["notes"] == []
    assert body["concept"]["facade"] == answer["facade"]
    assert body["concept"]["title"] == CONCEPT["title"]


def test_refine_unregistered_provider_message_is_neutral():
    r = post(client(FakeAI("{}")), wish="Mehr Licht", provider="codex-cli")
    assert r.status_code == 503
    assert r.json() == {"error": main_mod.PROVIDER_NOT_SET_UP}


def test_refine_with_outdoor_returns_a_garden_per_proposal():
    outdoor = {"streetSide": "bottom", "wishes": ["Terrasse"],
               "elements": [{"kind": "terrace", "name": "Sonnendeck", "size": "small", "side": "S"}],
               "hedges": ["W"]}
    r = post(client(None), outdoor=outdoor)
    assert r.status_code == 200, r.text
    body = r.json()
    assert len(body["outdoors"]) == len(body["candidates"]) > 0
    assert body["outdoors"][0]["result"]["placed"][0]["name"] == "Sonnendeck"
    assert body["outdoors"][0]["hedgeDirections"] == ["W"]
    assert post(client(None)).json()["outdoors"] == []


def test_refine_with_outdoor_keeps_a_new_wish_for_a_non_garden_side():
    # Haus oben im Grundstück, Straße unten: Gartenseite wäre unten (Süden). Der neue Wunsch
    # "Wohnen nach Norden" bleibt trotzdem erhalten.
    changed = {**CONCEPT, "facade": [{"roomId": "wohnen", "side": "N", "priority": "preferred"}]}
    ai = FakeAI(json.dumps({"concept": changed, "explanation": "Wohnen nach Norden gelegt."}))
    r = post(client(ai), wish="Wohnzimmer nach Norden", outdoor={"streetSide": "bottom"})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["status"] == "OK"
    layout = Layout.model_validate(body["candidates"][0]["layout"])
    assert Direction.N in room_sides(layout, PROGRAM.envelope, 0)["wohnen"]
