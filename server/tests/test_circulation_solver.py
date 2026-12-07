"""Laufwege im Solver: Jeder Raum hängt an Diele, Flur oder Wohnbereich – kein Durchgangszimmer."""

import pytest
from ortools.sat.python import cp_model

from hausplaner.engine import solver as solver_mod
from hausplaner.engine.circulation import living_at_hall, unreachable
from hausplaner.engine.geometry import shared_wall_mm
from hausplaner.engine.solver import OFF_HALL_COST, SolveStatus, solve, solve_filled
from hausplaner.fixtures import load_fixture
from hausplaner.model.schema import MIN_SHARED_WALL_MM, Rect, RoomProgram

# Flächensumme 88 m²; die Hülle 11 × 8,5 m lässt dem Solver gut 6 % Luft.
FAMILY_ENVELOPE = (11000, 8500)


def _room(rid, name, rtype, area, *, min_w=2000, storey=0, priority="required"):
    return {"id": rid, "name": name, "type": rtype, "targetAreaM2": area,
            "minWidthMm": min_w, "storey": storey, "priority": priority}


def _program(rooms, envelope) -> RoomProgram:
    return RoomProgram.model_validate({
        "schemaVersion": "1.0",
        "plot": {"widthMm": 30000, "depthMm": 30000},
        "envelope": {"xMm": 0, "yMm": 0, "widthMm": envelope[0], "depthMm": envelope[1]},
        "rooms": rooms,
    })


def _family_rooms():
    return [
        _room("diele", "Diele", "hallway", 9, min_w=1500),
        _room("wohnen", "Wohnen", "living", 26, min_w=3500),
        _room("essen", "Essen", "dining", 14),
        _room("kueche", "Küche", "kitchen", 12),
        _room("arbeiten", "Arbeiten", "office", 11),
        _room("wc", "WC", "wc", 3, min_w=1200),
        _room("hwr", "Hauswirtschaft", "utility", 8),
        _room("treppe", "Treppe", "stairs", 5),
    ]


def family() -> RoomProgram:
    return _program(_family_rooms(), FAMILY_ENVELOPE)


def two_storeys_no_upper_hall() -> RoomProgram:
    return _program([
        _room("diele", "Diele", "hallway", 8, min_w=1500),
        _room("wohnen", "Wohnen", "living", 30, min_w=3500),
        _room("kueche", "Küche", "kitchen", 12),
        _room("wc", "WC", "wc", 3, min_w=1200),
        _room("treppe", "Treppe", "stairs", 5),
        _room("treppe-og", "Treppe", "stairs", 5, storey=1),
        _room("schlafen", "Schlafen", "bedroom", 14, storey=1),
        _room("kind", "Kind", "child", 12, storey=1),
        _room("bad", "Bad", "bath", 8, storey=1),
    ], (9000, 8000))


@pytest.mark.parametrize("seed", [0, 1, 2])
def test_no_candidate_has_walk_through_rooms(seed):
    result = solve(family(), candidates=3, seed=seed, time_limit_s=20)
    assert result.status == SolveStatus.OK, result.message
    for c in result.candidates:
        assert unreachable(family(), c.layout.rooms, 0) == []
        assert living_at_hall(family(), c.layout.rooms) is True
        assert c.report.valid


def test_filled_mode_obeys_the_same_rules():
    result = solve_filled(family(), candidates=1, time_limit_s=20)
    assert result.status == SolveStatus.OK, result.message
    assert unreachable(family(), result.candidates[0].layout.rooms, 0) == []


@pytest.mark.parametrize("name", ["klein", "referenz-eg"])
def test_fixtures_stay_solvable(name):
    result = solve(load_fixture(name)[1], candidates=1, time_limit_s=20)
    assert result.status == SolveStatus.OK, result.message


