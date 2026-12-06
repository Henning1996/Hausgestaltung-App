# Echte Grundriss-Optik – Implementierungsplan Phase 2a

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Grundrisse sehen in der App aus wie ein Architektenplan – Wände mit Dicke, Türen mit Aufschlag, Fenster, Möbelsymbole (ausblendbar) – in Kandidaten-Vorschau und Editor; Türen und Fenster werden automatisch sinnvoll gesetzt und lassen sich danach verschieben, ändern, löschen und ergänzen.

**Architecture:** Alles in der App, als reine Swift-Logik ohne Server: Wände werden bei jedem Zeichnen aus den Raumrechtecken abgeleitet (nicht gespeichert). Türen und Fenster plant ein `OpeningPlanner` aus Räumen, Beziehungen und Nordrichtung; das Ergebnis wird als SwiftData-Modell `Opening` je Variante gespeichert, weil der Nutzer es bearbeiten kann. Möbel sind reine Darstellung (aus Raumtyp und Rechteck berechnet, nicht gespeichert). Ein gemeinsamer Renderer zeichnet aus einem `PlanDrawing` (Meter) in einen SwiftUI-`GraphicsContext`; Vorschau und Editor nutzen ihn.

**Tech Stack:** SwiftUI (`Canvas`, `GraphicsContext`), SwiftData, XCTest, XcodeGen (`xcodegen generate` nach neuen Dateien).

**Spec:** Entscheidungen des Nutzers vom 2026-12-06 (Chat): „Möbel auf jeden Fall, aber mit Option, diese auszublenden“; „Fenster sollen gesetzt werden, wo es sinnvoll ist. Ich möchte die später auch verändern können.“; Vorbild: Architektur-Grundriss mit Wänden, Türbögen, Fenstern, Möbeln. Konzept: `docs/konzept/ki-hausplaner-konzept.md`. Vorgänger: `docs/superpowers/plans/2026-12-06-app-planungs-engine.md`.

## Global Constraints

- Maße in der App in Metern (`Double`); Lagekoordinaten wie im Editor: Ursprung oben links auf dem Grundstück, x nach rechts, y nach unten.
- Wanddicken (nur Darstellung, Wandachse = Raumkante): Außenwand `0.30`, Innenwand `0.115`.
- Nachbarschaft: Zwei Raumkanten gelten als gemeinsam, wenn sie höchstens `0.15` m auseinanderliegen und sich mindestens `0.05` m überlappen (Editor rastet auf 0,1 m).
- Türbreiten (Rohbaumaß): Normaltür `0.885`, WC/Abstellraum/Technik `0.76`, Haustür `1.01`. Eine Tür braucht eine gemeinsame Wand von mindestens Türbreite + `0.30`.
- Offene Verbindung (`open_connection`): Durchgang ohne Türblatt, Breite `min(gemeinsame Länge − 0.40, 2.50)`, nur wenn ≥ `1.00`.
- Fenster: Gesamtbreite je Raum Ziel `max(0.8, Fläche × 0.10)` m (≈ 1/8 Glasfläche bei 1,25 m Höhe), einzelnes Fenster max. `2.0` m, Abstand zu Wandenden ≥ `0.30`; Bad/WC/Hauswirtschaft je ein Fenster `0.6`; Abstellraum, Technik: keine Fenster; Flur/Diele: ein Fenster `0.8`, falls Außenwand frei bleibt.
- Himmelsrichtung einer Außenwand: Normalenvektor nach außen, gedreht um `Project.northDegrees` (Norden zeigt bei 0° nach oben = −y; positive Grad im Uhrzeigersinn, wie `PromptBuilder.northDescription`).
- Bevorzugte Fensterrichtung: Wohnen/Essen/Küche/Kind Süd > West > Ost > Nord; Schlafen Ost > Nord > West > Süd; Büro Nord > Ost > West > Süd; Sonstige: längste Außenwand.
- SwiftData: nur additive Änderungen mit Defaults; bestehende Varianten laufen weiter.
- Möbel-Schalter: `@AppStorage("showFurniture")`, Default `true`, gilt in Editor und Vorschau.
- Texte auf Deutsch. App-Version: `MARKETING_VERSION 0.4.0`, `CURRENT_PROJECT_VERSION 5`.
- Server bleibt unverändert; Prüfen per Server ignoriert Türen/Fenster (spätere Phase).

