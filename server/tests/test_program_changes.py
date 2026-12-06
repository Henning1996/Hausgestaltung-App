"""Anpassen per Knopf: Die App ändert das Raumprogramm (Raum dazu, weg, größer, kleiner).
Das Konzept muss dazu passen – verwaiste Raumbezüge fallen weg, die Hausgröße zieht mit."""

from hausplaner.engine.budget import ENVELOPE_REJECT_ABOVE, ground_area_m2
from hausplaner.engine.concept import Concept, adapt_to_program, resolve, shape_of
from hausplaner.model.schema import HouseShape, RoomRequirement
from tests.test_api_refine import CONCEPT, LAYOUT_JSON, PROGRAM, client, post

BASE = Concept.model_validate(CONCEPT)


def net_m2(concept: Concept) -> float:
    r = resolve(concept, PROGRAM.model_copy(update={"rooms": []}), anchor=PROGRAM.envelope, keep_position=False)
    return r.envelope.area_m2 - sum(c.area_m2 for c in r.cutouts)


def with_rooms(rooms):
    return PROGRAM.model_copy(update={"rooms": rooms, "relationships": [
        r for r in PROGRAM.relationships if {r.from_id, r.to_id} <= {x.id for x in rooms}
    ]})


def extra_room(area: float) -> RoomRequirement:
    return RoomRequirement.model_validate({
        "id": "gast", "name": "Gast", "type": "bedroom", "storey": 0,
        "targetAreaM2": area, "areaTolerancePct": 10, "minWidthMm": 2500, "priority": "required",
    })


def test_small_change_keeps_envelope():
    rooms = [r.model_copy(update={"target_area_m2": r.target_area_m2 + 1}) if i == 0 else r
             for i, r in enumerate(PROGRAM.rooms)]
    adapted, resized = adapt_to_program(BASE, with_rooms(rooms))
    assert not resized and adapted == BASE


def test_added_room_grows_envelope():
    missing = 120 - ground_area_m2(PROGRAM)
    program = with_rooms([*PROGRAM.rooms, extra_room(missing + 12)])
    adapted, resized = adapt_to_program(BASE, program)
    ground = ground_area_m2(program)
    assert resized
    assert ground <= net_m2(adapted) <= ground * ENVELOPE_REJECT_ABOVE
    assert adapted.envelope_width_mm % 500 == 0 and adapted.envelope_depth_mm % 500 == 0


def test_removed_rooms_shrink_envelope():
    rooms = sorted(PROGRAM.rooms, key=lambda r: r.target_area_m2)
    kept = []
    for room in rooms:
        if sum(r.target_area_m2 for r in kept) + room.target_area_m2 > 120 / 1.4:
            break
        kept.append(room)
    program = with_rooms(kept)
    adapted, resized = adapt_to_program(BASE, program)
    ground = ground_area_m2(program)
    assert resized
    assert ground <= net_m2(adapted) <= ground * ENVELOPE_REJECT_ABOVE


def test_l_shape_stays_l_when_scaled():
    concept = Concept.model_validate(CONCEPT | {"cutouts": [
        {"xMm": 8000, "yMm": 0, "widthMm": 4000, "depthMm": 3000}
    ]})
    program = with_rooms([*PROGRAM.rooms, extra_room(40)])
    adapted, resized = adapt_to_program(concept, program)
    assert resized
    resolved = resolve(adapted, program, anchor=PROGRAM.envelope, keep_position=False)
    assert shape_of(resolved) == HouseShape.L


def test_orphaned_room_references_are_dropped():
    gone = PROGRAM.rooms[0].id
    other = PROGRAM.rooms[1].id
    concept = Concept.model_validate(CONCEPT | {
        "facade": [{"roomId": gone, "side": "N"}, {"roomId": other, "side": "S"}],
        "relationships": [{"from": gone, "to": other, "type": "adjacent", "priority": "preferred"}],
    })
    adapted, _ = adapt_to_program(concept, with_rooms(PROGRAM.rooms[1:]))
    assert [w.room_id for w in adapted.facade] == [other]
    assert adapted.relationships == []


def test_refine_with_removed_room():
    gone = PROGRAM.rooms[-1].id
    program = with_rooms(PROGRAM.rooms[:-1])
    concept = CONCEPT | {"facade": [{"roomId": gone, "side": "N"}]}
    r = post(client(None), program=program.model_dump(mode="json", by_alias=True), concept=concept)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["status"] == "OK"
    assert gone not in {room["id"] for room in body["candidates"][0]["layout"]["rooms"]}
    assert gone in {room["id"] for room in LAYOUT_JSON["rooms"]}


def test_refine_with_added_room_resizes_house_and_says_so():
    missing = 120 - ground_area_m2(PROGRAM)
    program = with_rooms([*PROGRAM.rooms, extra_room(missing + 12)])
    r = post(client(None), program=program.model_dump(mode="json", by_alias=True))
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["status"] == "OK"
    assert "gast" in {room["id"] for room in body["candidates"][0]["layout"]["rooms"]}
    assert any("Hausgröße" in note for note in body["notes"])
    assert body["concept"]["envelopeWidthMm"] * body["concept"]["envelopeDepthMm"] > 120e6
