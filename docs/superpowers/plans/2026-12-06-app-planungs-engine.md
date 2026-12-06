# App-Anbindung der Planungs-Engine – Implementierungsplan Phase 1, Teil B

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** In der iPhone-App gibt man ein strukturiertes Raumprogramm samt Gebäudehülle ein, lässt den Server mehrere geprüfte Grundrisse berechnen, vergleicht sie, übernimmt einen als Variante und kann jede Variante nach Handbearbeitung per Knopf prüfen lassen.

**Architecture:** Die App bleibt Bedienoberfläche; Geometrie und Prüfung kommen vom Python-Server (Teil A, `/v1/plan/*`). Neue SwiftData-Modelle speichern das Raumprogramm (stabile Raum-IDs); eine reine Swift-Schicht (`Logic/`) übersetzt zwischen SwiftData (Meter) und dem Server-Format (ganzzahlige Millimeter, camelCase). Räume einer Variante tragen die Raum-ID des Programms, damit Prüfberichte und spätere Sperren Räume eindeutig treffen. Zusätzlich räumt ein Server-Task die in Teil A zurückgestellten Punkte ab.

**Tech Stack:** SwiftUI, SwiftData, XCTest, XcodeGen (`xcodegen generate` nach neuen Dateien); Server: Python/FastAPI, pytest (`cd server && uv run pytest -q -W error`).

**Spec:** `docs/konzept/ki-hausplaner-konzept.md` (Abschn. 4, 6, 8, 12). Vorgänger: `docs/superpowers/plans/2026-12-06-planungs-engine-python.md` (API-Vertrag). Entscheidungen vom 2026-12-06: eigener Bildschirm „Raumprogramm“; Kandidaten vergleichen, dann einen übernehmen; Prüfen per Knopf im Editor.

## Global Constraints

- Leitprinzip: „Die KI plant, die Software konstruiert und prüft.“ Die App erfindet keine Geometrie; Flächen und Prüfstatus kommen aus Server-Berechnungen.
- Server-JSON exakt wie in Teil A: camelCase (`schemaVersion: "1.0"`, `targetAreaM2`, `areaTolerancePct`, `minWidthMm`, `xMm`, `yMm`, `widthMm`, `depthMm`, `ruleId`, `elementIds`, `totalRoomAreaM2`, `envelopeAreaM2`, `areaDeviationM2`), Relationship-Schlüssel `from`/`to`, Statuswerte `PASS`/`FAIL`/`WARNING`/`NOT_CHECKED`, `OK`/`INFEASIBLE`/`TIMEOUT`.
- Endpunkte: `POST /v1/plan/solve` `{program, candidates, timeLimitS}`, `POST /v1/plan/validate` `{program, layout}`, `GET /v1/plan/fixtures/{id}`; alle mit `Authorization: Bearer <token>`; Fehler `{"error": "<Deutsch>"}`.
- App speichert Maße weiter in Metern (`Double`); Umrechnung ausschließlich in der Logic-Schicht: `mm = Int((m * 1000).rounded())`, `m = Double(mm) / 1000`.
- Raum-IDs: Regex `^[a-z0-9][a-z0-9-]*$`, eindeutig pro Projekt, nach dem Anlegen unveränderlich.
- Raumtypen-Rohwerte unverändert aus `HausPlaner/Logic/Kinds.swift`.
- SwiftData: nur additive Änderungen (neue Modelle, neue Properties mit Default) – bestehende Projekte müssen ohne Datenverlust weiterlaufen.
- Server-Limits (Teil A): max. 50 Räume, 200 Beziehungen; `candidates` 1–5, `timeLimitS` 1–30. Die App sendet `candidates: 3`, `timeLimitS: 20`.
- Texte in der App auf Deutsch. „Nicht geprüft“ ist immer sichtbar; ein Gesamtstatus darf nie ein `FAIL` verdecken.
- App-Version für dieses Release: `MARKETING_VERSION 0.3.0`, `CURRENT_PROJECT_VERSION 4`.

## Review Focus

