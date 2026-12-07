import CoreGraphics
import Foundation
import SwiftData

/// Wünsche fürs Grundstück zum Antippen.
enum GardenWish: String, CaseIterable, Identifiable {
    case terrace, secondTerrace, pool, green, vegetables, play, privacy, shed, easyCare

    var id: String { rawValue }

    var label: String {
        switch self {
        case .terrace: "Terrasse"
        case .secondTerrace: "2. Terrasse"
        case .pool: "Pool"
        case .green: "Viel Grün"
        case .vegetables: "Gemüsebeet"
        case .play: "Spielfläche"
        case .privacy: "Sichtschutz"
        case .shed: "Gartenhaus"
        case .easyCare: "Pflegeleicht"
        }
    }

    /// So geht der Wunsch an die KI.
    var prompt: String {
        switch self {
        case .secondTerrace: "2 Terrassen"
        case .privacy: "Sichtschutz durch Hecken"
        case .easyCare: "pflegeleichter Garten"
        default: label
        }
    }
}

enum GardenStyle: String, CaseIterable, Identifiable {
    case natural, modern, family

    var id: String { rawValue }

    var label: String {
        switch self {
        case .natural: "Natürlich"
        case .modern: "Modern-klar"
        case .family: "Familiengarten"
        }
    }
}

enum PoolSize: String, CaseIterable, Identifiable {
    case small, large

    var id: String { rawValue }

    var label: String {
        switch self {
        case .small: "Klein (3 × 6 m)"
        case .large: "Groß (4 × 8 m)"
        }
    }
}

/// Baut die Anfrage fürs Grundstückskonzept und übernimmt ein Konzept als Außenflächen.
enum GardenPlanning {
    /// Breite einer Hecke als Fläche (m).
    static let hedgeWidth = 0.5

    struct AreaDraft: Equatable {
        var name: String
        var kind: OutdoorKind
        var rect: CGRect
    }

    private static func mm(_ meters: Double) -> Int { Int((meters * 1000).rounded()) }
    private static func meters(_ mm: Int) -> Double { Double(mm) / 1000 }

    static func rect(_ r: PlanRect) -> CGRect {
        CGRect(x: meters(r.xMm), y: meters(r.yMm), width: meters(r.widthMm), height: meters(r.depthMm))
    }

    static func drivewayRect(for project: Project) -> CGRect {
        SiteRules.drivewayRect(side: project.streetSide, offset: project.drivewayOffset, width: project.drivewayWidth,
                               length: project.drivewayLength,
                               plot: CGSize(width: project.plotWidth, height: project.plotDepth))
    }

    /// Lage fürs Konzept: Grundstück, Erdgeschoss-Räume des Grundrisses, Einfahrt, Bauregel.
    static func site(for project: Project, variant: Variant) -> GardenSite {
        let rooms = (variant.rooms ?? []).filter { $0.floor == 0 && $0.width > 0 && $0.depth > 0 }
            .sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        let house = rooms.enumerated().map { index, room in
            GardenHouseRoom(id: room.programID ?? "raum\(index + 1)", name: room.name, type: room.type.rawValue,
                            xMm: mm(room.x), yMm: mm(room.y), widthMm: mm(room.width), depthMm: mm(room.depth))
        }
        let drive = drivewayRect(for: project)
        let driveway = drive.width > 0 && drive.height > 0
            ? PlanRect(xMm: mm(drive.minX), yMm: mm(drive.minY), widthMm: mm(drive.width), depthMm: mm(drive.height)) : nil
        let share = project.ruleMaxSealedShare
        return GardenSite(
            plot: PlanPlot(widthMm: mm(project.plotWidth), depthMm: mm(project.plotDepth), northDegrees: project.northDegrees),
            streetSide: project.streetSide.rawValue, house: house, driveway: driveway,
            maxSealedShare: share > 0 && share <= 1 ? share : 0.6,
            poolSize: project.poolSize.rawValue)
    }

