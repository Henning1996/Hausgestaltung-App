# Laufwege und Gartenseite Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Der Server erzeugt nur noch Grundrisse, in denen jeder Raum von Diele/Flur (oder dem Wohnbereich) aus erreichbar ist, und „Garten“ ist nur die Hausseite mit echtem Platz.

**Architecture:** Eine neue, reine Regel-Datei `engine/circulation.py` ist die einzige Quelle der Laufwege-Regeln. Der Validator prüft damit fertige Layouts, der CP-SAT-Solver baut aus derselben Tabelle seine Nebenbedingungen (in beiden Modi, `fill` und `connected`). Die Gartenseite ist eine reine Funktion in `site/outdoor.py`, die der Wunsch-Prüfer und die Fassaden-Wünsche an den Solver benutzen.

**Tech Stack:** Python 3, FastAPI, OR-Tools CP-SAT, pydantic, pytest (`cd server && uv run pytest`).

**Spec:** `docs/superpowers/specs/2026-12-07-laufwege-gartenseite-design.md`

## Global Constraints

- Nur `server/` ändern. Keine Änderung an der iOS-App, kein Deploy ohne Hennings ausdrückliches Ja.
- Solver und Validator müssen exakt dieselbe Regel haben: `solve()` wirft `RuntimeError`, wenn der Validator alle Kandidaten ablehnt.
- „Türbreite Wand“ = `MIN_SHARED_WALL_MM` (1000 mm) aus `hausplaner/model/schema.py`.
- Gartenseite: mindestens 5 m frei, als Konstante `GARDEN_MIN_DEPTH_MM = 5000`.
- Verstöße gegen die Laufwege sind `FAIL`. Geht es nicht auf, wird die Diele größer, die Regel wird nicht gelockert.
- Meldungen an Nutzer auf Deutsch in Alltagssprache, Raumnamen aus `RoomRequirement.name`.
- Die Tests laufen lange (mehrere Minuten). Immer mit Zeitlimit ≥ 10 min oder im Hintergrund starten; einzelne Dateien gezielt aufrufen.
- Keine Geometrie-Logik in KI-Prompts; neue Planungslogik gehört in die Engine.

## Review Focus

1. **Geschoss ohne Diele/Flur** (Fixture `klein`, Obergeschoss ohne Flur): Erwartet wird ein lösbares Programm mit dem Ersatz-Verteiler als Wurzel, kein neues `INFEASIBLE` und kein Absturz. → Test in Task 1 und Task 3.
2. **Gesperrte oder fast feste Räume** (`fixed`, `near` + `stay` beim Weiterentwickeln), deren Lage die Laufwege unmöglich macht: Erwartet wird `INFEASIBLE` mit einem Satz, der die Laufwege nennt, nicht die allgemeine Meldung. → Test in Task 3.
3. **Von Hand geändertes Layout** über `POST /v1/plan/validate` mit unbekannten Räumen oder ohne den Wurzelraum: Erwartet wird `NOT_CHECKED` für die Laufwege, kein Fehler 500. → Test in Task 1.
4. **Wunschraum, der an keinen Verteiler passt:** Erwartet wird, dass der Raum weggelassen wird (wie bisher bei Platzmangel), nicht dass das ganze Programm scheitert. → Test in Task 3.
5. **Kleines Grundstück ohne Seite mit 5 m:** Erwartet wird das bisherige Verhalten (jede Seite außer der Straße zählt), kein „Wunsch nicht erfüllbar“ für alle Entwürfe. → Test in Task 4.

---

### Task 1: Laufwege-Regeln und Prüfbericht

**Files:**
- Create: `server/hausplaner/engine/circulation.py`
- Modify: `server/hausplaner/engine/validate.py` (nach dem Block `layout.connected`, vor `ground = by_storey.get(0, [])`)
- Test: `server/tests/test_circulation.py`