1. **Altes Projekt ohne Raumprogramm** öffnen: kein Absturz, Raumprogramm leer, Hülle mit Default, „Grundrisse berechnen“ gesperrt mit Hinweis. → Test in Task 2.
2. **Raum umbenennen nach dem Anlegen**: ID bleibt gleich, Beziehungen bleiben gültig. → Test in Task 2.
3. **Raum löschen, der in Beziehungen vorkommt**: Beziehungen werden mitgelöscht, sonst lehnt der Server das Programm ab. → Test in Task 2.
4. **Variante mit Räumen ohne Programm-ID prüfen** (alte, handgezeichnete Räume): werden nicht verschickt; die App nennt sie im Bericht als „nicht im Raumprogramm“. → Test in Task 3.
5. **Server nicht erreichbar / 422 vom Server**: deutsche Meldung des Servers wird angezeigt, Eingaben gehen nicht verloren. → Test in Task 3.

---

## Dateistruktur

```
HausPlaner/Models/Models.swift          + ProgramRoom, ProgramRelation; Project: Hülle + Beziehungen; Room: programID
HausPlaner/Logic/PlanDTO.swift          Codable-Typen des Server-Vertrags
HausPlaner/Logic/PlanMapping.swift      SwiftData ↔ DTO (m ↔ mm), ID-Erzeugung, Kandidat → Variante
HausPlaner/Logic/AIServerClient.swift   + solve, validate, fixture (gemeinsamer JSON-Transport)
HausPlaner/Views/ProgramView.swift      Bildschirm „Raumprogramm“ (Hülle, Räume, Beziehungen)
HausPlaner/Views/ProgramRoomEditor.swift Sheet zum Bearbeiten eines Programm-Raums / einer Beziehung
HausPlaner/Views/CandidatesView.swift   Berechnen, Kandidaten vergleichen, übernehmen
HausPlaner/Views/LayoutPreview.swift    Nur-Lese-Vorschau eines Layouts (Canvas)
HausPlaner/Views/ReportView.swift       Prüfbericht
HausPlaner/Views/FloorPlanCanvas.swift  + Markierung beanstandeter Räume
HausPlaner/Views/VariantEditorView.swift + Knopf „Prüfen“
HausPlaner/Views/ProjectView.swift      + Eintrag „Raumprogramm“
HausPlaner/App/HausPlanerApp.swift      + neue Modelle im Container
HausPlanerTests/PlanTests.swift         Tests für DTO und Mapping
server/hausplaner/...                   Task 1 (zurückgestellte Punkte)
```

---

### Task 1: Server – zurückgestellte Punkte aus Teil A

**Files:**
- Modify: `server/hausplaner/main.py` (`_german_message`), `server/hausplaner/engine/solver.py`, `server/hausplaner/engine/validate.py`
- Test: `server/tests/test_api_engine.py`, `server/tests/test_solver.py`, `server/tests/test_validate.py`

**Interfaces:**
- Produces: keine neuen Signaturen; geänderte Inhalte von Fehlermeldungen und Berichten.

- [ ] **Step 1: Tests schreiben**
  - `test_pydantic_errors_are_german`: `targetAreaM2: 0` → 422, Meldung enthält „größer als 0“; fehlendes Pflichtfeld `envelope` → Meldung enthält „fehlt“; unbekanntes Feld → „nicht erlaubt“; ID `"Wohnen 1"` → „ungültiges Format“. Kein englischer Satz („Input should“, „Field required“, „Extra inputs“) in der Meldung.
  - `test_skipped_upper_storey_rooms_reported`: Programm mit required-Raum `bad-og` auf `storey: 1` → jeder Kandidatenbericht enthält `room.present` mit `NOT_CHECKED`, `elementIds == ["bad-og"]`, Meldung „Obergeschoss wird noch nicht geplant.“; `report.valid` bleibt `True`.
  - `test_cross_storey_relationship_not_checked`: Beziehung EG↔OG → im Solver-Kandidaten und in `validate` Ergebnis `relationship` mit `NOT_CHECKED` (nicht FAIL), Meldung „Beziehung zwischen Geschossen wird noch nicht geprüft.“
  - `test_preferred_room_without_size_is_dropped`: preferred-Raum mit `minWidthMm` größer als die Hülle → Status `OK` (nicht INFEASIBLE), Raum fehlt in allen Kandidaten, `message` nennt die Raum-ID; ein required-Raum ohne Größe bleibt `INFEASIBLE` (bestehender Test unverändert).
