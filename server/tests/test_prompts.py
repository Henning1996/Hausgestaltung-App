import re

from hausplaner.ai import prompts
from hausplaner.model.schema import RelationType


def _named_relation_types(text: str) -> list[str]:
    match = re.search(r"Beziehungstypen:([^;.]*)", text)
    assert match, "Regeln nennen keine Beziehungstypen"
    words = re.findall(r"[a-z_]+", match.group(1))
    return [w for w in words if w not in {"oder", "und"}]


def test_prompt_names_only_valid_relation_types():
    named = _named_relation_types(prompts._RULES)
    assert named
    valid = {t.value for t in RelationType}
    assert set(named) <= valid, set(named) - valid
    assert "separate" not in prompts._RULES


def test_example_relationship_types_are_valid():
    valid = {t.value for t in RelationType}
    for found in re.findall(r'"type": "([a-z_]+)"', prompts._ONE_CONCEPT):
        assert found in valid


def test_sketch_prompt_is_data_only():
    assert prompts.sketch_prompt([]) == ""
    text = prompts.sketch_prompt([("diele", "wohnen"), ("kueche", "wohnen")])
    assert '"skizze":{"nachbarn":[["diele","wohnen"],["kueche","wohnen"]]}' in text
