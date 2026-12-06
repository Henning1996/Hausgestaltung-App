# Phase 2b: Ideen & Varianten – Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Die KI schlägt 3–5 unterschiedliche Entwurfskonzepte (Hausform + Raumanordnung) vor, die Engine konstruiert jedes, und der Nutzer verfeinert ein Konzept schrittweise mit festgehaltenen Räumen und Wunsch-Text, bis er es als Variante übernimmt.

**Architecture:** Die KI liefert nur ein kleines Konzept-JSON (Hüllmaß, Aussparungen, Fassadenwünsche, Zusatz-Beziehungen); der Server validiert es, rechnet Himmelsrichtungen auf Hüllenseiten um und lässt den CP-SAT-Solver mit neuen Vorgaben (Aussparungen, Fassadenseiten, fixe Räume, Nähe zum Vorstand) bauen. Die App zeigt Konzepte und Verfeinerungsschritte in der Architektur-Darstellung aus Phase 2a und speichert sie in zwei neuen, additiven SwiftData-Modellen.

**Tech Stack:** Server Python 3.12 / FastAPI / OR-Tools CP-SAT / pytest (`uv run`); App SwiftUI + SwiftData, XcodeGen, XCTest.

**Spec:** `docs/superpowers/specs/2026-12-06-ideen-varianten-design.md`

## Global Constraints

- Leitsatz: Die KI plant (Vorgaben), die Software konstruiert und prüft. Die KI liefert **nie** Koordinaten; Lage und Maße bestimmt die Engine.
- Nur Geschoss 0. Raumprogramm (Flächen, Räume) wird von der KI nicht verändert.
- Server-Einheiten: Millimeter, Raster 500 mm, y nach unten, Ursprung oben links im Grundstück. App: Meter.
- Himmelsrichtung: Norden bei 0° = −y (oben); positive Grad drehen Norden im Uhrzeigersinn; Klassifizierung identisch zu `Compass.facing` der App (Peilung `(Seitenwinkel − north_degrees) mod 360`: `[45,135)` Ost, `[135,225)` Süd, `[225,315)` West, sonst Nord; Seitenwinkel oben 0, rechts 90, unten 180, links 270).
- Konzept: `title` ≤ 40 Zeichen, `idea` ≤ 300 Zeichen, 0–2 Aussparungen, Konzepte je Aufruf 3–5 (Standard 4), Erklärung beim Verfeinern ≤ 300 Zeichen.
- Fassadenwunsch erfüllt: Raumkante liegt auf der Hüllenseite mit ≥ 1,0 m Überdeckung (`MIN_SHARED_WALL_MM`); Aussparungskanten zählen nicht.
- KI-Beziehungen sind immer `preferred` (`required` wird herabgestuft); Raumprogramm-Beziehungen gehen vor.
- Zeiten: `/concepts` gesamt 60 s, KI-Aufruf max. 30 s, Engine max. 6 s je Konzept, höchstens 2 Solver gleichzeitig; `/refine` gesamt 40 s.
- Verfeinern: Vorschlag 1 nah am Vorstand (Verschiebungskosten), Vorschlag 2 unterscheidet sich in ≥ 2 Räumen von Vorschlag 1.
- Festgehaltene Räume: absolute Grundstückskoordinaten, unverändert; sobald etwas festgehalten ist, bleibt die Hüllenlage fix.
- Sparsam: ein KI-Aufruf für alle Konzepte; Verfeinern ohne Wunsch-Text ohne KI; an die KI nur kompakte Daten, Projektbrief ≤ 1 500 Zeichen, beim Verfeinern keine Koordinaten, kein Verlauf; Prompt-Caching beim Claude-Anbieter.
- Verbrauch: Antworten mit KI-Anteil enthalten `usage: {input_tokens, output_tokens, provider, model}`; App zeigt „Verbrauch: … Tokens“.
- Alle Fehlermeldungen deutsch und für Laien verständlich; ohne Schlüssel bestehende 503-Meldung „Auf dem Server ist noch kein KI-API-Schlüssel hinterlegt.“
- SwiftData-Änderungen nur additiv (neue Modelle/optionale Felder mit Default). Nach neuen App-Dateien `xcodegen generate`.
- Tests rufen nie eine echte KI auf (Fake-Anbieter). `Config/Secrets.xcconfig` nie ausgeben oder committen.
- Commits deutsch im Stil „Server: …“ / „App: …“, Abschlusszeile `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. KI-Antwort mit Text drumherum oder in ```json-Zaun → wird trotzdem gelesen (Task 3 Test `test_parse_fenced_and_prose`).
2. KI nennt unbekannte Raum-ID oder Raum aus Geschoss 1 → nur dieses Konzept fällt weg (mit Grund in `dropped`), die anderen bleiben (Task 3 Test `test_unknown_room_drops_only_that_concept`).
3. Alle Konzepte unbaubar/Dubletten → App zeigt Meldung mit „Nochmal versuchen“, kein Absturz, nichts Leeres gespeichert (Task 7 Test `testAllInfeasibleShowsRetry`).
4. Festgehaltener Raum + Wunsch, der die Hülle verkleinert → Hülle bleibt, Hinweis in `notes` (Task 5 Test `test_refine_keeps_envelope_when_pinned_room_would_fall_out`).
5. Ohne KI-Schlüssel: `/concepts` 503 mit Meldung; `/refine` ohne Wunsch funktioniert (Task 4/5 Tests `test_concepts_without_key`, `test_refine_without_wish_needs_no_key`).

