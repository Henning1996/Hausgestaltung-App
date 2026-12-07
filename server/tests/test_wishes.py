"""Wünsche als prüfbare Anforderungen und feste Lage des Hauses."""

from hausplaner.engine.compass import Direction, EnvSide
from hausplaner.engine.concept import Concept, resolve
from hausplaner.model.schema import Priority, Rect, RoomType
from hausplaner.site.garden import GardenElement, GardenKind
from hausplaner.site.outdoor import OutdoorBrief, best_shift, plan_site, with_garage_corner
from hausplaner.site.wishes import (
    Wish,
    WishKind,
    all_wishes,
    architect_rules,
    breaks_must,
    check_wishes,
    required_relationships,
    wishes_prompt,
)
from tests.test_outdoor import BRIEF, DRIVE, ENVELOPE, TERRACE, layout, plan, program, room


def check(wish: Wish, lay=None, brief=BRIEF, elements=TERRACE):
    lay = lay or layout()
    site = plan_site(program(), lay, ENVELOPE, [], brief, elements, [], move=False)
    return check_wishes([wish], program(), lay, brief, site.outdoor)[0]


def wish(kind: WishKind, **over) -> Wish:
    return Wish(id="w", kind=kind, label="Wunsch", **over)


def test_adjacent_rooms_are_met_and_distant_ones_not():
    near = check(wish(WishKind.ADJACENT, rooms=[RoomType.LIVING], others=[RoomType.KITCHEN]))
    far = check(wish(WishKind.ADJACENT, rooms=[RoomType.KITCHEN], others=[RoomType.HALLWAY]))
    assert near.met is True and far.met is False and far.reason


def test_wish_about_a_missing_room_is_not_judged():
    assert check(wish(WishKind.ADJACENT, rooms=[RoomType.OFFICE], others=[RoomType.HALLWAY])).met is None


def test_garage_in_front_of_driveway_is_met():
    assert check(wish(WishKind.GARAGE_AT_DRIVEWAY)).met is True


def test_garage_in_the_middle_of_the_street_side_is_not_met():
    lay = layout()
    lay.rooms[3], lay.rooms[4] = room("hwr", 12000, 12000, 4000, 4000), room("garage", 8000, 12000, 4000, 4000)
    result = check(wish(WishKind.GARAGE_AT_DRIVEWAY, must=True), lay=lay)
    assert result.met is False and "Einfahrt" in result.reason
    assert breaks_must([result])


def test_terrace_checks_follow_the_garden():
    north = check(wish(WishKind.TERRACE_SUN))
    assert north.met is False and "Norden" in north.reason
    assert check(wish(WishKind.TERRACE_AT_LIVING)).met is True


def test_room_without_outer_wall_breaks_the_window_rule():
    lay = layout()
    # Küche rundum eingebaut: Räume oben, rechts und unten.
    lay.rooms.append(room("x1", 12000, 4000, 4000, 4000))
    lay.rooms.append(room("x2", 16000, 8000, 2000, 4000))
    result = check(wish(WishKind.EXTERIOR, rooms=[RoomType.KITCHEN]), lay=lay)
    assert result.met is False and "Küche" in result.reason


def test_garden_view_needs_a_wall_away_from_the_street():
    assert check(wish(WishKind.GARDEN_VIEW, rooms=[RoomType.KITCHEN])).met is True
    assert check(wish(WishKind.GARDEN_VIEW, rooms=[RoomType.UTILITY])).met is False


def test_architect_rules_always_apply_and_are_marked():
    rules = architect_rules(program())
    assert {r.kind for r in rules} == {WishKind.EXTERIOR, WishKind.GARAGE_AT_DRIVEWAY}
    assert all(r.must for r in rules)
    merged = all_wishes([wish(WishKind.GARAGE_AT_DRIVEWAY)], program())
    assert [w.kind for w in merged].count(WishKind.GARAGE_AT_DRIVEWAY) == 1
    lay = layout()
    site = plan_site(program(), lay, ENVELOPE, [], BRIEF, TERRACE, [], move=False)
    results = check_wishes(all_wishes([], program()), program(), lay, BRIEF, site.outdoor)
    assert all(r.rule and r.met for r in results)


