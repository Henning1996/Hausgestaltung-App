"""Gesamtkonzept: Garten, Weg zur Haustür und Hauslage passend zum fertigen Grundriss.

Die KI nennt je Idee nur, *was* in den Garten soll (ohne Koordinaten). Dieses Modul setzt die
Flächen mit der Garten-Engine, zeichnet den Weg von der Einfahrt zur Haustür, schiebt das Haus
auf dem Grundstück zur besten Lage und prüft, ob Haus und Garten zusammenpassen. Abweichungen
werden als Hinweis gemeldet, nie erzwungen.
"""

import json
from dataclasses import dataclass, replace

from pydantic import Field

from hausplaner.engine.compass import Direction, EnvSide, envelope_side, facing
from hausplaner.engine.concept import ResolvedConcept, entrance_room_id
from hausplaner.engine.geometry import overlap_area_mm2, shared_wall_mm
from hausplaner.engine.solver import FacadeRule
from hausplaner.model.schema import (
    ApiModel,
    Layout,
    PlacedRoom,
    Priority,
    Rect,
    RoomProgram,
    RoomType,
)
from hausplaner.site.garden import (
    shadow_zone,
    SIZES_M,
    GardenElement,
    GardenKind,
    GardenResult,
    GardenSite,
    GardenSize,
    HouseRoom,
    Placed,
    place,
)
from hausplaner.site.garden_ai import parse_elements

GRID_MM = 500
PATH_MM = 1500
MIN_WALL_MM = 1000
# So viel Garten je Seite zählt höchstens (danach bringt mehr Tiefe nichts mehr).
MAX_GARDEN_M = 25.0
# Der Garten zur Straße zählt fast voll: Eine Hecke schützt ihn, das Haus nähme ihm die Sonne.
FRONT_FACTOR = 0.8
_SUN_WEIGHT = {Direction.S: 0.9, Direction.W: 0.7, Direction.E: 0.4, Direction.N: 0.1}
_WORDS = {Direction.N: "Norden", Direction.E: "Osten", Direction.S: "Süden", Direction.W: "Westen"}
_HOUSE_KINDS = (GardenKind.CARPORT, GardenKind.GARAGE)
_LIVING = (RoomType.LIVING, RoomType.DINING)


class OutdoorBrief(ApiModel):
    """Was die App zum Grundstück mitschickt, damit Haus und Garten zusammen entstehen."""

    street_side: EnvSide = EnvSide.BOTTOM
    driveway: Rect | None = None
    # Baufenster: Nur mit ihm darf der Server das Haus auf dem Grundstück verschieben.
    buildable: Rect | None = None
    # Nur wenn die Bauherren es erlauben, rückt der Server das Haus zur besten Lage.
    free_placement: bool = False
    max_sealed_share: float = Field(default=0.6, gt=0, le=1)
    pool_size: GardenSize = GardenSize.SMALL
    wishes: list[str] = Field(default=[], max_length=20)
    style: str = Field(default="", max_length=60)
    # Himmelsrichtung, in der die Bauherren am liebsten draußen sitzen.
    sun: Direction | None = None
    # Carport statt Garage: Darüber liegt kein Wohnraum.
    carport: bool = False
    kitchen_view: bool = False
    # Beim Weiterentwickeln: Elemente und Hecken der gewählten Idee (statt neuer KI-Angaben).
    elements: list[GardenElement] = Field(default=[], max_length=10)
    hedges: list[Direction] = Field(default=[], max_length=4)


class OutdoorPlan(ApiModel):
    result: GardenResult
    # Weg von der Einfahrt zur Haustür.
    paths: list[Rect]
    # Einfahrt: Lage und Breite wie festgelegt, Länge bis zur Garage angepasst.
    driveway: Rect | None
    # Grundstücksseiten (auf dem Plan) mit Hecke.
    hedges: list[EnvSide]
    # Hinweise in Alltagssprache, wo Haus und Garten noch nicht zusammenpassen.
    notes: list[str]
    # Wünsche der Idee, damit die App sie beim Weiterentwickeln wieder mitschicken kann.
    elements: list[GardenElement]
    hedge_directions: list[Direction]


@dataclass(frozen=True)
class SitePlan:
    layout: Layout
    envelope: Rect
    cutouts: list[Rect]
    outdoor: OutdoorPlan
    moved: bool


def open_parking_ids(program: RoomProgram, brief: OutdoorBrief | None) -> list[str]:
    """Räume ohne Geschoss darüber (Carport)."""
    if brief is None or not brief.carport:
        return []
    return [r.id for r in program.rooms if r.storey == 0 and r.type == RoomType.GARAGE]


CARPORT_WIDTH_MM = 3000
CARPORT_DEPTH_MM = 6000


def carport_outside(brief: OutdoorBrief | None) -> bool:
    """Ein Carport steht für sich direkt hinter der Einfahrt (er muss den Grenzabstand nicht einhalten);
    nur eine Garage ist ein Raum im Haus."""
    return brief is not None and brief.carport and brief.driveway is not None


def without_outside_carport(program: RoomProgram, brief: OutdoorBrief | None) -> RoomProgram:
    """Raumprogramm für das Haus: ohne den Carport-Raum, wenn der Carport außerhalb steht."""
    if not carport_outside(brief):
        return program
    gone = {r.id for r in program.rooms if r.storey == 0 and r.type == RoomType.GARAGE}
    if not gone:
        return program
    return program.model_copy(update={
        "rooms": [r for r in program.rooms if r.id not in gone],
        "relationships": [r for r in program.relationships if r.from_id not in gone and r.to_id not in gone],
    })


