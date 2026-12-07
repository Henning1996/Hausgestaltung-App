import pytest

from hausplaner.engine.concept import ConceptError
from hausplaner.engine.sketch import (
    Sketch,
    check_sketch,
    covers,
    directed_neighbours,
    near_layout,
    neighbours,
    outline,
    sketch_concept,
)
from hausplaner.engine.compass import EnvSide
from hausplaner.model.schema import Priority, Rect, RelationType, RoomProgram


def sk(*rooms) -> Sketch:
    """Skizze aus (id, x, y, breite, tiefe) in Metern."""
    return Sketch.model_validate({"rooms": [
        {"id": i, "xMm": round(x * 1000), "yMm": round(y * 1000),
         "widthMm": round(w * 1000), "depthMm": round(d * 1000)}
        for i, x, y, w, d in rooms
    ]})


def plus_shape() -> Sketch:
    return sk(("n", 4, 0, 4, 4), ("w", 0, 4, 4, 4), ("m", 4, 4, 4, 4),
              ("o", 8, 4, 4, 4), ("s", 4, 8, 4, 4))


def program() -> RoomProgram:
    return RoomProgram.model_validate({
        "schemaVersion": "1.0",
        "plot": {"widthMm": 30000, "depthMm": 30000},
        "envelope": {"xMm": 2000, "yMm": 2000, "widthMm": 12000, "depthMm": 10000},
        "rooms": [
            {"id": "a", "name": "A", "type": "living", "targetAreaM2": 20},
            {"id": "b", "name": "B", "type": "kitchen", "targetAreaM2": 12},
            {"id": "oben", "name": "Oben", "type": "bedroom", "targetAreaM2": 14, "storey": 1},
        ],
    })


def test_neighbours_need_a_door_wide_shared_edge():
    s = sk(("diele", 0, 0, 2, 4), ("essen", 2, 0, 4, 4), ("wc", 0, 4, 2, 1.5), ("kueche", 6, 3.5, 3, 3))
    assert neighbours(s) == [("diele", "essen"), ("diele", "wc")]  # essen/kueche teilen nur 0,5 m


def test_outline_of_a_rectangle_has_no_cutouts():
    assert outline(sk(("a", 0, 0, 4, 4), ("b", 4, 0, 4, 4))) == (8000, 4000, [], True)


def test_outline_of_an_l_shape_cuts_the_free_corner():
    w, d, cuts, exact = outline(sk(("a", 0, 0, 4, 8), ("b", 4, 4, 4, 4)))
    assert (w, d, exact) == (8000, 8000, True)
    assert [(c.x_mm, c.y_mm, c.width_mm, c.depth_mm) for c in cuts] == [(4000, 0, 4000, 4000)]


def test_small_free_corners_are_ignored():
    # freie Ecke 1 × 1 m bei 64 m² Rahmen: unter 8 % → keine Aussparung
    assert outline(sk(("a", 0, 0, 8, 7), ("b", 0, 7, 7, 1)))[2] == []


def test_more_than_two_free_corners_keep_the_two_largest_and_say_so():
    w, d, cuts, exact = outline(plus_shape())  # Kreuz: vier freie Ecken
    assert (w, d) == (12000, 12000)
    assert len(cuts) == 2 and exact is False


def test_outline_is_relative_to_the_sketch_frame():
    w, d, cuts, exact = outline(sk(("a", 10, 20, 4, 8), ("b", 14, 24, 4, 4)))
    assert (w, d, exact) == (8000, 8000, True)
    assert [(c.x_mm, c.y_mm) for c in cuts] == [(4000, 0)]


def test_check_sketch_accepts_a_valid_sketch():
    check_sketch(sk(("a", 0, 0, 4, 4), ("b", 4, 0, 3, 4)), program())


def test_check_sketch_rejects_unknown_upper_and_overlapping_rooms():
    with pytest.raises(ConceptError, match="gibt es im Raumprogramm nicht"):
        check_sketch(sk(("a", 0, 0, 4, 4), ("x", 4, 0, 4, 4)), program())
    with pytest.raises(ConceptError, match="nicht im Erdgeschoss"):
        check_sketch(sk(("a", 0, 0, 4, 4), ("oben", 4, 0, 4, 4)), program())
    with pytest.raises(ConceptError, match="mehrfach"):
        check_sketch(sk(("a", 0, 0, 4, 4), ("a", 4, 0, 4, 4)), program())
    with pytest.raises(ConceptError, match="überlappen"):
        check_sketch(sk(("a", 0, 0, 4, 4), ("b", 3, 0, 4, 4)), program())