## Review Focus

1. **Handgezeichnete Räume mit kleinen Lücken/Überlappungen** (z. B. 0,1 m Spalt): keine doppelten Außenwände zwischen ihnen, Tür trotzdem möglich (Toleranz 0,15 m). → Test in Task 1.
2. **Innenliegender Raum ohne Außenwand** (z. B. WC mitten im Haus): kein Fenster, kein Absturz, Hinweis „ohne Fenster“. → Test in Task 2.
3. **Raum, der über keine Tür erreichbar ist** (keine gemeinsame Wand ≥ Türbreite mit einem erreichbaren Raum): Planer liefert ihn in `unreachable`, Editor zeigt Hinweis. → Test in Task 2.
4. **Räume verschoben, nachdem Türen/Fenster gesetzt wurden**: Öffnungen, die nicht mehr auf einer Wand liegen, werden nicht gezeichnet, gezählt und per „Neu setzen“ behoben; nichts stürzt ab. → Test in Task 4.
5. **Sehr kleiner Raum** (z. B. 1 × 1,5 m Abstellraum): Möbel, die nicht passen, entfallen; keine Möbel ragen aus dem Raum oder in Türaufschläge. → Test in Task 3.

---

## Dateistruktur

```
HausPlaner/Logic/Architecture/PlanGeometry.swift    PlanRoom, WallSegment, WallBuilder (Wände aus Räumen)
HausPlaner/Logic/Architecture/OpeningPlanner.swift  OpeningSpec, Compass, OpeningPlanner (Türen, Fenster, Erreichbarkeit)
HausPlaner/Logic/Architecture/Furniture.swift       FurnitureSymbol, FurnitureItem, FurnitureLayout
HausPlaner/Logic/Architecture/PlanDrawing.swift     PlanDrawing (alles, was gezeichnet wird) + Bau aus Variante bzw. PlanLayout
HausPlaner/Views/ArchitecturalRenderer.swift        Zeichnen von PlanDrawing in GraphicsContext (Wände, Öffnungen, Möbel, Beschriftung)
HausPlaner/Views/OpeningInspector.swift             Sheet: Öffnung bearbeiten
HausPlaner/Models/Models.swift                      + Opening; Variant.openings, Variant.openingsGenerated
HausPlaner/Logic/PlanMapping.swift                  makeVariant setzt Öffnungen
HausPlaner/Views/LayoutPreview.swift                nutzt Renderer
HausPlaner/Views/FloorPlanCanvas.swift              Architektur-Ebene, Öffnungs-Modus
HausPlaner/Views/VariantEditorView.swift            Modus Räume/Öffnungen, Möbel-Schalter, „Neu setzen“, Hinweise
HausPlaner/App/HausPlanerApp.swift                  + Opening im Container
HausPlanerTests/ArchitectureTests.swift             Tests Tasks 1–4
```

---

### Task 1: Wände aus Räumen

**Files:**
- Create: `HausPlaner/Logic/Architecture/PlanGeometry.swift`
- Test: `HausPlanerTests/ArchitectureTests.swift`

**Interfaces:**
- Produces:
  - `struct PlanRoom: Equatable { var key: String; var name: String; var type: RoomType; var rect: CGRect /* Meter */ }` – `key` ist `programID` oder eine je Aufruf eindeutige Ersatz-ID (`"room-<index>"`).
  - `enum WallKind { case exterior, interior }`
  - `enum Axis { case horizontal, vertical }`
  - `struct WallSegment: Equatable { var start: CGPoint; var end: CGPoint; var kind: WallKind; var roomKeys: [String] /* 1 bei außen, 2 bei innen, sortiert */ ; var axis: Axis; var length: CGFloat; var outwardNormal: CGVector? /* nur außen, Einheitsvektor */ }`
  - `enum WallBuilder { static let tolerance: CGFloat = 0.15; static func walls(rooms: [PlanRoom]) -> [WallSegment]; static func sharedSegments(_ a: PlanRoom, _ b: PlanRoom) -> [WallSegment] }`

