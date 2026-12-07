import CoreGraphics
import Foundation
import SwiftData

// Hinweis zu iCloud: Alle Attribute haben Standardwerte und alle Beziehungen sind
// optional. Das verlangt CloudKit, damit der Sync später ohne Umbau aktiviert werden kann.

@Model
final class Project {
    var name: String = "Neues Projekt"
    var createdAt: Date = Date()

    // Projektbrief: das Gedächtnis, das jede KI-Anfrage mitbekommt.
    var roomProgram: String = ""
    var wishes: String = ""
    var decisions: String = ""

    // Grundstück
    var plotWidth: Double = 20
    var plotDepth: Double = 30
    /// Lage von Norden in Grad, im Uhrzeigersinn von „oben“ auf dem Plan.
    var northDegrees: Double = 0
    @Attribute(.externalStorage) var sitePlanImage: Data?
    /// Wie viele Meter die Breite des Lageplan-Bildes abdeckt (zum maßstäblichen Einpassen).
    var sitePlanWidthMeters: Double = 20
    var sitePlanOffsetX: Double = 0
    var sitePlanOffsetY: Double = 0
    var sitePlanOpacity: Double = 0.5
    /// Nummer oder Beschriftung des eigenen Grundstücks auf dem Plan (fürs Einlesen).
    var sitePlanLabel: String = ""

    // Budget
    var budgetTotal: Double = 500_000
    var bufferPercent: Double = 10
    /// Baukosten-Kennwert in € pro m² Raumfläche (Platzhalter, bitte ersetzen).
    var houseCostPerSquareMeter: Double = 2_500
    /// Kreis, dessen Richtwert für die Baukosten gilt (siehe `CostRegion`).
    var costRegion: String = CostRegion.defaultName
    /// Eigener €/m²-Wert statt des Richtwerts der Region.
    var houseCostIsManual: Bool = false
    /// rawValues von `BudgetCategory`, die ins Budget zählen.
    var enabledCategoryRaws: [String] = [BudgetCategory.house.rawValue, BudgetCategory.outdoor.rawValue, BudgetCategory.sideCosts.rawValue]

    @Relationship(deleteRule: .cascade, inverse: \Variant.project)
    var variants: [Variant]? = []

    @Relationship(deleteRule: .cascade, inverse: \CostItem.project)
    var costItems: [CostItem]? = []

    // Strukturiertes Raumprogramm und Baufenster (Hülle) für die Planungs-Engine, in Metern.
    @Relationship(deleteRule: .cascade, inverse: \ProgramRoom.project)
    var programRooms: [ProgramRoom]? = []

    @Relationship(deleteRule: .cascade, inverse: \ProgramRelation.project)
    var programRelations: [ProgramRelation]? = []

    var envelopeX: Double = 0
    var envelopeY: Double = 0
    var envelopeWidth: Double = 12
    var envelopeDepth: Double = 10

    // Geführter Ablauf: Straße, Einfahrt, Größe und Bauregeln.
    var streetSideRaw: String = PlotSide.bottom.rawValue
    /// Hausseite mit der Haustür (`EntranceSide`), von der Straße aus gesehen.
    var entranceSideRaw: String = EntranceSide.street.rawValue
    /// Mitte der Einfahrt in Metern entlang der Straßenkante (ab deren linkem bzw. oberem Ende).
    var drivewayOffset: Double = 4
    var drivewayWidth: Double = 3
    /// Länge der Einfahrt von der Straße ins Grundstück hinein (m).
    var drivewayLength: Double = 5
    /// Lageplan-Foto im Grundriss-Editor als Hintergrund zeigen.
    var sitePlanAsBackground: Bool = false
    var targetLivingArea: Double = 140
    var storeyCount: Int = 1
    /// Regler „eher tief ↔ eher breit“ (0…1).
    var houseProportion: Double = 0.5
    /// rawValues der gewünschten Hausformen (leer = die KI wählt).
    var preferredShapeRaws: [String] = []
    /// Garage oder Carport am Haus (`ParkingChoice`).
    var parkingRaw: String = ParkingChoice.none.rawValue
    /// Grundstückskonzept: gewählte Wünsche (`GardenWish`), Stil, Poolgröße, Freitext, letzte Konzepte (JSON).
    var gardenWishRaws: [String] = [GardenWish.terrace.rawValue, GardenWish.green.rawValue]
    var gardenStyleRaw: String = GardenStyle.natural.rawValue
    var poolSizeRaw: String = PoolSize.small.rawValue
    var gardenNotes: String = ""
    var gardenConceptsData: Data?
    var ruleBoundaryDistance: Double = 3
    var ruleMaxBuiltShare: Double = 0.4
    var ruleMaxSealedShare: Double = 0.6
    var ruleMaxStoreys: Int = 2
    var ruleFlatRoofRequired: Bool = false
    var ruleMaxDrivewayWidth: Double = 5
    /// Erst wenn der Schritt „Bauregeln“ angesehen wurde, gelten die Regeln als eingegeben.
    var rulesConfirmed: Bool = false
    /// Der geführte Ablauf wurde einmal beendet oder übersprungen.
    var guideFinished: Bool = false
    /// Architekten-Interview: Antworten (JSON, `InterviewAnswers`), letzter Bildschirm zum Weitermachen,
    /// und ob sich Angaben seit den letzten Vorschlägen geändert haben.
    var interviewData: Data?
    var interviewPosition: String = ""
    var proposalsOutdated: Bool = false
    /// Darf der Server das Haus auf dem Grundstück zur besten Lage rücken? Standard: Es bleibt, wo es gesetzt wurde.
    var houseFreePlacement: Bool = false
    /// Grobe Skizze des Erdgeschosses (JSON, `Sketch`) und ob das Angebot dazu schon gezeigt wurde.
    var sketchData: Data?
    var sketchOfferSeen: Bool?

