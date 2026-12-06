import Foundation

// Datenformat der Schnittstelle /v1/site/concepts (Grundstückskonzepte). Maße in Millimetern.

struct GardenHouseRoom: Codable, Equatable {
    var id: String
    var name: String
    var type: String
    var xMm: Int
    var yMm: Int
    var widthMm: Int
    var depthMm: Int
}

struct GardenSite: Codable, Equatable {
    var plot: PlanPlot
    var streetSide: String
    var house: [GardenHouseRoom]
    var driveway: PlanRect?
    var maxSealedShare: Double
    var poolSize: String
}

struct GardenPlaced: Codable, Equatable {
    var kind: String
    var name: String
    var rect: PlanRect
}

struct GardenMetrics: Codable, Equatable {
    var sealedM2: Double
    var sealedShare: Double
    var greenM2: Double
    var maxSealedShare: Double
    var sealedOk: Bool
}

struct GardenResult: Codable, Equatable {
    var placed: [GardenPlaced]
    /// Namen der Flächen, für die kein Platz war.
    var unplaced: [String]
    var notes: [String]
    var metrics: GardenMetrics
}

struct GardenPlant: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var botanical: String
    var type: String
    var location: String
    var heightM: String
    var care: String
    var native: Bool
    var note: String
}

struct GardenConcept: Codable, Equatable {
    var title: String
    var idea: String
    var result: GardenResult
    /// Grundstücksseiten mit Hecke (`PlotSide`).
    var hedges: [String]
    var plants: [GardenPlant]
    var tips: [String]
}

struct GardenResponse: Codable, Equatable {
    var concepts: [GardenConcept]
    var dropped: [String]
    var usage: PlanUsage
}

struct GardenRequestBody: Encodable {
    var site: GardenSite
    var wishes: [String]
    var style: String
    var notes: String
    var count: Int
    var provider: String?
}
