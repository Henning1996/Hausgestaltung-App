"""Skizze der Bauherren: Räume als Kästchen im groben Erdgeschoss. Daraus werden
Nachbarschaften, der Umriss und eine Vorlage (Konzept) abgeleitet. Koordinaten in mm:
x nach rechts, y nach unten."""

from pydantic import Field

from hausplaner.engine.concept import GRID_MM, Concept, ConceptError, ConceptRect, _snap
from hausplaner.engine.geometry import shared_wall_mm
from hausplaner.model.schema import (
    MIN_SHARED_WALL_MM,
    ApiModel,
    Layout,
    PlacedRoom,
    Priority,
    Rect,
    Relationship,
    RelationType,
    RoomProgram,
)

MAX_SKETCH_ROOMS = 30
MIN_CUTOUT_SHARE = 0.08  # freie Ecken unter diesem Anteil des Rahmens zählen nicht
MAX_CUTOUTS = 2
MAX_COORD_MM = 100_000  # 100 m: weit mehr als jedes Grundstück, schützt vor absurden Zahlen


class SketchRoom(ApiModel):
    id: str
    x_mm: int = Field(ge=-MAX_COORD_MM, le=MAX_COORD_MM)
    y_mm: int = Field(ge=-MAX_COORD_MM, le=MAX_COORD_MM)
    width_mm: int = Field(gt=0, le=MAX_COORD_MM)
    depth_mm: int = Field(gt=0, le=MAX_COORD_MM)

    @property
    def right(self) -> int:
        return self.x_mm + self.width_mm

    @property
    def bottom(self) -> int:
        return self.y_mm + self.depth_mm


class Sketch(ApiModel):
    rooms: list[SketchRoom] = Field(max_length=MAX_SKETCH_ROOMS)


def check_sketch(sketch: Sketch, program: RoomProgram) -> None:
    """Prüft die Skizze gegen das Raumprogramm; Fehler als deutscher ConceptError."""
    ground = {r.id for r in program.rooms if r.storey == 0}
    known = {r.id for r in program.rooms}
    seen: set[str] = set()
    for room in sketch.rooms:
        if room.id in seen:
            raise ConceptError(f"Der Raum „{room.id}“ liegt mehrfach in der Skizze.")
        seen.add(room.id)
        if room.id not in known:
            raise ConceptError(f"Den Raum „{room.id}“ gibt es im Raumprogramm nicht.")
        if room.id not in ground:
            raise ConceptError(
                f"Der Raum „{room.id}“ liegt nicht im Erdgeschoss und gehört nicht in die Skizze."
            )
    rooms = sketch.rooms
    for i, a in enumerate(rooms):
        for b in rooms[i + 1:]:
            if min(a.right, b.right) > max(a.x_mm, b.x_mm) and min(a.bottom, b.bottom) > max(a.y_mm, b.y_mm):
                raise ConceptError(f"Die Räume „{a.id}“ und „{b.id}“ überlappen sich in der Skizze.")


def neighbours(sketch: Sketch) -> list[tuple[str, str]]:
    """Paare von Räumen, die eine mindestens türbreite gemeinsame Kante haben."""
    rooms = sketch.rooms
    pairs = {
        tuple(sorted((a.id, b.id)))
        for i, a in enumerate(rooms)
        for b in rooms[i + 1:]
        if shared_wall_mm(a, b) >= MIN_SHARED_WALL_MM
    }
    return sorted(pairs)


def _frame(sketch: Sketch) -> tuple[int, int, int, int]:
    if not sketch.rooms:
        raise ConceptError("Die Skizze ist leer.")
    return (
        min(r.x_mm for r in sketch.rooms), min(r.y_mm for r in sketch.rooms),
        max(r.right for r in sketch.rooms), max(r.bottom for r in sketch.rooms),
    )


def _union_area(boxes: list[tuple[int, int, int, int]]) -> int:
    xs = sorted({v for b in boxes for v in (b[0], b[2])})
    ys = sorted({v for b in boxes for v in (b[1], b[3])})
    total = 0
    for x0, x1 in zip(xs, xs[1:]):
        for y0, y1 in zip(ys, ys[1:]):
            if any(b[0] <= x0 and x1 <= b[2] and b[1] <= y0 and y1 <= b[3] for b in boxes):
                total += (x1 - x0) * (y1 - y0)
    return total