    /// Gespeicherte KI-Ideen (Phase 2b).
    @Relationship(deleteRule: .cascade, inverse: \IdeaRecord.project)
    var ideas: [IdeaRecord]? = []

    init(name: String) {
        self.name = name
    }

    /// Gewünschte Hausformen in fester Reihenfolge.
    var preferredShapes: [HouseShape] {
        get { HouseShape.allCases.filter { preferredShapeRaws.contains($0.rawValue) } }
        set { preferredShapeRaws = HouseShape.allCases.filter(newValue.contains).map(\.rawValue) }
    }

    var enabledCategories: Set<BudgetCategory> {
        get { Set(enabledCategoryRaws.compactMap(BudgetCategory.init(rawValue:))) }
        set { enabledCategoryRaws = BudgetCategory.allCases.filter(newValue.contains).map(\.rawValue) }
    }

    var sortedProgramRooms: [ProgramRoom] {
        (programRooms ?? []).sorted { ($0.sortIndex, $0.roomID) < ($1.sortIndex, $1.roomID) }
    }

    /// Löscht einen Programmraum samt aller Beziehungen, die seine ID nutzen.
    func deleteProgramRoom(_ room: ProgramRoom, context: ModelContext) {
        let id = room.roomID
        for relation in (programRelations ?? []) where relation.fromID == id || relation.toID == id {
            programRelations?.removeAll { $0 === relation }
            context.delete(relation)
        }
        programRooms?.removeAll { $0 === room }
        context.delete(room)
    }

    var sortedVariants: [Variant] {
        (variants ?? []).sorted { $0.createdAt < $1.createdAt }
    }

    var parking: ParkingChoice {
        get { ParkingChoice(rawValue: parkingRaw) ?? .none }
        set { parkingRaw = newValue.rawValue }
    }

    var gardenWishes: [GardenWish] {
        get { GardenWish.allCases.filter { gardenWishRaws.contains($0.rawValue) } }
        set { gardenWishRaws = GardenWish.allCases.filter(newValue.contains).map(\.rawValue) }
    }

    var gardenStyle: GardenStyle {
        get { GardenStyle(rawValue: gardenStyleRaw) ?? .natural }
        set { gardenStyleRaw = newValue.rawValue }
    }

    var poolSize: PoolSize {
        get { PoolSize(rawValue: poolSizeRaw) ?? .small }
        set { poolSizeRaw = newValue.rawValue }
    }

    var entranceSide: EntranceSide {
        get { EntranceSide(rawValue: entranceSideRaw) ?? .street }
        set { entranceSideRaw = newValue.rawValue }
    }

    /// Hausseite mit der Haustür auf dem Plan (`nil` = egal).
    var entrancePlanSide: PlotSide? { entranceSide.planSide(street: streetSide) }

    var streetSide: PlotSide {
        get { PlotSide(rawValue: streetSideRaw) ?? .bottom }
        set { streetSideRaw = newValue.rawValue }
    }