- [ ] **Step 2: FAIL prüfen** – `cd server && uv run pytest -q -W error`
- [ ] **Step 3: Implementieren.** Deutsche Übersetzung für die Pydantic-Fehlertypen `greater_than`, `greater_than_equal`, `less_than_equal`, `missing`, `extra_forbidden`, `string_pattern_mismatch`, `literal_error`, `int_parsing`, `int_from_float`, `float_parsing`, `finite_number`, `too_short`, `too_long`, `enum`; unbekannte Typen → „Ungültiger Wert“. Format bleibt „Ungültige Eingabe bei „<Pfad>“: <deutscher Text>“. Bei NOT_CHECKED-Einträgen der übersprungenen Räume: im Solver an die Berichte anhängen, `valid` nicht verändern.
- [ ] **Step 4: PASS prüfen** – ganze Suite grün, keine Warnungen.
- [ ] **Step 5: Commit** – `"Server: deutsche Validierungsmeldungen, Obergeschoss und Wunschräume sauber gemeldet"`

---

### Task 2: Datenmodell Raumprogramm und Übersetzung ins Server-Format

**Files:**
- Modify: `HausPlaner/Models/Models.swift`, `HausPlaner/App/HausPlanerApp.swift`, `project.yml` (Version 0.3.0 / 4)
- Create: `HausPlaner/Logic/PlanDTO.swift`, `HausPlaner/Logic/PlanMapping.swift`, `HausPlanerTests/PlanTests.swift`

**Interfaces:**
- Produces (SwiftData, alle Properties mit Default):
  - `@Model final class ProgramRoom`: `roomID: String = ""`, `name: String = "Raum"`, `typeRaw: String`, `targetArea: Double = 12` (m²), `tolerancePercent: Double = 10`, `minWidth: Double = 2.0` (m), `isRequired: Bool = true`, `storey: Int = 0`, `sortIndex: Int = 0`, `project: Project?`; computed `type: RoomType`.
  - `@Model final class ProgramRelation`: `fromID: String = ""`, `toID: String = ""`, `typeRaw: String = "adjacent"` (`adjacent` | `open_connection`), `isRequired: Bool = true`, `project: Project?`.
  - `Project`: `@Relationship(deleteRule: .cascade) var programRooms: [ProgramRoom]? = []`, `@Relationship(deleteRule: .cascade) var programRelations: [ProgramRelation]? = []`, `envelopeX: Double = 0`, `envelopeY: Double = 0`, `envelopeWidth: Double = 12`, `envelopeDepth: Double = 10` (m); `sortedProgramRooms`.
  - `Room`: `programID: String? = nil`; `Variant.duplicate` kopiert `programID`.
  - `PlanDTO.swift` (alle `Codable, Equatable`, Feldnamen = JSON-Namen aus Global Constraints): `PlanRect(xMm, yMm, widthMm, depthMm: Int)`, `PlanPlot(widthMm, depthMm: Int, northDegrees: Double)`, `PlanRoomRequirement(id, name, type: String, storey: Int, targetAreaM2, areaTolerancePct: Double, minWidthMm: Int, priority: String)`, `PlanRelationship(from, to, type, priority: String)`, `PlanProgram(schemaVersion, plot, envelope, rooms, relationships)`, `PlanPlacedRoom(id: String, xMm, yMm, widthMm, depthMm, storey: Int)`, `PlanLayout(rooms)`, `PlanCheckStatus` (enum, rawValues `PASS` …), `PlanCheckResult(ruleId, status, elementIds, message)`, `PlanMetrics(totalRoomAreaM2, envelopeAreaM2, areaDeviationM2)`, `PlanReport(valid, results, metrics)`, `PlanSolveStatus` (`OK`/`INFEASIBLE`/`TIMEOUT`), `PlanCandidate(layout, report)`, `PlanSolveResult(status, candidates, message)`.
  - `PlanMapping.swift` (enum `PlanMapping`, reine Funktionen):
    - `static func makeRoomID(name: String, existing: Set<String>) -> String` – Kleinbuchstaben, ä→ae ö→oe ü→ue ß→ss, alles andere → `-`, Mehrfach-`-` zusammenfassen, Rand-`-` entfernen, leer → `raum`; bei Kollision `-2`, `-3` …
    - `static func program(for project: Project) -> PlanProgram`
    - `static func layout(for variant: Variant) -> (layout: PlanLayout, unlinkedRoomNames: [String])`
    - `static func importProgram(_ program: PlanProgram, into project: Project, context: ModelContext)` – ersetzt Programm-Räume, Beziehungen und Hülle (für Vorlagen).
    - `static func makeVariant(from layout: PlanLayout, project: Project, name: String, context: ModelContext) -> Variant` – Räume bekommen Name/Typ aus dem Programm, `programID`, Maße in m.
  - `Project.deleteProgramRoom(_:context:)` löscht auch alle Beziehungen, die seine ID nutzen.

