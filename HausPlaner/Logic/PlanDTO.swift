import Foundation

// Server-Austauschformat der Planungs-Engine (camelCase, Maße in Millimetern).

struct PlanRect: Codable, Equatable {
    var xMm: Int
    var yMm: Int
    var widthMm: Int
    var depthMm: Int
}

struct PlanPlot: Codable, Equatable {
    var widthMm: Int
    var depthMm: Int
    var northDegrees: Double
}

/// Grobe Skizze des Erdgeschosses für die Vorschläge: Kästchen in mm, x nach rechts, y nach unten.
struct PlanSketch: Codable, Equatable {
    var rooms: [PlanSketchRoom]
}

struct PlanSketchRoom: Codable, Equatable {
    var id: String
    var xMm, yMm, widthMm, depthMm: Int
}

struct PlanRoomRequirement: Codable, Equatable {
    var id: String
    var name: String
    var type: String
    var storey: Int
    var targetAreaM2: Double
    var areaTolerancePct: Double
    var minWidthMm: Int
    var priority: String
}

struct PlanRelationship: Codable, Equatable {
    var from: String
    var to: String
    var type: String
    var priority: String
}

struct PlanProgram: Codable, Equatable {
    var schemaVersion: String = "1.0"
    var plot: PlanPlot
    var envelope: PlanRect
    var rooms: [PlanRoomRequirement]
    var relationships: [PlanRelationship]
    /// Gesamtbudget in Euro: je knapper, desto einfacher (weniger Ecken) soll das Haus sein.
    var budgetEur: Double?
    /// Gewünschte Hausformen (rectangle, l, u); fehlt, wenn die KI frei wählen soll.
    var shapes: [String]?
    /// Hausseite mit der Haustür auf dem Plan (top, right, bottom, left); fehlt bei „egal“.
    var entranceSide: String?
    /// Hausseite (auf dem Plan), an der Garage oder Carport liegen sollen.
    var garageSide: String?
}

struct PlanPlacedRoom: Codable, Equatable {
    var id: String
    var xMm: Int
    var yMm: Int
    var widthMm: Int
    var depthMm: Int
    var storey: Int
}

struct PlanLayout: Codable, Equatable {
    var rooms: [PlanPlacedRoom]

    /// Enthält der Grundriss Räume im Obergeschoss?
    var hasUpperStorey: Bool { rooms.contains { $0.storey >= 1 } }
}

enum PlanCheckStatus: String, Codable, Equatable {
    case pass = "PASS"
    case fail = "FAIL"
    case warning = "WARNING"
    case notChecked = "NOT_CHECKED"
}

struct PlanCheckResult: Codable, Equatable {
    var ruleId: String
    var status: PlanCheckStatus
    var elementIds: [String]
    var message: String
}

struct PlanMetrics: Codable, Equatable {
    var totalRoomAreaM2: Double
    var envelopeAreaM2: Double
    var areaDeviationM2: Double
    /// Außenecken des Erdgeschoss-Umrisses (ältere Server liefern das nicht).
    var exteriorCorners: Int?
}

struct PlanReport: Codable, Equatable {
    var valid: Bool
    var results: [PlanCheckResult]
    var metrics: PlanMetrics
}

enum PlanSolveStatus: String, Codable, Equatable {
    case ok = "OK"
    case infeasible = "INFEASIBLE"
    case timeout = "TIMEOUT"
}

struct PlanCandidate: Codable, Equatable {
    var layout: PlanLayout
    var report: PlanReport
}

struct PlanSolveResult: Codable, Equatable {
    var status: PlanSolveStatus
    var candidates: [PlanCandidate]
    var message: String?
}

// MARK: - Ideen & Varianten (/v1/plan/concepts, /v1/plan/refine)

struct PlanUsage: Codable, Equatable {
    var inputTokens: Int
    var outputTokens: Int
    var provider: String
    var model: String

    /// „Verbrauch: 1.234 Tokens“ (Summe aus Ein- und Ausgabe).
    var displayText: String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "de_DE")
        let total = formatter.string(from: NSNumber(value: inputTokens + outputTokens)) ?? "\(inputTokens + outputTokens)"
        return "Verbrauch: \(total) Tokens"
    }
}

struct PlanFacadeWish: Codable, Equatable {
    var roomId: String
    /// "N", "E", "S" oder "W".
    var side: String
    var priority: String
}

