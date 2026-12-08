import asyncio
import base64
import binascii
import hmac
import json
import logging
import os
import re
import secrets
import sys
import time
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from typing import Annotated, NamedTuple

import httpx
from pydantic import BaseModel, Field, ValidationError
from starlette.concurrency import run_in_threadpool
from fastapi import Depends, FastAPI, Header, Request
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse, Response
from starlette.exceptions import HTTPException as StarletteHTTPException

from hausplaner import hardening
from hausplaner.ai.prompts import (
    MAX_BRIEF_CHARS,
    concepts_prompt,
    critic_prompt,
    program_block,
    refine_prompt,
    sketch_prompt,
)
from hausplaner.ai.providers import Provider, ProviderError, create_providers
from hausplaner.ai.tasks import TASKS
from hausplaner.engine.compass import envelope_side
from hausplaner.engine.concept import (
    Concept,
    ConceptError,
    FacadeWish,
    ResolvedConcept,
    adapt_to_program,
    fit_to_program,
    check_concept,
    extract_json,
    parse_concepts,
    resolve,
    room_sides,
    turned,
    turned_rect,
)
from hausplaner.engine.geometry import contains, overlap_area_mm2
from hausplaner.engine.sketch import (
    Sketch,
    check_sketch,
    covers,
    directed_neighbours,
    near_layout,
    neighbours,
    sketch_concept,
)
from hausplaner.engine.storeys import add_upper
from hausplaner.engine.solver import BesideRule, Candidate, SolveStatus, solve, solve_filled
from hausplaner.engine.validate import validate
from hausplaner.fixtures import FIXTURE_IDS, load_fixture
from hausplaner.model.schema import (
    ApiModel,
    Layout,
    Priority,
    Rect,
    Relationship,
    RelationType,
    RoomProgram,
    RoomType,
    Usage,
    area_bounds_m2,
)
from hausplaner.settings import Settings
from hausplaner.interview import SYSTEM as ADVICE_SYSTEM
from hausplaner.interview import (
    AdviceError,
    AdviceRequest,
    AdviceResponse,
    advice_prompt,
    parse_advice,
)
from hausplaner.site.garden import place as place_garden
from hausplaner.site.garden_ai import (
    SYSTEM as GARDEN_SYSTEM,
    GardenError,
    GardenRequest,
    finish as finish_garden,
    garden_prompt,
    parse_drafts,
)
from hausplaner.site.outdoor import (
    OutdoorBrief,
    OutdoorPlan,
    default_elements,
    open_parking_ids,
    with_carport_side,
    with_garden_side,
    without_outside_carport,
    outdoor_prompt,
    parse_outdoor,
    plan_site,
    split_outdoor,
    with_garage_corner,
)
from hausplaner.site.wishes import (
    Wish,
    WishResult,
    all_wishes,
    breaks_must,
    check_wishes,
    required_relationships,
    wishes_prompt,
)
from hausplaner.site.reading import UnreadableAnswer, build_prompt, parse_observation

MAX_BODY_BYTES = 25 * 1024 * 1024

# Lageplan lesen: Bildgrenzen und Zeitbudgets (Abo-Programme sind langsamer).
MAX_IMAGE_BYTES = 6 * 1024 * 1024
MAX_PLOT_LABEL_CHARS = 40
IMAGE_MAGIC = {"image/jpeg": b"\xff\xd8", "image/png": b"\x89PNG\r\n\x1a\n"}
SITE_READ_AI_S = {"api": 60.0, "cli": 150.0}
GARDEN_AI_S = {"api": 60.0, "cli": 150.0}
# Rat am Kapitelende: kurz, sonst geht das Interview ohne ihn weiter.
ADVICE_AI_S = {"api": 20.0, "cli": 45.0}
IMAGE_UNREADABLE = "Das Bild konnte nicht gelesen werden."
NO_IMAGE_PROVIDER = "Auf dem Server kann gerade keine KI Bilder lesen."

CONCEPT_SOLVE_S = 6
UPPER_SOLVE_S = 5  # Obergeschoss je Vorschlag
MAX_PARALLEL_SOLVES = 2
REFINE_SOLVE_S = 15


class TimeLimits(NamedTuple):
    """Zeitbudgets in Sekunden: KI-Aufruf und Gesamtzeit je Endpunkt."""

    concepts_ai_s: float
    concepts_total_s: float
    refine_ai_s: float
    refine_total_s: float
    # Kritiker-Durchgang: ein zweiter KI-Aufruf, der Ideen mit offenen Punkten nachbessert.
    critic_ai_s: float = 0


# Abo-Programme (claude-cli, codex-cli) antworten langsamer als die APIs und bekommen
# deshalb längere Budgets. Beim Verfeinern bleiben dem Solver jeweils 10–15 s.
CLI_PROVIDER_IDS = frozenset({"claude-cli", "codex-cli"})
TIME_LIMITS: dict[str, TimeLimits] = {
    "api": TimeLimits(concepts_ai_s=45, concepts_total_s=140, refine_ai_s=30, refine_total_s=50,
                      critic_ai_s=35),
    "cli": TimeLimits(concepts_ai_s=110, concepts_total_s=270, refine_ai_s=65, refine_total_s=90,
                      critic_ai_s=80),
}


def time_limits(provider_id: str | None) -> TimeLimits:
    return TIME_LIMITS["cli" if provider_id in CLI_PROVIDER_IDS else "api"]


MAX_EXPLANATION_CHARS = 300
# So viele Entwürfe ohne verletztes „Muss“ braucht es, damit die übrigen wegfallen.
MIN_CLEAN_RESULTS = 2
# Die KI liefert mehr Ideen, als gezeigt werden: So bleiben nach der Prüfung genug gute übrig.
EXTRA_IDEAS = 2
MAX_IDEAS = 6
REFINE_PROPOSALS = 2
# Kritiker-Durchgänge je Anfrage (0 schaltet ihn ab) und die Zeit, die er mindestens braucht.
CRITIC_ROUNDS = 1
MIN_CRITIC_S = 5.0
REFINE_MIN_DIFF = 2
# Gezielte Änderung: Erst dürfen nicht betroffene Räume nur so viele Rasterschritte (0,5 m)
# wandern; reicht das nicht, etwas mehr, zuletzt ist alles frei (None).
REFINE_STAY_STEPS: tuple[int | None, ...] = (1, 3, 6, None)
GENTLE_SOLVE_S = 4.0
MIN_GENTLE_S = 0.5
AI_TIMEOUT_MESSAGE = "Die KI hat nicht rechtzeitig geantwortet. Bitte nochmal versuchen."
PINS_INFEASIBLE = (
    "Mit diesen festgehaltenen Räumen passt der Rest nicht – "
    "lös eine Festhaltung oder ändere den Wunsch."
)
NO_PROVIDER = "Auf dem Server ist noch kein KI-API-Schlüssel hinterlegt."
PROVIDER_NOT_SET_UP = (
    "Dieser KI-Zugang ist auf dem Server nicht eingerichtet. Details stehen in der "
    "Server-Anleitung (API-Schlüssel oder Abo-Login)."
)
TURNED_HOUSE = "Das Haus ist gedreht; die Räume wurden dafür neu angeordnet."
RESIZED_HOUSE = "Die Hausgröße habe ich an eure geänderten Räume angepasst."
KEPT_ENVELOPE = "Die Hausform habe ich gelassen, weil festgehaltene Räume sonst außerhalb lägen."

