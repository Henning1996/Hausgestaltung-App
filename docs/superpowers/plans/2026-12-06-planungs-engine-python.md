# Planungs-Engine (Python) – Implementierungsplan Phase 1, Teil A

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Der HausPlaner-Server wird ein Python-Dienst, der aus einem strukturierten Raumprogramm mehrere geometrisch gültige, deterministisch geprüfte Grundriss-Kandidaten erzeugt – und unlösbare Programme als solche meldet.

**Architecture:** Ein modularer Monolith in `server/` (FastAPI). Ein kanonisches Datenmodell (Pydantic, ganzzahlige Millimeter, stabile IDs) wird von Validator und Solver geteilt. Der Validator ist die maßgebliche Instanz: Jeder Solver-Kandidat läuft durch ihn, bevor er ausgeliefert wird. Die bestehende KI-Anbindung (`/v1/ai/complete`) wird 1:1 aus Node portiert, damit die App unverändert weiterläuft.

**Tech Stack:** Python 3.12, FastAPI, Uvicorn, Pydantic 2, OR-Tools CP-SAT, `anthropic`, `openai`, pytest + httpx (TestClient), uv, Docker auf dem Strato-Server (x86_64).

**Spec:** `docs/konzept/ki-hausplaner-konzept.md` (Abschnitte 5.5, 5.6, 6, 10 Phase 1, 12, 15). Architektur-Entscheidungen vom 2026-12-06: Frontend bleibt die iPhone-App; Server wird Python.

**Nicht in diesem Plan (Teil B, eigener Plan):** App-Integration (Raumprogramm-Editor, Kandidaten anzeigen, Prüfstatus in der App, Umstellung der App auf Millimeter/IDs). Wände, Türen, Erschließung, Treppen, Mehrgeschossigkeit im Solver, Grundstückspolygone.

## Global Constraints

