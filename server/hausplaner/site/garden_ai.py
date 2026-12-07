"""Grundstückskonzept: Auftrag an die KI (Landschaftsarchitekt) und Prüfung ihrer Antwort.

Die KI liefert je Konzept Titel, Begründung, Elemente (ohne Koordinaten), Heckenseiten und
Pflanzen aus der festen Liste. Koordinaten rechnet `garden.place`.
"""

import json

from pydantic import Field, ValidationError

from hausplaner.engine.compass import Direction, EnvSide, envelope_side, facing
from hausplaner.model.schema import ApiModel
from hausplaner.site.garden import (
    SIZES_M,
    GardenElement,
    GardenKind,
    GardenResult,
    GardenSite,
    GardenSize,
)
from hausplaner.site.plants import BY_ID, PLANTS, Plant

MAX_ELEMENTS = 10
MAX_PLANTS = 12
MAX_TIPS = 4
REGION = "Emsdetten, Münsterland (NRW): eher sandiger Boden, milde Winter (Winterhärtezone 8a), zunehmend trockene Sommer"

SYSTEM = (
    "Du bist ein erfahrener Garten- und Landschaftsarchitekt für Einfamilienhäuser in Deutschland. "
    "Du entwirfst stimmige Gesamtkonzepte für das ganze Grundstück. "
    "Antworte ausschließlich mit JSON, ohne Text davor oder danach."
)


class GardenConceptDraft(ApiModel):
    title: str
    idea: str
    elements: list[GardenElement]
    hedges: list[Direction]
    plants: list[str]
    tips: list[str]


class GardenConcept(ApiModel):
    title: str
    idea: str
    result: GardenResult
    # Grundstücksseiten (auf dem Plan) mit Hecke.
    hedges: list[EnvSide]
    plants: list[Plant]
    tips: list[str]


class GardenError(ValueError):
    """Fehler mit anzeigbarem deutschem Text."""


def _free_m(site: GardenSite) -> dict[str, float]:
    """Freier Streifen zwischen Haus und Grundstücksgrenze je Himmelsrichtung, in Metern."""
    x0 = min(r.x_mm for r in site.house)
    y0 = min(r.y_mm for r in site.house)
    x1 = max(r.x_mm + r.width_mm for r in site.house)
    y1 = max(r.y_mm + r.depth_mm for r in site.house)
    plan = {
        EnvSide.TOP: y0, EnvSide.BOTTOM: site.plot.depth_mm - y1,
        EnvSide.LEFT: x0, EnvSide.RIGHT: site.plot.width_mm - x1,
    }
    return {facing(side, site.plot.north_degrees).value: round(mm / 1000, 1) for side, mm in plan.items()}


def _room_sides(site: GardenSite) -> list[dict]:
    """Räume im Erdgeschoss mit den Himmelsrichtungen ihrer Außenseiten (am Rand des Hauses)."""
    x0 = min(r.x_mm for r in site.house)
    y0 = min(r.y_mm for r in site.house)
    x1 = max(r.x_mm + r.width_mm for r in site.house)
    y1 = max(r.y_mm + r.depth_mm for r in site.house)
    rooms = []
    for r in site.house:
        sides = []
        if r.y_mm == y0:
            sides.append(EnvSide.TOP)
        if r.x_mm + r.width_mm == x1:
            sides.append(EnvSide.RIGHT)
        if r.y_mm + r.depth_mm == y1:
            sides.append(EnvSide.BOTTOM)
        if r.x_mm == x0:
            sides.append(EnvSide.LEFT)
        rooms.append({
            "id": r.id, "name": r.name, "type": r.type,
            "aussenseiten": [facing(s, site.plot.north_degrees).value for s in sides],
        })
    return rooms


