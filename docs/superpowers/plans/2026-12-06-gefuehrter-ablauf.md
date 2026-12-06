# Geführter Ablauf (Teil 1) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Die App führt in sechs Schritten vom Grundstück bis zum Grundriss-Vorschlag und zeigt danach eine Startseite „Mein Haus“; alle Texte in Alltagssprache.

**Architecture:** Reine Logik (`SiteRules`) rechnet Bauregeln, Hausgröße, Schritt-Status und Start-Raumlisten und ist mit XCTest abgedeckt. Sechs Schritt-Views arbeiten direkt auf dem vorhandenen `Project`-Modell und laufen in zwei Rahmen: `GuideView` (Weiter/Zurück) und einzeln von `HomeView` aus. Vorhandene Ansichten (Ideen, Editor, Prüfbericht) bekommen nur neue Texte und Einstiege.

**Tech Stack:** SwiftUI, SwiftData, XCTest, XcodeGen. iOS 18. Kein Server-Change.

**Spec:** `docs/superpowers/specs/2026-12-06-gefuehrter-ablauf-design.md`

## Global Constraints

- Nur aus `~/Developer/Hausgestaltung-App` bauen. Nach neuen Dateien `xcodegen generate`.
- Testlauf: `xcodegen generate && xcodebuild -scheme HausPlaner -destination 'platform=iOS Simulator,name=iPhone 17 Pro' test 2>&1 | tail -30` → `** TEST SUCCEEDED **`.
- Alle neuen `@Model`-Attribute haben Standardwerte (CloudKit-Regel im Modell), keine Migration.
- Koordinaten: Ursprung oben links, x nach rechts, y nach unten, Meter. `PlotSide.bottom` ist die Kante `y = plotDepth`.
- Sichtbare Texte Deutsch, Du/Ihr-Form wie bisher („euer“). Kein Wort aus der linken Spalte des Wörterbuchs der Spec außerhalb von „Erweitert“.
- Regelverstöße warnen, sperren nie. „Weiter“ ist nie gesperrt.
- Server-Format (`PlanDTO`) bleibt unverändert.
- Keine neuen Abhängigkeiten.

## Review Focus

1. Grundstück oder Haus mit 0 oder negativer Breite/Tiefe → keine Division durch 0, keine NaN-Zeichnung; Status „offen“.
2. Haus größer als das Grundstück → Zeichnung bleibt bedienbar, Befund „Haus passt nicht aufs Grundstück“.
3. Bestehendes Projekt mit Räumen/Grundrissen → kein Ablauf, Daten vollständig auf „Mein Haus“.
4. Regeln nicht bestätigt → Status nie „in Ordnung“ für Regel-Befunde (`unknown`).
5. KI-Server nicht eingerichtet oder keine Räume → der große Knopf erklärt, was fehlt, statt nichts zu tun.

---

### Task 1: Modellfelder und `SiteRules`

**Files:**
- Modify: `HausPlaner/Models/Models.swift` (Klasse `Project`)
- Create: `HausPlaner/Logic/SiteRules.swift`
- Modify: `HausPlaner/Logic/IdeaStore.swift` (`briefText`)
- Test: `HausPlanerTests/SiteRulesTests.swift`

**Interfaces — Produces:**