/// Aussparung relativ zur Hülle (links oben der Hülle = 0/0).
struct PlanConceptRect: Codable, Equatable {
    var xMm: Int
    var yMm: Int
    var widthMm: Int
    var depthMm: Int
}

struct PlanConcept: Codable, Equatable {
    var title: String
    var idea: String
    var envelopeWidthMm: Int
    var envelopeDepthMm: Int
    var cutouts: [PlanConceptRect]
    var facade: [PlanFacadeWish]
    var relationships: [PlanRelationship]
}

struct PlanConceptResult: Codable, Equatable {
    var concept: PlanConcept
    var status: PlanSolveStatus
    var candidate: PlanCandidate?
    var message: String
    var envelope: PlanRect
    var cutouts: [PlanRect]
    /// Garten, Weg und Einfahrt passend zu diesem Grundriss (fehlt bei älteren Vorschlägen).
    var outdoor: PlanOutdoor?
    /// Geprüfte Wünsche und Architekten-Regeln (fehlt bei älteren Vorschlägen).
    var wishes: [PlanWishResult]?
}

/// Ein Wunsch als prüfbare Anforderung an den Entwurf.
struct PlanWish: Codable, Equatable, Identifiable {
    var id: String
    var kind: String
    var label: String
    var must: Bool
    /// Betroffene Raumtypen (`RoomType`).
    var rooms: [String] = []
    var others: [String] = []
}

/// Ergebnis der Prüfung eines Wunsches am fertigen Entwurf.
struct PlanWishResult: Codable, Equatable, Identifiable {
    var id: String
    var label: String
    var must: Bool
    /// nil = ließ sich an diesem Entwurf nicht prüfen.
    var met: Bool?
    var reason: String
    /// Feste Architekten-Regel (nicht selbst gewählt).
    var rule: Bool
}

/// Ein Gartenelement, wie die KI es sich wünscht (ohne Koordinaten).
struct PlanGardenElement: Codable, Equatable {
    var kind: String
    var name: String
    var size: String
    var side: String?
    var roomId: String?
}

/// Angaben zum Grundstück, damit der Server Haus und Garten zusammen plant.
struct PlanOutdoorBrief: Codable, Equatable {
    var streetSide: String
    var driveway: PlanRect?
    /// Baufenster: Darin darf der Server das Haus verschieben (fehlt = Haus bleibt, wo es ist).
    var buildable: PlanRect?
    /// Nur dann rückt der Server das Haus zur besten Lage; sonst bleibt es, wo es gesetzt wurde.
    var freePlacement: Bool?
    var maxSealedShare: Double
    var poolSize: String
    var wishes: [String]
    var style: String
    /// Himmelsrichtung (N/E/S/W), in der die Bauherren am liebsten draußen sitzen.
    var sun: String?
    var carport: Bool
    var kitchenView: Bool
    /// Beim Anpassen: Garten der gewählten Idee.
    var elements: [PlanGardenElement]?
    var hedges: [String]?
}

/// Außenanlagen eines Gesamtkonzepts.
struct PlanOutdoor: Codable, Equatable {
    var result: GardenResult
    var paths: [PlanRect]
    var driveway: PlanRect?
    /// Grundstücksseiten mit Hecke (`PlotSide`).
    var hedges: [String]
    /// Hinweise, wo Haus und Garten noch nicht zusammenpassen.
    var notes: [String]
    var elements: [PlanGardenElement]
    var hedgeDirections: [String]
}

struct PlanConceptsResponse: Codable, Equatable {
    var results: [PlanConceptResult]
    var dropped: [String]
    var usage: PlanUsage
}

struct PlanRefineResponse: Codable, Equatable {
    var concept: PlanConcept
    var explanation: String
    var envelope: PlanRect
    var cutouts: [PlanRect]
    var status: PlanSolveStatus
    var candidates: [PlanCandidate]
    var message: String
    var notes: [String]
    var usage: PlanUsage?
    /// Garten je Vorschlag (gleiche Reihenfolge wie `candidates`).
    var outdoors: [PlanOutdoor]?
    /// Geprüfte Wünsche je Vorschlag (gleiche Reihenfolge wie `candidates`).
    var wishes: [[PlanWishResult]]?
}
