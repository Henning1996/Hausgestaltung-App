"""Deterministischer Validator: prüft ein Layout gegen das Raumprogramm."""

from collections.abc import Sequence
from enum import StrEnum
from itertools import combinations

from hausplaner.engine.budget import form_limits
from hausplaner.engine.circulation import LIVING_AREA, access_text, living_at_hall, unreachable
from hausplaner.engine.geometry import (
    components,
    contains,
    footprint_stats,
    overlap_area_mm2,
    shared_wall_mm,
)
from hausplaner.model.schema import (
    MIN_SHARED_WALL_MM,
    ApiModel,
    Layout,
    PlacedRoom,
    Priority,
    Rect,
    RoomProgram,
    RoomType,
    area_bounds_m2,
)

MAX_HOLE_M2 = 1.0  # größere geschlossene Lücken zwischen den Räumen werden gemeldet
MAX_UNUSED_UPPER_M2 = 2.0  # so viel Fläche darf im Obergeschoss über dem Erdgeschoss leer bleiben

NOT_IMPLEMENTED_RULES = (
    "access.doors",
    "openings",
    "plot.buildable_area",
    "walls",
)


class CheckStatus(StrEnum):
    PASS = "PASS"
    FAIL = "FAIL"
    WARNING = "WARNING"
    NOT_CHECKED = "NOT_CHECKED"


class CheckResult(ApiModel):
    rule_id: str
    status: CheckStatus
    element_ids: list[str]
    message: str


class Metrics(ApiModel):
    total_room_area_m2: float
    envelope_area_m2: float
    area_deviation_m2: float
    exterior_perimeter_m: float = 0
    exterior_corners: int = 0


class ValidationReport(ApiModel):
    valid: bool
    results: list[CheckResult]
    metrics: Metrics


UPPER_STOREY_MESSAGE = "Obergeschoss wird noch nicht geplant."
CROSS_STOREY_MESSAGE = "Beziehung zwischen Geschossen wird noch nicht geprüft."


def _num(value: float) -> str:
    text = f"{value:.2f}".rstrip("0").rstrip(".")
    return text.replace(".", ",")


def _violation(priority: Priority) -> CheckStatus:
    return CheckStatus.FAIL if priority == Priority.REQUIRED else CheckStatus.WARNING


def _same_geometry(a: PlacedRoom, b: PlacedRoom) -> bool:
    return (a.x_mm, a.y_mm, a.width_mm, a.depth_mm, a.storey) == (
        b.x_mm,
        b.y_mm,
        b.width_mm,
        b.depth_mm,
        b.storey,
    )


