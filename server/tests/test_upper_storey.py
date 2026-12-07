"""Obergeschoss: Treppe im Erdgeschoss, oben derselbe Umriss, Treppe übereinander."""

import pytest

from hausplaner.engine import storeys
from hausplaner.engine.circulation import unreachable
from hausplaner.engine.geometry import overlap_area_mm2
from hausplaner.engine.solver import SolveStatus, solve
from hausplaner.engine.storeys import add_upper, footprint
from hausplaner.engine.validate import CheckStatus, validate
from hausplaner.model.schema import Layout, PlacedRoom, Rect, RoomProgram


def _room(rid, rtype, area, storey=0, min_w=2000, tol=10, priority="required"):
    return {"id": rid, "name": rid, "type": rtype, "storey": storey, "targetAreaM2": area,
            "areaTolerancePct": tol, "minWidthMm": min_w, "priority": priority}


def _program(upper=True, envelope=(9000, 8000)) -> RoomProgram:
    rooms = [
        _room("diele", "hallway", 8, min_w=1500),
        _room("wohnen", "living", 30, min_w=3500),
        _room("kueche", "kitchen", 14),
        _room("wc", "wc", 3, min_w=1000, tol=20),
        _room("treppe", "stairs", 5, tol=0),
    ]
    rels = [{"from": "treppe", "to": "diele", "type": "adjacent", "priority": "required"}]
    if upper:
        rooms += [
            _room("treppe-og", "stairs", 5, storey=1, tol=0),
            _room("flur-og", "hallway", 7, storey=1, min_w=1000, tol=30),
            _room("schlafen", "bedroom", 16, storey=1),
            _room("kind", "child", 13, storey=1),
            _room("bad", "bath", 9, storey=1),
        ]
        rels.append({"from": "flur-og", "to": "treppe-og", "type": "adjacent", "priority": "required"})
    return RoomProgram.model_validate({
        "schemaVersion": "1.0",
        "plot": {"widthMm": 20000, "depthMm": 25000, "northDegrees": 0},
        "envelope": {"xMm": 3000, "yMm": 4000, "widthMm": envelope[0], "depthMm": envelope[1]},
        "rooms": rooms, "relationships": rels,
    })


def _rect(r):
    return (r.x_mm, r.y_mm, r.width_mm, r.depth_mm)


def _status(report, rule):
    return {r.status for r in report.results if r.rule_id == rule}


def _solved():
    program = _program()
    result = solve(program, candidates=1, time_limit_s=8)
    assert result.status == SolveStatus.OK
    return program, result.candidates[0]


def test_footprint_of_l_shape_gives_bbox_and_cutout():
    rooms = [
        PlacedRoom(id="a", x_mm=0, y_mm=0, width_mm=6000, depth_mm=4000),
        PlacedRoom(id="b", x_mm=0, y_mm=4000, width_mm=3000, depth_mm=3000),
    ]
    bbox, cutouts = footprint(rooms, 500)
    assert _rect(bbox) == (0, 0, 6000, 7000)
    assert sum(c.area_m2 for c in cutouts) == 9.0
    assert all(overlap_area_mm2(c, r) == 0 for c in cutouts for r in rooms)


def test_ground_floor_contains_stairs_next_to_hallway():
    program, cand = _solved()
    placed = {r.id: r for r in cand.layout.rooms}
    assert (placed["treppe"].width_mm, placed["treppe"].depth_mm) in {(2000, 2500), (2500, 2000)}
    assert all(r.storey == 0 for r in cand.layout.rooms)


def test_add_upper_places_all_upper_rooms_inside_ground_footprint():
    program, cand = _solved()
    merged, note = add_upper(program, cand, time_limit_s=10)
    assert note == ""
    upper = [r for r in merged.layout.rooms if r.storey == 1]
    assert {r.id for r in upper} == {"treppe-og", "flur-og", "schlafen", "kind", "bad"}
    ground = [r for r in merged.layout.rooms if r.storey == 0]
    for room in upper:
        covered = sum(overlap_area_mm2(room, g) for g in ground)
        assert covered == room.width_mm * room.depth_mm, room.id
    assert merged.report.valid