```swift
// Models.swift, in Project
var streetSideRaw: String = PlotSide.bottom.rawValue
var drivewayOffset: Double = 4        // Mitte der Einfahrt, Meter entlang der Straßenkante ab deren linkem/oberem Ende
var drivewayWidth: Double = 3
var targetLivingArea: Double = 140
var storeyCount: Int = 1
var houseProportion: Double = 0.5     // Regler „eher breit ↔ eher tief“
var ruleBoundaryDistance: Double = 3
var ruleMaxBuiltShare: Double = 0.4
var ruleMaxSealedShare: Double = 0.6
var ruleMaxStoreys: Int = 2
var ruleFlatRoofRequired: Bool = false
var ruleMaxDrivewayWidth: Double = 5
var rulesConfirmed: Bool = false
var guideFinished: Bool = false
var streetSide: PlotSide { get set }
var houseRect: CGRect { get set }     // envelopeX/Y/Width/Depth
var siteInput: SiteInput { get }      // sealedOutdoorArea aus Favorit (sonst erstem Grundriss), sonst 0
var needsGuide: Bool { get }          // !guideFinished && keine programRooms && kein Variant mit Räumen
var currentFloorPlans: [Variant] { get } // sortedVariants ohne leere (keine Räume, keine Außenflächen)

// SiteRules.swift
enum PlotSide: String, CaseIterable { case top, right, bottom, left
    func label(northDegrees: Double) -> String }   // „im Süden“ usw., über PromptBuilder-Logik für Norden
struct SiteRuleSet: Equatable { var boundaryDistance = 3.0, maxBuiltShare = 0.4, maxSealedShare = 0.6
    var maxStoreys = 2, maxDrivewayWidth = 5.0, flatRoofRequired = false }
struct SiteInput: Equatable { var plotWidth, plotDepth: Double; var house: CGRect; var storeyCount: Int
    var streetSide: PlotSide; var drivewayOffset, drivewayWidth: Double
    var sealedOutdoorArea: Double; var rules: SiteRuleSet; var rulesConfirmed: Bool }
enum RuleID: CaseIterable { case insidePlot, boundaryDistance, builtShare, sealedShare, storeys, drivewayWidth }
enum RuleState: Equatable { case ok, violated(String), unknown }
struct RuleFinding: Equatable { var id: RuleID; var state: RuleState }
enum GuideStep: Int, CaseIterable, Identifiable { case plot, rules, placement, size, rooms, budget
    var title: String }  // Grundstück, Bauregeln, Haus & Einfahrt, Größe, Räume & Wünsche, Budget
enum StepStatus: Equatable { case done(String), open(String), problem(String) }  // Text = Zeile auf „Mein Haus“
struct StarterRoom: Equatable { var name: String; var type: RoomType; var area: Double; var storey: Int }

enum SiteRules {
    static let footprintFactor = 1.2
    static func buildableRect(plotWidth: Double, plotDepth: Double, boundaryDistance: Double) -> CGRect  // .null wenn nichts bleibt
    static func clampHouse(_ house: CGRect, plotWidth: Double, plotDepth: Double) -> CGRect            // ins Grundstück schieben, Raster 0,5 m
    static func footprint(livingArea: Double, storeys: Int) -> Double
    static func houseSize(area: Double, proportion: Double) -> CGSize   // ratio = pow(2, 2*p-1); Breite = sqrt(area*ratio); beide auf 0,5 m gerundet, Minimum 4 m
    static func drivewayRange(side: PlotSide, plotWidth: Double, plotDepth: Double) -> ClosedRange<Double>
    static func check(_ input: SiteInput) -> [RuleFinding]              // immer alle RuleID in fester Reihenfolge
    static func status(of step: GuideStep, input: SiteInput, roomCount: Int, groundFloorRoomArea: Double, budget: Double) -> StepStatus
    static func starterRooms(livingArea: Double, storeys: Int) -> [StarterRoom]
    static func briefLines(_ input: SiteInput, northDegrees: Double) -> [String]
}
```

Regeln für `check`: `insidePlot` wird immer geprüft; alle anderen sind `.unknown`, solange `rulesConfirmed == false`. `builtShare` = Hausfläche ÷ Grundstücksfläche; `sealedShare` = (Hausfläche + `sealedOutdoorArea`) ÷ Grundstücksfläche. Grundstücksfläche ≤ 0 → alle `.unknown`, `insidePlot` `.violated`. Verstoß-Texte in Alltagssprache mit Zahlen, z. B. „Das Haus steht 1 m von der Grenze, erlaubt sind mindestens 3 m.“

Regeln für `status`: `.plot` offen bei Breite/Tiefe ≤ 0; `.rules` offen solange nicht bestätigt; `.placement` Problem bei Verstoß `insidePlot`/`boundaryDistance`/`drivewayWidth`; `.size` Problem bei `builtShare`/`sealedShare`/`storeys`; `.rooms` offen bei `roomCount == 0`, Problem wenn `groundFloorRoomArea` > Hausfläche; `.budget` offen bei `budget <= 0`.

`starterRooms`: drei Stufen (≤ 110, ≤ 160, darüber); bei `storeys == 2` Schlaf-/Kinderzimmer und ein Bad im OG (storey 1), sonst alles EG; Flächen so skaliert, dass die Summe 85–100 % von `livingArea` beträgt und die EG-Summe ≤ `footprint(...)`.

`IdeaStore.briefText`: `SiteRules.briefLines(project.siteInput, northDegrees:)` an den **Anfang** stellen (Straße, Einfahrt, Geschosse, Flachdach falls verlangt), danach wie bisher, Limit 1500 bleibt.

- [ ] **Step 1: Failing tests** in `SiteRulesTests.swift` (XCTest, `@testable import HausPlaner`):

