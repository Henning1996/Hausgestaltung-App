import hmac
import json
import logging
import os
import sys
import time
from typing import Annotated

from fastapi import Depends, FastAPI, Header, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from starlette.exceptions import HTTPException as StarletteHTTPException

from hausplaner.ai.providers import Provider, ProviderError, create_providers
from hausplaner.ai.tasks import TASKS
from hausplaner.settings import Settings

MAX_BODY_BYTES = 25 * 1024 * 1024

log = logging.getLogger("hausplaner")


class ApiError(Exception):
    def __init__(self, message: str, status: int = 400):
        super().__init__(message)
        self.message = message
        self.status = status


def _error(status: int, message: str) -> JSONResponse:
    return JSONResponse({"error": message}, status_code=status)


def require_token(
    request: Request, authorization: Annotated[str | None, Header()] = None
) -> None:
    """FastAPI-Dependency: prüft den App-Schlüssel (Bearer) zeitkonstant."""
    expected = request.app.state.settings.app_token
    given = (authorization or "")
    if given.lower().startswith("bearer"):
        given = given[6:].lstrip()
    if not expected or not hmac.compare_digest(given.encode(), expected.encode()):
        raise ApiError("Nicht berechtigt.", 401)


def create_app(settings: Settings, providers: dict[str, Provider]) -> FastAPI:
    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
    app.state.settings = settings
    app.state.providers = providers

    @app.middleware("http")
    async def limit_body(request: Request, call_next):
        length = request.headers.get("content-length")
        if length and length.isdigit() and int(length) > MAX_BODY_BYTES:
            return _error(413, "Die Anfrage ist zu groß.")
        return await call_next(request)

    @app.exception_handler(ApiError)
    async def api_error(_: Request, exc: ApiError):
        return _error(exc.status, exc.message)

    @app.exception_handler(ProviderError)
    async def provider_error(_: Request, exc: ProviderError):
        return _error(exc.status, exc.message)

    @app.exception_handler(StarletteHTTPException)
    async def http_error(_: Request, exc: StarletteHTTPException):
        if exc.status_code == 404:
            return _error(404, "Nicht gefunden.")
        if exc.status_code == 405:
            return _error(404, "Nicht gefunden.")
        return _error(exc.status_code, "Die Anfrage ist ungültig.")

    @app.exception_handler(RequestValidationError)
    async def validation_error(_: Request, exc: RequestValidationError):
        return _error(400, "Die Anfrage ist ungültig.")

    @app.exception_handler(Exception)
    async def unexpected(_: Request, exc: Exception):
        log.exception("Unerwarteter Fehler", exc_info=exc)
        return _error(500, "Interner Serverfehler.")

    def default_provider(task: str) -> str | None:
        configured = settings.task_provider(task)
        if configured and configured in providers:
            return configured
        return next(iter(providers), None)

    @app.get("/health")
    async def health():
        return {"ok": True}

    @app.get("/v1/config", dependencies=[Depends(require_token)])
    async def config():
        return {
            "providers": [{"id": i, "label": p.label, "model": p.model} for i, p in providers.items()],
            "tasks": {t: {"defaultProvider": default_provider(t)} for t in TASKS},
        }

    @app.post("/v1/ai/complete", dependencies=[Depends(require_token)])
    async def complete(request: Request):
        raw = await request.body()
        if len(raw) > MAX_BODY_BYTES:
            raise ApiError("Die Anfrage ist zu groß.", 413)
        try:
            body = json.loads(raw)
        except ValueError:
            raise ApiError("Die Anfrage ist kein gültiges JSON.") from None
        if not isinstance(body, dict):
            raise ApiError("Die Anfrage ist kein gültiges JSON.")
        task_name = body.get("task")
        task = TASKS.get(task_name) if isinstance(task_name, str) else None
        if task is None:
            raise ApiError(f"Unbekannte Aufgabe „{task_name}“.")
        prompt = body.get("prompt")
        if not isinstance(prompt, str) or not prompt.strip():
            raise ApiError("Die Anfrage ist leer.")
        provider_id = body.get("provider") or default_provider(task_name)
        provider = providers.get(provider_id) if provider_id else None
        if provider is None:
            raise ApiError(
                f"Für „{provider_id}“ ist auf dem Server kein API-Schlüssel hinterlegt."
                if provider_id
                else "Auf dem Server ist noch kein KI-API-Schlüssel hinterlegt.",
                503,
            )
        started = time.monotonic()
        result = await provider.complete(task["system"], prompt)
        log.info("%s via %s (%s) in %d ms", task_name, provider_id, result.model, (time.monotonic() - started) * 1000)
        return {"text": result.text, "provider": provider_id, "model": result.model}

    return app


def _build_app() -> FastAPI:
    settings = Settings.from_env(os.environ)
    if not settings.app_token:
        sys.exit("APP_TOKEN fehlt – der Server startet nicht ohne App-Schlüssel.")
    providers = create_providers(settings)
    logging.basicConfig(level=logging.INFO)
    log.info("HausPlaner-Server, KI: %s", ", ".join(providers) or "keine (API-Schlüssel fehlen)")
    return create_app(settings, providers)


def __getattr__(name: str):
    """`hausplaner.main:app` für uvicorn; wird erst beim Zugriff gebaut, nicht beim Import."""
    if name == "app":
        global _app
        if _app is None:
            _app = _build_app()
        return _app
    raise AttributeError(name)


_app: FastAPI | None = None