**Interfaces:**
- Produces (in `circulation.py`):
  - `LIVING_AREA: frozenset[RoomType]` = living, dining, kitchen
  - `ALLOWED_PARENTS: dict[RoomType, frozenset[RoomType]]` mit genau diesen Werten:
    - bedroom, child, bath, wc, office, stairs, hallway → {hallway}
    - utility → {hallway, kitchen}
    - storage, technical, garage → {hallway, utility}
    - living, dining, kitchen, other → {hallway, living, dining, kitchen}
  - `root_id(program: RoomProgram, storey: int) -> str | None` – erster Pflichtraum (`Priority.REQUIRED`) des Geschosses in Programm-Reihenfolge nach dieser Typ-Rangfolge: hallway; sonst im Geschoss 1 stairs; sonst living, dining, kitchen; sonst `None`.
  - `may_hang_on(child: RoomType, parent: RoomType, parent_is_root: bool) -> bool` – `True`, wenn `parent` in `ALLOWED_PARENTS[child]` liegt oder `parent_is_root` und hallway in `ALLOWED_PARENTS[child]`.
  - `unreachable(program: RoomProgram, rooms: Sequence[PlacedRoom], storey: int) -> list[str] | None` – Breitensuche ab Wurzel über Raumpaare mit `shared_wall_mm ≥ MIN_SHARED_WALL_MM` und `may_hang_on`; liefert sortierte IDs der nicht erreichten Räume, die im Programm stehen. `None`, wenn es keine Wurzel gibt oder die Wurzel nicht in `rooms` liegt. Räume ohne Programmeintrag werden übersprungen.
  - `living_at_hall(program: RoomProgram, rooms: Sequence[PlacedRoom]) -> bool | None` – nur Geschoss 0: `True`, wenn ein platzierter living- oder dining-Raum ≥ `MIN_SHARED_WALL_MM` Wand mit der Wurzel teilt. `None`, wenn die Wurzel kein hallway ist, fehlt, oder kein living/dining platziert ist.
- Produces (im Bericht): Regeln `circulation.reachable` (je Geschoss ein Ergebnis) und `circulation.living`.

- [ ] **Step 1: Failing tests schreiben** in `tests/test_circulation.py`. Hilfsfunktion `program(rooms, storeys=...)` nach dem Muster von `tests/test_connected_solver.py`; Layouts von Hand als `PlacedRoom`.

```python
def test_office_between_hall_and_living_is_reported():
    # Diele 2×4 | Arbeiten 3×4 | Wohnen 5×4 nebeneinander, Wohnen berührt die Diele nicht
    report = validate(prog, layout)
    reach = [r for r in report.results if r.rule_id == "circulation.reachable"]
    assert reach[0].status == CheckStatus.FAIL
    assert reach[0].element_ids == ["wohnen"]
    assert reach[0].message == "In „Wohnen“ kommt man nur durch „Arbeiten“."
    assert not report.valid

def test_kitchen_through_dining_is_fine():
    # Diele – Essen – Küche in einer Reihe
    assert unreachable(prog, layout.rooms, 0) == []

def test_garage_and_storage_may_hang_on_utility():
    assert unreachable(prog, layout.rooms, 0) == []

def test_bath_behind_bedroom_is_unreachable():
    assert unreachable(prog, layout.rooms, 0) == ["bad"]

def test_living_must_touch_entrance_hall():
    # Diele – Küche – Wohnen: erreichbar, aber Wohnen/Essen nicht an der Diele
    result = next(r for r in report.results if r.rule_id == "circulation.living")
    assert result.status == CheckStatus.FAIL
    assert result.message == "Von der Haustür kommt man nicht direkt in den Wohn- oder Essbereich."

def test_storey_without_hall_uses_living_as_root():
    # Fixture klein (keine Diele): Wurzel ist der Wohnraum, alles Erreichbare zählt
    assert root_id(load_fixture("klein")[1], 0) is not None

def test_upper_storey_without_hall_uses_stairs():
    assert root_id(prog_two_storeys_no_upper_hall, 1) == "treppe-og"

def test_missing_root_or_unknown_rooms_are_not_checked():
    # Layout ohne die Diele, dafür mit einem Raum, den das Programm nicht kennt
    result = next(r for r in report.results if r.rule_id == "circulation.reachable")
    assert result.status == CheckStatus.NOT_CHECKED
```

- [ ] **Step 2: Tests laufen lassen, Fehlschlag sehen**

Run: `cd server && uv run pytest tests/test_circulation.py -q`
Expected: FAIL (Modul `hausplaner.engine.circulation` fehlt)

- [ ] **Step 3: `circulation.py` schreiben** mit den Signaturen aus „Interfaces“. Reine Funktionen, keine OR-Tools-Importe.