def test_must_neighbours_become_required_relationships():
    musts = required_relationships(
        [wish(WishKind.ADJACENT, must=True, rooms=[RoomType.KITCHEN], others=[RoomType.LIVING]),
         wish(WishKind.ADJACENT, rooms=[RoomType.KITCHEN], others=[RoomType.HALLWAY])],
        program())
    assert [(m.from_id, m.to_id, m.priority) for m in musts] == [("kueche", "wohnen", Priority.REQUIRED)]


def test_prompt_lists_must_and_nice_separately():
    text = wishes_prompt([Wish(id="a", kind=WishKind.POOL_SUN, label="Pool in der Sonne"),
                          Wish(id="b", kind=WishKind.TERRACE_AT_LIVING, label="Terrasse am Wohnen", must=True)])
    assert "Pflicht (jede Idee erfüllt alle): Terrasse am Wohnen." in text
    assert "Wäre schön (so viele wie möglich): Pool in der Sonne." in text
    assert wishes_prompt([]) == ""


# MARK: Fest bleibt fest


def concept(width: int, depth: int) -> Concept:
    return Concept(title="Test", idea="", envelope_width_mm=width, envelope_depth_mm=depth)


def test_house_set_to_the_top_right_stays_top_right():
    prog = program(envelope=(9000, 3000, 8000, 8000))  # rechts 3 m, oben 3 m Abstand
    item = resolve(concept(10000, 9000), prog, anchor=prog.envelope, keep_position=False)
    assert item.envelope.right == 17000 and item.envelope.y_mm == 3000


def test_house_set_to_the_bottom_left_stays_bottom_left():
    prog = program(envelope=(3000, 19000, 8000, 8000))
    item = resolve(concept(10000, 6000), prog, anchor=prog.envelope, keep_position=False)
    assert item.envelope.x_mm == 3000 and item.envelope.bottom == 27000


def test_house_in_the_middle_keeps_its_centre():
    prog = program(envelope=(6000, 11000, 8000, 8000))
    item = resolve(concept(10000, 8000), prog, anchor=prog.envelope, keep_position=False)
    assert item.envelope.x_mm == 5000 and item.envelope.y_mm == 11000


def test_free_placement_moves_the_house_north_when_the_street_is_south():
    brief = OutdoorBrief(street_side=EnvSide.BOTTOM, driveway=DRIVE,
                         buildable=Rect(x_mm=3000, y_mm=3000, width_mm=14000, depth_mm=24000))
    dx, dy = best_shift(program(), layout(), ENVELOPE, brief)
    assert ENVELOPE.y_mm + dy == 3000, "Haus an die Nordgrenze, der Garten bleibt im Süden"


def test_driveway_ends_at_the_house_when_the_house_stands_on_it():
    long_drive = Rect(x_mm=4000, y_mm=10000, width_mm=3000, depth_mm=20000)
    site = plan(brief=OutdoorBrief(street_side=EnvSide.BOTTOM, driveway=long_drive))
    assert site.outdoor.driveway.x_mm == 4000 and site.outdoor.driveway.width_mm == 3000
    assert site.outdoor.driveway.y_mm == 16000 and site.outdoor.driveway.bottom == 30000


def test_strict_garage_rule_demands_street_side_and_driveway_corner():
    prog = program(garage_side=EnvSide.BOTTOM)
    item = resolve(concept(12000, 8000), prog, anchor=prog.envelope, keep_position=False)
    strict = with_garage_corner(item, BRIEF, Priority.REQUIRED)
    rules = {(f.side, f.priority) for f in strict.facade if f.room_id == "garage"}
    assert rules == {(EnvSide.BOTTOM, Priority.REQUIRED), (EnvSide.RIGHT, Priority.REQUIRED)}