- [ ] **Step 1: Tests schreiben** – `HausPlanerTests/PlanTests.swift` (In-Memory-`ModelContainer` mit allen Modellen):
  - `testRoomIDFromGermanName`: „Büro 2“ → `buero-2`; „Wohnen/Essen“ → `wohnen-essen`; „  “ → `raum`; Kollision mit `{"buero"}` für „Büro“ → `buero-2`.
  - `testProgramEncodesServerJSON`: Projekt (Grundstück 17 × 28 m, Hülle x 2.5, y 0, 12 × 10), Raum „Wohnen“ 35 m² Pflicht, „Büro“ 12 m² Wunsch mit Mindestbreite 2.4 m, Beziehung offen Pflicht → JSON enthält `"schemaVersion":"1.0"`, `"widthMm":17000`, `"xMm":2500`, `"targetAreaM2":35`, `"minWidthMm":2400`, `"priority":"preferred"`, `"from":"wohnen"`, `"type":"open_connection"`.
  - `testDecodesSolveResult`: festes JSON mit einem Kandidaten (camelCase, `status: "OK"`, Bericht mit je einem PASS/FAIL/NOT_CHECKED) → korrekt dekodiert.
  - `testRenameKeepsIDAndRelations`: Raum umbenennen → `roomID` unverändert, Beziehung zeigt weiter auf ihn.
  - `testDeletingRoomRemovesItsRelations`.
  - `testOldProjectDefaults`: neues `Project` ohne Programm → `program(for:)` hat leere `rooms`, Hülle 12000 × 10000.
  - `testMakeVariantFromLayout`: Layout mit `wohnen` (2500, 0, 7000 × 5000) → Variante mit Raum „Wohnen“, Typ aus Programm, x 2.5, Breite 7.0, `programID == "wohnen"`.
  - `testDuplicateKeepsProgramID`.
- [ ] **Step 2: FAIL prüfen** – `xcodegen generate && xcodebuild test -scheme HausPlaner -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath <scratch>` (Build-Fehler wegen fehlender Typen ist der erwartete RED).
- [ ] **Step 3: Implementieren.** Container in `HausPlanerApp` um `ProgramRoom.self, ProgramRelation.self` ergänzen.
- [ ] **Step 4: PASS prüfen** – alle Tests grün (auch die bestehenden 15).
- [ ] **Step 5: Commit** – `"App: Raumprogramm als Datenmodell, Übersetzung ins Server-Format"`

---

### Task 3: Server-Client für Planung und Prüfung

**Files:**
- Modify: `HausPlaner/Logic/AIServerClient.swift`
- Test: `HausPlanerTests/PlanTests.swift` (bzw. `LogicTests.swift` für die bestehende Client-Testklasse)

