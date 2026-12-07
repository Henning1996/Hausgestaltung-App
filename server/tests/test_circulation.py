"""Laufwege: jeder Raum an Diele, Flur oder Wohnbereich."""

from hausplaner.engine.circulation import root_id, unreachable
from hausplaner.engine.validate import CheckStatus, validate
from hausplaner.fixtures import load_fixture
from hausplaner.model.schema import Layout, PlacedRoom, RoomProgram

NAMES = {
    "diele": "Diele", "wohnen": "Wohnen", "essen": "Essen", "kueche": "Küche",
    "arbeiten": "Arbeiten", "schlafen": "Schlafen", "bad": "Bad", "hwr": "HWR",
    "garage": "Garage", "lager": "Lager", "treppe-og": "Treppe", "flur-og": "Flur",
}


def program(rooms, storeys=None) -> RoomProgram:
    """rooms: (id, type[, storey]) – Flächen sind für die Laufwege egal."""
    items = []
    for entry in rooms:
        rid, rtype = entry[0], entry[1]
        storey = entry[2] if len(entry) > 2 else 0
        items.append({
            "id": rid, "name": NAMES[rid], "type": rtype, "storey": storey,
            "targetAreaM2": 12, "areaTolerancePct": 100, "minWidthMm": 1000,
        })
    return RoomProgram.model_validate({
        "schemaVersion": "1.0",
        "plot": {"widthMm": 30000, "depthMm": 30000},
        "envelope": {"xMm": 0, "yMm": 0, "widthMm": 20000, "depthMm": 20000},
        "rooms": items,
    })


def row(*cells, storey=0) -> Layout:
    """Räume nebeneinander in einer Reihe: (id, Breite in m), Tiefe 4 m."""
    x, placed = 0, []
    for rid, width in cells:
        placed.append(PlacedRoom(id=rid, x_mm=x, y_mm=0, width_mm=width * 1000,
                                 depth_mm=4000, storey=storey))
        x += width * 1000
    return Layout(rooms=placed)


def test_office_between_hall_and_living_is_reported():
    # Diele 2×4 | Arbeiten 3×4 | Wohnen 5×4 nebeneinander, Wohnen berührt die Diele nicht
    prog = program([("diele", "hallway"), ("arbeiten", "office"), ("wohnen", "living")])
    layout = row(("diele", 2), ("arbeiten", 3), ("wohnen", 5))
    report = validate(prog, layout)
    reach = [r for r in report.results if r.rule_id == "circulation.reachable"]
    assert reach[0].status == CheckStatus.FAIL
    assert reach[0].element_ids == ["wohnen"]
    assert reach[0].message == "In „Wohnen“ kommt man nur durch „Arbeiten“."
    assert not report.valid


def test_kitchen_through_dining_is_fine():
    prog = program([("diele", "hallway"), ("essen", "dining"), ("kueche", "kitchen")])
    layout = row(("diele", 2), ("essen", 4), ("kueche", 3))
    assert unreachable(prog, layout.rooms, 0) == []


def test_garage_and_storage_may_hang_on_utility():
    prog = program([("diele", "hallway"), ("hwr", "utility"), ("garage", "garage"),
                    ("lager", "storage")])
    layout = row(("diele", 2), ("hwr", 3), ("garage", 5))
    layout.rooms.append(PlacedRoom(id="lager", x_mm=2000, y_mm=4000, width_mm=3000,
                                   depth_mm=2000, storey=0))
    assert unreachable(prog, layout.rooms, 0) == []


def test_bath_behind_bedroom_is_unreachable():
    prog = program([("diele", "hallway"), ("schlafen", "bedroom"), ("bad", "bath")])
    layout = row(("diele", 2), ("schlafen", 4), ("bad", 3))
    assert unreachable(prog, layout.rooms, 0) == ["bad"]


def test_living_must_touch_entrance_hall():
    # Diele – Küche – Wohnen: erreichbar, aber Wohnen/Essen nicht an der Diele
    prog = program([("diele", "hallway"), ("kueche", "kitchen"), ("wohnen", "living")])
    layout = row(("diele", 2), ("kueche", 3), ("wohnen", 5))
    assert unreachable(prog, layout.rooms, 0) == []
    report = validate(prog, layout)
    result = next(r for r in report.results if r.rule_id == "circulation.living")
    assert result.status == CheckStatus.FAIL
    assert result.message == "Von der Haustür kommt man nicht direkt in den Wohn- oder Essbereich."


