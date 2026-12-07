"""Gartenseite: nur, wo wirklich Garten liegt (ab 5 m Tiefe, ohne Carport und Einfahrt)."""

from hausplaner.engine.compass import EnvSide
from hausplaner.engine.concept import Concept, ResolvedConcept
from hausplaner.engine.solver import FacadeRule
from hausplaner.model.schema import Layout, Plot, Priority, Rect, RoomProgram
from hausplaner.site.outdoor import OutdoorBrief, garden_sides, with_garden_side
from hausplaner.site.wishes import Wish, WishKind, check_wishes
from tests.test_outdoor import room

# Grundstück 20 × 30 m, Straße unten, Haus 10 × 10 m.
BRIEF = OutdoorBrief(street_side=EnvSide.BOTTOM)


def prog(width: int = 20000, depth: int = 30000) -> RoomProgram:
    return RoomProgram(
        schema_version="1.0", plot=Plot(width_mm=width, depth_mm=depth),
        envelope=Rect(x_mm=0, y_mm=0, width_mm=width, depth_mm=depth),
        rooms=[{"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": 12}],
    )


def house(x: int, y: int, w: int = 10000, d: int = 10000) -> Rect:
    return Rect(x_mm=x, y_mm=y, width_mm=w, depth_mm=d)


def test_strip_behind_the_house_is_not_garden():
    assert EnvSide.TOP not in garden_sides(prog(), house(5000, 3000), BRIEF)  # 3 m zur hinteren Grenze


def test_sides_with_five_metres_count():
    assert garden_sides(prog(), house(2000, 3000), BRIEF) == [EnvSide.RIGHT]  # rechts 8 m frei


def test_street_side_only_when_nothing_else():
    assert EnvSide.BOTTOM not in garden_sides(prog(), house(5000, 3000), BRIEF)  # links/rechts je 5 m
    assert garden_sides(prog(), house(3000, 3000, w=14000), BRIEF) == [EnvSide.BOTTOM]  # nur vorn 17 m


def test_side_with_the_carport_is_not_garden():
    # Einfahrt links an der Straße, Carport (3 × 6 m, y 14–20 m) dahinter füllt den linken Streifen am Haus
    drive = Rect(x_mm=1000, y_mm=20000, width_mm=3000, depth_mm=10000)
    brief = OutdoorBrief(street_side=EnvSide.BOTTOM, driveway=drive, carport=True)
    h = house(5000, 14000, d=4000)  # Streifen links: x 0..5000, y 14000..18000; Carport deckt 12 von 20 m²
    assert EnvSide.LEFT in garden_sides(prog(), h, OutdoorBrief(street_side=EnvSide.BOTTOM))
    assert EnvSide.LEFT not in garden_sides(prog(), h, brief)


def test_tiny_plot_falls_back_to_all_but_street():
    small = prog(16000, 16000)
    assert garden_sides(small, house(3000, 3000), BRIEF) == [EnvSide.TOP, EnvSide.RIGHT, EnvSide.LEFT]


def test_garden_view_wish_needs_a_real_garden_side():
    # Küche nur an der hinteren Wand (3 m zur Grenze); links und rechts liegen andere Räume,
    # obwohl dort je 5 m Garten wären.
    layout = Layout(rooms=[
        room("kueche", 7000, 3000, 6000, 4000), room("l", 5000, 3000, 2000, 4000),
        room("r", 13000, 3000, 2000, 4000), room("x", 5000, 7000, 10000, 6000),
    ])
    wish = Wish(id="w", kind=WishKind.GARDEN_VIEW, label="Gartenblick", rooms=["kitchen"])
    result = check_wishes([wish], prog(), layout, BRIEF, None)[0]
    assert result.met is False
    assert result.reason == "Schaut nur auf den schmalen Streifen zur Grenze, nicht in den Garten: Küche."


