"""Obergeschoss: wird nach dem Erdgeschoss in denselben Umriss geplant.
Die Treppe liegt oben genau über der Treppe unten; die Räume oben füllen den Umriss."""

import time
from collections.abc import Mapping, Sequence

from hausplaner.engine.solver import MIN_RUN_S, Candidate, SolveStatus, solve_filled
from hausplaner.engine.validate import validate
from hausplaner.model.schema import (
    Layout,
    PlacedRoom,
    Rect,
    RoomProgram,
    RoomType,
)

# Die Räume oben werden höchstens so stark vergrößert bzw. verkleinert, damit sie den Umriss füllen.
MAX_GROW = 1.5
MIN_SHRINK = 0.9
SHRUNK_REASON = "Mit größeren Räumen käme man nicht in jedes Zimmer, ohne durch ein anderes zu gehen."
SHRUNK_NOTE = f"Im Obergeschoss bleibt Platz frei: {SHRUNK_REASON}"
NO_STAIRS = (
    "Das Obergeschoss wurde nicht geplant: Im Raumprogramm fehlt eine Treppe in beiden Geschossen."
)


def _num(value: float) -> str:
    return f"{value:.1f}".rstrip("0").rstrip(".").replace(".", ",")


def footprint(rooms: Sequence[Rect], grid_mm: int) -> tuple[Rect, list[Rect]]:
    """Umriss-Quader der Räume und die Rechtecke darin, die kein Raum bedeckt."""
    x0 = min(r.x_mm for r in rooms)
    y0 = min(r.y_mm for r in rooms)
    x1 = max(r.right for r in rooms)
    y1 = max(r.bottom for r in rooms)
    bbox = Rect(x_mm=x0, y_mm=y0, width_mm=x1 - x0, depth_mm=y1 - y0)
    cols, rows = (x1 - x0) // grid_mm, (y1 - y0) // grid_mm
    filled = [[False] * cols for _ in range(rows)]
    for r in rooms:
        for row in range((r.y_mm - y0) // grid_mm, (r.bottom - y0) // grid_mm):
            for col in range((r.x_mm - x0) // grid_mm, (r.right - x0) // grid_mm):
                filled[row][col] = True
    # Leere Zellen zeilenweise zu Läufen, gleiche Läufe untereinander zu Rechtecken.
    open_runs: dict[tuple[int, int], int] = {}  # (Spalte von, bis) → Startzeile
    cutouts: list[Rect] = []

    def close(run: tuple[int, int], start: int, end: int) -> None:
        cutouts.append(Rect(
            x_mm=x0 + run[0] * grid_mm, y_mm=y0 + start * grid_mm,
            width_mm=(run[1] - run[0]) * grid_mm, depth_mm=(end - start) * grid_mm,
        ))

    for row in range(rows + 1):
        runs: set[tuple[int, int]] = set()
        if row < rows:
            col = 0
            while col < cols:
                if filled[row][col]:
                    col += 1
                    continue
                start = col
                while col < cols and not filled[row][col]:
                    col += 1
                runs.add((start, col))
        for run in [r for r in open_runs if r not in runs]:
            close(run, open_runs.pop(run), row)
        for run in runs:
            open_runs.setdefault(run, row)
    return bbox, cutouts


def add_upper(
    program: RoomProgram,
    candidate: Candidate,
    *,
    time_limit_s: float,
    cutouts: Sequence[Rect] = (),
    fixed: Mapping[str, Rect] | None = None,
    near: Layout | None = None,
    grid_mm: int = 500,
    open_ids: Sequence[str] = (),
) -> tuple[Candidate, str]:
    """Plant die Räume des Obergeschosses über das Erdgeschoss von `candidate`.
    Über den Räumen `open_ids` (Carport) liegt kein Obergeschoss.
    Liefert den ergänzten Kandidaten und einen Hinweis (leer, wenn alles geklappt hat)."""
    upper_reqs = [r for r in program.rooms if r.storey == 1]
    if not upper_reqs:
        return candidate, ""
    reqs = {r.id: r for r in program.rooms}
    ground = [r for r in candidate.layout.rooms if r.storey == 0]
    stairs_down = [r for r in ground if r.id in reqs and reqs[r.id].type == RoomType.STAIRS]
    stairs_up = [r for r in upper_reqs if r.type == RoomType.STAIRS]
    if not stairs_down or not stairs_up or not ground:
        return candidate, NO_STAIRS
    stair, stair_req = stairs_down[0], stairs_up[0]

    below = [r for r in ground if r.id not in open_ids] if stair.id not in open_ids else ground
    bbox, holes = footprint(below, grid_mm)
    available = sum(r.area_m2 for r in below) - stair.area_m2
    others = [r for r in upper_reqs if r.id != stair_req.id]
    wanted = sum(r.target_area_m2 for r in others)
    if not others or wanted <= 0:
        return candidate, ""
    scale = available / wanted
    if scale < MIN_SHRINK:
        return candidate, (
            f"Das Obergeschoss wurde nicht geplant: Die Räume oben brauchen {_num(wanted)} m², "
            f"über dem Erdgeschoss sind aber nur {_num(available)} m² Platz. "
            "Macht Räume oben kleiner, legt einen nach unten oder vergrößert das Erdgeschoss."
        )
    note = ""
    if scale > MAX_GROW:
        note = (
            f"Im Obergeschoss bleibt Platz frei: Die Räume oben brauchen nur {_num(wanted)} m² "
            f"von {_num(available)} m². Ihr könnt oben weitere Räume einplanen."
        )
        scale = MAX_GROW

    stair_rect = Rect(x_mm=stair.x_mm, y_mm=stair.y_mm, width_mm=stair.width_mm, depth_mm=stair.depth_mm)

    def attempt(factor: float, budget_s: float):
        rooms = []
        for req in upper_reqs:
            if req.id == stair_req.id:
                rooms.append(req.model_copy(update={
                    "target_area_m2": stair.area_m2, "area_tolerance_pct": 0.0,
                    "min_width_mm": min(stair.width_mm, stair.depth_mm, req.min_width_mm),
                }))
            else:
                rooms.append(req.model_copy(update={
                    "target_area_m2": round(req.target_area_m2 * factor, 2),
                    "area_tolerance_pct": max(req.area_tolerance_pct, 10.0),
                }))
        ids = {r.id for r in rooms}
        sub = program.model_copy(update={
            "envelope": bbox,
            "rooms": rooms,
            "relationships": [r for r in program.relationships if r.from_id in ids and r.to_id in ids],
        })
        return solve_filled(
            sub, candidates=1, grid_mm=grid_mm, time_limit_s=budget_s / 2,
            fallback_s=budget_s, storey=1,
            cutouts=holes, fixed={stair_req.id: stair_rect}, near=near,
        )

    # Zu groß gewordene Räume erreichen nicht alle Flur oder Treppe: dann schrittweise kleiner.
    steps = [scale]
    for step in ((scale + 1) / 2, 1.0):
        if scale > 1 and step < steps[-1]:
            steps.append(step)
    started = time.monotonic()
    result = None
    for i, factor in enumerate(steps):
        remaining = time_limit_s - (time.monotonic() - started)
        if i > 0 and remaining < MIN_RUN_S:
            break
        result = attempt(factor, remaining)
        if result.status == SolveStatus.OK and result.candidates:
            if i > 0:
                # Steht schon "Platz bleibt frei" da, kommt nur der zweite Grund dazu.
                note = f"{note} {SHRUNK_REASON}" if note else SHRUNK_NOTE
            break
        if result.status != SolveStatus.INFEASIBLE:
            break
    if result is None or result.status != SolveStatus.OK or not result.candidates:
        return candidate, "Das Obergeschoss ließ sich über diesem Erdgeschoss nicht anordnen."

    merged = Layout(rooms=[*ground, *result.candidates[0].layout.rooms])
    fixed = fixed or {}
    previous = (
        Layout(rooms=[
            PlacedRoom(id=rid, x_mm=r.x_mm, y_mm=r.y_mm, width_mm=r.width_mm,
                       depth_mm=r.depth_mm, storey=0)
            for rid, r in sorted(fixed.items())
        ])
        if fixed else None
    )
    report = validate(program, merged, previous=previous, locked_ids=tuple(sorted(fixed)),
                      cutouts=cutouts)
    if not report.valid:
        return candidate, "Das Obergeschoss ließ sich über diesem Erdgeschoss nicht anordnen."
    return Candidate(layout=merged, report=report), note
