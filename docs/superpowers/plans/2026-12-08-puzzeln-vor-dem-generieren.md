# Puzzeln vor dem Generieren – Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Vor dem Generieren grob das Erdgeschoss hinpuzzeln (Raum an Raum andocken); daraus entstehen ein Vorschlag „Eure Skizze“ und freiere KI-Ideen, die die Nachbarschaften behalten.

**Architecture:** Die App hält die Skizze als Liste von Andock-Schritten und berechnet daraus Kästchen (reine Logik). Sie schickt die Kästchen als Feld `sketch` an `/v1/plan/concepts`. Der Server leitet Nachbarschaften und Umriss ab, baut ohne KI ein `Concept` „Eure Skizze“, das mit dem skalierten Kästchenbild als `near`-Vorlage gelöst wird, und gibt die Nachbarschaften als Wünsche an alle KI-Ideen.

**Tech Stack:** Server: Python, FastAPI, pydantic, OR-Tools, pytest (`cd server && uv run pytest`). App: SwiftUI, SwiftData, XCTest (`xcodebuild test -scheme HausPlaner -destination 'platform=iOS Simulator,name=<booted iPhone>'`), Projektdatei aus `project.yml` (xcodegen).

**Spec:** `docs/superpowers/specs/2026-12-08-puzzeln-vor-dem-generieren-design.md`

## Global Constraints

- Nur Erdgeschoss-Räume (`storey == 0`) in der Skizze.
- Koordinaten der Skizze: x nach rechts, y nach unten, gleich ausgerichtet wie die Hülle (`EnvSide.TOP` = kleines y). Maße in mm, Raster 500 mm.
- Größenstufen: 0.8, 1.0, 1.25 der Zielfläche. Das gespeicherte Raumprogramm wird nie verändert.
- Keine Geometrie-Logik im KI-Prompt; die Skizze geht nur als Daten hinein.
- Feste Regeln (Laufwege, Gäste-WC an Diele/Flur, Flächen, Baufenster) gelten auch für „Eure Skizze“.
- Ohne `sketch` verhält sich `/v1/plan/concepts` exakt wie vorher (alle bestehenden Tests unverändert grün).
- Nutzertexte deutsch, Alltagssprache. Bestehende Tests nicht abschwächen.
- Kein Deploy, kein Push, keine Installation aufs iPhone ohne Hennings Ja.
- Zeitbudget je Solve bleibt `CONCEPT_SOLVE_S`; keine Änderung an Kosten-Konstanten des Solvers.

## Review Focus

1. Skizze mit nur der Diele (kein angedockter Raum) → App schickt kein `sketch`; Server mit leerer Liste verhält sich wie ohne.
2. Raum aus dem Programm gelöscht, Skizze nennt ihn noch → App filtert still; Server antwortet 422 mit deutschem Text bei unbekannter ID.
3. Skizze, deren Nachbarschaften als Pflicht unlösbar sind (z. B. nach Skalierung zu kurze gemeinsame Wand) → zweiter Versuch als Wunsch, Hinweis im Vorschlag; nie ein stiller Ausfall.
4. Skizze mit Umriss, der mehr als zwei Aussparungen bräuchte → nächstliegende Form, Hinweis.
5. KI fällt aus oder liefert nichts → „Eure Skizze“ kommt trotzdem zurück.

---

### Task 1: Server – Skizze lesen, Nachbarn und Umriss ableiten

**Files:**
- Create: `server/hausplaner/engine/sketch.py`
- Test: `server/tests/test_sketch.py`

