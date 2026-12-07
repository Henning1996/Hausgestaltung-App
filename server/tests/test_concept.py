import json

import pytest

from hausplaner.engine.compass import Direction
from hausplaner.engine.concept import (
    Concept,
    ConceptError,
    extract_json,
    parse_concepts,
    resolve,
    room_sides,
)
from hausplaner.engine.solver import FacadeRule
from hausplaner.model.schema import Layout, PlacedRoom, Priority, Rect, RoomProgram


def make_program(north: float = 0, plot=(20000, 20000)) -> RoomProgram:
    return RoomProgram.model_validate(
        {
            "schemaVersion": "1.0",
            "plot": {"widthMm": plot[0], "depthMm": plot[1], "northDegrees": north},
            "envelope": {"xMm": 4000, "yMm": 5000, "widthMm": 12000, "depthMm": 10000},
            "rooms": [
                {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 50},
                {"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": 20},
                {"id": "buero", "name": "Büro", "type": "office", "targetAreaM2": 20},
                {"id": "schlafen", "name": "Schlafen", "type": "bedroom", "targetAreaM2": 14, "storey": 1},
            ],
            "relationships": [
                {"from": "wohnen", "to": "kueche", "type": "open_connection", "priority": "required"}
            ],
        }
    )


def concept_dict(i: int = 0, **over) -> dict:
    base = {
        "title": f"Idee {i}",
        "idea": "Eine Idee.",
        "envelope_width_mm": 9000 + 500 * i,
        "envelope_depth_mm": 10000,
        "cutouts": [],
        "facade": [],
        "relationships": [],
    }
    base.update(over)
    return base


def four(**over_last) -> dict:
    cs = [concept_dict(i) for i in range(4)]
    cs[3].update(over_last)
    return {"concepts": cs}


def test_parse_fenced_and_prose():
    text = "Hier sind die Ideen:\n```json\n" + json.dumps(four()) + "\n```\nViel Spaß"
    concepts, dropped = parse_concepts(extract_json(text), make_program())
    assert len(concepts) == 4
    assert dropped == []


def test_extract_json_invalid():
    with pytest.raises(ConceptError, match="kein gültiges JSON"):
        extract_json("Leider keine Antwort {kaputt")


def test_parse_accepts_camel_case():
    d = {"concepts": [{"title": "A", "idea": "x", "envelopeWidthMm": 12000, "envelopeDepthMm": 10000}]}
    concepts, _ = parse_concepts(d, make_program())
    assert concepts[0].envelope_width_mm == 12000


def test_missing_concepts_list():
    with pytest.raises(ConceptError, match="keine Ideen"):
        parse_concepts({"foo": 1}, make_program())
    with pytest.raises(ConceptError, match="keine Ideen"):
        parse_concepts({"concepts": "x"}, make_program())


def test_unknown_room_drops_only_that_concept():
    data = four(facade=[{"room_id": "sauna", "side": "S"}])
    concepts, dropped = parse_concepts(data, make_program())
    assert len(concepts) == 3
    assert len(dropped) == 1 and "sauna" in dropped[0]
    assert dropped[0].startswith("Idee „Idee 3“ verworfen")


def test_upper_floor_room_in_facade_dropped():
    data = four(facade=[{"room_id": "schlafen", "side": "S"}])
    concepts, dropped = parse_concepts(data, make_program())
    assert len(concepts) == 3 and "schlafen" in dropped[0]


def test_duplicates_dropped():
    data = {"concepts": [concept_dict(0), concept_dict(1, envelope_width_mm=9000, title="Zwilling")]}
    concepts, dropped = parse_concepts(data, make_program())
    assert [c.title for c in concepts] == ["Idee 0"]
    assert "gleicht Idee „Idee 0“" in dropped[0]


def test_title_too_long_dropped():
    concepts, dropped = parse_concepts(four(title="x" * 41), make_program())
    assert len(concepts) == 3 and len(dropped) == 1


def test_three_cutouts_dropped():
    cut = {"x_mm": 0, "y_mm": 0, "width_mm": 2000, "depth_mm": 2000}
    concepts, dropped = parse_concepts(four(cutouts=[cut] * 3), make_program())
    assert len(concepts) == 3 and len(dropped) == 1


def make_concept(**over) -> Concept:
    return Concept.model_validate(concept_dict(0, **over))


ANCHOR = Rect(x_mm=4000, y_mm=5000, width_mm=12000, depth_mm=10000)


def test_resolve_centers_and_snaps():
    c = make_concept(envelope_width_mm=9250, envelope_depth_mm=9800)
    r = resolve(c, make_program(), anchor=ANCHOR, keep_position=False)
    assert (r.envelope.width_mm, r.envelope.depth_mm) == (9500, 10000)
    assert abs(r.envelope.x_mm + r.envelope.width_mm / 2 - 10000) <= 250
    assert abs(r.envelope.y_mm + r.envelope.depth_mm / 2 - 10000) <= 250
    assert r.envelope.x_mm % 500 == 0 and r.envelope.y_mm % 500 == 0
    assert r.program.envelope == r.envelope


def test_resolve_pushes_into_plot():
    anchor = Rect(x_mm=14000, y_mm=0, width_mm=6000, depth_mm=6000)
    r = resolve(make_concept(), make_program(), anchor=anchor, keep_position=False)
    assert r.envelope.right <= 20000 and r.envelope.x_mm >= 0
    assert r.envelope.y_mm >= 0


def test_resolve_keep_position():
    r = resolve(make_concept(), make_program(), anchor=ANCHOR, keep_position=True)
    assert (r.envelope.x_mm, r.envelope.y_mm) == (4000, 5000)