def test_garden_view_wish_names_driveway_when_the_side_is_deep_but_taken():
    # Links 5 m bis zur Grenze, aber Einfahrt und Carport belegen den Streifen: kein "schmaler Streifen".
    drive = Rect(x_mm=1000, y_mm=20000, width_mm=3000, depth_mm=10000)
    brief = OutdoorBrief(street_side=EnvSide.BOTTOM, driveway=drive, carport=True)
    layout = Layout(rooms=[
        room("kueche", 5000, 15000, 3000, 2000), room("a", 5000, 14000, 10000, 1000),
        room("b", 8000, 15000, 7000, 2000), room("c", 5000, 17000, 10000, 1000),
    ])
    wish = Wish(id="w", kind=WishKind.GARDEN_VIEW, label="Gartenblick", rooms=["kitchen"])
    result = check_wishes([wish], prog(), layout, brief, None)[0]
    assert result.met is False
    assert result.reason == "Schaut auf Einfahrt oder Carport, nicht in den Garten: Küche."


def _resolved(facade: list[FacadeRule]) -> ResolvedConcept:
    program = RoomProgram(
        schema_version="1.0", plot=Plot(width_mm=20000, depth_mm=30000),
        envelope=house(2000, 3000),
        rooms=[
            {"id": "wohnen", "name": "Wohnen", "type": "living", "targetAreaM2": 30},
            {"id": "kueche", "name": "Küche", "type": "kitchen", "targetAreaM2": 12},
        ],
    )
    concept = Concept(title="A", idea="", envelope_width_mm=10000, envelope_depth_mm=10000)
    return ResolvedConcept(concept, program, program.envelope, [], facade)


def test_living_gets_a_wish_for_the_garden_side():
    # Haus 3 m vor der hinteren Grenze, rechts 8 m frei; die KI wünscht Wohnen nach hinten
    resolved = _resolved([FacadeRule("wohnen", EnvSide.TOP, Priority.PREFERRED)])
    out = with_garden_side(resolved, BRIEF)
    rules = [(f.room_id, f.side, f.priority) for f in out.facade if f.room_id == "wohnen"]
    assert rules == [("wohnen", EnvSide.RIGHT, Priority.PREFERRED)]


def test_required_rules_and_free_placement_are_left_alone():
    required = _resolved([FacadeRule("wohnen", EnvSide.TOP, Priority.REQUIRED)])
    assert with_garden_side(required, BRIEF).facade == required.facade
    resolved = _resolved([])
    assert with_garden_side(resolved, BRIEF.model_copy(update={"free_placement": True})) is resolved
    assert with_garden_side(resolved, None) is resolved


def test_kitchen_only_with_kitchen_view():
    resolved = _resolved([])
    assert not [f for f in with_garden_side(resolved, BRIEF).facade if f.room_id == "kueche"]
    seen = with_garden_side(resolved, BRIEF.model_copy(update={"kitchen_view": True}))
    assert [f.side for f in seen.facade if f.room_id == "kueche"] == [EnvSide.RIGHT]


def test_wish_already_on_a_garden_side_is_kept():
    resolved = _resolved([FacadeRule("wohnen", EnvSide.RIGHT, Priority.PREFERRED)])
    assert with_garden_side(resolved, BRIEF).facade == resolved.facade


def test_kept_rule_survives_and_gets_no_extra_wish():
    # Ausdrücklicher Wunsch "Wohnen nach oben" (keine Gartenseite) bleibt; Küche wird weiter umgelenkt.
    resolved = _resolved([
        FacadeRule("wohnen", EnvSide.TOP, Priority.PREFERRED),
        FacadeRule("kueche", EnvSide.TOP, Priority.PREFERRED),
    ])
    brief = BRIEF.model_copy(update={"kitchen_view": True})
    out = with_garden_side(resolved, brief, keep=frozenset({("wohnen", EnvSide.TOP)}))
    rules = {(f.room_id, f.side) for f in out.facade}
    assert rules == {("wohnen", EnvSide.TOP), ("kueche", EnvSide.RIGHT)}
    # Ohne keep wird auch Wohnen umgelenkt.
    assert ("wohnen", EnvSide.TOP) not in {(f.room_id, f.side) for f in with_garden_side(resolved, brief).facade}
