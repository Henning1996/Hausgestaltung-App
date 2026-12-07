"""Kritiker-Durchgang: Ideen mit offenen Punkten gehen einmal zurück an die KI."""

import json

import pytest

from hausplaner import main as main_mod
from hausplaner.ai.prompts import critic_prompt
from hausplaner.ai.providers import Completion, ProviderError
from hausplaner.engine.concept import Concept
from hausplaner.main import ConceptResult, _open_points, _score
from hausplaner.model.schema import Rect
from hausplaner.engine.solver import SolveStatus
from hausplaner.site.wishes import WishResult
from tests.test_api_concepts import FOUR, PROGRAM, client, concept, post


class ScriptedAI:
    """Antwortet der Reihe nach mit den vorgegebenen Texten (oder wirft die vorgegebene Ausnahme)."""

    id = "fake"
    label = "fake"
    model = "fake-model"

    def __init__(self, *answers):
        self.answers = list(answers)
        self.calls: list[dict] = []

    async def complete(self, system, prompt, cache_prefix=None) -> Completion:
        self.calls.append({"system": system, "prompt": prompt, "cache_prefix": cache_prefix})
        answer = self.answers[min(len(self.calls), len(self.answers)) - 1]
        if isinstance(answer, Exception):
            raise answer
        return Completion(text=answer, model=self.model, input_tokens=100, output_tokens=50)


@pytest.fixture
def critic(monkeypatch):
    monkeypatch.setattr(main_mod, "CRITIC_ROUNDS", 1)


def _result(met: list[bool | None], must: bool = False, candidate: bool = True) -> ConceptResult:
    c = Concept.model_validate(concept(1))
    rect = Rect(x_mm=0, y_mm=0, width_mm=1000, depth_mm=1000)
    wishes = [
        WishResult(id=f"w{i}", label=f"Wunsch {i}", must=must, met=m, reason="zu weit weg")
        for i, m in enumerate(met)
    ]
    r = ConceptResult(concept=c, status=SolveStatus.OK, candidate=None, message="Kein Platz.",
                      envelope=rect, cutouts=[], wishes=wishes)
    return r if not candidate else r.model_copy(update={"candidate": object()})


def test_open_points_lists_unmet_wishes_with_reason():
    assert _open_points(_result([True, False, None])) == ["Wunsch 1 (zu weit weg)"]
    assert _open_points(_result([True, True])) == []
    assert _open_points(_result([], candidate=False)) == ["Kein Platz."]


def test_score_prefers_plan_then_musts_then_count():
    assert _score(_result([True, True])) > _score(_result([True, False]))
    assert _score(_result([False])) > _score(_result([True], candidate=False))
    assert _score(_result([True, True, False])) > _score(_result([False], must=True))


def test_critic_prompt_names_open_points_and_keeps_titles():
    c = Concept.model_validate(concept(7))
    text = critic_prompt([(c, ["Küche neben Essen (liegen getrennt)"])])
    assert "Idee 7" in text
    assert "Küche neben Essen (liegen getrennt)" in text
    assert "Titel" in text and "concepts" in text


def _flawed_first(body: dict) -> bool:
    return any(w["met"] is False for r in body["results"] for w in r["wishes"])


def test_without_open_points_there_is_no_second_call(critic, monkeypatch):
    monkeypatch.setattr(main_mod, "_open_points", lambda r: [])
    ai = ScriptedAI(json.dumps(FOUR))
    assert post(client(ai)).status_code == 200
    assert len(ai.calls) == 1


def test_critic_asks_once_and_sums_usage(critic, monkeypatch):
    monkeypatch.setattr(main_mod, "_open_points", lambda r: ["Wohnen nach Süden"])
    ai = ScriptedAI(json.dumps(FOUR), json.dumps(FOUR))
    r = post(client(ai))
    assert r.status_code == 200, r.text
    assert len(ai.calls) == 2
    assert "Wohnen nach Süden" in ai.calls[1]["prompt"]
    assert ai.calls[1]["cache_prefix"] == ai.calls[0]["cache_prefix"]
    assert r.json()["usage"]["inputTokens"] == 200
    assert r.json()["usage"]["outputTokens"] == 100


REVISED = {"concepts": [concept(1, 12500, 9500, idea="Überarbeitet.")]}


def _ideas(response) -> dict[str, str]:
    return {res["concept"]["title"]: res["concept"]["idea"] for res in response.json()["results"]}


def test_better_revision_replaces_the_idea(critic, monkeypatch):
    monkeypatch.setattr(main_mod, "_open_points", lambda r: ["etwas"])
    monkeypatch.setattr(main_mod, "_score", lambda r: (r.concept.idea == "Überarbeitet.",))
    ideas = _ideas(post(client(ScriptedAI(json.dumps(FOUR), json.dumps(REVISED)))))
    assert ideas["Idee 1"] == "Überarbeitet."
    assert all(text == "Eine Idee." for title, text in ideas.items() if title != "Idee 1")


def test_worse_revision_is_ignored(critic, monkeypatch):
    monkeypatch.setattr(main_mod, "_open_points", lambda r: ["etwas"])
    monkeypatch.setattr(main_mod, "_score", lambda r: (r.concept.idea != "Überarbeitet.",))
    ideas = _ideas(post(client(ScriptedAI(json.dumps(FOUR), json.dumps(REVISED)))))
    assert ideas["Idee 1"] == "Eine Idee."


@pytest.mark.parametrize("second", [ProviderError("kaputt"), "kein JSON", json.dumps({"concepts": [concept(99)]})])
def test_failed_or_useless_critic_keeps_the_first_results(critic, monkeypatch, second):
    monkeypatch.setattr(main_mod, "_open_points", lambda r: ["etwas"])
    r = post(client(ScriptedAI(json.dumps(FOUR), second)))
    assert r.status_code == 200, r.text
    assert {res["concept"]["title"] for res in r.json()["results"]} <= {f"Idee {i}" for i in range(1, 5)}
    assert len(r.json()["results"]) >= 3


def test_critic_is_skipped_when_time_is_short(critic, monkeypatch):
    monkeypatch.setattr(main_mod, "_open_points", lambda r: ["etwas"])
    monkeypatch.setitem(
        main_mod.TIME_LIMITS, "api", main_mod.TIME_LIMITS["api"]._replace(critic_ai_s=1)
    )
    ai = ScriptedAI(json.dumps(FOUR), json.dumps(FOUR))
    assert post(client(ai)).status_code == 200
    assert len(ai.calls) == 1
