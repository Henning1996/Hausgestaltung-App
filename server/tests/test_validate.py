from hausplaner.engine.validate import CheckStatus, validate
from hausplaner.model.schema import Layout, PlacedRoom, RoomProgram


def program() -> RoomProgram:
    return RoomProgram.model_validate(
        {
            "schemaVersion": "1.0",
            "plot": {"widthMm": 20000, "depthMm": 20000},
            "envelope": {"xMm": 0, "yMm": 0, "widthMm": 10000, "depthMm": 8000},
            "rooms": [
                {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 35},
                {"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": 12},
                {
                    "id": "buero",
                    "name": "Büro",
                    "type": "office",
                    "targetAreaM2": 12,
                    "priority": "preferred",
                },
            ],
            "relationships": [
                {"from": "wohnen", "to": "kueche", "type": "open_connection", "priority": "required"}
            ],
        }
    )


def room(id: str, x: int, y: int, w: int, d: int, storey: int = 0) -> PlacedRoom:
    return PlacedRoom(id=id, x_mm=x, y_mm=y, width_mm=w, depth_mm=d, storey=storey)


def good_layout() -> Layout:
    return Layout(
        rooms=[
            room("wohnen", 0, 0, 7000, 5000),
            room("kueche", 7000, 0, 3000, 4000),
            room("buero", 0, 5000, 4000, 3000),
        ]
    )


def results(report, rule_id):
    return [r for r in report.results if r.rule_id == rule_id]


def fails(report):
    return [r for r in report.results if r.status == CheckStatus.FAIL]


def test_valid_layout_passes():
    report = validate(program(), good_layout())
    assert report.valid is True
    assert fails(report) == []


def test_overlap_fails_with_both_ids():
    layout = good_layout()
    layout.rooms[2] = room("buero", 0, 4000, 4000, 3000)
    report = validate(program(), layout)
    assert report.valid is False
    failed = [r for r in results(report, "geometry.no_overlap") if r.status == CheckStatus.FAIL]
    assert len(failed) == 1
    assert sorted(failed[0].element_ids) == ["buero", "wohnen"]


def test_room_outside_envelope_fails():
    layout = good_layout()
    layout.rooms[1] = room("kueche", 8000, 0, 3000, 4000)
    report = validate(program(), layout)
    assert report.valid is False
    assert any(
        r.element_ids == ["kueche"] and r.status == CheckStatus.FAIL
        for r in results(report, "envelope.inside")
    )


def test_area_out_of_tolerance():
    layout = good_layout()
    layout.rooms[0] = room("wohnen", 0, 0, 6000, 5000)  # 30 m2 statt 35
    report = validate(program(), layout)
    assert report.valid is False
    area = [r for r in results(report, "area.target") if r.element_ids == ["wohnen"]][0]
    assert area.status == CheckStatus.FAIL
    assert "35" in area.message

    layout = good_layout()
    layout.rooms[2] = room("buero", 0, 5000, 3000, 3000)  # 9 m2 statt 12
    report = validate(program(), layout)
    area = [r for r in results(report, "area.target") if r.element_ids == ["buero"]][0]
    assert area.status == CheckStatus.WARNING
    assert report.valid is True


def test_min_width():
    layout = good_layout()
    layout.rooms[2] = room("buero", 0, 5000, 1500, 2000)
    report = validate(program(), layout)
    dims = [r for r in results(report, "dims.min_width") if r.element_ids == ["buero"]][0]
    assert dims.status == CheckStatus.WARNING  # buero ist preferred
    assert report.valid is True
    layout.rooms[0] = room("wohnen", 0, 0, 1500, 8000)
    report = validate(program(), layout)
    dims = [r for r in results(report, "dims.min_width") if r.element_ids == ["wohnen"]][0]
    assert dims.status == CheckStatus.FAIL
    assert report.valid is False


def test_missing_required_room_fails_missing_preferred_warns():
    layout = Layout(rooms=[room("wohnen", 0, 0, 7000, 5000)])
    report = validate(program(), layout)
    present = {r.element_ids[0]: r.status for r in results(report, "room.present")}
    assert present["kueche"] == CheckStatus.FAIL
    assert present["buero"] == CheckStatus.WARNING
    assert present["wohnen"] == CheckStatus.PASS
    assert report.valid is False
    rel = results(report, "relationship")[0]
    assert rel.status == CheckStatus.WARNING


def test_required_relationship_without_shared_wall_fails():
    layout = good_layout()
    layout.rooms[1] = room("kueche", 7000, 5000, 3000, 3000)  # nur Eckkontakt
    report = validate(program(), layout)
    rel = results(report, "relationship")[0]
    assert rel.status == CheckStatus.FAIL
    assert report.valid is False


def test_locked_room_moved_fails():
    previous = good_layout()
    layout = good_layout()
    layout.rooms[2] = room("buero", 4000, 5000, 4000, 3000)
    report = validate(program(), layout, previous, ["buero"])
    lock = results(report, "lock.unchanged")
    assert lock[0].status == CheckStatus.FAIL
    assert report.valid is False
    ok = validate(program(), previous, previous, ["buero"])
    assert results(ok, "lock.unchanged")[0].status == CheckStatus.PASS
    assert results(validate(program(), layout), "lock.unchanged") == []


def test_unimplemented_checks_are_visible():
    report = validate(program(), good_layout())
    for rule_id in ["access.doors", "openings", "plot.buildable_area", "walls"]:
        found = results(report, rule_id)
        assert found and found[0].status == CheckStatus.NOT_CHECKED
        assert found[0].message == "Noch nicht implementiert."


