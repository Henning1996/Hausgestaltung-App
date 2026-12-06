import pytest
from fastapi.testclient import TestClient

from hausplaner import main as main_mod
from hausplaner.ai.providers import Completion, ProviderError
from hausplaner.main import create_app
from hausplaner.settings import Settings


class FakeProvider:
    def __init__(self, id: str):
        self.id = id
        self.label = id
        self.model = f"{id}-model"

    async def complete(self, system: str, prompt: str, cache_prefix: str | None = None) -> Completion:
        return Completion(text=f"antwort von {self.id}", model=self.model)


class FailingProvider(FakeProvider):
    async def complete(self, system: str, prompt: str, cache_prefix: str | None = None) -> Completion:
        raise ProviderError("Kaputt", 503)


AUTH = {"Authorization": "Bearer geheim"}
ENV = {"APP_TOKEN": "geheim", "TASK_FLOORPLAN_PROVIDER": "openai"}


def client(env=ENV, providers=None) -> TestClient:
    if providers is None:
        providers = {"anthropic": FakeProvider("anthropic"), "openai": FakeProvider("openai")}
    return TestClient(create_app(Settings.from_env(env), providers))


def post(c, body, headers=AUTH):
    return c.post("/v1/ai/complete", json=body, headers=headers)


def test_health_needs_no_token():
    r = client().get("/health")
    assert r.status_code == 200
    assert r.json() == {"ok": True}


def test_wrong_or_missing_token_is_401():
    c = client()
    assert c.get("/v1/config").status_code == 401
    r = c.get("/v1/config", headers={"Authorization": "Bearer falsch"})
    assert r.status_code == 401
    assert r.json() == {"error": "Nicht berechtigt."}


def test_without_app_token_everything_locked():
    c = client(env={"APP_TOKEN": ""})
    assert c.get("/v1/config", headers={"Authorization": "Bearer "}).status_code == 401


def test_config_lists_providers_and_default():
    r = client().get("/v1/config", headers=AUTH)
    assert r.status_code == 200
    assert r.json() == {
        "providers": [
            {"id": "anthropic", "label": "anthropic", "model": "anthropic-model", "supportsImages": False},
            {"id": "openai", "label": "openai", "model": "openai-model", "supportsImages": False},
        ],
        "tasks": {
            "floorplan": {"defaultProvider": "openai"},
            "concepts": {"defaultProvider": "anthropic"},
            "refine": {"defaultProvider": "anthropic"},
            "garden": {"defaultProvider": "anthropic"},
            "siteplan": {"defaultProvider": "anthropic"},
        },
    }


def test_default_provider_from_task_setting():
    r = post(client(), {"task": "floorplan", "prompt": "Hallo"})
    assert r.status_code == 200
    assert r.json() == {
        "text": "antwort von openai",
        "provider": "openai",
        "model": "openai-model",
        "usage": {"inputTokens": 0, "outputTokens": 0, "provider": "openai", "model": "openai-model"},
    }


def test_complete_returns_usage():
    class UsageProvider(FakeProvider):
        async def complete(self, system: str, prompt: str, cache_prefix: str | None = None) -> Completion:
            return Completion("x", self.model, 12, 34)

    c = client(providers={"openai": UsageProvider("openai")})
    r = post(c, {"task": "floorplan", "prompt": "Hallo"})
    assert r.json()["usage"] == {
        "inputTokens": 12,
        "outputTokens": 34,
        "provider": "openai",
        "model": "openai-model",
    }


def test_app_can_choose_provider():
    r = post(client(), {"task": "floorplan", "prompt": "Hallo", "provider": "anthropic"})
    assert r.json()["provider"] == "anthropic"


def test_missing_key_gives_readable_503():
    c = client(providers={"anthropic": FakeProvider("anthropic")})
    r = post(c, {"task": "floorplan", "prompt": "x", "provider": "openai"})
    assert r.status_code == 503
    assert r.json() == {"error": main_mod.PROVIDER_NOT_SET_UP}


@pytest.mark.parametrize("body", [{"task": "nix", "prompt": "x"}, {"task": "floorplan", "prompt": "  "}])
def test_unknown_task_and_blank_prompt_are_400(body):
    r = post(client(), body)
    assert r.status_code == 400
    assert set(r.json()) == {"error"}


def test_provider_error_is_passed_through():
    c = client(env={"APP_TOKEN": "geheim"}, providers={"anthropic": FailingProvider("anthropic")})
    r = post(c, {"task": "floorplan", "prompt": "x"})
    assert r.status_code == 503
    assert r.json() == {"error": "Kaputt"}


def test_invalid_json_is_400_german():
    r = client().post(
        "/v1/ai/complete", content=b"{kaputt", headers={**AUTH, "Content-Type": "application/json"}
    )
    assert r.status_code == 400
    assert r.json() == {"error": "Die Anfrage ist kein gültiges JSON."}


def test_unknown_route_is_404_json():
    r = client().get("/nix", headers=AUTH)
    assert r.status_code == 404
    assert r.json() == {"error": "Nicht gefunden."}


def test_too_large_body_is_413():
    r = client().post(
        "/v1/ai/complete",
        content=b'{"task":"floorplan","prompt":"' + b"a" * (25 * 1024 * 1024) + b'"}',
        headers={**AUTH, "Content-Type": "application/json"},
    )
    assert r.status_code == 413
    assert r.json() == {"error": "Die Anfrage ist zu groß."}


def test_non_string_provider_is_503_not_500():
    c = client(providers={"anthropic": FakeProvider("anthropic")})
    for value in (5, ["openai"], {"a": 1}):
        r = post(c, {"task": "floorplan", "prompt": "x", "provider": value})
        assert r.status_code == 503, value
        assert r.json() == {"error": main_mod.PROVIDER_NOT_SET_UP}


def test_bearer_parsing_matches_node():
    c = client(env={"APP_TOKEN": "tok"})
    assert c.get("/v1/config", headers={"Authorization": "Bearertok"}).status_code == 401
    assert c.get("/v1/config", headers={"Authorization": "bEaReR   tok"}).status_code == 200
    assert c.get("/v1/config", headers={"Authorization": "tok"}).status_code == 200


def test_settings_repr_hides_secrets():
    text = repr(Settings.from_env({"APP_TOKEN": "geheim123", "ANTHROPIC_API_KEY": "sk-abc"}))
    assert "geheim123" not in text and "sk-abc" not in text
