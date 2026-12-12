"""Gesamtkonzept: Garten, Weg und Hauslage zum fertigen Grundriss."""

from hausplaner.engine.compass import Direction, EnvSide
from hausplaner.engine.geometry import overlap_area_mm2, shared_wall_mm
from hausplaner.model.schema import Layout, PlacedRoom, Plot, Rect, RoomProgram
from hausplaner.site.garden import GardenElement, GardenKind
from hausplaner.site.outdoor import (
    OutdoorBrief,
    best_shift,
    default_elements,
    entrance_path,
    open_parking_ids,
    outdoor_prompt,
    parse_outdoor,
    plan_site,
    split_outdoor,
)

# Grundstück 20 × 30 m, Norden oben, Straße unten (Süden).
ROOMS = [
    ("wohnen", "Wohnen", "living", 30),
    ("kueche", "Küche", "kitchen", 12),
    ("diele", "Diele", "hallway", 8),
    ("hwr", "Hauswirtschaft", "utility", 6),
    ("garage", "Garage", "garage", 21),
]


def program(envelope=(4000, 8000, 12000, 8000), **over) -> RoomProgram:
    x, y, w, d = envelope
    return RoomProgram(
        schema_version="1.0", plot=Plot(width_mm=20000, depth_mm=30000),
        envelope=Rect(x_mm=x, y_mm=y, width_mm=w, depth_mm=d),
        rooms=[{"id": i, "name": n, "type": t, "targetAreaM2": a} for i, n, t, a in ROOMS],
        **over,
    )


def room(rid: str, x: int, y: int, w: int, d: int, storey: int = 0) -> PlacedRoom:
    return PlacedRoom(id=rid, x_mm=x, y_mm=y, width_mm=w, depth_mm=d, storey=storey)


def layout(dx: int = 0) -> Layout:
    """Wohnen und Küche oben (Norden), Diele – Hauswirtschaft – Garage unten zur Straße."""
    return Layout(rooms=[
        room("wohnen", 4000 + dx, 8000, 8000, 4000), room("kueche", 12000 + dx, 8000, 4000, 4000),
        room("diele", 4000 + dx, 12000, 4000, 4000), room("hwr", 8000 + dx, 12000, 4000, 4000),
        room("garage", 12000 + dx, 12000, 4000, 4000),
    ])


DRIVE = Rect(x_mm=12000, y_mm=25000, width_mm=4000, depth_mm=5000)
BRIEF = OutdoorBrief(street_side=EnvSide.BOTTOM, driveway=DRIVE, wishes=["Terrasse", "Pool"])
ENVELOPE = Rect(x_mm=4000, y_mm=8000, width_mm=12000, depth_mm=8000)
TERRACE = [GardenElement(kind=GardenKind.TERRACE, side=Direction.N, room_id="wohnen")]


def plan(brief=BRIEF, lay=None, elements=TERRACE, move=False, prog=None):
    return plan_site(prog or program(), lay or layout(), ENVELOPE, [], brief, elements, [Direction.N], move=move)


def test_driveway_keeps_place_and_width_but_reaches_the_garage():
    drive = plan().outdoor.driveway
    assert drive == Rect(x_mm=12000, y_mm=16000, width_mm=4000, depth_mm=14000)
    assert (drive.x_mm, drive.width_mm, drive.bottom) == (DRIVE.x_mm, DRIVE.width_mm, DRIVE.bottom)


def test_path_leads_from_driveway_to_front_door_without_crossing_the_house():
    site = plan()
    paths = site.outdoor.paths
    assert paths
    rooms = layout().rooms
    assert not any(overlap_area_mm2(p, r) for p in paths for r in rooms)
    diele = rooms[2]
    assert any(shared_wall_mm(p, diele) >= 1000 for p in paths)
    assert any(overlap_area_mm2(p, site.outdoor.driveway) or shared_wall_mm(p, site.outdoor.driveway)
               for p in paths)


def test_garden_areas_avoid_the_path():
    site = plan(elements=[GardenElement(kind=GardenKind.TERRACE, side=Direction.S, room_id="diele")])
    for placed in site.outdoor.result.placed:
        assert not any(overlap_area_mm2(placed.rect, p) for p in site.outdoor.paths)


def test_terrace_at_living_room_gives_no_note_about_it():
    site = plan(elements=[GardenElement(kind=GardenKind.TERRACE, size="small", side=Direction.W, room_id="wohnen")])
    terrace = site.outdoor.result.placed[0]
    assert shared_wall_mm(terrace.rect, layout().rooms[0]) >= 1000
    assert not any("Wohn- oder Essbereich" in n for n in site.outdoor.notes)


def test_north_terrace_is_reported():
    site = plan()
    assert any("wenig Sonne" in n for n in site.outdoor.notes)


def test_terrace_away_from_living_is_reported():
    # Terrasse an der Küche (Osten): Wohnen berührt sie nicht.
    site = plan(elements=[GardenElement(kind=GardenKind.TERRACE, size="small", side=Direction.E, room_id="kueche")])
    assert any("Wohn- oder Essbereich" in n for n in site.outdoor.notes)