def carport_rect(brief: OutdoorBrief | None, program: RoomProgram) -> Rect | None:
    """Der Carport: gleiche Breite wie die Einfahrt (mindestens 3 m), 6 m tief, direkt hinter ihrem
    inneren Ende. None, wenn dort kein Platz mehr ist."""
    if not carport_outside(brief):
        return None
    drive, plot, street = brief.driveway, program.plot, brief.street_side
    along_x = street in (EnvSide.TOP, EnvSide.BOTTOM)
    cross = max(drive.width_mm if along_x else drive.depth_mm, CARPORT_WIDTH_MM)
    cross_start = drive.x_mm if along_x else drive.y_mm
    cross_start = max(0, min(cross_start, (plot.width_mm if along_x else plot.depth_mm) - cross))
    match street:
        case EnvSide.BOTTOM:
            end, start = drive.y_mm, max(0, drive.y_mm - CARPORT_DEPTH_MM)
            depth = end - start
        case EnvSide.TOP:
            start, end = drive.bottom, min(plot.depth_mm, drive.bottom + CARPORT_DEPTH_MM)
            depth = end - start
        case EnvSide.RIGHT:
            end, start = drive.x_mm, max(0, drive.x_mm - CARPORT_DEPTH_MM)
            depth = end - start
        case EnvSide.LEFT:
            start, end = drive.right, min(plot.width_mm, drive.right + CARPORT_DEPTH_MM)
            depth = end - start
    if depth < 3500:
        return None
    if along_x:
        return Rect(x_mm=cross_start, y_mm=start, width_mm=cross, depth_mm=depth)
    return Rect(x_mm=start, y_mm=cross_start, width_mm=depth, depth_mm=cross)


def with_carport_side(resolved: ResolvedConcept, brief: OutdoorBrief | None) -> ResolvedConcept:
    """Wunsch an den Rechenkern: Hauswirtschaft (sonst Diele) liegt auf der Seite des Carports."""
    carport = carport_rect(brief, resolved.program)
    if carport is None:
        return resolved
    side = _side_of(carport, resolved.envelope)
    ids = {r.type: r.id for r in resolved.program.rooms if r.storey == 0}
    room = ids.get(RoomType.UTILITY) or ids.get(RoomType.HALLWAY)
    if side is None or room is None:
        return resolved
    kept = [f for f in resolved.facade if not (f.room_id == room and f.priority == Priority.PREFERRED)]
    return replace(resolved, facade=[*kept, FacadeRule(room, side, Priority.PREFERRED)])


def driveway_end(brief: OutdoorBrief, program: RoomProgram) -> EnvSide | None:
    """An welchem Ende der Straßenfront liegt die Einfahrt (None = mittig oder keine)?"""
    if brief.driveway is None:
        return None
    along_x = brief.street_side in (EnvSide.TOP, EnvSide.BOTTOM)
    length = program.plot.width_mm if along_x else program.plot.depth_mm
    start = brief.driveway.x_mm if along_x else brief.driveway.y_mm
    size = brief.driveway.width_mm if along_x else brief.driveway.depth_mm
    share = (start + size / 2) / length
    if share < 0.4:
        return EnvSide.LEFT if along_x else EnvSide.TOP
    if share > 0.6:
        return EnvSide.RIGHT if along_x else EnvSide.BOTTOM
    return None


def with_garage_corner(
    resolved: ResolvedConcept, brief: OutdoorBrief | None, priority: Priority = Priority.PREFERRED,
) -> ResolvedConcept:
    """Die Garage liegt am Hausrand zur Straße und in der Ecke, vor der die Einfahrt ankommt.
    Mit `Priority.REQUIRED` hält der Rechenkern das fest ein (kann dann scheitern)."""
    if brief is None:
        return resolved
    garages = sorted(r.id for r in resolved.program.rooms if r.storey == 0 and r.type == RoomType.GARAGE)
    if not garages:
        return resolved
    end = driveway_end(brief, resolved.program)
    sides = [brief.street_side] if priority == Priority.REQUIRED else []
    if end is not None:
        sides.append(end)
    if not sides:
        return resolved
    kept = [f for f in resolved.facade if not (f.room_id in garages and f.side in sides)]
    return replace(resolved, facade=[*kept, *(FacadeRule(g, s, priority) for g in garages for s in sides)])


# MARK: Auftrag an die KI


def wants_pool(brief: OutdoorBrief) -> bool:
    """Haben die Bauherren einen Pool gewünscht? Die Poolgröße allein ist kein Wunsch (sie hat
    immer einen Wert)."""
    return "pool" in " ".join(brief.wishes).lower()


