import base64
import logging

from fastapi.testclient import TestClient

from hausplaner.ai.providers import Completion, ProviderError
from hausplaner.main import create_app
from hausplaner.settings import Settings

AUTH = {"Authorization": "Bearer geheim"}
JPEG = b"\xff\xd8\xff\xe0" + b"bilddaten-geheim" * 20
PNG = b"\x89PNG\r\n\x1a\n" + b"x" * 50
GOOD = '{"found":true,"areaM2":476,"widthToDepth":0.76,"streetSide":"bottom","note":"KI-Satz-geheim"}'


class FakeVision:
    supports_images = True

    def __init__(self, id: str = "claude-cli", answer: str = GOOD, error: ProviderError | None = None):
        self.id = self.label = id
        self.model = f"{id}-model"
        self.answer, self.error = answer, error
        self.calls: list[dict] = []

    async def complete(self, system, prompt, cache_prefix=None, image=None) -> Completion:
        self.calls.append({"system": system, "prompt": prompt, "image": image})
        if self.error:
            raise self.error
        return Completion(text=self.answer, model=self.model, input_tokens=5, output_tokens=3)


class TextOnly(FakeVision):
    supports_images = False


def client(providers, env=None) -> TestClient:
    return TestClient(create_app(Settings.from_env(env or {"APP_TOKEN": "geheim"}), providers))


def body(data: bytes = JPEG, media="image/jpeg", **extra) -> dict:
    return {"imageBase64": base64.b64encode(data).decode(), "mediaType": media, **extra}


def post(c, payload, headers=AUTH):
    return c.post("/v1/site/read", json=payload, headers=headers)


def test_reads_plan_and_computes_size():
    ai = FakeVision()
    r = post(client({"claude-cli": ai}), body(plotLabel="93"))
    assert r.status_code == 200, r.text
    data = r.json()
    assert (data["found"], data["widthM"], data["depthM"], data["sizeSource"]) == (True, 19.0, 25.0, "estimated")
    assert (data["areaM2"], data["areaSource"], data["streetSide"], data["northDegrees"]) == (476, "read", "bottom", None)
    assert data["provider"] == "claude-cli" and data["model"] == "claude-cli-model"
    assert data["usage"]["inputTokens"] == 5
    call = ai.calls[0]
    assert call["image"] == ("image/jpeg", JPEG)
    assert "93" in call["prompt"] and "JSON" in call["system"]


def test_png_is_accepted_and_label_is_cleaned():
    ai = FakeVision()
    r = post(client({"a": ai}), body(PNG, "image/png", plotLabel="9\n3" + "x" * 100))
    assert r.status_code == 200
    assert ai.calls[0]["image"][0] == "image/png"
    assert "9 3" + "x" * 37 + "“" in ai.calls[0]["prompt"]


def test_needs_token():
    assert post(client({"a": FakeVision()}), body(), headers={}).status_code == 401


def test_bad_image_inputs():
    c = client({"a": FakeVision()})
    for payload in [{}, {"imageBase64": "###", "mediaType": "image/jpeg"}, {"imageBase64": 5, "mediaType": "image/jpeg"},
                    body(b"kein bild"), body(PNG, "image/jpeg"), body(b"")]:
        r = post(c, payload)
        assert (r.status_code, r.json()["error"]) == (400, "Das Bild konnte nicht gelesen werden."), payload
    r = post(c, body(JPEG, "image/gif"))
    assert (r.status_code, r.json()["error"]) == (400, "Bitte ein Foto oder ein Bild als JPEG oder PNG schicken.")


def test_too_large_image():
    r = post(client({"a": FakeVision()}), body(b"\xff\xd8" + b"0" * (6 * 1024 * 1024)))
    assert (r.status_code, r.json()["error"]) == (413, "Das Bild ist zu groß.")


def test_no_provider_with_images():
    r = post(client({"t": TextOnly("t")}), body())
    assert (r.status_code, r.json()["error"]) == (503, "Auf dem Server kann gerade keine KI Bilder lesen.")
    assert post(client({}), body()).status_code == 503


def test_picks_provider_that_can_read_images():
    text, vision = TextOnly("t"), FakeVision("v")
    c = client({"t": text, "v": vision}, env={"APP_TOKEN": "geheim", "TASK_SITEPLAN_PROVIDER": "t"})
    assert post(c, body()).json()["provider"] == "v"
    assert post(c, body(provider="t")).json()["provider"] == "v"
    assert not text.calls


def test_requested_and_default_provider_are_respected():
    a, b = FakeVision("a"), FakeVision("b")
    c = client({"a": a, "b": b}, env={"APP_TOKEN": "geheim", "TASK_SITEPLAN_PROVIDER": "b"})
    assert post(c, body()).json()["provider"] == "b"
    assert post(c, body(provider="a")).json()["provider"] == "a"


def test_unreadable_answer_is_502():
    r = post(client({"a": FakeVision(answer="kein json")}), body())
    assert r.status_code == 502
    assert r.json()["error"] == "Die KI hat den Plan nicht verständlich beschrieben. Bitte nochmal versuchen."


def test_not_found_is_200():
    r = post(client({"a": FakeVision(answer='{"found":false,"note":"Kein Grundstück 93."}')}), body())
    assert r.status_code == 200
    assert r.json()["found"] is False and r.json()["note"] == "Kein Grundstück 93."


def test_provider_error_passes_through():
    r = post(client({"a": FakeVision(error=ProviderError("Limit", 503))}), body())
    assert (r.status_code, r.json()["error"]) == (503, "Limit")


def test_config_reports_image_support():
    r = client({"t": TextOnly("t"), "v": FakeVision("v")}).get("/v1/config", headers=AUTH)
    flags = {p["id"]: p["supportsImages"] for p in r.json()["providers"]}
    assert flags == {"t": False, "v": True}
    assert "siteplan" in r.json()["tasks"]


def test_image_and_answer_are_not_logged(caplog):
    caplog.set_level(logging.DEBUG)
    payload = body(plotLabel="93")
    post(client({"a": FakeVision()}), payload)
    post(client({"a": FakeVision(answer="kaputt-geheim")}), payload)
    assert payload["imageBase64"][:24] not in caplog.text
    assert "geheim" not in caplog.text