**Interfaces:**
- Produces:
  - `class SketchRoom(ApiModel)`: `id: str`, `x_mm: int`, `y_mm: int`, `width_mm: int (gt 0)`, `depth_mm: int (gt 0)`
  - `class Sketch(ApiModel)`: `rooms: list[SketchRoom]` (max 30)
  - `check_sketch(sketch: Sketch, program: RoomProgram) -> None` – wirft `ConceptError` (deutsch) bei unbekannter ID, doppelter ID, Raum mit `storey != 0`, überlappenden Kästchen.
  - `neighbours(sketch: Sketch) -> list[tuple[str, str]]` – Paare (sortiert, ohne Doppelte) mit gemeinsamer Kante ≥ `MIN_SHARED_WALL_MM`.
  - `outline(sketch: Sketch) -> tuple[int, int, list[ConceptRect], bool]` – Breite, Tiefe des umschließenden Rechtecks, Aussparungen relativ dazu, und `exact` (False, wenn der Umriss nur angenähert wurde).
  - `sketch_concept(sketch: Sketch) -> tuple[Concept, bool]` – Titel `"Eure Skizze"`, Idee `"So habt ihr die Räume gelegt."`, Hülle und Aussparungen aus `outline`, `relationships` = `neighbours` als `adjacent`/`preferred`, keine Fassadenwünsche.
  - `near_layout(sketch: Sketch, envelope: Rect) -> Layout` – jedes Kästchen vom Skizzenrahmen auf die Hülle skaliert (x und y getrennt), auf 500 mm gerastet, `storey=0`.

- [ ] **Step 1: Failing tests** in `test_sketch.py` (Hilfsfunktion `sk((id, x, y, w, d), ...)` in Metern):

```python
def test_neighbours_need_a_door_wide_shared_edge():
    s = sk(("diele", 0, 0, 2, 4), ("essen", 2, 0, 4, 4), ("wc", 0, 4, 2, 1.5), ("kueche", 6, 3.5, 3, 3))
    assert neighbours(s) == [("diele", "essen"), ("diele", "wc")]   # essen/kueche teilen nur 0,5 m

def test_outline_of_a_rectangle_has_no_cutouts():
    assert outline(sk(("a", 0, 0, 4, 4), ("b", 4, 0, 4, 4))) == (8000, 4000, [], True)

def test_outline_of_an_l_shape_cuts_the_free_corner():
    w, d, cuts, exact = outline(sk(("a", 0, 0, 4, 8), ("b", 4, 4, 4, 4)))
    assert (w, d, exact) == (8000, 8000, True)
    assert [(c.x_mm, c.y_mm, c.width_mm, c.depth_mm) for c in cuts] == [(4000, 0, 4000, 4000)]

def test_small_free_corners_are_ignored():
    # freie Ecke 1 × 1 m bei 64 m² Rahmen: unter 8 % → keine Aussparung
    assert outline(sk(("a", 0, 0, 8, 7), ("b", 0, 7, 7, 1)))[2] == []

def test_more_than_two_free_corners_keep_the_two_largest_and_say_so():
    w, d, cuts, exact = outline(plus_shape())   # Kreuz: vier freie Ecken
    assert len(cuts) == 2 and exact is False

def test_check_sketch_rejects_unknown_upper_and_overlapping_rooms(): ...  # je ein pytest.raises(ConceptError)

def test_near_layout_scales_to_the_envelope():
    env = Rect(x_mm=2000, y_mm=1000, width_mm=12000, depth_mm=8000)
    lay = near_layout(sk(("a", 0, 0, 4, 4), ("b", 4, 0, 4, 4)), env)
    assert [(r.id, r.x_mm, r.y_mm, r.width_mm, r.depth_mm) for r in lay.rooms] == [
        ("a", 2000, 1000, 6000, 8000), ("b", 8000, 1000, 6000, 8000)]

def test_sketch_concept_carries_neighbours_as_wishes(): ...
```

- [ ] **Step 2:** `cd server && uv run pytest tests/test_sketch.py -q` → FAIL (ImportError)
- [ ] **Step 3: Implementieren.** `outline`: Für jede der vier Ecken das flächengrößte leere Rechteck, das an der Ecke verankert ist und kein Kästchen schneidet (Kandidatenkanten = Kästchenkanten). Behalten, wenn Fläche ≥ 8 % des Rahmens; höchstens die zwei größten, die sich nicht überlappen; `exact = False`, wenn eine Ecke ≥ 8 % verworfen wurde oder freie Fläche ≥ 8 % übrig bleibt, die an keiner Ecke liegt. Maße auf 500 mm gerastet.
- [ ] **Step 4:** Tests → PASS
- [ ] **Step 5: Commit** `Skizze: Nachbarn, Umriss und Vorlage aus den Kästchen ableiten`

