from itertools import combinations

import pytest

from hausplaner.engine.compass import EnvSide
from hausplaner.engine.geometry import overlap_area_mm2, shared_wall_mm
from hausplaner.engine.solver import FacadeRule, SolveStatus, solve
from hausplaner.fixtures import load_fixture
from hausplaner.model.schema import Priority, Rect, RoomProgram


def program() -> RoomProgram:
    return RoomProgram.model_validate(
        {
            "schemaVersion": "1.0",
            "plot": {"widthMm": 20000, "depthMm": 20000},
            "envelope": {"xMm": 0, "yMm": 0, "widthMm": 10000, "depthMm": 8000},
            "rooms": [
                {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 35},
                {"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": 12},
                {
                    "id": "buero",
                    "name": "Büro",
                    "type": "office",
                    "targetAreaM2": 12,
                    "priority": "preferred",
                },
            ],
            "relationships": [
                {"from": "wohnen", "to": "kueche", "type": "open_connection", "priority": "required"}
            ],
        }
    )


def program_with(rooms, envelope=(10000, 8000), relationships=()) -> RoomProgram:
    return RoomProgram.model_validate(
        {
            "schemaVersion": "1.0",
            "plot": {"widthMm": 30000, "depthMm": 30000},
            "envelope": {"xMm": 0, "yMm": 0, "widthMm": envelope[0], "depthMm": envelope[1]},
            "rooms": rooms,
            "relationships": list(relationships),
        }
    )


def geometry(layout):
    return sorted((r.id, r.x_mm, r.y_mm, r.width_mm, r.depth_mm, r.storey) for r in layout.rooms)


def test_small_program_gives_valid_candidates():
    result = solve(program())
    assert result.status == SolveStatus.OK
    assert len(result.candidates) >= 2
    assert all(c.report.valid for c in result.candidates)


def test_candidates_differ():
    result = solve(program())
    layouts = [geometry(c.layout) for c in result.candidates]
    assert len(layouts) >= 2
    for a, b in combinations(layouts, 2):
        assert a != b


def test_required_relationship_holds():
    result = solve(program())
    assert result.candidates
    for c in result.candidates:
        rooms = {r.id: r for r in c.layout.rooms}
        assert shared_wall_mm(rooms["wohnen"], rooms["kueche"]) >= 1000


def test_too_big_program_is_infeasible_with_reason():
    rooms = [
        {"id": f"raum-{i}", "name": f"Raum {i}", "type": "other", "targetAreaM2": 40}
        for i in range(3)
    ]
    result = solve(program_with(rooms))
    assert result.status == SolveStatus.INFEASIBLE
    assert result.candidates == []
    assert "120" in result.message
    assert "80" in result.message


def test_room_wider_than_envelope_reported_by_id():
    rooms = [
        {
            "id": "saal",
            "name": "Saal",
            "type": "living",
            "targetAreaM2": 30,
            "minWidthMm": 9000,
        }
    ]
    result = solve(program_with(rooms))
    assert result.status == SolveStatus.INFEASIBLE
    assert result.candidates == []
    assert "saal" in result.message


def big_program() -> RoomProgram:
    rooms = [
        {
            "id": f"raum-{i}",
            "name": f"Raum {i}",
            "type": "other",
            "targetAreaM2": 10 + (i % 5),
        }
        for i in range(12)
    ]
    relationships = [
        {"from": f"raum-{i}", "to": f"raum-{i + 1}", "type": "adjacent", "priority": "required"}
        for i in range(0, 11, 2)
    ] + [
        {"from": f"raum-{i}", "to": f"raum-{i + 3}", "type": "adjacent", "priority": "preferred"}
        for i in range(0, 9, 3)
    ]
    return program_with(rooms, envelope=(16000, 12000), relationships=relationships)


def test_timeout_is_not_infeasible():
    result = solve(big_program(), time_limit_s=0.001)
    assert result.status == SolveStatus.TIMEOUT
    assert result.candidates == []


def test_deterministic():
    first = solve(program(), seed=7)
    second = solve(program(), seed=7)
    assert [geometry(c.layout) for c in first.candidates] == [
        geometry(c.layout) for c in second.candidates
    ]
    assert first.candidates


def test_upper_storey_rooms_are_skipped_and_named():
    data = program().model_dump(by_alias=True)
    data["rooms"][2]["storey"] = 1
    result = solve(RoomProgram.model_validate(data))
    assert result.status == SolveStatus.OK
    assert "buero" in result.message
    for c in result.candidates:
        assert c.report.valid
        assert "buero" not in {r.id for r in c.layout.rooms}


def test_timeout_with_many_candidates_reports_limit():
    result = solve(big_program(), candidates=5, time_limit_s=0.01)
    assert result.status == SolveStatus.TIMEOUT
    assert "0,01 s" in result.message


