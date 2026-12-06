"""CP-SAT-Solver: platziert das Raumprogramm (Phase 1: nur Geschoss 0) im Raster
und liefert mehrere unterschiedliche, vom Validator geprüfte Kandidaten."""

import logging
import math
import time
from dataclasses import dataclass
from enum import StrEnum

from ortools.sat.python import cp_model

from hausplaner.engine.validate import (
    CROSS_STOREY_MESSAGE,
    CheckResult,
    CheckStatus,
    ValidationReport,
    validate,
)
from hausplaner.model.schema import (
    MAX_ASPECT_RATIO,
    MIN_SHARED_WALL_MM,
    ApiModel,
    Layout,
    PlacedRoom,
    Priority,
    RoomProgram,
    RoomRequirement,
)

logger = logging.getLogger(__name__)

MISSING_ROOM_COST = 1000
MISSED_RELATION_COST = 100
MIN_RUN_S = 0.05


class SolveStatus(StrEnum):
    OK = "OK"
    INFEASIBLE = "INFEASIBLE"
    TIMEOUT = "TIMEOUT"


class Candidate(ApiModel):
    layout: Layout
    report: ValidationReport


class SolveResult(ApiModel):
    status: SolveStatus
    candidates: list[Candidate]
    message: str


@dataclass
class _RoomVars:
    req: RoomRequirement
    present: cp_model.IntVar
    x: cp_model.IntVar
    y: cp_model.IntVar
    w: cp_model.IntVar
    d: cp_model.IntVar


def _num(value: float) -> str:
    text = f"{value:.2f}".rstrip("0").rstrip(".")
    return text.replace(".", ",")


def _size_options(
    req: RoomRequirement, grid_mm: int, env_w: int, env_d: int
) -> list[tuple[int, int, int]]:
    """Alle (w, d, Abweichung in 0,01 m²) in Rastereinheiten, die Mindestbreite,
    Seitenverhältnis und Flächentoleranz (wie im Validator) erfüllen."""
    options = []
    tolerance = req.target_area_m2 * req.area_tolerance_pct / 100
    start = max(1, math.ceil(req.min_width_mm / grid_mm))
    for w in range(start, env_w + 1):
        for d in range(start, env_d + 1):
            if max(w, d) > MAX_ASPECT_RATIO * min(w, d):
                continue
            actual = (w * grid_mm) * (d * grid_mm) / 1e6
            deviation = abs(actual - req.target_area_m2)
            if deviation <= tolerance:
                options.append((w, d, round(deviation * 100)))
    return options


def _no_option_reason(req: RoomRequirement, env_w_mm: int, env_d_mm: int) -> str:
    if req.min_width_mm > min(env_w_mm, env_d_mm):
        side = "Hüllentiefe" if env_d_mm <= env_w_mm else "Hüllenbreite"
        return (
            f"Raum '{req.id}': Mindestbreite {req.min_width_mm} mm ist größer als die "
            f"{side} {min(env_w_mm, env_d_mm)} mm."
        )
    return (
        f"Raum '{req.id}': Keine Rastergröße erfüllt zugleich Fläche "
        f"{_num(req.target_area_m2)} m² ±{_num(req.area_tolerance_pct)} %, "
        f"Mindestbreite {req.min_width_mm} mm und Seitenverhältnis ≤ "
        f"{_num(MAX_ASPECT_RATIO)} in der Hülle {env_w_mm} × {env_d_mm} mm."
    )


def _ground_program(program: RoomProgram, dropped: frozenset[str] = frozenset()) -> RoomProgram:
    """Teilprogramm nur mit Räumen (und Beziehungen) im Geschoss 0, ohne `dropped`."""
    rooms = [r for r in program.rooms if r.storey == 0 and r.id not in dropped]
    ids = {r.id for r in rooms}
    rels = [
        r for r in program.relationships if r.from_id in ids and r.to_id in ids
    ]
    return program.model_copy(update={"rooms": rooms, "relationships": rels})


