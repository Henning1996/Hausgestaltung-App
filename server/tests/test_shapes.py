"""Gewünschte Hausformen (Mehrfachauswahl): Rechteck, L-Form, U-Form."""

import pytest

from hausplaner.ai import prompts
from hausplaner.engine.budget import form_limits
from hausplaner.engine.concept import ConceptError, resolve, shape_of
from hausplaner.model.schema import HouseShape
from tests.test_budget import L_CUTOUT, concept, program

U_CUTOUT = {"xMm": 3500, "yMm": 0, "widthMm": 3000, "depthMm": 4000}


def shaped(shapes, budget=None):
    return program(budget).model_copy(update={"shapes": [HouseShape(s) for s in shapes]})


def _resolve(c, p):
    return resolve(c, p, anchor=p.envelope, keep_position=False)


def test_shape_of_concepts():
    p = program(None)
    assert shape_of(_resolve(concept(), p)) == HouseShape.RECTANGLE
    assert shape_of(_resolve(concept(cutouts=[L_CUTOUT]), p)) == HouseShape.L


def test_program_accepts_shapes_and_defaults_to_none():
    assert program(None).shapes == []
    assert shaped(["rectangle", "l", "u"]).shapes == [HouseShape.RECTANGLE, HouseShape.L, HouseShape.U]


def test_only_rectangles_when_rectangle_is_chosen():
    p = shaped(["rectangle"])
    _resolve(concept(), p)
    with pytest.raises(ConceptError, match="gewünschten Formen"):
        _resolve(concept(cutouts=[L_CUTOUT]), p)


def test_chosen_l_shape_wins_over_tight_budget_and_excludes_rectangles():
    p = shaped(["l"], budget=250_000)
    _resolve(concept(cutouts=[L_CUTOUT]), p)
    with pytest.raises(ConceptError, match="gewünschten Formen"):
        _resolve(concept(), p)


def test_u_shape_only_when_chosen():
    with pytest.raises(ConceptError, match="Ecke"):
        _resolve(concept(cutouts=[U_CUTOUT]), program(None))
    resolved = _resolve(concept(cutouts=[U_CUTOUT]), shaped(["u"]))
    assert shape_of(resolved) == HouseShape.U
    with pytest.raises(ConceptError, match="gewünschten Formen"):
        _resolve(concept(cutouts=[U_CUTOUT]), shaped(["l"]))


def test_inner_courtyard_is_never_a_u_shape():
    hole = {"xMm": 3500, "yMm": 3000, "widthMm": 3000, "depthMm": 3000}
    with pytest.raises(ConceptError):
        _resolve(concept(cutouts=[hole]), shaped(["u"]))


def test_form_limits_follow_chosen_shapes():
    assert form_limits(shaped(["rectangle"], budget=900_000)).max_cutouts == 0
    assert form_limits(shaped(["l"], budget=250_000)).max_cutouts == 1
    assert form_limits(shaped(["rectangle", "u"], budget=250_000)).max_cutouts == 1


def test_prompt_names_chosen_shapes():
    block = prompts.program_block(shaped(["rectangle", "l"]), "")
    assert '"formen":["Rechteck","L-Form"]' in block
    text = prompts.concepts_prompt(4, "")
    assert "formvorgaben.formen" in text
    assert "formen" not in prompts.program_block(program(None), "")