def test_stairs_lie_exactly_above_each_other():
    program, cand = _solved()
    merged, _ = add_upper(program, cand, time_limit_s=10)
    placed = {r.id: r for r in merged.layout.rooms}
    assert _rect(placed["treppe"]) == _rect(placed["treppe-og"])
    assert _status(merged.report, "stairs.aligned") == {CheckStatus.PASS}


def test_upper_rooms_fill_the_footprint():
    program, cand = _solved()
    merged, _ = add_upper(program, cand, time_limit_s=10)
    ground = sum(r.area_m2 for r in merged.layout.rooms if r.storey == 0)
    upper = sum(r.area_m2 for r in merged.layout.rooms if r.storey == 1)
    assert upper >= ground * 0.9
    assert _status(merged.report, "layout.connected") == {CheckStatus.PASS}


def test_without_upper_rooms_nothing_changes():
    program = _program(upper=False)
    result = solve(program, candidates=1, time_limit_s=8)
    merged, note = add_upper(program, result.candidates[0], time_limit_s=5)
    assert merged == result.candidates[0]
    assert note == ""


def test_upper_rooms_without_stairs_are_not_planned_and_say_why():
    program = _program()
    rooms = [r for r in program.rooms if r.type != "stairs"]
    program = program.model_copy(update={"rooms": rooms, "relationships": []})
    result = solve(program, candidates=1, time_limit_s=8)
    merged, note = add_upper(program, result.candidates[0], time_limit_s=5)
    assert all(r.storey == 0 for r in merged.layout.rooms)
    assert "Treppe" in note


def test_upper_storey_far_too_big_is_not_planned_and_says_why():
    program = _program()
    rooms = [r.model_copy(update={"target_area_m2": 40.0}) if r.id == "schlafen" else r
             for r in program.rooms]
    rooms.append(rooms[-1].model_copy(update={"id": "gast", "target_area_m2": 30.0}))
    program = program.model_copy(update={"rooms": rooms})
    result = solve(program, candidates=1, time_limit_s=8)
    merged, note = add_upper(program, result.candidates[0], time_limit_s=5)
    assert all(r.storey == 0 for r in merged.layout.rooms)
    assert "Obergeschoss" in note and "m²" in note


def _manual_layout(**override) -> tuple[RoomProgram, Layout]:
    program = _program(envelope=(8000, 8000))
    rooms = {
        "diele": (3000, 4000, 2000, 4000, 0), "treppe": (5000, 4000, 2000, 2500, 0),
        "wohnen": (7000, 4000, 4000, 8000, 0), "kueche": (3000, 8000, 4000, 3500, 0),
        "wc": (5000, 6500, 2000, 1500, 0),
        "treppe-og": (5000, 4000, 2000, 2500, 1), "flur-og": (3000, 4000, 2000, 4000, 1),
        "schlafen": (7000, 4000, 4000, 4000, 1), "kind": (7000, 8000, 4000, 3500, 1),
        "bad": (3000, 8000, 4000, 2500, 1),
    }
    rooms.update(override)
    return program, Layout(rooms=[
        PlacedRoom(id=i, x_mm=x, y_mm=y, width_mm=w, depth_mm=d, storey=s)
        for i, (x, y, w, d, s) in rooms.items()
    ])


def test_validator_fails_when_stairs_are_not_above_each_other():
    program, layout = _manual_layout(**{"treppe-og": (5000, 6500, 2000, 2500, 1),
                                        "bad": (3000, 9000, 4000, 2500, 1)})
    report = validate(program, layout)
    assert CheckStatus.FAIL in _status(report, "stairs.aligned")