- [ ] **Step 4: Validator erweitern.** Je Geschoss in `by_storey` ein Ergebnis `circulation.reachable`:
  - `None` → `NOT_CHECKED`, Meldung `"Laufwege im Geschoss {storey} nicht geprüft: Der Eingangsraum fehlt."`
  - leere Liste → `PASS`, `"Jeder Raum im Geschoss {storey} ist von Diele oder Flur aus erreichbar."`
  - sonst `FAIL`, `element_ids` = die IDs, Meldung je Raum aneinandergehängt: `"In „{name}“ kommt man nur durch „{nachbar}“."` – Nachbarn sind die Räume mit türbreiter gemeinsamer Wand, nach Name sortiert, mit `" oder "` verbunden. Ohne solchen Nachbarn: `"„{name}“ hat keine Wand zu Diele oder Flur."`
  
  Für Geschoss 0 zusätzlich `circulation.living`: `True` → `PASS` (`"Der Wohn- oder Essbereich liegt direkt an der Diele."`), `False` → `FAIL` mit der Meldung aus dem Test, `None` → kein Eintrag.

- [ ] **Step 5: Tests laufen lassen**

Run: `cd server && uv run pytest tests/test_circulation.py tests/test_validate.py -q`
Expected: `test_circulation.py` PASS. Schlägt ein alter Test in `test_validate.py` fehl, weil sein Layout ein Durchgangszimmer hat: Layout im Test anpassen und im Commit-Text nennen.

- [ ] **Step 6: Commit**

```bash
git add server/hausplaner/engine/circulation.py server/hausplaner/engine/validate.py server/tests/test_circulation.py server/tests/test_validate.py
git commit -m "Prüfbericht: Laufwege – jeder Raum an Diele, Flur oder Wohnbereich"
```

---

### Task 2: Die Diele darf wachsen und lang sein

Damit an der Diele genug Wand für alle Türen ist, bekommt sie mehr Spielraum als andere Räume – im Solver und im Validator gleich.

**Files:**
- Modify: `server/hausplaner/model/schema.py` (neben `MAX_ASPECT_RATIO`)
- Modify: `server/hausplaner/engine/solver.py` (`_size_options`, `_no_option_reason`)
- Modify: `server/hausplaner/engine/validate.py` (Flächen- und Seitenverhältnis-Prüfung der Räume, Zeilen ~130–180)
- Test: `server/tests/test_solver.py`, `server/tests/test_validate.py`

**Interfaces:**
- Produces (in `schema.py`):
  - `HALL_EXTRA_AREA_PCT = 60` und `HALL_MAX_ASPECT_RATIO = 4.0`
  - `area_bounds_m2(req: RoomRequirement) -> tuple[float, float]` – (Ziel − Toleranz, Ziel + Toleranz); für `RoomType.HALLWAY` ist die obere Grenze `Ziel × (1 + max(Toleranz, HALL_EXTRA_AREA_PCT) / 100)`.
  - `max_aspect_ratio(req: RoomRequirement) -> float` – `HALL_MAX_ASPECT_RATIO` für hallway, sonst `MAX_ASPECT_RATIO`.

- [ ] **Step 1: Failing tests**

```python
def test_hall_may_grow_and_be_long():
    hall = RoomRequirement(id="diele", name="Diele", type="hallway", target_area_m2=8, min_width_mm=1500)
    assert area_bounds_m2(hall) == (7.2, 12.8)
    assert max_aspect_ratio(hall) == 4.0

def test_other_rooms_keep_their_limits():
    room = RoomRequirement(id="kind", name="Kind", type="child", target_area_m2=12)
    assert area_bounds_m2(room) == (10.8, 13.2)
    assert max_aspect_ratio(room) == 2.5

def test_validator_accepts_long_hall():
    # Diele 1,5 m × 6 m = 9 m² bei Ziel 8 m²: bisher FAIL (Seitenverhältnis 4), jetzt PASS
    assert not [r for r in report.results if r.status == CheckStatus.FAIL and "diele" in r.element_ids]
```

- [ ] **Step 2: Fehlschlag sehen** – `cd server && uv run pytest tests/test_solver.py tests/test_validate.py -q -k "hall"` → FAIL (Namen fehlen)