Approach: Für jede der vier Kanten jedes Raums die Teilstücke bestimmen, die mit Kanten anderer Räume zusammenfallen (Toleranz); diese werden einmal als `interior` (Achse = Mittel der beiden Kanten) ausgegeben, der Rest der Kante als `exterior` mit Außennormale. Teilstücke < 0,05 m verwerfen.

- [ ] **Step 1: Tests schreiben**
  - `testSingleRoomHasFourExteriorWalls`: Raum 4 × 3 → 4 Segmente, alle `exterior`, Längensumme 14, Normale der oberen Kante `(0,-1)`.
  - `testTwoAdjacentRoomsShareOneInteriorWall`: A (0,0,4,3), B (4,0,3,3) → genau 1 `interior` mit Länge 3 und `roomKeys == ["a","b"]`; `exterior`-Längensumme `20` (Umfang 14 + 12 minus 2 × 3).
  - `testPartialOverlapSplitsEdge`: A (0,0,6,3), B (2,3,2,2) → `interior` Länge 2 auf y = 3; A-Unterkante zerfällt in 2 + 2 außen.
  - `testSmallGapStillCountsAsShared` (Review Focus 1): A (0,0,4,3), B (4.1,0,3,3) → 1 `interior` Länge 3, keine Außenwand zwischen A und B.
  - `testGapTooLargeIsExterior`: B bei x = 4.3 → kein `interior`.
- [ ] **Step 2: FAIL prüfen** – `xcodegen generate`, dann Testkommando (siehe unten) → Compile-Fehler `PlanRoom` fehlt.
- [ ] **Step 3: Implementieren** (`PlanGeometry.swift`).
- [ ] **Step 4: PASS prüfen** – gesamte Suite grün.
- [ ] **Step 5: Commit** – `"App: Wände aus Raumrechtecken ableiten"`

Testkommando (alle Tasks): `xcodebuild test -scheme HausPlaner -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath <ddsim>`

---

### Task 2: Türen, Fenster, Erreichbarkeit planen

**Files:**
- Create: `HausPlaner/Logic/Architecture/OpeningPlanner.swift`
- Test: `HausPlanerTests/ArchitectureTests.swift`

**Interfaces:**
- Consumes: `PlanRoom`, `WallSegment`, `WallBuilder` (Task 1); `RoomType`.
- Produces:
  - `enum OpeningKind: String, CaseIterable { case door, passage, entrance, window }` mit `label` („Tür“, „Durchgang“, „Haustür“, „Fenster“).
  - `struct OpeningSpec: Equatable { var kind: OpeningKind; var center: CGPoint /* auf Wandachse */; var axis: Axis; var width: CGFloat; var swingSign: Int /* +1: Aufschlag in +y bzw. +x */; var hingeAtStart: Bool /* Band an kleinerer Koordinate */ }`
  - `enum Compass: String { case north, east, south, west }`, `static func Compass.facing(_ normal: CGVector, northDegrees: Double) -> Compass`
  - `struct RoomLink { var a: String; var b: String; var open: Bool /* open_connection */ }`
  - `struct OpeningPlan { var openings: [OpeningSpec]; var unreachable: [String] /* Raum-Keys */; var withoutWindow: [String] /* Raum-Keys mit Fensterbedarf, aber ohne Außenwand */ }`
  - `enum OpeningPlanner { static func plan(rooms: [PlanRoom], links: [RoomLink], northDegrees: Double) -> OpeningPlan }`
  - `static func doorWidth(for type: RoomType) -> CGFloat` (Werte aus Global Constraints).

