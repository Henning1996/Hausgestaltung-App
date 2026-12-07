"""Laufwege: Jeder Raum muss von Diele, Flur oder dem Wohnbereich aus erreichbar sein.

Reine Funktionen ohne OR-Tools; Validator und Solver nutzen dieselben Regeln.
"""

from collections import deque
from collections.abc import Sequence

from hausplaner.engine.geometry import shared_wall_mm
from hausplaner.model.schema import (
    MIN_SHARED_WALL_MM,
    PlacedRoom,
    Priority,
    RoomProgram,
    RoomType,
)

LIVING_AREA: frozenset[RoomType] = frozenset(
    {RoomType.LIVING, RoomType.DINING, RoomType.KITCHEN}
)

_HALL = frozenset({RoomType.HALLWAY})
_HALL_OR_UTILITY = frozenset({RoomType.HALLWAY, RoomType.UTILITY})
_LIVING_OR_HALL = frozenset({RoomType.HALLWAY, *LIVING_AREA})

# Woran ein Raum "hängen" darf, damit man ihn ohne Durchgangszimmer erreicht.
ALLOWED_PARENTS: dict[RoomType, frozenset[RoomType]] = {
    RoomType.BEDROOM: _HALL,
    RoomType.CHILD: _HALL,
    RoomType.BATH: _HALL,
    RoomType.WC: _HALL,
    RoomType.OFFICE: _HALL,
    RoomType.STAIRS: _HALL,
    RoomType.HALLWAY: _HALL,
    RoomType.UTILITY: frozenset({RoomType.HALLWAY, RoomType.KITCHEN}),
    RoomType.STORAGE: _HALL_OR_UTILITY,
    RoomType.TECHNICAL: _HALL_OR_UTILITY,
    RoomType.GARAGE: _HALL_OR_UTILITY,
    RoomType.LIVING: _LIVING_OR_HALL,
    RoomType.DINING: _LIVING_OR_HALL,
    RoomType.KITCHEN: _LIVING_OR_HALL,
    RoomType.OTHER: _LIVING_OR_HALL,
}

_ROOT_LIVING_ORDER = (RoomType.LIVING, RoomType.DINING, RoomType.KITCHEN)


def root_id(program: RoomProgram, storey: int) -> str | None:
    """Eingangsraum des Geschosses: Diele, sonst (Geschoss 1) Treppe, sonst Wohnbereich."""
    required = [
        r for r in program.rooms
        if r.storey == storey and r.priority == Priority.REQUIRED
    ]
    order: list[RoomType] = [RoomType.HALLWAY]
    if storey == 1:
        order.append(RoomType.STAIRS)
    order.extend(_ROOT_LIVING_ORDER)
    for room_type in order:
        for room in required:
            if room.type == room_type:
                return room.id
    return None


def may_hang_on(child: RoomType, parent: RoomType, parent_is_root: bool) -> bool:
    allowed = ALLOWED_PARENTS[child]
    return parent in allowed or (parent_is_root and RoomType.HALLWAY in allowed)


def unreachable(
    program: RoomProgram, rooms: Sequence[PlacedRoom], storey: int
) -> list[str] | None:
    """IDs der Räume, die von der Wurzel aus nicht erreichbar sind; None ohne prüfbare Wurzel."""
    root = root_id(program, storey)
    types = {r.id: r.type for r in program.rooms}
    known = [r for r in rooms if r.id in types]
    by_id = {r.id: r for r in known}
    if root is None or root not in by_id:
        return None
    reached = {root}
    queue = deque([root])
    while queue:
        parent = by_id[queue.popleft()]
        for child in known:
            if child.id in reached:
                continue
            if shared_wall_mm(parent, child) < MIN_SHARED_WALL_MM:
                continue
            if may_hang_on(types[child.id], types[parent.id], parent.id == root):
                reached.add(child.id)
                queue.append(child.id)
    return sorted(r.id for r in known if r.id not in reached)


def living_at_hall(program: RoomProgram, rooms: Sequence[PlacedRoom]) -> bool | None:
    """Geschoss 0: Liegt Wohn- oder Essbereich direkt an der Diele?"""
    root = root_id(program, 0)
    types = {r.id: r.type for r in program.rooms}
    if root is None or types[root] != RoomType.HALLWAY:
        return None
    by_id = {r.id: r for r in rooms if r.storey == 0}
    if root not in by_id:
        return None
    living = [
        r for r in by_id.values()
        if types.get(r.id) in (RoomType.LIVING, RoomType.DINING)
    ]
    if not living:
        return None
    return any(shared_wall_mm(by_id[root], r) >= MIN_SHARED_WALL_MM for r in living)