def test_resolve_cutouts_absolute_and_validated():
    cut = {"x_mm": 5000, "y_mm": 0, "width_mm": 4000, "depth_mm": 3000}  # Ecke oben rechts
    r = resolve(make_concept(cutouts=[cut]), make_program(), anchor=ANCHOR, keep_position=True)
    assert r.cutouts == [Rect(x_mm=9000, y_mm=5000, width_mm=4000, depth_mm=3000)]
    out = {"x_mm": 7000, "y_mm": 0, "width_mm": 4000, "depth_mm": 3000}
    with pytest.raises(ConceptError, match="Aussparung"):
        resolve(make_concept(cutouts=[out]), make_program(), anchor=ANCHOR, keep_position=True)


def test_resolve_required_relationship_downgraded():
    rels = [
        {"from": "buero", "to": "kueche", "type": "adjacent", "priority": "required"},
        {"from": "kueche", "to": "wohnen", "type": "adjacent", "priority": "preferred"},
    ]
    c = make_concept(relationships=rels)
    r = resolve(c, make_program(), anchor=ANCHOR, keep_position=True)
    assert len(r.program.relationships) == 2  # Duplikat Küche/Wohnen entfällt
    assert r.program.relationships[0].priority == Priority.REQUIRED  # Programm zuerst
    assert r.program.relationships[1].from_id == "buero"
    assert r.program.relationships[1].priority == Priority.PREFERRED


def test_resolve_unknown_relationship_room():
    rels = [{"from": "buero", "to": "schlafen", "type": "adjacent", "priority": "preferred"}]
    with pytest.raises(ConceptError, match="schlafen"):
        resolve(make_concept(relationships=rels), make_program(), anchor=ANCHOR, keep_position=True)


def test_resolve_facade_uses_north():
    c = make_concept(facade=[{"room_id": "wohnen", "side": "N", "priority": "required"}])
    r = resolve(c, make_program(north=90), anchor=ANCHOR, keep_position=True)
    assert r.facade == [FacadeRule("wohnen", "right", Priority.REQUIRED)]


def test_resolve_facade_unknown_room():
    c = make_concept(facade=[{"room_id": "sauna", "side": "N"}])
    with pytest.raises(ConceptError, match="sauna"):
        resolve(c, make_program(), anchor=ANCHOR, keep_position=True)


def test_resolve_envelope_too_big_for_plot():
    c = make_concept(envelope_width_mm=25000)
    with pytest.raises(ConceptError, match="passt nicht aufs Grundstück"):
        resolve(c, make_program(), anchor=ANCHOR, keep_position=False)


@pytest.mark.parametrize("width,depth", [(200, 10000), (12000, 249), (1, 1)])
def test_resolve_envelope_too_small_is_concept_error(width, depth):
    c = make_concept(envelope_width_mm=width, envelope_depth_mm=depth)
    with pytest.raises(ConceptError, match="zu klein"):
        resolve(c, make_program(), anchor=ANCHOR, keep_position=False)


def test_room_sides():
    env = Rect(x_mm=0, y_mm=0, width_mm=10000, depth_mm=8000)
    layout = Layout(
        rooms=[
            PlacedRoom(id="a", x_mm=0, y_mm=0, width_mm=4000, depth_mm=4000),
            PlacedRoom(id="b", x_mm=4000, y_mm=4000, width_mm=4000, depth_mm=4000),
            PlacedRoom(id="c", x_mm=8000, y_mm=0, width_mm=500, depth_mm=500),
        ]
    )
    sides = room_sides(layout, env, 0)
    assert sides["a"] == [Direction.N, Direction.W]
    assert sides["b"] == [Direction.S]
    assert sides["c"] == []  # Überdeckung < 1000 mm
    assert room_sides(layout, env, 90)["a"] == [Direction.S, Direction.W]


def test_resolve_rejects_cutout_in_the_middle_of_an_edge():
    middle = {"x_mm": 3000, "y_mm": 0, "width_mm": 3000, "depth_mm": 3000}  # U-Form
    with pytest.raises(ConceptError, match="Ecke"):
        resolve(make_concept(cutouts=[middle]), make_program(), anchor=ANCHOR, keep_position=True)


def habit_program(relationships=()) -> RoomProgram:
    data = make_program().model_dump(mode="json", by_alias=True)
    data["rooms"] = [
        {"id": "diele", "name": "Diele", "type": "hallway", "targetAreaM2": 8},
        {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 30},
        {"id": "essen", "name": "Essen", "type": "dining", "targetAreaM2": 14},
        {"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": 12},
        {"id": "buero", "name": "Büro", "type": "office", "targetAreaM2": 10},
        {"id": "hwr", "name": "HWR", "type": "utility", "targetAreaM2": 8},
    ]
    data["relationships"] = list(relationships)
    return RoomProgram.model_validate(data)


def rel_set(resolved) -> set:
    return {
        (r.from_id, r.to_id, r.type.value, r.priority.value)
        for r in resolved.program.relationships
    }


def test_habits_fill_in_where_the_idea_is_silent():
    r = resolve(make_concept(), habit_program(), anchor=ANCHOR, keep_position=True)
    assert rel_set(r) == {
        ("wohnen", "essen", "open_connection", "preferred"),
        ("buero", "diele", "adjacent", "preferred"),
    }


def test_an_idea_overrules_the_habits():
    rels = [
        {"from": "wohnen", "to": "kueche", "type": "adjacent", "priority": "preferred"},
        {"from": "buero", "to": "wohnen", "type": "adjacent", "priority": "preferred"},
        {"from": "hwr", "to": "diele", "type": "adjacent", "priority": "preferred"},
    ]
    r = resolve(make_concept(relationships=rels), habit_program(), anchor=ANCHOR, keep_position=True)
    assert len(r.program.relationships) == 3  # nichts kommt dazu