Algorithmus (der Test legt ihn nicht fest):
1. Wände bauen. Eingangsraum = erster Raum vom Typ `hallway` mit Außenwand, sonst `living`, sonst der erste Raum. Haustür (`entrance`, 1,01) auf seiner längsten Außenwand, 0,30 vom Wandende mit kleinerer Koordinate entfernt bzw. zentriert, wenn die Wand < 2 m ist.
2. Für jedes `links`-Paar mit gemeinsamer Wand: `open` → `passage` (Breite laut Constraints, zentriert); sonst `door`.
3. Erreichbarkeit: BFS ab Eingangsraum über bisherige Türen/Durchgänge. Solange unerreichte Räume existieren: wähle das Paar (erreichbar, unerreichbar) mit gemeinsamer Wand ≥ Türbreite + 0,30, bevorzugt erreichbarer Raum vom Typ `hallway` > `living`/`dining` > `kitchen` > andere; nie über `bath`/`wc`/`storage`/`technical` hindurch (diese sind nur Endräume); setze `door`. Kein Paar mehr → Rest in `unreachable`.
4. Türlage: auf der gemeinsamen Wand 0,15 + halbe Breite vom Wandende mit kleinerer Koordinate (Wand ≥ Breite + 0,30); Aufschlag in den Raum, der nicht `hallway` ist (bei zwei Nicht-Fluren in den kleineren); Band an der wandendnäheren Seite.
5. Fenster je Raum nach Global Constraints: Außenwände nach Richtungspräferenz sortiert, freie Abschnitte (ohne Türen, 0,30 Abstand zu Wandenden und zu Türen) füllen, bis Zielbreite erreicht; Fenster mittig im freien Abschnitt. Räume mit Fensterbedarf ohne passende Außenwand → `withoutWindow`.

- [ ] **Step 1: Tests schreiben**
  - `testCompassFacing`: Normale `(0,-1)` bei 0° → `.north`; bei 90° → `.west`; `(1,0)` bei 0° → `.east`; `(0,1)` bei 180° → `.north`.
  - `testEntranceDoorOnHallwayExteriorWall`: Diele + Wohnen nebeneinander → genau 1 `entrance`, liegt auf einer Außenwand der Diele, Breite 1.01.
  - `testOpenConnectionBecomesPassage`: Wohnen–Küche `open` mit 4 m gemeinsamer Wand → `passage` Breite 2.5; ohne `open` → `door` 0.885.
  - `testEveryRoomReachable`: Referenz-ähnlicher Satz (Diele 3×3 mittig; Wohnen, Küche, Büro, WC, Speisekammer rundherum, Speisekammer nur an Küche) → `unreachable` leer, Speisekammer per Tür mit Küche verbunden, WC-Tür 0.76.
  - `testNoDoorThroughBathroom`: Kind nur über Bad erreichbar → Kind in `unreachable`, keine Tür Bad–Kind.
  - `testUnreachableRoomReported` (Review Focus 3): Raum ohne Nachbarn ≥ 1,2 m gemeinsamer Wand → in `unreachable`.
  - `testWindowsFollowOrientation`: Wohnen 6×5 mit Außenwänden Süd und Nord, `northDegrees` 0 → alle Wohnen-Fenster auf der Südwand (y = Unterkante), Gesamtbreite ≥ 3.0; Schlafzimmer mit Ost- und Westwand → Fenster auf Ostwand.
  - `testInnerRoomHasNoWindow` (Review Focus 2): WC rundum von Räumen umgeben → kein Fenster, Key in `withoutWindow`; Abstellraum innen → nicht in `withoutWindow`.
  - `testWindowsKeepDistanceFromDoors`: kein Fenster überlappt eine Tür/Haustür derselben Wand (Abstand ≥ 0.30).
- [ ] **Step 2: FAIL prüfen.**
- [ ] **Step 3: Implementieren.**
- [ ] **Step 4: PASS prüfen** (gesamte Suite).
- [ ] **Step 5: Commit** – `"App: Türen, Fenster und Erreichbarkeit automatisch planen"`