def outdoor_prompt(brief: OutdoorBrief, program: RoomProgram) -> str:
    """Zusatz zum Ideen-Auftrag: Die KI plant je Idee den Garten mit."""
    wishes = [" ".join(w.split())[:40] for w in brief.wishes if w.strip()]
    pool = wants_pool(brief)
    data = {
        "strasse": facing(brief.street_side, program.plot.north_degrees).value,
        "einfahrt": brief.driveway is not None,
        "wuensche": wishes,
        "stil": " ".join(brief.style.split()),
    }
    if pool:
        data["poolM"] = list(SIZES_M[GardenKind.POOL][brief.pool_size])
    if brief.sun is not None:
        data["lieblingsSonne"] = brief.sun.value
    carport = carport_rect(brief, program)
    if carport is not None:
        side = _side_of(carport, program.envelope)
        if side is not None:
            data["carportSeite"] = facing(side, program.plot.north_degrees).value
    if not brief.free_placement:
        sides = garden_sides(program, program.envelope, brief)
        data["gartenSeiten"] = [facing(s, program.plot.north_degrees).value for s in sides]
    end = driveway_end(brief, program)
    if end is not None:
        data["einfahrtAmGrundstuecksrand"] = facing(end, program.plot.north_degrees).value
    sizes = {
        kind.value: {size.value: list(dims) for size, dims in by_size.items()}
        for kind, by_size in SIZES_M.items()
        if kind not in (GardenKind.POOL, *_HOUSE_KINDS)
    }
    carport_text = (
        "Der Carport steht außerhalb des Hauses direkt hinter der Einfahrt: Plane keinen Stellplatz im "
        "Haus. Lege Hauswirtschaft oder Diele auf die Seite carportSeite, damit der Weg vom Auto trocken "
        "ist. " if "carportSeite" in data else ""
    )
    return (
        "\nPlane je Idee den Garten gleich mit, damit Haus und Garten ineinandergreifen "
        "(Gesamtkonzept für das ganze Grundstück):\n"
        + json.dumps(data, ensure_ascii=False, separators=(",", ":"))
        + "\nGartenelemente (kind) mit Größen small/medium/large in Metern"
        + ("; der Pool hat die feste Größe poolM" if pool else "")
        + ":\n"
        + json.dumps(sizes, ensure_ascii=False, separators=(",", ":"))
        + "\nErgänze jede Idee um \"outdoor\" und \"hedges\":\n"
        '"outdoor":[{"kind":"terrace","name":"Sonnenterrasse","size":"large","side":"S",'
        '"roomId":"wohnen"}],"hedges":["N"]\n'
        "- Jeder Wunsch aus wuensche kommt in jeder Idee vor; eine Terrasse gehört immer dazu. "
        "Erfinde keine großen Elemente, die niemand gewünscht hat. "
        + ("" if pool else "Die Bauherren wollen keinen Pool: Plane und erwähne keinen. ")
        + "Garage und Carport sind keine "
        "Gartenelemente. " + carport_text + "Eine Garage ist ein Raum des Hauses: Nennt die Lage "
        "einfahrtAmGrundstuecksrand, liegt sie an diesem Ende der Straßenseite (Fassadenwunsch zur "
        "Straße), direkt vor der Einfahrt.\n"
        "- Die Hauptterrasse liegt am Wohn- oder Essbereich (roomId) und zur Sonne (lieblingsSonne, "
        "sonst Süden oder Westen). Lege diesen Raum mit einem Fassadenwunsch (facade) an dieselbe "
        "Seite: Haus und Garten müssen zueinander passen. Nebenräume (Hauswirtschaft, Technik, WC) "
        "nach Norden oder zur Straße.\n"
        "- side ist die Himmelsrichtung, in der das Element vom Haus aus liegt. "
        + ("Pool sonnig und in Sichtweite von Terrasse und Wohnbereich, nie nördlich des Hauses; "
           if pool else "")
        + "Spielfläche vom Haus aus "
        "einsehbar; Gemüsebeet sonnig; Gartenhaus in eine Ecke. Private Flächen nicht zur Straße.\n"
        "- hedges: Grundstücksseiten (Himmelsrichtungen) mit Hecke als Sichtschutz.\n"
        "- Die Ideen unterscheiden sich auch im Garten (etwa in der Lage der Terrasse), und idea "
        "beschreibt in ein bis zwei Sätzen, wie Haus und Garten zusammenspielen."
    )


def split_outdoor(data: object) -> dict[str, tuple[object, object]]:
    """Nimmt „outdoor“ und „hedges“ aus den rohen Ideen heraus (je Titel), damit die strenge
    Prüfung der Hausidee nicht an Gartenangaben scheitert."""
    found: dict[str, tuple[object, object]] = {}
    raw = data.get("concepts") if isinstance(data, dict) else None
    for item in raw if isinstance(raw, list) else []:
        if not isinstance(item, dict):
            continue
        outdoor, hedges = item.pop("outdoor", None), item.pop("hedges", None)
        title = item.get("title")
        if isinstance(title, str) and title not in found:
            found[title] = (outdoor, hedges)
    return found


def parse_outdoor(
    raw: tuple[object, object] | None, program: RoomProgram, brief: OutdoorBrief
) -> tuple[list[GardenElement], list[Direction]]:
    """Elemente und Hecken einer Idee; fehlt etwas, gelten die Wünsche der Bauherren."""
    rooms = {r.id for r in program.rooms if r.storey == 0}
    outdoor, hedges = raw if raw is not None else (None, None)
    elements = [e for e in parse_elements(outdoor, rooms) if e.kind not in _HOUSE_KINDS]
    if not wants_pool(brief):
        # Ein Pool, den niemand gewünscht hat, kostet Geld und Garten: nie von der KI übernehmen.
        elements = [e for e in elements if e.kind != GardenKind.POOL]
    if not any(e.kind == GardenKind.TERRACE for e in elements):
        elements = default_elements(program, brief)
    directions = [Direction(h) for h in hedges if h in set(Direction)] if isinstance(hedges, list) else []
    return elements, list(dict.fromkeys(directions))