def test_single_candidate_message_is_singular():
    result = solve(program(), candidates=1)
    assert result.message.startswith("1 Kandidat gefunden.")


def test_all_candidates_rejected_by_validator_is_internal_error(monkeypatch):
    import pytest

    from hausplaner.engine import solver as solver_mod
    from hausplaner.engine.validate import validate as real_validate

    def always_invalid(prog, layout, *a, **k):
        report = real_validate(prog, layout, *a, **k)
        return report.model_copy(update={"valid": False})

    monkeypatch.setattr(solver_mod, "validate", always_invalid)
    with pytest.raises(RuntimeError):
        solve(program(), candidates=1)


def _rel(a, b, priority="required"):
    return {"from": a, "to": b, "type": "open_connection", "priority": priority}


def test_skipped_upper_storey_rooms_reported():
    rooms = [
        {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 35},
        {"id": "bad-og", "name": "Bad", "type": "bath", "targetAreaM2": 8, "storey": 1},
    ]
    result = solve(program_with(rooms))
    assert result.status == SolveStatus.OK
    for c in result.candidates:
        assert c.report.valid is True
        hits = [r for r in c.report.results if r.rule_id == "room.present" and r.element_ids == ["bad-og"]]
        assert len(hits) == 1
        assert hits[0].status == "NOT_CHECKED"
        assert hits[0].message == "Obergeschoss wird noch nicht geplant."
        keys = [(r.rule_id, r.element_ids) for r in c.report.results]
        assert keys == sorted(keys)


def test_cross_storey_relationship_not_checked():
    rooms = [
        {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 35},
        {"id": "bad-og", "name": "Bad", "type": "bath", "targetAreaM2": 8, "storey": 1},
    ]
    result = solve(program_with(rooms, relationships=[_rel("wohnen", "bad-og")]))
    assert result.status == SolveStatus.OK
    for c in result.candidates:
        hits = [r for r in c.report.results if r.rule_id == "relationship"]
        assert len(hits) == 1
        assert hits[0].status == "NOT_CHECKED"
        assert hits[0].message == "Beziehung zwischen Geschossen wird noch nicht geprüft."
        assert c.report.valid is True


def test_preferred_room_without_size_is_dropped():
    rooms = [
        {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 35},
        {"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": 12},
        {
            "id": "buero",
            "name": "Büro",
            "type": "office",
            "targetAreaM2": 12,
            "priority": "preferred",
            "minWidthMm": 50000,
        },
    ]
    result = solve(program_with(rooms, relationships=[_rel("wohnen", "kueche"), _rel("kueche", "buero", "preferred")]))
    assert result.status == SolveStatus.OK
    assert "buero" in result.message
    assert result.candidates
    for c in result.candidates:
        assert all(r.id != "buero" for r in c.layout.rooms)
        warn = [r for r in c.report.results if r.rule_id == "room.present" and r.element_ids == ["buero"]]
        assert len(warn) == 1 and warn[0].status == "WARNING"
        assert c.report.valid is True


def test_required_room_without_size_stays_infeasible():
    rooms = [
        {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 35},
        {"id": "buero", "name": "Büro", "type": "office", "targetAreaM2": 12, "minWidthMm": 50000},
    ]
    result = solve(program_with(rooms))
    assert result.status == SolveStatus.INFEASIBLE


def test_dropped_preferred_room_relationship_warns_like_validate():
    from hausplaner.engine.validate import validate

    rooms = [
        {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 35},
        {"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": 12},
        {"id": "buero", "name": "Büro", "type": "office", "targetAreaM2": 12,
         "priority": "preferred", "minWidthMm": 50000},
    ]
    prog = program_with(rooms, relationships=[_rel("wohnen", "kueche"), _rel("kueche", "buero", "preferred")])
    result = solve(prog)
    for c in result.candidates:
        rel = [r for r in c.report.results if r.rule_id == "relationship" and "buero" in r.element_ids]
        assert len(rel) == 1 and rel[0].status == "WARNING"
        assert c.report.valid is True


def test_candidate_report_has_no_duplicates_and_matches_full_validate():
    from hausplaner.engine.validate import validate

    rooms = [
        {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 35},
        {"id": "bad-og", "name": "Bad", "type": "bath", "targetAreaM2": 8, "storey": 1},
    ]
    prog = program_with(rooms, relationships=[_rel("wohnen", "bad-og")])
    result = solve(prog)
    assert result.candidates
    c = result.candidates[0]
    rep = validate(prog, c.layout, circulation=False)  # der Solver kennt die Laufwege noch nicht
    assert rep.valid
    assert rep == c.report
    keys = [(r.rule_id, tuple(r.element_ids)) for r in rep.results if r.element_ids]
    assert len(keys) == len(set(keys))
    og = [r for r in rep.results if "bad-og" in r.element_ids]
    assert {r.status for r in og} == {"NOT_CHECKED"}