    /// Lage und Größe des Hauses auf dem Grundstück (Meter).
    var houseRect: CGRect {
        get { CGRect(x: envelopeX, y: envelopeY, width: envelopeWidth, height: envelopeDepth) }
        set {
            envelopeX = Double(newValue.origin.x)
            envelopeY = Double(newValue.origin.y)
            envelopeWidth = Double(newValue.width)
            envelopeDepth = Double(newValue.height)
        }
    }

    /// Grundrisse mit Inhalt (leere Platzhalter zählen nicht).
    var currentFloorPlans: [Variant] {
        sortedVariants.filter { !($0.rooms ?? []).isEmpty || !($0.outdoorAreas ?? []).isEmpty }
    }

    /// Der geführte Ablauf startet nur, wenn noch nichts geplant wurde.
    var needsGuide: Bool {
        !guideFinished && (programRooms ?? []).isEmpty && currentFloorPlans.isEmpty
    }

    /// Eingabe für die Regelprüfung; befestigte Außenflächen aus dem Favoriten, sonst dem ersten Grundriss.
    var siteInput: SiteInput {
        let reference = chosenPlan ?? shortlist.first ?? currentFloorPlans.first
        let sealed = (reference?.outdoorAreas ?? []).filter { $0.kind.isSealed }.reduce(0) { $0 + $1.area }
        return SiteInput(
            plotWidth: plotWidth, plotDepth: plotDepth, house: houseRect, storeyCount: storeyCount,
            streetSide: streetSide, drivewayOffset: drivewayOffset, drivewayWidth: drivewayWidth,
            sealedOutdoorArea: sealed,
            rules: SiteRuleSet(boundaryDistance: ruleBoundaryDistance, maxBuiltShare: ruleMaxBuiltShare,
                               maxSealedShare: ruleMaxSealedShare, maxStoreys: ruleMaxStoreys,
                               maxDrivewayWidth: ruleMaxDrivewayWidth, flatRoofRequired: ruleFlatRoofRequired),
            rulesConfirmed: rulesConfirmed, northDegrees: northDegrees, drivewayLength: drivewayLength)
    }

    var groundFloorRoomArea: Double {
        (programRooms ?? []).filter { $0.storey == 0 }.reduce(0) { $0 + $1.targetArea }
    }

    func status(of step: GuideStep) -> StepStatus {
        let sketched = PlanMapping.sketchProgress(for: self)
        return SiteRules.status(of: step, input: siteInput, roomCount: (programRooms ?? []).count,
                                groundFloorRoomArea: groundFloorRoomArea, budget: budgetTotal,
                                sketchPlaced: sketched.placed, sketchPlaceable: sketched.placeable)
    }
}

@Model
final class Variant {
    var name: String = "Variante"
    var createdAt: Date = Date()
    var isFavorite: Bool = false
    /// Notizen der KI oder eigene Begründung zu dieser Variante.
    var notes: String = ""
    /// Stufe im Ablauf (`PlanStage`): engere Auswahl, euer Entwurf oder Archiv. Leer = noch nicht eingeordnet.
    var stageRaw: String = ""
    /// Geprüfte Wünsche beim Übernehmen aus einem Vorschlag (JSON, `[PlanWishResult]`).
    var wishData: Data?
    /// Aus welchem Vorschlag der Entwurf stammt (`IdeaRecord.sourceKey`), leer bei eigenen.
    var sourceKey: String = ""
    /// Gewählte Dachform (`RoofShape`); leer = noch nicht gewählt.
    var roofRaw: String = ""
    var project: Project?

    @Relationship(deleteRule: .cascade, inverse: \Room.variant)
    var rooms: [Room]? = []

    @Relationship(deleteRule: .cascade, inverse: \OutdoorArea.variant)
    var outdoorAreas: [OutdoorArea]? = []

    @Relationship(deleteRule: .cascade, inverse: \Opening.variant)
    var openings: [Opening]? = []

    /// `true`, sobald Türen und Fenster einmal automatisch geplant wurden.
    var openingsGenerated: Bool = false

    init(name: String) {
        self.name = name
    }

    /// Momentaufnahme im KI-Austauschformat.
    var exchange: FloorPlanExchange {
        FloorPlanExchange(
            rooms: (rooms ?? []).map {
                .init(name: $0.name, type: $0.typeRaw, x: $0.x, y: $0.y, width: $0.width, depth: $0.depth, floor: $0.floor)
            },
            outdoor: (outdoorAreas ?? []).map {
                .init(name: $0.name, kind: $0.kindRaw, x: $0.x, y: $0.y, width: $0.width, depth: $0.depth)
            },
            notes: notes.isEmpty ? nil : notes
        )
    }