def default_elements(program: RoomProgram, brief: OutdoorBrief) -> list[GardenElement]:
    """Elemente allein aus den Wünschen (wenn die KI keine brauchbaren geliefert hat)."""
    text = " ".join(brief.wishes).lower()
    living = next((r.id for r in program.rooms if r.storey == 0 and r.type in _LIVING), None)
    sun = brief.sun or Direction.S
    elements = [GardenElement(kind=GardenKind.TERRACE, size=GardenSize.LARGE, side=sun, room_id=living)]
    if "2 terrassen" in text or "2. terrasse" in text:
        other = Direction.E if sun != Direction.E else Direction.S
        elements.append(GardenElement(kind=GardenKind.TERRACE, name="Zweite Terrasse",
                                      size=GardenSize.SMALL, side=other))
    for word, kind in (("pool", GardenKind.POOL), ("spiel", GardenKind.PLAY),
                       ("gemüse", GardenKind.BED), ("gartenhaus", GardenKind.SHED)):
        if word in text:
            elements.append(GardenElement(kind=kind, side=sun if kind == GardenKind.POOL else None))
    return elements


# MARK: Geometrie


def _rect(x0: int, y0: int, x1: int, y1: int) -> Rect | None:
    return Rect(x_mm=x0, y_mm=y0, width_mm=x1 - x0, depth_mm=y1 - y0) if x1 > x0 and y1 > y0 else None


def _bbox(rooms: list[PlacedRoom]) -> Rect:
    x0, y0 = min(r.x_mm for r in rooms), min(r.y_mm for r in rooms)
    return Rect(x_mm=x0, y_mm=y0, width_mm=max(r.right for r in rooms) - x0,
                depth_mm=max(r.bottom for r in rooms) - y0)


def _horizontal(side: EnvSide) -> bool:
    """Liegt die Seite oben oder unten (die Straße verläuft dann waagerecht)?"""
    return side in (EnvSide.TOP, EnvSide.BOTTOM)


def _span(rect: Rect, along_x: bool) -> tuple[int, int]:
    return (rect.x_mm, rect.right) if along_x else (rect.y_mm, rect.bottom)


def _outside(room: Rect, side: EnvSide, depth: int = 1) -> Rect:
    """Streifen direkt außen an einer Raumseite."""
    return {
        EnvSide.TOP: Rect(x_mm=room.x_mm, y_mm=room.y_mm - depth, width_mm=room.width_mm, depth_mm=depth),
        EnvSide.BOTTOM: Rect(x_mm=room.x_mm, y_mm=room.bottom, width_mm=room.width_mm, depth_mm=depth),
        EnvSide.LEFT: Rect(x_mm=room.x_mm - depth, y_mm=room.y_mm, width_mm=depth, depth_mm=room.depth_mm),
        EnvSide.RIGHT: Rect(x_mm=room.right, y_mm=room.y_mm, width_mm=depth, depth_mm=room.depth_mm),
    }[side]


def _free_run(room: PlacedRoom, side: EnvSide, rooms: list[PlacedRoom]) -> tuple[int, int] | None:
    """Längstes Stück der Raumseite, an dem außen kein anderer Raum liegt (von, bis in mm)."""
    along_x = _horizontal(side)
    start, end = _span(room, along_x)
    strip = _outside(room, side, GRID_MM)
    best: tuple[int, int] | None = None
    run_start: int | None = None
    for pos in range(start, end + GRID_MM, GRID_MM):
        cell = (
            Rect(x_mm=pos, y_mm=strip.y_mm, width_mm=GRID_MM, depth_mm=strip.depth_mm) if along_x
            else Rect(x_mm=strip.x_mm, y_mm=pos, width_mm=strip.width_mm, depth_mm=GRID_MM)
        )
        free = pos < end and not any(overlap_area_mm2(cell, r) for r in rooms if r.id != room.id)
        if free and run_start is None:
            run_start = pos
        if not free and run_start is not None:
            if best is None or pos - run_start > best[1] - best[0]:
                best = (run_start, pos)
            run_start = None
    return best


def _exterior_sides(room: PlacedRoom, rooms: list[PlacedRoom]) -> list[EnvSide]:
    """Seiten, an denen der Raum mindestens 1 m Außenwand hat."""
    sides = []
    for side in EnvSide:
        run = _free_run(room, side, rooms)
        if run is not None and run[1] - run[0] >= MIN_WALL_MM:
            sides.append(side)
    return sides


def _side_of(rect: Rect, house: Rect) -> EnvSide | None:
    """Auf welcher Seite des Hauses liegt die Fläche (größter Abstand gewinnt)?"""
    gaps = {
        EnvSide.TOP: house.y_mm - rect.bottom, EnvSide.BOTTOM: rect.y_mm - house.bottom,
        EnvSide.LEFT: house.x_mm - rect.right, EnvSide.RIGHT: rect.x_mm - house.right,
    }
    side = max(gaps, key=lambda s: gaps[s])
    return side if gaps[side] >= 0 else None


GARDEN_MIN_DEPTH_MM = 5000