- Leitprinzip: „Die KI plant, die Software konstruiert und prüft.“ Keine Geometrie aus KI-Texten in Engine-Ergebnissen.
- Interne Maßeinheit: ganzzahlige Millimeter (`int`). Flächen in der API als m² (`float`), berechnet aus der Geometrie.
- Koordinaten: (0, 0) = linke obere Ecke des Grundstücks, x nach rechts, y nach unten (wie das bestehende Austauschformat).
- Prüfstatus exakt: `PASS`, `FAIL`, `WARNING`, `NOT_CHECKED`.
- Nicht implementierte Prüfungen erscheinen in jedem Bericht als `NOT_CHECKED`.
- Ein Ergebnis gilt nur als gültig, wenn kein `FAIL` enthalten ist. Ein Gesamtwert darf nie ein `FAIL` verdecken.
- Unlösbare Programme liefern Status `INFEASIBLE` mit Begründung, niemals einen ungültigen Kandidaten.
- Raumtypen exakt wie in der App (`HausPlaner/Logic/Kinds.swift`): `living, kitchen, dining, bedroom, child, bath, wc, office, utility, storage, hallway, technical, other`.
- Bestehender API-Vertrag bleibt: `GET /health`, `GET /v1/config`, `POST /v1/ai/complete` mit identischen JSON-Feldern, Statuscodes und deutschen Fehlermeldungen wie `server/src/app.mjs`.
- Umgebungsvariablen unverändert: `APP_TOKEN`, `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `ANTHROPIC_MODEL` (Default `claude-opus-5-5`), `ANTHROPIC_EFFORT` (Default `medium`), `OPENAI_MODEL` (Default `gpt-5`), `TASK_<NAME>_PROVIDER`, `PORT` (Default 8080).
- Container-Name `hausplaner-server`, Host-Port 4020, Verzeichnis `/opt/hausplaner` – die bestehende `.env` dort wird weiterverwendet, nie überschrieben.
- Fehlermeldungen an die App auf Deutsch.

## Review Focus

1. **Raum dicker als die Hülle** (Mindestbreite > Hüllentiefe): Solver muss sofort `INFEASIBLE` mit Raum-ID melden, nicht bis zum Zeitlimit suchen. → Test in Task 5.
2. **Zeitlimit ohne Lösung**: Status `TIMEOUT` (nicht `INFEASIBLE`), weil Unlösbarkeit nicht bewiesen ist. → Test in Task 5.
3. **Beziehung auf unbekannte Raum-ID oder doppelte IDs** im Programm: 422 mit klarer Meldung statt Absturz im Solver. → Test in Task 2.
4. **Räume, die sich nur an der Kante berühren**, gelten nicht als Überlappung; Eck-Berührung zählt nicht als Nachbarschaft. → Tests in Task 3.
5. **Hülle außerhalb des Grundstücks**: Programm wird mit 422 abgelehnt. → Test in Task 2.

---

## Dateistruktur

```
server/
  pyproject.toml            Abhängigkeiten, pytest-Konfig
  uv.lock
  Dockerfile, docker-compose.yml, .env.example, .dockerignore, .gitignore
  hausplaner/
    __init__.py
    settings.py             Settings aus Umgebungsvariablen
    main.py                 create_app(), Routen, Auth
    ai/providers.py         Provider-Protokoll, Anthropic/OpenAI, ProviderError
    ai/tasks.py             TASKS (Systemprompts je Aufgabe)
    model/schema.py         Kanonisches Datenmodell (Pydantic)
    engine/geometry.py      Rechteck-Operationen in mm
    engine/validate.py      Deterministischer Validator
    engine/solver.py        CP-SAT-Platzierung
    fixtures/*.json         Test-Raumprogramme
  tests/
    test_api_ai.py, test_schema.py, test_geometry.py, test_validate.py,
    test_solver.py, test_api_engine.py, test_fixtures.py
```

Der Node-Code (`server/src`, `server/test`, `package.json`, `package-lock.json`, `node_modules`) wird in Task 1 entfernt.

---

### Task 1: Python-Server mit portierter KI-Anbindung

**Files:**
- Create: `server/pyproject.toml`, `server/hausplaner/{__init__,settings,main}.py`, `server/hausplaner/ai/{__init__,providers,tasks}.py`, `server/tests/test_api_ai.py`
- Modify: `server/Dockerfile`, `server/.gitignore`, `server/.dockerignore`, `README.md` (Abschnitt KI-Server: Tests `cd server && uv run pytest`)
- Delete: `server/src/`, `server/test/`, `server/package.json`, `server/package-lock.json`

**Interfaces:**
- Produces:
  - `Settings` (dataclass) mit `from_env(env: Mapping[str, str]) -> Settings`; Felder wie Global Constraints; `task_provider(task: str) -> str | None`.
  - `class ProviderError(Exception)` mit `status: int` (Default 502) und `message: str`.
  - `class Provider(Protocol)`: `id: str`, `label: str`, `model: str`, `async complete(system: str, prompt: str) -> Completion`; `Completion = (text: str, model: str)` als dataclass.
  - `create_providers(settings: Settings) -> dict[str, Provider]` – nur Anbieter mit Schlüssel.
  - `create_app(settings: Settings, providers: dict[str, Provider]) -> FastAPI`.
  - `require_token` als FastAPI-Dependency (wiederverwendet in Task 6).

- [ ] **Step 1: Projekt anlegen** – `uv init --package` vermeiden; `pyproject.toml` von Hand: `requires-python = ">=3.12"`, deps `fastapi`, `uvicorn[standard]`, `pydantic>=2`, `ortools`, `anthropic`, `openai`; dev-Gruppe `pytest`, `httpx`. `uv sync` muss durchlaufen.

- [ ] **Step 2: Tests schreiben** – `tests/test_api_ai.py` portiert alle 8 Fälle aus `server/test/app.test.mjs` mit FastAPI `TestClient` und Fake-Providern (gleiche Erwartungen, gleiche Meldungen):
  - `test_health_needs_no_token` → 200, `{"ok": true}`
  - `test_wrong_or_missing_token_is_401` (ohne Header, `Bearer falsch`)
  - `test_without_app_token_everything_locked` (`APP_TOKEN=""`, Header `Bearer ` → 401)
  - `test_default_provider_from_task_setting` (`TASK_FLOORPLAN_PROVIDER=openai` → `{"text": "antwort von openai", "provider": "openai", "model": "openai-model"}`)
  - `test_app_can_choose_provider` (`provider: "anthropic"`)
  - `test_missing_key_gives_readable_503` (Fehlertext enthält `openai`)
  - `test_unknown_task_and_blank_prompt_are_400`
  - `test_provider_error_is_passed_through` (`ProviderError("Kaputt", 503)` → 503, `{"error": "Kaputt"}`)
  - Fehlerantworten haben immer die Form `{"error": "<deutscher Text>"}` (eigener Exception-Handler, kein FastAPI-`detail`).

- [ ] **Step 3: Tests laufen lassen** – `cd server && uv run pytest tests/test_api_ai.py -q` → FAIL (Modul fehlt).

- [ ] **Step 4: Implementieren** – Routen und Meldungen exakt wie `server/src/app.mjs`; Token-Vergleich mit `hmac.compare_digest`; Body-Limit 25 MB → 413 „Die Anfrage ist zu groß.“.
  Anthropic-Provider mit dem offiziellen SDK (`anthropic.AsyncAnthropic`), wie bisher: `client.beta.messages.stream(model=…, max_tokens=64000, thinking={"type": "adaptive"}, output_config={"effort": effort}, betas=["server-side-fallback-2026-07-01"], fallbacks="default", system=…, messages=[…])` → `await stream.get_final_message()`; `stop_reason == "refusal"` → ProviderError „Claude hat die Anfrage abgelehnt.“, `"max_tokens"` → „…zu lang und wurde abgeschnitten.“. Fehlerzuordnung wie `mapAnthropicError` (AuthenticationError, RateLimitError→503, BadRequestError, APIConnectionError→503, APIStatusError). OpenAI analog mit `openai.AsyncOpenAI().chat.completions.create` und `mapOpenAIError`. Vor dem Schreiben die SDK-Namen gegen die installierten Pakete prüfen (`uv run python -c "import anthropic; print(anthropic.AsyncAnthropic)"`).

- [ ] **Step 5: Tests grün** – `uv run pytest -q` → 8 passed.

- [ ] **Step 6: Dockerfile umstellen** – `python:3.12-slim`, uv aus `ghcr.io/astral-sh/uv` kopieren, `uv sync --frozen --no-dev`, Nutzer ohne Root, `CMD uvicorn hausplaner.main:app --host 0.0.0.0 --port ${PORT:-8080} --timeout-keep-alive 900`. `hausplaner/main.py` stellt dafür ein Modul-Level `app` bereit, das `Settings.from_env(os.environ)` nutzt und ohne `APP_TOKEN` mit Fehlermeldung beendet. Lokal: `docker build server` erfolgreich.

- [ ] **Step 7: Commit** – `git commit -m "Server: Node durch Python/FastAPI ersetzt, KI-Anbindung portiert"`

---

### Task 2: Kanonisches Datenmodell

**Files:**
- Create: `server/hausplaner/model/{__init__,schema}.py`, `server/tests/test_schema.py`

**Interfaces:**
- Produces (Pydantic v2, `extra="forbid"`, JSON-Feldnamen in camelCase via `alias_generator=to_camel`, `populate_by_name=True`):
  - `RoomType(StrEnum)` – Werte aus Global Constraints.
  - `Priority(StrEnum)`: `required`, `preferred`.
  - `RelationType(StrEnum)`: `adjacent`, `open_connection`. (Phase 1 prüft beide gleich: gemeinsame Wand ≥ `MIN_SHARED_WALL_MM`.)
  - `Rect`: `x_mm: int`, `y_mm: int`, `width_mm: int (>0)`, `depth_mm: int (>0)`; Properties `right`, `bottom`, `area_m2`.
  - `Plot`: `width_mm: int (>0)`, `depth_mm: int (>0)`, `north_degrees: float = 0`.
  - `RoomRequirement`: `id: str` (Regex `^[a-z0-9][a-z0-9-]*$`), `name: str`, `type: RoomType`, `storey: int = 0` (0..1), `target_area_m2: float (>0)`, `area_tolerance_pct: float = 10`, `min_width_mm: int = 2000`, `priority: Priority = required`.
  - `Relationship`: `from_id: str` (JSON `from`), `to_id: str` (JSON `to`), `type: RelationType`, `priority: Priority`.
  - `RoomProgram`: `schema_version: Literal["1.0"]`, `plot: Plot`, `envelope: Rect`, `rooms: list[RoomRequirement]` (≥1), `relationships: list[Relationship] = []`.
    Model-Validator: IDs eindeutig; Beziehungen nur auf bekannte IDs, nicht auf sich selbst; Hülle liegt im Grundstück. Fehlertexte deutsch, mit der betroffenen ID.
  - `PlacedRoom(Rect)`: `id: str`, `storey: int = 0`.
  - `Layout`: `rooms: list[PlacedRoom]`.
  - Konstanten: `MIN_SHARED_WALL_MM = 1000`, `MAX_ASPECT_RATIO = 2.5`.

- [ ] **Step 1: Tests schreiben** – `tests/test_schema.py`:
  - `test_parses_camel_case_json`: Beispiel mit `schemaVersion`, `targetAreaM2`, `minWidthMm`, Beziehung `{"from": "wohnen", "to": "kueche", "type": "open_connection", "priority": "required"}` → `program.relationships[0].from_id == "wohnen"`.
  - `test_rect_area`: `Rect(x_mm=0, y_mm=0, width_mm=4000, depth_mm=3500).area_m2 == 14.0`.
  - `test_duplicate_ids_rejected` (Meldung enthält die ID).
  - `test_relationship_to_unknown_room_rejected` (Meldung enthält die unbekannte ID).
  - `test_envelope_outside_plot_rejected`.
  - `test_invalid_id_and_unknown_field_rejected` (`"Wohnen 1"` als ID; Zusatzfeld `"foo"`).

- [ ] **Step 2: FAIL prüfen** – `uv run pytest tests/test_schema.py -q`.
- [ ] **Step 3: Implementieren** in `model/schema.py`.
- [ ] **Step 4: PASS prüfen.**
- [ ] **Step 5: Commit** – `"Engine: kanonisches Datenmodell"`

---

### Task 3: Geometrie-Grundfunktionen

**Files:**
- Create: `server/hausplaner/engine/{__init__,geometry}.py`, `server/tests/test_geometry.py`

**Interfaces:**
- Consumes: `Rect` (Task 2).
- Produces:
  - `overlap_area_mm2(a: Rect, b: Rect) -> int` – 0 bei reiner Kantenberührung.
  - `contains(outer: Rect, inner: Rect) -> bool` – Rand zählt als innen.
  - `shared_wall_mm(a: Rect, b: Rect) -> int` – Länge der gemeinsamen Kante, wenn sich die Rechtecke an einer Kante berühren; 0 bei Eckberührung, Abstand oder Überlappung.

- [ ] **Step 1: Tests schreiben** – `tests/test_geometry.py` mit Rechtecken in mm:
  - `test_touching_edges_do_not_overlap`: (0,0,4000,3000) und (4000,0,3000,3000) → `overlap_area_mm2 == 0`, `shared_wall_mm == 3000`.
  - `test_partial_shared_wall`: (0,0,4000,3000) und (4000,1000,3000,4000) → `shared_wall_mm == 2000`.
  - `test_corner_touch_is_not_a_wall`: (0,0,4000,3000) und (4000,3000,2000,2000) → 0.
  - `test_overlap_area`: (0,0,4000,3000) und (3000,2000,4000,3000) → `1000*1000`.
  - `test_overlapping_rooms_share_no_wall` → `shared_wall_mm == 0`.
  - `test_contains_includes_border` und `test_contains_rejects_protrusion`.
- [ ] **Step 2: FAIL prüfen.**
- [ ] **Step 3: Implementieren** (reine Integer-Arithmetik, keine Shapely-Abhängigkeit in Phase 1).
- [ ] **Step 4: PASS prüfen.**
- [ ] **Step 5: Commit** – `"Engine: Geometrie-Grundfunktionen"`

---

### Task 4: Deterministischer Validator

**Files:**
- Create: `server/hausplaner/engine/validate.py`, `server/tests/test_validate.py`

**Interfaces:**
- Consumes: `RoomProgram`, `Layout`, `PlacedRoom` (Task 2); Funktionen aus Task 3.
- Produces:
  - `CheckStatus(StrEnum)`: `PASS`, `FAIL`, `WARNING`, `NOT_CHECKED`.
  - `CheckResult` (Pydantic): `rule_id: str`, `status: CheckStatus`, `element_ids: list[str]`, `message: str`.
  - `ValidationReport` (Pydantic): `valid: bool` (= kein FAIL), `results: list[CheckResult]`, `metrics: Metrics`.
  - `Metrics`: `total_room_area_m2: float`, `envelope_area_m2: float`, `area_deviation_m2: float` (Summe der Absolutabweichungen von der Zielfläche).
  - `validate(program: RoomProgram, layout: Layout, previous: Layout | None = None, locked_ids: list[str] = []) -> ValidationReport`.

**Regeln (rule_id → Verhalten):**

| rule_id | PASS | bei Verstoß |
|---|---|---|
| `room.present` | Raum platziert | required: FAIL, preferred: WARNING |
| `room.unknown` | – | WARNING, wenn ein platzierter Raum nicht im Programm steht |
| `room.storey` | Geschoss wie gefordert | FAIL |
| `geometry.no_overlap` | keine Überlappung im selben Geschoss | FAIL je Paar, beide IDs |
| `envelope.inside` | Raum in der Hülle | FAIL |
| `area.target` | Fläche innerhalb ± Toleranz | required: FAIL, preferred: WARNING; Meldung nennt Soll, Ist, Toleranz in m² |
| `dims.min_width` | kürzere Seite ≥ `min_width_mm` | required: FAIL, preferred: WARNING |
| `relationship` | gemeinsame Wand ≥ `MIN_SHARED_WALL_MM` | required: FAIL, preferred: WARNING |
| `lock.unchanged` | gesperrter Raum identisch zu `previous` | FAIL; nur geprüft, wenn `previous` gegeben |
| `access.doors`, `openings`, `stairs`, `plot.buildable_area`, `walls` | – | immer `NOT_CHECKED` mit Text „Noch nicht implementiert.“ |

Eine Regel liefert ein `CheckResult` pro geprüftem Element (bzw. Paar), damit die App gezielt markieren kann. Reihenfolge der Ergebnisse stabil (nach rule_id, dann element_ids).

- [ ] **Step 1: Tests schreiben** – `tests/test_validate.py` mit einem kleinen Programm (Hülle 0,0,10000×8000; Räume `wohnen` 35 m² required, `kueche` 12 m² required, `buero` 12 m² preferred; Beziehung wohnen–kueche `open_connection` required):
  - `test_valid_layout_passes`: wohnen (0,0,7000,5000), kueche (7000,0,3000,4000), buero (0,5000,4000,3000) → `valid is True`, keine FAIL.
  - `test_overlap_fails_with_both_ids`.
  - `test_room_outside_envelope_fails`.
  - `test_area_out_of_tolerance`: required → FAIL, Meldung enthält „35“; preferred → WARNING, `valid` bleibt True.
  - `test_min_width`: Raum 1500 breit → FAIL.
  - `test_missing_required_room_fails_missing_preferred_warns`.
  - `test_required_relationship_without_shared_wall_fails`.
  - `test_locked_room_moved_fails` (mit `previous` und `locked_ids=["buero"]`).
  - `test_unimplemented_checks_are_visible`: alle fünf `NOT_CHECKED`-rule_ids im Bericht.
  - `test_metrics`: `total_room_area_m2 == 59.0`, `envelope_area_m2 == 80.0`.
- [ ] **Step 2: FAIL prüfen.**
- [ ] **Step 3: Implementieren.**
- [ ] **Step 4: PASS prüfen.**
- [ ] **Step 5: Commit** – `"Engine: deterministischer Validator"`

---

### Task 5: CP-SAT-Solver mit mehreren Kandidaten

**Files:**
- Create: `server/hausplaner/engine/solver.py`, `server/tests/test_solver.py`

**Interfaces:**
- Consumes: Datenmodell (Task 2), `validate` (Task 4).
- Produces:
  - `SolveStatus(StrEnum)`: `OK`, `INFEASIBLE`, `TIMEOUT`.
  - `Candidate` (Pydantic): `layout: Layout`, `report: ValidationReport`.
  - `SolveResult` (Pydantic): `status: SolveStatus`, `candidates: list[Candidate]`, `message: str`.
  - `solve(program: RoomProgram, *, candidates: int = 3, grid_mm: int = 500, time_limit_s: float = 10.0, seed: int = 0) -> SolveResult`.

**Modell (die Entscheidungen, die Tests nicht festlegen):**
- Phase 1 nur Geschoss 0: Räume mit `storey != 0` werden nicht platziert; `message` nennt sie.
- Alle Größen in Rastereinheiten (`grid_mm`). Hüllenmaße werden abgerundet.
- Pro Raum Größen-Optionen vorab aufzählen: alle (w, d) im Raster mit `min(w,d) ≥ min_width_mm`, `max/min ≤ MAX_ASPECT_RATIO`, Fläche innerhalb der Toleranz. Jede Option trägt ihre Abweichung von der Zielfläche (in 0,01 m²). Kopplung über `AddAllowedAssignments([w, d, dev], options)`.
- `x, y` als IntVar; `NewIntervalVar` je Achse; `AddNoOverlap2D`; Containment über Variablengrenzen.
- Required-Rooms: immer platziert. Preferred-Rooms: Präsenz-Boolean mit optionalen Intervallen; fehlender Raum kostet im Ziel.
- Beziehung = vier Fälle (links/rechts/oben/unten), je ein Boolean mit Berührungsgleichung und Überlappung der Gegenkante ≥ `MIN_SHARED_WALL_MM` (in Rastereinheiten aufgerundet); required: Summe ≥ 1; preferred: Boolean im Ziel.
- Ziel (minimieren): `1000·fehlende preferred Räume + 100·nicht erfüllte preferred Beziehungen + Summe Flächenabweichung`.
- Kandidaten 2..n: neu lösen mit Zusatzbedingung, dass sich mindestens `max(1, ceil(n_räume/3))` Räume in Position oder Größe von jedem bisherigen Kandidaten unterscheiden. Gesamtzeitlimit wird auf die Läufe verteilt.
- Vorprüfung vor dem Solver (sofortige, verständliche Ablehnung): Raum ohne zulässige Größenoption (Meldung nennt Raum-ID und Grund, z. B. Mindestbreite > Hüllentiefe); Summe der minimalen required-Flächen > Hüllenfläche (Meldung nennt beide Werte in m²).
- Jeder Kandidat wird mit `validate` geprüft; ein Kandidat mit `valid == False` wird verworfen und geloggt (darf nicht vorkommen, ist ein Bug).
- CP-SAT `INFEASIBLE` → `INFEASIBLE`; Zeitlimit ohne Lösung → `TIMEOUT`; mindestens eine Lösung → `OK` (auch wenn weniger Kandidaten als gewünscht; `message` sagt dann wie viele).
- Determinismus: `num_workers = 1`, `random_seed = seed`.

- [ ] **Step 1: Tests schreiben** – `tests/test_solver.py`:
  - `test_small_program_gives_valid_candidates`: Programm aus Task 4 → `status == OK`, `len(candidates) >= 2`, alle `report.valid`.
  - `test_candidates_differ`: Layouts der Kandidaten paarweise verschieden.
  - `test_required_relationship_holds`: wohnen/kueche teilen ≥ 1000 mm Wand in jedem Kandidaten.
  - `test_too_big_program_is_infeasible_with_reason`: Räume 3×40 m² required in 80-m²-Hülle → `INFEASIBLE`, `message` enthält „120“ und „80“.
  - `test_room_wider_than_envelope_reported_by_id`: `min_width_mm=9000` in 8000 tiefer **und** 10000 breiter Hülle mit Ziel 30 m² → `INFEASIBLE`, `message` enthält die Raum-ID.
  - `test_timeout_is_not_infeasible`: großes, lösbares Programm mit `time_limit_s=0.001` → `TIMEOUT`, keine Kandidaten.
  - `test_deterministic`: zweimal gleiche Eingabe und Seed → gleiche Layouts.
- [ ] **Step 2: FAIL prüfen.**
- [ ] **Step 3: Implementieren.**
- [ ] **Step 4: PASS prüfen**, zusätzlich Laufzeit: `uv run pytest tests/test_solver.py -q --durations=5` – kein Test über 15 s.
- [ ] **Step 5: Commit** – `"Engine: CP-SAT-Solver mit mehreren Kandidaten"`

---

### Task 6: Engine-API und Test-Raumprogramme

**Files:**
- Modify: `server/hausplaner/main.py`
- Create: `server/hausplaner/fixtures/{klein,referenz-eg,zu-gross,zu-schmal}.json`, `server/tests/test_api_engine.py`, `server/tests/test_fixtures.py`

**Interfaces:**
- Consumes: `require_token` (Task 1), `RoomProgram`/`Layout` (Task 2), `validate` (Task 4), `solve` (Task 5).
- Produces (alle mit Bearer-Token, JSON in camelCase):
  - `POST /v1/plan/validate` Body `{program, layout, previousLayout?, lockedIds?}` → `ValidationReport`.
  - `POST /v1/plan/solve` Body `{program, candidates? (1..5, Default 3), timeLimitS? (1..30, Default 10)}` → `SolveResult`. Solver läuft per `run_in_threadpool`, damit der Server nicht blockiert.
  - `GET /v1/plan/fixtures` → Liste `{id, name}`; `GET /v1/plan/fixtures/{id}` → `RoomProgram`.
  - Ungültiges Programm → 422 als `{"error": "<erste deutsche Validierungsmeldung>"}`.

**Fixtures:**
- `klein`: das Programm aus Task 4.
- `referenz-eg`: Erdgeschoss des Referenzhauses (Konzept Abschn. 11) als **illustrative Annahme**, Feld `name` sagt das: Wohnen/Essen 35 m², Küche 12 m², Speisekammer 4 m², zwei Büros je 12 m² (required, getrennt), Hauswirtschaft 8 m², WC 3 m², Diele 10 m² (Speisekammer und WC mit `minWidthMm: 1200`, sonst gilt der Default 2000); Beziehungen Wohnen–Küche `open_connection` required, Küche–Speisekammer `adjacent` required, Diele–Büros `adjacent` preferred; Hülle 12000×10000 auf Grundstück 17000×28000 im Norden (y klein). Keine erfundenen Grundstücksgrenzen über diese Rechteckannahme hinaus.
- `zu-gross`: wie in Task 5.
- `zu-schmal`: wie in Task 5.

- [ ] **Step 1: Tests schreiben**
  - `test_api_engine.py`: `test_validate_endpoint_returns_report`, `test_solve_endpoint_returns_candidates` (`klein`), `test_invalid_program_gives_422_german_error` (doppelte ID), `test_engine_endpoints_require_token`, `test_candidate_limit_enforced` (`candidates: 9` → 422).
  - `test_fixtures.py`: `test_all_fixtures_parse`; `test_feasible_fixtures_solve` (`klein`, `referenz-eg` → OK, alle Kandidaten valid, Zeitlimit 20 s); `test_infeasible_fixtures_report` (`zu-gross`, `zu-schmal` → INFEASIBLE mit nichtleerer `message`).
- [ ] **Step 2: FAIL prüfen.**
- [ ] **Step 3: Implementieren.** Falls `referenz-eg` mit den Standardwerten nicht lösbar ist: das ist ein Befund, kein Grund, Anforderungen still zu ändern – Werte mit Begründung im Fixture-`name`/Commit anpassen und dem Nutzer melden.
- [ ] **Step 4: PASS prüfen** – `uv run pytest -q` komplett grün.
- [ ] **Step 5: Commit** – `"Engine: API für Prüfung und Planung, Test-Raumprogramme"`

---

### Task 7: Deploy auf den Strato-Server

**Files:**
- Modify: `server/docker-compose.yml` (unverändert lassen, falls passend), `README.md` (Endpunkte und Deploy-Befehl aktualisieren)

- [ ] **Step 1: Deploy** – `rsync -a --delete --exclude .venv --exclude .env --exclude __pycache__ server/ strato:/opt/hausplaner/` (schließt `.env` aus, damit Schlüssel erhalten bleiben), dann `ssh strato 'cd /opt/hausplaner && docker compose up -d --build'`.
- [ ] **Step 2: Prüfen von außen** (Token aus `Config/Secrets.xcconfig`, nie ausgeben):
  - `curl http://212.132.75.96:4020/health` → `{"ok":true}`
  - `GET /v1/config` mit Token → 200
  - `POST /v1/ai/complete` ohne KI-Schlüssel → 503 „Auf dem Server ist noch kein KI-API-Schlüssel hinterlegt.“ (bzw. echte Antwort, falls Schlüssel inzwischen eingetragen)
  - `POST /v1/plan/solve` mit Fixture `klein` → `status: OK`
  - `docker logs hausplaner-server` ohne Fehler.
- [ ] **Step 3: App-Regression** – bestehende App auf dem iPhone öffnen, KI-Entwurf → „Grundriss erstellen“ liefert dieselbe Meldung wie vorher (Vertrag unverändert).
- [ ] **Step 4: Commit** – `"Server: Python-Engine deployt, README aktualisiert"`

---

## Abnahme (Konzept Abschn. 12, Umfang Teil A)

- Mindestens ein zulässiges Test-Raumprogramm (`klein`, `referenz-eg`) wird automatisch in maßstabsgetreue Grundrisse überführt – Task 5/6.
- Mehrere unterschiedliche Kandidaten mit Kennzahlen – Task 5.
- Alle implementierten harten Regeln bestanden; nicht implementierte sichtbar als `NOT_CHECKED` – Task 4.
- Unlösbare Eingaben eindeutig als solche behandelt – Task 5/6.
- Flächen und Maße aus der Geometrie berechnet – Task 3/4.
- Automatisierte Tests für Erfolgs- und Fehlerfälle – alle Tasks.
- Offen für Teil B: Darstellung in der App, Speicherung/Versionierung der Ergebnisse, UI-Unterscheidung geprüft/nicht geprüft.
