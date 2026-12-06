# Lageplan einlesen (Teil 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Im Schritt „Grundstück“ liest die KI aus einem Planbild einen Vorschlag für Breite, Tiefe und Straßenseite; der Mensch übernimmt oder verwirft.

**Architecture:** Der Server bekommt `POST /v1/site/read`: Er schickt Bild + Frage an einen bildfähigen Anbieter (Hauptweg Claude-Abo über `stream-json`-Eingabe ohne Werkzeuge), prüft die JSON-Beobachtungen und rechnet daraus die Maße. Die App verkleinert das Bild, ruft den Endpunkt und zeigt eine Vorschlagskarte; `apply` setzt die Felder und hält Haus und Einfahrt gültig.

**Tech Stack:** Python 3.12, FastAPI, pytest (Server, `cd server && uv run pytest`); Swift/SwiftUI/SwiftData, XCTest (App, `.superpowers/sdd/test.sh`).

**Spec:** `docs/superpowers/specs/2026-12-06-lageplan-einlesen-design.md`

## Global Constraints

- Nichts ändert sich am Projekt ohne „Übernehmen“. Fehler blockieren den Schritt nie.
- Jede Zahl der Karte trägt „abgelesen“ oder „geschätzt“.
- Abo-Claude bleibt ohne Werkzeuge (`--tools ""`), kein Datei- oder Shell-Zugriff.
- Bild und KI-Antwort werden auf dem Server weder gespeichert noch geloggt.
- Server-Meldungen an die App: deutsche Alltagssprache.
- SwiftData: jedes neue Attribut mit Standardwert.
- Grenzen: Seiten 5–200 m, Verhältnis 0,2–5, Fläche 50–20 000 m², Bild JPEG/PNG ≤ 6 MB, App-Bild ≤ 2000 px.
- API-Schlüssel und Anmeldungen trägt nur Henning ein.

## Review Focus

1. KI antwortet mit Text um das JSON herum oder in ```-Zaun → muss trotzdem gelesen werden (Test in Task 1).
2. KI liefert Zahlen als Text („476“, „ca. 476“) oder `null` → kein Absturz, sinnvoller Wert oder „nicht gefunden“ (Task 1).
3. Vorschlag kleiner als das Haus → Haus bleibt an (0,0) geklemmt, kein negativer Wert (Task 4).
4. Zweiter Tipp auf „lesen“ während des Lesens oder Bildwechsel währenddessen → alter Vorschlag erscheint nicht mehr (Task 5, von Hand).
5. Abo-Claude meldet abgelaufene Anmeldung im `stream-json`-Format → vorhandene „neu anmelden“-Meldung (Task 2).

---

### Task 1: Server – Beobachtungen der KI prüfen und Maße rechnen

**Files:**
- Create: `server/hausplaner/site/__init__.py` (leer), `server/hausplaner/site/reading.py`
- Test: `server/tests/test_site_reading.py`

**Interfaces:**
- Produces:
  ```python
  @dataclass(frozen=True)
  class SiteReading:
      found: bool
      area_m2: float | None = None
      area_source: str | None = None      # "read" | "estimated"
      width_m: float | None = None
      depth_m: float | None = None
      size_source: str | None = None      # "read" | "estimated"
      street_side: str | None = None      # "top" | "bottom" | "left" | "right"
      north_degrees: float | None = None
      note: str = ""
      def to_json(self) -> dict  # camelCase-Schlüssel wie in der Spec
  class UnreadableAnswer(Exception): ...
  def parse_observation(text: str) -> SiteReading
  def build_prompt(plot_label: str | None) -> str
  ```
- KI-JSON (von `build_prompt` verlangt): `{"found": bool, "areaM2": number|null, "widthM": number|null, "depthM": number|null, "widthToDepth": number|null, "streetSide": "top"|"bottom"|"left"|"right"|null, "northDegrees": number|null, "note": string}`. `widthM`/`depthM` nur, wenn als Zahl auf dem Plan; `widthToDepth` = Breite ÷ Tiefe im Plan; `northDegrees` = Drehung des Nordpfeils im Uhrzeigersinn gegen „oben“, nur wenn ein Pfeil da ist.

- [ ] **Step 1: Tests schreiben**

```python
def test_area_and_ratio_give_estimated_size():
    r = parse_observation('{"found":true,"areaM2":476,"widthToDepth":0.76,"streetSide":"bottom","note":"x"}')
    assert (r.found, r.width_m, r.depth_m, r.size_source, r.area_source) == (True, 19.0, 25.0, "estimated", "read")
    assert r.street_side == "bottom" and r.north_degrees is None

