"""Prompts für die Ideen-Aufgaben. Die KI bekommt nur kompakte Daten und liefert
nie Koordinaten – Lage und Maße der Räume bestimmt die Engine."""

import json

from hausplaner.engine.budget import form_limits
from hausplaner.engine.compass import Direction, facing
from hausplaner.engine.concept import SHAPE_LABELS, Concept
from hausplaner.model.schema import RoomProgram, RoomType

MAX_BRIEF_CHARS = 6000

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
    "Regeln: Maße in Millimetern, Vielfache von 500. Die Hülle muss aufs Grundstück passen. "
    "Ihre Fläche (abzüglich der Aussparungen) liegt in formvorgaben.huellflaecheM2: Nur so "
    "schließen die Räume lückenlos aneinander. Aussparungen (0 bis formvorgaben.maxAussparungen) "
    "liegen relativ zur Hülle (links oben = 0/0) vollständig innerhalb der Hülle und je in einer "
    "Ecke der Hülle, sodass eine L-Form entsteht. Nur wenn formvorgaben.formen „U-Form“ nennt, "
    "darf eine Aussparung mittig an genau einer Hüllenseite liegen (U-Form). Nie ein Innenhof. "
    "Himmelsrichtungen in facade.side: N, E, S oder W (echte Himmelsrichtung, nicht Bildrichtung). "
    "Räume nur mit den IDs aus dem Raumprogramm. Beziehungstypen: adjacent oder "
    "open_connection; Priorität immer preferred. Liefere niemals Koordinaten einzelner Räume. "
    "Antworte ausschließlich mit JSON ohne Erklärtext."
)


def _num(value: float) -> float | int:
    return int(value) if float(value).is_integer() else round(value, 1)


