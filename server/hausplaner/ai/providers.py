from dataclasses import dataclass
from typing import Protocol

import asyncio
import base64
import shutil

import anthropic
import openai

from hausplaner.settings import Settings


class ProviderError(Exception):
    """Fehler, deren Text die App direkt anzeigen darf."""

    def __init__(self, message: str, status: int = 502):
        super().__init__(message)
        self.message = message
        self.status = status


@dataclass(frozen=True)
class Completion:
    text: str
    model: str
    input_tokens: int = 0
    output_tokens: int = 0


# Ein Bild für die KI: (Medientyp wie "image/jpeg", Bytes).
Image = tuple[str, bytes]


class Provider(Protocol):
    id: str
    label: str
    model: str
    supports_images: bool

    async def complete(
        self, system: str, prompt: str, cache_prefix: str | None = None, image: Image | None = None
    ) -> Completion: ...


class AnthropicProvider:
    id = "anthropic"
    label = "Claude"
    supports_images = True

    def __init__(self, api_key: str, model: str, effort: str):
        self.client = anthropic.AsyncAnthropic(api_key=api_key)
        self.model = model
        self.effort = effort

    async def complete(
        self, system: str, prompt: str, cache_prefix: str | None = None, image: Image | None = None
    ) -> Completion:
        content: str | list[dict] = prompt
        if cache_prefix or image:
            content = [{"type": "text", "text": prompt}]
            if cache_prefix:
                content.insert(0, {"type": "text", "text": cache_prefix, "cache_control": {"type": "ephemeral"}})
            if image:
                source = {"type": "base64", "media_type": image[0], "data": base64.b64encode(image[1]).decode()}
                content.insert(0, {"type": "image", "source": source})
        try:
            async with self.client.beta.messages.stream(
                model=self.model,
                max_tokens=64000,
                thinking={"type": "adaptive"},
                output_config={"effort": self.effort},
                betas=["server-side-fallback-2026-07-01"],
                fallbacks="default",
                system=system,
                messages=[{"role": "user", "content": content}],
            ) as stream:
                message = await stream.get_final_message()
        except anthropic.APIError as error:
            raise _map_anthropic_error(error) from error
        if message.stop_reason == "refusal":
            raise ProviderError("Claude hat die Anfrage abgelehnt.")
        if message.stop_reason == "max_tokens":
            raise ProviderError("Die Antwort von Claude war zu lang und wurde abgeschnitten.")
        text = "\n".join(b.text for b in message.content if b.type == "text")
        usage = message.usage
        input_tokens = (
            (usage.input_tokens or 0)
            + (getattr(usage, "cache_read_input_tokens", 0) or 0)
            + (getattr(usage, "cache_creation_input_tokens", 0) or 0)
        )
        return Completion(
            text=text, model=message.model, input_tokens=input_tokens, output_tokens=usage.output_tokens or 0
        )


class OpenAIProvider:
    id = "openai"
    label = "ChatGPT"
    supports_images = True

    def __init__(self, api_key: str, model: str):
        self.client = openai.AsyncOpenAI(api_key=api_key)
        self.model = model

    async def complete(
        self, system: str, prompt: str, cache_prefix: str | None = None, image: Image | None = None
    ) -> Completion:
        if cache_prefix:
            prompt = f"{cache_prefix}\n\n{prompt}"
        content: str | list[dict] = prompt
        if image:
            url = f"data:{image[0]};base64,{base64.b64encode(image[1]).decode()}"
            content = [{"type": "image_url", "image_url": {"url": url}}, {"type": "text", "text": prompt}]
        messages = [{"role": "user", "content": content}]
        if system:
            messages.insert(0, {"role": "system", "content": system})
        try:
            completion = await self.client.chat.completions.create(model=self.model, messages=messages)
        except openai.APIError as error:
            raise _map_openai_error(error) from error
        choice = completion.choices[0] if completion.choices else None
        if choice and choice.finish_reason == "length":
            raise ProviderError("Die Antwort von ChatGPT war zu lang und wurde abgeschnitten.")
        text = (choice.message.content if choice else None) or ""
        usage = completion.usage
        return Completion(
            text=text,
            model=completion.model,
            input_tokens=(usage.prompt_tokens or 0) if usage else 0,
            output_tokens=(usage.completion_tokens or 0) if usage else 0,
        )


def create_providers(settings: Settings) -> dict[str, Provider]:
    providers: dict[str, Provider] = {}
    if settings.anthropic_api_key:
        providers["anthropic"] = AnthropicProvider(
            settings.anthropic_api_key, settings.anthropic_model, settings.anthropic_effort
        )
    if settings.openai_api_key:
        providers["openai"] = OpenAIProvider(settings.openai_api_key, settings.openai_model)
    if settings.enable_cli_providers:
        # Abo-Anbieter nur, wenn das Programm auch installiert ist. Gemeinsame Grenze für beide.
        from hausplaner.ai.cli_providers import ClaudeCliProvider, CodexCliProvider

        semaphore = asyncio.Semaphore(max(1, settings.cli_max_parallel))
        for cls, model in ((ClaudeCliProvider, settings.claude_cli_model), (CodexCliProvider, settings.codex_cli_model)):
            if shutil.which(cls.executable_name):
                providers[cls.id] = cls(model=model, timeout_s=settings.cli_timeout_s, semaphore=semaphore)
    return providers


def _map_anthropic_error(error: anthropic.APIError) -> ProviderError:
    # Reihenfolge wichtig: APIConnectionError ist keine APIStatusError.
    if isinstance(error, anthropic.AuthenticationError):
        return ProviderError("Der Claude-API-Schlüssel auf dem Server ist ungültig.")
    if isinstance(error, anthropic.RateLimitError):
        return ProviderError("Claude ist gerade ausgelastet (Limit erreicht). Bitte gleich nochmal versuchen.", 503)
    if isinstance(error, anthropic.BadRequestError):
        return ProviderError(f"Claude hat die Anfrage nicht angenommen: {error.message}")
    if isinstance(error, anthropic.APIConnectionError):
        return ProviderError("Der Server erreicht Claude gerade nicht.", 503)
    status = getattr(error, "status_code", None)
    return ProviderError(f"Fehler bei Claude ({status if status is not None else '?'}).")


def _map_openai_error(error: openai.APIError) -> ProviderError:
    if isinstance(error, openai.AuthenticationError):
        return ProviderError("Der OpenAI-API-Schlüssel auf dem Server ist ungültig.")
    if isinstance(error, openai.RateLimitError):
        return ProviderError("ChatGPT ist gerade ausgelastet (Limit erreicht). Bitte gleich nochmal versuchen.", 503)
    if isinstance(error, openai.BadRequestError):
        return ProviderError(f"ChatGPT hat die Anfrage nicht angenommen: {error.message}")
    if isinstance(error, openai.APIConnectionError):
        return ProviderError("Der Server erreicht ChatGPT gerade nicht.", 503)
    status = getattr(error, "status_code", None)
    return ProviderError(f"Fehler bei ChatGPT ({status if status is not None else '?'}).")
