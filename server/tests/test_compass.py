import pytest

from hausplaner.engine.compass import Direction, EnvSide, envelope_side, facing

N, E, S, W = Direction.N, Direction.E, Direction.S, Direction.W


@pytest.mark.parametrize(
    ("direction", "north", "side"),
    [
        (N, 0, EnvSide.TOP),
        (S, 0, EnvSide.BOTTOM),
        (E, 0, EnvSide.RIGHT),
        (W, 0, EnvSide.LEFT),
        (N, 90, EnvSide.RIGHT),
        (N, 180, EnvSide.BOTTOM),
        (N, 270, EnvSide.LEFT),
        (N, 30, EnvSide.TOP),
        (E, 30, EnvSide.RIGHT),
        (N, 45, EnvSide.TOP),
        (E, 45, EnvSide.RIGHT),
    ],
)
def test_envelope_side(direction, north, side):
    assert envelope_side(direction, north) == side


@pytest.mark.parametrize("north", range(0, 360, 15))
def test_envelope_side_is_bijection_and_inverse_of_facing(north):
    sides = {envelope_side(d, north) for d in Direction}
    assert sides == set(EnvSide)
    for d in Direction:
        assert facing(envelope_side(d, north), north) == d


def test_facing_matches_app_compass():
    # Peilung (Seitenwinkel − Nord) mod 360 wie Compass.facing der App
    assert facing(EnvSide.TOP, 0) == N
    assert facing(EnvSide.RIGHT, 0) == E
    assert facing(EnvSide.TOP, 45) == N  # Peilung 315 → Nord
    assert facing(EnvSide.TOP, 46) == W  # Peilung 314 → West
    assert facing(EnvSide.RIGHT, 45) == E  # Peilung 45 → Ost
    assert facing(EnvSide.TOP, -90) == E
