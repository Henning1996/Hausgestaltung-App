"""Architekten-Interview: kurzer Rat der KI am Ende eines Kapitels.

Die KI bekommt Fragen, Antworten und die bisherige Raumliste und liefert zwei bis drei Sätze
Einschätzung sowie höchstens zwei Vorschläge. Jeder Vorschlag ist eine geprüfte, eindeutige
Änderung (Raum dazu, Raum größer/kleiner, Raum weg, Wunsch merken) – nichts Erfundenes.
"""

import json
from typing import Literal

from pydantic import Field

from hausplaner.model.schema import ApiModel, RoomType, Usage

MAX_SUGGESTIONS = 2
MAX_TEXT_CHARS = 600
MAX_REASON_CHARS = 260
MAX_WISH_CHARS = 260
# Diese Räume schlägt die KI nicht vor und streicht sie nicht: Die App legt sie selbst an
# bzw. ohne sie gibt es kein Haus.
_NOT_ADDABLE = {RoomType.STAIRS, RoomType.GARAGE}
_NOT_REMOVABLE = {RoomType.LIVING, RoomType.KITCHEN, RoomType.HALLWAY, RoomType.STAIRS,
                  RoomType.GARAGE}

SYSTEM = (
    "Du bist ein erfahrener Architekt für Einfamilienhäuser in Deutschland und führst das "
    "Erstgespräch mit Bauherren. Du sprichst sie mit „ihr“ an, in einfachen Worten, ohne "
    "Fachbegriffe. Antworte ausschließlich mit JSON, ohne Text davor oder danach."
)


class AdviceAnswer(ApiModel):
    question: str = Field(max_length=200)
    answers: list[str] = Field(default=[], max_length=8)
    note: str = Field(default="", max_length=400)


class AdviceRoom(ApiModel):
    name: str = Field(min_length=1, max_length=60)
    type: RoomType = RoomType.OTHER
    area_m2: float = Field(gt=0, le=200)
    storey: int = Field(default=0, ge=0, le=1)


class AdviceRequest(ApiModel):
    chapter: str = Field(min_length=1, max_length=60)
    answers: list[AdviceAnswer] = Field(max_length=12)
    rooms: list[AdviceRoom] = Field(default=[], max_length=30)
    storeys: int = Field(default=1, ge=1, le=2)
    # Kurzbeschreibung des Grundstücks (Maße, Norden, Straße), von der App erzeugt.
    site: str = Field(default="", max_length=600)
    provider: str | None = None


class Suggestion(ApiModel):
    title: str
    reason: str
    action: Literal["add_room", "resize_room", "remove_room", "wish"]
    room_name: str | None = None
    room_type: RoomType | None = None
    area_m2: float | None = None
    storey: int | None = None
    wish: str | None = None


class AdviceResponse(ApiModel):
    text: str
    suggestions: list[Suggestion]
    usage: Usage


class AdviceError(ValueError):
    pass


def advice_prompt(req: AdviceRequest) -> str:
    answers = [
        {"frage": a.question, "antwort": a.answers, **({"notiz": a.note} if a.note.strip() else {})}
        for a in req.answers
    ]
    rooms = [
        {"name": r.name, "art": r.type.value, "m2": r.area_m2, "geschoss": r.storey}
        for r in req.rooms
    ]
    addable = ", ".join(t.value for t in RoomType if t not in _NOT_ADDABLE)
    return "\n".join([
        f"Kapitel des Gesprächs: {req.chapter}",
        f"Grundstück: {req.site.strip() or 'keine Angaben'}",
        f"Geschosse: {req.storeys}",
        "Antworten der Bauherren: " + json.dumps(answers, ensure_ascii=False, separators=(",", ":")),
        "Bisher geplante Räume: " + json.dumps(rooms, ensure_ascii=False, separators=(",", ":")),
        "",
        "Gib eine kurze Einschätzung zu diesem Kapitel (2 bis 3 Sätze, zusammen höchstens 350 "
        "Zeichen; title höchstens 40, reason und wish je höchstens 150 Zeichen; konkret auf die Antworten "
        "bezogen, kein Lob, keine Wiederholung der Antworten) und höchstens 2 Vorschläge, die ein "
        "guter Architekt hier machen würde. Schlage nur etwas vor, das wirklich aus den Antworten "
        "folgt – lieber keinen Vorschlag als einen beliebigen. Bedenke die Kosten: Jeder "
        "Quadratmeter kostet rund 3.000 €.",
        "",
        "Antwortformat:",
        '{"text":"…","suggestions":[{"title":"kurz","reason":"ein Satz warum","action":"…", …}]}',
        "Erlaubte Vorschläge (action):",
        f'- "add_room": neuer Raum. Felder roomName, roomType ({addable}), areaM2, storey (0 oder 1).',
        '- "resize_room": vorhandenen Raum größer oder kleiner. Felder roomName (genau wie in der '
        "Liste), areaM2.",
        '- "remove_room": vorhandenen Raum streichen. Feld roomName.',
        '- "wish": etwas, das beim Entwerfen beachtet werden soll (Lage, Blick, Verbindung von '
        "Räumen, Garten). Feld wish, ein Satz.",
    ])


def _text(value: object, limit: int) -> str:
    return " ".join(value.split())[:limit] if isinstance(value, str) else ""


def _half(value: object) -> float | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    return round(float(value) * 2) / 2


def parse_advice(data: dict, req: AdviceRequest) -> tuple[str, list[Suggestion]]:
    """Prüft die KI-Antwort. Unbrauchbare Vorschläge fallen weg; ohne Text ist es ein Fehler."""
    text = _text(data.get("text"), MAX_TEXT_CHARS)
    if not text:
        raise AdviceError("Die KI hat keinen Rat geliefert.")
    by_name = {r.name: r for r in req.rooms}
    out: list[Suggestion] = []
    raw = data.get("suggestions")
    for item in raw if isinstance(raw, list) else []:
        if len(out) >= MAX_SUGGESTIONS:
            break
        if not isinstance(item, dict):
            continue
        title, reason = _text(item.get("title"), 80), _text(item.get("reason"), MAX_REASON_CHARS)
        action, name = item.get("action"), _text(item.get("roomName"), 60)
        area = _half(item.get("areaM2"))
        if not title or not reason:
            continue
        if action == "add_room":
            try:
                kind = RoomType(item.get("roomType"))
            except ValueError:
                kind = RoomType.OTHER
            storey = item.get("storey")
            storey = storey if storey in (0, 1) and storey < req.storeys else 0
            if not name or name in by_name or kind in _NOT_ADDABLE or area is None \
                    or not 3 <= area <= 40:
                continue
            out.append(Suggestion(title=title, reason=reason, action="add_room", room_name=name,
                                  room_type=kind, area_m2=area, storey=storey))
        elif action == "resize_room":
            room = by_name.get(name)
            if room is None or area is None or area == room.area_m2 \
                    or not max(2.0, room.area_m2 * 0.5) <= area <= min(60.0, room.area_m2 * 1.6):
                continue
            out.append(Suggestion(title=title, reason=reason, action="resize_room",
                                  room_name=name, area_m2=area))
        elif action == "remove_room":
            room = by_name.get(name)
            if room is None or room.type in _NOT_REMOVABLE:
                continue
            out.append(Suggestion(title=title, reason=reason, action="remove_room", room_name=name))
        elif action == "wish":
            wish = _text(item.get("wish"), MAX_WISH_CHARS)
            if wish:
                out.append(Suggestion(title=title, reason=reason, action="wish", wish=wish))
    return text, out
