"""Budgetstufen: Wie viele Ecken kann sich das Haus leisten?"""

import pytest

from hausplaner.ai import prompts
from hausplaner.engine.budget import BudgetTier, form_limits
from hausplaner.engine.concept import Concept, ConceptError, resolve
from hausplaner.engine.validate import CheckStatus, validate
from hausplaner.model.schema import Layout, PlacedRoom, RoomProgram


def program(budget: float | None, area: float = 100) -> RoomProgram:
    data = {
        "schemaVersion": "1.0",
        "plot": {"widthMm": 30000, "depthMm": 30000},
        "envelope": {"xMm": 5000, "yMm": 5000, "widthMm": 12000, "depthMm": 10000},
        "rooms": [
            {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": area * 0.6},
            {"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": area * 0.4},
        ],
    }
    if budget is not None:
        data["budgetEur"] = budget
    return RoomProgram.model_validate(data)


def test_no_budget_means_no_restriction():
    limits = form_limits(program(None))
    assert limits.tier is None and limits.max_cutouts == 2


@pytest.mark.parametrize(
    ("budget", "tier", "cutouts"),
    [(250_000, BudgetTier.TIGHT, 0), (330_000, BudgetTier.NORMAL, 1), (600_000, BudgetTier.GENEROUS, 2)],
)
def test_tiers_follow_budget_per_square_metre(budget, tier, cutouts):
    limits = form_limits(program(budget))  # 100 m² Wohnfläche
    assert limits.tier == tier and limits.max_cutouts == cutouts


def test_envelope_area_window_follows_room_area():
    limits = form_limits(program(None, area=80))
    assert limits.min_envelope_m2 == 80 and limits.max_envelope_m2 == 92


def concept(**over) -> Concept:
    base = {"title": "Idee", "idea": "x", "envelopeWidthMm": 10000, "envelopeDepthMm": 10000}
    return Concept.model_validate({**base, **over})


L_CUTOUT = {"xMm": 5000, "yMm": 0, "widthMm": 5000, "depthMm": 5000}


def test_resolve_rejects_cutout_that_budget_cannot_pay():
    with pytest.raises(ConceptError, match="Budget"):
        resolve(concept(cutouts=[L_CUTOUT]), program(250_000), anchor=program(250_000).envelope, keep_position=False)
    resolve(concept(cutouts=[L_CUTOUT]), program(330_000), anchor=program(330_000).envelope, keep_position=False)


def test_resolve_rejects_envelope_much_larger_than_rooms():
    p = program(None, area=60)  # Hülle 10 × 10 = 100 m² für 60 m² Räume
    with pytest.raises(ConceptError, match="zu groß"):
        resolve(concept(), p, anchor=p.envelope, keep_position=False)


def test_validator_warns_when_outline_has_more_corners_than_budget_allows():
    p = program(100_000, area=40)  # 1875 €/m²: knapp, also höchstens 4 Ecken
    layout = Layout(rooms=[
        PlacedRoom(id="wohnen", x_mm=0, y_mm=0, width_mm=6000, depth_mm=4000),
        PlacedRoom(id="kueche", x_mm=0, y_mm=4000, width_mm=4000, depth_mm=4000),
    ])
    states = [r.status for r in validate(p, layout).results if r.rule_id == "cost.corners"]
    assert states == [CheckStatus.WARNING]


def test_prompt_block_states_budget_tier_and_form_limits():
    block = prompts.program_block(program(250_000), "")
    assert '"budgetStufe":"knapp"' in block
    assert '"maxAussparungen":0' in block
    assert '"huellflaecheM2":[100,115]' in block


def test_concepts_prompt_does_not_demand_exotic_house_shapes():
    text = prompts.concepts_prompt(4, "")
    assert "verschiedene Hausformen" not in text and "Winkel" not in text
    assert "Nur wenn formvorgaben.formen „U-Form“ nennt" in text  # U-Form nur auf Wunsch
    assert "Nie ein Innenhof" in text
    assert "zusammenhängen" in text
