"""Prompts für die Ideen-Aufgaben. Die KI bekommt nur kompakte Daten und liefert
nie Koordinaten – Lage und Maße der Räume bestimmt die Engine."""

import json

from hausplaner.engine.compass import Direction
from hausplaner.engine.concept import Concept
from hausplaner.model.schema import RoomProgram

MAX_BRIEF_CHARS = 1500

_ONE_CONCEPT = (
    '{"title": "Kurzer Titel (max. 40 Zeichen)", '
    '"idea": "Ein bis zwei Sätze zur Idee (max. 300 Zeichen)", '
    '"envelopeWidthMm": 12000, "envelopeDepthMm": 10000, '
    '"cutouts": [{"xMm": 0, "yMm": 0, "widthMm": 3000, "depthMm": 3000}], '
    '"facade": [{"roomId": "wohnen", "side": "S", "priority": "preferred"}], '
    '"relationships": [{"from": "diele", "to": "buero-1", "type": "adjacent", "priority": "preferred"}]}'
)
_CONCEPT_SCHEMA = '{"concepts": [' + _ONE_CONCEPT + "]}"

_RULES = (
    "Regeln: Maße in Millimetern, Vielfache von 500. Die Hülle muss aufs Grundstück passen und "
    "die Raumflächen aufnehmen können. Aussparungen (0 bis 2) liegen relativ zur Hülle "
    "(links oben = 0/0) vollständig innerhalb der Hülle, z. B. für L- oder U-Formen. "
    "Himmelsrichtungen in facade.side: N, E, S oder W (echte Himmelsrichtung, nicht Bildrichtung). "
    "Räume nur mit den IDs aus dem Raumprogramm. Beziehungstypen: adjacent, open_connection, "
    "separate; Priorität immer preferred. Liefere niemals Koordinaten einzelner Räume. "
    "Antworte ausschließlich mit JSON ohne Erklärtext."
)


def program_block(program: RoomProgram, brief: str) -> str:
    """Kompakte, für alle Aufrufe gleiche Beschreibung (Cache-Präfix)."""
    ground = [r for r in program.rooms if r.storey == 0]
    ids = {r.id for r in ground}
    data = {
        "grundstueck": {
            "breiteMm": program.plot.width_mm,
            "tiefeMm": program.plot.depth_mm,
            "nordenGrad": float(program.plot.north_degrees),
        },
        "huellmassMm": {
            "breite": program.envelope.width_mm,
            "tiefe": program.envelope.depth_mm,
        },
        "raeume": [
            {
                "id": r.id,
                "name": r.name,
                "type": r.type.value,
                "flaecheM2": r.target_area_m2,
                "mindestbreiteMm": r.min_width_mm,
            }
            for r in ground
        ],
        "beziehungen": [
            {"from": rel.from_id, "to": rel.to_id, "type": rel.type.value,
             "priority": rel.priority.value}
            for rel in program.relationships
            if rel.from_id in ids and rel.to_id in ids
        ],
    }
    text = "Raumprogramm Erdgeschoss:\n" + json.dumps(data, ensure_ascii=False, separators=(",", ":"))
    brief = brief.strip()[:MAX_BRIEF_CHARS]
    if brief:
        text += "\nProjektbrief:\n" + brief
    return text


def concepts_prompt(count: int, wishes: str) -> str:
    text = (
        f"Entwirf {count} verschiedene Ideen für das Erdgeschoss. Die Ideen müssen sich "
        "deutlich unterscheiden: verschiedene Hausformen (z. B. Rechteck, L-Form, U-Form, "
        "Winkel) und verschiedene Zonierungen (welche Räume an welche Himmelsrichtung, "
        "Wohnen/Schlafen/Arbeiten getrennt oder zusammen). "
        "Gib je Idee die Hüllenmaße, optionale Aussparungen, Fassadenwünsche und zusätzliche "
        "Beziehungen an.\n"
        f"Antwortformat (JSON):\n{_CONCEPT_SCHEMA}\n{_RULES}"
    )
    wishes = wishes.strip()
    if wishes:
        text += f"\nWünsche der Bauherren:\n{wishes}"
    return text


_REFINE_SCHEMA = (
    '{"concept": ' + _ONE_CONCEPT + ', "explanation": "Kurze Erklärung, was du geändert hast '
    '(max. 300 Zeichen)"}'
)


def refine_prompt(
    concept: Concept,
    sides: dict[str, list[Direction]],
    pinned: list[str],
    wish: str,
) -> str:
    current = {
        "titel": concept.title,
        "idee": concept.idea,
        "huelleMm": [concept.envelope_width_mm, concept.envelope_depth_mm],
        "aussparungen": [c.model_dump(by_alias=True) for c in concept.cutouts],
        "fassade": [w.model_dump(mode="json", by_alias=True) for w in concept.facade],
        "beziehungen": [r.model_dump(mode="json", by_alias=True) for r in concept.relationships],
        "seiten": {rid: [d.value for d in ds] for rid, ds in sides.items()},
        "festgehalten": pinned,
    }
    pins = (
        "Festgehaltene Räume bleiben genau dort, wo sie sind, und die Hülle bleibt an ihrer "
        "Stelle (links oben fest): Ändere Hüllenmaße und Aussparungen nur so, dass die "
        "festgehaltenen Räume weiterhin vollständig in der Hülle und außerhalb der "
        "Aussparungen liegen.\n"
        if pinned
        else ""
    )
    return (
        "Verfeinere diese Idee nach dem Wunsch. Aktueller Stand (ohne Koordinaten):\n"
        + json.dumps(current, ensure_ascii=False, separators=(",", ":"))
        + f"\nWunsch: {wish.strip()}\n"
        "Gib das vollständige geänderte Konzept zurück. Du darfst Titel, Idee, Hüllenmaße, "
        "Aussparungen, Fassadenwünsche und Beziehungen ändern.\n"
        + pins
        + f"Antwortformat (JSON):\n{_REFINE_SCHEMA}\n{_RULES}"
    )