def program_block(program: RoomProgram, brief: str) -> str:
    """Kompakte, für alle Aufrufe gleiche Beschreibung (Cache-Präfix)."""
    ground = [r for r in program.rooms if r.storey == 0]
    ids = {r.id for r in ground}
    limits = form_limits(program)
    forms: dict = {
        "maxAussparungen": limits.max_cutouts,
        "huellflaecheM2": [_num(limits.min_envelope_m2), _num(limits.max_envelope_m2)],
    }
    if program.shapes:
        forms["formen"] = [SHAPE_LABELS[s] for s in program.shapes]
    if limits.tier is not None:
        forms = {"budgetStufe": limits.tier.value, "budgetEurJeM2": round(limits.euro_per_m2 or 0), **forms}
    data = {
        "grundstueck": {
            "breiteMm": program.plot.width_mm,
            "tiefeMm": program.plot.depth_mm,
            "nordenGrad": float(program.plot.north_degrees),
        },
        "formvorgaben": forms,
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
    if program.entrance_side is not None:
        # Die Bauherren haben gewählt, an welcher Hausseite die Haustür liegt.
        data["haustuerSeite"] = facing(program.entrance_side, program.plot.north_degrees).value
    if program.garage_side is not None and any(r.type == RoomType.GARAGE for r in ground):
        data["garageSeite"] = facing(program.garage_side, program.plot.north_degrees).value
    text = "Raumprogramm Erdgeschoss:\n" + json.dumps(data, ensure_ascii=False, separators=(",", ":"))
    brief = brief.strip()[:MAX_BRIEF_CHARS]
    if brief:
        text += "\nProjektbrief:\n" + brief
    return text


def sketch_prompt(neighbours: list[tuple[str, str]]) -> str:
    """Zusatz zum Ideen-Auftrag: welche Räume die Bauherren in ihrer Skizze nebeneinander gelegt haben."""
    if not neighbours:
        return ""
    data = {"skizze": {"nachbarn": [list(pair) for pair in neighbours]}}
    return "\nAngaben der Bauherren:\n" + json.dumps(data, ensure_ascii=False, separators=(",", ":"))


def concepts_prompt(count: int, wishes: str) -> str:
    text = (
        f"Entwirf {count} verschiedene Ideen für das Erdgeschoss. "
        "Alle Räume eines Hauses müssen zu einem einzigen Block zusammenhängen: Jeder Raum teilt "
        "mit mindestens einem anderen eine Wand von mindestens 1 m, und von der Diele aus sind alle "
        "Räume erreichbar. Keine frei stehenden Räume, keine Flügel, die nur an einer Ecke hängen. "
        "Halte die Hausform einfach, denn jede Ecke macht Wand, Fundament und Dach teurer: "
        "Halte dich an formvorgaben (Budgetstufe, maxAussparungen, huellflaecheM2). Bei "
        "maxAussparungen 0 sind alle Ideen schlichte Rechtecke; sonst ist höchstens eine "
        "L-Form je Idee sinnvoll, und nur wenn das Grundstück oder die Himmelsrichtungen es "
        "rechtfertigen. Die Ideen müssen sich deutlich unterscheiden in der Zonierung (welche "
        "Räume an welche Himmelsrichtung, Wohnen/Schlafen/Arbeiten getrennt oder zusammen, Lage "
        "der Diele) und im Seitenverhältnis der Hülle (breiter oder tiefer), nicht in "
        "ausgefallenen Hausformen. "
        "Nennt formvorgaben.formen Hausformen, haben die Bauherren sie gewählt: Verwende nur diese "
        "Formen (auch wenn das Budget knapp ist) und verteile die Ideen möglichst gleichmäßig auf "
        "sie. Rechteck = keine Aussparung, L-Form = eine Aussparung in einer Ecke, U-Form = eine "
        "Aussparung mittig an einer Seite (Hof oder Terrasse zwischen zwei Flügeln). "
        "Gibt es einen Raum vom Typ stairs (Treppe), führt er ins Obergeschoss: Er liegt direkt an "
        "der Diele, im Inneren oder an der Nordseite, nie an der besten Fassade. Das Obergeschoss "
        "bekommt später denselben Umriss wie das Erdgeschoss. "
        "Gib je Idee die Hüllenmaße, optionale Aussparungen, Fassadenwünsche und zusätzliche "
        "Beziehungen an (Beziehungen helfen, Räume sinnvoll nebeneinander zu legen, etwa Küche – "
        "Essen oder Diele – Garderobe). Steht im Raumprogramm haustuerSeite, liegt die Diele an "
        "dieser Hausseite (dort ist die Haustür); plane die übrigen Räume passend dazu. "
        "Ein Raum vom Typ garage (Garage oder Carport) liegt am Rand des Hauses an der Seite "
        "garageSeite (dort ist die Einfahrt), möglichst neben Diele, Hauswirtschaft oder Technik; "
        "dahinter kein Schlafzimmer.\n"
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


def critic_prompt(items: list[tuple[Concept, list[str]]]) -> str:
    """Kritiker-Durchgang: Ideen mit offenen Punkten einmal überarbeiten lassen."""
    ideas = [
        {
            "title": concept.title,
            "idea": concept.idea,
            "envelopeWidthMm": concept.envelope_width_mm,
            "envelopeDepthMm": concept.envelope_depth_mm,
            "cutouts": [c.model_dump(by_alias=True) for c in concept.cutouts],
            "facade": [w.model_dump(mode="json", by_alias=True) for w in concept.facade],
            "relationships": [
                r.model_dump(mode="json", by_alias=True) for r in concept.relationships
            ],
            "offen": points,
        }
        for concept, points in items
    ]
    return (
        "Du prüfst jetzt als kritischer Kollege. Der Server hat aus deinen Ideen Grundrisse "
        "gebaut und jede Anforderung daran geprüft. Bei den folgenden Ideen ist etwas offen "
        "(Feld „offen“):\n"
        + json.dumps(ideas, ensure_ascii=False, separators=(",", ":"))
        + "\nÜberarbeite jede dieser Ideen genau einmal so, dass ihre offenen Punkte erfüllt "
        "werden, ohne dass bereits Erfülltes verloren geht. Ändere nur, was dafür nötig ist: "
        "Hüllenmaße, Aussparungen, Fassadenwünsche und Beziehungen. Ein Raum ohne Außenwand "
        "braucht einen Fassadenwunsch oder eine schlankere Hülle; Räume, die nebeneinander liegen "
        "sollen, brauchen eine Beziehung. Behalte den Titel jeder Idee Buchstabe für Buchstabe "
        "bei und gib jede Idee genau einmal zurück, ohne das Feld „offen“.\n"
        f"Antwortformat (JSON):\n{_CONCEPT_SCHEMA}\n{_RULES}"
    )