**Interfaces:**
- Consumes: DTOs aus Task 2.
- Produces auf `AIServerClient`:
  - `func makeJSONRequest(path: String, method: String = "POST", body: (some Encodable)?) throws -> URLRequest` (gemeinsam für alle Aufrufe; `complete` nutzt ihn ebenfalls, Verhalten unverändert)
  - `func solve(program: PlanProgram, candidates: Int = 3, timeLimit: Int = 20) async throws -> PlanSolveResult` – Timeout der Anfrage 60 s.
  - `func validate(program: PlanProgram, layout: PlanLayout) async throws -> PlanReport`
  - `func fixture(id: String) async throws -> PlanProgram` (GET)
  - Fehler wie bisher: `AIServerError.server(<Servertext>)` für Nicht-200 mit `{"error": …}`, `.unreachable` bei Netzfehler.

- [ ] **Step 1: Tests schreiben** – Request-Bau (ohne Netz): `testSolveRequestBody` (Pfad `/v1/plan/solve`, Bearer-Header, Body-JSON `candidates: 3`, `timeLimitS: 20`, `program.schemaVersion == "1.0"`); `testValidateRequestBody`; `testFixtureRequestIsGET`; `testServerErrorMessagePassedThrough` über eine `URLProtocol`-Attrappe, die 422 `{"error":"Ungültige Eingabe …"}` liefert → `AIServerError.server("Ungültige Eingabe …")`; `testUnreachable` (Attrappe wirft `URLError(.notConnectedToInternet)`) → `.unreachable`. Bestehende Client-Tests bleiben grün.
- [ ] **Step 2: FAIL prüfen.**
- [ ] **Step 3: Implementieren.** `URLSession` bleibt injizierbar (`session`-Property existiert bereits).
- [ ] **Step 4: PASS prüfen.**
- [ ] **Step 5: Commit** – `"App: Server-Client für Planung, Prüfung und Vorlagen"`

---

### Task 4: Bildschirm „Raumprogramm“

**Files:**
- Create: `HausPlaner/Views/ProgramView.swift`, `HausPlaner/Views/ProgramRoomEditor.swift`
- Modify: `HausPlaner/Views/ProjectView.swift`

**Interfaces:**
- Consumes: Modelle und `PlanMapping` (Task 2), `AIServerClient.fixture` (Task 3), `AIServerConfig.current`.
- Produces: `ProgramView(project: Project)`. Der Knopf „Grundrisse berechnen“ kommt erst in Task 5.

**Inhalt (Reihenfolge der Sections):**
1. **Gebäudehülle**: x, y, Breite, Tiefe in m (`TextField` mit `.number`-Format, Schritt 0,5 m), darunter Fläche in m² und Hinweis, wenn die Hülle über das Grundstück hinausragt (rot).
2. **Räume**: Liste nach `sortIndex` mit Name, Typ-Symbol, „35 m² · Pflicht“ bzw. „· Wunsch“, „OG“-Kennzeichen bei `storey == 1`; Tippen öffnet `ProgramRoomEditor` (Name, Typ-Picker mit deutschen Labels, Zielfläche, Toleranz %, Mindestbreite m, Pflicht-Schalter, Geschoss EG/OG mit Fußnote „Obergeschoss wird noch nicht geplant“); Wischen löscht über `deleteProgramRoom`; „Raum hinzufügen“ erzeugt ID über `makeRoomID` und öffnet den Editor. Fußzeile: Summe Zielflächen vs. Hüllenfläche („96 m² von 120 m²“), rot wenn die Pflichtsumme größer ist.
3. **Beziehungen**: Liste „Wohnen ↔ Küche · offen · Pflicht“; Editor-Sheet mit zwei Raum-Pickern (verschiedene Räume), Art (benachbart / offen verbunden), Pflicht-Schalter.
4. **Vorlage**: Knopf „Referenz-Erdgeschoss laden“ (lädt `fixture(id: "referenz-eg")` über `importProgram`) mit Bestätigungsdialog „Ersetzt das aktuelle Raumprogramm.“; Fehler als rote Fußzeile.

`ProjectView`: neuer `NavigationLink` „Raumprogramm“ (Symbol `square.grid.3x3`) direkt unter „Projektbrief“.