def test_storey_without_hall_uses_living_as_root():
    # Fixture klein (keine Diele): Wurzel ist der Wohnraum, alles Erreichbare zählt
    assert root_id(load_fixture("klein")[1], 0) is not None


def test_upper_storey_without_hall_uses_stairs():
    prog = program([("diele", "hallway"), ("treppe-og", "stairs", 1),
                    ("schlafen", "bedroom", 1)])
    assert root_id(prog, 1) == "treppe-og"
    layout = row(("treppe-og", 2), ("schlafen", 4), storey=1)
    assert unreachable(prog, layout.rooms, 1) == []


def test_missing_root_or_unknown_rooms_are_not_checked():
    # Layout ohne die Diele, dafür mit einem Raum, den das Programm nicht kennt
    prog = program([("diele", "hallway"), ("wohnen", "living")])
    layout = row(("wohnen", 5), ("lager", 2))
    report = validate(prog, layout)
    result = next(r for r in report.results if r.rule_id == "circulation.reachable")
    assert result.status == CheckStatus.NOT_CHECKED
    assert result.message == "Laufwege im Geschoss 0 nicht geprüft: Der Eingangsraum fehlt."


def test_office_on_the_living_room_is_reachable():
    # Variante A: Arbeiten darf auch nur vom Wohnbereich aus erreichbar sein.
    prog = program([("diele", "hallway"), ("wohnen", "living"), ("arbeiten", "office")])
    layout = row(("diele", 2), ("wohnen", 5), ("arbeiten", 3))
    assert unreachable(prog, layout.rooms, 0) == []
    assert validate(prog, layout).valid


def test_upper_storey_rooms_may_hang_on_the_stairs():
    # Oben ist die Treppe (mit Podest) der Ankunftsraum, auch wenn es einen Flur gibt.
    prog = program([("diele", "hallway"), ("treppe-og", "stairs", 1), ("flur-og", "hallway", 1),
                    ("schlafen", "bedroom", 1), ("bad", "bath", 1)])
    assert root_id(prog, 1) == "treppe-og"
    layout = row(("schlafen", 4), ("treppe-og", 2), ("flur-og", 2), ("bad", 3), storey=1)
    assert unreachable(prog, layout.rooms, 1) == []


def test_messages_name_what_a_room_may_hang_on():
    # Ohne Wand zu irgendeinem Raum: Die Meldung nennt, woran der Raum hängen darf.
    prog = program([("diele", "hallway"), ("wohnen", "living"), ("arbeiten", "office"),
                    ("bad", "bath"), ("garage", "garage")])
    layout = row(("diele", 2), ("wohnen", 5))
    for rid, x in (("arbeiten", 10000), ("bad", 14000), ("garage", 18000)):
        layout.rooms.append(PlacedRoom(id=rid, x_mm=x, y_mm=8000, width_mm=3000, depth_mm=3000))
    reach = next(r for r in validate(prog, layout).results if r.rule_id == "circulation.reachable")
    assert reach.message == (
        "„Arbeiten“ hat keine Wand zu Diele, Flur oder Wohnbereich. "
        "„Bad“ hat keine Wand zu Diele oder Flur. "
        "„Garage“ hat keine Wand zu Diele, Flur oder Hauswirtschaft."
    )


def test_pass_message_says_no_room_is_walked_through():
    prog = program([("diele", "hallway"), ("wohnen", "living")])
    reach = next(r for r in validate(prog, row(("diele", 2), ("wohnen", 5))).results
                 if r.rule_id == "circulation.reachable")
    assert reach.message == (
        "Jeder Raum im Geschoss 0 ist erreichbar, ohne durch ein Arbeits-, Schlaf- oder "
        "Badezimmer zu gehen."
    )


def test_guest_wc_at_the_living_room_is_reported():
    # Diele | Wohnen | WC: Das WC hängt nur am Wohnzimmer
    prog = program([("diele", "hallway"), ("wohnen", "living"), ("bad", "wc")])
    layout = row(("diele", 2), ("wohnen", 5), ("bad", 2))
    report = validate(prog, layout)
    reach = [r for r in report.results if r.rule_id == "circulation.reachable"]
    assert reach[0].status == CheckStatus.FAIL
    assert reach[0].element_ids == ["bad"]
    assert reach[0].message == "„Bad“ liegt nur an „Wohnen“ und braucht eine Wand zu Diele oder Flur."


def test_guest_wc_at_the_hall_is_fine():
    prog = program([("diele", "hallway"), ("wohnen", "living"), ("bad", "wc")])
    layout = row(("bad", 2), ("diele", 2), ("wohnen", 5))
    assert unreachable(prog, layout.rooms, 0) == []
