"""Konzepte („Ideen“): das Format, in dem die KI antwortet, ein robuster Parser
und die Auflösung in Solver-Eingaben. Die KI liefert nie Koordinaten – nur
Hüllenmaße, Aussparungen relativ zur Hülle, Fassadenwünsche und Beziehungen."""

import json
import math
from collections.abc import Sequence
from dataclasses import dataclass

from pydantic import Field, ValidationError

from hausplaner.engine.budget import ENVELOPE_REJECT_ABOVE, form_limits, ground_area_m2
from hausplaner.engine.compass import Direction, EnvSide, envelope_side, facing
from hausplaner.engine.geometry import contains, shared_wall_mm
from hausplaner.engine.solver import FacadeRule
from hausplaner.model.schema import (
    HouseShape,
    MIN_SHARED_WALL_MM,
    ApiModel,
    Layout,
    Priority,
    Rect,
    Relationship,
    RelationType,
    RoomProgram,
    RoomType,
)

GRID_MM = 500


def _fmt(value: float) -> str:
    return f"{value:.1f}".rstrip("0").rstrip(".").replace(".", ",")


class ConceptError(ValueError):
    """Fehler mit anzeigbarem deutschem Text."""


class FacadeWish(ApiModel):
    room_id: str
    side: Direction
    priority: Priority = Priority.PREFERRED


class ConceptRect(ApiModel):
    """Aussparung relativ zur Hülle (links oben der Hülle = 0/0)."""

    x_mm: int
    y_mm: int
    width_mm: int
    depth_mm: int


class Concept(ApiModel):
    title: str = Field(min_length=1, max_length=40)
    idea: str = Field(max_length=300)
    envelope_width_mm: int = Field(gt=0)
    envelope_depth_mm: int = Field(gt=0)
    cutouts: list[ConceptRect] = Field(default=[], max_length=2)
    facade: list[FacadeWish] = []
    relationships: list[Relationship] = []


@dataclass(frozen=True)
class ResolvedConcept:
    concept: Concept
    program: RoomProgram
    envelope: Rect
    cutouts: list[Rect]
    facade: list[FacadeRule]


def extract_json(text: str) -> dict:
    """Erstes JSON-Objekt aus einem KI-Text (Zaun, Text davor/danach tolerant)."""
    decoder = json.JSONDecoder()
    pos = text.find("{")
    while pos != -1:
        try:
            value, _ = decoder.raw_decode(text, pos)
        except ValueError:
            value = None
        if isinstance(value, dict):
            return value
        pos = text.find("{", pos + 1)
    raise ConceptError("Die KI-Antwort war kein gültiges JSON.")