### Task 2: Server – `sketch` in `/v1/plan/concepts`

**Files:**
- Modify: `server/hausplaner/main.py` (`ConceptsRequest`, Konzept-Pfad um `resolve_one`/`build`), `server/hausplaner/ai/prompts.py` (Datenfeld), `README.md` (Abschnitt „KI-Server“, ein Satz)
- Test: `server/tests/test_api_sketch.py`, `server/tests/test_prompts.py`

**Interfaces:**
- Consumes: alles aus Task 1; `resolve`, `fit_to_program`, `solve_filled(..., near=Layout)`, `with_carport_side`, `with_garden_side` wie im bestehenden Konzept-Pfad.
- Produces: `ConceptsRequest.sketch: Sketch | None = None` (JSON `sketch: {rooms: [{id, xMm, yMm, widthMm, depthMm}]}`). Antwort unverändert im Format; „Eure Skizze“ ist `results[0]`.

Verhalten:
- `sketch is None` oder `sketch.rooms` leer → alles wie bisher.
- `check_sketch` schlägt fehl → `ApiError(text, 422)`.
- Nachbarschaften: als `preferred`/`adjacent` in das Programm, das **alle** Ideen bekommen (vor `resolve`; Paare, die das Programm schon nennt, bleiben wie sie sind). Im Prompt als Datenfeld `"skizze": {"nachbarn": [["diele","essen"], …]}` – nur Daten, kein neuer Regeltext.
- „Eure Skizze“: `sketch_concept` → durch denselben `resolve_one`-Weg (inkl. `fit_to_program`, Carport- und Gartenseite) → `build` mit zwei Zusätzen: Nachbarschaften als `required` im Programm dieser einen Idee, und `near=near_layout(sketch, item.envelope)` in den `solve_filled`-Aufrufen. Ist das Ergebnis nicht `OK`, ein zweiter Versuch mit den Nachbarschaften als `preferred`; gelingt der, hängt an die Meldung: `" Nicht alle Nachbarschaften aus eurer Skizze ließen sich halten."` War `outline` nicht exakt: `" Die Hausform wurde vereinfacht."`
- „Eure Skizze“ läuft parallel zur KI-Anfrage an, zählt nicht gegen `count`, wird vom Kritiker-Durchlauf nicht ersetzt und nie wegen `MIN_CLEAN_RESULTS` verworfen (sie steht mit ihrem Grund da).
- KI-Fehler (`ProviderError`, Timeout, unlesbare Antwort): Mit Skizze kommt statt des Fehlers eine 200-Antwort mit „Eure Skizze“ allein und dem KI-Grund in `dropped`.

- [ ] **Step 1: Failing tests** (`test_api_sketch.py`, mit `FakeAI`, `concept`, `post`, `PROGRAM_JSON` aus `test_api_concepts.py`):

```python
SKETCH = {"rooms": [  # Meter → mm in der Hilfsfunktion
    box("diele", 0, 3, 2.5, 4), box("wohnen", 2.5, 0, 6, 6), box("kueche", 2.5, 6, 4, 3), box("wc", 0, 7, 2.5, 1.5)]}

def test_sketch_result_comes_first_and_keeps_the_layout_roughly():
    r = post(client(FakeAI(json.dumps(FOUR))), sketch=SKETCH).json()["results"]
    assert r[0]["concept"]["title"] == "Eure Skizze" and r[0]["status"] == "OK"
    rooms = {x["id"]: x for x in r[0]["candidate"]["layout"]["rooms"]}
    assert rooms["diele"]["xMm"] < rooms["wohnen"]["xMm"]          # Diele links vom Wohnen
    assert rooms["kueche"]["yMm"] > rooms["wohnen"]["yMm"]          # Küche unter dem Wohnen
    assert len(r) >= 3

def test_all_ideas_get_the_neighbours_as_wishes():        # Prompt enthält "skizze"/"nachbarn"; FakeAI.calls prüfen
def test_without_sketch_nothing_changes():                # Antwort identisch zu einem Lauf ohne das Feld
def test_empty_sketch_is_like_no_sketch():
def test_unknown_room_in_sketch_is_422():
def test_sketch_survives_an_ai_failure():                 # FakeAI wirft ProviderError → 200, 1 Ergebnis, dropped nennt den Grund
def test_unholdable_neighbours_fall_back_to_wishes():     # Skizze: wc nur am Wohnen → status OK, Meldung enthält "Nicht alle Nachbarschaften"
```

