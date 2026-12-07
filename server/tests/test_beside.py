import pytest

from hausplaner.engine.compass import EnvSide
from hausplaner.engine.solver import BesideRule, SolveStatus, solve
from hausplaner.fixtures import load_fixture
from hausplaner.model.schema import Priority

PROG = load_fixture("klein")[1]


def rooms(result):
    return {r.id: r for r in result.candidates[0].layout.rooms}


def lies_on(a, b, side: EnvSide) -> bool:
    """b liegt auf `side` von a und teilt mindestens 1 m Wand."""
    if side in (EnvSide.LEFT, EnvSide.RIGHT):
        edge = b.x_mm + b.width_mm == a.x_mm if side == EnvSide.LEFT else a.x_mm + a.width_mm == b.x_mm
        shared = min(a.y_mm + a.depth_mm, b.y_mm + b.depth_mm) - max(a.y_mm, b.y_mm)
    else:
        edge = b.y_mm + b.depth_mm == a.y_mm if side == EnvSide.TOP else a.y_mm + a.depth_mm == b.y_mm
        shared = min(a.x_mm + a.width_mm, b.x_mm + b.width_mm) - max(a.x_mm, b.x_mm)
    return edge and shared >= 1000


@pytest.mark.parametrize("side", list(EnvSide))
def test_required_beside_rule_holds(side):
    rule = BesideRule("wohnen", "kueche", side, Priority.REQUIRED)
    result = solve(PROG, candidates=1, time_limit_s=10, beside=[rule])
    assert result.status == SolveStatus.OK
    r = rooms(result)
    assert lies_on(r["wohnen"], r["kueche"], side)


def test_impossible_required_rules_are_infeasible():
    rules = [BesideRule("wohnen", "kueche", EnvSide.LEFT, Priority.REQUIRED),
             BesideRule("wohnen", "kueche", EnvSide.RIGHT, Priority.REQUIRED)]
    assert solve(PROG, candidates=1, time_limit_s=10, beside=rules).status == SolveStatus.INFEASIBLE


def test_preferred_beside_rule_is_met_when_nothing_speaks_against_it():
    # Ohne Regel liegt das Büro über der Küche; die Regel will es darunter.
    plain = rooms(solve(PROG, candidates=1, time_limit_s=10))
    assert not lies_on(plain["kueche"], plain["buero"], EnvSide.BOTTOM)
    rule = BesideRule("kueche", "buero", EnvSide.BOTTOM, Priority.PREFERRED)
    result = solve(PROG, candidates=1, time_limit_s=10, beside=[rule])
    assert result.status == SolveStatus.OK
    r = rooms(result)
    assert lies_on(r["kueche"], r["buero"], EnvSide.BOTTOM)


def test_rule_for_an_absent_room_is_ignored():
    rule = BesideRule("wohnen", "gibtsnicht", EnvSide.LEFT, Priority.REQUIRED)
    assert solve(PROG, candidates=1, time_limit_s=10, beside=[rule]).status == SolveStatus.OK
