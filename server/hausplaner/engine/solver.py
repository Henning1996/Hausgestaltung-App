"""CP-SAT-Solver: platziert das Raumprogramm (je Aufruf ein Geschoss) im Raster
und liefert mehrere unterschiedliche, vom Validator geprüfte Kandidaten."""

import logging
import math
import time
from collections.abc import Collection, Mapping, Sequence
from dataclasses import dataclass
from enum import StrEnum
from types import MappingProxyType

from ortools.sat.python import cp_model

from hausplaner.engine.circulation import ALLOWED_PARENTS, PREFER_HALL, may_hang_on, root_id
from hausplaner.engine.compass import EnvSide
from hausplaner.engine.geometry import contains, overlap_area_mm2
from hausplaner.engine.validate import (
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
    Rect,
    RoomProgram,
    RoomRequirement,
    RoomType,
    area_bounds_m2,
    max_aspect_ratio,
)

logger = logging.getLogger(__name__)

MISSING_ROOM_COST = 3000
MISSED_RELATION_COST = 400
MISSED_FACADE_COST = 800
# Nähe zum Vorlayout (Überarbeiten) gewinnt gegen kleine Kompaktheitsgewinne.
MOVE_COST_PER_UNIT = 20
# Außenwand kostet Geld (und Ecken entstehen aus Wandversprüngen): je Rastereinheit Umfang.
PERIMETER_COST_PER_UNIT = 20
# Jede Rasterfläche (0,25 m²), die der Umriss-Quader mehr einnimmt als Räume und Aussparungen,
# kostet: Versprünge im Umriss sind Ecken und damit teuer.
WASTE_COST_PER_UNIT = 100
# Räume sollen eher quadratisch als schlauchartig sein: Strafe je 0,01 Seitenverhältnis über 1.
SHAPE_COST_PER_RATIO = 100
# Arbeiten, WC, Treppe, Hauswirtschaft dürfen am Wohnbereich hängen, lieber aber an der Diele
# (bewusst billiger als eine verfehlte Wunsch-Beziehung).
OFF_HALL_COST = 300
MIN_RUN_S = 0.05
DEFAULT_TIME_LIMIT_S = 10.0
# Unlösbar mit Laufwegen: so lange darf der Gegenversuch ohne sie höchstens dauern.
DIAGNOSE_S = 2.0
WALKWAY_NOTE = " Die Laufwege gehen so nicht auf: Nicht jeder Raum bekommt eine Wand zu Diele, Flur oder Wohnbereich."
_CIRCULATION_RULES = ("circulation.reachable", "circulation.living")
# Raumarten, an denen andere Räume hängen dürfen (neben dem Eingangsraum des Geschosses).
_PARENT_TYPES = frozenset().union(*ALLOWED_PARENTS.values())

GridRect = tuple[int, int, int, int]  # x, y, w, d in Rastereinheiten relativ zur Hülle
_NO_FIXED: Mapping = MappingProxyType({})  # leeres, unveränderliches Mapping


@dataclass(frozen=True)
class FacadeRule:
    """Wunsch: Raum `room_id` liegt an der Hüllenseite `side` (≥ MIN_SHARED_WALL_MM)."""

    room_id: str
    side: EnvSide
    priority: Priority


@dataclass(frozen=True)
class BesideRule:
    """Raum `other_id` liegt auf der Seite `side` von `room_id` und teilt mit ihm eine Wand
    von mindestens MIN_SHARED_WALL_MM."""

    room_id: str
    other_id: str
    side: EnvSide
    priority: Priority


# Reihenfolge der Fälle in `_touch_cases`: b rechts / links / unter / über a.
_BESIDE_CASE = {EnvSide.RIGHT: 0, EnvSide.LEFT: 1, EnvSide.BOTTOM: 2, EnvSide.TOP: 3}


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