---

### Task 3: Möbel je Raumtyp

**Files:**
- Create: `HausPlaner/Logic/Architecture/Furniture.swift`
- Test: `HausPlanerTests/ArchitectureTests.swift`

**Interfaces:**
- Consumes: `PlanRoom`, `OpeningSpec` (Tasks 1–2).
- Produces:
  - `enum FurnitureSymbol: String { case doubleBed, singleBed, nightstand, wardrobe, sofa, armchair, coffeeTable, diningTable, chair, kitchenCounter, sink, hob, fridge, desk, officeChair, shelf, toilet, washbasin, shower, bathtub, washer, dryer, plant }`
  - `struct FurnitureItem: Equatable { var symbol: FurnitureSymbol; var rect: CGRect /* Meter, achsparallel */; var rotation: Int /* 0, 90, 180, 270: Rückseite zeigt nach oben/rechts/unten/links an die Wand */ }`
  - `enum FurnitureLayout { static func items(for room: PlanRoom, openings: [OpeningSpec]) -> [FurnitureItem] }`

Ausstattung je Typ (Maße B × T in m, in dieser Priorität platziert, Teile, die nicht passen, entfallen): `living`: Sofa 2.2×0.9, Sessel 0.8×0.8, Couchtisch 1.1×0.6, Regal 1.6×0.4; `dining`: Esstisch 1.8×0.9 + 6 Stühle 0.45; `kitchen`: Küchenzeile entlang der längsten Innenwand, Tiefe 0.6, Länge min(Wand − 0.3, 4.2), darin Spüle 0.8 und Kochfeld 0.6, Kühlschrank 0.6×0.6 am Ende; `bedroom`: Doppelbett 1.8×2.0 mit 2 Nachttischen 0.45×0.4, Schrank 2.0×0.6; `child`: Einzelbett 0.9×2.0, Schreibtisch 1.2×0.6, Schrank 1.2×0.6; `office`: Schreibtisch 1.6×0.8 + Bürostuhl 0.6, Regal 1.2×0.4; `bath`: WC 0.4×0.6, Waschtisch 0.8×0.5, Dusche 0.9×0.9, Wanne 1.7×0.75 nur bei Fläche ≥ 7; `wc`: WC, Waschtisch 0.5×0.35; `utility`: Waschmaschine + Trockner je 0.6×0.6, Regal 1.0×0.4; `storage`: Regal entlang einer Wand; `hallway`: Garderobe (= `wardrobe` 1.2×0.4); `technical`, `other`: keine.

Platzierung: Kandidaten-Positionen an den Wänden (Rückseite an Wand, 0,05 Abstand), Wände der Reihe nach von der längsten; ein Teil gilt als passend, wenn es vollständig im Raum liegt (Innenmaß = Rechteck minus halbe Wanddicke `0.06`), sich mit keinem bereits platzierten Teil überschneidet und nicht in die Freifläche einer Tür ragt (Quadrat Türbreite × Türbreite auf der Aufschlagseite) bzw. vor einen Durchgang (Tiefe 0,8). Fenster dürfen hinter niedrigen Möbeln liegen; Schränke/Regale nicht vor Fenstern.

- [ ] **Step 1: Tests schreiben**
  - `testBedroomGetsBedAndWardrobe`: Schlafen 4×4 mit Tür → enthält `doubleBed` und `wardrobe`, alle Teile im Raum.
  - `testNothingBlocksDoorSwing`: Für jeden Raumtyp in einem 3×3-Raum mit Tür: kein Teil schneidet das Aufschlagquadrat.
  - `testTinyRoomDropsWhatDoesNotFit` (Review Focus 5): Abstellraum 1.0×1.5 → höchstens Regal, alle Teile im Raum; Bad 1.5×1.5 → keine Wanne, keine Überschneidungen.
  - `testItemsDoNotOverlap`: Wohnen 6×5 → keine zwei Rechtecke schneiden sich.
  - `testTechnicalRoomIsEmpty`.