```swift
func testBuildableRect() { XCTAssertEqual(SiteRules.buildableRect(plotWidth: 20, plotDepth: 30, boundaryDistance: 3), CGRect(x: 3, y: 3, width: 14, height: 24)) }
func testBuildableRectNullWhenTooSmall() { XCTAssertTrue(SiteRules.buildableRect(plotWidth: 5, plotDepth: 30, boundaryDistance: 3).isNull) }
func testFootprint() { XCTAssertEqual(SiteRules.footprint(livingArea: 140, storeys: 2), 84, accuracy: 0.001)
                       XCTAssertEqual(SiteRules.footprint(livingArea: 140, storeys: 1), 168, accuracy: 0.001)
                       XCTAssertEqual(SiteRules.footprint(livingArea: 140, storeys: 0), 168, accuracy: 0.001) }
func testHouseSizeSquare() { XCTAssertEqual(SiteRules.houseSize(area: 84, proportion: 0.5), CGSize(width: 9.0, height: 9.5)) }
func testHouseSizeWideIsWiderThanDeep() { let s = SiteRules.houseSize(area: 84, proportion: 1); XCTAssertGreaterThan(s.width, s.height) }
func testHouseSizeNeverBelowMinimumOrNaN() { let s = SiteRules.houseSize(area: 0, proportion: 0.5); XCTAssertEqual(s, CGSize(width: 4, height: 4)) }
func testClampHouseMovesInsidePlot() { XCTAssertEqual(SiteRules.clampHouse(CGRect(x: 15, y: -2, width: 10, height: 8), plotWidth: 20, plotDepth: 30), CGRect(x: 10, y: 0, width: 10, height: 8)) }
func testClampHouseLargerThanPlotStaysAtOrigin() { XCTAssertEqual(SiteRules.clampHouse(CGRect(x: 3, y: 3, width: 25, height: 8), plotWidth: 20, plotDepth: 30).origin, .zero) }
// input(): plot 20×30, house (5,5,10,8), storeys 1, street .bottom, driveway 4/3, sealed 0, Standardregeln, rulesConfirmed true
func testCheckAllOk() { XCTAssertTrue(SiteRules.check(input()).allSatisfy { $0.state == .ok }) }
func testCheckBoundaryViolation() { var i = input(); i.house.origin.x = 1; XCTAssertTrue(isViolated(.boundaryDistance, i)); XCTAssertEqual(state(.builtShare, i), .ok) }
func testCheckBuiltShare() { var i = input(); i.house = CGRect(x: 2, y: 5, width: 16, height: 16); XCTAssertTrue(isViolated(.builtShare, i)) }  // 256 > 240
func testCheckSealedShare() { var i = input(); i.sealedOutdoorArea = 300; XCTAssertTrue(isViolated(.sealedShare, i)) }  // 380 > 360
func testCheckStoreysAndDriveway() { var i = input(); i.storeyCount = 3; i.drivewayWidth = 6; XCTAssertTrue(isViolated(.storeys, i)); XCTAssertTrue(isViolated(.drivewayWidth, i)) }
func testCheckUnknownWhenRulesNotConfirmed() { var i = input(); i.rulesConfirmed = false; i.house.origin.x = 1
    XCTAssertEqual(state(.boundaryDistance, i), .unknown); XCTAssertEqual(state(.insidePlot, i), .ok) }
func testCheckOutsidePlot() { var i = input(); i.house.origin.x = 15; XCTAssertTrue(isViolated(.insidePlot, i)) }
func testCheckZeroPlot() { var i = input(); i.plotWidth = 0; XCTAssertTrue(isViolated(.insidePlot, i)); XCTAssertEqual(state(.builtShare, i), .unknown) }
func testStatusRulesOpenUntilConfirmed() { var i = input(); i.rulesConfirmed = false
    if case .open = SiteRules.status(of: .rules, input: i, roomCount: 3, groundFloorRoomArea: 60, budget: 1) {} else { XCTFail() } }
func testStatusRoomsOpenWithoutRooms() { if case .open = SiteRules.status(of: .rooms, input: input(), roomCount: 0, groundFloorRoomArea: 0, budget: 1) {} else { XCTFail() } }
func testStatusRoomsProblemWhenTooBig() { if case .problem = SiteRules.status(of: .rooms, input: input(), roomCount: 5, groundFloorRoomArea: 95, budget: 1) {} else { XCTFail() } }  // Haus 80 m²
func testStatusPlacementProblem() { var i = input(); i.house.origin.x = 1
    if case .problem = SiteRules.status(of: .placement, input: i, roomCount: 1, groundFloorRoomArea: 1, budget: 1) {} else { XCTFail() } }
func testStarterRooms() { for (area, storeys) in [(90.0, 1), (140.0, 2), (200.0, 2)] {
    let rooms = SiteRules.starterRooms(livingArea: area, storeys: storeys); let sum = rooms.reduce(0) { $0 + $1.area }
    XCTAssertFalse(rooms.isEmpty); XCTAssertEqual(Set(rooms.map(\.name)).count, rooms.count)
    XCTAssertLessThanOrEqual(sum, area + 0.01); XCTAssertGreaterThanOrEqual(sum, area * 0.85)
    XCTAssertLessThanOrEqual(rooms.filter { $0.storey == 0 }.reduce(0) { $0 + $1.area }, SiteRules.footprint(livingArea: area, storeys: storeys) + 0.01)
    if storeys == 1 { XCTAssertTrue(rooms.allSatisfy { $0.storey == 0 }) } } }
func testBriefLinesMentionStreetAndStoreys() { let t = SiteRules.briefLines(input(), northDegrees: 0).joined(separator: " ")
    XCTAssertTrue(t.contains("Straße")); XCTAssertTrue(t.contains("Süden")); XCTAssertTrue(t.contains("Einfahrt")) }
```