def _build_model(
    program: RoomProgram,
    options: dict[str, list[tuple[int, int, int]]],
    grid_mm: int,
    env_w: int,
    env_d: int,
) -> tuple[cp_model.CpModel, list[_RoomVars]]:
    model = cp_model.CpModel()
    rooms: list[_RoomVars] = []
    x_intervals, y_intervals = [], []
    objective = []

    for req in program.rooms:
        opts = options[req.id]
        rid = req.id
        present = model.new_bool_var(f"present_{rid}")
        if req.priority == Priority.REQUIRED:
            model.add(present == 1)
        else:
            objective.append(MISSING_ROOM_COST * (1 - present))
        w = model.new_int_var_from_domain(
            cp_model.Domain.from_values(sorted({o[0] for o in opts})), f"w_{rid}"
        )
        d = model.new_int_var_from_domain(
            cp_model.Domain.from_values(sorted({o[1] for o in opts})), f"d_{rid}"
        )
        dev = model.new_int_var(0, max(o[2] for o in opts), f"dev_{rid}")
        model.add_allowed_assignments([w, d, dev], opts)
        x = model.new_int_var(0, env_w, f"x_{rid}")
        y = model.new_int_var(0, env_d, f"y_{rid}")
        x_end = model.new_int_var(0, env_w, f"xe_{rid}")
        y_end = model.new_int_var(0, env_d, f"ye_{rid}")
        x_intervals.append(
            model.new_optional_interval_var(x, w, x_end, present, f"ix_{rid}")
        )
        y_intervals.append(
            model.new_optional_interval_var(y, d, y_end, present, f"iy_{rid}")
        )
        # Containment: Ende ≤ Hüllenmaß gilt auch für abwesende Räume (harmlos).
        model.add(x + w == x_end)
        model.add(y + d == y_end)
        dev_cost = model.new_int_var(0, max(o[2] for o in opts), f"devc_{rid}")
        model.add(dev_cost == dev).only_enforce_if(present)
        model.add(dev_cost == 0).only_enforce_if(present.Not())
        objective.append(dev_cost)
        rooms.append(_RoomVars(req, present, x, y, w, d))

    model.add_no_overlap_2d(x_intervals, y_intervals)

    by_id = {r.req.id: r for r in rooms}
    wall = math.ceil(MIN_SHARED_WALL_MM / grid_mm)
    for i, rel in enumerate(program.relationships):
        a, b = by_id[rel.from_id], by_id[rel.to_id]
        cases = []
        # (Berührung, Start/Ende der Gegenachse von a und b)
        for name, touch_lhs, touch_rhs, a0, a1, b0, b1 in (
            ("links", a.x + a.w, b.x, a.y, a.y + a.d, b.y, b.y + b.d),
            ("rechts", b.x + b.w, a.x, a.y, a.y + a.d, b.y, b.y + b.d),
            ("oben", a.y + a.d, b.y, a.x, a.x + a.w, b.x, b.x + b.w),
            ("unten", b.y + b.d, a.y, a.x, a.x + a.w, b.x, b.x + b.w),
        ):
            case = model.new_bool_var(f"rel{i}_{name}")
            model.add(touch_lhs == touch_rhs).only_enforce_if(case)
            # Überlappung min(a1, b1) − max(a0, b0) ≥ wall
            for end in (a1, b1):
                for begin in (a0, b0):
                    model.add(end - begin >= wall).only_enforce_if(case)
            model.add_implication(case, a.present)
            model.add_implication(case, b.present)
            cases.append(case)
        if rel.priority == Priority.REQUIRED:
            model.add(sum(cases) >= 1).only_enforce_if([a.present, b.present])
        else:
            satisfied = model.new_bool_var(f"rel{i}_ok")
            model.add(sum(cases) >= 1).only_enforce_if(satisfied)
            objective.append(MISSED_RELATION_COST * (1 - satisfied))

    model.minimize(sum(objective))
    return model, rooms


