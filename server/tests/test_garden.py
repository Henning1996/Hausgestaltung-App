"""Grundstückskonzept: Flächen (Terrasse, Pool, Beet …) maßgenau aufs Grundstück setzen."""

from hausplaner.engine.geometry import overlap_area_mm2
from hausplaner.model.schema import Rect
from hausplaner.site.garden import (
    POOL_BOUNDARY_MM,
    GardenElement,
    GardenSite,
    place,
)


def rect(x, y, w, d) -> Rect:
    return Rect(x_mm=x, y_mm=y, width_mm=w, depth_mm=d)


# Grundstück 19 × 25 m, Straße unten (Süden), Haus 9 × 9,5 m, Einfahrt links.
def site(**extra) -> GardenSite:
    data = {
        "plot": {"widthMm": 19000, "depthMm": 25000, "northDegrees": 0},
        "streetSide": "bottom",
        "house": [
            {"id": "wohnen", "name": "Wohnen", "type": "living", "xMm": 5000, "yMm": 8000, "widthMm": 5000, "depthMm": 5000},
            {"id": "kueche", "name": "Küche", "type": "kitchen", "xMm": 10000, "yMm": 8000, "widthMm": 4000, "depthMm": 5000},
            {"id": "diele", "name": "Diele", "type": "hallway", "xMm": 5000, "yMm": 13000, "widthMm": 9000, "depthMm": 4500},
        ],
        "driveway": {"xMm": 1000, "yMm": 13000, "widthMm": 3000, "depthMm": 12000},
        "maxSealedShare": 0.6,
    }
    return GardenSite.model_validate(data | extra)


def el(kind, **extra) -> GardenElement:
    return GardenElement.model_validate({"kind": kind, "name": kind.capitalize()} | extra)


def by_kind(result, kind):
    return [p for p in result.placed if p.kind == kind]


def gap_mm(a: Rect, b: Rect) -> int:
    dx = max(b.x_mm - a.right, a.x_mm - b.right, 0)
    dy = max(b.y_mm - a.bottom, a.y_mm - b.bottom, 0)
    return max(dx, dy)


def test_terrace_touches_the_wanted_room_on_the_wanted_side():
    result = place(site(), [el("terrace", side="N", roomId="wohnen", size="medium")])
    (terrace,) = by_kind(result, "terrace")
    r = terrace.rect
    assert r.bottom == 8000                      # liegt nördlich direkt am Haus
    assert r.x_mm < 10000 and r.right > 5000     # am Wohnzimmer
    assert min(r.right, 10000) - max(r.x_mm, 5000) >= 2000
    assert result.unplaced == []


def test_nothing_overlaps_house_driveway_or_each_other():
    s = site()
    result = place(s, [
        el("terrace", side="N", roomId="wohnen", size="medium"), el("pool"),
        el("shed", side="N"), el("bed", side="E"), el("play"), el("terrace", side="E", size="small"),
    ])
    assert result.unplaced == []
    rects = [p.rect for p in result.placed]
    solid = [rect(r.x_mm, r.y_mm, r.width_mm, r.depth_mm) for r in s.house] + [s.driveway]
    for i, a in enumerate(rects):
        assert a.x_mm >= 0 and a.y_mm >= 0 and a.right <= 19000 and a.bottom <= 25000
        assert a.x_mm % 500 == 0 and a.width_mm % 500 == 0
        for b in solid + rects[i + 1:]:
            assert overlap_area_mm2(a, b) == 0


def test_pool_keeps_distance_to_boundary_and_house():
    s = site()
    result = place(s, [el("pool", side="N")])
    (pool,) = by_kind(result, "pool")
    r = pool.rect
    assert r.x_mm >= POOL_BOUNDARY_MM and r.y_mm >= POOL_BOUNDARY_MM
    assert r.right <= 19000 - POOL_BOUNDARY_MM and r.bottom <= 25000 - POOL_BOUNDARY_MM
    assert r.bottom <= 8000                      # im Garten hinter dem Haus (Norden)
    for room in s.house:
        assert gap_mm(r, rect(room.x_mm, room.y_mm, room.width_mm, room.depth_mm)) >= 1000


def test_pool_size_follows_the_site_setting():
    small = by_kind(place(site(poolSize="small"), [el("pool")]), "pool")[0].rect
    large = by_kind(place(site(poolSize="large"), [el("pool")]), "pool")[0].rect
    assert sorted([small.width_mm, small.depth_mm]) == [3000, 6000]
    assert sorted([large.width_mm, large.depth_mm]) == [4000, 8000]