def validate(
    program: RoomProgram,
    layout: Layout,
    previous: Layout | None = None,
    locked_ids: Sequence[str] = (),
    cutouts: Sequence[Rect] = (),
) -> ValidationReport:
    results: list[CheckResult] = []

    def add(rule: str, status: CheckStatus, ids: list[str], message: str) -> None:
        results.append(
            CheckResult(rule_id=rule, status=status, element_ids=ids, message=message)
        )

    placed: dict[str, PlacedRoom] = {}
    duplicates: set[str] = set()
    for room in layout.rooms:
        if room.id in placed:
            duplicates.add(room.id)
        else:
            placed[room.id] = room
    requirements = {r.id: r for r in program.rooms}
    upper_planned = any(room.storey != 0 for room in layout.rooms)

    for req in program.rooms:
        if req.id in duplicates:
            add("room.present", CheckStatus.FAIL, [req.id],
                f"Raum '{req.id}' ist doppelt platziert.")
        elif req.id in placed:
            add("room.present", CheckStatus.PASS, [req.id],
                f"Raum '{req.id}' ist platziert.")
        elif req.storey != 0 and not upper_planned:
            add("room.present", CheckStatus.NOT_CHECKED, [req.id],
                UPPER_STOREY_MESSAGE)
        else:
            add("room.present", _violation(req.priority), [req.id],
                f"Raum '{req.id}' fehlt im Layout.")
    for rid in sorted(duplicates - requirements.keys()):
        add("room.present", CheckStatus.FAIL, [rid],
            f"Raum '{rid}' ist doppelt platziert.")
    for rid in placed:
        if rid not in requirements:
            add("room.unknown", CheckStatus.WARNING, [rid],
                f"Raum '{rid}' steht nicht im Raumprogramm.")

    for rid, room in placed.items():
        req = requirements.get(rid)
        if req is None:
            continue
        if room.storey == req.storey:
            add("room.storey", CheckStatus.PASS, [rid],
                f"Raum '{rid}' liegt im Geschoss {req.storey}.")
        else:
            add("room.storey", CheckStatus.FAIL, [rid],
                f"Raum '{rid}' liegt in Geschoss {room.storey}, gefordert ist {req.storey}.")

        actual = room.area_m2
        low, high = area_bounds_m2(req)
        tolerance = req.target_area_m2 - low
        if high - req.target_area_m2 > tolerance + 1e-9:
            tolerance_text = f"erlaubt {_num(low)} bis {_num(high)} m²"
        else:
            tolerance_text = f"Toleranz ±{_num(tolerance)} m²"
        detail = (f"Soll {_num(req.target_area_m2)} m², Ist {_num(actual)} m², "
                  f"{tolerance_text}")
        if low - 1e-9 <= actual <= high + 1e-9:
            add("area.target", CheckStatus.PASS, [rid], f"Fläche von '{rid}' passt: {detail}.")
        elif room.storey != 0 and actual > req.target_area_m2 and req.type != RoomType.STAIRS:
            # Das Obergeschoss füllt den Umriss des Erdgeschosses: Räume dürfen dort größer werden.
            add("area.target", CheckStatus.PASS, [rid],
                f"'{rid}' ist größer als gewünscht, weil das Obergeschoss den Umriss füllt: {detail}.")
        else:
            add("area.target", _violation(req.priority), [rid],
                f"Fläche von '{rid}' außerhalb der Toleranz: {detail}.")

        shorter = min(room.width_mm, room.depth_mm)
        if shorter >= req.min_width_mm:
            add("dims.min_width", CheckStatus.PASS, [rid],
                f"Raum '{rid}': kürzeste Seite {shorter} mm genügt.")
        else:
            add("dims.min_width", _violation(req.priority), [rid],
                f"Raum '{rid}': kürzeste Seite {shorter} mm, gefordert mindestens {req.min_width_mm} mm.")

    for room in layout.rooms:
        if contains(program.envelope, room):
            add("envelope.inside", CheckStatus.PASS, [room.id],
                f"Raum '{room.id}' liegt in der Gebäudehülle.")
        else:
            add("envelope.inside", CheckStatus.FAIL, [room.id],
                f"Raum '{room.id}' liegt nicht vollständig in der Gebäudehülle.")

    if cutouts:
        for room in layout.rooms:
            if any(overlap_area_mm2(room, c) > 0 for c in cutouts):
                add("room.cutout", CheckStatus.FAIL, [room.id],
                    f"Raum '{room.id}' liegt in einer Aussparung der Hausform.")
            else:
                add("room.cutout", CheckStatus.PASS, [room.id],
                    f"Raum '{room.id}' liegt außerhalb der Aussparungen.")

    for a, b in combinations(layout.rooms, 2):
        if a.storey != b.storey:
            continue
        ids = sorted([a.id, b.id])
        if overlap_area_mm2(a, b) > 0:
            add("geometry.no_overlap", CheckStatus.FAIL, ids,
                f"Räume '{ids[0]}' und '{ids[1]}' überlappen sich.")
        else:
            add("geometry.no_overlap", CheckStatus.PASS, ids,
                f"Räume '{ids[0]}' und '{ids[1]}' überlappen sich nicht.")

    for rel in program.relationships:
        ids = sorted([rel.from_id, rel.to_id])
        a, b = placed.get(rel.from_id), placed.get(rel.to_id)
        if a is None or b is None:
            missing = [i for i, r in ((rel.from_id, a), (rel.to_id, b)) if r is None]
            if any(i in requirements and requirements[i].storey != 0 for i in missing):
                add("relationship", CheckStatus.NOT_CHECKED, ids, CROSS_STOREY_MESSAGE)
                continue
            add("relationship", CheckStatus.WARNING, ids,
                f"Beziehung '{ids[0]}' – '{ids[1]}' konnte nicht geprüft werden, "
                "weil ein Raum fehlt.")
            continue
        if a.storey != b.storey:
            add("relationship", CheckStatus.NOT_CHECKED, ids, CROSS_STOREY_MESSAGE)
            continue
        wall = shared_wall_mm(a, b)
        if wall >= MIN_SHARED_WALL_MM:
            add("relationship", CheckStatus.PASS, ids,
                f"'{ids[0]}' und '{ids[1]}' haben {wall} mm gemeinsame Wand.")
        else:
            add("relationship", _violation(rel.priority), ids,
                f"'{ids[0]}' und '{ids[1]}' haben {wall} mm gemeinsame Wand, "
                f"gefordert mindestens {MIN_SHARED_WALL_MM} mm.")

    by_storey: dict[int, list[PlacedRoom]] = {}
    for room in layout.rooms:
        by_storey.setdefault(room.storey, []).append(room)
    for storey, rooms in sorted(by_storey.items()):
        if len(rooms) < 2:
            continue
        groups = components(rooms)
        ids = sorted(r.id for r in rooms)
        if len(groups) == 1:
            add("layout.connected", CheckStatus.PASS, ids,
                f"Alle Räume im Geschoss {storey} hängen über gemeinsame Wände zusammen.")
        else:
            loose = " | ".join(", ".join(f"'{i}'" for i in sorted(g))
                               for g in sorted(groups, key=lambda g: (-len(g), sorted(g))))
            add("layout.connected", CheckStatus.FAIL, ids,
                f"Die Räume im Geschoss {storey} hängen nicht zusammen "
                f"(mindestens {MIN_SHARED_WALL_MM} mm gemeinsame Wand nötig): {loose}.")

    names = {r.id: r.name for r in program.rooms}
    types = {r.id: r.type for r in program.rooms}
    for storey, rooms in sorted(by_storey.items()):
        missing = unreachable(program, rooms, storey)
        if missing is None:
            add("circulation.reachable", CheckStatus.NOT_CHECKED, [],
                f"Laufwege im Geschoss {storey} nicht geprüft: Der Eingangsraum fehlt.")
        elif not missing:
            add("circulation.reachable", CheckStatus.PASS,
                sorted(r.id for r in rooms if r.id in names),
                f"Jeder Raum im Geschoss {storey} ist erreichbar, ohne durch ein Arbeits-, "
                "Schlaf- oder Badezimmer zu gehen.")
        else:
            parts = []
            for rid in missing:
                room = next(r for r in rooms if r.id == rid)
                near = sorted(
                    names[o.id] for o in rooms
                    if o.id != rid and o.id in names
                    and shared_wall_mm(room, o) >= MIN_SHARED_WALL_MM
                )
                near_types = {
                    types[o.id] for o in rooms
                    if o.id != rid and o.id in names
                    and shared_wall_mm(room, o) >= MIN_SHARED_WALL_MM
                }
                through = " oder ".join(f"„{n}“" for n in near)
                if near and near_types <= LIVING_AREA:
                    # Der Nachbar wäre ein üblicher Durchgang; dieser Raum gehört nur woanders hin.
                    parts.append(f"„{names[rid]}“ liegt nur an {through} und braucht eine Wand "
                                 f"zu {access_text(types[rid])}.")
                elif near:
                    parts.append(f"In „{names[rid]}“ kommt man nur durch {through}.")
                else:
                    parts.append(f"„{names[rid]}“ hat keine Wand zu {access_text(types[rid])}.")
            add("circulation.reachable", CheckStatus.FAIL, missing, " ".join(parts))
    at_hall = living_at_hall(program, by_storey.get(0, []))
    if at_hall is True:
        add("circulation.living", CheckStatus.PASS, [],
            "Der Wohn- oder Essbereich liegt direkt an der Diele.")
    elif at_hall is False:
        add("circulation.living", CheckStatus.FAIL, [],
            "Von der Haustür kommt man nicht direkt in den Wohn- oder Essbereich.")

    ground = by_storey.get(0, [])
    stats = footprint_stats(ground)
    if ground:
        hole_m2 = stats.hole_area_mm2 / 1e6
        if hole_m2 >= MAX_HOLE_M2:
            add("layout.gaps", CheckStatus.WARNING, sorted(r.id for r in ground),
                f"Zwischen den Räumen bleibt eine geschlossene Lücke von {_num(hole_m2)} m².")
        else:
            add("layout.gaps", CheckStatus.PASS, sorted(r.id for r in ground),
                "Zwischen den Räumen bleiben keine geschlossenen Lücken.")
        if program.budget_eur:
            limits = form_limits(program)
            if stats.corners > limits.max_corners:
                add("cost.corners", CheckStatus.WARNING, [],
                    f"Der Umriss hat {stats.corners} Ecken; bei diesem Budget "
                    f"({limits.tier.value}) sind höchstens {limits.max_corners} sinnvoll – "
                    "jede Ecke macht Wand, Fundament und Dach teurer.")
            else:
                add("cost.corners", CheckStatus.PASS, [],
                    f"Der Umriss hat {stats.corners} Ecken und passt zum Budget.")

    upper = [r for r in layout.rooms if r.storey == 1]
    if ground and upper:
        stairs = {
            s: [r for r in rooms if r.id in requirements
                and requirements[r.id].type == RoomType.STAIRS]
            for s, rooms in ((0, ground), (1, upper))
        }
        ids = sorted(r.id for r in stairs[0] + stairs[1])
        below = {(r.x_mm, r.y_mm, r.width_mm, r.depth_mm) for r in stairs[0]}
        above = {(r.x_mm, r.y_mm, r.width_mm, r.depth_mm) for r in stairs[1]}
        if not below or not above:
            add("stairs.aligned", CheckStatus.FAIL, ids,
                "Zwischen Erd- und Obergeschoss fehlt eine Treppe.")
        elif below == above:
            add("stairs.aligned", CheckStatus.PASS, ids,
                "Die Treppe liegt in beiden Geschossen an derselben Stelle.")
        else:
            add("stairs.aligned", CheckStatus.FAIL, ids,
                "Die Treppe liegt im Obergeschoss nicht über der Treppe im Erdgeschoss.")

        overhang = [
            r.id for r in upper
            if sum(overlap_area_mm2(r, g) for g in ground) < r.width_mm * r.depth_mm
        ]
        ground_mm2 = sum(g.width_mm * g.depth_mm for g in ground)
        covered_mm2 = sum(overlap_area_mm2(r, g) for r in upper for g in ground)
        unused_m2 = (ground_mm2 - covered_mm2) / 1e6
        if overhang:
            add("storey.footprint", CheckStatus.FAIL, sorted(overhang),
                "Im Obergeschoss ragen Räume über das Erdgeschoss hinaus: "
                + ", ".join(f"'{i}'" for i in sorted(overhang)) + ".")
        elif unused_m2 >= MAX_UNUSED_UPPER_M2:
            add("storey.footprint", CheckStatus.WARNING, [],
                f"Im Obergeschoss bleiben {_num(unused_m2)} m² über dem Erdgeschoss ungenutzt.")
        else:
            add("storey.footprint", CheckStatus.PASS, [],
                "Das Obergeschoss liegt genau über dem Erdgeschoss.")
    else:
        add("stairs.aligned", CheckStatus.NOT_CHECKED, [], "Nur ein Geschoss geplant.")

    if previous is None:
        for rid in locked_ids:
            add("lock.unchanged", CheckStatus.FAIL, [rid],
                "Sperre nicht prüfbar: kein vorheriger Stand übergeben.")
    else:
        before = {r.id: r for r in previous.rooms}
        for rid in locked_ids:
            old, new = before.get(rid), placed.get(rid)
            if old is None or new is None:
                add("lock.unchanged", CheckStatus.FAIL, [rid],
                    f"Gesperrter Raum '{rid}' fehlt im Layout oder im Vorgänger.")
            elif _same_geometry(old, new):
                add("lock.unchanged", CheckStatus.PASS, [rid],
                    f"Gesperrter Raum '{rid}' ist unverändert.")
            else:
                add("lock.unchanged", CheckStatus.FAIL, [rid],
                    f"Gesperrter Raum '{rid}' wurde verändert.")

    for rule in NOT_IMPLEMENTED_RULES:
        add(rule, CheckStatus.NOT_CHECKED, [], "Noch nicht implementiert.")

    results.sort(key=lambda r: (r.rule_id, r.element_ids))
    deviation = sum(
        abs(room.area_m2 - requirements[rid].target_area_m2)
        for rid, room in placed.items()
        if rid in requirements
    )
    metrics = Metrics(
        total_room_area_m2=round(sum(r.area_m2 for r in layout.rooms), 2),
        envelope_area_m2=round(program.envelope.area_m2, 2),
        area_deviation_m2=round(deviation, 2),
        exterior_perimeter_m=round(stats.perimeter_mm / 1000, 2),
        exterior_corners=stats.corners,
    )
    return ValidationReport(
        valid=not any(r.status == CheckStatus.FAIL for r in results),
        results=results,
        metrics=metrics,
    )