- [ ] **Step 3: Helfer in `schema.py` schreiben; `_size_options`, `_no_option_reason` und die Raumprüfung im Validator benutzen sie** statt der festen Formeln. Die Abweichungskosten in `_size_options` bleiben `abs(Ist − Ziel)`, damit die Diele nur wächst, wenn es nötig ist.

- [ ] **Step 4: Tests** – `cd server && uv run pytest tests/test_solver.py tests/test_validate.py tests/test_schema.py -q` → PASS

- [ ] **Step 5: Commit**

```bash
git add server/hausplaner/model/schema.py server/hausplaner/engine/solver.py server/hausplaner/engine/validate.py server/tests
git commit -m "Diele darf größer und länger werden, damit genug Wand für Türen da ist"
```

---

### Task 3: Laufwege im Solver

**Files:**
- Modify: `server/hausplaner/engine/solver.py` (`_build_model`, `_connect_rooms`, `solve`)
- Test: `server/tests/test_circulation_solver.py` (neu)

**Interfaces:**
- Consumes: `root_id`, `may_hang_on`, `unreachable`, `living_at_hall` aus Task 1; `area_bounds_m2`, `max_aspect_ratio` aus Task 2.
- Produces:
  - `_adjacency(model, rooms: list[_RoomVars], wall: int) -> tuple[dict[tuple[int, int], cp_model.IntVar], list]` – die Nachbarschafts-Variablen und gemeinsamen Wandlängen, herausgelöst aus `_connect_rooms`. `_connect_rooms` bekommt das Ergebnis übergeben statt es selbst zu bauen.
  - `_circulation(model, program: RoomProgram, rooms: list[_RoomVars], adjacent, storey: int) -> None` – wird in `_build_model` in **beiden** Zweigen (`fill` und `connected`) aufgerufen, auch wenn `connected=False`.
  - `solve(..., circulation: bool = True)` und derselbe Schalter in `_build_model`.

- [ ] **Step 1: Messung vorher.** Vor jeder Änderung ausführen und Ausgabe notieren (kommt in den Abschlussbericht):

```bash
cd server && uv run python -c "
import time
from hausplaner.fixtures import load_fixture
from hausplaner.engine.solver import solve
for name in ('klein', 'referenz-eg'):
    t = time.monotonic(); r = solve(load_fixture(name)[1], candidates=3, time_limit_s=20)
    print(name, r.status, len(r.candidates), round(time.monotonic() - t, 1), 's')
"
```

(`load_fixture` liefert `(Name, Programm)`.)

- [ ] **Step 2: Failing tests** in `tests/test_circulation_solver.py`. Programm `family()`: Diele 9, Wohnen 26, Essen 14, Küche 12, Arbeiten 11, WC 3, Hauswirtschaft 8, Treppe 5 (alle Pflicht, Geschoss 0), Hülle passend zur Flächensumme.

```python
@pytest.mark.parametrize("seed", [0, 1, 2])
def test_no_candidate_has_walk_through_rooms(seed):
    result = solve(family(), candidates=3, seed=seed, time_limit_s=20)
    assert result.status == SolveStatus.OK, result.message
    for c in result.candidates:
        assert unreachable(family(), c.layout.rooms, 0) == []
        assert living_at_hall(family(), c.layout.rooms) is True
        assert c.report.valid

def test_filled_mode_obeys_the_same_rules():
    result = solve_filled(family(), candidates=1, time_limit_s=20)
    assert result.status == SolveStatus.OK, result.message
    assert unreachable(family(), result.candidates[0].layout.rooms, 0) == []

@pytest.mark.parametrize("name", ["klein", "referenz-eg"])
def test_fixtures_stay_solvable(name):
    result = solve(load_fixture(name)[1], candidates=1, time_limit_s=20)
    assert result.status == SolveStatus.OK, result.message

def test_optional_room_without_access_is_dropped_not_fatal():
    # family() plus Wunschraum „Bad“ (preferred) in einer Hülle, in der an der Diele kein Platz mehr ist
    result = solve(prog, candidates=1, time_limit_s=20)
    assert result.status == SolveStatus.OK
    assert "bad" not in {r.id for r in result.candidates[0].layout.rooms}

def test_fixed_rooms_that_block_access_explain_why():
    # Wohnen fest in der Ecke gegenüber der fest gesetzten Diele
    result = solve(family(), candidates=1, time_limit_s=10, fixed={"diele": ..., "wohnen": ...})
    assert result.status == SolveStatus.INFEASIBLE
    assert "Laufwege" in result.message

def test_upper_storey_without_hall_hangs_on_stairs():
    result = solve(two_storeys_no_upper_hall(), storey=1, candidates=1, time_limit_s=20)
    assert result.status in (SolveStatus.OK, SolveStatus.INFEASIBLE)   # kein Absturz
    if result.status == SolveStatus.OK:
        assert unreachable(two_storeys_no_upper_hall(), result.candidates[0].layout.rooms, 1) == []
```

