import pytest

from hausplaner.engine.solver import SolveStatus, solve
from hausplaner.fixtures import FIXTURE_IDS, load_fixture


def test_all_fixtures_parse():
    assert FIXTURE_IDS == ["klein", "referenz-eg", "zu-gross", "zu-schmal"]
    for fid in FIXTURE_IDS:
        name, program = load_fixture(fid)
        assert name
        assert program.rooms


@pytest.mark.parametrize("fid", ["klein", "referenz-eg"])
def test_feasible_fixtures_solve(fid):
    _, program = load_fixture(fid)
    result = solve(program, time_limit_s=20)
    assert result.status == SolveStatus.OK, result.message
    assert result.candidates
    assert all(c.report.valid for c in result.candidates)


@pytest.mark.parametrize("fid", ["zu-gross", "zu-schmal"])
def test_infeasible_fixtures_report(fid):
    _, program = load_fixture(fid)
    result = solve(program)
    assert result.status == SolveStatus.INFEASIBLE
    assert result.message