def side_gaps(program: RoomProgram, house: Rect) -> dict[EnvSide, int]:
    """Abstand des Hauses zur Grundstücksgrenze je Seite."""
    plot = program.plot
    return {
        EnvSide.TOP: house.y_mm, EnvSide.BOTTOM: plot.depth_mm - house.bottom,
        EnvSide.LEFT: house.x_mm, EnvSide.RIGHT: plot.width_mm - house.right,
    }


def garden_sides(program: RoomProgram, house: Rect, brief: OutdoorBrief) -> list[EnvSide]:
    """Hausseiten, an denen wirklich Garten liegt: mindestens 5 m bis zur Grundstücksgrenze und
    Einfahrt samt Carport belegen weniger als die Hälfte des Streifens. Die Straßenseite zählt nur,
    wenn keine andere Seite taugt; taugt gar keine, gelten alle außer der Straßenseite."""
    gaps = side_gaps(program, house)
    taken = [r for r in (brief.driveway, carport_rect(brief, program)) if r is not None]
    good = []
    for side in EnvSide:
        depth = gaps[side]
        if depth < GARDEN_MIN_DEPTH_MM:
            continue
        strip = _outside(house, side, depth)
        if sum(overlap_area_mm2(strip, r) for r in taken) * 2 < strip.width_mm * strip.depth_mm:
            good.append(side)
    others = [s for s in good if s != brief.street_side]
    if others:
        return others
    if good:
        return good
    return [s for s in EnvSide if s != brief.street_side]


def with_garden_side(
    resolved: ResolvedConcept, brief: OutdoorBrief | None,
    keep: frozenset[tuple[str, EnvSide]] = frozenset(),
) -> ResolvedConcept:
    """Weicher Wunsch an den Rechenkern: Wohnen, Essen (und mit Küchenblick die Küche) liegen an der
    echten Gartenseite. Feste Wünsche bleiben; bei freier Hauslage prüft erst die Verschiebung.
    Regeln in `keep` (Raum, Seite) sind ausdrückliche Wünsche und bleiben; der Raum bekommt dann
    keinen zusätzlichen Gartenwunsch."""
    if brief is None or brief.free_placement:
        return resolved
    sides = garden_sides(resolved.program, resolved.envelope, brief)
    best = max(
        sides,
        key=lambda s: (
            brief.sun == facing(s, resolved.program.plot.north_degrees),
            _SUN_WEIGHT[facing(s, resolved.program.plot.north_degrees)],
            -list(EnvSide).index(s),
        ),
    )
    wanted = {RoomType.LIVING, RoomType.DINING, *([RoomType.KITCHEN] if brief.kitchen_view else [])}
    first: dict[RoomType, str] = {}
    for room in resolved.program.rooms:
        if room.storey == 0 and room.type in wanted:
            first.setdefault(room.type, room.id)
    facade = list(resolved.facade)
    for room_id in first.values():
        if any(f.room_id == room_id and f.priority == Priority.REQUIRED for f in facade):
            continue  # eine feste Vorgabe entscheidet; kein zweiter Wunsch daneben
        if any(f.room_id == room_id and (f.room_id, f.side) in keep for f in facade):
            continue  # ausdrücklicher neuer Wunsch des Nutzers
        facade = [f for f in facade if not (
            f.room_id == room_id and f.priority == Priority.PREFERRED and f.side not in sides
        )]
        if not any(f.room_id == room_id and f.side in sides for f in facade):
            facade.append(FacadeRule(room_id, best, Priority.PREFERRED))
    return replace(resolved, facade=facade)


def _touching_side(rect: Rect, rooms: list[PlacedRoom]) -> EnvSide | None:
    """Hausseite, an der die Fläche anliegt (die Fläche liegt außen davor)."""
    lengths = {side: 0 for side in EnvSide}
    for room in rooms:
        for side in EnvSide:
            lengths[side] += overlap_area_mm2(_outside(room, side), rect)
    side = max(lengths, key=lambda s: lengths[s])
    return side if lengths[side] > 0 else None


# MARK: Weg zur Haustür


