"""Die Räume füllen die gewählte Hausform lückenlos: Ein L hat genau 6 Ecken."""

import json
from pathlib import Path

import pytest

from hausplaner.engine.budget import ground_area_m2
from hausplaner.engine.concept import Concept, fit_to_program, resolve
from hausplaner.engine.solver import SolveStatus, solve, solve_filled
from hausplaner.main import CONCEPT_SOLVE_S
from hausplaner.model.schema import RoomProgram

DATA = json.loads((Path(__file__).parent / "data_l_form.json").read_text())
PROGRAM = RoomProgram.model_validate(DATA["program"])
CONCEPTS = [Concept.model_validate(c) for c in DATA["concepts"]]


def _net_m2(item) -> float:
    return item.envelope.area_m2 - sum(c.area_m2 for c in item.cutouts)


@pytest.mark.parametrize("concept", CONCEPTS, ids=lambda c: c.title)
def test_fitted_envelope_matches_the_ground_floor(concept):
    fitted = fit_to_program(concept, PROGRAM)
    item = resolve(fitted, PROGRAM, anchor=PROGRAM.envelope, keep_position=False)
    ground = ground_area_m2(PROGRAM)
    assert ground <= _net_m2(item) <= ground * 1.04
    assert len(item.cutouts) == 1
    # Die Aussparung bleibt in ihrer Ecke.
    cut, env = item.cutouts[0], item.envelope
    assert cut.x_mm in (env.x_mm, env.right - cut.width_mm)
    assert cut.y_mm in (env.y_mm, env.bottom - cut.depth_mm)


@pytest.mark.parametrize("concept", CONCEPTS, ids=lambda c: c.title)
def test_l_shape_is_filled_and_has_six_corners(concept):
    fitted = fit_to_program(concept, PROGRAM)
    item = resolve(fitted, PROGRAM, anchor=PROGRAM.envelope, keep_position=False)
    result = solve_filled(
        item.program, candidates=1, time_limit_s=20, cutouts=item.cutouts, facade=item.facade
    )
    assert result.status == SolveStatus.OK, result.message
    candidate = result.candidates[0]
    rooms = [r for r in candidate.layout.rooms if r.storey == 0]
    assert sum(r.area_m2 for r in rooms) == pytest.approx(_net_m2(item))
    assert candidate.report.metrics.exterior_corners == 6


@pytest.mark.parametrize("concept", CONCEPTS, ids=lambda c: c.title)
def test_l_shape_is_filled_within_the_production_budget(concept):
    # Wie in /v1/plan/concepts: ein Füll-Versuch je Vorschlag mit CONCEPT_SOLVE_S, ein Worker.
    item = resolve(fit_to_program(concept, PROGRAM), PROGRAM, anchor=PROGRAM.envelope,
                   keep_position=False)
    result = solve(item.program, candidates=1, time_limit_s=CONCEPT_SOLVE_S, cutouts=item.cutouts,
                   facade=item.facade, fill=True)
    assert result.status == SolveStatus.OK, result.message


def test_fill_is_refused_when_the_envelope_is_far_too_big():
    item = resolve(CONCEPTS[1], PROGRAM, anchor=PROGRAM.envelope, keep_position=False)
    assert _net_m2(item) > ground_area_m2(PROGRAM) * 1.1
    result = solve(item.program, candidates=1, time_limit_s=5, cutouts=item.cutouts,
                   facade=item.facade, fill=True)
    assert result.status == SolveStatus.INFEASIBLE


def test_solve_filled_falls_back_when_filling_is_impossible():
    item = resolve(CONCEPTS[1], PROGRAM, anchor=PROGRAM.envelope, keep_position=False)
    result = solve_filled(item.program, candidates=1, time_limit_s=5, cutouts=item.cutouts,
                          facade=item.facade)
    assert result.status == SolveStatus.OK, result.message