def garden_prompt(site: GardenSite, wishes: list[str], style: str, notes: str, count: int) -> str:
    house_w = (max(r.x_mm + r.width_mm for r in site.house) - min(r.x_mm for r in site.house)) / 1000
    house_d = (max(r.y_mm + r.depth_mm for r in site.house) - min(r.y_mm for r in site.house)) / 1000
    data = {
        "region": REGION,
        "grundstueckM": [site.plot.width_mm / 1000, site.plot.depth_mm / 1000],
        "strasse": facing(site.street_side, site.plot.north_degrees).value,
        "hausM": [house_w, house_d],
        "freierStreifenM": _free_m(site),
        "raeume": _room_sides(site),
        "einfahrt": site.driveway is not None,
        "wuensche": wishes,
        "stil": style,
        "poolM": list(SIZES_M[GardenKind.POOL][site.pool_size]),
        "maxVersiegeltProzent": round(site.max_sealed_share * 100),
    }
    plants = [
        {"id": p.id, "name": p.name, "typ": p.type, "standort": p.location,
         "hoeheM": p.height_m, "pflege": p.care, "heimisch": p.native}
        for p in PLANTS
    ]
    sizes = {
        kind.value: {size.value: list(dims) for size, dims in by_size.items() if kind != GardenKind.POOL}
        for kind, by_size in SIZES_M.items() if kind != GardenKind.POOL
    }
    text = (
        f"Entwirf {count} deutlich verschiedene Konzepte für das ganze Grundstück.\n"
        "Lage (Himmelsrichtungen N/E/S/W, Maße in Metern):\n"
        + json.dumps(data, ensure_ascii=False, separators=(",", ":"))
        + "\nMögliche Elemente (kind) mit Größen small/medium/large in Metern; der Pool hat die "
        "feste Größe poolM:\n"
        + json.dumps(sizes, ensure_ascii=False, separators=(",", ":"))
        + "\nPflanzenliste (nur diese ids verwenden):\n"
        + json.dumps(plants, ensure_ascii=False, separators=(",", ":"))
        + "\nRegeln:\n"
        "- Jeder Wunsch aus wuensche kommt in jedem Konzept vor (z. B. „2 Terrassen“ = zwei "
        "terrace-Elemente an verschiedenen Seiten). Erfinde keine großen Elemente, die niemand "
        "gewünscht hat; eine Terrasse gehört immer dazu.\n"
        "- Alles ist aufeinander abgestimmt: Hauptterrasse am Wohn- oder Essbereich (roomId) und zur "
        "Sonne (Süden/Westen), eine zweite Terrasse z. B. als Morgen- oder Schattenplatz; Pool in "
        "Sichtweite der Terrasse, sonnig, nicht im Schatten nördlich des Hauses; Spielfläche vom "
        "Haus aus einsehbar; Gemüsebeet sonnig; Gartenhaus in eine Ecke.\n"
        "- side ist die Himmelsrichtung, in der das Element vom Haus aus liegt. Beachte "
        "freierStreifenM: Ein Pool braucht 3 m Abstand zur Grenze und 1 m zum Haus, er passt nur "
        "auf eine Seite mit genug Platz. Private Flächen möglichst nicht zur Straße – außer dort "
        "ist der meiste Platz.\n"
        "- carport/garage nur, wenn in wuensche ausdrücklich gewünscht; sie stehen auf der Einfahrt "
        "(keine side nötig).\n"
        "- hedges: Grundstücksseiten (Himmelsrichtungen), an denen eine Hecke als Sichtschutz "
        "sinnvoll ist. Rasen und Bäume sind keine Elemente; beschreibe sie in idea und wähle "
        "passende Pflanzen.\n"
        "- plants: 6 bis 10 ids aus der Liste, passend zu Stil, Standort (Sonne/Schatten) und "
        "Pflegewunsch; bei Hecken mindestens eine Heckenpflanze. Bevorzuge heimische Arten.\n"
        "- tips: 2 bis 3 kurze, konkrete Gestaltungstipps (Material, Blickachsen, Beleuchtung, "
        "Regenwasser).\n"
        "- Die Konzepte unterscheiden sich in der Lage von Terrasse und Pool, im Charakter und in "
        "der Bepflanzung – nicht nur im Namen.\n"
        "Antwortformat:\n"
        '{"concepts":[{"title":"kurzer Name","idea":"2–3 Sätze: Warum so?","elements":'
        '[{"kind":"terrace","name":"Sonnenterrasse","size":"large","side":"S","roomId":"wohnen"}],'
        '"hedges":["N"],"plants":["hainbuche"],"tips":["…"]}]}'
    )
    notes = notes.strip()
    if notes:
        text += "\nWeitere Wünsche der Bauherren:\n" + notes
    return text