log = logging.getLogger("hausplaner")

# Vor jedem Kindprozess: /proc/<server>/environ (APP_TOKEN, API-Schlüssel) für die
# KI-Programme unlesbar machen (nur Linux, siehe hardening.py).
hardening.make_process_non_dumpable()


class ApiError(Exception):
    def __init__(self, message: str, status: int = 400):
        super().__init__(message)
        self.message = message
        self.status = status


def _error(status: int, message: str) -> JSONResponse:
    return JSONResponse({"error": message}, status_code=status)


class ValidateRequest(ApiModel):
    program: RoomProgram
    layout: Layout
    previous_layout: Layout | None = None
    locked_ids: list[str] = []


class SolveRequest(ApiModel):
    program: RoomProgram
    candidates: int = Field(default=3, ge=1, le=5)
    time_limit_s: float = Field(default=10.0, ge=1, le=30)


class ConceptsRequest(ApiModel):
    program: RoomProgram
    count: int = Field(default=4, ge=3, le=5)
    wishes: str = Field(default="", max_length=1000)
    brief: str = ""
    provider: str | None = None
    # Mit Angaben zum Grundstück entsteht je Idee auch der Garten (Gesamtkonzept).
    outdoor: OutdoorBrief | None = None
    # Wünsche als prüfbare Anforderungen (muss / wäre schön).
    requirements: list[Wish] = Field(default=[], max_length=40)
    # Grobe Skizze des Erdgeschosses: daraus entsteht „Eure Skizze“, ihre Nachbarschaften gelten für alle Ideen.
    sketch: Sketch | None = None


class ConceptResult(ApiModel):
    concept: Concept
    status: SolveStatus
    candidate: Candidate | None
    message: str
    envelope: Rect
    cutouts: list[Rect]
    outdoor: OutdoorPlan | None = None
    # Was von den Wünschen und Architekten-Regeln erfüllt ist.
    wishes: list[WishResult] = []
    # False, wenn Räume fürs Obergeschoss gewünscht sind, es aber nicht geplant werden konnte.
    complete: bool = True


class ConceptsResponse(ApiModel):
    results: list[ConceptResult]
    dropped: list[str]
    usage: Usage


class RefineRequest(ApiModel):
    program: RoomProgram
    concept: Concept
    envelope: Rect
    layout: Layout
    pinned: list[str] = []
    wish: str = Field(default="", max_length=1000)
    brief: str = ""
    provider: str | None = None
    # Vierteldrehungen im Uhrzeigersinn, um die das Haus vor dem Rechnen gedreht wird.
    turn: int = Field(default=0, ge=0, le=3)
    # Mit Angaben zum Grundstück wird der Garten zu jedem Vorschlag neu gesetzt.
    outdoor: OutdoorBrief | None = None
    requirements: list[Wish] = Field(default=[], max_length=40)


class RefineResponse(ApiModel):
    concept: Concept
    explanation: str
    envelope: Rect
    cutouts: list[Rect]
    status: SolveStatus
    candidates: list[Candidate]
    message: str
    notes: list[str]
    usage: Usage | None
    # Garten je Vorschlag (gleiche Reihenfolge wie candidates); leer ohne Grundstücksangaben.
    outdoors: list[OutdoorPlan] = []
    # Geprüfte Wünsche je Vorschlag (gleiche Reihenfolge wie candidates).
    wishes: list[list[WishResult]] = []


JOB_PATHS = frozenset({"/v1/plan/concepts", "/v1/plan/refine", "/v1/site/concepts"})
# So lange bleibt ein Ergebnis abrufbar (die App darf zwischendurch gesperrt sein).
JOB_TTL_S = 30 * 60
MAX_RUNNING_JOBS = 4


class JobRequest(ApiModel):
    path: str
    body: dict


@dataclass
class Job:
    created: float
    status: int = 0
    content: bytes | None = None
    task: asyncio.Task | None = None


def _with_musts(program: RoomProgram, wishes: list[Wish]) -> RoomProgram:
    """Muss-Nachbarschaften als Pflicht ins Raumprogramm (ersetzt gleiche Wunsch-Paare)."""
    musts = required_relationships(wishes, program)
    if not musts:
        return program
    pairs = {frozenset((m.from_id, m.to_id)) for m in musts}
    kept = [r for r in program.relationships if frozenset((r.from_id, r.to_id)) not in pairs]
    return program.model_copy(update={"relationships": [*kept, *musts]})


def _with_neighbours(program: RoomProgram, pairs: list[tuple[str, str]]) -> RoomProgram:
    """Nachbarschaften aus der Skizze als Wunsch ins Programm. Paare, die das Programm schon
    nennt, bleiben, wie sie sind."""
    named = {frozenset((r.from_id, r.to_id)) for r in program.relationships}
    added = [
        Relationship.model_validate(
            {"from": a, "to": b, "type": RelationType.ADJACENT, "priority": Priority.PREFERRED})
        for a, b in pairs
        if frozenset((a, b)) not in named
    ]
    return program.model_copy(update={"relationships": [*program.relationships, *added]}) if added else program


SKETCH_FALLBACK = " Nicht alle Nachbarschaften aus eurer Skizze ließen sich halten."
SKETCH_SIMPLIFIED = " Die Hausform wurde vereinfacht."
SKETCH_FAILED = "Der Vorschlag „Eure Skizze“ konnte nicht gebaut werden."

UPPER_MISSING = "Das Obergeschoss fehlt."
UPPER_LOST = "Der bisherige Stand bleibt, denn ein Haus ohne Obergeschoss zeigen wir nicht."


def _lacks_upper(program: RoomProgram, layout: Layout) -> bool:
    """Sind oben Räume gewünscht, aber keine geplant?"""
    wanted = any(r.storey == 1 and r.type != RoomType.STAIRS for r in program.rooms)
    return wanted and not any(r.storey == 1 for r in layout.rooms)


def _open_points(result: "ConceptResult") -> list[str]:
    """Was der Kritiker an einem Entwurf bemängelt: kein Grundriss oder nicht erfüllte Wünsche."""
    if result.candidate is None:
        return [result.message or "Aus dieser Idee ließ sich kein Grundriss bauen."]
    points = [
        w.label + (f" ({w.reason})" if w.reason else "")
        for w in result.wishes if w.met is False
    ]
    if not result.complete:
        points.insert(0, f"{UPPER_MISSING} {result.message}".strip())
    return points