- [ ] **Step 2: FAIL prüfen.**
- [ ] **Step 3: Implementieren.**
- [ ] **Step 4: PASS prüfen.**
- [ ] **Step 5: Commit** – `"App: Möbel je Raumtyp automatisch stellen"`

---

### Task 4: Öffnungen speichern und erzeugen

**Files:**
- Modify: `HausPlaner/Models/Models.swift`, `HausPlaner/App/HausPlanerApp.swift`, `HausPlaner/Logic/PlanMapping.swift`, `project.yml` (Version 0.4.0 / 5)
- Create: `HausPlaner/Logic/Architecture/PlanDrawing.swift`
- Test: `HausPlanerTests/ArchitectureTests.swift`

**Interfaces:**
- Consumes: Tasks 1–3.
- Produces:
  - `@Model final class Opening { var kindRaw: String = "window"; var floor: Int = 0; var x: Double = 0; var y: Double = 0; var axisRaw: String = "horizontal"; var width: Double = 1.0; var swingSign: Int = 1; var hingeAtStart: Bool = true; var variant: Variant? }` mit `kind: OpeningKind`, `axis: Axis`, `spec: OpeningSpec`, `init(spec: OpeningSpec, floor: Int)`.
  - `Variant`: `@Relationship(deleteRule: .cascade, inverse: \Opening.variant) var openings: [Opening]? = []`, `var openingsGenerated: Bool = false`.
  - `extension Variant { func planRooms(floor: Int) -> [PlanRoom]; func regenerateOpenings(project: Project, context: ModelContext) -> OpeningPlan /* je Geschoss mit Räumen; ersetzt alle Öffnungen; setzt openingsGenerated = true */; func detachedOpenings(floor: Int) -> [Opening] /* liegen auf keiner Wand: Mittelpunkt > 0.05 von jeder Wandachse gleicher Achse bzw. ragen über das Wandende */ }`
  - Links für den Planer kommen aus `Project.programRelations` über `programID` (nur Räume mit `programID`).
  - `duplicate` kopiert Öffnungen und `openingsGenerated`; `apply` (KI-Entwurf) löscht Öffnungen und setzt `openingsGenerated = false`.
  - `PlanMapping.makeVariant(...)` ruft am Ende `regenerateOpenings`.
  - `struct PlanDrawing { var rooms: [PlanRoom]; var walls: [WallSegment]; var openings: [OpeningSpec]; var furniture: [FurnitureItem]; var bounds: CGRect }` mit `static func make(rooms: [PlanRoom], openings: [OpeningSpec], showFurniture: Bool) -> PlanDrawing` und `static func make(layout: PlanLayout, program: PlanProgram, northDegrees: Double, showFurniture: Bool) -> PlanDrawing` (nur `storey == 0`; Öffnungen frisch vom Planer, Links aus `program.relationships`).

- [ ] **Step 1: Tests schreiben**
  - `testOldVariantDefaults`: neue Variante ohne Öffnungen → `openings` leer, `openingsGenerated == false`.
  - `testRegenerateCreatesOpeningsAndSetsFlag`: Variante mit Diele + Wohnen → mind. 1 `entrance`, `openingsGenerated`; zweiter Aufruf ersetzt statt verdoppelt (Anzahl gleich).
  - `testDuplicateCopiesOpenings`, `testApplyClearsOpenings`.
  - `testMakeVariantPlacesOpenings`: Kandidat aus `testMakeVariantFromLayout`-Daten → Öffnungen vorhanden.
  - `testMovedRoomDetachesOpening` (Review Focus 4): Fenster gesetzt, Raum um 1 m verschoben → `detachedOpenings` enthält das Fenster; nach `regenerateOpenings` leer.
  - `testDrawingFromLayoutHasWallsAndOpenings`: `PlanDrawing.make(layout:program:…)` für 2 Räume → `walls` nicht leer, `openings` enthält `entrance`; `showFurniture: false` → `furniture` leer.