def _to_grid(rect: Rect, env: Rect, grid_mm: int) -> GridRect | None:
    """Rechteck in Rasterkoordinaten relativ zur Hülle; None, wenn nicht rasterkonform."""
    values = (rect.x_mm - env.x_mm, rect.y_mm - env.y_mm, rect.width_mm, rect.depth_mm)
    if any(v % grid_mm for v in values):
        return None
    x, y, w, d = (v // grid_mm for v in values)
    return x, y, w, d


def _grid_overlap(a: GridRect, b: GridRect) -> bool:
    return (
        min(a[0] + a[2], b[0] + b[2]) > max(a[0], b[0])
        and min(a[1] + a[3], b[1] + b[3]) > max(a[1], b[1])
    )


def _size_options(
    req: RoomRequirement, grid_mm: int, env_w: int, env_d: int, *, wide_hall: bool = True
) -> list[tuple[int, int, int]]:
    """Alle (w, d, Abweichung in 0,01 m²) in Rastereinheiten, die Mindestbreite,
    Seitenverhältnis und Flächentoleranz (wie im Validator) erfüllen.
    `wide_hall=False`: die Diele bekommt nur die engen Grenzen der anderen Räume (kleinerer
    Suchraum); der Validator erlaubt weiterhin mehr."""
    options = []
    low, high = area_bounds_m2(req)
    max_ratio = max_aspect_ratio(req)
    if req.type == RoomType.HALLWAY and not wide_hall:
        high = req.target_area_m2 * (1 + req.area_tolerance_pct / 100)
        max_ratio = MAX_ASPECT_RATIO
    start = max(1, math.ceil(req.min_width_mm / grid_mm))
    for w in range(start, env_w + 1):
        for d in range(start, env_d + 1):
            if max(w, d) > max_ratio * min(w, d):
                continue
            actual = (w * grid_mm) * (d * grid_mm) / 1e6
            deviation = abs(actual - req.target_area_m2)
            if low - 1e-9 <= actual <= high + 1e-9:
                shape = SHAPE_COST_PER_RATIO * (max(w, d) / min(w, d) - 1)
                options.append((w, d, round(deviation * 100 + shape)))
    return options


def _no_option_reason(req: RoomRequirement, env_w_mm: int, env_d_mm: int) -> str:
    if req.min_width_mm > min(env_w_mm, env_d_mm):
        side = "Hüllentiefe" if env_d_mm <= env_w_mm else "Hüllenbreite"
        return (
            f"Raum '{req.id}': Mindestbreite {req.min_width_mm} mm ist größer als die "
            f"{side} {min(env_w_mm, env_d_mm)} mm."
        )
    low, high = area_bounds_m2(req)
    return (
        f"Raum '{req.id}': Keine Rastergröße erfüllt zugleich Fläche "
        f"{_num(low)} bis {_num(high)} m² (Ziel {_num(req.target_area_m2)} m²), "
        f"Mindestbreite {req.min_width_mm} mm und Seitenverhältnis ≤ "
        f"{_num(max_aspect_ratio(req))} in der Hülle {env_w_mm} × {env_d_mm} mm."
    )


def _storey_program(
    program: RoomProgram, storey: int = 0, dropped: frozenset[str] = frozenset()
) -> RoomProgram:
    """Teilprogramm nur mit Räumen (und Beziehungen) eines Geschosses, ohne `dropped`."""
    rooms = [r for r in program.rooms if r.storey == storey and r.id not in dropped]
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
    *,
    cutouts: Sequence[GridRect] = (),
    facade: Sequence[FacadeRule] = (),
    beside: Sequence[BesideRule] = (),
    fixed: Mapping[str, GridRect] = _NO_FIXED,
    near: Mapping[str, GridRect] = _NO_FIXED,
    connected: bool = True,
    fill: bool = False,
    stay: int | None = None,
    free: Collection[str] = (),
    storey: int = 0,
    circulation: bool = True,
) -> tuple[cp_model.CpModel, list[_RoomVars]]:
    """`circulation`: Laufwege erzwingen (siehe `_circulation`); aus nur zur Diagnose."""
    model = cp_model.CpModel()
    rooms: list[_RoomVars] = []
    x_intervals, y_intervals = [], []
    objective = []

    for req in program.rooms:
        opts = options[req.id]
        rid = req.id
        present = model.new_bool_var(f"present_{rid}")
        if req.priority == Priority.REQUIRED or rid in fixed:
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
        if rid in fixed:
            for var, value in zip((x, y, w, d), fixed[rid]):
                model.add(var == value)
        elif rid in near:
            # Das Vorlayout ist der Startpunkt der Suche: Es wird nur verbessert, nie unterboten.
            model.add_hint(present, 1)
            for var, value in zip((x, y, w, d), near[rid]):
                model.add_hint(var, value)
                # Gezielte Änderung: Räume, die nicht betroffen sind, bleiben fast, wo sie sind.
                if stay is not None and rid not in free:
                    model.add(var >= value - stay)
                    model.add(var <= value + stay)
            # Nähe zum Vorlayout: |Δx| + |Δy| + |Δw| + |Δd| Rasterschritte
            for var, value, axis in zip((x, y, w, d), near[rid], "xywd"):
                move = model.new_int_var(0, max(env_w, env_d) + abs(value), f"mv_{rid}_{axis}")
                model.add_abs_equality(move, var - value)
                objective.append(MOVE_COST_PER_UNIT * move)
        rooms.append(_RoomVars(req, present, x, y, w, d))

    # Aussparungen der Hausform: feste, immer vorhandene Rechtecke
    for i, (cx, cy, cw, cd) in enumerate(cutouts):
        x_intervals.append(model.new_fixed_size_interval_var(cx, cw, f"cx_{i}"))
        y_intervals.append(model.new_fixed_size_interval_var(cy, cd, f"cy_{i}"))

    model.add_no_overlap_2d(x_intervals, y_intervals)

    by_id = {r.req.id: r for r in rooms}
    wall = math.ceil(MIN_SHARED_WALL_MM / grid_mm)
    cut_area = sum(cw * cd for _, _, cw, cd in cutouts)
    if connected and not fill:
        adjacent, shared_total = _adjacency(model, rooms, wall)  # der Zusammenhang braucht alle
    elif circulation:
        adjacent, shared_total = _adjacency(model, rooms, wall, _walk_pairs(program, rooms, storey))
    else:
        adjacent, shared_total = {}, []
    if fill:
        # Räume überlappen weder einander noch die Aussparungen: Stimmt die Flächensumme,
        # ist die Hausform lückenlos gefüllt – der Umriss ist genau die gewählte Form
        # (und damit zusammenhängend, ohne Versprünge).
        areas = []
        for r in rooms:
            opts = options[r.req.id]
            area = model.new_int_var(0, env_w * env_d, f"area_{r.req.id}")
            model.add_allowed_assignments(
                [r.w, r.d, area], sorted({(w, d, w * d) for w, d, _ in opts})
            ).only_enforce_if(r.present)
            model.add(area == 0).only_enforce_if(r.present.Not())
            areas.append(area)
        model.add(sum(areas) == env_w * env_d - cut_area)
    elif connected:
        # Beim Überarbeiten zählt Nähe zum Vorlayout mehr als Kompaktheit (nur ein Fünftel).
        objective.extend(_connect_rooms(model, rooms, adjacent, shared_total, env_w, env_d,
                                        cut_area, weight=5 if near else 1))
    if circulation:
        _circulation(model, program, rooms, adjacent, storey)
        objective.extend(_off_hall_costs(model, program, rooms, adjacent, storey))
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

    for i, rule in enumerate(facade):
        r = by_id.get(rule.room_id)
        if r is None:
            continue
        # Raumkante auf der Hüllenseite, Überdeckung ≥ wall (die ganze Raumkante)
        edge, length = {
            EnvSide.TOP: (r.y == 0, r.w),
            EnvSide.BOTTOM: (r.y + r.d == env_d, r.w),
            EnvSide.LEFT: (r.x == 0, r.d),
            EnvSide.RIGHT: (r.x + r.w == env_w, r.d),
        }[rule.side]
        if rule.priority == Priority.REQUIRED:
            model.add(edge).only_enforce_if(r.present)
            model.add(length >= wall).only_enforce_if(r.present)
        else:
            satisfied = model.new_bool_var(f"facade{i}_ok")
            model.add(edge).only_enforce_if(satisfied)
            model.add(length >= wall).only_enforce_if(satisfied)
            model.add_implication(satisfied, r.present)
            objective.append(MISSED_FACADE_COST * (1 - satisfied))

    for i, rule in enumerate(beside):
        a, b = by_id.get(rule.room_id), by_id.get(rule.other_id)
        if a is None or b is None:
            continue
        case = _touch_cases(model, a, b, wall, f"beside{i}", lengths=False)[_BESIDE_CASE[rule.side]][0]
        if rule.priority == Priority.REQUIRED:
            model.add(case == 1).only_enforce_if([a.present, b.present])
        else:
            satisfied = model.new_bool_var(f"beside{i}_ok")
            model.add_implication(satisfied, case)
            objective.append(MISSED_RELATION_COST * (1 - satisfied))

    model.minimize(sum(objective))
    return model, rooms