    /// Ersetzt Räume und Außenflächen durch einen importierten Plan.
    func apply(_ plan: FloorPlanExchange, in context: ModelContext) {
        let oldRooms = rooms ?? []
        // KI-Entwürfe tragen keine Programm-ID: Die Verknüpfung bleibt nur für Räume erhalten,
        // deren Name einem bisherigen verknüpften Raum entspricht; sonst bleibt sie leer.
        var linked: [String: String] = [:]
        for old in oldRooms { if let id = old.programID, !id.isEmpty, linked[old.name] == nil { linked[old.name] = id } }
        for room in oldRooms { context.delete(room) }
        for area in outdoorAreas ?? [] { context.delete(area) }
        for opening in openings ?? [] { context.delete(opening) }
        rooms = []
        outdoorAreas = []
        openings = []
        openingsGenerated = false
        for dto in plan.rooms {
            let room = Room(name: dto.name, type: RoomType(lenient: dto.type), x: dto.x, y: dto.y, width: dto.width, depth: dto.depth, floor: dto.floor ?? 0)
            room.programID = linked.removeValue(forKey: dto.name)
            context.insert(room)
            rooms?.append(room)
        }
        for dto in plan.outdoor ?? [] {
            let kind = OutdoorKind(lenient: dto.kind)
            let area = OutdoorArea(name: dto.name ?? kind.label, kind: kind, x: dto.x, y: dto.y, width: dto.width, depth: dto.depth)
            context.insert(area)
            outdoorAreas?.append(area)
        }
        if let notes = plan.notes { self.notes = notes }
    }

    /// Kopie für „Variante duplizieren“.
    func duplicate(named newName: String, in context: ModelContext) -> Variant {
        let copy = Variant(name: newName)
        context.insert(copy)
        copy.project = project
        copy.notes = notes
        copy.roofRaw = roofRaw
        copy.openingsGenerated = openingsGenerated
        for source in openings ?? [] {
            let opening = Opening(spec: source.spec, floor: source.floor)
            context.insert(opening)
            copy.openings?.append(opening)
        }
        for source in rooms ?? [] {
            let room = Room(name: source.name, type: source.type, x: source.x, y: source.y, width: source.width, depth: source.depth, floor: source.floor)
            room.programID = source.programID
            context.insert(room)
            copy.rooms?.append(room)
        }
        for source in outdoorAreas ?? [] {
            let area = OutdoorArea(name: source.name, kind: source.kind, x: source.x, y: source.y, width: source.width, depth: source.depth)
            area.costPerSquareMeter = source.costPerSquareMeter
            context.insert(area)
            copy.outdoorAreas?.append(area)
        }
        return copy
    }
}

@Model
final class Room {
    var name: String = "Raum"
    var typeRaw: String = RoomType.other.rawValue
    var x: Double = 0
    var y: Double = 0
    var width: Double = 4
    var depth: Double = 4
    var floor: Int = 0
    /// Verknüpfung zum Programmraum (`ProgramRoom.roomID`), falls aus der Planungs-Engine.
    var programID: String? = nil
    /// Gesperrt: Der Editor ändert Lage und Größe nicht.
    var isLocked: Bool = false
    var variant: Variant?

    init(name: String, type: RoomType, x: Double, y: Double, width: Double, depth: Double, floor: Int = 0) {
        self.name = name
        self.typeRaw = type.rawValue
        self.x = x
        self.y = y
        self.width = width
        self.depth = depth
        self.floor = floor
    }

    var type: RoomType {
        get { RoomType(lenient: typeRaw) }
        set { typeRaw = newValue.rawValue }
    }

    var area: Double { width * depth }
}

/// Tür, Durchgang oder Fenster einer Variante; Maße in Metern, Mittelpunkt in Lagekoordinaten.
@Model
final class Opening {
    var kindRaw: String = OpeningKind.window.rawValue
    var floor: Int = 0
    var x: Double = 0
    var y: Double = 0
    var axisRaw: String = Axis.horizontal.rawValue
    var width: Double = 1.0
    var swingSign: Int = 1
    var hingeAtStart: Bool = true
    var variant: Variant?

    init(spec: OpeningSpec, floor: Int) {
        self.kindRaw = spec.kind.rawValue
        self.floor = floor
        self.x = Double(spec.center.x)
        self.y = Double(spec.center.y)
        self.axisRaw = spec.axis.rawValue
        self.width = Double(spec.width)
        self.swingSign = spec.swingSign
        self.hingeAtStart = spec.hingeAtStart
    }