- [ ] **Step 2:** `uv run pytest tests/test_api_sketch.py -q` → FAIL
- [ ] **Step 3: Implementieren** wie unter „Verhalten“. Den bestehenden `build` um optionale Parameter erweitern statt ihn zu kopieren.
- [ ] **Step 4:** `uv run pytest tests/test_api_sketch.py tests/test_api_concepts.py tests/test_prompts.py -q` → PASS; danach einmal die ganze Suite (≈ 10 min, im Hintergrund, auf das Ende warten).
- [ ] **Step 5: Commit** `Vorschläge: Skizze als Vorlage – „Eure Skizze“ und Nachbarschaften für alle Ideen`

### Task 3: App – Skizzen-Logik

**Files:**
- Create: `HausPlaner/Logic/Sketch.swift`
- Test: `HausPlanerTests/SketchTests.swift`

**Interfaces:**
- Produces:
  - `enum SketchSide: String, Codable { case top, right, bottom, left }`
  - `struct SketchDock: Codable, Equatable { var roomID: String; var parentID: String; var side: SketchSide }`
  - `struct Sketch: Codable, Equatable { var docks: [SketchDock] = []; var sizeSteps: [String: Int] = [:] }` (Stufe −1, 0, +1; fehlend = 0)
  - `struct SketchRoomInfo { let id: String; let name: String; let type: RoomType; let area: Double }`
  - `struct SketchCell: Equatable { let roomID: String; let x, y, width, depth: Int }` (mm)
  - `enum SketchLogic` mit:
    - `static func factor(step: Int) -> Double` → 0.8 / 1.0 / 1.25
    - `static func size(area: Double, step: Int) -> (width: Int, depth: Int)` – Breite = √Fläche auf 500 mm gerastet (mind. 1500), Tiefe = Fläche/Breite auf 500 mm gerastet (mind. 1500)
    - `static func cells(_ sketch: Sketch, rooms: [SketchRoomInfo], rootID: String) -> [SketchCell]` – Wurzel bei (0,0); jedes Dock in Reihenfolge: Kästchen an die Seite des Elternraums, entlang der Seite an die erste Stelle (vom Seitenanfang, Schritt 500 mm, von −(eigene Länge − 1000) bis (Elternlänge − 1000)), an der es kein anderes Kästchen überdeckt und ≥ 1000 mm Kante mit dem Elternraum teilt. Docks, die nicht passen oder deren Raum/Elternraum fehlt, werden übersprungen.
    - `static func canDock(_ roomID: String, to parentID: String, side: SketchSide, in sketch: Sketch, rooms:, rootID:) -> Bool`
    - `static func removing(_ roomID: String, from sketch: Sketch) -> Sketch` – entfernt auch alles, was (direkt oder über Ketten) nur an diesem Raum hängt
    - `static func dependants(of roomID: String, in sketch: Sketch) -> [String]`
    - `static func pruned(_ sketch: Sketch, rooms: [SketchRoomInfo], rootID: String) -> Sketch` – Docks unbekannter Räume still weg
    - `static func warnings(cells: [SketchCell], rooms: [SketchRoomInfo], rootID: String) -> [String: String]` – je Raum-ID ein Hinweis: Gäste-WC ohne ≥ 1000 mm Kante zu Diele/Flur → `"Das Gäste-WC gehört an die Diele."`; Aufenthaltsraum (Wohnen, Essen, Küche, Arbeiten, Schlafen, Kind) ohne freie Außenkante ≥ 1000 mm → `"Dieser Raum bekäme kein Fenster."`