def _touch_cases(
    model: cp_model.CpModel, a: _RoomVars, b: _RoomVars, wall: int, tag: str,
    lengths: bool = True,
) -> list[tuple[cp_model.IntVar, cp_model.IntVar | None]]:
    """Vier Fälle, in denen a und b mit mindestens `wall` gemeinsamer Kante aneinanderstoßen.
    Liefert je Fall (Fall-Variable, Länge der gemeinsamen Kante; 0, wenn der Fall nicht gilt;
    None ohne `lengths`)."""
    horizontal = (model.new_int_var(0, 10_000, f"{tag}_ox"), (a.x, a.x + a.w, b.x, b.x + b.w))
    vertical = (model.new_int_var(0, 10_000, f"{tag}_oy"), (a.y, a.y + a.d, b.y, b.y + b.d))
    out = []
    # (Name, Kante a, Kante b, Überlappung entlang der Gegenachse)
    for name, touch_lhs, touch_rhs, overlap in (
        ("links", a.x + a.w, b.x, vertical),
        ("rechts", b.x + b.w, a.x, vertical),
        ("oben", a.y + a.d, b.y, horizontal),
        ("unten", b.y + b.d, a.y, horizontal),
    ):
        length_var, (a0, a1, b0, b1) = overlap
        case = model.new_bool_var(f"{tag}_{name}")
        model.add(touch_lhs == touch_rhs).only_enforce_if(case)
        # Überlappung min(a1, b1) − max(a0, b0) ≥ wall
        for end in (a1, b1):
            for begin in (a0, b0):
                model.add(end - begin >= wall).only_enforce_if(case)
        model.add_implication(case, a.present)
        model.add_implication(case, b.present)
        if not lengths:
            out.append((case, None))
            continue
        length = model.new_int_var(0, 10_000, f"{tag}_{name}_len")
        lo = model.new_int_var(0, 10_000, f"{tag}_{name}_lo")
        hi = model.new_int_var(0, 10_000, f"{tag}_{name}_hi")
        model.add_max_equality(lo, [a0, b0])
        model.add_min_equality(hi, [a1, b1])
        model.add(length == hi - lo).only_enforce_if(case)
        model.add(length == 0).only_enforce_if(case.Not())
        out.append((case, length))
    del length_var
    return out


