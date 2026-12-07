import json

import pytest

from hausplaner import main as main_mod
from hausplaner.ai.providers import ProviderError
from hausplaner.engine.sketch import Sketch, SketchRoom, directed_neighbours
from tests.test_api_concepts import FOUR, FakeAI, client, post


def box(room_id: str, x: float, y: float, w: float, d: float) -> dict:
    return {"id": room_id, "xMm": round(x * 1000), "yMm": round(y * 1000),
            "widthMm": round(w * 1000), "depthMm": round(d * 1000)}


def touches_on_side(layout: dict, a: str, b: str, side: str) -> bool:
    """Liegt Raum b auf der Seite `side` von a und teilt mit ihm mindestens 1 m Wand?"""
    rooms = {r["id"]: r for r in layout["rooms"]}
    ra, rb = rooms[a], rooms[b]
    a_right, a_bottom = ra["xMm"] + ra["widthMm"], ra["yMm"] + ra["depthMm"]
    b_right, b_bottom = rb["xMm"] + rb["widthMm"], rb["yMm"] + rb["depthMm"]
    along_y = min(a_bottom, b_bottom) - max(ra["yMm"], rb["yMm"])
    along_x = min(a_right, b_right) - max(ra["xMm"], rb["xMm"])
    return {
        "right": a_right == rb["xMm"] and along_y >= 1000,
        "left": b_right == ra["xMm"] and along_y >= 1000,
        "bottom": a_bottom == rb["yMm"] and along_x >= 1000,
        "top": b_bottom == ra["yMm"] and along_x >= 1000,
    }[side]


def assert_directions(result: dict, sketch: dict) -> None:
    layout = result["candidate"]["layout"]
    for a, b, side in directed_neighbours(Sketch.model_validate(sketch)):
        assert touches_on_side(layout, a, b, side.value), (a, b, side)


# Ein L-förmiges Erdgeschoss, das alle acht Räume lückenlos füllt (Küche links, Diele in der Mitte).
SKETCH = {"rooms": [
    box("wohnen", 2.5, 0, 7.5, 4.5), box("kueche", 0, 3.5, 2.5, 4.5),
    box("speisekammer", 2.5, 4.5, 2, 2), box("wc", 2.5, 6.5, 2, 1.5),
    box("diele", 4.5, 4.5, 3, 3.5), box("hauswirtschaft", 7.5, 4.5, 2.5, 3.5),
    box("buero-1", 0, 8, 5, 2.5), box("buero-2", 5, 8, 5, 2.5),
]}


def test_sketch_result_comes_first_and_keeps_the_layout_roughly():
    r = post(client(FakeAI(json.dumps(FOUR))), sketch=SKETCH).json()["results"]
    assert r[0]["concept"]["title"] == "Eure Skizze" and r[0]["status"] == "OK"
    rooms = {x["id"]: x for x in r[0]["candidate"]["layout"]["rooms"]}
    assert rooms["kueche"]["xMm"] < rooms["wohnen"]["xMm"]        # Küche links vom Wohnen
    assert rooms["diele"]["yMm"] > rooms["wohnen"]["yMm"]          # Diele unter dem Wohnen
    assert rooms["buero-1"]["yMm"] > rooms["diele"]["yMm"]         # Büros ganz unten
    assert len(r) >= 3
    assert_directions(r[0], SKETCH)


def test_all_ideas_get_the_neighbours_as_wishes():
    ai = FakeAI(json.dumps(FOUR))
    post(client(ai), sketch=SKETCH)
    prompt = ai.calls[0]["prompt"]
    assert '"skizze"' in prompt and '"nachbarn"' in prompt
    assert '["diele","wohnen"]' in prompt


def test_without_sketch_nothing_changes():
    ai = FakeAI(json.dumps(FOUR))
    plain = post(client(ai)).json()
    assert "skizze" not in ai.calls[0]["prompt"]
    assert all(r["concept"]["title"] != "Eure Skizze" for r in plain["results"])
    empty = post(client(FakeAI(json.dumps(FOUR))), sketch={"rooms": []}).json()
    assert empty["results"] == plain["results"] and empty["dropped"] == plain["dropped"]


def test_empty_sketch_is_like_no_sketch():
    ai = FakeAI(json.dumps(FOUR))
    r = post(client(ai), sketch={"rooms": []})
    assert r.status_code == 200 and "skizze" not in ai.calls[0]["prompt"]


def test_unknown_room_in_sketch_is_422():
    bad = {"rooms": [box("gibtsnicht", 0, 0, 3, 3)]}
    r = post(client(FakeAI(json.dumps(FOUR))), sketch=bad)
    assert r.status_code == 422 and "gibtsnicht" in r.json()["error"]