def test_read_dimensions_win():
    r = parse_observation('{"found":true,"areaM2":476,"widthM":18.4,"depthM":25.9,"widthToDepth":1}')
    assert (r.width_m, r.depth_m, r.size_source) == (18.4, 25.9, "read")

def test_dimensions_without_area_estimate_area():
    r = parse_observation('{"found":true,"widthM":20,"depthM":30}')
    assert (r.area_m2, r.area_source) == (600, "estimated")

def test_fenced_and_surrounded_json():
    assert parse_observation('Hier:\n```json\n{"found":true,"areaM2":"ca. 476","widthToDepth":"0,76"}\n```').width_m == 19.0

def test_not_found_cases():
    for text in ['{"found":false}', '{"found":true}', '{"found":true,"areaM2":476}',
                 '{"found":true,"areaM2":10,"widthToDepth":1}', '{"found":true,"areaM2":476,"widthToDepth":9}',
                 '{"found":true,"widthM":3,"depthM":30}']:
        assert parse_observation(text).found is False

def test_bad_street_and_north_are_dropped():
    r = parse_observation('{"found":true,"areaM2":476,"widthToDepth":1,"streetSide":"süd","northDegrees":"abc"}')
    assert r.street_side is None and r.north_degrees is None

def test_north_normalised():
    assert parse_observation('{"found":true,"areaM2":476,"widthToDepth":1,"northDegrees":-90}').north_degrees == 270

def test_unreadable():
    for text in ["", "kein json", "[1,2]"]:
        with pytest.raises(UnreadableAnswer): parse_observation(text)

def test_to_json_keys():
    assert set(parse_observation('{"found":true,"areaM2":476,"widthToDepth":0.76}').to_json()) == {
        "found","areaM2","areaSource","widthM","depthM","sizeSource","streetSide","northDegrees","note"}

def test_prompt_mentions_label():
    assert "93" in build_prompt("93") and "markiert" in build_prompt(None)