    /// Warum noch kein Konzept entstehen kann (leer = alles da).
    static func problems(for project: Project, variant: Variant) -> [String] {
        var out: [String] = []
        if !(project.plotWidth > 0 && project.plotDepth > 0) { out.append("Die Grundstücksmaße fehlen noch.") }
        if site(for: project, variant: variant).house.isEmpty { out.append("Der Grundriss hat noch keine Räume im Erdgeschoss.") }
        return out
    }

    static func kind(_ raw: String) -> OutdoorKind {
        switch raw {
        case "terrace": .terrace
        case "pool": .pool
        case "bed": .bed
        case "play": .lawn
        case "shed": .shed
        case "carport": .carport
        case "garage": .garage
        default: .other
        }
    }

    /// Hecken als schmale Streifen an der Grenze; an der Straße bleibt die Einfahrt frei.
    static func hedgeRects(sides: [String], plot: CGSize, driveway: CGRect) -> [CGRect] {
        let w = hedgeWidth
        var out: [CGRect] = []
        for side in PlotSide.allCases where sides.contains(side.rawValue) {
            let strip: CGRect = switch side {
            case .top: CGRect(x: 0, y: 0, width: plot.width, height: w)
            case .bottom: CGRect(x: 0, y: plot.height - w, width: plot.width, height: w)
            case .left: CGRect(x: 0, y: 0, width: w, height: plot.height)
            case .right: CGRect(x: plot.width - w, y: 0, width: w, height: plot.height)
            }
            guard strip.intersects(driveway) else { out.append(strip); continue }
            if side.isHorizontal {
                let a = CGRect(x: strip.minX, y: strip.minY, width: driveway.minX - strip.minX, height: w)
                let b = CGRect(x: driveway.maxX, y: strip.minY, width: strip.maxX - driveway.maxX, height: w)
                out += [a, b].filter { $0.width > 0.25 }
            } else {
                let a = CGRect(x: strip.minX, y: strip.minY, width: w, height: driveway.minY - strip.minY)
                let b = CGRect(x: strip.minX, y: driveway.maxY, width: w, height: strip.maxY - driveway.maxY)
                out += [a, b].filter { $0.height > 0.25 }
            }
        }
        return out
    }

    /// Alle Flächen, die beim Übernehmen angelegt werden (Einfahrt, Flächen des Konzepts, Hecken).
    static func areas(for concept: GardenConcept, project: Project) -> [AreaDraft] {
        areas(placed: concept.result.placed, hedges: concept.hedges, driveway: drivewayRect(for: project), paths: [], project: project)
    }

    /// Flächen eines Gesamtkonzepts: Einfahrt (ggf. bis zur Garage verlängert), Weg zur Haustür, Garten, Hecken.
    static func areas(for outdoor: PlanOutdoor, project: Project) -> [AreaDraft] {
        areas(placed: outdoor.result.placed, hedges: outdoor.hedges,
              driveway: outdoor.driveway.map(rect) ?? drivewayRect(for: project),
              paths: outdoor.paths.map(rect), project: project)
    }

    private static func areas(placed: [GardenPlaced], hedges: [String], driveway drive: CGRect, paths: [CGRect], project: Project) -> [AreaDraft] {
        let plot = CGSize(width: project.plotWidth, height: project.plotDepth)
        var out: [AreaDraft] = []
        if drive.width > 0, drive.height > 0 { out.append(AreaDraft(name: "Einfahrt", kind: .driveway, rect: drive)) }
        for path in paths { out.append(AreaDraft(name: "Weg", kind: .path, rect: path)) }
        for placed in placed {
            let kind = kind(placed.kind)
            out.append(AreaDraft(name: placed.name.isBlank ? kind.label : placed.name, kind: kind, rect: rect(placed.rect)))
        }
        for hedge in hedgeRects(sides: hedges, plot: plot, driveway: drive) {
            out.append(AreaDraft(name: "Hecke", kind: .bed, rect: hedge))
        }
        return out
    }

