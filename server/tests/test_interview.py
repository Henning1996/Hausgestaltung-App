"""Rat am Kapitelende: KI-Antwort prüfen und über die Schnittstelle ausliefern."""

import json

import pytest

from hausplaner.interview import AdviceError, AdviceRequest, advice_prompt, parse_advice
from tests.test_api_refine import AUTH, FakeAI, client

REQUEST = {
    "chapter": "Euer Alltag",
    "answers": [
        {"question": "Arbeitet jemand von zu Hause?", "answers": ["Regelmäßig"], "note": "viele Videocalls"},
        {"question": "Braucht ein Hobby eigenen Platz?", "answers": []},
    ],
    "rooms": [
        {"name": "Wohnen/Essen", "type": "living", "areaM2": 34, "storey": 0},
        {"name": "Küche", "type": "kitchen", "areaM2": 10, "storey": 0},
        {"name": "Arbeiten", "type": "office", "areaM2": 9, "storey": 0},
        {"name": "Hauswirtschaft", "type": "utility", "areaM2": 8, "storey": 0},
    ],
    "storeys": 2,
    "site": "Grundstück 19 × 25 m, Straße im Süden.",
}
ANSWER = {
    "text": "  Bei vielen Videocalls   braucht das Arbeitszimmer eine Tür und Abstand zum Wohnen. ",
    "suggestions": [
        {"title": "Speisekammer", "reason": "Vorräte direkt an der Küche.", "action": "add_room",
         "roomName": "Speisekammer", "roomType": "storage", "areaM2": 3.2, "storey": 0},
        {"title": "Größeres Büro", "reason": "Platz für zwei Bildschirme.", "action": "resize_room",
         "roomName": "Arbeiten", "areaM2": 11},
        {"title": "Zu viel", "reason": "Dritter Vorschlag.", "action": "wish", "wish": "x"},
    ],
}


def req() -> AdviceRequest:
    return AdviceRequest.model_validate(REQUEST)


def test_prompt_contains_answers_rooms_and_rules():
    text = advice_prompt(req())
    assert "Euer Alltag" in text and "viele Videocalls" in text
    assert '"name":"Arbeiten"' in text and "Straße im Süden" in text
    assert "add_room" in text and "stairs" not in text and "garage" not in text


def test_parse_keeps_at_most_two_checked_suggestions():
    text, suggestions = parse_advice(ANSWER, req())
    assert text == "Bei vielen Videocalls braucht das Arbeitszimmer eine Tür und Abstand zum Wohnen."
    assert [s.action for s in suggestions] == ["add_room", "resize_room"]
    assert suggestions[0].area_m2 == 3.0 and suggestions[0].room_type == "storage"
    assert suggestions[1].room_name == "Arbeiten" and suggestions[1].area_m2 == 11


@pytest.mark.parametrize("bad", [
    {"action": "add_room", "roomName": "Küche", "roomType": "kitchen", "areaM2": 10},      # gibt es schon
    {"action": "add_room", "roomName": "Garage", "roomType": "garage", "areaM2": 20},      # legt die App an
    {"action": "add_room", "roomName": "Saal", "roomType": "other", "areaM2": 80},         # zu groß
    {"action": "resize_room", "roomName": "Gibt es nicht", "areaM2": 10},
    {"action": "resize_room", "roomName": "Arbeiten", "areaM2": 30},                       # mehr als +60 %
    {"action": "resize_room", "roomName": "Arbeiten", "areaM2": 9},                        # keine Änderung
    {"action": "remove_room", "roomName": "Küche"},                                        # unverzichtbar
    {"action": "wish", "wish": "  "},
    {"action": "tanzen"},
])
def test_parse_drops_unusable_suggestions(bad):
    data = {"text": "Rat.", "suggestions": [{"title": "t", "reason": "r", **bad}]}
    assert parse_advice(data, req())[1] == []


def test_parse_accepts_remove_and_wish_and_fixes_storey():
    data = {"text": "Rat.", "suggestions": [
        {"title": "Ohne HWR", "reason": "r", "action": "remove_room", "roomName": "Hauswirtschaft"},
        {"title": "Blick", "reason": "r", "action": "wish", "wish": "Küche mit Blick in den Garten."},
    ]}
    assert [s.action for s in parse_advice(data, req())[1]] == ["remove_room", "wish"]
    one = REQUEST | {"storeys": 1}
    data = {"text": "Rat.", "suggestions": [{"title": "t", "reason": "r", "action": "add_room",
            "roomName": "Hobby", "roomType": "quatsch", "areaM2": 10, "storey": 1}]}
    s = parse_advice(data, AdviceRequest.model_validate(one))[1][0]
    assert (s.storey, s.room_type) == (0, "other")


def test_parse_without_text_is_an_error():
    with pytest.raises(AdviceError):
        parse_advice({"suggestions": []}, req())


def test_api_returns_text_and_suggestions():
    ai = FakeAI("```json\n" + json.dumps(ANSWER) + "\n```")
    r = client(ai).post("/v1/interview/advice", json=REQUEST, headers=AUTH)
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["text"].startswith("Bei vielen Videocalls")
    assert body["suggestions"][0] == {
        "title": "Speisekammer", "reason": "Vorräte direkt an der Küche.", "action": "add_room",
        "roomName": "Speisekammer", "roomType": "storage", "areaM2": 3.0, "storey": 0,
    }
    assert body["usage"]["provider"] == "fake"
    assert "ihr" in ai.calls[0]["system"]


def test_api_errors_are_clean():
    assert client(None).post("/v1/interview/advice", json=REQUEST, headers=AUTH).status_code == 503
    assert client(FakeAI("kein json")).post(
        "/v1/interview/advice", json=REQUEST, headers=AUTH).status_code == 502
    assert client(FakeAI("{}")).post(
        "/v1/interview/advice", json=REQUEST | {"chapter": ""}, headers=AUTH).status_code in (400, 422)
    assert client(FakeAI("{}")).post("/v1/interview/advice", json=REQUEST).status_code == 401