# --- Phase 2b: Aussparungen, Fassadenseiten, festgehaltene Räume, Nähe ---

def _rects(layout):
    return {r.id: (r.x_mm, r.y_mm, r.width_mm, r.depth_mm) for r in layout.rooms}


def test_cutout_is_respected():
    _, prog = load_fixture("referenz-eg")
    env = prog.envelope
    cutout = Rect(x_mm=env.right - 4000, y_mm=env.bottom - 4000, width_mm=4000, depth_mm=4000)
    result = solve(prog, cutouts=[cutout], time_limit_s=10)
    assert result.status == SolveStatus.OK
    assert result.candidates
    for c in result.candidates:
        assert c.report.valid
        assert all(overlap_area_mm2(r, cutout) == 0 for r in c.layout.rooms)
        assert any(r.rule_id == "room.cutout" for r in c.report.results)


def test_cutout_off_grid_is_infeasible_with_message():
    cutout = Rect(x_mm=7250, y_mm=0, width_mm=2750, depth_mm=3000)
    result = solve(program(), cutouts=[cutout])
    assert result.status == SolveStatus.INFEASIBLE
    assert "Aussparung" in result.message


def test_cutout_reduces_available_area():
    # Hülle 80 m², Pflichträume brauchen ≥ ~42 m², Aussparung 40 m² → zu wenig.
    cutout = Rect(x_mm=0, y_mm=4000, width_mm=10000, depth_mm=4000)
    result = solve(program(), cutouts=[cutout])
    assert result.status == SolveStatus.INFEASIBLE
    assert "Aussparung" in result.message


def test_facade_required():
    rule = FacadeRule(room_id="wohnen", side=EnvSide.BOTTOM, priority=Priority.REQUIRED)
    result = solve(program(), facade=[rule])
    assert result.status == SolveStatus.OK
    env = program().envelope
    for c in result.candidates:
        wohnen = next(r for r in c.layout.rooms if r.id == "wohnen")
        assert wohnen.bottom == env.bottom
        assert wohnen.width_mm >= 1000
        assert c.report.valid


def test_facade_each_side_required():
    env = program().envelope
    for side, check in (
        (EnvSide.TOP, lambda r: r.y_mm == env.y_mm),
        (EnvSide.LEFT, lambda r: r.x_mm == env.x_mm),
        (EnvSide.RIGHT, lambda r: r.right == env.right),
    ):
        rule = FacadeRule(room_id="kueche", side=side, priority=Priority.REQUIRED)
        result = solve(program(), facade=[rule], candidates=1)
        assert result.status == SolveStatus.OK
        kueche = next(r for r in result.candidates[0].layout.rooms if r.id == "kueche")
        assert check(kueche), side


def test_facade_preferred_unsatisfiable_still_solves():
    rooms = [
        {"id": "gross-1", "name": "Groß 1", "type": "living", "targetAreaM2": 25},
        {"id": "gross-2", "name": "Groß 2", "type": "living", "targetAreaM2": 25},
    ]
    prog = program_with(rooms, envelope=(12000, 5000))
    rules = [
        FacadeRule(room_id=rid, side=EnvSide.LEFT, priority=Priority.PREFERRED)
        for rid in ("gross-1", "gross-2")
    ]
    result = solve(prog, facade=rules)
    assert result.status == SolveStatus.OK
    assert all(c.report.valid for c in result.candidates)


def test_fixed_rooms_stay_exact():
    first = solve(program())
    base = _rects(first.candidates[0].layout)
    fixed = {
        rid: Rect(x_mm=x, y_mm=y, width_mm=w, depth_mm=d)
        for rid, (x, y, w, d) in base.items()
        if rid in ("wohnen", "kueche")
    }
    result = solve(program(), fixed=fixed)
    assert result.status == SolveStatus.OK
    assert result.candidates
    for c in result.candidates:
        rects = _rects(c.layout)
        for rid in fixed:
            assert rects[rid] == base[rid]
        assert c.report.valid


def test_near_keeps_first_candidate_close():
    first = solve(program())
    previous = first.candidates[0].layout
    result = solve(program(), near=previous, min_diff=2)
    assert result.status == SolveStatus.OK
    assert len(result.candidates) >= 2
    assert geometry(result.candidates[0].layout) == geometry(previous)
    one, two = _rects(result.candidates[0].layout), _rects(result.candidates[1].layout)
    changed = [rid for rid in one.keys() | two.keys() if one.get(rid) != two.get(rid)]
    assert len(changed) >= 2


