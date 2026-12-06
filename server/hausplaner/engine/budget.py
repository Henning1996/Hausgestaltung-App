"""Budgetstufen: Jede Ecke und jede Aussparung macht ein Haus teurer (Fundament, Dach, Wand).
Je knapper das Budget je Quadratmeter, desto einfacher muss die Hausform sein."""

from dataclasses import dataclass
from enum import StrEnum

from hausplaner.model.schema import HouseShape, RoomProgram

# Anteil des Gesamtbudgets, der ins Haus selbst geht (der Rest: Außenanlagen, Nebenkosten).
HOUSE_SHARE = 0.75
# Grenzen in Euro je Quadratmeter Wohnfläche (nach Abzug von HOUSE_SHARE).
TIGHT_BELOW_EUR_M2 = 2400
NORMAL_BELOW_EUR_M2 = 3500
# Die Hülle darf höchstens so viel größer sein als die Räume zusammen (Wände, Rastermaß).
ENVELOPE_RESERVE = 1.15
# Beim Prüfen von KI-Ideen etwas Spielraum über ENVELOPE_RESERVE hinaus.
ENVELOPE_REJECT_ABOVE = 1.25


class BudgetTier(StrEnum):
    TIGHT = "knapp"
    NORMAL = "mittel"
    GENEROUS = "großzügig"


_TIER_RULES = {
    BudgetTier.TIGHT: (0, 4),
    BudgetTier.NORMAL: (1, 6),
    BudgetTier.GENEROUS: (2, 8),
}


@dataclass(frozen=True)
class FormLimits:
    tier: BudgetTier | None
    euro_per_m2: float | None
    max_cutouts: int
    max_corners: int
    min_envelope_m2: float
    max_envelope_m2: float


def ground_area_m2(program: RoomProgram) -> float:
    return sum(r.target_area_m2 for r in program.rooms if r.storey == 0)


def form_limits(program: RoomProgram) -> FormLimits:
    tier = euro_per_m2 = None
    total = sum(r.target_area_m2 for r in program.rooms)
    if program.budget_eur and total > 0:
        euro_per_m2 = program.budget_eur * HOUSE_SHARE / total
        tier = (
            BudgetTier.TIGHT
            if euro_per_m2 < TIGHT_BELOW_EUR_M2
            else BudgetTier.NORMAL
            if euro_per_m2 < NORMAL_BELOW_EUR_M2
            else BudgetTier.GENEROUS
        )
    max_cutouts, max_corners = _TIER_RULES[tier or BudgetTier.GENEROUS]
    if program.shapes:
        # Die Bauherren haben die Form gewählt: Das gilt, auch wenn das Budget knapp ist.
        max_cutouts = 0 if set(program.shapes) == {HouseShape.RECTANGLE} else 1
    ground = ground_area_m2(program)
    return FormLimits(
        tier=tier,
        euro_per_m2=euro_per_m2,
        max_cutouts=max_cutouts,
        max_corners=max_corners,
        min_envelope_m2=ground,
        max_envelope_m2=round(ground * ENVELOPE_RESERVE, 2),
    )