    var kind: OpeningKind {
        get { OpeningKind(rawValue: kindRaw) ?? .window }
        set { kindRaw = newValue.rawValue }
    }

    var axis: Axis {
        get { Axis(rawValue: axisRaw) ?? .horizontal }
        set { axisRaw = newValue.rawValue }
    }

    var spec: OpeningSpec {
        OpeningSpec(kind: kind, center: CGPoint(x: x, y: y), axis: axis, width: CGFloat(width),
                    swingSign: swingSign, hingeAtStart: hingeAtStart)
    }
}

@Model
final class OutdoorArea {
    var name: String = "Fläche"
    var kindRaw: String = OutdoorKind.lawn.rawValue
    var x: Double = 0
    var y: Double = 0
    var width: Double = 5
    var depth: Double = 5
    /// Eigener Preis; `nil` = Platzhalter-Richtwert der Art.
    var costPerSquareMeter: Double?
    /// Gesperrt: Der Editor ändert Lage und Größe nicht.
    var isLocked: Bool = false
    var variant: Variant?

    init(name: String, kind: OutdoorKind, x: Double, y: Double, width: Double, depth: Double) {
        self.name = name
        self.kindRaw = kind.rawValue
        self.x = x
        self.y = y
        self.width = width
        self.depth = depth
    }

    var kind: OutdoorKind {
        get { OutdoorKind(lenient: kindRaw) }
        set { kindRaw = newValue.rawValue }
    }

    var area: Double { width * depth }
}

/// Manuelle Kostenposition (z. B. Notar, Grundstück, Angebot Carport).
@Model
final class CostItem {
    var title: String = ""
    var amount: Double = 0
    var categoryRaw: String = BudgetCategory.other.rawValue
    var statusRaw: String = CostStatus.estimate.rawValue
    var note: String = ""
    var project: Project?

    init(title: String, amount: Double, category: BudgetCategory, status: CostStatus = .estimate) {
        self.title = title
        self.amount = amount
        self.categoryRaw = category.rawValue
        self.statusRaw = status.rawValue
    }

    var category: BudgetCategory {
        get { BudgetCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue }
    }

    var status: CostStatus {
        get { CostStatus(rawValue: statusRaw) ?? .estimate }
        set { statusRaw = newValue.rawValue }
    }
}

extension Project {
    /// Kontext für KI-Anfragen.
    func context(currentPlan: FloorPlanExchange?) -> ProjectContext {
        ProjectContext(
            projectName: name,
            roomProgram: roomProgram,
            wishes: wishes,
            decisions: decisions,
            plotWidth: plotWidth,
            plotDepth: plotDepth,
            northDegrees: northDegrees,
            budgetTotal: budgetTotal,
            currentPlan: currentPlan
        )
    }

    /// Baukosten je m²: eigener Wert, sonst der Richtwert des Kreises.
    var effectiveHouseCost: Double {
        houseCostIsManual ? houseCostPerSquareMeter : (CostRegion.bauwerkPerSquareMeter(for: costRegion) ?? houseCostPerSquareMeter)
    }

    /// Grobe Kosten für Räume, die noch kein eigener Grundriss sind (Vorschläge, erste Schätzung).
    func estimate(roomAreas: [Double], garageArea: Double = 0, exteriorCorners: Int? = nil) -> CostCalculator.Result {
        // Garage/Carport kosten weniger als Wohnraum: eigener Preis je m² statt Hauspreis.
        let garage = garageArea * parking.outdoorKind.placeholderCostPerSquareMeter
        return CostCalculator.calculate(
            rooms: roomAreas.map { .init(width: $0, depth: 1) }, outdoor: [],
            manualItems: (costItems ?? []).map { .init(category: $0.category, amount: $0.amount) }
                + (garage > 0 ? [.init(category: .outdoor, amount: garage)] : []),
            houseCostPerSquareMeter: effectiveHouseCost, enabledCategories: enabledCategories,
            exteriorCorners: exteriorCorners, allowances: .standard)
    }

