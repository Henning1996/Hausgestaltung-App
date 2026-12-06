import copy

import pytest
from pydantic import ValidationError

from hausplaner.model.schema import Rect, RoomProgram

BASE = {
    "schemaVersion": "1.0",
    "plot": {"widthMm": 20000, "depthMm": 30000, "northDegrees": 0},
    "envelope": {"xMm": 3000, "yMm": 3000, "widthMm": 12000, "depthMm": 9000},
    "rooms": [
        {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 30,
         "minWidthMm": 3500},
        {"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": 12},
    ],
    "relationships": [
        {"from": "wohnen", "to": "kueche", "type": "open_connection",
         "priority": "required"}
    ],
}


def data():
    return copy.deepcopy(BASE)


def test_parses_camel_case_json():
    program = RoomProgram.model_validate(data())
    assert program.relationships[0].from_id == "wohnen"
    assert program.relationships[0].to_id == "kueche"
    assert program.rooms[0].target_area_m2 == 30
    assert program.rooms[0].min_width_mm == 3500
    assert program.rooms[1].area_tolerance_pct == 10
    assert program.schema_version == "1.0"


def test_rect_area():
    r = Rect(x_mm=0, y_mm=0, width_mm=4000, depth_mm=3500)
    assert r.area_m2 == 14.0
    assert r.right == 4000
    assert r.bottom == 3500


def test_duplicate_ids_rejected():
    d = data()
    d["rooms"][1]["id"] = "wohnen"
    d["relationships"] = []
    with pytest.raises(ValidationError, match="wohnen"):
        RoomProgram.model_validate(d)


def test_relationship_to_unknown_room_rejected():
    d = data()
    d["relationships"][0]["to"] = "garage"
    with pytest.raises(ValidationError, match="garage"):
        RoomProgram.model_validate(d)


def test_relationship_to_self_rejected():
    d = data()
    d["relationships"][0]["to"] = "wohnen"
    with pytest.raises(ValidationError, match="wohnen"):
        RoomProgram.model_validate(d)


def test_envelope_outside_plot_rejected():
    d = data()
    d["envelope"]["widthMm"] = 19000
    with pytest.raises(ValidationError, match="Grundstück"):
        RoomProgram.model_validate(d)


def test_invalid_id_and_unknown_field_rejected():
    d = data()
    d["rooms"][0]["id"] = "Wohnen 1"
    d["relationships"] = []
    with pytest.raises(ValidationError):
        RoomProgram.model_validate(d)
    d = data()
    d["foo"] = 1
    with pytest.raises(ValidationError):
        RoomProgram.model_validate(d)
