"""Garage/Carport als Raum am Haus, zur Einfahrt hin."""

from hausplaner.ai.prompts import program_block
from hausplaner.engine.compass import EnvSide
from hausplaner.engine.concept import Concept, resolve
from hausplaner.model.schema import Priority, RoomProgram
from tests.test_api_refine import CONCEPT, PINNED_JSON, PROGRAM_JSON, client, post

GARAGE = {
    "id": "garage", "name": "Garage", "type": "garage", "storey": 0, "targetAreaM2": 18,
    "areaTolerancePct": 15, "minWidthMm": 3000, "priority": "required",
}


def with_garage(**extra) -> dict:
    return PROGRAM_JSON | {"rooms": [*PROGRAM_JSON["rooms"], GARAGE]} | extra


def test_garage_is_a_room_type_and_side_is_accepted():
    program = RoomProgram.model_validate(with_garage(garageSide="bottom"))
    assert program.garage_side == EnvSide.BOTTOM
    assert any(r.type == "garage" for r in program.rooms)


def test_resolve_prefers_the_garage_side_over_ai_wishes():
    program = RoomProgram.model_validate(with_garage(garageSide="bottom"))
    concept = Concept.model_validate(CONCEPT | {"envelopeWidthMm": 13000, "envelopeDepthMm": 10000, "facade": [
        {"roomId": "garage", "side": "N"},
    ]})
    resolved = resolve(concept, program, anchor=program.envelope, keep_position=False)
    rules = [(r.side, r.priority) for r in resolved.facade if r.room_id == "garage"]
    assert rules == [(EnvSide.BOTTOM, Priority.PREFERRED)]


def test_prompt_names_the_garage_side_only_when_there_is_a_garage():
    with_g = RoomProgram.model_validate(with_garage(garageSide="bottom"))
    without = RoomProgram.model_validate(PROGRAM_JSON | {"garageSide": "bottom"})
    assert "garageSeite" in program_block(with_g, "")
    assert "garageSeite" not in program_block(without, "")


def test_refine_places_the_garage_at_the_wanted_house_side():
    # Fester Ausgangsstand: Diele und Hauswirtschaft reichen weit genug nach unten.
    r = post(client(None), program=with_garage(garageSide="bottom"), layout=PINNED_JSON)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["status"] == "OK", body
    layout = body["candidates"][0]["layout"]["rooms"]
    garage = next(x for x in layout if x["id"] == "garage")
    bottom = max(x["yMm"] + x["depthMm"] for x in layout if x["storey"] == 0)
    assert garage["yMm"] + garage["depthMm"] == bottom