def test_sketch_too_big_for_the_plot_is_422_not_500():
    huge = {"rooms": [{**r, "xMm": r["xMm"] * 6, "yMm": r["yMm"] * 6, "widthMm": r["widthMm"] * 6,
                       "depthMm": r["depthMm"] * 6} for r in SKETCH["rooms"]]}
    r = post(client(FakeAI(json.dumps(FOUR))), sketch=huge)
    assert r.status_code == 422 and r.json()["error"]


def test_sketch_survives_an_ai_failure():
    class Broken(FakeAI):
        async def complete(self, *a, **k):
            raise ProviderError("Die KI ist gerade nicht erreichbar.")

    r = post(client(Broken("")), sketch=SKETCH)
    assert r.status_code == 200
    body = r.json()
    assert len(body["results"]) == 1 and body["results"][0]["concept"]["title"] == "Eure Skizze"
    assert any("KI" in d for d in body["dropped"])


def test_unholdable_neighbours_fall_back_to_wishes():
    # Das WC soll an Wohnen, beiden Büros und der Küche liegen: Als Pflicht geht das nicht.
    crowded = {"rooms": [
        box("wohnen", 3, 0, 6, 3), box("buero-1", 0, 3, 3, 3), box("wc", 3, 3, 1.5, 1.5),
        box("buero-2", 4.5, 3, 3, 3), box("kueche", 3, 4.5, 1.5, 3), box("diele", 0, 6, 3, 3),
    ]}
    r = post(client(FakeAI(json.dumps(FOUR))), sketch=crowded).json()["results"][0]
    assert r["concept"]["title"] == "Eure Skizze"
    assert r["status"] == "OK" and "Nicht alle Nachbarschaften" in r["message"]


def test_sketch_room_coordinates_are_bounded():
    with pytest.raises(ValueError):
        SketchRoom(id="a", x_mm=200_000, y_mm=0, width_mm=1000, depth_mm=1000)
    with pytest.raises(ValueError):
        SketchRoom(id="a", x_mm=0, y_mm=0, width_mm=200_000, depth_mm=1000)
    Sketch(rooms=[SketchRoom(id="a", x_mm=-100_000, y_mm=100_000, width_mm=100_000, depth_mm=1000)])


SPARSE = {
    "A: Wohnen rechts, Küche darunter, WC oberhalb der Diele": {"rooms": [
        box("diele", 4, 3, 2.5, 4), box("wohnen", 6.5, 3, 5, 4),
        box("kueche", 6.5, 7, 4, 3), box("wc", 4, 1.5, 2.5, 1.5)]},
    # Küche rechts der Diele und Wohnen links davon ginge nicht: Wohnen und Küche müssen sich
    # nach dem Raumprogramm berühren (offene Verbindung, Pflicht), die Diele liegt dazwischen.
    "B: Wohnen links der Diele, Küche unter dem Wohnen, Büro rechts": {"rooms": [
        box("diele", 4, 3, 2.5, 4), box("wohnen", 0, 3, 4, 4),
        box("kueche", 0, 7, 4, 3), box("buero-1", 6.5, 3, 4, 4)]},
    "C: Wohnen unter der Diele, Büro links": {"rooms": [
        box("diele", 4, 0, 2.5, 3), box("wohnen", 4, 3, 5, 4), box("buero-1", 0.5, 0, 3.5, 3)]},
}


@pytest.mark.parametrize("name", list(SPARSE))
def test_sparse_sketch_keeps_its_directions_in_a_plain_house(name):
    sketch = SPARSE[name]
    r = post(client(FakeAI(json.dumps(FOUR))), sketch=sketch).json()["results"][0]
    assert r["concept"]["title"] == "Eure Skizze" and r["status"] == "OK"
    assert r["cutouts"] == [] and "vereinfacht" not in r["message"]
    assert_directions(r, sketch)


def test_sparse_sketch_with_one_oversized_room_gives_a_plain_rectangle():
    r = post(client(FakeAI(json.dumps(FOUR))), sketch={"rooms": [box("wohnen", 0, 0, 90, 90)]})
    assert r.status_code == 200
    first = r.json()["results"][0]
    assert first["concept"]["title"] == "Eure Skizze" and first["cutouts"] == []


def test_a_failing_sketch_build_does_not_cost_the_ideas(monkeypatch):
    def boom(*args, **kwargs):
        raise RuntimeError("kaputt")

    monkeypatch.setattr(main_mod, "near_layout", boom)
    r = post(client(FakeAI(json.dumps(FOUR))), sketch=SKETCH)
    assert r.status_code == 200
    body = r.json()
    assert len(body["results"]) >= 3
    assert all(x["concept"]["title"] != "Eure Skizze" for x in body["results"])
    assert any("Eure Skizze" in d for d in body["dropped"])