    /// Kosten eines Server-Vorschlags: alle Räume außer der Treppe, Ecken aus der Prüfung.
    func estimate(layout: PlanLayout, program: PlanProgram, exteriorCorners: Int?) -> CostCalculator.Result {
        let stairs = Set(program.rooms.filter { $0.type == RoomType.stairs.rawValue }.map(\.id))
        let garages = Set(program.rooms.filter { $0.type == RoomType.garage.rawValue }.map(\.id))
        func area(_ room: PlanPlacedRoom) -> Double { Double(room.widthMm) * Double(room.depthMm) / 1e6 }
        let areas = layout.rooms.filter { !stairs.contains($0.id) && !garages.contains($0.id) }.map(area)
        let garageArea = layout.rooms.filter { garages.contains($0.id) }.map(area).reduce(0, +)
        return estimate(roomAreas: areas, garageArea: garageArea, exteriorCorners: exteriorCorners)
    }

    func budgetState(_ costs: CostCalculator.Result) -> CostCalculator.BudgetState {
        CostCalculator.state(total: costs.total, budget: budgetTotal, bufferPercent: bufferPercent)
    }

    func costs(for variant: Variant) -> CostCalculator.Result {
        let garageCost = (variant.rooms ?? []).filter { $0.type == .garage }.reduce(0) { $0 + $1.width * $1.depth }
            * (parking == .none ? OutdoorKind.garage : parking.outdoorKind).placeholderCostPerSquareMeter
        return CostCalculator.calculate(
            rooms: (variant.rooms ?? []).filter { $0.type != .stairs && $0.type != .garage }.map { .init(width: $0.width, depth: $0.depth) },
            outdoor: (variant.outdoorAreas ?? []).map {
                .init(kind: $0.kind, width: $0.width, depth: $0.depth, costPerSquareMeter: $0.costPerSquareMeter)
            },
            manualItems: (costItems ?? []).map { .init(category: $0.category, amount: $0.amount) }
                + (garageCost > 0 ? [.init(category: .outdoor, amount: garageCost)] : []),
            houseCostPerSquareMeter: effectiveHouseCost,
            enabledCategories: enabledCategories,
            allowances: .standard
        )
    }
}


/// Ein Raum des Raumprogramms (Vorgabe an die Planungs-Engine). Maße in Metern.
@Model
final class ProgramRoom {
    /// Stabile ID für den Server (`^[a-z0-9][a-z0-9-]*$`), nach dem Anlegen unveränderlich.
    var roomID: String = ""
    var name: String = "Raum"
    var typeRaw: String = RoomType.other.rawValue
    var targetArea: Double = 12
    var tolerancePercent: Double = 10
    var minWidth: Double = 2.0
    var isRequired: Bool = true
    var storey: Int = 0
    var sortIndex: Int = 0
    var project: Project?

    init(roomID: String, name: String, type: RoomType, targetArea: Double = 12) {
        self.roomID = roomID
        self.name = name
        self.typeRaw = type.rawValue
        self.targetArea = targetArea
    }

    var type: RoomType {
        get { RoomType(lenient: typeRaw) }
        set { typeRaw = newValue.rawValue }
    }
}

/// Beziehung zwischen zwei Programmräumen.
@Model
final class ProgramRelation {
    var fromID: String = ""
    var toID: String = ""
    /// `adjacent` oder `open_connection`.
    var typeRaw: String = "adjacent"
    var isRequired: Bool = true
    var project: Project?

    init(fromID: String, toID: String, type: String = "adjacent") {
        self.fromID = fromID
        self.toID = toID
        self.typeRaw = type
    }
}


/// Eine Idee (Konzept samt berechnetem Ergebnis) aus einer Ideen-Runde.
@Model
final class IdeaRecord {
    var createdAt: Date = Date()
    var batchID: UUID = UUID()
    var title: String = ""
    var idea: String = ""
    var statusRaw: String = ""
    var message: String = ""
    /// JSON von `PlanConcept`.
    var conceptData: Data = Data()
    /// JSON von `PlanConceptResult`.
    var resultData: Data = Data()
    var project: Project?

    @Relationship(deleteRule: .cascade, inverse: \IdeaStep.idea)
    var steps: [IdeaStep]? = []

    init() {}
}

/// Ein Weiterentwickeln-Schritt einer Idee.
@Model
final class IdeaStep {
    var createdAt: Date = Date()
    var wish: String = ""
    var pinnedIDs: [String] = []
    /// JSON des Konzepts nach diesem Schritt (`PlanConcept`).
    var conceptData: Data = Data()
    /// JSON von `PlanRefineResponse`.
    var responseData: Data = Data()
    var chosenIndex: Int = 0
    var idea: IdeaRecord?

    init() {}
}