def _snap(value: int) -> int:
    """Nächstes Vielfaches von 500 mm, exakte Hälften nach oben."""
    return (value + GRID_MM // 2) // GRID_MM * GRID_MM


def _ground_ids(program: RoomProgram) -> set[str]:
    return {r.id for r in program.rooms if r.storey == 0}


def _check_ids(ids: list[str], known: set[str]) -> None:
    for rid in ids:
        if rid not in known:
            raise ConceptError(
                f"Der Raum „{rid}“ gibt es im Erdgeschoss des Raumprogramms nicht."
            )


def _validate_rooms(concept: Concept, program: RoomProgram) -> None:
    known = _ground_ids(program)
    _check_ids([w.room_id for w in concept.facade], known)
    _check_ids([r.from_id for r in concept.relationships], known)
    _check_ids([r.to_id for r in concept.relationships], known)


def _signature(concept: Concept) -> tuple:
    return (
        _snap(concept.envelope_width_mm),
        _snap(concept.envelope_depth_mm),
        frozenset(
            (_snap(c.x_mm), _snap(c.y_mm), _snap(c.width_mm), _snap(c.depth_mm))
            for c in concept.cutouts
        ),
        frozenset((w.room_id, w.side) for w in concept.facade),
    )


def _reason(exc: Exception) -> str:
    if isinstance(exc, ValidationError):
        err = exc.errors()[0]
        where = ".".join(str(p) for p in err["loc"])
        return f"{where}: {err['msg']}" if where else err["msg"]
    return str(exc)


def check_concept(item: object, program: RoomProgram) -> Concept:
    """Ein Konzept aus KI-Daten prüfen (Format und Raum-IDs); Fehler als ConceptError."""
    try:
        concept = Concept.model_validate(item)
        _validate_rooms(concept, program)
    except (ValidationError, ConceptError) as exc:
        raise ConceptError(_reason(exc)) from exc
    return concept


def parse_concepts(data: dict, program: RoomProgram) -> tuple[list[Concept], list[str]]:
    raw = data.get("concepts") if isinstance(data, dict) else None
    if not isinstance(raw, list):
        raise ConceptError("Die KI-Antwort enthält keine Ideen.")
    concepts: list[Concept] = []
    dropped: list[str] = []
    seen: dict[tuple, str] = {}
    for item in raw:
        title = item.get("title") if isinstance(item, dict) else None
        label = title if isinstance(title, str) and title else "ohne Titel"
        try:
            concept = check_concept(item, program)
        except ConceptError as exc:
            dropped.append(f"Idee „{label}“ verworfen: {exc}")
            continue
        sig = _signature(concept)
        if sig in seen:
            dropped.append(f"Idee „{concept.title}“ verworfen: gleicht Idee „{seen[sig]}“.")
            continue
        seen[sig] = concept.title
        concepts.append(concept)
    return concepts, dropped


SHAPE_LABELS = {HouseShape.RECTANGLE: "Rechteck", HouseShape.L: "L-Form", HouseShape.U: "U-Form"}


def _edges_touched(envelope: Rect, cutout: Rect) -> int:
    """An wie vielen Seiten der Hülle liegt die Aussparung? (2 = Ecke, 1 = Mitte einer Seite)"""
    return sum((
        cutout.x_mm == envelope.x_mm, cutout.right == envelope.right,
        cutout.y_mm == envelope.y_mm, cutout.bottom == envelope.bottom,
    ))


def _shape(envelope: Rect, cutouts: Sequence[Rect]) -> HouseShape | None:
    if not cutouts:
        return HouseShape.RECTANGLE
    if len(cutouts) == 1:
        return {2: HouseShape.L, 1: HouseShape.U}.get(_edges_touched(envelope, cutouts[0]))
    return None


def shape_of(resolved: "ResolvedConcept") -> HouseShape | None:
    """Grundform eines aufgelösten Konzepts (None = keine der drei Grundformen)."""
    return _shape(resolved.envelope, resolved.cutouts)


def entrance_room_id(program: RoomProgram) -> str | None:
    """Raum mit der Haustür: die erste Diele im Erdgeschoss."""
    for room in program.rooms:
        if room.storey == 0 and room.type == RoomType.HALLWAY:
            return room.id
    return None


_CLOCKWISE = {Direction.N: Direction.E, Direction.E: Direction.S,
              Direction.S: Direction.W, Direction.W: Direction.N}


def turned(concept: Concept) -> Concept:
    """Das Konzept um 90° im Uhrzeigersinn gedreht (Hülle, Aussparungen, Fassadenwünsche)."""
    depth = _snap(concept.envelope_depth_mm)
    return concept.model_copy(update={
        "envelope_width_mm": concept.envelope_depth_mm,
        "envelope_depth_mm": concept.envelope_width_mm,
        "cutouts": [
            ConceptRect(x_mm=depth - _snap(c.y_mm) - _snap(c.depth_mm), y_mm=_snap(c.x_mm),
                        width_mm=_snap(c.depth_mm), depth_mm=_snap(c.width_mm))
            for c in concept.cutouts
        ],
        "facade": [w.model_copy(update={"side": _CLOCKWISE[w.side]}) for w in concept.facade],
    })


def turned_rect(rect: Rect, old: Rect, new: Rect) -> Rect:
    """Ein Rechteck aus der Hülle `old` in die um 90° im Uhrzeigersinn gedrehte Hülle `new`."""
    return Rect(
        x_mm=new.x_mm + old.depth_mm - (rect.y_mm - old.y_mm) - rect.depth_mm,
        y_mm=new.y_mm + (rect.x_mm - old.x_mm),
        width_mm=rect.depth_mm, depth_mm=rect.width_mm,
    )


# Zielgröße der Hülle, wenn sie ans Raumprogramm angepasst wird (Räume + Wände/Raster).
ADAPT_RESERVE = 1.08


def _net_mm2(width: int, depth: int, cutouts: list[ConceptRect]) -> int:
    return width * depth - sum(c.width_mm * c.depth_mm for c in cutouts)


def _scaled(concept: Concept, factor: float) -> tuple[int, int, list[ConceptRect]]:
    old_w, old_d = _snap(concept.envelope_width_mm), _snap(concept.envelope_depth_mm)
    width = max(GRID_MM, _snap(round(old_w * factor)))
    depth = max(GRID_MM, _snap(round(old_d * factor)))
    cutouts = []
    for c in concept.cutouts:
        x, y, w, d = (_snap(v) for v in (c.x_mm, c.y_mm, c.width_mm, c.depth_mm))
        new_w = min(width - GRID_MM, max(GRID_MM, _snap(round(w * factor))))
        new_d = min(depth - GRID_MM, max(GRID_MM, _snap(round(d * factor))))
        # Aussparungen bleiben an den Kanten, an denen sie lagen (Ecke bleibt Ecke).
        new_x = 0 if x <= 0 else width - new_w if x + w >= old_w else _snap(round(x * factor))
        new_y = 0 if y <= 0 else depth - new_d if y + d >= old_d else _snap(round(y * factor))
        new_x = max(0, min(new_x, width - new_w))
        new_y = max(0, min(new_y, depth - new_d))
        cutouts.append(ConceptRect(x_mm=new_x, y_mm=new_y, width_mm=new_w, depth_mm=new_d))
    return width, depth, cutouts


def fit_to_program(concept: Concept, program: RoomProgram) -> Concept:
    """Die Hausform mit gleicher Gestalt so skaliert, dass ihre Fläche möglichst genau der
    Erdgeschossfläche entspricht (nie kleiner). Nur so können die Räume die Form lückenlos
    füllen – eine zu große Hülle lässt Lücken am Rand und damit unnötige Ecken."""
    ground_mm2 = ground_area_m2(program) * 1e6
    if ground_mm2 <= 0:
        return concept
    best: tuple[float, float, int, int, list[ConceptRect]] | None = None
    for step in range(120, 261):
        factor = step / 200
        base_w, base_d, base_cuts = _scaled(concept, factor)
        # Das 50-cm-Raster ist grob: Breite und Tiefe zusätzlich einzeln um einen Schritt.
        for dw in (-GRID_MM, 0, GRID_MM):
            for dd in (-GRID_MM, 0, GRID_MM):
                width, depth = base_w + dw, base_d + dd
                if min(width, depth) < 2 * GRID_MM:
                    continue
                cutouts = [
                    c.model_copy(update={
                        "x_mm": 0 if c.x_mm == 0 else max(0, width - c.width_mm),
                        "y_mm": 0 if c.y_mm == 0 else max(0, depth - c.depth_mm),
                    }) if (c.x_mm == 0 or c.x_mm + c.width_mm == base_w)
                    and (c.y_mm == 0 or c.y_mm + c.depth_mm == base_d) else c
                    for c in base_cuts
                ]
                if any(c.x_mm + c.width_mm > width or c.y_mm + c.depth_mm > depth
                       or c.width_mm >= width or c.depth_mm >= depth for c in cutouts):
                    continue
                net = _net_mm2(width, depth, cutouts)
                if net < ground_mm2:
                    continue
                key = (net, abs(factor - 1) + (abs(dw) + abs(dd)) / GRID_MM)
                if best is None or key < best[:2]:
                    best = (*key, width, depth, cutouts)
    if best is None:
        return concept
    _, _, width, depth, cutouts = best
    return concept.model_copy(update={
        "envelope_width_mm": width, "envelope_depth_mm": depth, "cutouts": cutouts,
    })


GENTLE_STEPS = 3


def _pulled(
    cutouts: list[ConceptRect], old_w: int, old_d: int, width: int, depth: int
) -> list[ConceptRect]:
    """Aussparungen an der rechten oder unteren Kante wandern mit der Kante mit."""
    return [
        c.model_copy(update={
            "x_mm": c.x_mm + (width - old_w) if c.x_mm + c.width_mm >= old_w and c.x_mm > 0 else c.x_mm,
            "y_mm": c.y_mm + (depth - old_d) if c.y_mm + c.depth_mm >= old_d and c.y_mm > 0 else c.y_mm,
        })
        for c in cutouts
    ]


def adapt_to_program(concept: Concept, program: RoomProgram) -> tuple[Concept, bool]:
    """Passt ein Konzept an ein geändertes Raumprogramm an: Bezüge auf Räume, die es nicht mehr
    gibt, fallen weg; passt die Hülle nicht mehr zur Erdgeschossfläche (zu klein oder viel zu
    groß), wird sie mit gleicher Form skaliert. Rückgabe: (Konzept, Hülle geändert?)."""
    known = _ground_ids(program)
    facade = [w for w in concept.facade if w.room_id in known]
    relationships = [
        r for r in concept.relationships if r.from_id in known and r.to_id in known
    ]
    if len(facade) != len(concept.facade) or len(relationships) != len(concept.relationships):
        concept = concept.model_copy(update={"facade": facade, "relationships": relationships})

    ground_mm2 = ground_area_m2(program) * 1e6
    width, depth = _snap(concept.envelope_width_mm), _snap(concept.envelope_depth_mm)
    net = _net_mm2(width, depth, concept.cutouts)
    if ground_mm2 <= 0 or net <= 0 or ground_mm2 <= net <= ground_mm2 * ENVELOPE_REJECT_ABOVE:
        return concept, False
    # Kleine Änderung: nur eine Seite um wenige Rasterschritte verschieben. So bleiben die
    # meisten Räume, wo sie sind (die Hülle wächst rechts oder unten).
    gentle = [
        (w, d) for step in range(1, GENTLE_STEPS + 1) for sign in (1, -1)
        for w, d in ((width + sign * step * GRID_MM, depth), (width, depth + sign * step * GRID_MM))
        if min(w, d) > 2 * GRID_MM
        and all(c.x_mm + c.width_mm <= w and c.y_mm + c.depth_mm <= d for c in concept.cutouts)
        and ground_mm2 <= _net_mm2(w, d, _pulled(concept.cutouts, width, depth, w, d))
        <= ground_mm2 * ENVELOPE_REJECT_ABOVE
    ]
    if gentle:
        w, d = min(gentle, key=lambda size: size[0] * size[1])
        return concept.model_copy(update={
            "envelope_width_mm": w, "envelope_depth_mm": d,
            "cutouts": _pulled(concept.cutouts, width, depth, w, d),
        }), True
    width, depth, cutouts = _scaled(concept, math.sqrt(ground_mm2 * ADAPT_RESERVE / net))
    for _ in range(40):
        net = _net_mm2(width, depth, cutouts)
        if net < ground_mm2:
            if width <= depth:
                width += GRID_MM
            else:
                depth += GRID_MM
        elif net > ground_mm2 * ENVELOPE_REJECT_ABOVE and min(width, depth) > 2 * GRID_MM:
            if width >= depth:
                width -= GRID_MM
            else:
                depth -= GRID_MM
        else:
            break
        # Aussparungen an der rechten/unteren Kante mitziehen.
        cutouts = [
            c.model_copy(update={
                "x_mm": c.x_mm if c.x_mm == 0 else max(0, width - c.width_mm),
                "y_mm": c.y_mm if c.y_mm == 0 else max(0, depth - c.depth_mm),
            })
            for c in cutouts
        ]
    return concept.model_copy(update={
        "envelope_width_mm": width, "envelope_depth_mm": depth, "cutouts": cutouts,
    }), True


def _anchored(start: int, size: int, new: int, total: int) -> int:
    """Lage einer neuen Hausseite, wenn die Bauherren das Haus an `start` gesetzt haben: Die Kante,
    die näher an der Grundstücksgrenze liegt, bleibt stehen (Haus oben rechts bleibt oben rechts);
    bei mittiger Lage bleibt die Mitte."""
    low, high = start, total - (start + size)
    if abs(low - high) <= GRID_MM:
        return _snap(start + (size - new) // 2)
    return _snap(start if low < high else start + size - new)


def _habits(program: RoomProgram, relationships: Sequence[Relationship]) -> list[Relationship]:
    """Übliche Nachbarschaften als Wunsch, wo Programm und Idee nichts sagen: Wohnen offen an
    Essen (sonst Küche), Arbeiten an der Diele. Jede Idee kann das überstimmen, indem sie dem
    Raum selbst eine Beziehung gibt. Die Hauswirtschaft bekommt bewusst keinen Wunsch zur Küche:
    Der Solver kennt die Fensterregel nicht und schob dafür ein Büro in die Hausmitte; ihre
    Vorliebe für die Diele (OFF_HALL_COST) bleibt."""
    ground = [r for r in program.rooms if r.storey == 0]

    def first(room_type: RoomType) -> str | None:
        return next((r.id for r in ground if r.type == room_type), None)

    pairs = {frozenset((r.from_id, r.to_id)) for r in relationships}
    named = {rid for pair in pairs for rid in pair}
    habits = []

    def wish(a: str | None, b: str | None, kind: RelationType) -> None:
        if a is not None and b is not None:
            habits.append(Relationship.model_validate(
                {"from": a, "to": b, "type": kind, "priority": Priority.PREFERRED}))

    living = first(RoomType.LIVING)
    cooking = [r.id for r in ground if r.type in (RoomType.DINING, RoomType.KITCHEN)]
    if living is not None and not any(frozenset((living, c)) in pairs for c in cooking):
        wish(living, first(RoomType.DINING) or first(RoomType.KITCHEN),
             RelationType.OPEN_CONNECTION)
    hall = first(RoomType.HALLWAY)
    for room in ground:
        if room.id in named:
            continue
        if room.type == RoomType.OFFICE:
            wish(room.id, hall, RelationType.ADJACENT)
    return habits


def resolve(
    concept: Concept, program: RoomProgram, *, anchor: Rect, keep_position: bool
) -> ResolvedConcept:
    plot = program.plot
    _validate_rooms(concept, program)
    width = _snap(concept.envelope_width_mm)
    depth = _snap(concept.envelope_depth_mm)
    if width < GRID_MM or depth < GRID_MM:
        raise ConceptError(f"Die Hausform von „{concept.title}“ ist zu klein.")
    if width > plot.width_mm or depth > plot.depth_mm:
        raise ConceptError(f"Die Hausform von „{concept.title}“ passt nicht aufs Grundstück.")
    if keep_position:
        x, y = anchor.x_mm, anchor.y_mm
    else:
        x = _anchored(anchor.x_mm, anchor.width_mm, width, plot.width_mm)
        y = _anchored(anchor.y_mm, anchor.depth_mm, depth, plot.depth_mm)
        x = max(0, min(x, plot.width_mm - width))
        y = max(0, min(y, plot.depth_mm - depth))
    try:
        envelope = Rect(x_mm=x, y_mm=y, width_mm=width, depth_mm=depth)
    except ValidationError as exc:
        raise ConceptError(f"Die Hausform von „{concept.title}“ ist ungültig.") from exc
    if envelope.right > plot.width_mm or envelope.bottom > plot.depth_mm:
        raise ConceptError(f"Die Hausform von „{concept.title}“ passt nicht aufs Grundstück.")

    cutouts: list[Rect] = []
    for c in concept.cutouts:
        try:
            rect = Rect(
                x_mm=x + _snap(c.x_mm),
                y_mm=y + _snap(c.y_mm),
                width_mm=_snap(c.width_mm),
                depth_mm=_snap(c.depth_mm),
            )
        except ValidationError as exc:
            raise ConceptError(f"Eine Aussparung von „{concept.title}“ ist ungültig.") from exc
        if not contains(envelope, rect):
            raise ConceptError(
                f"Eine Aussparung von „{concept.title}“ liegt nicht innerhalb der Hausform."
            )
        cutouts.append(rect)

    limits = form_limits(program)
    if program.shapes:
        shape = _shape(envelope, cutouts)
        if shape is None or shape not in program.shapes:
            wanted = ", ".join(SHAPE_LABELS[s] for s in program.shapes)
            raise ConceptError(
                f"Die Hausform von „{concept.title}“ passt nicht zu den gewünschten Formen ({wanted})."
            )
    else:
        if len(cutouts) > limits.max_cutouts:
            raise ConceptError(
                f"Die Hausform von „{concept.title}“ ist für das Budget zu aufwendig "
                f"({len(cutouts)} Aussparungen, möglich sind {limits.max_cutouts})."
            )
        if any(_edges_touched(envelope, c) != 2 for c in cutouts):
            raise ConceptError(
                f"Eine Aussparung von „{concept.title}“ liegt nicht in einer Ecke der Hülle "
                "(U-Formen und Höfe sind zu teuer)."
            )
    net = envelope.area_m2 - sum(c.area_m2 for c in cutouts)
    if limits.min_envelope_m2 > 0 and net > limits.min_envelope_m2 * ENVELOPE_REJECT_ABOVE:
        raise ConceptError(
            f"Die Hausform von „{concept.title}“ ist zu groß für das Raumprogramm "
            f"({_fmt(net)} m² Hülle für {_fmt(limits.min_envelope_m2)} m² Räume im Erdgeschoss)."
        )

    facade = [
        FacadeRule(w.room_id, envelope_side(w.side, plot.north_degrees), w.priority)
        for w in concept.facade
    ]
    entry = entrance_room_id(program)
    if program.entrance_side is not None and entry is not None:
        # Die Bauherren haben die Haustür-Seite gewählt: Das geht vor Wünschen der KI.
        facade = [f for f in facade if f.room_id != entry]
        facade.append(FacadeRule(entry, program.entrance_side, Priority.REQUIRED))

    if program.garage_side is not None:
        # Garage/Carport liegen zur Einfahrt hin; als Wunsch, damit seltsame Hausformen nicht scheitern.
        garages = {r.id for r in program.rooms if r.storey == 0 and r.type == RoomType.GARAGE}
        facade = [f for f in facade if f.room_id not in garages]
        facade += [FacadeRule(g, program.garage_side, Priority.PREFERRED) for g in sorted(garages)]

    relationships = list(program.relationships)
    pairs = {frozenset((r.from_id, r.to_id)) for r in relationships}
    for rel in concept.relationships:
        if rel.from_id == rel.to_id:
            raise ConceptError("Eine Beziehung verweist auf denselben Raum.")
        pair = frozenset((rel.from_id, rel.to_id))
        if pair in pairs:
            continue
        pairs.add(pair)
        relationships.append(rel.model_copy(update={"priority": Priority.PREFERRED}))

    relationships += _habits(program, relationships)

    resolved_program = program.model_copy(
        update={"envelope": envelope, "relationships": relationships}
    )
    return ResolvedConcept(concept, resolved_program, envelope, cutouts, facade)


def room_sides(
    layout: Layout, envelope: Rect, north_degrees: float
) -> dict[str, list[Direction]]:
    """Himmelsrichtungen der Außenkanten je Raum (Hüllenrand, ≥ 1000 mm Überdeckung)."""
    edges = {
        EnvSide.TOP: Rect(x_mm=envelope.x_mm, y_mm=envelope.y_mm - 1,
                          width_mm=envelope.width_mm, depth_mm=1),
        EnvSide.BOTTOM: Rect(x_mm=envelope.x_mm, y_mm=envelope.bottom,
                             width_mm=envelope.width_mm, depth_mm=1),
        EnvSide.LEFT: Rect(x_mm=envelope.x_mm - 1, y_mm=envelope.y_mm,
                           width_mm=1, depth_mm=envelope.depth_mm),
        EnvSide.RIGHT: Rect(x_mm=envelope.right, y_mm=envelope.y_mm,
                            width_mm=1, depth_mm=envelope.depth_mm),
    }
    order = list(Direction)
    result: dict[str, list[Direction]] = {}
    for room in layout.rooms:
        if room.storey != 0:
            continue
        found = {
            facing(side, north_degrees)
            for side, edge in edges.items()
            if shared_wall_mm(room, edge) >= MIN_SHARED_WALL_MM
        }
        result[room.id] = sorted(found, key=order.index)
    return result