def test_driveway_beside_the_building_window_is_explained():
    lay = layout()
    side_drive = Rect(x_mm=17000, y_mm=20000, width_mm=3000, depth_mm=10000)
    brief = OutdoorBrief(street_side=EnvSide.BOTTOM, driveway=side_drive,
                         buildable=Rect(x_mm=3000, y_mm=3000, width_mm=14000, depth_mm=24000))
    result = check(wish(WishKind.GARAGE_AT_DRIVEWAY, must=True), lay=lay, brief=brief)
    assert result.met is False and "Grenzabstand" in result.reason


# MARK: Carport direkt hinter der Einfahrt

from hausplaner.site.outdoor import carport_rect, without_outside_carport  # noqa: E402

CARPORT_BRIEF = OutdoorBrief(street_side=EnvSide.BOTTOM, driveway=DRIVE, carport=True,
                             buildable=Rect(x_mm=3000, y_mm=3000, width_mm=14000, depth_mm=24000))


def test_carport_stands_directly_behind_the_driveway_even_in_the_boundary_strip():
    rim_drive = Rect(x_mm=17000, y_mm=20000, width_mm=3000, depth_mm=10000)  # ganz rechts, im Grenzabstand
    brief = OutdoorBrief(street_side=EnvSide.BOTTOM, driveway=rim_drive, carport=True)
    rect = carport_rect(brief, program())
    assert (rect.x_mm, rect.width_mm, rect.bottom, rect.depth_mm) == (17000, 3000, 20000, 6000)


def test_carport_follows_the_street_side():
    left = OutdoorBrief(street_side=EnvSide.LEFT, carport=True,
                        driveway=Rect(x_mm=0, y_mm=10000, width_mm=8000, depth_mm=3500))
    rect = carport_rect(left, program())
    assert (rect.x_mm, rect.width_mm, rect.y_mm, rect.depth_mm) == (8000, 6000, 10000, 3500)


def test_garage_stays_a_room_and_carport_leaves_the_house():
    prog = program()
    assert without_outside_carport(prog, BRIEF) is prog, "Garage bleibt im Haus"
    stripped = without_outside_carport(prog, CARPORT_BRIEF)
    assert "garage" not in {r.id for r in stripped.rooms}


def test_plan_site_places_the_carport_and_counts_it_as_sealed():
    prog = without_outside_carport(program(), CARPORT_BRIEF)
    lay = layout()
    lay.rooms = [r for r in lay.rooms if r.id != "garage"]
    site = plan_site(prog, lay, ENVELOPE, [], CARPORT_BRIEF, TERRACE, [], move=False)
    carport = [p for p in site.outdoor.result.placed if p.kind == GardenKind.CARPORT]
    assert len(carport) == 1 and carport[0].rect.bottom == DRIVE.y_mm
    results = check_wishes(
        [wish(WishKind.GARAGE_AT_DRIVEWAY, must=True)], prog, lay, CARPORT_BRIEF, site.outdoor)
    assert results[0].met is True


def test_house_on_the_carport_spot_is_reported_not_hidden():
    prog = without_outside_carport(program(), CARPORT_BRIEF)
    lay = layout()
    lay.rooms = [r for r in lay.rooms if r.id != "garage"]
    lay.rooms.append(room("block", 12000, 19000, 4000, 4000))
    site = plan_site(prog, lay, ENVELOPE, [], CARPORT_BRIEF, TERRACE, [], move=False)
    assert any("Carport" in n for n in site.outdoor.notes)
    result = check_wishes([wish(WishKind.GARAGE_AT_DRIVEWAY, must=True)], prog, lay, CARPORT_BRIEF, site.outdoor)[0]
    assert result.met is False and breaks_must([result])
