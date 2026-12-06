from types import SimpleNamespace

import anyio

from hausplaner.ai.providers import AnthropicProvider, OpenAIProvider

PREFIX = "Projektdaten"
PROMPT = "Frage"


class FakeStream:
    def __init__(self, calls: list, kwargs: dict):
        calls.append(kwargs)

    async def __aenter__(self):
        return self

    async def __aexit__(self, *exc):
        return False

    async def get_final_message(self):
        return SimpleNamespace(
            stop_reason="end_turn",
            model="claude-x",
            content=[SimpleNamespace(type="text", text="antwort")],
            usage=SimpleNamespace(
                input_tokens=10, cache_read_input_tokens=200, cache_creation_input_tokens=3000, output_tokens=7
            ),
        )


def anthropic_provider(calls: list) -> AnthropicProvider:
    provider = AnthropicProvider("key", "claude-x", "low")
    provider.client = SimpleNamespace(
        beta=SimpleNamespace(messages=SimpleNamespace(stream=lambda **kw: FakeStream(calls, kw)))
    )
    return provider


def test_anthropic_cache_prefix_becomes_cached_block():
    calls: list = []
    result = anyio.run(lambda: anthropic_provider(calls).complete("sys", PROMPT, PREFIX))
    assert calls[0]["messages"][0]["content"] == [
        {"type": "text", "text": PREFIX, "cache_control": {"type": "ephemeral"}},
        {"type": "text", "text": PROMPT},
    ]
    assert (result.input_tokens, result.output_tokens) == (3210, 7)
    assert result.text == "antwort"


def test_anthropic_without_prefix_keeps_string_content():
    calls: list = []
    anyio.run(lambda: anthropic_provider(calls).complete("sys", PROMPT))
    assert calls[0]["messages"][0]["content"] == PROMPT


def test_openai_prefix_is_prepended_and_usage_read():
    calls: list = []

    async def create(**kwargs):
        calls.append(kwargs)
        return SimpleNamespace(
            model="gpt-x",
            choices=[SimpleNamespace(finish_reason="stop", message=SimpleNamespace(content="ok"))],
            usage=SimpleNamespace(prompt_tokens=11, completion_tokens=5),
        )

    provider = OpenAIProvider("key", "gpt-x")
    provider.client = SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(create=create)))
    result = anyio.run(lambda: provider.complete("sys", PROMPT, PREFIX))
    assert calls[0]["messages"][-1] == {"role": "user", "content": PREFIX + "\n\n" + PROMPT}
    assert (result.input_tokens, result.output_tokens) == (11, 5)


def test_openai_missing_usage_gives_zero_tokens():
    async def create(**kwargs):
        return SimpleNamespace(
            model="gpt-x",
            choices=[SimpleNamespace(finish_reason="stop", message=SimpleNamespace(content="ok"))],
            usage=None,
        )

    provider = OpenAIProvider("key", "gpt-x")
    provider.client = SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(create=create)))
    result = anyio.run(lambda: provider.complete("sys", PROMPT))
    assert (result.input_tokens, result.output_tokens) == (0, 0)


# --- Bilder --------------------------------------------------------------------

IMAGE = ("image/jpeg", b"\xff\xd8bild")
IMAGE_B64 = "/9hiaWxk"


def test_anthropic_sends_image_block():
    calls: list = []
    anyio.run(lambda: anthropic_provider(calls).complete("sys", PROMPT, image=IMAGE))
    assert calls[0]["messages"][0]["content"] == [
        {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": IMAGE_B64}},
        {"type": "text", "text": PROMPT},
    ]


def test_openai_sends_image_url():
    calls: list = []

    async def create(**kwargs):
        calls.append(kwargs)
        return SimpleNamespace(
            model="gpt-x",
            choices=[SimpleNamespace(finish_reason="stop", message=SimpleNamespace(content="ok"))],
            usage=None,
        )

    provider = OpenAIProvider("key", "gpt-x")
    provider.client = SimpleNamespace(chat=SimpleNamespace(completions=SimpleNamespace(create=create)))
    anyio.run(lambda: provider.complete("sys", PROMPT, image=IMAGE))
    assert calls[0]["messages"][-1] == {
        "role": "user",
        "content": [
            {"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + IMAGE_B64}},
            {"type": "text", "text": PROMPT},
        ],
    }


def test_api_providers_support_images():
    assert AnthropicProvider.supports_images and OpenAIProvider.supports_images
