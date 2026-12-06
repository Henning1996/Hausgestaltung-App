"""Geometrie-Grundfunktionen der Planungs-Engine (reine Integer-Arithmetik, mm)."""

from bisect import bisect_left
from collections import deque
from collections.abc import Sequence
from typing import NamedTuple

from hausplaner.model.schema import MIN_SHARED_WALL_MM, PlacedRoom, Rect


def overlap_area_mm2(a: Rect, b: Rect) -> int:
    """Überlappungsfläche in mm². Reine Kantenberührung ergibt 0."""
    width = min(a.right, b.right) - max(a.x_mm, b.x_mm)
    depth = min(a.bottom, b.bottom) - max(a.y_mm, b.y_mm)
    if width <= 0 or depth <= 0:
        return 0
    return width * depth


def contains(outer: Rect, inner: Rect) -> bool:
    """True, wenn inner vollständig in outer liegt; der Rand zählt als innen."""
    return (
        inner.x_mm >= outer.x_mm
        and inner.y_mm >= outer.y_mm
        and inner.right <= outer.right
        and inner.bottom <= outer.bottom
    )


def shared_wall_mm(a: Rect, b: Rect) -> int:
    """Länge der gemeinsamen Kante in mm, wenn sich die Rechtecke an einer Kante
    berühren. 0 bei Eckberührung, Abstand oder Überlappung."""
    depth_overlap = min(a.bottom, b.bottom) - max(a.y_mm, b.y_mm)
    width_overlap = min(a.right, b.right) - max(a.x_mm, b.x_mm)
    if depth_overlap > 0 and (a.right == b.x_mm or b.right == a.x_mm):
        return depth_overlap
    if width_overlap > 0 and (a.bottom == b.y_mm or b.bottom == a.y_mm):
        return width_overlap
    return 0


class FootprintStats(NamedTuple):
    perimeter_mm: int
    corners: int
    hole_area_mm2: int


def components(rooms: Sequence[PlacedRoom]) -> list[list[str]]:
    """Gruppen von Räumen, die über eine gemeinsame Wand (≥ MIN_SHARED_WALL_MM) zusammenhängen.
    Räume verschiedener Geschosse hängen nie zusammen. Eckberührung und Abstand zählen nicht."""
    parent = list(range(len(rooms)))

    def find(i: int) -> int:
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for i, a in enumerate(rooms):
        for j in range(i + 1, len(rooms)):
            b = rooms[j]
            if a.storey == b.storey and shared_wall_mm(a, b) >= MIN_SHARED_WALL_MM:
                parent[find(i)] = find(j)
    groups: dict[int, list[str]] = {}
    for i, room in enumerate(rooms):
        groups.setdefault(find(i), []).append(room.id)
    return list(groups.values())


def _cells(rects: Sequence[Rect]) -> tuple[list[int], list[int], list[list[bool]]]:
    """Koordinatenkompression: Belegung der Zellen zwischen allen Rechteckkanten."""
    xs = sorted({v for r in rects for v in (r.x_mm, r.right)})
    ys = sorted({v for r in rects for v in (r.y_mm, r.bottom)})
    occupied = [[False] * max(len(ys) - 1, 0) for _ in range(max(len(xs) - 1, 0))]
    for r in rects:
        for i in range(bisect_left(xs, r.x_mm), bisect_left(xs, r.right)):
            for j in range(bisect_left(ys, r.y_mm), bisect_left(ys, r.bottom)):
                occupied[i][j] = True
    return xs, ys, occupied


def footprint_stats(rects: Sequence[Rect]) -> FootprintStats:
    """Umfang (alle Außenkanten, auch um geschlossene Lücken), Ecken des Umrisses und die
    Fläche geschlossener Lücken (Zellen, die nicht über freie Zellen nach außen führen)."""
    if not rects:
        return FootprintStats(0, 0, 0)
    xs, ys, occ = _cells(rects)
    nx, ny = len(xs) - 1, len(ys) - 1

    def at(i: int, j: int) -> bool:
        return 0 <= i < nx and 0 <= j < ny and occ[i][j]

    perimeter = 0
    for i in range(-1, nx):
        for j in range(ny):
            if at(i, j) != at(i + 1, j):
                perimeter += ys[j + 1] - ys[j]
    for i in range(nx):
        for j in range(-1, ny):
            if at(i, j) != at(i, j + 1):
                perimeter += xs[i + 1] - xs[i]

    corners = 0
    for i in range(nx + 1):
        for j in range(ny + 1):
            quad = (at(i - 1, j - 1), at(i, j - 1), at(i - 1, j), at(i, j))
            filled = sum(quad)
            if filled in (1, 3):
                corners += 1
            elif filled == 2 and quad[0] == quad[3]:  # diagonal: zwei Ecken im selben Punkt
                corners += 2

    outside = {(-1, -1)}
    queue = deque(outside)
    while queue:
        i, j = queue.popleft()
        for ni, nj in ((i + 1, j), (i - 1, j), (i, j + 1), (i, j - 1)):
            if -1 <= ni <= nx and -1 <= nj <= ny and (ni, nj) not in outside and not at(ni, nj):
                outside.add((ni, nj))
                queue.append((ni, nj))
    holes = sum(
        (xs[i + 1] - xs[i]) * (ys[j + 1] - ys[j])
        for i in range(nx)
        for j in range(ny)
        if not occ[i][j] and (i, j) not in outside
    )
    return FootprintStats(perimeter, corners, holes)


def outline_stats(rects: Sequence[Rect]) -> tuple[int, int]:
    """(Umfang in mm, Anzahl Ecken) des Umrisses."""
    stats = footprint_stats(rects)
    return stats.perimeter_mm, stats.corners