---

### Task 1: Anbieter liefern Verbrauch und nutzen Prompt-Caching

**Files:**
- Modify: `server/hausplaner/ai/providers.py`, `server/hausplaner/main.py` (`/v1/ai/complete`)
- Test: `server/tests/test_api_ai.py`, new `server/tests/test_providers.py`

**Interfaces:**
- Produces: `Completion(text: str, model: str, input_tokens: int = 0, output_tokens: int = 0)`; `Provider.complete(system: str, prompt: str, cache_prefix: str | None = None) -> Completion`; `class Usage(ApiModel): input_tokens: int; output_tokens: int; provider: str; model: str` in `server/hausplaner/model/schema.py`.

- [ ] **Step 1: Failing tests**
  - `test_providers.py::test_anthropic_cache_prefix_becomes_cached_block`: AnthropicProvider mit gemocktem `client.beta.messages.stream` (Context-Manager-Fake) → aufgerufene `messages[0]["content"]` ist `[{"type":"text","text":PREFIX,"cache_control":{"type":"ephemeral"}},{"type":"text","text":PROMPT}]`; ohne Prefix bleibt `content` ein String. Rückgabe trägt `input_tokens`/`output_tokens` aus `message.usage` (input = `input_tokens + cache_read_input_tokens + cache_creation_input_tokens`).
  - `test_openai_prefix_is_prepended_and_usage_read`: Prompt an OpenAI = `PREFIX + "\n\n" + PROMPT`; Tokens aus `completion.usage.prompt_tokens/completion_tokens`.
  - `test_api_ai.py::test_complete_returns_usage`: FakeProvider liefert `Completion(text, model, 12, 34)` → Antwort enthält `"usage": {"input_tokens":12,"output_tokens":34,"provider":"openai","model":"openai-model"}`.
- [ ] **Step 2:** `cd server && uv run pytest -q tests/test_providers.py tests/test_api_ai.py` → FAIL.
- [ ] **Step 3:** Implementieren; bestehende FakeProvider in Tests bekommen den neuen optionalen Parameter. Log-Zeile ergänzt um Tokens.
- [ ] **Step 4:** `cd server && uv run pytest -q` → alle PASS.
- [ ] **Step 5:** Commit „Server: KI-Verbrauch zurückgeben, Prompt-Caching für Claude“.

### Task 2: Engine-Vorgaben – Aussparungen, Fassadenseiten, fixe Räume, Nähe

**Files:**
- Modify: `server/hausplaner/engine/solver.py`, `server/hausplaner/engine/validate.py`
- Create: `server/hausplaner/engine/compass.py`
- Test: `server/tests/test_solver.py`, new `server/tests/test_compass.py`, `server/tests/test_validate.py`