- [ ] **Step 1: Failing tests** – mindestens: Größe je Stufe (20 m² → 4500×4500, Stufe +1 → 5000×5000, Stufe −1 → 4000×4000); zwei Räume an derselben Seite reihen sich ohne Überdeckung; `canDock` ist `false`, wenn die Seite voll ist; `removing` nimmt Abhängige mit; `pruned` wirft unbekannte Räume; beide Warnungen; gleiche Eingabe → gleiche Kästchen.
- [ ] **Step 2:** Tests laufen lassen → FAIL (Typen fehlen)
- [ ] **Step 3: Implementieren** (reine Funktionen, kein SwiftUI, kein SwiftData).
- [ ] **Step 4:** Tests → PASS
- [ ] **Step 5: Commit** `Skizze: Andocken, Größenstufen und Hinweise als reine Logik`

### Task 4: App – Speichern und an den Server schicken

**Files:**
- Modify: `HausPlaner/Models/Models.swift` (`Project`), `HausPlaner/Logic/PlanMapping.swift`, `HausPlaner/Logic/PlanDTO.swift`, `HausPlaner/Logic/AIServerClient.swift`, `HausPlaner/Logic/IdeasModel.swift` und dessen Aufrufer
- Test: `HausPlanerTests/SketchTests.swift`, `HausPlanerTests/IdeaTests.swift`

**Interfaces:**
- Consumes: Task 3.
- Produces:
  - `Project.sketchData: Data?` (neues optionales Attribut, Standard `nil`) und `Project.sketch: Sketch` (get/set über JSON; kaputte Daten → leere Skizze)
  - `struct PlanSketch: Codable { var rooms: [PlanSketchRoom] }`, `struct PlanSketchRoom: Codable { var id: String; var xMm, yMm, widthMm, depthMm: Int }` (y nach unten, Ursprung = kleinste x/y der Kästchen)
  - `PlanMapping.sketch(for: Project) -> PlanSketch?` – `nil`, wenn nichts angedockt ist; Wurzel = Eingangsraum (erster Erdgeschoss-Raum vom Typ Diele, sonst kein Sketch)
  - `PlanMapping.program(for:)` setzt für Räume mit Größenstufe ≠ 0 `targetAreaM2 = Zielfläche × Faktor` (nur in der Anfrage)
  - `AIServerClient.concepts(..., sketch: PlanSketch? = nil)`; `ConceptsBody.sketch`
  - `IdeasModel.Client` wird `(PlanProgram, String, String, PlanSketch?) async throws -> PlanConceptsResponse`

- [ ] **Step 1: Failing tests:** `Project.sketch` Rundlauf; `PlanMapping.sketch` ist `nil` ohne Docks und liefert sonst alle Kästchen inkl. Diele; Größenstufe ändert `targetAreaM2` in `program(for:)`, nicht `ProgramRoom.targetArea`; `makeConceptsRequest` kodiert `sketch` nur, wenn vorhanden; `IdeasModel.generate` reicht die Skizze durch.
- [ ] **Step 2–4:** rot → implementieren → grün (alle App-Tests).
- [ ] **Step 5: Commit** `Skizze: am Projekt speichern und mit den Vorschlägen anfragen`

### Task 5: App – Bildschirm „Skizze“

