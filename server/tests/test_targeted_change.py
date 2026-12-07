"""Gezielte Änderung: Was nicht betroffen ist, bleibt, wo es ist."""

from hausplaner import main as main_mod
from hausplaner.engine.budget import ground_area_m2
from hausplaner.engine.concept import Concept, adapt_to_program
from hausplaner.engine.solver import SolveStatus, solve
from hausplaner.main import RefineRequest, _affected_rooms
from tests.test_api_refine import CONCEPT, ENVELOPE_JSON, LAYOUT, LAYOUT_JSON, PROGRAM, client, post
from tests.test_program_changes import extra_room, with_rooms

BASE = Concept.model_validate(CONCEPT)


def _rel(layout: dict, envelope: dict) -> dict[str, tuple]:
    return {
        r["id"]: (r["xMm"] - envelope["xMm"], r["yMm"] - envelope["yMm"], r["widthMm"], r["depthMm"])
        for r in layout["rooms"]
    }


def _moved(body: dict, more_than_mm: int) -> list[str]:
    """Räume, deren Lage im Haus oder Maße sich um mehr als `more_than_mm` geändert haben."""
    old = _rel(LAYOUT_JSON, ENVELOPE_JSON)
    new = _rel(body["candidates"][0]["layout"], body["envelope"])
    return sorted(
        rid for rid in old
        if rid in new and max(abs(a - b) for a, b in zip(old[rid], new[rid])) > more_than_mm
    )


def _bigger(room_id: str, plus_m2: float):
    return with_rooms([
        r.model_copy(update={"target_area_m2": r.target_area_m2 + plus_m2}) if r.id == room_id else r
        for r in PROGRAM.rooms
    ])


def _request(program, concept=BASE) -> RefineRequest:
    return RefineRequest(program=program, concept=concept, envelope=PROGRAM.envelope, layout=LAYOUT)


def test_solver_with_stay_zero_returns_the_previous_layout():
    result = solve(PROGRAM, candidates=1, time_limit_s=4, near=LAYOUT, stay=0)
    assert result.status == SolveStatus.OK
    assert {r.id: (r.x_mm, r.y_mm, r.width_mm, r.depth_mm) for r in result.candidates[0].layout.rooms} == {
        r.id: (r.x_mm, r.y_mm, r.width_mm, r.depth_mm) for r in LAYOUT.rooms
    }


def test_affected_rooms_are_the_changed_and_the_new_ones():
    assert _affected_rooms(_request(PROGRAM), BASE, BASE) == set()
    assert _affected_rooms(_request(_bigger("wohnen", 6)), BASE, BASE) == {"wohnen"}
    added = with_rooms([*PROGRAM.rooms, extra_room(10)])
    assert _affected_rooms(_request(added), BASE, BASE) == {"gast"}


def test_hall_that_grew_within_its_extra_room_is_not_affected():
    program = with_rooms([
        r.model_copy(update={"target_area_m2": 8}) if r.id == "diele" else r
        for r in PROGRAM.rooms
    ])
    rooms = [
        r.model_copy(update={"width_mm": 3000, "depth_mm": 4000}) if r.id == "diele" else r
        for r in LAYOUT.rooms
    ]  # 12 m² bei Ziel 8 m²: innerhalb der +60 % der Diele
    request = RefineRequest(
        program=program, concept=BASE, envelope=PROGRAM.envelope, layout=LAYOUT.model_copy(update={"rooms": rooms})
    )
    assert "diele" not in _affected_rooms(request, BASE, BASE)


def test_affected_rooms_include_new_facade_and_relationship_wishes():
    changed = Concept.model_validate({
        **CONCEPT,
        "facade": [{"roomId": "kueche", "side": "E", "priority": "preferred"}],
        "relationships": [{"from": "diele", "to": "buero-1", "type": "adjacent", "priority": "preferred"}],
    })
    assert _affected_rooms(_request(PROGRAM, changed), BASE, changed) == {"kueche", "diele", "buero-1"}
    # Was schon im alten Konzept stand, ist keine Änderung.
    assert _affected_rooms(_request(PROGRAM, changed), changed, changed) == set()


def test_small_overflow_grows_only_one_side():
    program = with_rooms([*PROGRAM.rooms, extra_room(120 - ground_area_m2(PROGRAM) + 4)])
    adapted, resized = adapt_to_program(BASE, program)
    assert resized
    sizes = (adapted.envelope_width_mm, adapted.envelope_depth_mm)
    assert sizes in {(12500, 10000), (12000, 10500)}


def test_bigger_living_room_leaves_the_other_rooms_in_place():
    r = post(client(None), program=_bigger("wohnen", 6).model_dump(mode="json", by_alias=True))
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["status"] == "OK" and body["candidates"][0]["report"]["valid"]
    assert _moved(body, 500) == []


def test_added_room_moves_the_others_at_most_a_little():
    program = with_rooms([*PROGRAM.rooms, extra_room(120 - ground_area_m2(PROGRAM) + 12)])
    body = post(client(None), program=program.model_dump(mode="json", by_alias=True)).json()
    assert body["status"] == "OK" and body["candidates"][0]["report"]["valid"]
    assert any(room["id"] == "gast" for room in body["candidates"][0]["layout"]["rooms"])
    assert _moved(body, 1500) == []


def test_turned_house_is_solved_freely(monkeypatch):
    seen = []
    real = main_mod.solve_filled

    def spy(program, **options):
        seen.append(options.get("stay"))
        return real(program, **options)

    monkeypatch.setattr(main_mod, "solve_filled", spy)
    assert post(client(None), turn=1).status_code == 200
    assert seen == [None]


def test_gentle_step_is_given_up_when_the_new_facade_wish_is_not_met(monkeypatch):
    seen = []
    real = main_mod.solve_filled

    def spy(program, **options):
        seen.append(options.get("stay"))
        return real(program, **options)

    monkeypatch.setattr(main_mod, "solve_filled", spy)
    monkeypatch.setattr(main_mod, "_new_facade_met", lambda *args: False)
    assert post(client(None)).status_code == 200
    assert seen == list(main_mod.REFINE_STAY_STEPS)