def _adjacency(
    model: cp_model.CpModel, rooms: list[_RoomVars], wall: int,
    pairs: Collection[tuple[int, int]] | None = None,
) -> tuple[dict[tuple[int, int], cp_model.IntVar], list]:
    """Nachbarschaft je Raumpaar (gemeinsame Wand ≥ wall; in beiden Richtungen abgelegt) und
    die Längen aller gemeinsamen Wände. `pairs` (i < j): nur diese Paare, sonst alle."""
    n = len(rooms)
    adjacent: dict[tuple[int, int], cp_model.IntVar] = {}
    shared_total = []
    for i in range(n):
        for j in range(i + 1, n):
            if pairs is not None and (i, j) not in pairs:
                continue
            cases = _touch_cases(model, rooms[i], rooms[j], wall, f"adj{i}_{j}",
                                 lengths=pairs is None)
            adj = model.new_bool_var(f"adj{i}_{j}")
            model.add_bool_or([c for c, _ in cases]).only_enforce_if(adj)
            for c, _ in cases:
                model.add_implication(c, adj)
            adjacent[(i, j)] = adjacent[(j, i)] = adj
            shared_total.extend(length for _, length in cases if length is not None)
    return adjacent, shared_total


def _walk_pairs(program: RoomProgram, rooms: list[_RoomVars], storey: int) -> set[tuple[int, int]]:
    """Raumpaare (i < j), deren Nachbarschaft die Laufwege brauchen: einer darf am anderen hängen.
    Deckt auch Wohnen/Essen an der Diele und die Vorliebe für die Diele ab."""
    root = root_id(program, storey)
    pairs = set()
    for k, a in enumerate(rooms):
        for m, b in enumerate(rooms):
            if k != m and may_hang_on(a.req.type, b.req.type, b.req.id == root):
                pairs.add((min(k, m), max(k, m)))
    return pairs