def test_near_layout_scales_to_the_envelope():
    env = Rect(x_mm=2000, y_mm=1000, width_mm=12000, depth_mm=8000)
    lay = near_layout(sk(("a", 0, 0, 4, 4), ("b", 4, 0, 4, 4)), env)
    assert [(r.id, r.x_mm, r.y_mm, r.width_mm, r.depth_mm) for r in lay.rooms] == [
        ("a", 2000, 1000, 6000, 8000), ("b", 8000, 1000, 6000, 8000)]
    assert all(r.storey == 0 for r in lay.rooms)


def test_near_layout_snaps_to_the_grid():
    env = Rect(x_mm=0, y_mm=0, width_mm=10000, depth_mm=7000)
    lay = near_layout(sk(("a", 0, 0, 3, 3), ("b", 3, 0, 4, 3)), env)
    assert all(v % 500 == 0 for r in lay.rooms for v in (r.x_mm, r.y_mm, r.width_mm, r.depth_mm))


def test_sketch_concept_carries_neighbours_as_wishes():
    concept, exact = sketch_concept(sk(("a", 0, 0, 4, 8), ("b", 4, 4, 4, 4), ("c", 0, 8, 2, 2)))
    assert exact is True
    assert concept.title == "Eure Skizze"
    assert concept.idea == "So habt ihr die Räume gelegt."
    assert (concept.envelope_width_mm, concept.envelope_depth_mm) == (8000, 10000)
    assert [(c.x_mm, c.y_mm) for c in concept.cutouts][0] == (4000, 0)
    assert concept.facade == []
    assert [(r.from_id, r.to_id, r.type, r.priority) for r in concept.relationships] == [
        ("a", "b", RelationType.ADJACENT, Priority.PREFERRED),
        ("a", "c", RelationType.ADJACENT, Priority.PREFERRED),
    ]


def test_directed_neighbours_name_the_side_of_the_second_room():
    s = sk(("a", 0, 0, 4, 4), ("b", 4, 0, 4, 4), ("c", 0, 4, 4, 4), ("d", 4, 4, 4, 4),
           ("e", 8, 3.5, 2, 1))  # e teilt mit b und d je nur 0,5 m
    assert directed_neighbours(s) == [
        ("a", "b", EnvSide.RIGHT), ("a", "c", EnvSide.BOTTOM),
        ("b", "d", EnvSide.BOTTOM), ("c", "d", EnvSide.RIGHT),
    ]


def test_directed_neighbours_use_smaller_id_first_whatever_the_order():
    s = sk(("b", 0, 0, 4, 4), ("a", 4, 0, 4, 4))
    assert directed_neighbours(s) == [("a", "b", EnvSide.LEFT)]


def _program(rooms) -> RoomProgram:
    return RoomProgram.model_validate({
        "schemaVersion": "1.0", "plot": {"widthMm": 30000, "depthMm": 30000},
        "envelope": {"xMm": 2000, "yMm": 2000, "widthMm": 12000, "depthMm": 10000},
        "rooms": [{"id": i, "name": i, "type": t, "targetAreaM2": a} for i, t, a in rooms],
    })


def test_covers_at_the_85_percent_line():
    prog = _program([("a", "living", 80), ("b", "kitchen", 20)])  # Summe 100
    assert covers(sk(("a", 0, 0, 4, 4)), prog) is False            # 80 %
    prog = _program([("a", "living", 85), ("b", "kitchen", 15)])
    assert covers(sk(("a", 0, 0, 4, 4)), prog) is True             # genau 85 %


def test_covers_ignores_garages_on_both_sides():
    prog = _program([("a", "living", 50), ("b", "kitchen", 50), ("g", "garage", 100)])
    assert covers(sk(("a", 0, 0, 4, 4), ("b", 4, 0, 4, 4)), prog) is True
    assert covers(sk(("a", 0, 0, 4, 4)), prog) is False