def test_optional_room_without_access_is_dropped_not_fatal():
    # Diele fest in der Ecke, Wohnen fest an ihrer Längsseite, Treppe fest an ihrer Stirnseite:
    # An der Diele ist keine Wand mehr frei. Ein Bad muss aber an Diele oder Flur. Platz wäre genug.
    # Ohne das Gäste-WC: Das müsste selbst an die zugebaute Diele und macht die Aufgabe unlösbar.
    rooms = [r for r in _family_rooms() if r["id"] != "wc"]
    rooms.append(_room("bad", "Bad", "bath", 6, priority="preferred"))
    prog = _program(rooms, (12000, 9000))
    fixed = {
        "diele": Rect(x_mm=0, y_mm=0, width_mm=2000, depth_mm=4500),
        "wohnen": Rect(x_mm=2000, y_mm=0, width_mm=6500, depth_mm=4000),
        "treppe": Rect(x_mm=0, y_mm=4500, width_mm=2000, depth_mm=2500),
    }
    result = solve(prog, candidates=1, time_limit_s=20, fixed=fixed)
    assert result.status == SolveStatus.OK
    assert "bad" not in {r.id for r in result.candidates[0].layout.rooms}


def test_fixed_rooms_that_block_access_explain_why():
    # Arbeiten fest an der Längsseite, Treppe fest an der Stirnseite der fest gesetzten Diele:
    # Weder Wohnen noch Essen kommen an die Diele. Ohne Laufwege ginge es.
    fixed = {
        "diele": Rect(x_mm=0, y_mm=0, width_mm=2000, depth_mm=4500),
        "arbeiten": Rect(x_mm=2000, y_mm=0, width_mm=3000, depth_mm=4000),
        "treppe": Rect(x_mm=0, y_mm=4500, width_mm=2000, depth_mm=2500),
    }
    result = solve(family(), candidates=1, time_limit_s=10, fixed=fixed)
    assert result.status == SolveStatus.INFEASIBLE
    assert "Laufwege" in result.message


def test_upper_storey_without_hall_hangs_on_stairs():
    result = solve(two_storeys_no_upper_hall(), storey=1, candidates=1, time_limit_s=20)
    assert result.status == SolveStatus.OK, result.message
    assert unreachable(two_storeys_no_upper_hall(), result.candidates[0].layout.rooms, 1) == []


def _office_row() -> RoomProgram:
    # Drei Räume, je 4 m tief, in einer Reihe: Diele 2 m, Wohnen 6 m, Arbeiten 3 m breit.
    return _program([
        _room("diele", "Diele", "hallway", 8, min_w=1500),
        _room("wohnen", "Wohnen", "living", 24, min_w=3500),
        _room("arbeiten", "Arbeiten", "office", 12),
    ], (11000, 4000))


def _objective(prog: RoomProgram, fixed) -> float:
    grid, env_w, env_d = 500, 22, 8
    options = {r.id: solver_mod._size_options(r, grid, env_w, env_d) for r in prog.rooms}
    model, _ = solver_mod._build_model(prog, options, grid, env_w, env_d, fixed=fixed)
    solver = cp_model.CpSolver()
    assert solver.solve(model) == cp_model.OPTIMAL
    return solver.objective_value


def test_office_off_the_hall_costs_extra():
    # Arbeiten | Diele | Wohnen gegen Diele | Wohnen | Arbeiten: gleicher Umriss, gleiche Wände,
    # beide erlaubt – nur die Vorliebe für die Diele unterscheidet sie.
    at_hall = {"arbeiten": (0, 0, 6, 8), "diele": (6, 0, 4, 8), "wohnen": (10, 0, 12, 8)}
    at_living = {"diele": (0, 0, 4, 8), "wohnen": (4, 0, 12, 8), "arbeiten": (16, 0, 6, 8)}
    prog = _office_row()
    assert _objective(prog, at_living) - _objective(prog, at_hall) == OFF_HALL_COST


def test_solver_prefers_the_hall_for_the_office():
    result = solve(_office_row(), candidates=1, time_limit_s=10)
    assert result.status == SolveStatus.OK, result.message
    rooms = {r.id: r for r in result.candidates[0].layout.rooms}
    assert shared_wall_mm(rooms["arbeiten"], rooms["diele"]) >= MIN_SHARED_WALL_MM