- [ ] **Step 1: Bauen** – `xcodegen generate`, Build für Simulator erfolgreich, keine neuen Warnungen.
- [ ] **Step 2: Sichtprüfung im Simulator** (`mcp__Claude_Code_iOS_Simulator__control` oder `xcrun simctl`): neues Projekt → Raumprogramm → Vorlage laden → 8 Räume und 4 Beziehungen sichtbar, Summe „96 m² von 120 m²“; Raum umbenennen; Raum mit Beziehung löschen → Beziehung verschwindet. Screenshot in den Report.
- [ ] **Step 3: Commit** – `"App: Bildschirm Raumprogramm mit Hülle, Räumen, Beziehungen und Vorlage"`

---

### Task 5: Kandidaten berechnen, vergleichen, übernehmen

**Files:**
- Create: `HausPlaner/Views/CandidatesView.swift`, `HausPlaner/Views/LayoutPreview.swift`, `HausPlaner/Views/ReportView.swift`
- Modify: `HausPlaner/Views/ProgramView.swift` (Knopf)

**Interfaces:**
- Consumes: `AIServerClient.solve`, `PlanMapping.program`, `PlanMapping.makeVariant`.
- Produces:
  - `LayoutPreview(layout: PlanLayout, envelope: PlanRect, program: PlanProgram, flaggedIDs: Set<String> = [])` – Canvas, maßstäblich in die verfügbare Breite eingepasst; Hülle als Umriss, Räume als Rechtecke mit Name und m² (Fläche aus `widthMm*depthMm`), beanstandete Räume rot umrandet.
  - `ReportView(report: PlanReport, roomNames: [String: String], extraNotes: [String] = [])` – oben Zusammenfassung „✓ n bestanden · ✕ n nicht bestanden · ! n Warnungen · ○ n nicht geprüft“ (Zählung über `results`); darunter Abschnitte in der Reihenfolge Nicht bestanden, Warnungen, Nicht geprüft, Bestanden (eingeklappt); Raum-IDs in Meldungslisten werden über `roomNames` als Namen angezeigt; `extraNotes` (z. B. „nicht im Raumprogramm: …“) als eigener Abschnitt „Hinweise“.
  - `CandidatesView(project: Project)`.

**Verhalten:**
- `ProgramView`: Abschnitt „Grundrisse berechnen“ mit Knopf; deaktiviert, wenn kein Server eingerichtet ist (`AIServerConfig.current == nil`) oder keine Räume vorhanden sind (Fußnote sagt warum). Öffnet `CandidatesView` als Navigation.
- `CandidatesView` startet beim Erscheinen `solve` (3 Kandidaten, 20 s), zeigt Fortschritt „Engine rechnet …“.
  - `OK`: `TabView` (Seitenstil) mit je Kandidat: Titel „Kandidat 1 von 3“, `LayoutPreview`, Kennzahlen (Raumfläche, Hüllenfläche, Flächenabweichung), Zusammenfassung des Berichts mit Link auf `ReportView`, Knopf „Als Variante übernehmen“ → `makeVariant(name: "Engine-Kandidat <n> · <Uhrzeit>")`, danach Bestätigung und Rücksprung zum Projekt. Server-`message` als Fußzeile.
  - `INFEASIBLE`: Symbol, Überschrift „Nicht lösbar“, Server-`message` als Begründung, Knopf „Raumprogramm anpassen“ (zurück).
  - `TIMEOUT`: „Keine Lösung in der Zeit gefunden“ + `message`, Knopf „Nochmal versuchen“.
  - Fehler (`AIServerError`): Meldung + „Nochmal versuchen“.
- Nur gültige Kandidaten kommen vom Server; die App zeigt trotzdem jeden `FAIL` sichtbar an, falls einer auftaucht.