def _circulation(
    model: cp_model.CpModel,
    program: RoomProgram,
    rooms: list[_RoomVars],
    adjacent: Mapping[tuple[int, int], cp_model.IntVar],
    storey: int,
) -> None:
    """Laufwege wie im Validator: Jeder vorhandene Raum hängt über eine Kette erlaubter
    Elternräume (gemeinsame Wand ≥ Türbreite) am Eingangsraum; im Erdgeschoss liegt der
    Wohn- oder Essbereich direkt an der Diele."""
    root = root_id(program, storey)
    index = {r.req.id: k for k, r in enumerate(rooms)}
    if root not in index:
        return
    top = index[root]
    # Stufen nur, wo Ketten entstehen können: Wer nie Elternraum ist (Schlafen, Bad, Arbeiten …),
    # braucht nur einen erreichbaren Nachbarn – dessen Erreichbarkeit sichert sein eigener Baum.
    n = len(rooms)
    level = {
        k: model.new_int_var(0, n, f"walk_level{k}")
        for k, r in enumerate(rooms) if k == top or r.req.type in _PARENT_TYPES
    }
    model.add(level[top] == 0)
    for k, child in enumerate(rooms):
        if k == top:
            continue
        parents = []
        for m, parent in enumerate(rooms):
            if m == k or not may_hang_on(child.req.type, parent.req.type, m == top):
                continue
            hangs = model.new_bool_var(f"walk{k}_{m}")
            # Nachbarschaft ist auch für abwesende Räume eine Variable: Anwesenheit ausdrücklich.
            model.add_implication(hangs, adjacent[(k, m)])
            model.add_implication(hangs, parent.present)
            if k in level:
                model.add(level[m] + 1 <= level[k]).only_enforce_if(hangs)
            parents.append(hangs)
        if parents:
            model.add_bool_or(parents).only_enforce_if(child.present)
        else:
            model.add(child.present == 0)

    if storey != 0 or rooms[top].req.type != RoomType.HALLWAY:
        return
    living = [k for k, r in enumerate(rooms) if r.req.type in (RoomType.LIVING, RoomType.DINING)]
    at_hall = []
    for k in living:
        touches = model.new_bool_var(f"walk_living{k}")
        model.add_implication(touches, adjacent[(top, k)])
        model.add_implication(touches, rooms[k].present)
        at_hall.append(touches)
    for k in living:
        model.add_bool_or(at_hall).only_enforce_if(rooms[k].present)


def _off_hall_costs(
    model: cp_model.CpModel,
    program: RoomProgram,
    rooms: list[_RoomVars],
    adjacent: Mapping[tuple[int, int], cp_model.IntVar],
    storey: int,
) -> list:
    """Kosten für Arbeiten, WC, Treppe und Hauswirtschaft ohne türbreite Wand zu einem
    dielenartigen Raum (Flur oder Eingangsraum des Geschosses). Nur Vorliebe des Solvers."""
    root = root_id(program, storey)
    halls = [m for m, r in enumerate(rooms) if r.req.type == RoomType.HALLWAY or r.req.id == root]
    costs = []
    for k, r in enumerate(rooms):
        if r.req.type not in PREFER_HALL or r.req.id == root:
            continue
        on_hall = model.new_bool_var(f"on_hall{k}")
        model.add_bool_or([adjacent[(k, m)] for m in halls if m != k]).only_enforce_if(on_hall)
        model.add_implication(on_hall, r.present)
        costs.append(OFF_HALL_COST * (r.present - on_hall))
    return costs


