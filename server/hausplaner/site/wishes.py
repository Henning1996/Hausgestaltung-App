"""Wünsche der Bauherren als prüfbare Anforderungen.

Die App schickt je Wunsch eine Zeile mit Art, betroffenen Raumtypen und „muss“ oder „wäre
schön“. Der Server prüft jede am fertigen Entwurf und meldet, was erfüllt ist und was nicht –
mit Grund in Alltagssprache. Dazu kommen feste Architekten-Regeln, die immer gelten.
"""

from enum import StrEnum

from pydantic import Field

from hausplaner.engine.compass import Direction, EnvSide, facing
from hausplaner.engine.geometry import overlap_area_mm2, shared_wall_mm
from hausplaner.model.schema import (
    ApiModel,
    Layout,
    PlacedRoom,
    Priority,
    Relationship,
    RelationType,
    RoomProgram,
    RoomType,
)
from hausplaner.site.garden import GardenKind, shadow_zone
from hausplaner.site.outdoor import (
    MIN_WALL_MM,
    OutdoorBrief,
    OutdoorPlan,
    _alignment_mm,
    _bbox,
    _exterior_sides,
    GARDEN_MIN_DEPTH_MM,
    garden_sides,
    _side_of,
    _touching_side,
    carport_outside,
    side_gaps,
)

_WORDS = {Direction.N: "Norden", Direction.E: "Osten", Direction.S: "Süden", Direction.W: "Westen"}
# Räume, in denen man sich aufhält: Sie brauchen ein Fenster nach draußen.
_HABITABLE = (
    RoomType.LIVING, RoomType.DINING, RoomType.KITCHEN, RoomType.BEDROOM,
    RoomType.CHILD, RoomType.OFFICE,
)


class WishKind(StrEnum):
    ADJACENT = "adjacent"                    # rooms ↔ others teilen eine Wand
    EXTERIOR = "exterior"                    # rooms haben eine Außenwand
    GARDEN_VIEW = "garden_view"              # rooms schauen in den Garten (nicht nur zur Straße)
    GROUND_FLOOR = "ground_floor"            # rooms liegen im Erdgeschoss
    GARAGE_AT_DRIVEWAY = "garage_at_driveway"
    GARAGE_TO_HOUSE = "garage_to_house"
    TERRACE_AT_LIVING = "terrace_at_living"
    TERRACE_SUN = "terrace_sun"
    POOL_SUN = "pool_sun"
    POOL_VISIBLE = "pool_visible"


class Wish(ApiModel):
    id: str = Field(max_length=40)
    kind: WishKind
    label: str = Field(max_length=120)
    must: bool = False
    rooms: list[RoomType] = Field(default=[], max_length=8)
    others: list[RoomType] = Field(default=[], max_length=8)


class WishResult(ApiModel):
    id: str
    label: str
    must: bool
    # None = ließ sich an diesem Entwurf nicht prüfen (z. B. kein Pool geplant).
    met: bool | None
    reason: str = ""
    # Feste Architekten-Regel (nicht von den Bauherren gewählt).
    rule: bool = False


def architect_rules(program: RoomProgram) -> list[Wish]:
    """Was ein Architekt immer beachtet – unabhängig von den Wünschen."""
    types = {r.type for r in program.rooms}
    rules = [Wish(id="regel-fenster", kind=WishKind.EXTERIOR, must=True, rooms=list(_HABITABLE),
                  label="Jeder Aufenthaltsraum hat ein Fenster nach draußen")]
    if RoomType.STAIRS in types and RoomType.HALLWAY in types:
        rules.append(Wish(id="regel-treppe", kind=WishKind.ADJACENT, must=True,
                          rooms=[RoomType.STAIRS], others=[RoomType.HALLWAY],
                          label="Die Treppe liegt an der Diele"))
    if RoomType.GARAGE in types:
        rules.append(Wish(id="regel-garage", kind=WishKind.GARAGE_AT_DRIVEWAY, must=True,
                          label="Garage oder Carport liegt am Hausrand vor der Einfahrt"))
    return rules


def required_relationships(wishes: list[Wish], program: RoomProgram) -> list[Relationship]:
    """Muss-Nachbarschaften fürs Erdgeschoss, die der Rechenkern fest einhält."""
    ground = [r for r in program.rooms if r.storey == 0]
    out: list[Relationship] = []
    for wish in wishes:
        if wish.kind != WishKind.ADJACENT or not wish.must:
            continue
        first = next((r for r in ground if r.type in wish.rooms), None)
        second = next((r for r in ground if r.type in wish.others and r is not first), None)
        if first is not None and second is not None:
            out.append(Relationship.model_validate({
                "from": first.id, "to": second.id,
                "type": RelationType.ADJACENT, "priority": Priority.REQUIRED,
            }))
    return out


