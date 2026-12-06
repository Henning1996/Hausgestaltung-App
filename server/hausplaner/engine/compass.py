"""Himmelsrichtungen der Hüllenseiten. Norden zeigt bei 0° nach oben (−y),
positive Grad drehen Norden im Uhrzeigersinn – identisch zu `Compass.facing`
der App (OpeningPlanner.swift)."""

from enum import StrEnum


class Direction(StrEnum):
    N = "N"
    E = "E"
    S = "S"
    W = "W"


class EnvSide(StrEnum):
    TOP = "top"
    RIGHT = "right"
    BOTTOM = "bottom"
    LEFT = "left"


# Winkel der Außenwand-Normalen im Uhrzeigersinn ab „oben“ auf dem Plan
_SIDE_ANGLE = {EnvSide.TOP: 0, EnvSide.RIGHT: 90, EnvSide.BOTTOM: 180, EnvSide.LEFT: 270}


def facing(side: EnvSide, north_degrees: float) -> Direction:
    """Himmelsrichtung, in die die Hüllenseite zeigt."""
    bearing = (_SIDE_ANGLE[side] - north_degrees) % 360
    if 45 <= bearing < 135:
        return Direction.E
    if 135 <= bearing < 225:
        return Direction.S
    if 225 <= bearing < 315:
        return Direction.W
    return Direction.N


def envelope_side(direction: Direction, north_degrees: float) -> EnvSide:
    """Die Hüllenseite, die in `direction` zeigt. Die vier Seiten liegen 90°
    auseinander und fallen daher immer in vier verschiedene Richtungen."""
    for side in EnvSide:
        if facing(side, north_degrees) == direction:
            return side
    raise AssertionError("unreachable: Seiten decken alle Richtungen ab")
