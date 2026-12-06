import pytest

from hausplaner.site.reading import UnreadableAnswer, build_prompt, parse_observation


def test_area_and_ratio_give_estimated_size():
    r = parse_observation('{"found":true,"areaM2":476,"widthToDepth":0.76,"streetSide":"bottom","note":"x"}')
    assert (r.found, r.width_m, r.depth_m, r.size_source, r.area_source) == (True, 19.0, 25.0, "estimated", "read")
    assert r.street_side == "bottom" and r.north_degrees is None


def test_read_dimensions_win():
    r = parse_observation('{"found":true,"areaM2":476,"widthM":18.4,"depthM":25.9,"widthToDepth":1}')
    assert (r.width_m, r.depth_m, r.size_source) == (18.4, 25.9, "read")


def test_dimensions_without_area_estimate_area():
    r = parse_observation('{"found":true,"widthM":20,"depthM":30}')
    assert (r.area_m2, r.area_source) == (600, "estimated")


def test_fenced_and_surrounded_json():
    text = 'Hier:\n```json\n{"found":true,"areaM2":"ca. 476","widthToDepth":"0,76"}\n```'
    assert parse_observation(text).width_m == 19.0


def test_not_found_cases():
    for text in [
        '{"found":false}',
        '{"found":true}',
        '{"found":true,"areaM2":476}',
        '{"found":true,"areaM2":10,"widthToDepth":1}',
        '{"found":true,"areaM2":476,"widthToDepth":9}',
        '{"found":true,"widthM":3,"depthM":30}',
    ]:
        assert parse_observation(text).found is False, text


def test_bad_street_and_north_are_dropped():
    r = parse_observation('{"found":true,"areaM2":476,"widthToDepth":1,"streetSide":"süd","northDegrees":"abc"}')
    assert r.found and r.street_side is None and r.north_degrees is None


def test_north_normalised():
    assert parse_observation('{"found":true,"areaM2":476,"widthToDepth":1,"northDegrees":-90}').north_degrees == 270


def test_booleans_are_not_numbers():
    assert parse_observation('{"found":true,"areaM2":true,"widthToDepth":true}').found is False


def test_note_is_capped():
    r = parse_observation('{"found":true,"areaM2":476,"widthToDepth":1,"note":"' + "a" * 500 + '"}')
    assert len(r.note) == 300


def test_unreadable():
    for text in ["", "kein json", "[1,2]", "{kaputt}"]:
        with pytest.raises(UnreadableAnswer):
            parse_observation(text)


def test_to_json_keys():
    assert set(parse_observation('{"found":true,"areaM2":476,"widthToDepth":0.76}').to_json()) == {
        "found", "areaM2", "areaSource", "widthM", "depthM", "sizeSource", "streetSide", "northDegrees", "note"}


def test_prompt_mentions_label():
    assert "93" in build_prompt("93") and "markiert" in build_prompt(None)