def wishes_prompt(wishes: list[Wish]) -> str:
    """Zusatz zum Ideen-Auftrag: die Anforderungen als Liste (nichts wird abgeschnitten)."""
    if not wishes:
        return ""
    must = [w.label for w in wishes if w.must]
    nice = [w.label for w in wishes if not w.must]
    text = "\nAnforderungen der Bauherren – der Server prüft jede am fertigen Entwurf:"
    if must:
        text += "\nPflicht (jede Idee erfüllt alle): " + "; ".join(must) + "."
    if nice:
        text += "\nWäre schön (so viele wie möglich): " + "; ".join(nice) + "."
    return text


def _names(rooms: list[PlacedRoom], program: RoomProgram) -> str:
    names = {r.id: r.name for r in program.rooms}
    return ", ".join(names.get(r.id, r.id) for r in rooms)


def check_wishes(
    wishes: list[Wish], program: RoomProgram, layout: Layout,
    brief: OutdoorBrief | None, outdoor: OutdoorPlan | None,
) -> list[WishResult]:
    types = {r.id: r.type for r in program.rooms}
    storeys = {s: [r for r in layout.rooms if r.storey == s] for s in (0, 1)}
    ground = storeys[0]
    north = program.plot.north_degrees
    house = _bbox(ground) if ground else None
    placed = outdoor.result.placed if outdoor is not None else []
    terraces = [p for p in placed if p.kind == GardenKind.TERRACE]
    pools = [p for p in placed if p.kind == GardenKind.POOL]
    living = [r for r in ground if types.get(r.id) in (RoomType.LIVING, RoomType.DINING)]
    garage = next((r for r in ground if types.get(r.id) == RoomType.GARAGE), None)
    carport = next((p.rect for p in placed if p.kind == GardenKind.CARPORT), None)

    def of(kinds: list[RoomType], storey: int | None = None) -> list[PlacedRoom]:
        return [r for r in layout.rooms if types.get(r.id) in kinds and (storey is None or r.storey == storey)]

    def exterior(room: PlacedRoom) -> list[EnvSide]:
        return _exterior_sides(room, storeys[room.storey])

    def judge(wish: Wish) -> tuple[bool | None, str]:
        match wish.kind:
            case WishKind.ADJACENT:
                first, second = of(wish.rooms), of(wish.others)
                if not first or not second:
                    return None, ""
                ok = any(
                    a.id != b.id and a.storey == b.storey and shared_wall_mm(a, b) >= MIN_WALL_MM
                    for a in first for b in second
                )
                return ok, "" if ok else "Die Räume liegen nicht nebeneinander."
            case WishKind.EXTERIOR:
                rooms = of(wish.rooms)
                if not rooms:
                    return None, ""
                inside = [r for r in rooms if not exterior(r)]
                return not inside, f"Ohne Außenwand: {_names(inside, program)}." if inside else ""
            case WishKind.GARDEN_VIEW:
                rooms = of(wish.rooms, 0)
                if not rooms or brief is None:
                    return None, ""
                garden = garden_sides(program, house, brief)
                blind = [r for r in rooms if not [s for s in exterior(r) if s in garden]]
                if not blind:
                    return True, ""
                # Ohne Seite abseits der Straße: Straße oder innen. Sonst fehlt nur der Platz.
                narrow = [r for r in blind if [s for s in exterior(r) if s != brief.street_side]]
                street = [r for r in blind if r not in narrow]
                gaps = side_gaps(program, house)
                # Schmaler Streifen, wenn eine Außenseite unter 5 m hat; sonst liegen Einfahrt oder Carport davor.
                strip = [r for r in narrow if any(
                    gaps[s] < GARDEN_MIN_DEPTH_MM for s in exterior(r) if s != brief.street_side)]
                taken = [r for r in narrow if r not in strip]
                reasons = []
                if street:
                    reasons.append(f"Nur zur Straße oder innen: {_names(street, program)}.")
                if strip:
                    reasons.append(
                        f"Schaut nur auf den schmalen Streifen zur Grenze, nicht in den Garten: {_names(strip, program)}."
                    )
                if taken:
                    reasons.append(
                        f"Schaut auf Einfahrt oder Carport, nicht in den Garten: {_names(taken, program)}."
                    )
                return False, " ".join(reasons)
            case WishKind.GROUND_FLOOR:
                missing = [t for t in wish.rooms if not of([t], 0)]
                return not missing, "Im Erdgeschoss fehlt dafür ein Raum." if missing else ""
            case WishKind.GARAGE_AT_DRIVEWAY:
                if garage is None and brief is not None and carport_outside(brief):
                    if carport is not None:
                        return True, ""
                    return False, ("Hinter der Einfahrt ist kein Platz für den Carport (Haus oder Grundstücksrand im Weg). "
                                   "Abhilfe: unter „Eure Angaben → Euer Grundstück“ das Haus oder die Einfahrt verschieben "
                                   "und die Vorschläge neu erstellen.")
                if garage is None or brief is None:
                    return None, ""
                if brief.street_side not in exterior(garage):
                    return False, "Sie liegt nicht an der Straßenseite des Hauses."
                if brief.driveway is None:
                    return True, ""
                have, need = _alignment_mm(garage, brief.driveway, brief.street_side)
                if have >= need:
                    return True, ""
                if brief.buildable is not None:
                    # Wie viel der Einfahrt liegt überhaupt vor dem Baufenster?
                    possible, _ = _alignment_mm(brief.buildable, brief.driveway, brief.street_side)
                    if possible < need:
                        return False, (
                            "Eure Einfahrt liegt im Grenzabstand neben dem Baufenster – dort darf das "
                            "Haus nicht stehen. Rückt die Einfahrt weiter zur Grundstücksmitte."
                        )
                return False, "Sie liegt nicht vor eurer Einfahrt."
            case WishKind.GARAGE_TO_HOUSE:
                if garage is None and carport is not None:
                    ok = any(
                        types.get(r.id) in (RoomType.HALLWAY, RoomType.UTILITY)
                        and shared_wall_mm(carport, r) >= MIN_WALL_MM for r in ground
                    )
                    return ok, "" if ok else "Der Carport grenzt nicht an Diele oder Hauswirtschaft."
                if garage is None:
                    return None, ""
                ok = any(
                    types.get(r.id) in (RoomType.HALLWAY, RoomType.UTILITY)
                    and shared_wall_mm(garage, r) >= MIN_WALL_MM
                    for r in ground if r.id != garage.id
                )
                return ok, "" if ok else "Von der Garage geht es nicht direkt in Diele oder Hauswirtschaft."
            case WishKind.TERRACE_AT_LIVING:
                if not terraces or not living:
                    return None, ""
                ok = any(shared_wall_mm(terraces[0].rect, r) >= MIN_WALL_MM for r in living)
                return ok, "" if ok else "Die Terrasse grenzt nicht an Wohnen oder Essen."
            case WishKind.TERRACE_SUN:
                if not terraces:
                    return None, ""
                side = _touching_side(terraces[0].rect, ground)
                if side is None:
                    return None, ""
                where = facing(side, north)
                wanted = [brief.sun] if brief is not None and brief.sun is not None else [Direction.S, Direction.W]
                ok = where in wanted
                return ok, "" if ok else f"Die Terrasse liegt im {_WORDS[where]} des Hauses."
            case WishKind.POOL_SUN:
                if not pools or house is None:
                    return None, ""
                pool = pools[0].rect
                shaded = overlap_area_mm2(pool, shadow_zone(house, north)) * 2 > pool.width_mm * pool.depth_mm
                return not shaded, "Der Pool liegt nördlich des Hauses im Schatten." if shaded else ""
            case WishKind.POOL_VISIBLE:
                if not pools or house is None or not living:
                    return None, ""
                side = _side_of(pools[0].rect, house)
                ok = side is not None and any(side in exterior(r) for r in living)
                return ok, "" if ok else "Vom Wohnbereich aus sieht man den Pool nicht."

    results = []
    rule_ids = {w.id for w in architect_rules(program)}
    for wish in wishes:
        met, reason = judge(wish)
        results.append(WishResult(id=wish.id, label=wish.label, must=wish.must, met=met,
                                  reason=reason, rule=wish.id in rule_ids))
    return results


def all_wishes(wishes: list[Wish], program: RoomProgram) -> list[Wish]:
    """Wünsche der Bauherren plus feste Regeln (ohne doppelte Arten bei der Garage)."""
    rules = architect_rules(program)
    own_kinds = {w.kind for w in wishes if w.kind == WishKind.GARAGE_AT_DRIVEWAY}
    return [*wishes, *(r for r in rules if r.kind not in own_kinds)]


def breaks_must(results: list[WishResult]) -> bool:
    return any(r.must and r.met is False for r in results)