```

- [ ] **Step 2:** `cd server && uv run pytest tests/test_site_reading.py -q` → Expected: FAIL (Modul fehlt).
- [ ] **Step 3: `reading.py` umsetzen.** JSON = erstes `{` bis letztes `}` im Text. Zahlen: `float`/`int` oder Text mit Komma und Vorwort („ca.“) → erste Zahl. Schätzung: `w = round_half(sqrt(area*ratio))`, `d = round_half(area/w)` mit `round_half` = auf 0,5 runden. Abgelesene Maße unverändert (1 Nachkommastelle). `note` auf 300 Zeichen kürzen. `northDegrees` modulo 360.
- [ ] **Step 4:** gleicher Befehl → Expected: PASS.
- [ ] **Step 5:** Commit „Server: Lageplan-Beobachtungen prüfen und Maße rechnen“.

### Task 2: Server – Anbieter können ein Bild mitschicken

**Files:**
- Modify: `server/hausplaner/ai/providers.py`, `server/hausplaner/ai/cli_providers.py`
- Test: `server/tests/test_providers.py`, `server/tests/test_cli_providers.py`

**Interfaces:**
- Produces: `Image = tuple[str, bytes]` (media type, Bytes) in `providers.py`; alle Anbieter: `async def complete(self, system, prompt, cache_prefix=None, image: Image | None = None) -> Completion` und Klassenmerkmal `supports_images: bool` (alle vier: `True`).

- [ ] **Step 1: Tests schreiben** (vorhandene Schein-Clients/Schein-Programme der Testdateien nutzen):
  - `test_anthropic_sends_image_block`: Inhalt der Nachricht beginnt mit `{"type":"image","source":{"type":"base64","media_type":"image/jpeg","data":<b64>}}`, danach der Text.
  - `test_openai_sends_image_url`: Nutzerinhalt ist Liste mit `{"type":"image_url","image_url":{"url":"data:image/jpeg;base64,…"}}` und Textteil.
  - `test_claude_cli_image_uses_stream_json`: Argumente enthalten `--input-format stream-json`, `--output-format stream-json`, `--verbose` und weiterhin `--tools ""`; stdin ist genau eine JSON-Zeile `{"type":"user","message":{"role":"user","content":[Bildblock, Textblock]}}`; aus der Ausgabe wird die Zeile mit `"type":"result"` gelesen (`result`, `usage`).
  - `test_claude_cli_image_login_expired`: `result`-Zeile mit `is_error: true` und Text „Failed to authenticate … claude auth login“ → `ProviderError` mit der vorhandenen Anmelde-Meldung.
  - `test_claude_cli_without_image_unchanged`: Argumente ohne Bild wie bisher (`--output-format json`).
  - `test_codex_cli_image_file`: Argumente enthalten `--image <Pfad>`; die Datei liegt im Wegwerf-Ordner, hat die Bildbytes und die Endung `.jpg`/`.png`.
- [ ] **Step 2:** `uv run pytest tests/test_providers.py tests/test_cli_providers.py -q` → Expected: neue Tests FAIL.
- [ ] **Step 3: Umsetzen.** Ohne Bild bleibt jeder Aufruf Byte für Byte wie heute.
- [ ] **Step 4:** gleicher Befehl → PASS; `uv run pytest -q` → alles PASS.
- [ ] **Step 5:** Commit „Server: Anbieter können ein Bild mitschicken“.

### Task 3: Server – Endpunkt `/v1/site/read`

**Files:**
- Modify: `server/hausplaner/main.py`, `server/hausplaner/ai/tasks.py`, `server/README.md`
- Test: `server/tests/test_api_site.py`

**Interfaces:**
- Consumes: `parse_observation`, `build_prompt`, `UnreadableAnswer`, `SiteReading.to_json` (Task 1); `image=`-Parameter, `supports_images` (Task 2).
- Produces: `POST /v1/site/read` wie in der Spec; `/v1/config` → je Anbieter zusätzlich `"supportsImages": bool`; `TASKS["siteplan"]`.

- [ ] **Step 1: Tests schreiben** (Schein-Anbieter mit `supports_images` und aufgezeichnetem `image`):
  - Erfolg: Antwort enthält `found, widthM 19.0, depthM 25.0, sizeSource "estimated", provider, model, usage`; der Anbieter bekam `("image/jpeg", <Bytes>)` und einen Prompt mit „93“.
  - Ohne Token → 401. Kein Bild / kaputtes Base64 → 400 „Das Bild konnte nicht gelesen werden.“ Falscher Typ (`image/gif`) → 400 „Bitte ein Foto oder PNG/JPEG schicken.“ Über 6 MB → 413 „Das Bild ist zu groß.“
  - Nur Anbieter mit `supports_images = False` → 503 „Auf dem Server kann gerade keine KI Bilder lesen.“; mit gemischten Anbietern wird der bildfähige gewählt, auch wenn der Standard ein anderer ist.
  - KI antwortet „kein json“ → 502 „Die KI hat den Plan nicht verständlich beschrieben. Bitte nochmal versuchen.“
  - KI antwortet `{"found":false}` → 200 mit `found: false`.
  - `/v1/config` enthält `supportsImages`.
  - `caplog`: weder Base64-Anfang des Bildes noch die KI-Antwort stehen im Log.
- [ ] **Step 2:** `uv run pytest tests/test_api_site.py -q` → FAIL (404).
- [ ] **Step 3: Umsetzen.** Anbieterwahl: gewünschter oder Standard-Anbieter, wenn bildfähig; sonst der erste bildfähige. `plotLabel` auf 40 Zeichen kürzen, nur druckbare Zeichen.
- [ ] **Step 4:** `uv run pytest -q` → alles PASS.
- [ ] **Step 5:** Commit „Server: Endpunkt zum Lesen eines Lageplans“.

### Task 4: App – Logik, Server-Aufruf, Bildverkleinerung

**Files:**
- Create: `HausPlaner/Logic/SitePlanReading.swift`
- Modify: `HausPlaner/Logic/AIServerClient.swift`, `HausPlaner/Models/Models.swift`
- Test: `HausPlanerTests/SitePlanReadingTests.swift`

**Interfaces:**
- Produces:
  ```swift
  struct SitePlanReading: Decodable, Equatable {
      var found: Bool
      var areaM2: Double?; var areaSource: String?
      var widthM: Double?; var depthM: Double?; var sizeSource: String?
      var streetSide: String?; var northDegrees: Double?
      var note: String?
      struct Row: Equatable { var title: String; var value: String; var remark: String }
      var rows: [Row]                       // Fläche, Breite, Tiefe, Straße, Norden
      var isUsable: Bool                    // found && Breite/Tiefe vorhanden
      func apply(to project: Project)
      static func preparedImage(_ data: Data, maxDimension: CGFloat = 2000) -> Data?   // JPEG 0,8
  }
  extension PlotSide { init?(serverValue: String) }
  // AIServerClient
  func makeSitePlanRequest(jpeg: Data, plotLabel: String) throws -> URLRequest
  func readSitePlan(jpeg: Data, plotLabel: String) async throws -> SitePlanReading
  // Project
  var sitePlanLabel: String = ""
  ```
- Kartentexte: Bemerkung „abgelesen“ / „geschätzt“; Straße „erkannt“ oder Wert „nicht erkannt“ + Bemerkung „bitte unten wählen“; Norden Wert „oben“/„rechts“/„unten“/„links“/„x° gedreht“ + „abgelesen“, sonst „nicht auf dem Plan“ + „bitte unten einstellen“. Fläche „ca. 476 m²“.

- [ ] **Step 1: Tests schreiben**
  - Dekodieren des Spec-Beispiels; `isUsable` wahr; `found:false` → nicht nutzbar.
  - `rows` für das Beispiel: `("Fläche","ca. 476 m²","abgelesen")`, `("Breite","19 m","geschätzt")`, `("Tiefe","25 m","geschätzt")`, `("Straße","unten","erkannt")`, `("Norden","nicht auf dem Plan","bitte unten einstellen")`.
  - `apply`: Projekt 20 × 30, Haus (9,18,10,10), Straße `.right`, Norden 90 → nach Vorschlag 19 × 25/`bottom`/Norden `nil`: Maße und Straße gesetzt, Norden bleibt 90, Haus = (9,15,10,10), `drivewayOffset` liegt in `SiteRules.drivewayRange`.
  - `apply` mit Vorschlag 8 × 8 und Haus 10 × 10 → Haus-Ursprung (0,0).
  - `apply` mit `northDegrees: 270` → Norden 270; mit nicht nutzbarem Vorschlag → Projekt unverändert.
  - `preparedImage`: 4000 × 3000-Bild → längste Seite 2000, JPEG-Kopf `FF D8`; Müll-Daten → `nil`.
  - `makeSitePlanRequest`: Pfad `/v1/site/read`, Körper mit `imageBase64`, `mediaType "image/jpeg"`, `plotLabel`.
- [ ] **Step 2:** `.superpowers/sdd/test.sh` → Expected: Übersetzungsfehler (Typ fehlt).
- [ ] **Step 3: Umsetzen.** Signatur von `SiteRules.drivewayRange` aus `SiteRules.swift` lesen und benutzen.
- [ ] **Step 4:** `.superpowers/sdd/test.sh` → alle Tests PASS.
- [ ] **Step 5:** Commit „App: Lageplan-Vorschlag als Logik und Server-Aufruf“.

### Task 5: App – Abschnitt „Lageplan einlesen“

**Files:**
- Modify: `HausPlaner/Views/Guide/PlotStepView.swift`, `project.yml` (0.7.0 / 8)
- Test: von Hand im Simulator

**Interfaces:**
- Consumes: alles aus Task 4; vorhandene Bildauswahl (`PhotosPicker`, `fileImporter`, `SitePlanRenderer`).

- [ ] **Step 1: Abschnitt bauen** wie im Bild der Spec, ganz oben. Zustände: bereit / liest (mit „Abbrechen“) / Vorschlag (Karte mit `rows`, Satz der KI, Hinweis auf 1–2 m, „Übernehmen“/„Verwerfen“) / Hinweis (Fehler oder „nichts gefunden“). Bildwechsel oder Abbruch verwirft laufende Anfrage und Vorschlag. Die Bildauswahl zieht aus dem Aufklapper nach oben; der Aufklapper behält Größe, Verschieben, Sichtbarkeit, Entfernen. Fußzeile: „Das Bild wird dafür an euren KI-Server geschickt.“ Ohne eingerichteten Server: Knopf aus, Hinweis „Der KI-Server ist nicht eingerichtet (unter Erweitert).“
- [ ] **Step 2:** `.superpowers/sdd/test.sh` → alle Tests PASS.
- [ ] **Step 3: Simulator.** Hennings Planfoto in die Simulator-Fotos legen (`xcrun simctl addmedia`), Nummer 93, lesen, Karte prüfen, übernehmen, Zeichnung prüfen; „Verwerfen“; ohne Bild; Dunkelmodus. Review-Focus 4 prüfen.
- [ ] **Step 4:** Version 0.7.0 (8); Commit „Lageplan einlesen im Schritt Grundstück, Version 0.7.0“.

### Task 6: Echter Abo-Weg

**Files:** ggf. `server/hausplaner/ai/cli_providers.py` + Test

- [ ] **Step 1:** Voraussetzung: Henning hat lokal `claude auth login` ausgeführt. Server lokal starten (`ENABLE_CLI_PROVIDERS=1`, `APP_TOKEN=test`) und `/v1/site/read` mit dem Planfoto aufrufen. Expected: `found: true`, Fläche 476, Straße `bottom`.
- [ ] **Step 2:** Schlägt die Bildübergabe per `stream-json` fehl: Ersatz laut Spec (Bild in den Wegwerf-Ordner, nur `--tools Read`), mit Test für Argumente; Ruling ins Protokoll.
- [ ] **Step 3:** Commit, falls geändert. Die Aktualisierung des Servers auf Strato macht Henning bzw. nur auf seine Ansage.
