"""Ein Haus, dem das Obergeschoss fehlt, wird nicht als Vorschlag gezeigt."""

from hausplaner import main as main_mod
from hausplaner.main import UPPER_LOST, UPPER_MISSING, _lacks_upper, _open_points, _score
from hausplaner.model.schema import Layout, PlacedRoom
from tests.test_api_refine import client as refine_client
from tests.test_api_refine import post as refine_post
from tests.test_critic import _result
from tests.test_upper_storey import _program


def _layout(*storeys: int) -> Layout:
    return Layout(rooms=[
        PlacedRoom(id=f"r{i}", x_mm=0, y_mm=0, width_mm=3000, depth_mm=3000, storey=s)
        for i, s in enumerate(storeys)
    ])


def test_lacks_upper_only_when_upper_rooms_are_wanted_and_missing():
    assert _lacks_upper(_program(upper=True), _layout(0, 0)) is True
    assert _lacks_upper(_program(upper=True), _layout(0, 1)) is False
    assert _lacks_upper(_program(upper=False), _layout(0, 0)) is False


def test_missing_upper_storey_is_an_open_point_and_scores_lower():
    whole = _result([True, False])
    broken = _result([True, True]).model_copy(update={"complete": False, "message": "Zu wenig Platz."})
    assert _open_points(broken) == [f"{UPPER_MISSING} Zu wenig Platz."]
    assert _score(whole) > _score(broken)


def test_refine_without_upper_storey_keeps_the_old_state(monkeypatch):
    calls = []

    def no_upper(program, cand, **kwargs):
        calls.append(kwargs["time_limit_s"])
        return cand, "Oben ist zu wenig Platz."

    monkeypatch.setattr(main_mod, "add_upper", no_upper)
    monkeypatch.setattr(main_mod, "_lacks_upper", lambda program, layout: True)
    r = refine_post(refine_client(None))
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["candidates"] == []
    assert body["status"] == "INFEASIBLE"
    assert body["message"] == f"Oben ist zu wenig Platz. {UPPER_LOST}"
    # Je Vorschlag ein zweiter Versuch mit doppelter Zeit.
    assert calls[:2] == [main_mod.UPPER_SOLVE_S, 2 * main_mod.UPPER_SOLVE_S]


def test_refine_retries_the_upper_storey_once(monkeypatch):
    calls, answers = [], [True]

    def upper(program, cand, **kwargs):
        calls.append(kwargs["time_limit_s"])
        return cand, ""

    monkeypatch.setattr(main_mod, "add_upper", upper)
    monkeypatch.setattr(main_mod, "_lacks_upper", lambda program, layout: answers.pop() if answers else False)
    body = refine_post(refine_client(None)).json()
    assert body["status"] == "OK"
    assert len(calls) == len(body["candidates"]) + 1
    assert calls[1] == 2 * main_mod.UPPER_SOLVE_S