- [ ] **Step 2: FAIL prüfen.**
- [ ] **Step 3: Implementieren**; `Opening.self` in den Container in `HausPlanerApp.swift` und in die Test-Container (`PlanTests.makeContext`).
- [ ] **Step 4: PASS prüfen.**
- [ ] **Step 5: Commit** – `"App: Türen und Fenster je Variante speichern und erzeugen"`

---

### Task 5: Architektur-Darstellung und Vorschau

**Files:**
- Create: `HausPlaner/Views/ArchitecturalRenderer.swift`
- Modify: `HausPlaner/Views/LayoutPreview.swift`, `HausPlaner/Views/CandidatesView.swift` (Möbel-Schalter)
- Test: `HausPlanerTests/ArchitectureTests.swift` (Render-Test)

**Interfaces:**
- Consumes: `PlanDrawing` (Task 4).
- Produces: `enum ArchitecturalRenderer { static func draw(_ drawing: PlanDrawing, in ctx: inout GraphicsContext, transform: CGAffineTransform /* Meter → Punkte */, flaggedKeys: Set<String> = [], showLabels: Bool = true) }`; `LayoutPreview` behält seine Signatur, liest `@AppStorage("showFurniture")` und braucht zusätzlich `northDegrees: Double = 0`.

Zeichenregeln: Raumboden hell (`Color(white: 0.97)`); Wände als gefüllte Rechtecke (Wandachse ± halbe Dicke) in `Color(white: 0.2)`, Außenwand 0,30, Innenwand 0,115, Ecken überlappen; Öffnungen schneiden die Wand frei (Hintergrundfarbe über Wanddicke); Tür: Türblatt als Linie (Länge = Breite) vom Band senkrecht zur Wand in Aufschlagrichtung + Viertelkreis-Bogen dünn; Haustür wie Tür mit Schwelle (dickere Linie); Durchgang: nur Lücke; Fenster: Lücke mit drei parallelen dünnen Linien über die Wanddicke. Möbel als einfache Umrisse in `Color(white: 0.45)`, Linienbreite 0,8 pt, je Symbol mit kennzeichnendem Detail (Bett: Kissen + Decke-Linie; Sofa: Rückenlehne + Armlehnen; Tisch mit Stuhlrechtecken; Spüle: Becken-Rundrechteck; Kochfeld: 4 Kreise; WC: Oval + Spülkasten; Dusche: Diagonalen; Wanne: Rundrechteck innen; Waschmaschine/Trockner: Kreis; Pflanze: Kreis mit Strichen). Beschriftung: Name fett + „x m²“ mittig, Schrift skaliert mit Raumgröße (min 8 pt). Beanstandete Räume: rote Umrandung innen + leicht roter Boden.

- [ ] **Step 1: Render-Test schreiben** – `testRendererDrawsReferencePlan`: `ImageRenderer` auf eine `Canvas` mit `PlanDrawing` aus 6 Räumen (Größe 800×600, Scale 2) erzeugt ein Bild ≠ nil; das Bild wird als PNG nach `NSTemporaryDirectory()/hausplaner-render.png` geschrieben und der Pfad per `print("RENDER:", path)` ausgegeben (zur Sichtprüfung durch den Controller).
- [ ] **Step 2: FAIL prüfen.**
- [ ] **Step 3: Implementieren**; `LayoutPreview` zeichnet über den Renderer (Transform: Hülle füllt Breite, Ursprung Hüllenecke); `CandidatesView` bekommt in der Toolbar einen Schalter „Möbel“ (`sofa`-Symbol) auf dieselbe `@AppStorage`.
- [ ] **Step 4: PASS prüfen**; PNG ansehen (Controller).
- [ ] **Step 5: Commit** – `"App: Grundrisse im Architektur-Stil zeichnen"`

---

### Task 6: Editor – Darstellung, Öffnungen bearbeiten, Auslieferung

**Files:**
- Create: `HausPlaner/Views/OpeningInspector.swift`
- Modify: `HausPlaner/Views/FloorPlanCanvas.swift`, `HausPlaner/Views/VariantEditorView.swift`, `README.md` (Stand)