def _text(value: object, limit: int) -> str:
    return " ".join(value.split())[:limit] if isinstance(value, str) else ""


def parse_elements(raw: object, rooms: set[str]) -> list[GardenElement]:
    """Elemente aus KI-Daten; Unbrauchbares fällt weg."""
    elements: list[GardenElement] = []
    for entry in raw if isinstance(raw, list) else []:
        if not isinstance(entry, dict) or len(elements) >= MAX_ELEMENTS:
            continue
        try:
            element = GardenElement.model_validate({
                "kind": entry.get("kind"),
                "name": _text(entry.get("name"), 40),
                "size": entry.get("size") if entry.get("size") in set(GardenSize) else "medium",
                "side": entry.get("side") if entry.get("side") in set(Direction) else None,
                "roomId": entry.get("roomId") if entry.get("roomId") in rooms else None,
            })
        except ValidationError:
            continue
        elements.append(element)
    return elements


def parse_drafts(data: dict, site: GardenSite) -> tuple[list[GardenConceptDraft], list[str]]:
    """Prüft die KI-Antwort tolerant: Unbrauchbare Elemente, Pflanzen und Konzepte fallen weg."""
    raw = data.get("concepts") if isinstance(data, dict) else None
    if not isinstance(raw, list):
        raise GardenError("Die KI-Antwort enthält keine Konzepte.")
    rooms = {r.id for r in site.house}
    drafts: list[GardenConceptDraft] = []
    dropped: list[str] = []
    for item in raw:
        if not isinstance(item, dict):
            dropped.append("ohne Titel")
            continue
        title = _text(item.get("title"), 40)
        elements = parse_elements(item.get("elements"), rooms)
        if not title or not elements:
            dropped.append(title or "ohne Titel")
            continue
        hedges = [Direction(h) for h in item.get("hedges") or [] if h in set(Direction)] \
            if isinstance(item.get("hedges"), list) else []
        plants = [p for p in item.get("plants") or [] if isinstance(p, str) and p in BY_ID] \
            if isinstance(item.get("plants"), list) else []
        tips = [_text(t, 200) for t in item.get("tips") or [] if isinstance(t, str)] \
            if isinstance(item.get("tips"), list) else []
        drafts.append(GardenConceptDraft(
            title=title, idea=_text(item.get("idea"), 500), elements=elements,
            hedges=list(dict.fromkeys(hedges)), plants=list(dict.fromkeys(plants))[:MAX_PLANTS],
            tips=[t for t in tips if t][:MAX_TIPS],
        ))
    if not drafts:
        raise GardenError("Die KI-Antwort enthält keine brauchbaren Konzepte.")
    return drafts, dropped


def finish(draft: GardenConceptDraft, site: GardenSite, result: GardenResult) -> GardenConcept:
    return GardenConcept(
        title=draft.title, idea=draft.idea, result=result,
        hedges=[envelope_side(d, site.plot.north_degrees) for d in draft.hedges],
        plants=[BY_ID[p] for p in draft.plants], tips=draft.tips,
    )


class GardenRequest(ApiModel):
    site: GardenSite
    wishes: list[str] = Field(default=[], max_length=20)
    style: str = Field(default="", max_length=60)
    notes: str = Field(default="", max_length=600)
    count: int = Field(default=3, ge=1, le=3)
    provider: str | None = None