def _exclude(
    model: cp_model.CpModel,
    rooms: list[_RoomVars],
    previous: dict[str, tuple[int, int, int, int]],
    min_diff: int,
    tag: str,
) -> None:
    """Mindestens min_diff Räume müssen sich vom bisherigen Kandidaten unterscheiden
    (Position/Größe, oder Anwesenheit)."""
    diffs = []
    for r in rooms:
        rid = r.req.id
        diff = model.new_bool_var(f"diff_{tag}_{rid}")
        old = previous.get(rid)
        if old is None:
            model.add_implication(diff, r.present)
        else:
            reasons = [r.present.Not()]
            for var, value, axis in zip((r.x, r.y, r.w, r.d), old, "xywd"):
                neq = model.new_bool_var(f"neq_{tag}_{rid}_{axis}")
                model.add(var != value).only_enforce_if(neq)
                reasons.append(neq)
            model.add_bool_or(reasons).only_enforce_if(diff)
        diffs.append(diff)
    model.add(sum(diffs) >= min_diff)


def solve(
    program: RoomProgram,
    *,
    candidates: int = 3,
    grid_mm: int = 500,
    time_limit_s: float = 10.0,
    seed: int = 0,
) -> SolveResult:
    skipped = [r.id for r in program.rooms if r.storey != 0]
    skipped_note = (
        " Nicht platziert (Phase 1 plant nur Geschoss 0): " + ", ".join(skipped) + "."
        if skipped
        else ""
    )
    ground = _ground_program(program)
    extra: list[CheckResult] = [
        CheckResult(
            rule_id="room.present",
            status=CheckStatus.NOT_CHECKED,
            element_ids=[rid],
            message="Obergeschoss wird noch nicht geplant.",
        )
        for rid in skipped
    ]
    ground_ids = {r.id for r in ground.rooms}
    for rel in program.relationships:
        if rel.from_id not in ground_ids or rel.to_id not in ground_ids:
            if rel.from_id in skipped or rel.to_id in skipped:
                extra.append(
                    CheckResult(
                        rule_id="relationship",
                        status=CheckStatus.NOT_CHECKED,
                        element_ids=sorted([rel.from_id, rel.to_id]),
                        message=CROSS_STOREY_MESSAGE,
                    )
                )
    if not ground.rooms:
        return SolveResult(
            status=SolveStatus.INFEASIBLE,
            candidates=[],
            message="Keine Räume im Geschoss 0 – nichts zu planen." + skipped_note,
        )

    env = ground.envelope
    env_w, env_d = env.width_mm // grid_mm, env.depth_mm // grid_mm

    # Vorprüfung 1: jeder Raum braucht mindestens eine zulässige Größe.
    options = {
        r.id: _size_options(r, grid_mm, env_w, env_d) for r in ground.rooms
    }
    # Wunschräume ohne zulässige Größe werden weggelassen, Pflichträume nicht.
    dropped = [
        r.id
        for r in ground.rooms
        if not options[r.id] and r.priority != Priority.REQUIRED
    ]
    dropped_note = ""
    if dropped:
        dropped_note = "".join(
            f" Wunschraum „{rid}“ passt in keiner zulässigen Größe und wurde weggelassen."
            for rid in dropped
        )
        skipped_note += dropped_note
        extra.extend(
            CheckResult(
                rule_id="room.present",
                status=CheckStatus.WARNING,
                element_ids=[rid],
                message=f"Wunschraum '{rid}' passt in keiner zulässigen Größe und wurde weggelassen.",
            )
            for rid in dropped
        )
        ground = _ground_program(program, frozenset(dropped))
        for rid in dropped:
            options.pop(rid)
        if not ground.rooms:
            return SolveResult(
                status=SolveStatus.INFEASIBLE,
                candidates=[],
                message="Kein Raum im Geschoss 0 ist platzierbar." + skipped_note,
            )
    problems = [
        _no_option_reason(r, env_w * grid_mm, env_d * grid_mm)
        for r in ground.rooms
        if not options[r.id]
    ]
    if problems:
        return SolveResult(
            status=SolveStatus.INFEASIBLE,
            candidates=[],
            message=" ".join(problems) + skipped_note,
        )

    # Vorprüfung 2: minimale Pflichtfläche passt in die Hülle.
    required = [r for r in ground.rooms if r.priority == Priority.REQUIRED]
    min_area_units = sum(min(w * d for w, d, _ in options[r.id]) for r in required)
    if min_area_units > env_w * env_d:
        target = sum(r.target_area_m2 for r in required)
        min_area = min_area_units * grid_mm * grid_mm / 1e6
        return SolveResult(
            status=SolveStatus.INFEASIBLE,
            candidates=[],
            message=(
                f"Die Pflichträume brauchen zusammen {_num(target)} m² "
                f"(mindestens {_num(min_area)} m² im Raster), die Gebäudehülle "
                f"bietet nur {_num(env.area_m2)} m²." + skipped_note
            ),
        )

    model, rooms = _build_model(ground, options, grid_mm, env_w, env_d)
    min_diff = max(1, math.ceil(len(rooms) / 3))
    wanted = max(1, candidates)
    deadline = time.monotonic() + time_limit_s

    found: list[Candidate] = []
    for run in range(wanted):
        remaining = deadline - time.monotonic()
        if run > 0 and remaining < MIN_RUN_S:
            break
        # Lauf 0 bekommt das ganze Budget; spätere Läufe teilen sich den Rest.
        run_limit = remaining if run == 0 else remaining / (wanted - run)
        solver = cp_model.CpSolver()
        solver.parameters.num_workers = 1
        solver.parameters.random_seed = seed
        solver.parameters.max_time_in_seconds = max(run_limit, 0.001)
        status = solver.solve(model)

        if status not in (cp_model.OPTIMAL, cp_model.FEASIBLE):
            if run == 0:
                if status == cp_model.INFEASIBLE:
                    return SolveResult(
                        status=SolveStatus.INFEASIBLE,
                        candidates=[],
                        message=(
                            "Das Raumprogramm lässt sich in der Gebäudehülle nicht "
                            "anordnen (Flächen, Mindestbreiten und Pflicht-Beziehungen "
                            "sind zusammen nicht erfüllbar)." + skipped_note
                        ),
                    )
                if status == cp_model.UNKNOWN:
                    return SolveResult(
                        status=SolveStatus.TIMEOUT,
                        candidates=[],
                        message=(
                            f"Innerhalb von {_num(time_limit_s)} s wurde keine Lösung "
                            "gefunden." + skipped_note
                        ),
                    )
                raise RuntimeError(f"CP-SAT-Modell fehlerhaft: {solver.status_name(status)}")
            break  # keine weitere unterschiedliche Lösung (oder Zeit aufgebraucht)

        placed = []
        values: dict[str, tuple[int, int, int, int]] = {}
        for r in rooms:
            if not solver.boolean_value(r.present):
                continue
            x, y, w, d = (solver.value(v) for v in (r.x, r.y, r.w, r.d))
            values[r.req.id] = (x, y, w, d)
            placed.append(
                PlacedRoom(
                    id=r.req.id,
                    x_mm=env.x_mm + x * grid_mm,
                    y_mm=env.y_mm + y * grid_mm,
                    width_mm=w * grid_mm,
                    depth_mm=d * grid_mm,
                    storey=0,
                )
            )
        layout = Layout(rooms=placed)
        report = validate(ground, layout)
        if extra:
            merged = sorted(
                [*report.results, *extra], key=lambda r: (r.rule_id, r.element_ids)
            )
            report = report.model_copy(update={"results": merged})
        if report.valid:
            found.append(Candidate(layout=layout, report=report))
        else:
            logger.error(
                "Solver-Kandidat %d verletzt den Validator (Bug): %s",
                run + 1,
                [r.message for r in report.results if r.status == "FAIL"],
            )
        _exclude(model, rooms, values, min_diff, tag=str(run))

    if not found:
        # Der Solver fand Lösungen, der Validator lehnte alle ab: das ist ein Bug,
        # kein unlösbares Programm.
        raise RuntimeError("Solver-Kandidaten wurden vom Validator alle abgelehnt.")
    if len(found) < wanted:
        message = f"Nur {len(found)} von {wanted} gewünschten Kandidaten gefunden."
    else:
        message = (
            "1 Kandidat gefunden." if len(found) == 1 else f"{len(found)} Kandidaten gefunden."
        )
    return SolveResult(status=SolveStatus.OK, candidates=found, message=message + skipped_note)