**Files:**
- Create: `HausPlaner/Views/Guide/SketchStepView.swift`
- Modify: `HausPlaner/Logic/SiteRules.swift` (`GuideStep`: neuer Fall `sketch` zwischen `rooms` und `budget`, Titel `"Skizze"`; Status: angedockte Räume → `.done("3 von 8 Räumen gelegt")`, sonst `.open("Freiwillig: Räume grob anordnen")`), `HausPlaner/Views/Guide/GuideView.swift`, `HausPlaner/Views/Guide/RoomsStepView.swift` (Abschnitt „Was soll nebeneinander liegen?“ samt `addRelation`/`editingRelation` aus der Oberfläche entfernen; `ProgramRelation`-Daten und `PlanMapping.relationships` bleiben), `HausPlaner/Views/HomeView.swift` (vor dem ersten Erstellen einmal anbieten), `project.yml` + Projektdatei (Version 0.17.0, Build 31), `README.md` (Funktionsliste)
- Test: `HausPlanerTests/SiteRulesTests.swift` (neuer Schritt, Status), `HausPlanerTests/WordingTests.swift` falls dort Texte geprüft werden

**Interfaces:**
- Consumes: Task 3 und 4.

Bildschirm (siehe Skizze im Spec):
- Zeichenfläche: Kästchen mit Raumnamen, automatisch eingepasst (kein Zoomen/Ziehen). Haustür-Markierung an der Eingangsseite der Diele (`project.entrancePlanSide`; fehlt sie, keine Markierung).
- **[+]** an jeder Raumseite, an der mindestens ein offener Raum andocken kann. Tippen → Auswahl „Noch offen“ (nur Räume, für die `canDock` gilt) → andocken.
- Raum antippen → Menü „Größer“, „Kleiner“ (ausgegraut am Ende der Stufen), „Entfernen“. Hängen andere Räume daran: Rückfrage `„Auch entfernen: Küche, Speisekammer?“`. Die Diele kann nicht entfernt werden.
- Kästchen mit Hinweis bekommen ein orangefarbenes Zeichen; der Text steht unter der Zeichenfläche.
- Unten die Liste „Noch offen“; Fußzeile: `„Freiwillig. Räume, die ihr nicht legt, verteilt die App selbst.“`
- „Alles zurücksetzen“ in der Werkzeugleiste (mit Rückfrage).
- Kein Erdgeschoss-Raum vom Typ Diele: statt der Zeichenfläche der Text `„Legt zuerst unter „Räume“ eine Diele an.“`
- Beim Öffnen `pruned` anwenden und speichern.
- Bedienhilfen: jedes [+] und jedes Kästchen mit sprechendem Label („Raum rechts an Diele andocken“, „Essen, normal groß“).

Anbieten vor dem ersten Erstellen: In `HomeView.startProposals()` – gibt es noch keine Vorschläge und ist die Skizze leer, erscheint einmal ein Dialog `„Wollt ihr die Räume erst grob anordnen?“` mit „Skizze öffnen“ und „Ohne Skizze erstellen“. Die Entscheidung wird am Projekt gemerkt (kein zweites Mal fragen).

- [ ] **Step 1:** Failing tests für `GuideStep` (Reihenfolge, Titel, Status-Texte).
- [ ] **Step 2–3:** rot → Schritt und Bildschirm bauen, Räume-Abschnitt entfernen, Dialog einbauen, Version anheben, `xcodegen` laufen lassen.
- [ ] **Step 4:** Alle App-Tests grün. Im Simulator prüfen (Screenshots in den Bericht): leere Skizze, vier angedockte Räume, Hinweis am WC, Größer/Kleiner, Entfernen mit Rückfrage, Dunkelmodus, kleines iPhone.
- [ ] **Step 5: Commit** `Skizze: Räume vor dem Erstellen grob anordnen (0.17.0)`

### Task 6: Abschluss

- [ ] **Step 1:** Server-Suite komplett (`cd server && uv run pytest -q`) und alle App-Tests.
- [ ] **Step 2:** Bericht an Henning: was neu ist, Screenshots, Rechenzeit einer Anfrage mit Skizze (lokal gemessen), offene Punkte. Fragen: Server auf Strato aktualisieren? App aufs iPhone installieren? **Beides nur mit seinem Ja.** Der Server muss vor der App aktualisiert werden (ein älterer Server lehnt Anfragen mit dem unbekannten Feld `sketch` ab).
