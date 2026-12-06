from dataclasses import dataclass
from typing import Protocol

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


class Provider(Protocol):
    id: str
    label: str
    model: str

    async def complete(self, system: str, prompt: str) -> Completion: ...


class AnthropicProvider:
    id = "anthropic"
    label = "Claude"

    def __init__(self, api_key: str, model: str, effort: str):
        self.client = anthropic.AsyncAnthropic(api_key=api_key)
        self.model = model
        self.effort = effort

    async def complete(self, system: str, prompt: str) -> Completion:
        try:
            async with self.client.beta.messages.stream(
                model=self.model,
                max_tokens=64000,
                thinking={"type": "adaptive"},
                output_config={"effort": self.effort},
                betas=["server-side-fallback-2026-07-01"],
                fallbacks="default",
                system=system,
                messages=[{"role": "user", "content": prompt}],
            ) as stream:
                message = await stream.get_final_message()
        except anthropic.APIError as error:
            raise _map_anthropic_error(error) from error
        if message.stop_reason == "refusal":
            raise ProviderError("Claude hat die Anfrage abgelehnt.")
        if message.stop_reason == "max_tokens":
            raise ProviderError("Die Antwort von Claude war zu lang und wurde abgeschnitten.")
        text = "\n".join(b.text for b in message.content if b.type == "text")
        return Completion(text=text, model=message.model)


class OpenAIProvider:
    id = "openai"
    label = "ChatGPT"

    def __init__(self, api_key: str, model: str):
        self.client = openai.AsyncOpenAI(api_key=api_key)
        self.model = model

    async def complete(self, system: str, prompt: str) -> Completion:
        messages = [{"role": "user", "content": prompt}]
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
        return Completion(text=text, model=completion.model)


def create_providers(settings: Settings) -> dict[str, Provider]:
    providers: dict[str, Provider] = {}
    if settings.anthropic_api_key:
        providers["anthropic"] = AnthropicProvider(
            settings.anthropic_api_key, settings.anthropic_model, settings.anthropic_effort
        )
    if settings.openai_api_key:
        providers["openai"] = OpenAIProvider(settings.openai_api_key, settings.openai_model)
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