- [ ] **Step 3: Fehlschlag sehen** – `cd server && uv run pytest tests/test_circulation_solver.py -q` → FAIL (Durchgangszimmer in mindestens einem Kandidaten oder `unreachable` nicht leer)

- [ ] **Step 4: `_adjacency` herauslösen, `_circulation` schreiben.** Das Modell (die Tests legen es nicht fest):

```python
# Wurzel = root_id(program, storey); ohne Wurzel keine Nebenbedingung.
# level[k] ∈ [0, n]; level[root] == 0.
# Für jeden anderen Raum k und jeden Raum m ≠ k mit
#   may_hang_on(type[k], type[m], m == root):
#     parent[k][m] ⇒ adjacent[(k, m)], present[m], level[m] + 1 <= level[k]
# present[k] ⇒ OR(parent[k][*])          (kein erlaubter Elternraum ⇒ present[k] == 0)
# Regel 2, nur Geschoss 0 und nur wenn die Wurzel ein hallway ist:
#   L = living- und dining-Räume;  OR(present[x] for x in L) ⇒ OR(adjacent[(root, x)] ∧ present[x])
```

  Wichtig: Nachbarschaft gilt auch für abwesende Räume als Variable; deshalb `present[m]` ausdrücklich verlangen.

- [ ] **Step 5: Erklärung bei Unlösbarkeit.** Ist das Modell mit `circulation=True` unlösbar, löst `solve()` einmal mit `circulation=False` nach (Zeitlimit `min(2.0, Restzeit)`). Gibt es dort eine Lösung, endet die Meldung mit: `" Die Laufwege gehen so nicht auf: Nicht jeder Raum bekommt eine Wand zu Diele oder Flur."` Das Ergebnis bleibt `INFEASIBLE`; die Lösung ohne Laufwege wird nicht zurückgegeben.

- [ ] **Step 6: Tests und Messung nachher**

Run: `cd server && uv run pytest tests/test_circulation_solver.py tests/test_solver.py tests/test_connected_solver.py tests/test_fill.py tests/test_upper_storey.py tests/test_targeted_change.py -q`
Expected: PASS. Dann den Befehl aus Step 1 wiederholen und beide Messungen im Commit-Text nennen.

**Stopp-Regel:** Wird eine Fixture, die vorher `OK` war, `INFEASIBLE`, oder verdoppelt sich die Lösezeit von `referenz-eg`: nicht die Regel lockern und keine Konstanten raten, sondern anhalten und melden (Messwerte, welche Regel bindet).

- [ ] **Step 7: Commit**

```bash
git add server/hausplaner/engine/solver.py server/tests/test_circulation_solver.py
git commit -m "Solver: Laufwege als feste Regel – kein Durchgang durch Arbeits-, Schlaf- oder Badezimmer"
```

---

### Task 4: Gartenseite nach echtem Platz

**Files:**
- Modify: `server/hausplaner/site/outdoor.py` (neben `_side_of`)
- Modify: `server/hausplaner/site/wishes.py` (`WishKind.GARDEN_VIEW` in `check_wishes`)
- Test: `server/tests/test_garden_side.py` (neu), `server/tests/test_wishes.py`

**Interfaces:**
- Produces (in `outdoor.py`):
  - `GARDEN_MIN_DEPTH_MM = 5000`
  - `garden_sides(program: RoomProgram, house: Rect, brief: OutdoorBrief) -> list[EnvSide]` – Reihenfolge wie `EnvSide`. Eine Seite zählt, wenn der Abstand Hauskante–Grundstücksgrenze ≥ `GARDEN_MIN_DEPTH_MM` ist und Einfahrt (`brief.driveway`) plus Carport (`carport_rect(brief, program)`) zusammen weniger als die Hälfte des Streifens `_outside(house, side, abstand)` bedecken. Die Straßenseite steht nur in der Liste, wenn keine andere Seite zählt. Zählt gar keine Seite: alle Seiten außer der Straßenseite (bisheriges Verhalten).