- [ ] **Step 1: Bauen** – Build ohne neue Warnungen; bestehende Tests grün.
- [ ] **Step 2: Sichtprüfung im Simulator gegen den echten Server** (`Config/Secrets.xcconfig` ist lokal vorhanden): Vorlage laden → „Grundrisse berechnen“ → 3 Kandidaten blätterbar, Vorschau maßstäblich, Bericht zeigt 5 „nicht geprüft“ → Kandidat 2 übernehmen → neue Variante erscheint in der Projektliste und öffnet im Editor mit 8 Räumen. Zweiter Lauf mit einer Hülle von 6 × 6 m → „Nicht lösbar“ mit Begründung. Screenshots in den Report.
- [ ] **Step 3: Commit** – `"App: Grundriss-Kandidaten berechnen, vergleichen und übernehmen"`

---

### Task 6: „Prüfen“ im Varianten-Editor und Auslieferung aufs iPhone

**Files:**
- Modify: `HausPlaner/Views/VariantEditorView.swift`, `HausPlaner/Views/FloorPlanCanvas.swift`, `README.md` (Abschnitt „Stand“ um Raumprogramm/Engine ergänzen)

**Interfaces:**
- Consumes: `AIServerClient.validate`, `PlanMapping.program`, `PlanMapping.layout`, `ReportView` (Task 5).
- Produces: `FloorPlanCanvas` bekommt `var flaggedRoomIDs: Set<String> = []` (Default, bestehende Aufrufe unverändert); Räume mit `programID` in der Menge werden rot umrandet.

**Verhalten:**
- Toolbar-Knopf „Prüfen“ (Symbol `checkmark.seal`), deaktiviert ohne Server oder ohne Raumprogramm. Während der Anfrage Fortschrittsanzeige im Knopf.
- Ergebnis als Sheet `ReportView` mit `extraNotes` = „Nicht im Raumprogramm (nicht geprüft): <Namen>“ für Räume ohne `programID`.
- Nach dem Schließen bleiben Räume mit `FAIL` (aus `elementIds` aller FAIL-Ergebnisse) rot markiert, bis die Variante verändert oder erneut geprüft wird; ein kleines Banner über dem Plan zeigt „Prüfung: ✕ 2 nicht bestanden“ bzw. „Prüfung bestanden (im implementierten Umfang)“.
- Fehler vom Server: Alert mit der Servermeldung.

- [ ] **Step 1: Bauen**, alle Tests grün.
- [ ] **Step 2: Sichtprüfung im Simulator**: übernommene Engine-Variante → Prüfen → bestanden; Raum „Küche“ per Inspector auf 2 × 2 m verkleinern → Prüfen → Küche rot, Bericht nennt Fläche und Beziehung Wohnen–Küche. Alte handgezeichnete Variante → Hinweis „nicht im Raumprogramm“. Screenshots in den Report.
- [ ] **Step 3: Aufs iPhone** – laut Memory `hausplaner-iphone-deploy`: aus `~/Developer/Hausgestaltung-App` bauen, `xcodebuild … -destination 'platform=iOS,name=iPhone von Henning' -allowProvisioningUpdates DEVELOPMENT_TEAM=3BTXJM84NR CODE_SIGN_STYLE=Automatic`, `xcrun devicectl device install app` + `process launch`. Bestehende Projekte auf dem Gerät müssen erhalten bleiben (Migration).
- [ ] **Step 4: Commit** – `"App: Varianten per Knopf prüfen, Version 0.3.0"`

---

## Abnahme (Konzept Abschn. 12, Umfang Teil B)

- Raumprogramm mit Pflicht/Wunsch, Beziehungen und Hülle wird in der App erfasst und dauerhaft gespeichert – Task 2/4.
- Ein zulässiges Programm wird in mehrere maßstäbliche, geprüfte Kandidaten überführt und verglichen – Task 5.
- Unlösbare Programme werden in der App eindeutig als solche erklärt – Task 5.
- Geprüfte, nicht geprüfte und fehlgeschlagene Bedingungen sind in der UI klar unterschieden – Task 5/6.
- Handbearbeitete Varianten lassen sich prüfen; Flächen kommen aus der Geometrie – Task 6.
- Offen für spätere Phasen: Sperren von Räumen in der App, Versionshistorie, KI übersetzt Wünsche in das Raumprogramm, Obergeschoss im Solver, Wände/Türen.