def test_garage_not_in_front_of_driveway_is_reported_and_driveway_kept():
    drive = Rect(x_mm=4000, y_mm=25000, width_mm=3000, depth_mm=5000)
    site = plan(brief=BRIEF.model_copy(update={"driveway": drive}))
    assert site.outdoor.driveway == drive
    assert any("nicht vor eurer Einfahrt" in n for n in site.outdoor.notes)


def test_garage_behind_other_rooms_is_reported():
    # Die Garage liegt hinten am Haus: Dorthin führt keine gerade Einfahrt.
    lay = Layout(rooms=[
        room("garage", 4000, 8000, 4000, 4000), room("wohnen", 8000, 8000, 8000, 4000),
        room("diele", 4000, 12000, 4000, 4000), room("hwr", 8000, 12000, 4000, 4000),
        room("kueche", 12000, 12000, 4000, 4000),
    ])
    site = plan(lay=lay)
    assert any("nicht an der Straßenseite" in n for n in site.outdoor.notes)
    assert site.outdoor.driveway == DRIVE


def test_garage_is_pulled_to_the_corner_at_the_driveway():
    from hausplaner.engine.concept import Concept, resolve
    from hausplaner.site.outdoor import driveway_end, with_garage_corner

    prog = program(garage_side=EnvSide.BOTTOM)
    concept = Concept(title="A", idea="", envelope_width_mm=12000, envelope_depth_mm=8000)
    item = resolve(concept, prog, anchor=prog.envelope, keep_position=False)
    assert driveway_end(BRIEF, prog) == EnvSide.RIGHT
    rules = {(f.room_id, f.side) for f in with_garage_corner(item, BRIEF).facade}
    assert {("garage", EnvSide.BOTTOM), ("garage", EnvSide.RIGHT)} <= rules
    middle = BRIEF.model_copy(update={"driveway": Rect(x_mm=8000, y_mm=25000, width_mm=4000, depth_mm=5000)})
    assert driveway_end(middle, prog) is None
    assert with_garage_corner(item, None) is item


def test_garage_without_door_to_hallway_or_utility_is_reported():
    lay = Layout(rooms=[
        room("wohnen", 4000, 8000, 8000, 4000), room("kueche", 12000, 8000, 4000, 4000),
        room("diele", 4000, 12000, 4000, 4000), room("hwr", 8000, 12000, 4000, 4000),
        room("garage", 16000, 8000, 3500, 6000),
    ])
    site = plan(lay=lay)
    assert any("Diele oder Hauswirtschaft" in n for n in site.outdoor.notes)
    assert not any("Diele oder Hauswirtschaft" in n for n in plan().outdoor.notes)


def test_pool_in_the_shade_of_the_house_is_reported():
    # Schmales Grundstück: Der Pool passt nur direkt hinter das Haus.
    narrow = program().model_copy(update={"plot": Plot(width_mm=17000, depth_mm=24000)})
    lay = Layout(rooms=[r.model_copy(update={"x_mm": r.x_mm - 1500}) for r in layout().rooms])
    site = plan_site(narrow, lay, ENVELOPE, [], BRIEF.model_copy(update={"driveway": None}),
                     [*TERRACE, GardenElement(kind=GardenKind.POOL)], [], move=False)
    pools = [p for p in site.outdoor.result.placed if p.kind == GardenKind.POOL]
    assert not pools or any("Schatten" in n for n in site.outdoor.notes)


def test_kitchen_view_is_checked_only_when_wished():
    west = [GardenElement(kind=GardenKind.TERRACE, size="small", side=Direction.W, room_id="wohnen")]
    assert not any("Küche" in n for n in plan(elements=west).outdoor.notes)
    wished = plan(brief=BRIEF.model_copy(update={"kitchen_view": True}), elements=west)
    assert any("Küche" in n for n in wished.outdoor.notes)


def test_house_moves_so_garage_meets_driveway():
    window = Rect(x_mm=3000, y_mm=3000, width_mm=14000, depth_mm=24000)
    brief = BRIEF.model_copy(update={"buildable": window})
    lay = layout(dx=-1000)
    envelope = Rect(x_mm=3000, y_mm=8000, width_mm=12000, depth_mm=8000)
    dx, dy = best_shift(program(), lay, envelope, brief)
    garage = lay.rooms[4]
    assert garage.x_mm + dx >= DRIVE.x_mm - 1500
    site = plan_site(program(), lay, envelope, [], brief, TERRACE, [], move=True)
    assert site.moved
    assert site.envelope.x_mm == envelope.x_mm + dx and site.envelope.y_mm == envelope.y_mm + dy
    assert all(window.x_mm <= r.x_mm and r.right <= window.right for r in site.layout.rooms)
    assert any("gerückt" in n for n in site.outdoor.notes)
    assert not any("nicht vor eurer Einfahrt" in n for n in site.outdoor.notes)