def _door(program: RoomProgram, rooms: list[PlacedRoom], street: EnvSide) -> tuple[Rect, EnvSide] | None:
    """Podest vor der Haustür (1,5 × 1,5 m) und die Hausseite, an der es liegt."""
    entry = entrance_room_id(program)
    hall = next((r for r in rooms if r.id == entry), None)
    if hall is None:
        return None
    wanted = [program.entrance_side] if program.entrance_side is not None else []
    for side in [*wanted, street, *EnvSide]:
        run = _free_run(hall, side, rooms)
        if run is None or run[1] - run[0] < MIN_WALL_MM:
            continue
        width = min(PATH_MM, run[1] - run[0])
        start = run[0] + ((run[1] - run[0] - width) // 2 // GRID_MM) * GRID_MM
        strip = _outside(hall, side, PATH_MM)
        if _horizontal(side):
            return Rect(x_mm=start, y_mm=strip.y_mm, width_mm=width, depth_mm=PATH_MM), side
        return Rect(x_mm=strip.x_mm, y_mm=start, width_mm=PATH_MM, depth_mm=width), side
    return None


def _clamp(value: int, low: int, high: int) -> int:
    return max(low, min(value, max(low, high)))


def _legs(a: Rect, target: Rect, first_horizontal: bool) -> list[Rect]:
    """Weg in zwei geraden Stücken vom Podest `a` zur Fläche `target`."""
    if first_horizontal:
        tx = _clamp(a.x_mm, target.x_mm, target.right - PATH_MM)
        legs = [
            _rect(min(a.x_mm, tx), a.y_mm, max(a.right, tx + PATH_MM), a.bottom),
            _rect(tx, min(a.bottom, target.bottom), tx + PATH_MM, max(a.y_mm, target.y_mm)),
        ]
    else:
        ty = _clamp(a.y_mm, target.y_mm, target.bottom - PATH_MM)
        legs = [
            _rect(a.x_mm, min(a.y_mm, ty), a.right, max(a.bottom, ty + PATH_MM)),
            _rect(min(a.right, target.right), ty, max(a.x_mm, target.x_mm), ty + PATH_MM),
        ]
    return [leg for leg in legs if leg is not None]


def entrance_path(
    program: RoomProgram, rooms: list[PlacedRoom], brief: OutdoorBrief, driveway: Rect | None
) -> tuple[list[Rect], str | None]:
    """Weg von der Einfahrt (ohne Einfahrt: von der Straße) zur Haustür und ggf. ein Hinweis."""
    found = _door(program, rooms, brief.street_side)
    if found is None:
        return [], "Die Diele hat keine freie Außenwand für die Haustür."
    podest, _ = found
    plot = Rect(x_mm=0, y_mm=0, width_mm=program.plot.width_mm, depth_mm=program.plot.depth_mm)
    target = driveway or _outside(
        Rect(x_mm=0, y_mm=0, width_mm=plot.width_mm, depth_mm=plot.depth_mm), brief.street_side, GRID_MM
    )
    best: list[Rect] | None = None
    for first_horizontal in (True, False):
        legs = _legs(podest, target, first_horizontal)
        if any(overlap_area_mm2(leg, room) for leg in legs for room in rooms):
            continue
        legs = [c for c in (_rect(max(leg.x_mm, 0), max(leg.y_mm, 0), min(leg.right, plot.right),
                                  min(leg.bottom, plot.bottom)) for leg in legs) if c is not None]
        if best is None or sum(r.area_m2 for r in legs) < sum(r.area_m2 for r in best):
            best = legs
    if best is None:
        return [podest], "Den Weg von der Einfahrt zur Haustür konnte ich nicht einzeichnen – bitte selbst planen."
    return best, None


# MARK: Garage und Einfahrt


def _garage(program: RoomProgram, rooms: list[PlacedRoom]) -> PlacedRoom | None:
    ids = {r.id for r in program.rooms if r.storey == 0 and r.type == RoomType.GARAGE}
    return next((r for r in rooms if r.id in ids), None)


def _alignment_mm(garage: Rect, driveway: Rect, street: EnvSide) -> tuple[int, int]:
    """(Überdeckung von Garage und Einfahrt quer zur Zufahrt, nötige Überdeckung)."""
    g0, g1 = _span(garage, _horizontal(street))
    d0, d1 = _span(driveway, _horizontal(street))
    return min(g1, d1) - max(g0, d0), min(g1 - g0, d1 - d0, 2500)


def _reach(driveway: Rect, garage: Rect, street: EnvSide) -> Rect:
    """Einfahrt an derselben Stelle und gleich breit, in der Länge bis an die Garage angepasst."""
    if street == EnvSide.BOTTOM:
        return _rect(driveway.x_mm, min(garage.bottom, driveway.bottom - GRID_MM), driveway.right, driveway.bottom) or driveway
    if street == EnvSide.TOP:
        return _rect(driveway.x_mm, driveway.y_mm, driveway.right, max(garage.y_mm, driveway.y_mm + GRID_MM)) or driveway
    if street == EnvSide.RIGHT:
        return _rect(min(garage.right, driveway.right - GRID_MM), driveway.y_mm, driveway.right, driveway.bottom) or driveway
    return _rect(driveway.x_mm, driveway.y_mm, max(garage.x_mm, driveway.x_mm + GRID_MM), driveway.bottom) or driveway


# MARK: Hauslage


def _cut(driveway: Rect, rooms: list[PlacedRoom], street: EnvSide) -> Rect | None:
    """Einfahrt gleicher Lage und Breite, die vor dem Haus endet (None = kein Platz mehr)."""
    hit = [r for r in rooms if overlap_area_mm2(driveway, r)]
    match street:
        case EnvSide.BOTTOM:
            return _rect(driveway.x_mm, max(r.bottom for r in hit), driveway.right, driveway.bottom)
        case EnvSide.TOP:
            return _rect(driveway.x_mm, driveway.y_mm, driveway.right, min(r.y_mm for r in hit))
        case EnvSide.RIGHT:
            return _rect(max(r.right for r in hit), driveway.y_mm, driveway.right, driveway.bottom)
        case EnvSide.LEFT:
            return _rect(driveway.x_mm, driveway.y_mm, min(r.x_mm for r in hit), driveway.bottom)


def _moved(room: PlacedRoom, dx: int, dy: int) -> PlacedRoom:
    return room.model_copy(update={"x_mm": room.x_mm + dx, "y_mm": room.y_mm + dy})


def _shift(rect: Rect, dx: int, dy: int) -> Rect:
    return Rect(x_mm=rect.x_mm + dx, y_mm=rect.y_mm + dy, width_mm=rect.width_mm, depth_mm=rect.depth_mm)


def best_shift(program: RoomProgram, layout: Layout, envelope: Rect, brief: OutdoorBrief) -> tuple[int, int]:
    """Verschiebung des Hauses im Baufenster: großer Garten zur Sonne, Garage vor der Einfahrt."""
    window = brief.buildable
    if window is None:
        return 0, 0
    plot = program.plot
    x_low, x_high = max(0, window.x_mm), min(plot.width_mm, window.right) - envelope.width_mm
    y_low, y_high = max(0, window.y_mm), min(plot.depth_mm, window.bottom) - envelope.depth_mm
    if x_high < x_low or y_high < y_low:
        return 0, 0
    ground = [r for r in layout.rooms if r.storey == 0]
    garage = _garage(program, ground)
    weights = {
        side: (1.0 if brief.sun == facing(side, plot.north_degrees) else _SUN_WEIGHT[facing(side, plot.north_degrees)])
        * (FRONT_FACTOR if side == brief.street_side else 1.0)
        for side in EnvSide
    }

    carport = carport_rect(brief, program)

    def blocks_driveway(dx: int, dy: int) -> bool:
        # Die Einfahrt bleibt frei, und zur Straße bleibt Platz für ein Auto (höchstens 5 m nötig).
        if brief.driveway is None:
            return False
        if any(overlap_area_mm2(_shift(r, dx, dy), brief.driveway) for r in ground):
            return True
        if carport is not None and any(overlap_area_mm2(_shift(r, dx, dy), carport) for r in ground):
            return True
        length = brief.driveway.depth_mm if _horizontal(brief.street_side) else brief.driveway.width_mm
        house = _shift(_bbox(ground), dx, dy)
        free = {
            EnvSide.TOP: house.y_mm, EnvSide.BOTTOM: plot.depth_mm - house.bottom,
            EnvSide.LEFT: house.x_mm, EnvSide.RIGHT: plot.width_mm - house.right,
        }[brief.street_side]
        return free < min(length, 5000)

    def score(x: int, y: int) -> float:
        free = {
            EnvSide.TOP: y, EnvSide.BOTTOM: plot.depth_mm - y - envelope.depth_mm,
            EnvSide.LEFT: x, EnvSide.RIGHT: plot.width_mm - x - envelope.width_mm,
        }
        total = sum(weights[s] * min(free[s] / 1000, MAX_GARDEN_M) for s in EnvSide)
        dx, dy = x - envelope.x_mm, y - envelope.y_mm
        if garage is not None and brief.driveway is not None:
            have, need = _alignment_mm(_shift(garage, dx, dy), brief.driveway, brief.street_side)
            if have < need:
                total -= 100 + (need - have) / 1000
            # Lange Einfahrten versiegeln viel Fläche.
            total -= 0.1 * free[brief.street_side] / 1000
        return total - 0.01 * (abs(dx) + abs(dy)) / 1000

    def snap_range(low: int, high: int, current: int) -> list[int]:
        values = {v for v in range(-(-low // GRID_MM) * GRID_MM, high + 1, GRID_MM)}
        if low <= current <= high:
            values.add(current)
        return sorted(values)

    xs, ys = snap_range(x_low, x_high, envelope.x_mm), snap_range(y_low, y_high, envelope.y_mm)
    if not xs or not ys:
        return 0, 0
    spots = [(x, y) for y in ys for x in xs if not blocks_driveway(x - envelope.x_mm, y - envelope.y_mm)]
    if not spots:
        return 0, 0
    x, y = max(spots, key=lambda p: (score(*p), -p[1], -p[0]))
    return x - envelope.x_mm, y - envelope.y_mm


def _move_note(dx: int, dy: int, north_degrees: float) -> str:
    parts = []
    for amount, positive, negative in ((dx, EnvSide.RIGHT, EnvSide.LEFT), (dy, EnvSide.BOTTOM, EnvSide.TOP)):
        if amount:
            word = _WORDS[facing(positive if amount > 0 else negative, north_degrees)]
            meters = f"{abs(amount) / 1000:.1f}".rstrip("0").rstrip(".").replace(".", ",")
            parts.append(f"{meters} m nach {word}")
    return (
        f"Ich habe das Haus {' und '.join(parts)} gerückt: So bleibt der Garten auf der "
        "Sonnenseite groß und die Garage liegt vor der Einfahrt."
    )


# MARK: Prüfen


def _checks(
    program: RoomProgram, rooms: list[PlacedRoom], brief: OutdoorBrief,
    result: GardenResult, driveway: Rect | None,
) -> list[str]:
    notes: list[str] = []
    north = program.plot.north_degrees
    types = {r.id: r.type for r in program.rooms}
    house = _bbox(rooms)
    garage = _garage(program, rooms)
    if garage is not None:
        if brief.street_side not in _exterior_sides(garage, rooms):
            notes.append("Die Garage liegt nicht an der Straßenseite – die Zufahrt wird umständlich.")
        elif driveway is not None:
            have, need = _alignment_mm(garage, driveway, brief.street_side)
            if have < need:
                notes.append("Die Garage liegt nicht vor eurer Einfahrt. Über „Anpassen“ könnt ihr die Garage "
                             "dorthin legen lassen.")
        neighbours = {types.get(r.id) for r in rooms if r.id != garage.id and shared_wall_mm(garage, r) >= MIN_WALL_MM}
        if not neighbours & {RoomType.HALLWAY, RoomType.UTILITY}:
            notes.append("Von der Garage kommt man nicht direkt in Diele oder Hauswirtschaft – "
                         "Einkäufe müssen außen herum.")
    terraces = [p for p in result.placed if p.kind == GardenKind.TERRACE]
    if terraces:
        main = terraces[0]
        living = [r for r in rooms if types.get(r.id) in _LIVING]
        if living and not any(shared_wall_mm(main.rect, r) >= MIN_WALL_MM for r in living):
            notes.append(f"„{main.name}“ liegt nicht am Wohn- oder Essbereich. Mit „Anpassen“ könnt ihr "
                         "den Wohnbereich an die Gartenseite legen.")
        side = _touching_side(main.rect, rooms)
        if side is not None and facing(side, north) == Direction.N:
            notes.append(f"„{main.name}“ liegt im Norden des Hauses und bekommt wenig Sonne.")
    for pool in (p for p in result.placed if p.kind == GardenKind.POOL):
        side = _side_of(pool.rect, house)
        if side is None:
            continue
        if overlap_area_mm2(pool.rect, shadow_zone(house, north)) * 2 > pool.rect.width_mm * pool.rect.depth_mm:
            notes.append("Der Pool liegt direkt nördlich des Hauses und damit oft im Schatten.")
        if not any(side in _exterior_sides(r, rooms) for r in rooms if types.get(r.id) in _LIVING):
            notes.append("Vom Wohnbereich aus sieht man den Pool nicht.")
    if brief.kitchen_view:
        kitchens = [r for r in rooms if types.get(r.id) == RoomType.KITCHEN]
        seen = {_side_of(p.rect, house) for p in result.placed if p.kind in (GardenKind.TERRACE, GardenKind.PLAY)}
        if kitchens and seen and not any(set(_exterior_sides(k, rooms)) & seen for k in kitchens):
            notes.append("Aus der Küche schaut man nicht auf Terrasse oder Spielfläche.")
    return notes


# MARK: Alles zusammen


def plan_site(
    program: RoomProgram, layout: Layout, envelope: Rect, cutouts: list[Rect], brief: OutdoorBrief,
    elements: list[GardenElement], hedges: list[Direction], *, move: bool,
) -> SitePlan:
    """Garten, Weg und Hauslage zum fertigen Grundriss. `program.envelope` ist die Hülle der Idee."""
    notes: list[str] = []
    dx, dy = best_shift(program, layout, envelope, brief) if move else (0, 0)
    if dx or dy:
        layout = Layout(rooms=[_moved(r, dx, dy) for r in layout.rooms])
        envelope = _shift(envelope, dx, dy)
        cutouts = [_shift(c, dx, dy) for c in cutouts]
        notes.append(_move_note(dx, dy, program.plot.north_degrees))
    rooms = [r for r in layout.rooms if r.storey == 0]
    names = {r.id: r for r in program.rooms}

    # Lage und Breite der Einfahrt haben die Bauherren festgelegt; nur die Länge passt sich an.
    driveway = brief.driveway
    garage = _garage(program, rooms)
    if driveway is not None and garage is not None:
        have, need = _alignment_mm(garage, driveway, brief.street_side)
        reached = _reach(driveway, garage, brief.street_side)
        if have >= need and not any(overlap_area_mm2(reached, r) for r in rooms):
            driveway = reached
    if driveway is not None and any(overlap_area_mm2(driveway, r) for r in rooms):
        cut = _cut(driveway, rooms, brief.street_side)
        if cut is None:
            notes.append("Das Haus steht auf eurer Einfahrt. Verschiebt Haus oder Einfahrt unter „Eure Angaben“.")
        else:
            driveway = cut
    paths, path_note = entrance_path(program, rooms, brief, driveway)
    if path_note:
        notes.append(path_note)
    carport = carport_rect(brief, program)
    if carport is not None and any(overlap_area_mm2(carport, r) for r in rooms):
        notes.append("Das Haus steht dort, wo der Carport hinter der Einfahrt hin müsste.")
        carport = None
    elif carport is None and carport_outside(brief):
        notes.append("Hinter der Einfahrt ist nicht genug Platz für den Carport (3 × 6 m).")

    site = GardenSite(
        plot=program.plot, street_side=brief.street_side,
        house=[
            HouseRoom(id=r.id, name=names[r.id].name if r.id in names else "",
                      type=names[r.id].type.value if r.id in names else "other",
                      x_mm=r.x_mm, y_mm=r.y_mm, width_mm=r.width_mm, depth_mm=r.depth_mm)
            for r in rooms
        ],
        driveway=driveway, paths=[*paths, *([carport] if carport else [])],
        max_sealed_share=brief.max_sealed_share, pool_size=brief.pool_size,
    )
    garden = [e for e in elements if e.kind not in _HOUSE_KINDS]
    result = place(site, garden)
    if carport is not None:
        result = result.model_copy(update={"placed": [*result.placed, Placed(kind=GardenKind.CARPORT, name="Carport", rect=carport)]})
    notes += _checks(program, rooms, brief, result, driveway)
    plan = OutdoorPlan(
        result=result, paths=paths, driveway=driveway,
        hedges=[envelope_side(d, program.plot.north_degrees) for d in hedges],
        notes=notes, elements=garden, hedge_directions=hedges,
    )
    return SitePlan(layout=layout, envelope=envelope, cutouts=cutouts, outdoor=plan, moved=bool(dx or dy))