def test_validator_fails_when_upper_room_overhangs_ground_floor():
    program, layout = _manual_layout(bad=(3000, 9500, 4000, 2500, 1))
    report = validate(program, layout)
    assert CheckStatus.FAIL in _status(report, "storey.footprint")


def test_validator_accepts_bigger_upper_rooms_but_not_smaller():
    program, layout = _manual_layout(schlafen=(7000, 4000, 4000, 4500, 1),
                                     kind=(7000, 8500, 4000, 3000, 1))
    report = validate(program, layout)
    area = {r.element_ids[0]: r.status for r in report.results if r.rule_id == "area.target"}
    assert area["schlafen"] == CheckStatus.PASS      # 18 m² statt 16: oben darf größer
    assert area["kind"] == CheckStatus.PASS          # 12 m² statt 13: in der Toleranz
    program, layout = _manual_layout(kind=(7000, 8000, 4000, 2500, 1))
    report = validate(program, layout)
    area = {r.element_ids[0]: r.status for r in report.results if r.rule_id == "area.target"}
    assert area["kind"] == CheckStatus.FAIL          # 10 m² statt 13


def test_validator_reports_missing_upper_room_once_upper_storey_is_planned():
    program, layout = _manual_layout()
    layout = Layout(rooms=[r for r in layout.rooms if r.id != "bad"])
    report = validate(program, layout)
    present = {r.element_ids[0]: r.status for r in report.results if r.rule_id == "room.present"}
    assert present["bad"] == CheckStatus.FAIL


def test_validator_warns_about_unused_upper_area():
    # Wohnen liegt an der Diele, oben hängen Bad, Schlafen und Kind am Flur (Laufwege gehen auf).
    program, layout = _manual_layout(
        kueche=(7000, 4500, 4000, 3500, 0), wohnen=(3000, 8000, 8000, 4000, 0),
        **{"flur-og": (5000, 6500, 2000, 3500, 1)},
        bad=(3000, 4000, 2000, 4500, 1), schlafen=(7000, 4500, 4000, 4000, 1),
        kind=(7000, 8500, 4000, 3500, 1),
    )
    report = validate(program, layout)
    # oben bleiben über Wohnen 2 × 3,5 m und 2 × 2 m leer → Warnung, kein Fehler
    assert _status(report, "storey.footprint") == {CheckStatus.WARNING}
    assert report.valid


def test_solver_can_place_a_given_storey():
    program = _program()
    sub = program.model_copy(update={"envelope": Rect(x_mm=3000, y_mm=4000, width_mm=8000, depth_mm=7000)})
    result = solve(sub, candidates=1, time_limit_s=8, storey=1,
                   fixed={"treppe-og": Rect(x_mm=3000, y_mm=4000, width_mm=2000, depth_mm=2500)})
    assert result.status == SolveStatus.OK
    rooms = result.candidates[0].layout.rooms
    assert {r.storey for r in rooms} == {1}
    assert {r.id for r in rooms} == {"treppe-og", "flur-og", "schlafen", "kind", "bad"}


def _carport_program() -> RoomProgram:
    program = _program(envelope=(12000, 8000))
    rooms = [r.model_dump(by_alias=True) for r in program.rooms] + [_room("carport", "garage", 18, min_w=3000, tol=15)]
    return RoomProgram.model_validate({**program.model_dump(by_alias=True), "rooms": rooms})


def test_no_upper_storey_above_open_parking():
    program = _carport_program()
    result = solve(program, candidates=1, time_limit_s=10)
    assert result.status == SolveStatus.OK
    candidate, note = add_upper(program, result.candidates[0], time_limit_s=10, open_ids=["carport"])
    carport = next(r for r in candidate.layout.rooms if r.id == "carport")
    upper = [r for r in candidate.layout.rooms if r.storey == 1]
    assert upper, note
    assert all(overlap_area_mm2(r, carport) == 0 for r in upper)
    assert candidate.report.valid