- [ ] **Step 1: Failing tests.** Grundstück 20 × 30 m, Straße unten (`EnvSide.BOTTOM`), Haus 10 × 10 m.

```python
def test_strip_behind_the_house_is_not_garden():
    house = Rect(x_mm=5000, y_mm=3000, width_mm=10000, depth_mm=10000)   # 3 m zur hinteren Grenze
    assert EnvSide.TOP not in garden_sides(prog, house, brief)

def test_sides_with_five_metres_count():
    house = Rect(x_mm=2000, y_mm=3000, width_mm=10000, depth_mm=10000)   # rechts 8 m frei
    assert garden_sides(prog, house, brief) == [EnvSide.RIGHT]

def test_street_side_only_when_nothing_else():
    house = Rect(x_mm=5000, y_mm=3000, width_mm=10000, depth_mm=10000)   # links/rechts je 5 m → zählen
    assert EnvSide.BOTTOM not in garden_sides(prog, house, brief)
    narrow = Rect(x_mm=3000, y_mm=3000, width_mm=14000, depth_mm=10000)  # nur vorn 17 m
    assert garden_sides(prog, narrow, brief) == [EnvSide.BOTTOM]

def test_side_with_the_carport_is_not_garden():
    # Einfahrt links an der Straße, Carport dahinter füllt den linken Streifen
    assert EnvSide.LEFT not in garden_sides(prog, house, brief_with_carport)

def test_tiny_plot_falls_back_to_all_but_street():
    # Grundstück 16 × 16 m, Haus mit 3 m Abstand rundum
    assert garden_sides(small, house, brief) == [EnvSide.TOP, EnvSide.RIGHT, EnvSide.LEFT]

def test_garden_view_wish_needs_a_real_garden_side():
    # Küche nur an der hinteren Wand (3 m zur Grenze): bisher erfüllt, jetzt nicht
    result = check_wishes([wish], prog, layout, brief, None)[0]
    assert result.met is False
    assert result.reason == "Schaut nur auf den schmalen Streifen zur Grenze, nicht in den Garten: Küche."
```

- [ ] **Step 2: Fehlschlag sehen** – `cd server && uv run pytest tests/test_garden_side.py -q` → FAIL (`garden_sides` fehlt)

- [ ] **Step 3: `garden_sides` schreiben; `GARDEN_VIEW` umstellen.** Im Wunsch-Prüfer: `house` ist die schon vorhandene `_bbox(ground)`; `blind` = Räume ohne Außenseite in `garden_sides(...)`. Liegt der Raum an der Straße oder innen, bleibt der alte Grund-Text; liegt er nur an einer Seite ohne Platz, der neue Text aus dem Test.

- [ ] **Step 4: Tests** – `cd server && uv run pytest tests/test_garden_side.py tests/test_wishes.py tests/test_outdoor.py -q` → PASS

- [ ] **Step 5: Commit**

```bash
git add server/hausplaner/site/outdoor.py server/hausplaner/site/wishes.py server/tests/test_garden_side.py server/tests/test_wishes.py
git commit -m "Gartenseite nur, wo wirklich Garten liegt (ab 5 m, ohne Carport und Einfahrt)"
```

---

### Task 5: Wohnbereich zur Gartenseite ausrichten

**Files:**
- Modify: `server/hausplaner/site/outdoor.py` (neben `with_carport_side`; `outdoor_prompt`)
- Modify: `server/hausplaner/main.py:784` und `:1018` (dort, wo `with_carport_side` aufgerufen wird)
- Test: `server/tests/test_garden_side.py`, `server/tests/test_api_concepts.py`