def _hits(rect: tuple[int, int, int, int], boxes: list[tuple[int, int, int, int]]) -> bool:
    return any(
        min(rect[2], b[2]) > max(rect[0], b[0]) and min(rect[3], b[3]) > max(rect[1], b[1])
        for b in boxes
    )


def _area(rect: tuple[int, int, int, int]) -> int:
    return (rect[2] - rect[0]) * (rect[3] - rect[1])


def outline(sketch: Sketch) -> tuple[int, int, list[ConceptRect], bool]:
    """Umschließendes Rechteck (Breite, Tiefe), freie Ecken als Aussparungen relativ dazu und
    `exact` (False, wenn nennenswerte freie Fläche nicht als Aussparung abgebildet wird)."""
    fx, fy, fx1, fy1 = _frame(sketch)
    width, depth = _snap(fx1 - fx), _snap(fy1 - fy)
    width, depth = max(width, GRID_MM), max(depth, GRID_MM)
    boxes = [
        (_snap(r.x_mm - fx), _snap(r.y_mm - fy), _snap(r.right - fx), _snap(r.bottom - fy))
        for r in sketch.rooms
    ]
    xs = sorted({v for b in boxes for v in (b[0], b[2])} | {0, width})
    ys = sorted({v for b in boxes for v in (b[1], b[3])} | {0, depth})

    corners: list[tuple[int, int, int, int]] = []
    for cx in (0, width):
        for cy in (0, depth):
            best: tuple[int, int, int, int] | None = None
            for x in xs:
                for y in ys:
                    if x == cx or y == cy:
                        continue
                    rect = (min(cx, x), min(cy, y), max(cx, x), max(cy, y))
                    if not _hits(rect, boxes) and (best is None or _area(rect) > _area(best)):
                        best = rect
            if best is not None:
                corners.append(best)

    minimum = MIN_CUTOUT_SHARE * width * depth
    kept: list[tuple[int, int, int, int]] = []
    for rect in sorted((c for c in corners if _area(c) >= minimum), key=_area, reverse=True):
        if len(kept) < MAX_CUTOUTS and not _hits(rect, kept):
            kept.append(rect)
    kept.sort(key=lambda r: (r[1], r[0]))

    free = width * depth - _union_area(boxes) - sum(_area(r) for r in kept)
    exact = free < minimum
    cutouts = [
        ConceptRect(x_mm=r[0], y_mm=r[1], width_mm=r[2] - r[0], depth_mm=r[3] - r[1])
        for r in kept
    ]
    return width, depth, cutouts, exact


def sketch_concept(sketch: Sketch) -> tuple[Concept, bool]:
    """Vorlage aus der Skizze: Hülle, Aussparungen und Nachbarschaften als Wünsche."""
    width, depth, cutouts, exact = outline(sketch)
    relationships = [
        Relationship.model_validate(
            {"from": a, "to": b, "type": RelationType.ADJACENT, "priority": Priority.PREFERRED}
        )
        for a, b in neighbours(sketch)
    ]
    concept = Concept(
        title="Eure Skizze",
        idea="So habt ihr die Räume gelegt.",
        envelope_width_mm=width,
        envelope_depth_mm=depth,
        cutouts=cutouts,
        facade=[],
        relationships=relationships,
    )
    return concept, exact


def near_layout(sketch: Sketch, envelope: Rect) -> Layout:
    """Die Kästchen vom Skizzenrahmen auf die Hülle skaliert (x und y getrennt), auf 500 mm gerastet."""
    fx, fy, fx1, fy1 = _frame(sketch)
    fw, fd = fx1 - fx, fy1 - fy

    def edges(lo: int, hi: int, origin: int, size: int, target: int, start: int) -> tuple[int, int]:
        a = start + _snap(round((lo - origin) * target / size))
        b = start + _snap(round((hi - origin) * target / size))
        return a, max(b, a + GRID_MM)

    rooms = []
    for r in sketch.rooms:
        x0, x1 = edges(r.x_mm, r.right, fx, fw, envelope.width_mm, envelope.x_mm)
        y0, y1 = edges(r.y_mm, r.bottom, fy, fd, envelope.depth_mm, envelope.y_mm)
        rooms.append(PlacedRoom(id=r.id, x_mm=x0, y_mm=y0, width_mm=x1 - x0, depth_mm=y1 - y0, storey=0))
    return Layout(rooms=rooms)