**Interfaces:**
- Consumes: Tasks 4–5.
- Produces: `FloorPlanCanvas` neue Parameter mit Default: `var mode: PlanEditMode = .rooms` (`enum PlanEditMode { case rooms, openings }`), `var showFurniture: Bool = true`, `var onSelectOpening: (Opening) -> Void = { _ in }`, `var onTapWall: (CGPoint /* Meter */) -> Void = { _ in }`.

**Verhalten:**
- Canvas: unter den Raum-Elementen zeichnet der Renderer Wände, Öffnungen (gespeicherte, nicht abgelöste) und Möbel des Geschosses; Raum-Elemente werden transparent (nur Beschriftung + Treffer-/Ziehfläche; Rahmen nur bei Auswahl/Markierung).
- Editor-Toolbar: Segment „Räume | Öffnungen“, Schalter „Möbel“ (`sofa`), Menüpunkt „Türen & Fenster neu setzen“ mit Bestätigung „Ersetzt alle Türen und Fenster dieser Variante.“
- Beim ersten Öffnen einer Variante mit Räumen und `openingsGenerated == false` werden Öffnungen automatisch erzeugt.
- Modus „Öffnungen“: Räume nicht verschiebbar; Tippen auf eine Öffnung öffnet `OpeningInspector` (Art, Breite 0,5–4,0 m Schritt 0,05, Aufschlag umkehren, Band wechseln, Löschen); Ziehen einer Öffnung verschiebt sie entlang ihrer Wand (Raster 0,05, auf Wandabschnitt begrenzt); Tippen auf eine Wand ohne Öffnung legt dort an: Außenwand → Fenster 1,2 m, Innenwand → Tür 0,885.
- Hinweiszeile über dem Plan (wie Prüf-Banner, zusätzlich darunter), nur wenn zutreffend: „Nicht erreichbar: <Namen>“, „Ohne Fenster: <Namen>“, „<n> Öffnungen liegen nicht mehr auf einer Wand – „Neu setzen“ oder verschieben.“ (Werte aus `OpeningPlanner.plan` bzw. `detachedOpenings`, neu berechnet bei Änderung des Raum-Fingerabdrucks).
- [ ] **Step 1: Bauen**, Suite grün, keine neuen Warnungen.
- [ ] **Step 2: Sichtprüfung im Simulator** (Controller): Engine-Variante aus Referenz-Erdgeschoss → Wände, Haustür an der Diele, Türen, Fenster, Möbel sichtbar; Möbel aus-/einblenden; Fenster verschieben und verbreitern; Tür löschen und neu anlegen; Raum verschieben → Hinweis abgelöster Öffnungen → „Neu setzen“; alte handgezeichnete Variante → Öffnungen werden beim ersten Öffnen erzeugt.
- [ ] **Step 3: Aufs iPhone** (Controller, Memory `hausplaner-iphone-deploy`); bestehende Projekte bleiben erhalten.
- [ ] **Step 4: Commit** – `"App: Architektur-Ansicht im Editor, Türen und Fenster bearbeiten, Version 0.4.0"`

---

## Abnahme

- Kandidaten-Vorschau und Editor zeigen Wände mit Dicke, Türen mit Aufschlag, Haustür, Durchgänge, Fenster – Task 1, 2, 5, 6.
- Fenster sitzen nach Himmelsrichtung und Raumtyp sinnvoll; Innenräume und unerreichbare Räume werden benannt – Task 2, 6.
- Möbel erscheinen je Raumtyp, blockieren keine Türen und lassen sich überall ausblenden – Task 3, 5, 6.
- Türen und Fenster lassen sich verschieben, ändern, löschen, ergänzen und neu setzen; Änderungen bleiben gespeichert – Task 4, 6.
- Offen für später: Prüfregeln für Fenster/Türen auf dem Server, Obergeschoss mit Treppe, Ideen & Varianten (Phase 2b), KI füllt Raumprogramm.