**Interfaces:**
- Consumes: `garden_sides` aus Task 4; `ResolvedConcept`, `FacadeRule` wie in `with_carport_side`.
- Produces: `with_garden_side(resolved: ResolvedConcept, brief: OutdoorBrief | None) -> ResolvedConcept`
  - Unverändert zurück, wenn `brief is None` oder `brief.free_placement` (dann rückt `best_shift` das Haus erst nach dem Lösen; der Wunsch wird danach geprüft).
  - Sonst: `sides = garden_sides(resolved.program, resolved.envelope, brief)`. Beste Seite = die mit `brief.sun` als Himmelsrichtung, sonst die mit dem höchsten `_SUN_WEIGHT`.
  - Für die ersten living- und dining-Räume im Erdgeschoss (und kitchen, wenn `brief.kitchen_view`): bestehende `PREFERRED`-Fassadenwünsche des Raums auf Seiten **außerhalb** von `sides` entfernen; hat der Raum danach keinen Wunsch auf einer Seite in `sides`, `FacadeRule(raum, beste_seite, Priority.PREFERRED)` anhängen. `REQUIRED`-Regeln bleiben unberührt.
  - Hauswirtschaft, Technik, WC, Abstellraum bekommen keine neue Regel (die frei gewordenen Seiten ergeben sich).
- `outdoor_prompt` schickt zusätzlich `"gartenSeiten"`: die Himmelsrichtungen von `garden_sides` für das Baufenster bzw. die feste Hauslage, damit die KI ihre Fassadenwünsche dorthin legt. Nur das Datenfeld, kein neuer Regeltext.

- [ ] **Step 1: Failing tests**

```python
def test_living_gets_a_wish_for_the_garden_side():
    # Haus 3 m vor der hinteren Grenze, rechts 8 m frei; die KI wünscht Wohnen nach hinten
    out = with_garden_side(resolved, brief)
    rules = [(f.room_id, f.side, f.priority) for f in out.facade if f.room_id == "wohnen"]
    assert rules == [("wohnen", EnvSide.RIGHT, Priority.PREFERRED)]

def test_required_rules_and_free_placement_are_left_alone():
    assert with_garden_side(resolved_with_required, brief).facade == resolved_with_required.facade
    assert with_garden_side(resolved, brief.model_copy(update={"free_placement": True})) is resolved

def test_kitchen_only_with_kitchen_view():
    assert not [f for f in with_garden_side(resolved, brief).facade if f.room_id == "kueche"]
    seen = with_garden_side(resolved, brief.model_copy(update={"kitchen_view": True}))
    assert [f.side for f in seen.facade if f.room_id == "kueche"] == [EnvSide.RIGHT]
```

- [ ] **Step 2: Fehlschlag sehen** – `cd server && uv run pytest tests/test_garden_side.py -q -k "wish or required or kitchen"` → FAIL

- [ ] **Step 3: `with_garden_side` schreiben und an beiden Stellen in `main.py` als äußersten Schritt einhängen** (`with_garden_side(with_carport_side(...), req.outdoor)`); `gartenSeiten` in `outdoor_prompt` ergänzen und den dortigen Test in `tests/test_outdoor.py` um das Feld erweitern.

- [ ] **Step 4: Tests** – `cd server && uv run pytest tests/test_garden_side.py tests/test_outdoor.py tests/test_api_concepts.py tests/test_api_refine.py tests/test_prompts.py -q` → PASS

- [ ] **Step 5: Commit**

```bash
git add server/hausplaner/site/outdoor.py server/hausplaner/main.py server/tests
git commit -m "Wohnen, Essen und Küche richten sich nach der echten Gartenseite"
```

---

### Task 6: Abschluss

**Files:**
- Modify: `README.md` (Abschnitt „KI-Server“)

- [ ] **Step 1: Alle Server-Tests** – `cd server && uv run pytest -q` (im Hintergrund oder mit 10 min Zeitlimit). Expected: alles PASS.

- [ ] **Step 2: README.** Im Abschnitt „KI-Server“ den Satz „Wände, Türen, Treppen und Baugrenzen sind noch nicht geprüft“ ergänzen um: Laufwege (`circulation.reachable`, `circulation.living`) werden geprüft und vom Solver eingehalten; die Gartenseite zählt ab 5 m freier Tiefe.

- [ ] **Step 3: Commit**

```bash
git add README.md
git commit -m "README: Laufwege und Gartenseite"
```

- [ ] **Step 4: Bericht an Henning.** Messwerte vorher/nachher aus Task 3, angepasste alte Tests, und die Frage, ob der Server auf Strato aktualisiert werden soll (Befehl steht im README unter „Deploy“). **Nicht ohne sein Ja deployen.** Nach dem Deploy erzeugt Henning in der App neue Vorschläge und schaut, ob die Wege stimmen.