**Interfaces:**
- Produces:
  - `compass.py`: `class Direction(StrEnum): N="N"; E="E"; S="S"; W="W"`; `class EnvSide(StrEnum): TOP="top"; RIGHT="right"; BOTTOM="bottom"; LEFT="left"`; `def envelope_side(direction: Direction, north_degrees: float) -> EnvSide`; `def facing(side: EnvSide, north_degrees: float) -> Direction`.
  - `solver.py`: `@dataclass(frozen=True) class FacadeRule: room_id: str; side: EnvSide; priority: Priority`; `solve(program, *, candidates=3, grid_mm=500, time_limit_s=10.0, seed=0, cutouts: Sequence[Rect] = (), facade: Sequence[FacadeRule] = (), fixed: Mapping[str, Rect] = {}, near: Layout | None = None, min_diff: int | None = None) -> SolveResult`. `cutouts`/`fixed` in absoluten Grundstücks-mm.
  - `validate.py`: `validate(program, layout, previous=None, locked_ids=(), cutouts: Sequence[Rect] = ())` mit neuer Regel `rule_id="room.cutout"` (FAIL, wenn ein Raum eine Aussparung überlappt; Meldung „Raum '…' liegt in einer Aussparung der Hausform.“).

- [ ] **Step 1: Failing tests**
  - `test_compass.py`: `envelope_side(N,0)==TOP`, `(S,0)==BOTTOM`, `(E,0)==RIGHT`, `(W,0)==LEFT`; `(N,90)==RIGHT`; `(N,180)==BOTTOM`; `(N,270)==LEFT`; `(N,30)==TOP`, `(E,30)==RIGHT`; `(N,45)==TOP`, `(E,45)==RIGHT`; für alle n in 0..359 Schritt 15 ist `envelope_side` über die 4 Richtungen eine Bijektion und `facing(envelope_side(d,n),n)==d`.
  - `test_solver.py::test_cutout_is_respected`: Referenzprogramm (Fixture) mit Aussparung 4×4 m in der Hüllen-Ecke unten rechts → kein Raum überlappt sie, Report valid.
  - `test_facade_required`: Wohnen required an BOTTOM → Raumunterkante == Hüllen-Unterkante, Überdeckung ≥ 1000 mm. `test_facade_preferred_unsatisfiable_still_solves`: zwei große Räume preferred an derselben kurzen Seite → Status OK.
  - `test_fixed_rooms_stay_exact`: Layout aus einem ersten Solve, 2 Räume fixiert → in allen Kandidaten exakt gleiche Rechtecke.
  - `test_near_keeps_first_candidate_close`: `near=` voriges Layout ohne Fixierung → Kandidat 1 ist identisch mit dem Vorlayout (Nähe-Kosten 0 erreichbar); mit `min_diff=2` unterscheidet sich Kandidat 2 in ≥ 2 Räumen.
  - `test_fixed_room_outside_envelope_is_infeasible_message`: fixierter Raum außerhalb der Hülle → `INFEASIBLE`, Meldung nennt den Raum.
  - `test_validate.py::test_room_in_cutout_fails`.
- [ ] **Step 2:** `uv run pytest -q tests/test_compass.py tests/test_solver.py tests/test_validate.py` → FAIL.
- [ ] **Step 3:** Implementieren. Aussparungen und fixe Räume rechnet `solve` in Rasterkoordinaten relativ zur Hülle um (nicht rasterkonforme Werte → `INFEASIBLE` mit Meldung); Aussparungen als feste Intervalle in `add_no_overlap_2d`; Vorprüfung 2 zieht die Aussparungsfläche von der Hüllenfläche ab; fixe Räume: `present==1`, x/y/w/d fest (Größenoption des Rechtecks muss in den erlaubten Optionen liegen, sonst `INFEASIBLE` „Raum '…' hat festgehalten eine unzulässige Größe.“). Fassade: Seitenbedingung wie bei Beziehungen über Bool-Var + Überdeckung; preferred kostet `MISSED_FACADE_COST = 100`. Nähe: `MOVE_COST_PER_UNIT = 1` je Rasterschritt |Δx|+|Δy|+|Δw|+|Δd| für nicht fixierte Räume, die im Vorlayout vorkommen. `min_diff` überschreibt den Standard `ceil(n/3)`. `validate` bekommt `cutouts` mitgereicht.
- [ ] **Step 4:** `uv run pytest -q` → alle PASS (bestehende Solver-Tests unverändert grün).
- [ ] **Step 5:** Commit „Server: Engine kennt Aussparungen, Fassadenseiten, festgehaltene Räume“.

### Task 3: Konzept-Format, Parser und Auflösung