- [ ] **Step 2:** Testlauf → Kompilierfehler „cannot find 'SiteRules'“.
- [ ] **Step 3:** Modellfelder, `SiteRules.swift`, `briefText` implementieren.
- [ ] **Step 4:** Testlauf → `** TEST SUCCEEDED **` (inkl. aller vorhandenen Tests).
- [ ] **Step 5:** Commit „Bauregeln, Hausgröße und Schritt-Status als Logik“.

---

### Task 2: Zeichnung und die sechs Schritt-Views

**Files:**
- Create: `HausPlaner/Views/Guide/SiteSketch.swift`, `PlotStepView.swift`, `RulesStepView.swift`, `PlacementStepView.swift`, `SizeStepView.swift`, `RoomsStepView.swift`, `BudgetStepView.swift` (alle unter `Views/Guide/`)
- Modify: `HausPlaner/Views/ProgramRoomEditor.swift` (Texte, „Erweitert“)

**Interfaces:**
- Consumes: alles aus Task 1.
- Produces:

```swift
struct SiteSketch: View {            // Canvas: Grundstück, Straße (grauer Streifen außen + Wort „Straße“), Nordpfeil,
    @Bindable var project: Project   // optional schraffierter Grenzabstand, Haus, Einfahrt; passt sich per aspectRatio ein
    var showHouse = true
    var showSetback = false
    var interaction: Interaction = .none
    enum Interaction { case none, pickStreetSide, moveHouseAndDriveway }
}
struct PlotStepView: View { @Bindable var project: Project }
struct RulesStepView: View { @Bindable var project: Project }
struct PlacementStepView: View { @Bindable var project: Project }
struct SizeStepView: View { @Bindable var project: Project }
struct RoomsStepView: View { @Bindable var project: Project }
struct BudgetStepView: View { @Bindable var project: Project }
struct RuleFindingsList: View { let findings: [RuleFinding] }   // ✓ grün / ! orange mit Text / nichts bei unknown
```

Jeder Schritt-View ist ein `ScrollView`/`Form`-Inhalt **ohne** eigene Navigation und ohne Weiter-Knopf (den liefert der Rahmen in Task 3). Aufbau jeweils: große Frage als Überschrift, ein Satz Erklärung, Zeichnung, Eingaben.

Inhalte (Texte verbindlich):

