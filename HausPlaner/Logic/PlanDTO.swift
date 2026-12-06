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