def _connect_rooms(
    model: cp_model.CpModel, rooms: list[_RoomVars],
    adjacent: Mapping[tuple[int, int], cp_model.IntVar], shared_total: list,
    env_w: int, env_d: int, cut_area: int, weight: int = 1,
) -> list:
    """Alle vorhandenen Räume bilden einen zusammenhängenden Block (gemeinsame Wand ≥ wall,
    siehe `_adjacency`), und die Außenwand wird knapp gehalten. Liefert die Kostenterme."""
    n = len(rooms)

    # Baum zur Wurzel: Jeder andere Raum hat einen Nachbarn mit kleinerer Stufe.
    # Ist eine Diele (Flur) Pflicht, ist sie die Wurzel – dort kommt man ins Haus.
    hall = [k for k, r in enumerate(rooms)
            if r.req.type == RoomType.HALLWAY and r.req.priority == Priority.REQUIRED]
    level = [model.new_int_var(0, n, f"level{k}") for k in range(n)]
    root = [model.new_bool_var(f"root{k}") for k in range(n)]
    for k in range(n):
        model.add_implication(root[k], rooms[k].present)
        model.add(level[k] == 0).only_enforce_if(root[k])
        parents = []
        for m in range(n):
            if m == k:
                continue
            parent = model.new_bool_var(f"parent{k}_{m}")
            model.add_implication(parent, adjacent[(k, m)])
            model.add(level[m] + 1 <= level[k]).only_enforce_if(parent)
            parents.append(parent)
        model.add_bool_or([*parents, root[k]]).only_enforce_if(rooms[k].present)
    model.add(sum(root) == 1)
    if hall:
        model.add(root[hall[0]] == 1)

    # Außenumfang = Summe der Raumumfänge − 2 × gemeinsame Wandlänge (Räume überlappen nicht).
    perimeter = []
    for r in rooms:
        own = model.new_int_var(0, 2 * (env_w + env_d), f"per_{r.req.id}")
        model.add(own == 2 * (r.w + r.d)).only_enforce_if(r.present)
        model.add(own == 0).only_enforce_if(r.present.Not())
        perimeter.append(own)
    exterior = model.new_int_var(0, 4 * n * (env_w + env_d), "exterior")
    model.add(exterior == sum(perimeter) - 2 * sum(shared_total))

    # Umriss-Quader aller vorhandenen Räume; was darin weder Raum noch Aussparung ist, ist Versprung.
    min_x = model.new_int_var(0, env_w, "bbox_min_x")
    max_x = model.new_int_var(0, env_w, "bbox_max_x")
    min_y = model.new_int_var(0, env_d, "bbox_min_y")
    max_y = model.new_int_var(0, env_d, "bbox_max_y")
    area_terms = []
    for r in rooms:
        model.add(min_x <= r.x).only_enforce_if(r.present)
        model.add(min_y <= r.y).only_enforce_if(r.present)
        model.add(max_x >= r.x + r.w).only_enforce_if(r.present)
        model.add(max_y >= r.y + r.d).only_enforce_if(r.present)
        area = model.new_int_var(0, env_w * env_d, f"area_{r.req.id}")
        full = model.new_int_var(0, env_w * env_d, f"full_{r.req.id}")
        model.add_multiplication_equality(full, [r.w, r.d])
        model.add(area == full).only_enforce_if(r.present)
        model.add(area == 0).only_enforce_if(r.present.Not())
        area_terms.append(area)
    bbox = model.new_int_var(0, env_w * env_d, "bbox_area")
    model.add_multiplication_equality(bbox, [max_x - min_x, max_y - min_y])
    waste = model.new_int_var(0, env_w * env_d, "waste")
    model.add_max_equality(waste, [0, bbox - sum(area_terms) - cut_area])
    return [max(1, PERIMETER_COST_PER_UNIT // weight) * exterior,
            max(1, WASTE_COST_PER_UNIT // weight) * waste]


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


def solve(program: RoomProgram, **options) -> SolveResult:
    """Löst das Programm (Parameter siehe `_solve`). Die Diele darf laut Validator größer und
    länger sein als andere Räume; der Solver sucht aber zuerst mit den engen Grenzen (kleiner
    Suchraum, gleiche Qualität wie ohne Sonderregel) und weitet sie nur, wenn es so nicht geht.
    Bleibt es mit Laufwegen unlösbar, prüft ein kurzer Gegenversuch ohne sie, ob die Laufwege
    der Grund sind (dessen Lösung wird nie zurückgegeben). `circulation=False` nur zur Diagnose."""
    started = time.monotonic()
    budget = options.get("time_limit_s", DEFAULT_TIME_LIMIT_S)

    def remaining() -> float:
        # Alle Stufen teilen sich das Zeitbudget des Aufrufers.
        return budget - (time.monotonic() - started)

    result = _solve(program, wide_hall=False, **options)
    has_hall = any(r.type == RoomType.HALLWAY for r in program.rooms)
    if result.status == SolveStatus.INFEASIBLE and has_hall and remaining() >= MIN_RUN_S:
        result = _solve(program, wide_hall=True, **{**options, "time_limit_s": remaining()})
    if (
        result.status == SolveStatus.INFEASIBLE
        and options.get("circulation", True)
        # solve_filled verwirft die Meldung des Füll-Versuchs; die Zeit gehört dem zweiten Anlauf.
        and not options.get("fill", False)
        and remaining() >= MIN_RUN_S
    ):
        probe = _solve(program, wide_hall=True, **{
            **options, "candidates": 1, "circulation": False,
            "time_limit_s": min(DIAGNOSE_S, remaining()),
        })
        if probe.status == SolveStatus.OK:
            result = result.model_copy(update={"message": result.message + WALKWAY_NOTE})
    return result


def _solve(
    program: RoomProgram,
    *,
    wide_hall: bool,
    candidates: int = 3,
    grid_mm: int = 500,
    time_limit_s: float = DEFAULT_TIME_LIMIT_S,
    seed: int = 0,
    cutouts: Sequence[Rect] = (),
    facade: Sequence[FacadeRule] = (),
    beside: Sequence[BesideRule] = (),
    fixed: Mapping[str, Rect] = _NO_FIXED,
    near: Layout | None = None,
    min_diff: int | None = None,
    storey: int = 0,
    fill: bool = False,
    stay: int | None = None,
    free: Collection[str] = (),
    circulation: bool = True,
) -> SolveResult:
    """`cutouts` und `fixed` in absoluten Grundstücks-mm. `near`: Vorlayout, dem
    Kandidat 1 möglichst nahe kommen soll. `stay`: Räume aus `near` (außer `free`) dürfen
    Lage und Maße höchstens um so viele Rasterschritte ändern. `min_diff`: so viele Räume müssen sich
    zwischen Kandidaten unterscheiden (Standard: ein Drittel der Räume). `fill`: die Räume
    müssen die Hausform lückenlos füllen (sonst ist die Lösung unzulässig)."""
    skipped = [r.id for r in program.rooms if r.storey != storey]
    has_stairs = any(r.type == RoomType.STAIRS for r in program.rooms)
    skipped_note = (
        " Nicht platziert (anderes Geschoss): " + ", ".join(f"'{rid}'" for rid in skipped) + "."
        if skipped and storey == 0 and not has_stairs
        else ""
    )
    ground = _storey_program(program, storey)
    if not ground.rooms:
        return SolveResult(
            status=SolveStatus.INFEASIBLE,
            candidates=[],
            message=f"Keine Räume im Geschoss {storey} – nichts zu planen." + skipped_note,
        )

    env = ground.envelope
    env_w, env_d = env.width_mm // grid_mm, env.depth_mm // grid_mm

    def infeasible(message: str) -> SolveResult:
        return SolveResult(
            status=SolveStatus.INFEASIBLE, candidates=[], message=message + skipped_note
        )

    # Aussparungen der Hausform: rasterkonform, auf die Hülle zugeschnitten.
    cut_grid: list[GridRect] = []
    for cutout in cutouts:
        g = _to_grid(cutout, env, grid_mm)
        if g is None:
            return infeasible(
                f"Eine Aussparung der Hausform liegt nicht im Raster von {grid_mm} mm."
            )
        x0, y0 = max(g[0], 0), max(g[1], 0)
        x1, y1 = min(g[0] + g[2], env_w), min(g[1] + g[3], env_d)
        if x1 > x0 and y1 > y0:
            cut_grid.append((x0, y0, x1 - x0, y1 - y0))
    if any(_grid_overlap(a, b) for i, a in enumerate(cut_grid) for b in cut_grid[i + 1:]):
        return infeasible("Die Aussparungen der Hausform überlappen sich.")

    # Vorprüfung 1: jeder Raum braucht mindestens eine zulässige Größe.
    options = {
        r.id: _size_options(r, grid_mm, env_w, env_d, wide_hall=wide_hall) for r in ground.rooms
    }

    # Festgehaltene Räume: liegen genau so in der Hülle, im Raster, in zulässiger Größe.
    fixed_grid: dict[str, GridRect] = {}
    for rid in sorted(fixed):
        rect = fixed[rid]
        if rid not in options:
            return infeasible(
                f"Festgehaltener Raum '{rid}' steht nicht im Raumprogramm dieses Geschosses."
            )
        g = _to_grid(rect, env, grid_mm)
        if not contains(env, rect) or (
            g is not None and (g[0] + g[2] > env_w or g[1] + g[3] > env_d)
        ):
            return infeasible(
                f"Festgehaltener Raum '{rid}' liegt nicht vollständig in der Gebäudehülle."
            )
        if g is None:
            return infeasible(
                f"Festgehaltener Raum '{rid}' liegt nicht im Raster von {grid_mm} mm."
            )
        if (g[2], g[3]) not in {(o[0], o[1]) for o in options[rid]}:
            return infeasible(f"Raum '{rid}' hat festgehalten eine unzulässige Größe.")
        if any(overlap_area_mm2(rect, c) > 0 for c in cutouts):
            return infeasible(
                f"Festgehaltener Raum '{rid}' liegt in einer Aussparung der Hausform."
            )
        fixed_grid[rid] = g

    near_grid: dict[str, GridRect] = {}
    if near is not None:
        for room in near.rooms:
            if room.storey == storey and room.id in options and room.id not in fixed_grid:
                near_grid[room.id] = (
                    round((room.x_mm - env.x_mm) / grid_mm),
                    round((room.y_mm - env.y_mm) / grid_mm),
                    round(room.width_mm / grid_mm),
                    round(room.depth_mm / grid_mm),
                )
    # Wunschräume ohne zulässige Größe werden weggelassen, Pflichträume nicht.
    dropped = [
        r.id
        for r in ground.rooms
        if not options[r.id] and r.priority != Priority.REQUIRED
    ]
    dropped_note = ""
    if dropped:
        dropped_note = "".join(
            f" Wunschraum '{rid}' passt in keiner zulässigen Größe und wurde weggelassen."
            for rid in dropped
        )
        skipped_note += dropped_note
        ground = _storey_program(program, storey, frozenset(dropped))
        for rid in dropped:
            options.pop(rid)
        if not ground.rooms:
            return SolveResult(
                status=SolveStatus.INFEASIBLE,
                candidates=[],
                message=f"Kein Raum im Geschoss {storey} ist platzierbar." + skipped_note,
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
    cut_units = sum(w * d for _, _, w, d in cut_grid)
    if min_area_units > env_w * env_d - cut_units:
        target = sum(r.target_area_m2 for r in required)
        min_area = min_area_units * grid_mm * grid_mm / 1e6
        if cut_grid:
            available = env.area_m2 - cut_units * grid_mm * grid_mm / 1e6
            offer = f"bietet abzüglich der Aussparungen nur {_num(available)} m²."
        else:
            offer = f"bietet nur {_num(env.area_m2)} m²."
        return infeasible(
            f"Die Pflichträume brauchen zusammen {_num(target)} m² "
            f"(mindestens {_num(min_area)} m² im Raster), die Gebäudehülle " + offer
        )

    model, rooms = _build_model(
        ground,
        options,
        grid_mm,
        env_w,
        env_d,
        cutouts=cut_grid,
        facade=facade,
        beside=beside,
        fixed=fixed_grid,
        near=near_grid,
        fill=fill,
        stay=stay,
        free=free,
        storey=storey,
        circulation=circulation,
    )
    if min_diff is None:
        min_diff = math.ceil(len(rooms) / 3)
    min_diff = max(1, min_diff)
    fixed_layout = (
        Layout(rooms=[
            PlacedRoom(id=rid, x_mm=r.x_mm, y_mm=r.y_mm, width_mm=r.width_mm,
                       depth_mm=r.depth_mm, storey=storey)
            for rid, r in sorted(fixed.items())
        ])
        if fixed
        else None
    )
    extra_rules = [
        name
        for name, active in (
            ("Aussparungen", cut_grid),
            ("Pflicht-Fassadenseiten", [f for f in facade if f.priority == Priority.REQUIRED]),
            ("festgehaltene Räume", fixed_grid),
        )
        if active
    ]
    rule_names = ["Flächen", "Mindestbreiten", "Pflicht-Beziehungen", *extra_rules]
    constraints = ", ".join(rule_names[:-1]) + " und " + rule_names[-1]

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
                            f"anordnen ({constraints} sind zusammen nicht erfüllbar)."
                            + skipped_note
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
                    storey=storey,
                )
            )
        layout = Layout(rooms=placed)
        report = validate(
            program if storey == 0 else ground,
            layout,
            previous=fixed_layout,
            locked_ids=tuple(sorted(fixed)),
            cutouts=cutouts,
        )
        if dropped:
            report = report.model_copy(update={"results": [
                r.model_copy(update={"message": (
                    f"Wunschraum '{r.element_ids[0]}' passt in keiner zulässigen "
                    "Größe und wurde weggelassen.")})
                if r.rule_id == "room.present" and r.element_ids[0] in dropped
                else r
                for r in report.results
            ]})
        # Ohne Laufwege (nur zur Diagnose) zählen deren Fehler nicht als Bug.
        if report.valid or not circulation and all(
            r.status != CheckStatus.FAIL or r.rule_id in _CIRCULATION_RULES for r in report.results
        ):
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


def solve_filled(
    program: RoomProgram, *, time_limit_s: float, fallback_s: float | None = None, **options
) -> SolveResult:
    """Erst der Versuch, die Hausform lückenlos zu füllen (dann ist der Umriss genau die
    gewählte Form, ohne Versprünge). Klappt das nicht, die bisherige Suche, in der Lücken
    nur Kosten sind. `fallback_s`: Zeit für den zweiten Anlauf (Standard: wie der erste)."""
    started = time.monotonic()
    result = solve(program, time_limit_s=time_limit_s, fill=True, **options)
    if result.status == SolveStatus.OK and result.candidates:
        return result
    if fallback_s is None:
        fallback_s = time_limit_s
    else:
        fallback_s -= time.monotonic() - started
    if fallback_s <= MIN_RUN_S:
        return result
    return solve(program, time_limit_s=fallback_s, **options)