def test_house_stays_without_building_window():
    assert best_shift(program(), layout(), ENVELOPE, BRIEF) == (0, 0)
    assert not plan(move=True).moved


def test_garage_elements_from_ai_are_ignored():
    raw = ([{"kind": "garage"}, {"kind": "terrace", "side": "S", "roomId": "wohnen"},
            {"kind": "pool", "side": "Q"}], ["N", "x", "N"])
    elements, hedges = parse_outdoor(raw, program(), BRIEF)
    assert [e.kind for e in elements] == [GardenKind.TERRACE, GardenKind.POOL]
    assert elements[0].room_id == "wohnen" and elements[1].side is None
    assert hedges == [Direction.N]


def test_missing_ai_garden_falls_back_to_wishes():
    elements, hedges = parse_outdoor(None, program(), BRIEF.model_copy(update={"sun": Direction.W}))
    assert [e.kind for e in elements] == [GardenKind.TERRACE, GardenKind.POOL]
    assert elements[0].side == Direction.W and elements[0].room_id == "wohnen"
    assert hedges == []
    assert default_elements(program(), OutdoorBrief(wishes=[]))[0].kind == GardenKind.TERRACE


def test_split_outdoor_removes_garden_keys():
    data = {"concepts": [{"title": "A", "outdoor": [{"kind": "terrace"}], "hedges": ["N"]}, {"title": "B"}, 3]}
    found = split_outdoor(data)
    assert found["A"] == ([{"kind": "terrace"}], ["N"]) and found["B"] == (None, None)
    assert data["concepts"][0] == {"title": "A"}


def test_prompt_names_wishes_and_street():
    text = outdoor_prompt(BRIEF.model_copy(update={"sun": Direction.W}), program())
    assert '"strasse":"S"' in text and "Pool" in text and '"lieblingsSonne":"W"' in text
    assert '"gartenSeiten":[' in text
    assert "garage" not in text.split("Gartenelemente")[1].split("Ergänze")[0]


def test_carport_has_no_storey_above():
    assert open_parking_ids(program(), BRIEF) == []
    assert open_parking_ids(program(), BRIEF.model_copy(update={"carport": True})) == ["garage"]
    assert open_parking_ids(program(), None) == []


def test_path_without_driveway_goes_to_the_street():
    paths, note = entrance_path(program(), layout().rooms, BRIEF.model_copy(update={"driveway": None}), None)
    assert note is None
    assert max(p.bottom for p in paths) == 30000


def test_house_never_moves_onto_the_driveway():
    # Sonnenseite Norden würde das Haus ganz zur Straße ziehen: Die Einfahrt (5 m) bleibt frei.
    window = Rect(x_mm=3000, y_mm=3000, width_mm=14000, depth_mm=24000)
    brief = BRIEF.model_copy(update={"buildable": window, "sun": Direction.N})
    site = plan_site(program(), layout(), ENVELOPE, [], brief, TERRACE, [], move=True)
    assert not any(overlap_area_mm2(r, DRIVE) for r in site.layout.rooms)


def test_pool_avoids_the_shade_behind_the_house():
    # Breites Grundstück: Neben dem Haus ist Platz, also liegt der Pool nicht dahinter im Schatten.
    wide = program().model_copy(update={"plot": Plot(width_mm=30000, depth_mm=30000)})
    site = plan_site(wide, layout(), ENVELOPE, [], BRIEF, [*TERRACE, GardenElement(kind=GardenKind.POOL)], [], move=False)
    pool = next(p for p in site.outdoor.result.placed if p.kind == GardenKind.POOL)
    shade = Rect(x_mm=4000, y_mm=2000, width_mm=12000, depth_mm=6000)
    assert overlap_area_mm2(pool.rect, shade) == 0
    assert not any("Schatten" in n for n in site.outdoor.notes)


def test_prompt_names_garden_sides_only_for_a_fixed_house():
    # Haus 4..16 m, Grundstück 20 × 30 m, Straße S: links 4 m, rechts 4 m, hinten 8 m -> nur Norden
    assert '"gartenSeiten":["N"]' in outdoor_prompt(BRIEF, program())
    free = outdoor_prompt(BRIEF.model_copy(update={"free_placement": True}), program())
    assert "gartenSeiten" not in free


def test_no_pool_unless_wished():
    """Usability-Test: Ohne Pool-Wunsch tauchte in jedem Vorschlag ein Pool auf."""
    brief = BRIEF.model_copy(update={"wishes": ["Terrasse", "Gemüsebeet"]})
    text = outdoor_prompt(brief, program())
    assert "poolM" not in text and "keinen Pool" in text
    raw = ([{"kind": "terrace", "side": "S", "roomId": "wohnen"}, {"kind": "pool", "side": "E"}], [])
    elements, _ = parse_outdoor(raw, program(), brief)
    assert [e.kind for e in elements] == [GardenKind.TERRACE]
    assert '"poolM":[' in outdoor_prompt(BRIEF, program())
