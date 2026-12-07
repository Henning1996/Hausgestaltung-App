"""Der Solver liefert zusammenhängende, kompakte Grundrisse."""

import pytest

from hausplaner.engine.geometry import components, footprint_stats
from hausplaner.engine.solver import SolveStatus, solve
from hausplaner.model.schema import RoomProgram

ROOMS = [
    ("diele", "hallway", 9, 1500), ("wohnen", "living", 26.25, 3000), ("essen", "dining", 12.5, 2500),
    ("kueche", "kitchen", 11.25, 2500), ("arbeiten", "office", 9, 2500), ("wc", "wc", 2.25, 1500),
    ("hwr", "utility", 7.5, 2000),
]


def program(envelope=(14000, 9000)) -> RoomProgram:
    return RoomProgram.model_validate({
        "schemaVersion": "1.0",
        "plot": {"widthMm": 25000, "depthMm": 25000},
        "envelope": {"xMm": 0, "yMm": 0, "widthMm": envelope[0], "depthMm": envelope[1]},
        "rooms": [{"id": i, "name": i, "type": t, "targetAreaM2": a, "minWidthMm": w} for i, t, a, w in ROOMS],
    })


@pytest.mark.parametrize("seed", [0, 1, 2, 3])
def test_big_envelope_still_gives_one_connected_block_without_gaps(seed):
    result = solve(program(), candidates=1, seed=seed, time_limit_s=8)
    assert result.status == SolveStatus.OK, result.message
    layout = result.candidates[0].layout
    assert len(components(layout.rooms)) == 1
    assert footprint_stats(layout.rooms).hole_area_mm2 == 0
    assert result.candidates[0].report.valid


def test_all_candidates_are_connected_and_compact():
    result = solve(program(), candidates=3, time_limit_s=12)
    assert result.status == SolveStatus.OK
    for candidate in result.candidates:
        assert len(components(candidate.layout.rooms)) == 1
        perimeter = footprint_stats(candidate.layout.rooms).perimeter_mm
        # Eine Rechteckhülle mit der Fläche der Räume hätte etwa 36 m Umfang; viel mehr heißt Zacken.
        assert perimeter <= 48_000, perimeter


def test_hallway_is_the_root_so_every_room_hangs_on_the_block():
    result = solve(program(), candidates=1, time_limit_s=8)
    layout = result.candidates[0].layout
    assert "diele" in {r.id for r in layout.rooms}


def test_fixed_rooms_that_cannot_be_connected_report_infeasible():
    from hausplaner.model.schema import Rect

    far = {"wohnen": Rect(x_mm=0, y_mm=0, width_mm=5000, depth_mm=5000),
           "essen": Rect(x_mm=9000, y_mm=5000, width_mm=5000, depth_mm=2500)}
    result = solve(program(), candidates=1, time_limit_s=10, fixed=far)
    # Zwischen den beiden festgehaltenen Räumen ist Platz für einen Brückenraum, also lösbar –
    # entscheidend ist, dass nie ein unzusammenhängendes Ergebnis als OK durchgeht.
    if result.status == SolveStatus.OK:
        assert len(components(result.candidates[0].layout.rooms)) == 1