**Files:**
- Create: `server/hausplaner/engine/concept.py`
- Test: new `server/tests/test_concept.py`

**Interfaces:**
- Consumes: Task 2 (`Direction`, `EnvSide`, `envelope_side`, `facing`, `FacadeRule`).
- Produces (alle in `concept.py`):
  - `class FacadeWish(ApiModel): room_id: str; side: Direction; priority: Priority = Priority.PREFERRED`
  - `class ConceptRect(ApiModel): x_mm: int; y_mm: int; width_mm: int; depth_mm: int` (relativ zur Hülle)
  - `class Concept(ApiModel): title: str (max 40); idea: str (max 300); envelope_width_mm: int; envelope_depth_mm: int; cutouts: list[ConceptRect] (max 2) = []; facade: list[FacadeWish] = []; relationships: list[Relationship] = []`
  - `@dataclass(frozen=True) class ResolvedConcept: concept: Concept; program: RoomProgram; envelope: Rect; cutouts: list[Rect]; facade: list[FacadeRule]`
  - `class ConceptError(ValueError)` (Text ist anzeigbar)
  - `def extract_json(text: str) -> dict` – erstes JSON-Objekt aus KI-Text (``` -Zaun, Text davor/danach); sonst `ConceptError("Die KI-Antwort war kein gültiges JSON.")`.
  - `def parse_concepts(data: dict, program: RoomProgram) -> tuple[list[Concept], list[str]]` – liest `data["concepts"]`; ungültige Einzelkonzepte landen mit Grund in der zweiten Liste („Idee „…“ verworfen: …“); Dubletten (gleiche Hüllmaße, Aussparungen, Fassadenwünsche als Menge) ebenso („… gleicht Idee „…““).
  - `def resolve(concept: Concept, program: RoomProgram, *, anchor: Rect, keep_position: bool) -> ResolvedConcept` – Hülle auf Raster 500 gerundet; Lage: `keep_position` → x/y von `anchor`, sonst zentriert auf `anchor`-Mitte, auf Raster gerundet und ins Grundstück geschoben; passt nicht ins Grundstück → `ConceptError("Die Hausform von „…“ passt nicht aufs Grundstück.")`. Aussparungen → absolut, müssen in der Hülle liegen. Fassade → `FacadeRule` über `envelope_side(side, plot.north_degrees)`. Beziehungen: an `program.relationships` angehängt, `required` → `preferred`, Duplikate (gleiches Paar egal welche Richtung) entfallen. Unbekannte oder nicht-Geschoss-0-Raum-IDs → `ConceptError`.
  - `def room_sides(layout: Layout, envelope: Rect, north_degrees: float) -> dict[str, list[Direction]]` – je Raum die Himmelsrichtungen seiner Außenkanten (Überdeckung ≥ 1000 mm) für den Refine-Prompt.

- [ ] **Step 1: Failing tests**
  - `test_parse_fenced_and_prose`: „Hier sind die Ideen:\n```json\n{...}\n```\nViel Spaß“ → 4 Konzepte.
  - `test_unknown_room_drops_only_that_concept`: 4 Konzepte, eines mit `room_id:"sauna"` → 3 Konzepte, 1 Grund mit „sauna“.
  - `test_duplicates_dropped`; `test_title_too_long_dropped`; `test_three_cutouts_dropped`.
  - `test_resolve_centers_and_snaps`: anchor 12×10 m bei (4000,5000), Konzept 14 250 × 9 800 → Hülle 14 500 × 10 000 (auf das nächste Vielfache von 500 gerundet, .5 nach oben), Mitte gleich anchor-Mitte ± 250.
  - `test_resolve_keep_position`: x/y == anchor.x/y.
  - `test_resolve_required_relationship_downgraded`; `test_resolve_facade_uses_north` (north 90: N → RIGHT).
  - `test_resolve_envelope_too_big_for_plot` → ConceptError.
  - `test_room_sides` an einem kleinen Layout (Raum oben links bei north 0 → [N, W]).
- [ ] **Step 2:** `uv run pytest -q tests/test_concept.py` → FAIL.
- [ ] **Step 3:** Implementieren.
- [ ] **Step 4:** `uv run pytest -q` → PASS.
- [ ] **Step 5:** Commit „Server: Konzept-Format, Parser und Auflösung“.

### Task 4: Endpunkt `/v1/plan/concepts`

**Files:**
- Modify: `server/hausplaner/main.py`, `server/hausplaner/ai/tasks.py`
- Create: `server/hausplaner/ai/prompts.py`
- Test: new `server/tests/test_api_concepts.py`

**Interfaces:**
- Consumes: Task 1 (`Usage`, `cache_prefix`), Task 2 (`solve(... cutouts, facade)`), Task 3 (`extract_json`, `parse_concepts`, `resolve`).
- Produces:
  - Request `ConceptsRequest(program: RoomProgram, count: int = 4 (3..5), wishes: str = "" (max 1000), brief: str = "" (gekürzt auf 1500), provider: str | None = None)`.
  - Response `ConceptsResponse(results: list[ConceptResult], dropped: list[str], usage: Usage)`, `ConceptResult(concept: Concept, status: SolveStatus, candidate: Candidate | None, message: str, envelope: Rect, cutouts: list[Rect])`.
  - `prompts.py`: `def program_block(program: RoomProgram, brief: str) -> str` (kompaktes JSON: Grundstück, Norden, Hüllmaß, Räume Geschoss 0 mit id/name/type/Fläche/Mindestbreite, Beziehungen; Brief max 1500 Zeichen) – dient als `cache_prefix`; `def concepts_prompt(count: int, wishes: str) -> str`; `def refine_prompt(concept: Concept, sides: dict[str, list[Direction]], pinned: list[str], wish: str) -> str`. Beide Prompts beschreiben das JSON-Schema exakt und verlangen bei Konzepten ausdrücklich verschiedene Hausformen **und** Zonierungen.
  - `tasks.py`: Aufgaben `concepts` und `refine` mit eigenem Systemprompt (Architekt EFH Deutschland, Antwort nur JSON).

- [ ] **Step 1: Failing tests** (Fake-Anbieter liefert festes JSON mit 4 Konzepten aus einer Test-Fixture; Referenz-Erdgeschoss-Fixture als Programm)
  - `test_concepts_happy_path`: 200, 4 `results`, jedes mit `status` OK und `candidate.report.valid`, `usage.output_tokens` > 0.
  - `test_concepts_single_ai_call`: Fake zählt Aufrufe → genau 1; `cache_prefix` == `program_block(...)`.
  - `test_concepts_infeasible_concept_kept_with_reason`: ein Konzept mit Hülle 6×6 m → `status` INFEASIBLE, `candidate` null, `message` nicht leer.
  - `test_concepts_invalid_json`: Fake liefert „Keine Ahnung“ → 502, Meldung „Die KI-Antwort war kein gültiges JSON.“
  - `test_concepts_without_key`: keine Anbieter → 503 „Auf dem Server ist noch kein KI-API-Schlüssel hinterlegt.“
  - `test_concepts_ai_timeout`: Fake schläft länger als das (für den Test per Monkeypatch auf 0,1 s gesetzte) KI-Limit → 504, „Die KI hat nicht rechtzeitig geantwortet. Bitte nochmal versuchen.“
  - `test_concepts_brief_truncated`: Brief mit 5 000 Zeichen → im Prompt höchstens 1 500.
  - `test_concepts_needs_token`.
- [ ] **Step 2:** `uv run pytest -q tests/test_api_concepts.py` → FAIL.
- [ ] **Step 3:** Implementieren: Konstanten `CONCEPTS_AI_TIMEOUT_S = 30`, `CONCEPT_SOLVE_S = 6`, `MAX_PARALLEL_SOLVES = 2`, `CONCEPTS_TOTAL_S = 60`; Solver über `asyncio.to_thread` mit Semaphore; je Konzept `solve(..., candidates=1, time_limit_s=min(6, Restzeit))`; nach Ablauf der Gesamtzeit noch offene Konzepte → `TIMEOUT`. Anbieterwahl wie `/v1/ai/complete` (Task-Default `TASK_CONCEPTS_PROVIDER`).
- [ ] **Step 4:** `uv run pytest -q` → PASS.
- [ ] **Step 5:** Commit „Server: Ideen-Endpunkt /v1/plan/concepts“.

### Task 5: Endpunkt `/v1/plan/refine`

**Files:**
- Modify: `server/hausplaner/main.py`
- Test: new `server/tests/test_api_refine.py`

**Interfaces:**
- Consumes: Tasks 1–4.
- Produces: Request `RefineRequest(program: RoomProgram, concept: Concept, envelope: Rect, layout: Layout, pinned: list[str] = [], wish: str = "" (max 1000), brief: str = "", provider: str | None = None)`; Response `RefineResponse(concept: Concept, explanation: str, envelope: Rect, cutouts: list[Rect], status: SolveStatus, candidates: list[Candidate], message: str, notes: list[str], usage: Usage | None)`.

- [ ] **Step 1: Failing tests**
  - `test_refine_without_wish_needs_no_key`: keine Anbieter, leerer Wunsch, 2 Räume festgehalten → 200, `usage` null, bis zu 2 Kandidaten, festgehaltene Räume exakt wie im Eingabe-Layout, Kandidat 2 unterscheidet sich in ≥ 2 Räumen.
  - `test_refine_with_wish_uses_ai_once`: Fake liefert `{"concept":{...},"explanation":"Küche nach Osten gelegt."}` → `explanation` übernommen, Fassadenwunsch umgesetzt, `usage` gesetzt; der Prompt enthält keine Zahl, die einer Raumkoordinate des Layouts gleicht (Probe: kein `"x_mm"` im Prompt).
  - `test_refine_keeps_envelope_when_pinned_room_would_fall_out`: Fake verkleinert die Hülle so, dass ein festgehaltener Raum herausfiele → `envelope` == Eingabe-Hülle, `notes` enthält „Die Hausform habe ich gelassen, weil festgehaltene Räume sonst außerhalb lägen.“
  - `test_refine_infeasible_with_pins`: festgehaltene Räume blockieren alles → `status` INFEASIBLE, `message` == „Mit diesen festgehaltenen Räumen passt der Rest nicht – lös eine Festhaltung oder ändere den Wunsch.“, `candidates` leer.
  - `test_refine_unknown_pinned_id` → 400 „Festgehaltener Raum '…' kommt im Grundriss nicht vor.“
- [ ] **Step 2:** `uv run pytest -q tests/test_api_refine.py` → FAIL.
- [ ] **Step 3:** Implementieren: mit Wunsch → `refine_prompt(concept, room_sides(layout, envelope, north), pinned, wish)` mit `cache_prefix=program_block(...)`, Timeout 30 s; Antwort `extract_json` → Konzept validieren (bei Fehler: altes Konzept behalten + Note „Den Wunsch konnte ich nicht umsetzen: …“). `resolve(..., anchor=request.envelope, keep_position=bool(pinned))`; wenn festgehaltene Räume nicht in neuer Hülle bzw. in Aussparung liegen → altes Konzept-Hüllmaß und alte Aussparungen + Note. Solve mit `fixed`, `near=layout`, `min_diff=2`, `candidates=2`, Zeit `min(15, Rest)`; Gesamtlimit 40 s.
- [ ] **Step 4:** `uv run pytest -q` → PASS.
- [ ] **Step 5:** Commit „Server: Weiterentwickeln-Endpunkt /v1/plan/refine“.

### Task 6: App – Datenformate, Client, Speichermodelle

**Files:**
- Modify: `HausPlaner/Logic/PlanDTO.swift`, `HausPlaner/Logic/AIServerClient.swift`, `HausPlaner/Models/Models.swift`, `HausPlaner/Logic/PlanMapping.swift`
- Create: `HausPlaner/Logic/IdeaStore.swift`
- Test: new `HausPlanerTests/IdeaTests.swift`

**Interfaces:**
- Consumes: Server-Schemas aus Tasks 1, 4, 5 (snake_case-JSON wie die bestehenden DTOs).
- Produces:
  - DTOs: `PlanUsage {inputTokens, outputTokens, provider, model}`, `PlanFacadeWish {roomId, side: String, priority}`, `PlanConceptRect`, `PlanConcept {title, idea, envelopeWidthMm, envelopeDepthMm, cutouts, facade, relationships}`, `PlanConceptResult {concept, status: PlanSolveStatus, candidate: PlanCandidate?, message, envelope: PlanRect, cutouts: [PlanRect]}`, `PlanConceptsResponse {results, dropped, usage}`, `PlanRefineResponse {concept, explanation, envelope, cutouts, status, candidates, message, notes, usage: PlanUsage?}`.
  - Client: `concepts(program: PlanProgram, count: Int = 4, wishes: String, brief: String, provider: AIProviderChoice) async throws -> PlanConceptsResponse` (Timeout 75 s); `refine(program: PlanProgram, concept: PlanConcept, envelope: PlanRect, layout: PlanLayout, pinned: [String], wish: String, brief: String, provider: AIProviderChoice) async throws -> PlanRefineResponse` (Timeout 50 s).
  - SwiftData (additiv): `@Model IdeaRecord { createdAt: Date; batchID: UUID; title: String; idea: String; statusRaw: String; message: String; conceptData: Data; resultData: Data; project: Project?; @Relationship(deleteRule: .cascade) steps: [IdeaStep]? }`; `@Model IdeaStep { createdAt: Date; wish: String; pinnedIDs: [String]; conceptData: Data; responseData: Data; chosenIndex: Int; idea: IdeaRecord? }`; `Project.ideas: [IdeaRecord]?` (cascade). Schema-Liste der App ergänzt.
  - `IdeaStore` (reine Logik): `static func save(_ response: PlanConceptsResponse, to project: Project, context: ModelContext) -> [IdeaRecord]` (nur `results`, eine neue `batchID`; bei 0 Ergebnissen nichts speichern); `static func latestBatch(of project: Project) -> [IdeaRecord]`; `static func earlierBatches(of project: Project) -> [[IdeaRecord]]`; `static func current(of idea: IdeaRecord) -> (concept: PlanConcept, envelope: PlanRect, layout: PlanLayout)?` (letzter Schritt mit gewähltem Kandidaten, sonst Ursprungskandidat); `static func addStep(_ response: PlanRefineResponse, wish: String, pinned: [String], to idea: IdeaRecord, context: ModelContext) -> IdeaStep?` (nil bei leeren `candidates`, dann wird nichts gespeichert); `static func briefText(for project: Project) -> String` (Raumprogramm-Text, Wünsche, Entscheidungen; ≤ 1500 Zeichen).
  - `PlanMapping.makeVariant(from:project:name:context:)` bekommt optional `notes: String = ""`.
  - `PlanUsage.displayText` → „Verbrauch: 1.234 Tokens“ (Summe ein+aus, deutsches Tausendertrennzeichen).

- [ ] **Step 1: Failing tests** in `IdeaTests.swift`: JSON-Dekodierung einer Server-Beispielantwort (concepts + refine) inkl. null-Kandidat; `IdeaStore.save` mit 0 Ergebnissen speichert nichts; `latestBatch` liefert nur die neueste Runde, `earlierBatches` die älteren; `current` nach zwei Schritten = gewählter Kandidat des letzten Schritts; `addStep` mit leeren Kandidaten → nil; `briefText` ≤ 1500; `displayText`; Löschen des Projekts entfernt Ideen und Schritte (Cascade).
- [ ] **Step 2:** `xcodegen generate && xcodebuild test -scheme HausPlaner -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -only-testing:HausPlanerTests/IdeaTests` → FAIL.
- [ ] **Step 3:** Implementieren.
- [ ] **Step 4:** Gesamte Suite → PASS.
- [ ] **Step 5:** Commit „App: Datenformate und Speicher für Ideen“.

### Task 7: App – „Ideen entwickeln“ und Ideen-Bildschirm

**Files:**
- Modify: `HausPlaner/Views/ProgramView.swift`
- Create: `HausPlaner/Views/IdeasView.swift`, `HausPlaner/Views/IdeaCard.swift`, `HausPlaner/Logic/IdeasModel.swift`
- Test: `HausPlanerTests/IdeaTests.swift`

**Interfaces:**
- Consumes: Task 6; `LayoutPreview` (Architektur-Darstellung, Möbel-Schalter) aus Phase 2a; `ReportSummary` für die Prüfzusammenfassung.
- Produces: `@Observable final class IdeasModel { enum State { idle, loading, failed(String), empty(String), loaded }; func generate(project:context:client:) async; func cancel() }` – testbar mit injizierbarem Client-Closure `(PlanProgram, String, String) async throws -> PlanConceptsResponse`.

- [ ] **Step 1: Failing tests** (Model-Ebene, Fake-Closure): `testGenerateStoresBatchAndShowsUsage`; `testAllInfeasibleShowsRetry` (alle `results` ohne Kandidat → State `loaded`, Karten zeigen Gründe; 0 `results` → State `empty("Keine brauchbaren Ideen erhalten.")`, nichts gespeichert); `testNoKeyMessage` (Server-Fehler 503 → `failed` mit Server-Text + Hinweis „Den Schlüssel trägst du auf dem Server in /opt/hausplaner/.env ein.“); `testCancelLeavesNothingSaved`.
- [ ] **Step 2:** Tests → FAIL.
- [ ] **Step 3:** UI: Im Raumprogramm neben „Grundrisse berechnen“ Abschnitt „Ideen“ mit Textfeld „Was ist euch wichtig? (optional)“ und Knopf „Ideen entwickeln“; NavigationLink „Ideen ansehen“, wenn gespeicherte Ideen existieren. `IdeasView`: Ladezustand „KI entwirft Ideen …“ mit Abbrechen; blätterbare Karten (`TabView` page style wie Kandidaten) mit Titel, Idee, Grundriss (ohne gestrichelte Hülle), Kennzahlen, Prüfzusammenfassung; Karten ohne Kandidat zeigen Grund statt Grundriss; Knöpfe „Weiterentwickeln“ (→ Task 8), „Als Variante übernehmen“ (Notiz = „Idee: <Titel> – <Idee>“), Toolbar „Neue Ideen“; Abschnitt „Frühere Ideen“; Verbrauchszeile unter den Karten.
- [ ] **Step 4:** `xcodegen generate`, Suite → PASS; Simulator-Build startet.
- [ ] **Step 5:** Commit „App: Ideen entwickeln und vergleichen“.

### Task 8: App – Weiterentwickeln, Version, Deploy-Vorbereitung

**Files:**
- Create: `HausPlaner/Views/RefineView.swift`, `HausPlaner/Logic/RefineModel.swift`
- Modify: `project.yml` (0.5.0 / 6), `README.md` (Stand), `HausPlaner/Views/IdeasView.swift`
- Test: `HausPlanerTests/IdeaTests.swift`

**Interfaces:**
- Consumes: Tasks 6–7; `ArchitecturalRenderer`/`LayoutPreview`.
- Produces: `@Observable final class RefineModel { var pinned: Set<String>; var wish: String; var proposals: [PlanCandidate]; var selected: Int; var notes: [String]; var explanation: String; func togglePin(_ roomID: String); func recompute(...) async; func choose(_ index: Int); func restore(step: IdeaStep) }`.

- [ ] **Step 1: Failing tests:** `testTogglePin`; `testRecomputeWithoutWishSendsEmptyWish` (Fake-Closure prüft `wish == ""` und `pinned`); `testRecomputeStoresStepAndSelectsFirst`; `testInfeasibleKeepsPreviousState` (Server liefert INFEASIBLE → Meldung sichtbar, kein Schritt gespeichert, Plan unverändert); `testRestoreOlderStepThenRecomputeAppends` (Schrittzahl wächst, nichts gelöscht).
- [ ] **Step 2:** Tests → FAIL.
- [ ] **Step 3:** UI: Grundriss groß; Tippen auf Raum schaltet Festhalten (Schloss-Symbol, Raum farbig hinterlegt); Textfeld „Wunsch (optional), z. B. Küche nach Osten“; Knopf „Neu berechnen“ (Ladezustand „Rechne …“ mit Abbrechen); Vorschläge 1/2 zum Blättern; „Das habe ich geändert: …“ und `notes`; Verbrauchszeile, wenn `usage` vorhanden; Liste „Schritte“ (Zeit, Wunsch, Anzahl festgehalten) zum Zurückgehen; „Als Variante übernehmen“. Version 0.5.0 (6), README-Stand ergänzen.
- [ ] **Step 4:** `xcodegen generate`, Suite → PASS.
- [ ] **Step 5:** Commit „App: Ideen weiterentwickeln, Version 0.5.0“.

### Nach Task 8 (Controller)

Server deployen (`rsync … && docker compose up -d --build`, `.env` ausgenommen), `curl -s localhost:4020/health`; App aufs iPhone; ohne Schlüssel Meldung prüfen, Verfeinern ohne Wunsch prüfen; mit Schlüsseln (sobald eingetragen) einmal echte Ideen erzeugen.
