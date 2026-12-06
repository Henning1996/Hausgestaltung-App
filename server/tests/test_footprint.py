"""Zusammenhang, Lücken und Ecken eines Grundrisses (Geometrie und Prüfung)."""

from hausplaner.engine.geometry import components, footprint_stats, outline_stats
from hausplaner.engine.validate import CheckStatus, validate
from hausplaner.model.schema import Layout, PlacedRoom, Rect, RoomProgram


def room(id: str, x: int, y: int, w: int, d: int, storey: int = 0) -> PlacedRoom:
    return PlacedRoom(id=id, x_mm=x, y_mm=y, width_mm=w, depth_mm=d, storey=storey)


def rect(x: int, y: int, w: int, d: int) -> Rect:
    return Rect(x_mm=x, y_mm=y, width_mm=w, depth_mm=d)


def test_components_one_group_when_walls_touch():
    rooms = [room("a", 0, 0, 4000, 4000), room("b", 4000, 0, 3000, 4000), room("c", 0, 4000, 4000, 3000)]
    assert [sorted(c) for c in components(rooms)] == [["a", "b", "c"]]


def test_components_gap_and_corner_touch_do_not_connect():
    # b steht mit 1 m Abstand daneben, c berührt a nur an der Ecke (Bild „Arbeiten“ und „WC“)
    rooms = [room("a", 0, 0, 4000, 4000), room("b", 6000, 0, 3000, 4000), room("c", 4000, 4000, 2000, 3000)]
    assert sorted(sorted(c) for c in components(rooms)) == [["a"], ["b"], ["c"]]


def test_components_short_shared_wall_is_not_a_connection():
    rooms = [room("a", 0, 0, 4000, 4000), room("b", 4000, 3500, 3000, 3000)]  # nur 500 mm gemeinsam
    assert len(components(rooms)) == 2


def test_components_ignores_other_storeys():
    rooms = [room("a", 0, 0, 4000, 4000), room("b", 4000, 0, 3000, 4000, storey=1)]
    assert len(components(rooms)) == 2


def test_outline_rectangle_has_four_corners():
    perimeter, corners = outline_stats([rect(0, 0, 10000, 8000)])
    assert (perimeter, corners) == (36000, 4)


def test_outline_l_shape_has_six_and_u_shape_eight_corners():
    l_shape = [rect(0, 0, 10000, 4000), rect(0, 4000, 5000, 4000)]
    assert outline_stats(l_shape) == (36000, 6)
    u_shape = [rect(0, 0, 3000, 8000), rect(3000, 5000, 4000, 3000), rect(7000, 0, 3000, 8000)]
    assert outline_stats(u_shape)[1] == 8


def test_outline_diagonal_touch_counts_two_corners_at_that_point():
    assert outline_stats([rect(0, 0, 4000, 4000), rect(4000, 4000, 4000, 4000)])[1] == 8


def test_footprint_reports_enclosed_hole_but_not_open_notch():
    ring = [rect(0, 0, 9000, 3000), rect(0, 6000, 9000, 3000), rect(0, 3000, 3000, 3000), rect(6000, 3000, 3000, 3000)]
    assert footprint_stats(ring).hole_area_mm2 == 3000 * 3000
    l_shape = [rect(0, 0, 10000, 4000), rect(0, 4000, 5000, 4000)]
    assert footprint_stats(l_shape).hole_area_mm2 == 0


def _program() -> RoomProgram:
    return RoomProgram.model_validate({
        "schemaVersion": "1.0",
        "plot": {"widthMm": 20000, "depthMm": 20000},
        "envelope": {"xMm": 0, "yMm": 0, "widthMm": 12000, "depthMm": 10000},
        "rooms": [
            {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 20},
            {"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": 12},
            {"id": "buero", "name": "Büro", "type": "office", "targetAreaM2": 12},
        ],
    })


def _status(report, rule: str) -> list[CheckStatus]:
    return [r.status for r in report.results if r.rule_id == rule]


def test_validator_fails_floating_room():
    layout = Layout(rooms=[room("wohnen", 0, 0, 5000, 4000), room("kueche", 5000, 0, 3000, 4000),
                           room("buero", 9000, 0, 3000, 4000)])  # Büro: 1 m Luft zur Küche
    report = validate(_program(), layout)
    assert CheckStatus.FAIL in _status(report, "layout.connected")
    assert not report.valid
    message = next(r.message for r in report.results if r.rule_id == "layout.connected")
    assert "buero" in message


def test_validator_passes_connected_layout_and_reports_outline():
    layout = Layout(rooms=[room("wohnen", 0, 0, 5000, 4000), room("kueche", 5000, 0, 3000, 4000),
                           room("buero", 0, 4000, 4000, 3000)])
    report = validate(_program(), layout)
    assert _status(report, "layout.connected") == [CheckStatus.PASS]
    assert _status(report, "layout.gaps") == [CheckStatus.PASS]
    assert report.metrics.exterior_corners == 6  # L-Form
    assert report.metrics.exterior_perimeter_m == 30.0


def test_validator_warns_about_enclosed_gap():
    program = RoomProgram.model_validate({
        "schemaVersion": "1.0",
        "plot": {"widthMm": 20000, "depthMm": 20000},
        "envelope": {"xMm": 0, "yMm": 0, "widthMm": 9000, "depthMm": 9000},
        "rooms": [{"id": f"r{i}", "name": f"R{i}", "type": "other", "targetAreaM2": 1} for i in range(4)],
    })
    layout = Layout(rooms=[room("r0", 0, 0, 9000, 3000), room("r1", 0, 6000, 9000, 3000),
                           room("r2", 0, 3000, 3000, 3000), room("r3", 6000, 3000, 3000, 3000)])
    assert CheckStatus.WARNING in _status(validate(program, layout), "layout.gaps")
