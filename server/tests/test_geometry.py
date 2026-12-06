from hausplaner.engine.geometry import contains, overlap_area_mm2, shared_wall_mm
from hausplaner.model.schema import Rect


def rect(x, y, w, d):
    return Rect(x_mm=x, y_mm=y, width_mm=w, depth_mm=d)


def test_touching_edges_do_not_overlap():
    a = rect(0, 0, 4000, 3000)
    b = rect(4000, 0, 3000, 3000)
    assert overlap_area_mm2(a, b) == 0
    assert shared_wall_mm(a, b) == 3000


def test_partial_shared_wall():
    a = rect(0, 0, 4000, 3000)
    b = rect(4000, 1000, 3000, 4000)
    assert shared_wall_mm(a, b) == 2000


def test_corner_touch_is_not_a_wall():
    a = rect(0, 0, 4000, 3000)
    b = rect(4000, 3000, 2000, 2000)
    assert shared_wall_mm(a, b) == 0
    assert overlap_area_mm2(a, b) == 0


def test_overlap_area():
    a = rect(0, 0, 4000, 3000)
    b = rect(3000, 2000, 4000, 3000)
    assert overlap_area_mm2(a, b) == 1000 * 1000


def test_overlapping_rooms_share_no_wall():
    a = rect(0, 0, 4000, 3000)
    b = rect(2000, 0, 4000, 3000)
    assert shared_wall_mm(a, b) == 0


def test_horizontal_shared_wall():
    a = rect(0, 0, 4000, 3000)
    b = rect(1000, 3000, 2000, 2500)
    assert shared_wall_mm(a, b) == 2000
    assert overlap_area_mm2(a, b) == 0


def test_gap_is_not_a_wall():
    a = rect(0, 0, 4000, 3000)
    b = rect(4100, 0, 3000, 3000)
    assert shared_wall_mm(a, b) == 0
    assert overlap_area_mm2(a, b) == 0


def test_contains_includes_border():
    outer = rect(0, 0, 4000, 3000)
    assert contains(outer, outer)
    assert contains(outer, rect(0, 0, 4000, 1000))
    assert contains(outer, rect(3000, 2000, 1000, 1000))


def test_contains_rejects_protrusion():
    outer = rect(0, 0, 4000, 3000)
    assert not contains(outer, rect(3000, 0, 2000, 1000))
    assert not contains(outer, rect(-1, 0, 1000, 1000))
    assert not contains(outer, rect(0, 2500, 1000, 1000))