- **PlotStepView** – „Wie groß ist euer Grundstück?“ Felder „Breite (m)“ / „Tiefe (m)“ (vorhandenes `LabeledNumberField`). „Wo ist Norden?“ Stepper wie bisher (15°-Schritte) mit Text aus `PromptBuilder.northDescription`. „An welcher Seite liegt die Straße?“ → `SiteSketch(interaction: .pickStreetSide)`, darunter als Alternative ein `Picker` mit vier Seiten („oben/rechts/unten/links in der Zeichnung“). Aufklappbar „Lageplan als Bild unterlegen“ mit den bisherigen Bedienelementen aus `PlotView` (Fotos, Dateien, Bildbreite, Verschiebung, Deckkraft, Entfernen).
- **RulesStepView** – „Was ist auf dem Grundstück erlaubt?“ Erklärung: „Das steht im Bebauungsplan eurer Gemeinde. Wenn ihr es noch nicht wisst, lasst die Standardwerte stehen.“ Zeilen mit je einer Hilfezeile: „Abstand zur Grundstücksgrenze (m)“, „Bebaubar höchstens (%)“, „Versiegelt höchstens (%) – Haus, Terrasse, Einfahrt zusammen“, „Vollgeschosse höchstens“ (Stepper 1–3), „Einfahrt höchstens (m)“, Schalter „Flachdach vorgeschrieben“. Prozent-Felder zeigen 40 für 0,4. `onAppear` setzt `rulesConfirmed = true`.
- **PlacementStepView** – „Wo soll das Haus stehen?“ Erklärung: „Schiebt das Haus mit dem Finger. Der schraffierte Rand muss frei bleiben. Die Einfahrt verschiebt ihr an der Straße.“ `SiteSketch(showSetback: true, interaction: .moveHouseAndDriveway)`: Ziehen des Hauses → `clampHouse`; Haus rot umrandet bei Verstoß; Ziehen der Einfahrt entlang der Straßenkante innerhalb `drivewayRange`. Darunter `RuleFindingsList` für `.insidePlot`, `.boundaryDistance`, `.drivewayWidth`. Aufklappbar „Genau eingeben“: „Abstand von links (m)“, „Abstand von oben (m)“, „Einfahrt: Mitte (m)“, „Einfahrt: Breite (m)“.
- **SizeStepView** – „Wie groß soll das Haus werden?“ Feld „Wohnfläche (m²)“, `Picker` „Geschosse“ (1/2, segmented; bei 2 Hinweis „Das Obergeschoss wird noch nicht automatisch geplant.“), Slider „eher tief ↔ eher breit“ auf `houseProportion`. Jede Änderung setzt `envelopeWidth/Depth` aus `houseSize(area: footprint(...), proportion:)` und wendet `clampHouse` an. Zeile „Grundfläche: 9 × 9,5 m = 85,5 m²“. `SiteSketch` ohne Interaktion. `RuleFindingsList` für `.builtShare`, `.sealedShare`, `.storeys`; bei `builtShare == .ok` zusätzlich „Bebaut X von Y m² erlaubt“. Aufklappbar „Genau eingeben“: Breite/Tiefe direkt.
- **RoomsStepView** – „Welche Räume braucht ihr?“ Wenn keine Räume: Knopf „Vorschlag übernehmen“ (legt `ProgramRoom`s aus `starterRooms` an, IDs über `PlanMapping.makeRoomID`). Mit Räumen: derselbe Knopf als „Vorschlag neu laden“ mit Bestätigung „Ersetzt eure Raumliste.“ Liste: Symbol, Name, „12 m² · Muss rein|Wäre schön“, „OG“-Marke, Tipp öffnet `ProgramRoomEditor`; Wischen löscht (`deleteProgramRoom`); „Raum hinzufügen“ (Namensabfrage wie bisher). Fußzeile „Räume im Erdgeschoss zusammen X von Y m²“ (rot + Text „Das passt nicht ins Haus – Räume verkleinern oder das Haus vergrößern.“ wenn darüber). Abschnitt „Was soll nebeneinander liegen?“ mit den bisherigen Beziehungs-Zeilen (Text „A ↔ B · nebeneinander|offen ineinander · Muss|Wäre schön“) und `ProgramRelationEditor`. Abschnitt „Was ist euch sonst wichtig?“: `TextEditor` auf `project.wishes`, Beispielzeile „Zum Beispiel: Terrasse nach Süden, Schlafzimmer ruhig, Küche mit Blick zur Straße.“
- **BudgetStepView** – „Wie viel darf alles zusammen kosten?“ Ein Feld „Budget (€)“, Satz „Haus, Außenanlagen und Nebenkosten. Die Aufteilung könnt ihr später genauer einstellen.“
- **ProgramRoomEditor** – Abschnitt „Raum“: Name, Typ („Art“), Schalter „Muss rein“ (Hilfe: „Aus: wäre schön, darf bei Platzmangel wegfallen“). „Größe (m²)“. Geschoss „Erdgeschoss/Obergeschoss“. `DisclosureGroup("Erweitert")`: „Erlaubte Abweichung (%)“, „Mindestbreite (m)“. `ProgramRelationEditor`: „Art“ → „nebeneinander“/„offen ineinander“, „Pflicht“ → „Muss so sein“.

Alle interaktiven Zeichnungs-Elemente bekommen `accessibilityLabel`; die Felder unter „Genau eingeben“ sind der VoiceOver-Weg.