def test_upper_rooms_shrink_back_when_enlarged_rooms_cannot_be_reached():
    program = _carport_program()
    result = solve(program, candidates=1, time_limit_s=10)
    assert result.status == SolveStatus.OK
    candidate, note = add_upper(program, result.candidates[0], time_limit_s=10, open_ids=["carport"])
    upper = [r for r in candidate.layout.rooms if r.storey == 1]
    assert upper, note
    assert unreachable(program, upper, 1) == []
    assert candidate.report.valid
    assert "Im Obergeschoss bleibt Platz frei" in note
    assert note.count("Im Obergeschoss bleibt Platz frei") == 1


def test_upper_scale_ladder_is_not_used_when_full_scale_works():
    program = _program()
    result = solve(program, candidates=1, time_limit_s=10)
    assert result.status == SolveStatus.OK
    candidate, note = add_upper(program, result.candidates[0], time_limit_s=10)
    assert note == ""
    upper = [r for r in candidate.layout.rooms if r.storey == 1]
    assert {r.id for r in upper} == {"treppe-og", "flur-og", "schlafen", "kind", "bad"}
    assert candidate.report.valid


def test_upper_scale_ladder_respects_time_budget(monkeypatch):
    program = _carport_program()
    result = solve(program, candidates=1, time_limit_s=10)
    assert result.status == SolveStatus.OK
    clock = [0.0]
    calls = []

    class _Infeasible:
        status = SolveStatus.INFEASIBLE
        candidates = []

    def fake_solve_filled(sub, *, time_limit_s, fallback_s, **options):
        calls.append((time_limit_s, fallback_s, max(r.target_area_m2 for r in sub.rooms)))
        clock[0] += 4.0
        return _Infeasible()

    monkeypatch.setattr(storeys, "solve_filled", fake_solve_filled)
    monkeypatch.setattr(storeys.time, "monotonic", lambda: clock[0])
    candidate, note = add_upper(program, result.candidates[0], time_limit_s=10, open_ids=["carport"])
    # Jeder Versuch bekommt nur die Restzeit: 10 s, dann 6 s, dann 2 s – nie mehr als insgesamt 10 s.
    assert [c[1] for c in calls] == [10.0, 6.0, 2.0]
    assert [c[0] for c in calls] == [5.0, 3.0, 1.0]
    assert calls[0][2] > calls[1][2] > calls[2][2]
    assert not [r for r in candidate.layout.rooms if r.storey == 1]
    assert "nicht anordnen" in note

    clock[0] = 0.0
    calls.clear()

    def slow(sub, *, time_limit_s, fallback_s, **options):
        calls.append(fallback_s)
        clock[0] += 9.99
        return _Infeasible()

    monkeypatch.setattr(storeys, "solve_filled", slow)
    add_upper(program, result.candidates[0], time_limit_s=10, open_ids=["carport"])
    assert len(calls) == 1  # danach bleiben weniger als MIN_RUN_S übrig


def test_free_space_note_appears_once_when_ladder_follows_a_large_surplus(monkeypatch):
    program = _program()
    monkeypatch.setattr(storeys, "MAX_GROW", 1.05)  # die Räume oben füllen das Erdgeschoss nicht ganz
    result = solve(program, candidates=1, time_limit_s=10)
    assert result.status == SolveStatus.OK
    real = storeys.solve_filled
    calls = []

    def first_fails(sub, **options):
        calls.append(1)
        if len(calls) == 1:
            return type("R", (), {"status": SolveStatus.INFEASIBLE, "candidates": []})()
        return real(sub, **options)

    monkeypatch.setattr(storeys, "solve_filled", first_fails)
    candidate, note = add_upper(program, result.candidates[0], time_limit_s=20)
    assert len(calls) >= 2
    assert [r for r in candidate.layout.rooms if r.storey == 1]
    assert note.count("Im Obergeschoss bleibt Platz frei") == 1
    assert "brauchen nur" in note and "käme man nicht in jedes Zimmer" in note