def _score(result: "ConceptResult") -> tuple[bool, bool, bool, int]:
    """Größer ist besser: Grundriss vorhanden, alle Geschosse da, kein „Muss“ verletzt,
    Zahl erfüllter Wünsche."""
    return (
        result.candidate is not None,
        result.complete,
        not breaks_must(result.wishes),
        sum(1 for w in result.wishes if w.met),
    )


def _affected_rooms(req: "RefineRequest", base: Concept, concept: Concept) -> set[str]:
    """Räume, die eine Änderung betrifft: neu im Programm, andere Wunschgröße als im Grundriss,
    oder von der KI mit neuer Fassade oder Beziehung versehen."""
    placed = {r.id: r for r in req.layout.rooms if r.storey == 0}
    affected: set[str] = set()
    for room in req.program.rooms:
        if room.storey != 0:
            continue
        now = placed.get(room.id)
        if now is None:
            affected.add(room.id)
            continue
        low, high = area_bounds_m2(room)
        if not low - 1e-6 <= now.area_m2 <= high + 1e-6:
            affected.add(room.id)
    old_facade = {(w.room_id, w.side) for w in base.facade}
    affected |= {w.room_id for w in concept.facade if (w.room_id, w.side) not in old_facade}
    old_rel = {frozenset((r.from_id, r.to_id)) for r in base.relationships}
    for rel in concept.relationships:
        if frozenset((rel.from_id, rel.to_id)) not in old_rel:
            affected |= {rel.from_id, rel.to_id}
    return affected


def _new_facade(base: Concept, concept: Concept) -> list[FacadeWish]:
    """Fassadenwünsche, die das Konzept gegenüber dem bisherigen neu hat."""
    old = {(w.room_id, w.side) for w in base.facade}
    return [w for w in concept.facade if (w.room_id, w.side) not in old]


def _new_facade_met(
    req: "RefineRequest", base: Concept, concept: Concept, layout: Layout, envelope: Rect
) -> bool:
    """Liegen die Räume, denen die KI eine neue Fassadenseite gegeben hat, jetzt dort?"""
    new = _new_facade(base, concept)
    if not new:
        return True
    sides = room_sides(layout, envelope, req.program.plot.north_degrees)
    return all(w.side in sides.get(w.room_id, []) for w in new)


def _refined_concept(data: dict, current: Concept, program: RoomProgram) -> Concept:
    """KI-Antwort beim Verfeinern: entweder {"concept": {...}} oder nur die geänderten
    Felder auf oberster Ebene; fehlende Felder bleiben wie im aktuellen Konzept."""
    changes = data.get("concept")
    if not isinstance(changes, dict):
        changes = {k: v for k, v in data.items() if k not in ("explanation", "concept")}
    merged = current.model_dump(mode="json", by_alias=True) | changes
    return check_concept(merged, program)


def _turned_request(req: RefineRequest) -> RefineRequest:
    """Dreht Konzept, Hülle und Grundriss der Anfrage um `turn` Vierteldrehungen im Uhrzeigersinn.
    Danach rechnet /refine wie gewohnt weiter (der gedrehte Grundriss ist die Vorlage)."""
    concept, envelope, rooms = req.concept, req.envelope, list(req.layout.rooms)
    for _ in range(req.turn):
        concept = turned(concept)
        try:
            new = resolve(concept, req.program, anchor=envelope, keep_position=False).envelope
        except ConceptError as exc:
            raise ApiError(f"Gedreht geht es nicht: {exc}") from None
        rooms = [
            room.model_copy(update=turned_rect(
                Rect(x_mm=room.x_mm, y_mm=room.y_mm, width_mm=room.width_mm, depth_mm=room.depth_mm),
                envelope, new,
            ).model_dump())
            for room in rooms
        ]
        envelope = new
    return req.model_copy(update={
        "concept": concept, "envelope": envelope, "layout": Layout(rooms=rooms),
    })


def _pins_fit(resolved: ResolvedConcept, pinned: dict[str, Rect]) -> bool:
    return all(
        contains(resolved.envelope, rect)
        and not any(overlap_area_mm2(rect, c) > 0 for c in resolved.cutouts)
        for rect in pinned.values()
    )


def _number(value: object) -> str:
    return str(value).replace(".", ",")


# Pydantic-Fehlertyp -> deutscher Text (ctx-Werte fließen ein, wo sinnvoll).
_GERMAN_ERRORS: dict[str, Callable[[dict], str]] = {
    "greater_than": lambda c: f"muss größer als {_number(c.get('gt'))} sein",
    "greater_than_equal": lambda c: f"muss mindestens {_number(c.get('ge'))} sein",
    "less_than": lambda c: f"muss kleiner als {_number(c.get('lt'))} sein",
    "less_than_equal": lambda c: f"darf höchstens {_number(c.get('le'))} sein",
    "missing": lambda c: "fehlt",
    "extra_forbidden": lambda c: "nicht erlaubt",
    "string_pattern_mismatch": lambda c: "ungültiges Format",
    "literal_error": lambda c: f"ist kein erlaubter Wert (erlaubt: {c.get('expected')})",
    "enum": lambda c: f"ist kein erlaubter Wert (erlaubt: {c.get('expected')})",
    "int_parsing": lambda c: "muss eine ganze Zahl sein",
    "int_from_float": lambda c: "muss eine ganze Zahl sein",
    "int_type": lambda c: "muss eine ganze Zahl sein",
    "float_parsing": lambda c: "muss eine Zahl sein",
    "float_type": lambda c: "muss eine Zahl sein",
    "finite_number": lambda c: "muss eine endliche Zahl sein",
    "string_type": lambda c: "muss ein Text sein",
    "list_type": lambda c: "muss eine Liste sein",
    "too_short": lambda c: f"ist zu kurz (mindestens {c.get('min_length')} erforderlich)",
    "too_long": lambda c: f"ist zu lang (höchstens {c.get('max_length')} erlaubt)",
}


def _german_message(exc: ValidationError) -> str:
    err = exc.errors()[0]
    if err["type"] == "value_error":
        return err["msg"].removeprefix("Value error, ")
    loc = ".".join(str(p) for p in err["loc"])
    text = _GERMAN_ERRORS.get(err["type"], lambda c: "Ungültiger Wert")(err.get("ctx") or {})
    return f"Ungültige Eingabe bei „{loc}“: {text}"


async def _parse_body[T: BaseModel](request: Request, model: type[T]) -> T:
    raw = await request.body()
    if len(raw) > MAX_BODY_BYTES:
        raise ApiError("Die Anfrage ist zu groß.", 413)
    try:
        body = json.loads(raw)
    except ValueError:
        raise ApiError("Die Anfrage ist kein gültiges JSON.") from None
    if not isinstance(body, dict):
        raise ApiError("Die Anfrage ist kein gültiges JSON.")
    try:
        return model.model_validate(body)
    except ValidationError as exc:
        raise ApiError(_german_message(exc), 422) from None


def require_token(
    request: Request, authorization: Annotated[str | None, Header()] = None
) -> None:
    """FastAPI-Dependency: prüft den App-Schlüssel (Bearer) zeitkonstant."""
    expected = request.app.state.settings.app_token
    given = re.sub(r"^Bearer\s+", "", authorization or "", flags=re.I)
    if not expected or not hmac.compare_digest(given.encode(), expected.encode()):
        raise ApiError("Nicht berechtigt.", 401)