- [ ] **Step 1:** `SiteSketch` + sechs Views + Editor-Texte schreiben. Je View eine `#Preview` mit In-Memory-`ModelContainer`.
- [ ] **Step 2:** `xcodegen generate`, Testlauf → `** TEST SUCCEEDED **` (kompiliert, nichts gebrochen).
- [ ] **Step 3:** Commit „Schritt-Ansichten und Grundstückszeichnung“.

---

### Task 3: Rahmen, „Mein Haus“, „Erweitert“, App-Start

**Files:**
- Create: `HausPlaner/Views/Guide/GuideView.swift`, `HausPlaner/Views/HomeView.swift`, `HausPlaner/Views/AdvancedView.swift`, `HausPlaner/Views/RootView.swift`
- Modify: `HausPlaner/App/HausPlanerApp.swift`
- Delete: `HausPlaner/Views/ProjectListView.swift`, `ProjectView.swift`, `BriefView.swift`, `PlotView.swift` (deren `LabeledNumberField` nach `Views/Guide/SiteSketch.swift` oder eigene Datei umziehen), `ProgramView.swift`
- Modify: `HausPlaner/Views/BudgetView.swift` (Titel „Kosten im Detail“)

**Interfaces:**
- Consumes: Schritt-Views (Task 2), `SiteRules.status`, `Project.needsGuide`, `currentFloorPlans`.
- Produces:

```swift
struct RootView: View            // @Query Projekte; keins → anlegen (Name „Mein Haus“, ohne leere Variante); zeigt HomeView(project: zuletzt angelegtes)
struct GuideView: View { @Bindable var project: Project; var onFinish: (_ startProposals: Bool) -> Void }
struct StepSheet: View { let step: GuideStep; @Bindable var project: Project }   // einzelner Schritt mit „Fertig“
struct HomeView: View { @Bindable var project: Project }
struct AdvancedView: View { @Bindable var project: Project }
@ViewBuilder func stepView(_ step: GuideStep, project: Project) -> some View
```

Verhalten:

- **RootView/HomeView:** `HomeView` zeigt bei `project.needsGuide` `GuideView` als `fullScreenCover`. Vor Schritt 1 eine Begrüßungsseite: Titel „Willkommen“, Text „Wir planen jetzt Schritt für Schritt euer Haus. Das dauert etwa 5 Minuten, und alles lässt sich später ändern.“, Knopf „Los geht's“.
- **GuideView:** `ProgressView(value:)` + „Schritt n von 6 · Titel“; unten „Zurück“ (ab Schritt 2) und „Weiter“ (prominent); letzter Schritt: „Grundriss-Vorschläge erstellen“ → `guideFinished = true`, `onFinish(true)`. Oben rechts „Später“ → `guideFinished = true`, `onFinish(false)`.
- **HomeView** (Titel „Mein Haus“, `List`): oben `SiteSketch` (ohne Interaktion, Höhe ≤ 220). Großer Knopf „Grundriss-Vorschläge erstellen“ → `IdeasView(project:, startWith: project.wishes)`; gibt es schon Ideen, zusätzlich Zeile „Bisherige Vorschläge ansehen“ → `IdeasView(startWith: nil)`. Der Knopf ist nie deaktiviert: ohne Räume öffnet er `StepSheet(.rooms)` mit Hinweis-Unterzeile „Zuerst Räume anlegen“; ohne Server (`AIServerConfig.current == nil`) Unterzeile „Der KI-Server ist nicht eingerichtet“ und Tipp zeigt diesen Text als Alert; bei `PlanMapping.programProblems` Alert mit den Problemen. Abschnitt „Eure Angaben“: je `GuideStep` eine Zeile mit Symbol (✓ grün `checkmark.circle.fill` / ! orange `exclamationmark.triangle.fill` / ○ grau `circle`), Titel, Statustext; Tipp → `StepSheet`. Abschnitt „Meine Grundrisse“: `currentFloorPlans` mit Name, „142 m² · 8 Räume“, Kosten in Ampelfarbe, Stern; Tipp → `VariantEditorView`; Wischen: Löschen, Duplizieren; Zeile „Eigenen Grundriss zeichnen“ (legt leere Variante „Eigener Grundriss“ an und öffnet sie). Abschnitt mit „Kosten im Detail“ → `BudgetView`, „Erweitert“ → `AdvancedView`, „Einführung nochmal ansehen“ → `GuideView`. Fußzeile Versionslabel wie bisher.
- **AdvancedView** (Titel „Erweitert“): „Schnelle Vorschläge ohne KI“ → `CandidatesView`; „Beispiel-Raumliste vom Server laden“ (bisheriges `loadTemplate` mit Bestätigung); „Notizen für die KI“ (nur wenn `roomProgram` oder `decisions` nicht leer: zwei `TextEditor`); Schalter „KI-Verbrauch anzeigen“ (`@AppStorage("showAIUsage")`, Standard aus); „Andere Projekte“ (nur bei > 1 Projekt: Liste zum Ansehen/Löschen); Name des Hauses.
- Rücksprung nach „Diesen Grundriss nehmen“: `onAdopted` schließt die Vorschlags-Ansicht bis „Mein Haus“ (Mechanik `returnToProject` aus `ProgramView` nach `HomeView` übernehmen).

