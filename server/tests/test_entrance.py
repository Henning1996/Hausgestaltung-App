"""Haustür-Seite (Diele an eine gewählte Hausseite) und Haus um 90° drehen."""

from hausplaner.ai.prompts import program_block
from hausplaner.engine.compass import Direction, EnvSide
from hausplaner.engine.concept import Concept, resolve, turned
from hausplaner.model.schema import Priority, RoomProgram
from tests.test_api_refine import CONCEPT, LAYOUT_JSON, PROGRAM, PROGRAM_JSON, client, post


def with_entrance(side: str) -> RoomProgram:
    return RoomProgram.model_validate(PROGRAM_JSON | {"entranceSide": side})


def test_program_accepts_entrance_side():
    assert PROGRAM.entrance_side is None
    assert with_entrance("left").entrance_side == EnvSide.LEFT


def test_resolve_puts_hallway_on_entrance_side():
    concept = Concept.model_validate(CONCEPT | {"facade": [
        {"roomId": "diele", "side": "N"}, {"roomId": "wohnen", "side": "S"},
    ]})
    program = with_entrance("left")
    resolved = resolve(concept, program, anchor=program.envelope, keep_position=False)
    rules = {(r.room_id, r.side, r.priority) for r in resolved.facade}
    assert ("diele", EnvSide.LEFT, Priority.REQUIRED) in rules
    assert [r for r in resolved.facade if r.room_id == "diele"].__len__() == 1
    assert any(r.room_id == "wohnen" for r in resolved.facade)


def test_refine_places_hallway_on_entrance_side():
    for side, check in [
        ("left", lambda room, env: room["xMm"] == env["xMm"]),
        ("bottom", lambda room, env: room["yMm"] + room["depthMm"] == env["yMm"] + env["depthMm"]),
    ]:
        r = post(client(None), program=PROGRAM_JSON | {"entranceSide": side})
        assert r.status_code == 200, r.text
        body = r.json()
        assert body["status"] == "OK"
        diele = next(x for x in body["candidates"][0]["layout"]["rooms"] if x["id"] == "diele")
        assert check(diele, body["envelope"]), side


def test_prompt_tells_ai_the_entrance_side():
    text = program_block(with_entrance("bottom"), "")
    assert '"haustuerSeite":"S"' in text
    assert "haustuerSeite" not in program_block(PROGRAM, "")


def test_turned_concept_swaps_sides_and_rotates_details():
    concept = Concept.model_validate(CONCEPT | {
        "cutouts": [{"xMm": 8000, "yMm": 0, "widthMm": 4000, "depthMm": 3000}],
        "facade": [{"roomId": "wohnen", "side": "N"}],
    })
    t = turned(concept)
    assert (t.envelope_width_mm, t.envelope_depth_mm) == (10000, 12000)
    # Aussparung oben rechts wandert im Uhrzeigersinn nach unten rechts.
    c = t.cutouts[0]
    assert (c.x_mm, c.y_mm, c.width_mm, c.depth_mm) == (7000, 8000, 3000, 4000)
    assert t.facade[0].side == Direction.E
    four = concept
    for _ in range(4):
        four = turned(four)
    assert four == concept


def test_refine_turn_rotates_the_house():
    r = post(client(None), turn=1)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["status"] == "OK"
    env = body["envelope"]
    assert (env["widthMm"], env["depthMm"]) == (10000, 12000)
    assert (body["concept"]["envelopeWidthMm"], body["concept"]["envelopeDepthMm"]) == (10000, 12000)
    rooms = body["candidates"][0]["layout"]["rooms"]
    assert {x["id"] for x in rooms} == {x["id"] for x in LAYOUT_JSON["rooms"]}
    for room in rooms:
        assert env["xMm"] <= room["xMm"] and room["xMm"] + room["widthMm"] <= env["xMm"] + env["widthMm"]
        assert env["yMm"] <= room["yMm"] and room["yMm"] + room["depthMm"] <= env["yMm"] + env["depthMm"]
    assert any("gedreht" in note for note in body["notes"])


def test_refine_turn_that_does_not_fit_the_plot_is_explained():
    plot = PROGRAM_JSON["plot"] | {"depthMm": 10500}
    r = post(client(None), program=PROGRAM_JSON | {"plot": plot}, turn=1)
    assert r.status_code == 400
    assert "passt nicht aufs Grundstück" in r.text