def create_app(settings: Settings, providers: dict[str, Provider]) -> FastAPI:
    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
    app.state.settings = settings
    app.state.providers = providers

    # Laufende und fertige Aufgaben; nur im Arbeitsspeicher und nur für kurze Zeit.
    jobs: dict[str, Job] = {}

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
        if not configured and task in ("garden", "advice"):
            # Ohne eigene Einstellung nimmt der Garten dieselbe KI wie die Grundriss-Vorschläge.
            configured = settings.task_provider("concepts")
        if configured and configured in providers:
            return configured
        return next(iter(providers), None)

    def pick_provider(task_name: str, requested: object) -> tuple[str, Provider]:
        provider_id = requested or default_provider(task_name)
        provider = (
            providers.get(provider_id)
            if isinstance(provider_id, str) and provider_id
            else None
        )
        if provider is None:
            raise ApiError(PROVIDER_NOT_SET_UP if providers else NO_PROVIDER, 503)
        return provider_id, provider

    def reads_images(provider: Provider) -> bool:
        return bool(getattr(provider, "supports_images", False))

    def pick_image_provider(task_name: str, requested: object) -> tuple[str, Provider]:
        """Gewünschter oder Standard-Anbieter, wenn er Bilder liest; sonst der erste, der es kann."""
        for provider_id in (requested, default_provider(task_name), *providers):
            provider = providers.get(provider_id) if isinstance(provider_id, str) else None
            if provider is not None and reads_images(provider):
                return provider_id, provider
        raise ApiError(NO_IMAGE_PROVIDER, 503)

    @app.get("/health")
    async def health():
        return {"ok": True}

    @app.get("/v1/config", dependencies=[Depends(require_token)])
    async def config():
        return {
            "providers": [
                {"id": i, "label": p.label, "model": p.model, "supportsImages": reads_images(p)}
                for i, p in providers.items()
            ],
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
        provider_id, provider = pick_provider(task_name, body.get("provider"))
        started = time.monotonic()
        result = await provider.complete(task["system"], prompt)
        log.info(
            "%s via %s (%s) in %d ms, %d/%d Tokens",
            task_name, provider_id, result.model, (time.monotonic() - started) * 1000,
            result.input_tokens, result.output_tokens,
        )
        usage = Usage(
            input_tokens=result.input_tokens,
            output_tokens=result.output_tokens,
            provider=provider_id,
            model=result.model,
        )
        return {
            "text": result.text,
            "provider": provider_id,
            "model": result.model,
            "usage": usage.model_dump(mode="json", by_alias=True),
        }

    @app.post("/v1/site/read", dependencies=[Depends(require_token)])
    async def site_read(request: Request):
        """Liest aus einem Planbild einen Vorschlag für Grundstücksmaße und Straßenseite.
        Bild und KI-Antwort werden weder gespeichert noch geloggt."""
        raw = await request.body()
        if len(raw) > MAX_BODY_BYTES:
            raise ApiError("Die Anfrage ist zu groß.", 413)
        try:
            body = json.loads(raw)
        except ValueError:
            raise ApiError("Die Anfrage ist kein gültiges JSON.") from None
        if not isinstance(body, dict):
            raise ApiError("Die Anfrage ist kein gültiges JSON.")
        encoded, media_type = body.get("imageBase64"), body.get("mediaType")
        if not isinstance(encoded, str) or not encoded:
            raise ApiError(IMAGE_UNREADABLE)
        if media_type not in IMAGE_MAGIC:
            raise ApiError("Bitte ein Foto oder ein Bild als JPEG oder PNG schicken.")
        if len(encoded) > MAX_IMAGE_BYTES * 4 // 3 + 4:
            raise ApiError("Das Bild ist zu groß.", 413)
        try:
            image = base64.b64decode(encoded, validate=True)
        except (binascii.Error, ValueError):
            raise ApiError(IMAGE_UNREADABLE) from None
        if len(image) > MAX_IMAGE_BYTES:
            raise ApiError("Das Bild ist zu groß.", 413)
        if not image.startswith(IMAGE_MAGIC[media_type]):
            raise ApiError(IMAGE_UNREADABLE)
        label = body.get("plotLabel")
        label = " ".join("".join(c if c.isprintable() else " " for c in label).split()) if isinstance(label, str) else ""
        label = label[:MAX_PLOT_LABEL_CHARS]

        provider_id, provider = pick_image_provider("siteplan", body.get("provider"))
        started = time.monotonic()
        try:
            completion = await asyncio.wait_for(
                provider.complete(
                    TASKS["siteplan"]["system"], build_prompt(label or None), image=(media_type, image)
                ),
                timeout=SITE_READ_AI_S["cli" if provider_id in CLI_PROVIDER_IDS else "api"],
            )
        except TimeoutError:
            raise ApiError(AI_TIMEOUT_MESSAGE, 504) from None
        log.info(
            "siteplan via %s (%s) in %d ms, %d/%d Tokens",
            provider_id, completion.model, (time.monotonic() - started) * 1000,
            completion.input_tokens, completion.output_tokens,
        )
        try:
            reading = parse_observation(completion.text)
        except UnreadableAnswer:
            raise ApiError(
                "Die KI hat den Plan nicht verständlich beschrieben. Bitte nochmal versuchen.", 502
            ) from None
        usage = Usage(
            input_tokens=completion.input_tokens,
            output_tokens=completion.output_tokens,
            provider=provider_id,
            model=completion.model,
        )
        return {
            **reading.to_json(),
            "provider": provider_id,
            "model": completion.model,
            "usage": usage.model_dump(mode="json", by_alias=True),
        }

    @app.post("/v1/plan/validate", dependencies=[Depends(require_token)])
    async def plan_validate(request: Request):
        req = await _parse_body(request, ValidateRequest)
        report = await run_in_threadpool(
            validate, req.program, req.layout, req.previous_layout, req.locked_ids
        )
        return report.model_dump(mode="json", by_alias=True)

    @app.post("/v1/plan/solve", dependencies=[Depends(require_token)])
    async def plan_solve(request: Request):
        req = await _parse_body(request, SolveRequest)
        def run():
            result = solve(req.program, candidates=req.candidates, time_limit_s=req.time_limit_s)
            notes: list[str] = []
            merged = []
            for cand in result.candidates:
                cand, note = add_upper(req.program, cand, time_limit_s=UPPER_SOLVE_S)
                merged.append(cand)
                if note and note not in notes:
                    notes.append(note)
            return result.model_copy(update={
                "candidates": merged, "message": " ".join([result.message, *notes]),
            })

        result = await run_in_threadpool(run)
        return result.model_dump(mode="json", by_alias=True)

    @app.post("/v1/jobs", dependencies=[Depends(require_token)])
    async def start_job(request: Request):
        """Lange Aufgabe im Hintergrund starten: Die App fragt das Ergebnis danach ab, statt
        minutenlang eine Verbindung offen zu halten (die unterwegs gern getrennt wird)."""
        req = await _parse_body(request, JobRequest)
        if req.path not in JOB_PATHS:
            raise ApiError("Diese Aufgabe gibt es nicht.")
        now = time.monotonic()
        for old in [k for k, j in jobs.items() if now - j.created > JOB_TTL_S]:
            jobs.pop(old).task.cancel()
        if sum(1 for j in jobs.values() if j.content is None) >= MAX_RUNNING_JOBS:
            raise ApiError("Es laufen gerade zu viele Aufgaben. Bitte gleich nochmal versuchen.", 429)
        headers = {"authorization": request.headers.get("authorization", "")}

        async def run(job: Job) -> None:
            try:
                transport = httpx.ASGITransport(app=app)
                async with httpx.AsyncClient(transport=transport, base_url="http://job") as inner:
                    answer = await inner.post(req.path, json=req.body, headers=headers, timeout=None)
                job.status, job.content = answer.status_code, answer.content
            except asyncio.CancelledError:
                raise
            except Exception:
                log.exception("Aufgabe %s ist gescheitert", req.path)
                job.status = 500
                job.content = json.dumps({"error": "Der Server hatte ein Problem. Bitte nochmal versuchen."}).encode()

        job_id = secrets.token_urlsafe(16)
        job = Job(created=now)
        job.task = asyncio.create_task(run(job))
        jobs[job_id] = job
        return JSONResponse({"jobId": job_id}, status_code=202)

    @app.get("/v1/jobs/{job_id}", dependencies=[Depends(require_token)])
    async def read_job(job_id: str):
        job = jobs.get(job_id)
        if job is None or time.monotonic() - job.created > JOB_TTL_S:
            raise ApiError("Diese Anfrage gibt es nicht mehr. Bitte nochmal versuchen.", 404)
        if job.content is None:
            return JSONResponse({"status": "running"}, status_code=202)
        return Response(content=job.content, status_code=job.status, media_type="application/json")

    @app.post("/v1/plan/concepts", dependencies=[Depends(require_token)])
    async def plan_concepts(request: Request):
        # Was im Hintergrund läuft („Eure Skizze“), endet mit der Anfrage, auch bei Fehlern.
        background: list[asyncio.Task] = []
        try:
            return await concepts_response(request, background)
        finally:
            for task in background:
                if not task.done():
                    task.cancel()

    async def concepts_response(request: Request, background: list[asyncio.Task]):
        started = time.monotonic()
        req = await _parse_body(request, ConceptsRequest)
        # Ein Carport steht für sich hinter der Einfahrt, nicht als Raum im Haus.
        req = req.model_copy(update={"program": without_outside_carport(req.program, req.outdoor)})
        provider_id, provider = pick_provider("concepts", req.provider)
        limits = time_limits(provider_id)
        brief = req.brief.strip()[:MAX_BRIEF_CHARS]
        wishes = all_wishes(req.requirements, req.program)
        program = _with_musts(req.program, wishes)
        sketch = req.sketch if req.sketch is not None and req.sketch.rooms else None
        pairs = neighbours(sketch) if sketch is not None else []
        if sketch is not None:
            try:
                check_sketch(sketch, req.program)
            except ConceptError as exc:
                raise ApiError(str(exc), 422) from None
            program = _with_neighbours(program, pairs)
        open_ids = open_parking_ids(req.program, req.outdoor)

        def resolve_one(
            concept: Concept, notes: list[str] | None = None, base: RoomProgram | None = None,
            fail: bool = False,
        ):
            base = base or program
            try:
                item = resolve(
                    concept, base, anchor=req.program.envelope, keep_position=False
                )
            except ConceptError as exc:
                if fail:
                    raise
                if notes is not None:
                    notes.append(f"Idee „{concept.title}“ verworfen: {exc}")
                return None
            # Hülle passgenau zur Erdgeschossfläche: Dann füllen die Räume die Form ganz.
            try:
                item = resolve(
                    fit_to_program(concept, req.program), base,
                    anchor=req.program.envelope, keep_position=False,
                )
            except ConceptError:
                pass
            return with_garden_side(with_carport_side(item, req.outdoor), req.outdoor)

        deadline = started + limits.concepts_total_s
        gate = asyncio.Semaphore(MAX_PARALLEL_SOLVES)

        async def build(
            item, drawn: Sketch | None = None, beside: Sequence[BesideRule] = ()
        ) -> ConceptResult:
            async with gate:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return ConceptResult(
                        concept=item.concept, status=SolveStatus.TIMEOUT, candidate=None,
                        message="Die Zeit für diese Idee ist abgelaufen.",
                        envelope=item.envelope, cutouts=item.cutouts,
                    )
                # Erst mit der Garage fest am Hausrand vor der Einfahrt; geht das mit dieser
                # Hausform nicht, als Wunsch (dann steht es als nicht erfüllt in der Liste).
                near = near_layout(drawn, item.envelope) if drawn is not None else None
                strict = with_garage_corner(item, req.outdoor, Priority.REQUIRED)
                result = None
                if strict is not item:
                    result = await asyncio.to_thread(
                        solve_filled, item.program, candidates=1,
                        time_limit_s=min(CONCEPT_SOLVE_S, remaining),
                        fallback_s=min(CONCEPT_SOLVE_S, remaining),
                        cutouts=item.cutouts, facade=strict.facade, near=near, beside=beside,
                    )
                    remaining = deadline - time.monotonic()
                if result is None or not (result.status == SolveStatus.OK and result.candidates):
                    result = await asyncio.to_thread(
                        solve_filled, item.program, candidates=1,
                        time_limit_s=max(1.0, min(CONCEPT_SOLVE_S, remaining)),
                        fallback_s=max(1.0, min(2 * CONCEPT_SOLVE_S, remaining)),
                        cutouts=item.cutouts, near=near, beside=beside,
                        facade=with_garage_corner(item, req.outdoor).facade,
                    )
                ok = result.status == SolveStatus.OK and result.candidates
                candidate, message = (result.candidates[0] if ok else None), result.message
                envelope, cutouts, outdoor = item.envelope, item.cutouts, None
                if candidate is not None:
                    candidate, note = await asyncio.to_thread(
                        add_upper, item.program, candidate, cutouts=item.cutouts,
                        time_limit_s=max(1.0, min(UPPER_SOLVE_S, deadline - time.monotonic())),
                        open_ids=open_ids,
                    )
                    if note:
                        message = f"{message} {note}"
                if candidate is not None and req.outdoor is not None:
                    elements, hedges = parse_outdoor(
                        gardens.get(item.concept.title), item.program, req.outdoor
                    )
                    site = await asyncio.to_thread(
                        plan_site, item.program, candidate.layout, envelope, cutouts,
                        req.outdoor, elements, hedges, move=req.outdoor.free_placement,
                    )
                    if site.moved:
                        moved = item.program.model_copy(update={"envelope": site.envelope})
                        report = validate(moved, site.layout, cutouts=site.cutouts)
                        candidate = Candidate(layout=site.layout, report=report)
                        envelope, cutouts = site.envelope, site.cutouts
                    outdoor = site.outdoor
                checked = (
                    check_wishes(wishes, item.program, candidate.layout, req.outdoor, outdoor)
                    if candidate is not None else []
                )
            return ConceptResult(
                concept=item.concept, status=result.status, candidate=candidate,
                message=message, envelope=envelope, cutouts=cutouts, outdoor=outdoor,
                wishes=checked,
                complete=candidate is None or not _lacks_upper(item.program, candidate.layout),
            )

        gardens: dict = {}
        sketch_task = None
        if sketch is not None:
            # Die Hausform früh festlegen. Ein Umriss, der nicht geht (Form, Budget, Grundstück,
            # Größe), kostet nicht die Anfrage: Dann wird es das schlichte Rechteck aus den Angaben.
            full = covers(sketch, req.program)
            sketch_item, failure = None, ""
            concept, exact = sketch_concept(sketch)
            # Eine unvollständige Skizze sagt nichts über die Hausform: schlichtes Rechteck.
            env = req.program.envelope
            plain = concept.model_copy(update={
                "envelope_width_mm": env.width_mm, "envelope_depth_mm": env.depth_mm,
                "cutouts": [],
            })
            if full:
                try:
                    sketch_item = resolve_one(concept, fail=True)
                except (ConceptError, ValidationError):
                    full, exact = False, False
            else:
                exact = True
            if sketch_item is None:
                try:
                    sketch_item = resolve_one(plain, fail=True)
                except ConceptError as exc:
                    failure = str(exc)
                except ValidationError as exc:
                    failure = _german_message(exc)
            directed = directed_neighbours(sketch)

            def rules(priority: Priority) -> list[BesideRule]:
                return [BesideRule(a, b, side, priority) for a, b, side in directed]

            async def build_sketch() -> ConceptResult | None:
                """„Eure Skizze“: ohne KI aus den Kästchen. Die Lage der Nachbarn (links, rechts,
                oben, unten) gilt erst als Pflicht, geht das nicht, als Wunsch. Nur eine
                vollständige Skizze gibt auch Hausform und ungefähre Lage vor."""
                try:
                    return await build_drawn()
                except Exception:
                    log.exception("Eure Skizze konnte nicht gebaut werden")
                    return None

            async def build_drawn() -> ConceptResult:
                if sketch_item is None:
                    # Nicht einmal das schlichte Rechteck geht: gescheitert, mit Grund.
                    return ConceptResult(
                        concept=plain, status=SolveStatus.INFEASIBLE, candidate=None,
                        message=failure, envelope=req.program.envelope, cutouts=[],
                    )
                drawn = sketch if full else None
                result = await build(sketch_item, drawn, rules(Priority.REQUIRED))
                if result.status != SolveStatus.OK or result.candidate is None:
                    second = await build(sketch_item, drawn, rules(Priority.PREFERRED))
                    if second.status == SolveStatus.OK and second.candidate is not None:
                        result = second.model_copy(
                            update={"message": second.message + SKETCH_FALLBACK}
                        )
                if not exact:
                    result = result.model_copy(
                        update={"message": result.message + SKETCH_SIMPLIFIED}
                    )
                return result

            sketch_task = asyncio.create_task(build_sketch())
            background.append(sketch_task)

        try:
            try:
                completion = await asyncio.wait_for(
                    provider.complete(
                        TASKS["concepts"]["system"],
                        concepts_prompt(min(req.count + EXTRA_IDEAS, MAX_IDEAS), req.wishes)
                        + (outdoor_prompt(req.outdoor, req.program) if req.outdoor else "")
                        + wishes_prompt(wishes)
                        + sketch_prompt(pairs),
                        cache_prefix=program_block(req.program, brief),
                    ),
                    limits.concepts_ai_s,
                )
            except TimeoutError:
                raise ApiError(AI_TIMEOUT_MESSAGE, 504) from None
            usage = Usage(
                input_tokens=completion.input_tokens,
                output_tokens=completion.output_tokens,
                provider=provider_id,
                model=completion.model,
            )
            try:
                data = extract_json(completion.text)
                gardens = split_outdoor(data) if req.outdoor else {}
                concepts, dropped = parse_concepts(data, req.program)
            except ConceptError as exc:
                raise ApiError(str(exc), 502) from None
        except (ApiError, ProviderError) as exc:
            built = await sketch_task if sketch_task is not None else None
            if built is None or built.candidate is None:
                # Nur ein fertiger Skizzen-Vorschlag kann ohne die KI allein dastehen.
                raise
            # Die Skizze braucht die KI nicht: Sie steht allein da, mit dem Grund der KI-Panne.
            return ConceptsResponse(
                results=[built], dropped=[exc.message],
                usage=Usage(
                    input_tokens=0, output_tokens=0, provider=provider_id,
                    model=getattr(provider, "model", ""),
                ),
            ).model_dump(mode="json", by_alias=True)
        resolved = []
        for concept in concepts:
            if len(resolved) >= min(req.count + EXTRA_IDEAS, MAX_IDEAS):
                break
            item = resolve_one(concept, dropped)
            if item is not None:
                resolved.append(item)

        results = list(await asyncio.gather(*(build(item) for item in resolved)))

        # Kritiker-Durchgang: Ideen mit offenen Punkten gehen einmal zurück an die KI. Die
        # überarbeitete Fassung ersetzt die alte nur, wenn sie nachweislich besser ist.
        flawed = {r.concept.title: i for i, r in enumerate(results) if _open_points(r)}
        budget = min(limits.critic_ai_s, deadline - time.monotonic() - 2 * CONCEPT_SOLVE_S)
        improved = 0
        if CRITIC_ROUNDS and flawed and budget >= MIN_CRITIC_S:
            revised: list[Concept] = []
            try:
                second = await asyncio.wait_for(
                    provider.complete(
                        TASKS["concepts"]["system"],
                        critic_prompt([
                            (results[i].concept, _open_points(results[i]))
                            for i in flawed.values()
                        ]) + wishes_prompt(wishes),
                        cache_prefix=program_block(req.program, brief),
                    ),
                    budget,
                )
                revised, _ = parse_concepts(extract_json(second.text), req.program)
                usage = usage.model_copy(update={
                    "input_tokens": usage.input_tokens + second.input_tokens,
                    "output_tokens": usage.output_tokens + second.output_tokens,
                })
            except (TimeoutError, ProviderError, ConceptError) as exc:
                log.info("Kritiker ohne Ergebnis: %s", exc or type(exc).__name__)
            retries = [
                (flawed[c.title], item) for c in revised
                if c.title in flawed and (item := resolve_one(c)) is not None
            ]
            rebuilt = await asyncio.gather(*(build(item) for _, item in retries))
            for (index, _), new in zip(retries, rebuilt):
                if _score(new) > _score(results[index]):
                    results[index] = new
                    improved += 1
        # Entwürfe, die ein „Muss“ verletzen, zeigen wir nicht – solange genug andere bleiben.
        # Dasselbe gilt für Entwürfe, bei denen das Obergeschoss nicht geplant werden konnte.
        clean = [r for r in results if r.complete and not breaks_must(r.wishes)]
        if len(clean) >= MIN_CLEAN_RESULTS:
            dropped += [
                f"Idee „{r.concept.title}“ verworfen: "
                + ("Sie erfüllt nicht alle Pflicht-Wünsche." if r.complete else UPPER_MISSING)
                for r in results if not r.complete or breaks_must(r.wishes)
            ]
            results = clean
        # Die Entwürfe mit den meisten erfüllten Wünschen zuerst; gezeigt werden so viele wie gewünscht.
        results.sort(
            key=lambda r: (r.candidate is None, not r.complete, -sum(1 for w in r.wishes if w.met))
        )
        results = results[: req.count]
        if sketch_task is not None:
            built = await sketch_task
            if built is None:
                dropped.append(SKETCH_FAILED)
            else:
                results = [built, *results]
        log.info(
            "concepts via %s: %d Ideen, %d verworfen, %d vom Kritiker verbessert, %d/%d Tokens, %d ms",
            provider_id, len(results), len(dropped), improved, usage.input_tokens,
            usage.output_tokens,
            (time.monotonic() - started) * 1000,
        )
        return ConceptsResponse(
            results=list(results), dropped=dropped, usage=usage
        ).model_dump(mode="json", by_alias=True)

    @app.post("/v1/plan/refine", dependencies=[Depends(require_token)])
    async def plan_refine(request: Request):
        started = time.monotonic()
        req = await _parse_body(request, RefineRequest)
        garage_ids = {r.id for r in req.program.rooms if r.storey == 0 and r.type == RoomType.GARAGE}
        if not any(r.id in garage_ids for r in req.layout.rooms):
            req = req.model_copy(update={"program": without_outside_carport(req.program, req.outdoor)})
        if req.turn:
            req = _turned_request(req)
        ground = {room.id: room for room in req.layout.rooms if room.storey == 0}
        pinned: dict[str, Rect] = {}
        for rid in req.pinned:
            room = ground.get(rid)
            if room is None:
                raise ApiError(f"Festgehaltener Raum '{rid}' kommt im Grundriss nicht vor.")
            pinned[rid] = Rect(
                x_mm=room.x_mm, y_mm=room.y_mm, width_mm=room.width_mm, depth_mm=room.depth_mm
            )

        notes: list[str] = [TURNED_HOUSE] if req.turn else []
        usage: Usage | None = None
        explanation = ""
        # Die App kann das Raumprogramm geändert haben (Raum dazu, weg, größer, kleiner).
        base, resized = adapt_to_program(req.concept, req.program)
        if resized:
            notes.append(RESIZED_HOUSE)
        concept = base
        wish = req.wish.strip()
        limits = time_limits(None)
        if wish:
            provider_id, provider = pick_provider("refine", req.provider)
            limits = time_limits(provider_id)
            sides = room_sides(req.layout, req.envelope, req.program.plot.north_degrees)
            try:
                completion = await asyncio.wait_for(
                    provider.complete(
                        TASKS["refine"]["system"],
                        refine_prompt(base, sides, list(pinned), wish),
                        cache_prefix=program_block(
                            req.program, req.brief.strip()[:MAX_BRIEF_CHARS]
                        ),
                    ),
                    limits.refine_ai_s,
                )
            except TimeoutError:
                raise ApiError(AI_TIMEOUT_MESSAGE, 504) from None
            usage = Usage(
                input_tokens=completion.input_tokens,
                output_tokens=completion.output_tokens,
                provider=provider_id,
                model=completion.model,
            )
            try:
                data = extract_json(completion.text)
                concept = _refined_concept(data, base, req.program)
                text = data.get("explanation")
                explanation = text.strip()[:MAX_EXPLANATION_CHARS] if isinstance(text, str) else ""
            except ConceptError as exc:
                notes.append(f"Den Wunsch konnte ich nicht umsetzen: {exc}")

        keep_position = bool(pinned)

        def resolve_or_none(item: Concept) -> ResolvedConcept | None:
            try:
                return resolve(item, req.program, anchor=req.envelope, keep_position=keep_position)
            except ConceptError as exc:
                notes.append(f"Den Wunsch konnte ich nicht umsetzen: {exc}")
                return None

        resolved = resolve_or_none(concept) if concept is not base else None
        if resolved is not None and not _pins_fit(resolved, pinned):
            concept = concept.model_copy(update={
                "envelope_width_mm": base.envelope_width_mm,
                "envelope_depth_mm": base.envelope_depth_mm,
                "cutouts": base.cutouts,
            })
            notes.append(KEPT_ENVELOPE)
            resolved = resolve_or_none(concept)
        if resolved is None:
            if concept is not base:
                concept, explanation = base, ""
            try:
                resolved = resolve(
                    concept, req.program, anchor=req.envelope, keep_position=keep_position
                )
            except ConceptError as exc:
                raise ApiError(str(exc)) from None

        lost: list[str] = []
        remaining = started + limits.refine_total_s - time.monotonic()
        if remaining <= 0:
            result_status, candidates, message = (
                SolveStatus.TIMEOUT, [], "Die Zeit für das Weiterentwickeln ist abgelaufen."
            )
        else:
            north = req.program.plot.north_degrees
            wished = frozenset(
                (w.room_id, envelope_side(w.side, north)) for w in _new_facade(base, concept)
            )
            resolved = with_garden_side(
                with_carport_side(with_garage_corner(resolved, req.outdoor), req.outdoor),
                req.outdoor, keep=wished,
            )
            affected = _affected_rooms(req, base, concept)
            # Wandert die Hülle (sie wird neu aufs Grundstück gesetzt), wandert das Vorlayout mit:
            # Verglichen wird die Lage im Haus, nicht auf dem Grundstück.
            dx = resolved.envelope.x_mm - req.envelope.x_mm
            dy = resolved.envelope.y_mm - req.envelope.y_mm
            near = Layout(rooms=[
                r.model_copy(update={"x_mm": r.x_mm + dx, "y_mm": r.y_mm + dy})
                for r in req.layout.rooms
            ])
            # Ein gedrehtes Haus wird ohnehin neu geordnet.
            steps = (None,) if req.turn else REFINE_STAY_STEPS
            for stay in steps:
                remaining = started + limits.refine_total_s - time.monotonic()
                gentle = stay is not None
                result = await asyncio.to_thread(
                    solve_filled, resolved.program, candidates=REFINE_PROPOSALS,
                    time_limit_s=max(MIN_GENTLE_S, min(
                        GENTLE_SOLVE_S / 2 if gentle else REFINE_SOLVE_S / 2, remaining)),
                    fallback_s=max(MIN_GENTLE_S, min(
                        GENTLE_SOLVE_S if gentle else REFINE_SOLVE_S, remaining)),
                    cutouts=resolved.cutouts, facade=resolved.facade,
                    fixed=pinned, near=near, min_diff=REFINE_MIN_DIFF,
                    stay=stay, free=affected,
                )
                if not gentle or (
                    result.status == SolveStatus.OK and result.candidates
                    and _new_facade_met(req, base, concept, result.candidates[0].layout,
                                        resolved.envelope)
                ):
                    break
            result_status, candidates, message = result.status, result.candidates, result.message
            with_upper, upper_notes = [], []
            for cand in candidates:
                # Klappt das Obergeschoss nicht auf Anhieb, bekommt es einmal doppelt so viel Zeit.
                for limit in (UPPER_SOLVE_S, 2 * UPPER_SOLVE_S):
                    done, note = await asyncio.to_thread(
                        add_upper, resolved.program, cand, cutouts=resolved.cutouts,
                        fixed=pinned, near=req.layout, time_limit_s=limit,
                        open_ids=open_parking_ids(req.program, req.outdoor),
                    )
                    if not _lacks_upper(resolved.program, done.layout):
                        break
                if _lacks_upper(resolved.program, done.layout):
                    lost.append(note)
                    continue
                with_upper.append(done)
                if note and note not in upper_notes:
                    upper_notes.append(note)
            if candidates and not with_upper:
                # Ein Haus, dem das Obergeschoss fehlt, ist kein Vorschlag: Der alte Stand bleibt.
                result_status = SolveStatus.INFEASIBLE
                message = f"{lost[0]} {UPPER_LOST}".strip()
            candidates = with_upper
            notes += [n for n in upper_notes if n not in notes]
        outdoors: list[OutdoorPlan] = []
        if req.outdoor is not None:
            elements = req.outdoor.elements or default_elements(req.program, req.outdoor)
            for cand in candidates:
                site = await asyncio.to_thread(
                    plan_site, resolved.program, cand.layout, resolved.envelope, resolved.cutouts,
                    req.outdoor, elements, req.outdoor.hedges, move=False,
                )
                outdoors.append(site.outdoor)
        wishes = all_wishes(req.requirements, req.program)
        checked = [
            check_wishes(wishes, resolved.program, cand.layout, req.outdoor,
                         outdoors[i] if i < len(outdoors) else None)
            for i, cand in enumerate(candidates)
        ]
        if result_status != SolveStatus.OK and pinned and not lost:
            message = PINS_INFEASIBLE
        log.info(
            "refine: %d festgehalten, Wunsch %s, %s, %d Vorschläge, %s Tokens, %d ms",
            len(pinned), "ja" if wish else "nein", result_status, len(candidates),
            f"{usage.input_tokens}/{usage.output_tokens}" if usage else "0",
            (time.monotonic() - started) * 1000,
        )
        return RefineResponse(
            concept=concept, explanation=explanation, envelope=resolved.envelope,
            cutouts=resolved.cutouts, status=result_status, candidates=candidates,
            message=message, notes=notes, usage=usage, outdoors=outdoors, wishes=checked,
        ).model_dump(mode="json", by_alias=True)

    @app.post("/v1/site/concepts", dependencies=[Depends(require_token)])
    async def site_concepts(request: Request):
        """Grundstückskonzepte: Die KI entwirft (ohne Koordinaten), der Server setzt die Flächen."""
        started = time.monotonic()
        req = await _parse_body(request, GardenRequest)
        provider_id, provider = pick_provider("garden", req.provider)
        wishes = [" ".join(w.split())[:40] for w in req.wishes if w.strip()]
        try:
            completion = await asyncio.wait_for(
                provider.complete(
                    GARDEN_SYSTEM,
                    garden_prompt(req.site, wishes, " ".join(req.style.split()), req.notes, req.count),
                ),
                GARDEN_AI_S["cli" if provider_id in CLI_PROVIDER_IDS else "api"],
            )
        except TimeoutError:
            raise ApiError(AI_TIMEOUT_MESSAGE, 504) from None
        try:
            drafts, dropped = parse_drafts(extract_json(completion.text), req.site)
        except (GardenError, ConceptError) as exc:
            raise ApiError(f"{exc} Bitte nochmal versuchen.", 502) from None
        concepts = []
        for draft in drafts[: req.count]:
            result = await asyncio.to_thread(place_garden, req.site, draft.elements)
            concepts.append(finish_garden(draft, req.site, result))
        usage = Usage(
            input_tokens=completion.input_tokens, output_tokens=completion.output_tokens,
            provider=provider_id, model=completion.model,
        )
        log.info(
            "garden via %s: %d Konzepte, %d verworfen, %d/%d Tokens, %d ms",
            provider_id, len(concepts), len(dropped), completion.input_tokens,
            completion.output_tokens, (time.monotonic() - started) * 1000,
        )
        return {
            "concepts": [c.model_dump(mode="json", by_alias=True) for c in concepts],
            "dropped": dropped,
            "usage": usage.model_dump(mode="json", by_alias=True),
        }

    @app.post("/v1/interview/advice", dependencies=[Depends(require_token)])
    async def interview_advice(request: Request):
        """Rat des Architekten am Ende eines Interview-Kapitels (Text + geprüfte Vorschläge)."""
        started = time.monotonic()
        req = await _parse_body(request, AdviceRequest)
        provider_id, provider = pick_provider("advice", req.provider)
        try:
            completion = await asyncio.wait_for(
                provider.complete(ADVICE_SYSTEM, advice_prompt(req)),
                ADVICE_AI_S["cli" if provider_id in CLI_PROVIDER_IDS else "api"],
            )
        except TimeoutError:
            raise ApiError(AI_TIMEOUT_MESSAGE, 504) from None
        try:
            text, suggestions = parse_advice(extract_json(completion.text), req)
        except (AdviceError, ConceptError) as exc:
            raise ApiError(f"{exc} Bitte nochmal versuchen.", 502) from None
        usage = Usage(
            input_tokens=completion.input_tokens, output_tokens=completion.output_tokens,
            provider=provider_id, model=completion.model,
        )
        log.info(
            "advice via %s: %d Vorschläge, %d/%d Tokens, %d ms", provider_id, len(suggestions),
            completion.input_tokens, completion.output_tokens,
            (time.monotonic() - started) * 1000,
        )
        return AdviceResponse(
            text=text, suggestions=suggestions, usage=usage
        ).model_dump(mode="json", by_alias=True, exclude_none=True)

    @app.get("/v1/plan/fixtures", dependencies=[Depends(require_token)])
    async def plan_fixtures():
        return [{"id": fid, "name": load_fixture(fid)[0]} for fid in FIXTURE_IDS]

    @app.get("/v1/plan/fixtures/{fixture_id}", dependencies=[Depends(require_token)])
    async def plan_fixture(fixture_id: str):
        try:
            _, program = load_fixture(fixture_id)
        except KeyError:
            raise ApiError("Nicht gefunden.", 404) from None
        return program.model_dump(mode="json", by_alias=True)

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