- [ ] **Step 1:** Dateien anlegen/umbauen/löschen wie oben.
- [ ] **Step 2:** `xcodegen generate`, Testlauf → `** TEST SUCCEEDED **`.
- [ ] **Step 3:** Commit „Geführter Ablauf und Startseite Mein Haus“.

---

### Task 4: Sprache in Vorschlägen, Prüfbericht und Editor

**Files:**
- Modify: `IdeasView.swift`, `IdeaCard.swift`, `RefineView.swift`, `CandidatesView.swift`, `ReportView.swift`, `VariantEditorView.swift`, `AIExchangeView.swift`, `Inspectors.swift`, `PlanMapping.swift` (Meldungstexte), `IdeasModel.swift` (Texte)
- Test: `HausPlanerTests/PlanTests.swift` bzw. wo `ReportSummary`/`programProblems`-Texte geprüft werden – Erwartungen anpassen; neue Tests unten.

**Interfaces — Produces:**

```swift
extension ReportSummary {
    var headline: String   // failed > 0: „1 Punkt passt nicht“ / „n Punkte passen nicht“; sonst warnings > 0: „Passt, mit n Hinweis(en)“; sonst „Alles in Ordnung“
}
// bannerText: failed > 0 → „n Punkt(e) passen nicht“, sonst „Geprüft: passt. (Nicht alles wird schon geprüft.)“
// title(_:) → „Passt nicht“, „Hinweise“, „Noch nicht geprüft“, „In Ordnung“
```

Textänderungen (verbindlich, sonst Wörterbuch der Spec):

- **IdeasView:** Titel „Vorschläge“; Laden „Vorschläge werden entworfen …“; leer „Noch keine Vorschläge“ / „Lasst euch Grundrisse vorschlagen.“ / Knopf „Vorschläge erstellen“; Toolbar „Neue Vorschläge“; „Frühere Vorschläge (n)“. `usage`-Zeile nur bei `@AppStorage("showAIUsage")`.
- **IdeaCard:** Kennzahlen-Block ersetzen durch eine Zeile „Wohnfläche im Erdgeschoss: X m²“; Prüf-Link zeigt `headline` + „Details“; Knöpfe „Anpassen“ und „Diesen Grundriss nehmen“; Fehlertext „Dieser Vorschlag ließ sich nicht bauen.“ Übernommene Variante heißt `idea.title` (ohne „Idee:“ und Uhrzeit; bei Namensgleichheit „ (2)“ anhängen). Hinweis: „Gespeichert“ / „„Name“ steht jetzt unter Meine Grundrisse.“ / Knopf „Zu Mein Haus“.
- **RefineView:** Titel „Anpassen“; Hilfe „Tippt auf Räume, die so bleiben sollen. Dann schreibt, was sich ändern soll.“; Feld „Was soll anders werden? z. B. Küche nach Osten“; Knopf „Neu berechnen“; „Das wurde geändert: …“; „Schritte“ → „Bisherige Änderungen“; `usage` wie oben.
- **CandidatesView:** Titel „Schnelle Vorschläge“; „Grundriss wird berechnet …“; „Vorschlag n von m“; Kennzahlen wie IdeaCard; „Nicht lösbar“ → „Dafür gibt es keinen Grundriss“ / Knopf „Räume anpassen“; Variantenname „Schneller Vorschlag n“.
- **ReportView:** Titel „Prüfung“; Kopfzeile `headline`; Gruppentitel wie oben.
- **PlanMapping.programProblems:** „Die Gebäudehülle braucht …“ → „Das Haus braucht eine Breite und Tiefe größer als 0.“; „Zielfläche“ → „Größe“.
- **VariantEditorView:** Toolbar oben nur Geschoss-Picker („Erdgeschoss“/„Obergeschoss“ → kurz „EG“/„OG“ bleibt) und Stern. Neue untere Leiste über `CostBar` mit vier beschrifteten Knöpfen (Symbol über Text, `.labelStyle` vertikal): „Prüfen“, „Hinzufügen“ (bisheriges Menü), „Möbel“ (an/aus), „Mehr“ (Menü: „Türen & Fenster neu setzen“, „Mit KI ändern“ → `AIExchangeView`, „Umbenennen“). Umschalter „Räume | Türen & Fenster“; darunter Hilfezeile: Räume → „Antippen zum Ändern, ziehen zum Verschieben.“; Türen & Fenster → „Wand antippen für eine neue Tür oder ein neues Fenster.“ `CostBar`: „Raumfläche“ → „Wohnfläche“, „Versiegelt“ → „Befestigte Fläche“. Prüf-Fehlertext: „Dieser Grundriss ist selbst gezeichnet und kann noch nicht geprüft werden.“
- **AIExchangeView:** Titel „Mit KI ändern“; Abschnitt 1 „Was soll die KI tun?“; Abschnitt 2 „Erstellen“; Kopieren/Einfügen-Abschnitte in eine `DisclosureGroup("Mit eigener KI (Kopieren/Einfügen)")`; „Als neue Variante speichern“ → „Als neuen Grundriss speichern“.
- **Inspectors:** „Position x/y“ in `DisclosureGroup("Genau eingeben")`.

