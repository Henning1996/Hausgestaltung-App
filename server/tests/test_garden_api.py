"""Grundstückskonzepte: KI-Antwort prüfen, platzieren, über die Schnittstelle ausliefern."""

import json

from hausplaner.site.garden_ai import GardenError, garden_prompt, parse_drafts
from hausplaner.site.plants import BY_ID, PLANTS
from tests.test_api_refine import AUTH, FakeAI, client
from tests.test_garden import site

import pytest

ANSWER = {"concepts": [
    {"title": "Sonnengarten", "idea": "Terrasse im Norden am Wohnen, Pool daneben.",
     "elements": [
         {"kind": "terrace", "name": "Sonnenterrasse", "size": "medium", "side": "N", "roomId": "wohnen"},
         {"kind": "pool", "name": "Pool", "side": "N"},
         {"kind": "ufo", "name": "Quatsch"},
         {"kind": "bed", "name": "Gemüse", "size": "riesig", "side": "X", "roomId": "gibt-es-nicht"},
     ],
     "hedges": ["N", "Q", "N"], "plants": ["hainbuche", "erfunden", "lavendel", "hainbuche"],
     "tips": ["Holzdeck in Lärche.", 7]},
    {"title": "", "idea": "ohne Titel", "elements": [{"kind": "terrace"}]},
    {"title": "Leer", "idea": "nichts", "elements": []},
]}
SITE_JSON = site().model_dump(mode="json", by_alias=True)


def post(c, **extra):
    body = {"site": SITE_JSON, "wishes": ["Pool", "Viel Grün"], "style": "Natürlich", **extra}
    return c.post("/v1/site/concepts", json=body, headers=AUTH)


def test_plant_list_is_consistent():
    assert len(BY_ID) == len(PLANTS) >= 30
    assert {p.care for p in PLANTS} <= {"gering", "mittel", "hoch"}
    assert any(p.type == "Hecke" and p.native for p in PLANTS)


def test_parse_keeps_good_parts_and_drops_the_rest():
    drafts, dropped = parse_drafts(ANSWER, site())
    assert [d.title for d in drafts] == ["Sonnengarten"]
    assert dropped == ["ohne Titel", "Leer"]
    d = drafts[0]
    assert [e.kind for e in d.elements] == ["terrace", "pool", "bed"]
    bed = d.elements[2]
    assert (bed.size, bed.side, bed.room_id) == ("medium", None, None)
    assert d.hedges == ["N"] and d.plants == ["hainbuche", "lavendel"]
    assert d.tips == ["Holzdeck in Lärche."]


def test_parse_without_concepts_is_an_error():
    for bad in ({}, {"concepts": "nein"}, {"concepts": [{"title": "x"}]}):
        with pytest.raises(GardenError):
            parse_drafts(bad, site())


def test_prompt_describes_site_wishes_and_plants_without_coordinates():
    text = garden_prompt(site(), ["Pool", "2 Terrassen"], "Modern-klar", "Bitte eine Außendusche.", 3)
    assert "Emsdetten" in text and '"strasse":"S"' in text
    assert '"freierStreifenM":{"N":8.0,"S":7.5,"W":5.0,"E":5.0}' in text
    assert '"id":"wohnen"' in text and '"hainbuche"' in text
    assert "2 Terrassen" in text and "Modern-klar" in text and "Außendusche" in text
    assert "xMm" not in text


def test_concepts_endpoint_places_and_reports():
    ai = FakeAI(json.dumps(ANSWER))
    r = post(client(ai))
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["dropped"] == ["ohne Titel", "Leer"]
    (concept,) = body["concepts"]
    assert concept["title"] == "Sonnengarten"
    kinds = [p["kind"] for p in concept["result"]["placed"]]
    assert kinds == ["terrace", "pool", "bed"]
    assert concept["result"]["placed"][0]["rect"]["yMm"] + concept["result"]["placed"][0]["rect"]["depthMm"] == 8000
    assert concept["hedges"] == ["top"]
    assert [p["id"] for p in concept["plants"]] == ["hainbuche", "lavendel"]
    assert concept["plants"][0]["botanical"] == "Carpinus betulus"
    assert 0 < concept["result"]["metrics"]["sealedShare"] < 1
    assert body["usage"]["provider"] == "fake"
    assert "Pool" in ai.calls[0]["prompt"]


def test_concepts_endpoint_errors():
    assert post(client(None)).status_code == 503
    assert post(client(FakeAI("kein json"))).status_code == 502
    assert post(client(FakeAI(json.dumps(ANSWER))), count=9).status_code == 422
    assert client(FakeAI("x")).post("/v1/site/concepts", json={"site": SITE_JSON}).status_code == 401


def test_garden_uses_the_provider_configured_for_concepts():
    from hausplaner.main import create_app
    from hausplaner.settings import Settings
    from fastapi.testclient import TestClient

    good, other = FakeAI(json.dumps(ANSWER)), FakeAI(json.dumps(ANSWER))
    env = {"APP_TOKEN": "geheim", "TASK_CONCEPTS_PROVIDER": "zweiter"}
    c = TestClient(create_app(Settings.from_env(env), {"erster": other, "zweiter": good}))
    assert post(c).status_code == 200
    assert len(good.calls) == 1 and other.calls == []