    /// Angaben fürs Gesamtkonzept: Der Server plant damit Haus und Garten zusammen.
    /// `current` ist der Garten der Idee, die gerade angepasst wird.
    static func brief(for project: Project, current: PlanOutdoor? = nil) -> PlanOutdoorBrief? {
        guard project.plotWidth > 0, project.plotDepth > 0 else { return nil }
        func planRect(_ r: CGRect) -> PlanRect? {
            guard !r.isNull, r.width > 0, r.height > 0 else { return nil }
            return PlanRect(xMm: mm(r.minX), yMm: mm(r.minY), widthMm: mm(r.width), depthMm: mm(r.height))
        }
        let choices = project.interviewChoices
        let sun: String? = switch choices["abends"]?.first {
        case "morgens": "E"
        case "mittags": "S"
        case "abends": "W"
        default: nil
        }
        let share = project.ruleMaxSealedShare
        return PlanOutdoorBrief(
            streetSide: project.streetSide.rawValue, driveway: planRect(drivewayRect(for: project)),
            buildable: planRect(SiteRules.buildableRect(plotWidth: project.plotWidth, plotDepth: project.plotDepth,
                                                        boundaryDistance: project.ruleBoundaryDistance)),
            freePlacement: project.houseFreePlacement,
            maxSealedShare: share > 0 && share <= 1 ? share : 0.6, poolSize: project.poolSize.rawValue,
            wishes: project.gardenWishes.map(\.prompt), style: project.gardenStyle.label, sun: sun,
            carport: project.parking == .carport, kitchenView: (choices["blick"] ?? []).contains("kueche"),
            elements: current?.elements, hedges: current?.hedgeDirections)
    }

    /// Grobe Kosten der Flächen mit den Richtwerten je Art (ohne Rasen und Pflanzen).
    static func cost(of areas: [AreaDraft]) -> Double {
        areas.reduce(0) { $0 + Double($1.rect.width * $1.rect.height) * $1.kind.placeholderCostPerSquareMeter }
    }

    /// Spanne ±15 %, auf Tausender gerundet – damit es nicht genauer aussieht, als es ist.
    static func costRange(_ cost: Double) -> ClosedRange<Double> {
        let low = (cost * 0.85 / 1000).rounded(.down) * 1000
        let high = (cost * 1.15 / 1000).rounded(.up) * 1000
        return low...max(low, high)
    }

    /// „ca. 22.000–30.000 €“.
    static func costText(_ cost: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "de_DE")
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        let range = costRange(cost)
        let a = f.string(from: range.lowerBound as NSNumber) ?? "\(Int(range.lowerBound))"
        let b = f.string(from: range.upperBound as NSNumber) ?? "\(Int(range.upperBound))"
        return "ca. \(a)–\(b) €"
    }

    /// Ersetzt die Außenflächen des Grundrisses durch die des Konzepts.
    static func apply(_ concept: GardenConcept, to variant: Variant, project: Project, context: ModelContext) {
        apply(areas(for: concept, project: project), to: variant, context: context)
    }

    static func apply(_ drafts: [AreaDraft], to variant: Variant, context: ModelContext) {
        for old in variant.outdoorAreas ?? [] { context.delete(old) }
        variant.outdoorAreas = []
        for draft in drafts {
            let area = OutdoorArea(name: draft.name, kind: draft.kind, x: Double(draft.rect.minX), y: Double(draft.rect.minY),
                                   width: Double(draft.rect.width), depth: Double(draft.rect.height))
            context.insert(area)
            area.variant = variant
        }
    }

    // MARK: Speichern am Projekt

    static func stored(for project: Project) -> GardenResponse? {
        project.gardenConceptsData.flatMap { try? JSONDecoder().decode(GardenResponse.self, from: $0) }
    }

    static func store(_ response: GardenResponse?, in project: Project) {
        project.gardenConceptsData = response.flatMap { try? JSONEncoder().encode($0) }
    }
}