- [ ] **Step 1: Failing tests** (in `PlanTests.swift` oder neuer `WordingTests.swift`):

```swift
func testHeadline() {  // report(pass:fail:warn:) baut PlanReport mit entsprechenden Ergebnissen
    XCTAssertEqual(ReportSummary(report(pass: 3, fail: 0, warn: 0)).headline, "Alles in Ordnung")
    XCTAssertEqual(ReportSummary(report(pass: 3, fail: 1, warn: 0)).headline, "1 Punkt passt nicht")
    XCTAssertEqual(ReportSummary(report(pass: 3, fail: 2, warn: 1)).headline, "2 Punkte passen nicht")
    XCTAssertEqual(ReportSummary(report(pass: 3, fail: 0, warn: 1)).headline, "Passt, mit 1 Hinweis") }
func testBannerNeverHidesFailure() { XCTAssertEqual(ReportSummary.bannerText(report(pass: 9, fail: 1, warn: 0)), "1 Punkt passt nicht") }
func testProgramProblemsUseEverydayWords() { let p = Project(name: "x"); p.envelopeWidth = 0
    let text = PlanMapping.programProblems(for: p).joined(); XCTAssertFalse(text.contains("hülle")); XCTAssertTrue(text.contains("Haus")) }
```

- [ ] **Step 2:** Testlauf → neue Tests schlagen fehl.
- [ ] **Step 3:** Texte und Editor-Leiste umsetzen; bestehende Test-Erwartungen an neue Texte anpassen.
- [ ] **Step 4:** Testlauf → `** TEST SUCCEEDED **`.
- [ ] **Step 5:** Wörterbuch-Probe: `grep -rnE '"[^"]*(Hülle|Kandidat|Engine|Raumprogramm|Variante|Projektbrief|Zielfläche|Toleranz)[^"]*"' HausPlaner/Views` → Treffer nur in `AdvancedView.swift` oder keine.
- [ ] **Step 6:** Commit „Alltagssprache in Vorschlägen, Prüfung und Editor“.

---

### Task 5: Prüfung im Simulator

- [ ] **Step 1:** App im Simulator „iPhone 17 Pro“ frisch installieren (vorher App löschen): Begrüßung → sechs Schritte → „Mein Haus“. Screenshots je Schritt, hell.
- [ ] **Step 2:** Haus an den Rand ziehen → Warnung erscheint, „Weiter“ geht trotzdem; auf „Mein Haus“ steht „!“ mit Text.
- [ ] **Step 3:** Dunkelmodus und größte Schriftstufe: „Mein Haus“ und Schritt 3 ohne abgeschnittene Texte.
- [ ] **Step 4:** Bestand: App mit vorhandenen Daten (ohne Löschen aktualisiert) startet direkt auf „Mein Haus“ mit allen Grundrissen.
- [ ] **Step 5:** `MARKETING_VERSION` in `project.yml` auf `0.6.0`, `CURRENT_PROJECT_VERSION` auf `7`; Commit „Version 0.6.0“.