def test_private_things_stay_out_of_the_front_garden():
    result = place(site(), [el("pool"), el("play"), el("bed")])
    for p in result.placed:
        assert p.rect.bottom <= 17500, p.kind     # nicht zwischen Haus und Straße


def test_carport_sits_on_the_driveway():
    s = site()
    result = place(s, [el("carport")])
    (carport,) = by_kind(result, "carport")
    assert overlap_area_mm2(carport.rect, s.driveway) >= 0.5 * carport.rect.width_mm * carport.rect.depth_mm
    for room in s.house:
        assert overlap_area_mm2(carport.rect, rect(room.x_mm, room.y_mm, room.width_mm, room.depth_mm)) == 0


def test_what_does_not_fit_is_reported_not_forced():
    tiny = site(plot={"widthMm": 11000, "depthMm": 19000, "northDegrees": 0},
                house=[{"id": "wohnen", "name": "Wohnen", "type": "living", "xMm": 1000, "yMm": 3000, "widthMm": 9000, "depthMm": 12000}],
                driveway={"xMm": 0, "yMm": 15000, "widthMm": 3000, "depthMm": 4000})
    result = place(tiny, [el("pool", name="Pool")])
    assert by_kind(result, "pool") == []
    assert result.unplaced == ["Pool"]


def test_metrics_count_sealed_and_green_without_double_counting():
    s = site()
    result = place(s, [el("terrace", side="N", size="medium"), el("carport"), el("bed", side="E")])
    m = result.metrics
    plot = 19 * 25
    house, driveway = 9 * 9.5, 3 * 12
    terrace = by_kind(result, "terrace")[0].rect.area_m2
    carport = by_kind(result, "carport")[0].rect
    extra = carport.area_m2 - overlap_area_mm2(carport, s.driveway) / 1e6
    assert abs(m.sealed_m2 - (house + driveway + terrace + extra)) < 0.01
    assert abs(m.sealed_share - m.sealed_m2 / plot) < 1e-6
    assert abs(m.green_m2 - (plot - m.sealed_m2)) < 0.01
    assert m.sealed_ok is (m.sealed_share <= 0.6)


def test_same_input_gives_same_result():
    items = [el("terrace", side="N"), el("pool", side="N"), el("shed")]
    assert place(site(), items) == place(site(), items)


def test_north_rotation_moves_the_wanted_side():
    # Norden zeigt nach rechts: „N“ ist die rechte Hausseite.
    s = site(plot={"widthMm": 19000, "depthMm": 25000, "northDegrees": 90})
    (terrace,) = by_kind(place(s, [el("terrace", side="N", size="small")]), "terrace")
    assert terrace.rect.x_mm == 14000


def test_wanted_street_side_beats_the_front_garden_rule():
    # Haus hinten auf dem Grundstück: Der Garten liegt zur Straße (Süden).
    back = site(house=[{"id": "wohnen", "name": "Wohnen", "type": "living", "xMm": 5000, "yMm": 3000, "widthMm": 9000, "depthMm": 9500}],
                driveway={"xMm": 1000, "yMm": 10000, "widthMm": 3000, "depthMm": 15000})
    result = place(back, [el("terrace", side="S", roomId="wohnen", size="large"), el("pool", side="S")])
    terrace, pool = by_kind(result, "terrace")[0].rect, by_kind(result, "pool")[0].rect
    assert terrace.y_mm == 12500
    assert pool.y_mm >= 12500
    assert result.notes == []


def test_note_when_the_wanted_side_has_no_room():
    back = site(house=[{"id": "wohnen", "name": "Wohnen", "type": "living", "xMm": 5000, "yMm": 3000, "widthMm": 9000, "depthMm": 9500}],
                driveway=None)
    result = place(back, [el("terrace", name="Schattenplatz", side="N", size="medium")])
    assert len(by_kind(result, "terrace")) == 1
    assert result.notes == ["„Schattenplatz“ liegt nicht im Norden wie gedacht – dort ist zu wenig Platz."]


def test_pool_goes_first_when_the_terrace_would_take_its_only_spot():
    # Haus weit hinten und breit: Nur der Norden hat Platz für den Pool – genau dort will auch die Terrasse hin.
    tight = site(
        house=[{"id": "wohnen", "name": "Wohnen", "type": "living", "xMm": 5000, "yMm": 9500, "widthMm": 10500, "depthMm": 10500}],
        driveway={"xMm": 1500, "yMm": 6000, "widthMm": 3000, "depthMm": 19000},
    )
    result = place(tight, [el("terrace", size="large", side="N", roomId="wohnen"), el("pool", side="N")])
    assert result.unplaced == []
    assert len(by_kind(result, "pool")) == 1 and len(by_kind(result, "terrace")) == 1