def test_fixed_room_outside_envelope_is_infeasible_message():
    fixed = {"kueche": Rect(x_mm=12000, y_mm=0, width_mm=3000, depth_mm=4000)}
    result = solve(program(), fixed=fixed)
    assert result.status == SolveStatus.INFEASIBLE
    assert result.candidates == []
    assert "kueche" in result.message


def test_fixed_room_with_bad_size_is_infeasible_message():
    fixed = {"kueche": Rect(x_mm=0, y_mm=0, width_mm=2000, depth_mm=2000)}
    result = solve(program(), fixed=fixed)
    assert result.status == SolveStatus.INFEASIBLE
    assert "Raum 'kueche' hat festgehalten eine unzulässige Größe." in result.message


def test_infeasible_message_names_new_rules():
    # Pflicht-Fassade oben für beide Räume mit Pflicht-Beziehung: Hülle zu schmal
    rooms = [
        {"id": "a", "name": "A", "type": "other", "targetAreaM2": 25},
        {"id": "b", "name": "B", "type": "other", "targetAreaM2": 25},
    ]
    prog = program_with(rooms, envelope=(5500, 12000))
    rules = [FacadeRule(room_id=r, side=EnvSide.TOP, priority=Priority.REQUIRED) for r in "ab"]
    result = solve(prog, facade=rules)
    assert result.status == SolveStatus.INFEASIBLE
    assert "Pflicht-Beziehungen und Pflicht-Fassadenseiten" in result.message


def test_solver_gives_hall_room_to_grow_and_be_long():
    # Hülle 12 m x 1,5 m: eine Diele mit Ziel 8 m2 passt nur als langer Streifen (4,8 m bis 6 m lang).
    prog = RoomProgram.model_validate(
        {
            "schemaVersion": "1.0",
            "plot": {"widthMm": 30000, "depthMm": 30000},
            "envelope": {"xMm": 0, "yMm": 0, "widthMm": 12000, "depthMm": 1500},
            "rooms": [
                {"id": "diele", "name": "Diele", "type": "hallway", "targetAreaM2": 8,
                 "minWidthMm": 1500},
            ],
            "relationships": [],
        }
    )
    result = solve(prog, seed=1)
    assert result.status == SolveStatus.OK
    hall = next(r for r in result.candidates[0].layout.rooms if r.id == "diele")
    assert 7.2 <= hall.area_m2 <= 12.8
    assert max(hall.width_mm, hall.depth_mm) > 2.5 * min(hall.width_mm, hall.depth_mm)


def _tight_infeasible_hall_program() -> RoomProgram:
    # Hülle 12 m x 1,5 m: nur mit der weiten Diele lösbar (siehe Test oben).
    return RoomProgram.model_validate(
        {
            "schemaVersion": "1.0",
            "plot": {"widthMm": 30000, "depthMm": 30000},
            "envelope": {"xMm": 0, "yMm": 0, "widthMm": 12000, "depthMm": 1500},
            "rooms": [
                {"id": "diele", "name": "Diele", "type": "hallway", "targetAreaM2": 8,
                 "minWidthMm": 1500},
            ],
            "relationships": [],
        }
    )


def test_hall_widening_gets_only_the_remaining_time(monkeypatch):
    from types import SimpleNamespace

    from hausplaner.engine import solver as solver_mod

    now = [0.0]
    limits = []
    real = solver_mod._solve

    def fake(program, *, wide_hall, **options):
        limits.append(options["time_limit_s"])
        if not wide_hall:
            now[0] += 4.0  # die enge Stufe braucht 4 von 5 s und ist unlösbar
            return solver_mod.SolveResult(
                status=SolveStatus.INFEASIBLE, candidates=[], message="eng"
            )
        return real(program, wide_hall=wide_hall, **options)

    monkeypatch.setattr(solver_mod, "_solve", fake)
    monkeypatch.setattr(solver_mod, "time", SimpleNamespace(monotonic=lambda: now[0]))
    result = solve(_tight_infeasible_hall_program(), time_limit_s=5)
    assert result.status == SolveStatus.OK
    assert limits[0] == 5
    assert limits[1] == pytest.approx(1.0)


def test_no_second_stage_when_budget_is_used_up(monkeypatch):
    from hausplaner.engine import solver as solver_mod

    calls = []
    real = solver_mod._solve

    def spy(program, *, wide_hall, **options):
        calls.append(wide_hall)
        return real(program, wide_hall=wide_hall, **options)

    # 1. monotonic()-Aufruf: Startzeit in solve(); 2.: nach der engen Stufe, Budget weit überschritten
    ticks = iter([0.0, 100.0])
    monkeypatch.setattr(solver_mod, "_solve", spy)
    monkeypatch.setattr(solver_mod.time, "monotonic", lambda: next(ticks, 100.0))
    result = solve(_tight_infeasible_hall_program(), time_limit_s=1)
    assert calls == [False]
    assert result.status == SolveStatus.INFEASIBLE