def test_metrics():
    report = validate(program(), good_layout())
    assert report.metrics.total_room_area_m2 == 59.0
    assert report.metrics.envelope_area_m2 == 80.0
    assert report.metrics.area_deviation_m2 == 0.0


def test_unknown_and_duplicate_rooms():
    layout = good_layout()
    layout.rooms.append(room("keller", 0, 0, 1000, 1000))
    layout.rooms.append(room("buero", 4000, 5000, 4000, 3000))
    report = validate(program(), layout)
    assert any(r.status == CheckStatus.WARNING for r in results(report, "room.unknown"))
    assert any(
        r.status == CheckStatus.FAIL and r.element_ids == ["buero"]
        for r in results(report, "room.present")
    )


def test_locked_without_previous_fails():
    from hausplaner.engine.validate import validate
    from hausplaner.model.schema import Layout, RoomProgram

    program = RoomProgram.model_validate(
        {
            "schemaVersion": "1.0",
            "plot": {"widthMm": 20000, "depthMm": 20000},
            "envelope": {"xMm": 0, "yMm": 0, "widthMm": 10000, "depthMm": 8000},
            "rooms": [{"id": "a", "name": "A", "type": "other", "targetAreaM2": 20}],
        }
    )
    layout = Layout.model_validate(
        {"rooms": [{"id": "a", "xMm": 0, "yMm": 0, "widthMm": 5000, "depthMm": 4000}]}
    )
    report = validate(program, layout, None, ["a"])
    locks = [r for r in report.results if r.rule_id == "lock.unchanged"]
    assert [(r.status, r.message) for r in locks] == [
        ("FAIL", "Sperre nicht prüfbar: kein vorheriger Stand übergeben.")
    ]
    assert not report.valid


def test_cross_storey_relationship_not_checked():
    layout = Layout(
        rooms=[
            room("wohnen", 0, 0, 7000, 5000),
            room("kueche", 7000, 0, 3000, 4000, storey=1),
            room("buero", 0, 5000, 4000, 3000),
        ]
    )
    report = validate(program(), layout)
    rel = [r for r in report.results if r.rule_id == "relationship"]
    assert len(rel) == 1
    assert rel[0].status == CheckStatus.NOT_CHECKED
    assert rel[0].message == "Beziehung zwischen Geschossen wird noch nicht geprüft."


def test_missing_upper_storey_room_not_checked():
    from hausplaner.engine.validate import validate
    from hausplaner.model.schema import Layout, RoomProgram

    prog = RoomProgram.model_validate({
        "schemaVersion": "1.0",
        "plot": {"widthMm": 20000, "depthMm": 20000},
        "envelope": {"xMm": 0, "yMm": 0, "widthMm": 10000, "depthMm": 8000},
        "rooms": [
            {"id": "a", "name": "A", "type": "living", "targetAreaM2": 20},
            {"id": "b", "name": "B", "type": "bath", "targetAreaM2": 8, "storey": 1},
        ],
        "relationships": [{"from": "a", "to": "b", "type": "open_connection", "priority": "required"}],
    })
    layout = Layout.model_validate({"rooms": [
        {"id": "a", "xMm": 0, "yMm": 0, "widthMm": 5000, "depthMm": 4000, "storey": 0}]})
    rep = validate(prog, layout)
    assert rep.valid
    by = {(r.rule_id, tuple(r.element_ids)): r for r in rep.results}
    assert by[("room.present", ("b",))].status == "NOT_CHECKED"
    assert by[("room.present", ("b",))].message == "Obergeschoss wird noch nicht geplant."
    assert by[("relationship", ("a", "b"))].status == "NOT_CHECKED"


def test_room_in_cutout_fails():
    from hausplaner.model.schema import Rect

    cutout = Rect(x_mm=8000, y_mm=6000, width_mm=2000, depth_mm=2000)
    report = validate(program(), good_layout(), cutouts=[cutout])
    assert report.valid
    assert all(
        r.status == CheckStatus.PASS for r in report.results if r.rule_id == "room.cutout"
    )

    inside = Rect(x_mm=0, y_mm=6000, width_mm=2000, depth_mm=2000)
    report = validate(program(), good_layout(), cutouts=[inside])
    assert not report.valid
    fails = [r for r in report.results if r.rule_id == "room.cutout" and r.status == CheckStatus.FAIL]
    assert [r.element_ids for r in fails] == [["buero"]]
    assert fails[0].message == "Raum 'buero' liegt in einer Aussparung der Hausform."


def test_no_cutouts_adds_no_cutout_results():
    report = validate(program(), good_layout())
    assert not any(r.rule_id == "room.cutout" for r in report.results)


def test_validator_accepts_long_hall():
    # Diele 1,5 m x 6 m = 9 m2 bei Ziel 8 m2: bisher FAIL (Fläche > 8,8), jetzt PASS
    prog = RoomProgram.model_validate(
        {
            "schemaVersion": "1.0",
            "plot": {"widthMm": 20000, "depthMm": 20000},
            "envelope": {"xMm": 0, "yMm": 0, "widthMm": 10000, "depthMm": 8000},
            "rooms": [
                {"id": "diele", "name": "Diele", "type": "hallway", "targetAreaM2": 8,
                 "minWidthMm": 1500},
            ],
            "relationships": [],
        }
    )
    layout = Layout(rooms=[room("diele", 0, 0, 1500, 6000)])
    report = validate(prog, layout, circulation=False)
    assert not [r for r in report.results if r.status == CheckStatus.FAIL and "diele" in r.element_ids]
    assert results(report, "area.target")[0].status == CheckStatus.PASS
