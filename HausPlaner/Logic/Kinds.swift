import Foundation

/// Raumtypen im Grundriss. Der rawValue ist auch das Kürzel im KI-Austauschformat.
enum RoomType: String, CaseIterable, Codable, Identifiable {
    case living, kitchen, dining, bedroom, child, bath, wc, office, utility, storage, hallway, technical, stairs, garage, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .living: "Wohnen"
        case .kitchen: "Küche"
        case .dining: "Essen"
        case .bedroom: "Schlafen"
        case .child: "Kind"
        case .bath: "Bad"
        case .wc: "WC"
        case .office: "Arbeiten"
        case .utility: "Hauswirtschaft"
        case .storage: "Abstellraum"
        case .hallway: "Flur/Diele"
        case .technical: "Technik"
        case .stairs: "Treppe"
        case .garage: "Garage/Carport"
        case .other: "Sonstiges"
        }
    }

    /// Unbekannte Kürzel (z. B. aus einer KI-Antwort) landen bei `.other`.
    init(lenient raw: String) {
        self = RoomType(rawValue: raw.lowercased()) ?? .other
    }
}

/// Stellplatz am Haus: Garage oder Carport gehören als Raum zum Grundriss, zur Einfahrt hin.
enum ParkingChoice: String, CaseIterable, Identifiable {
    case none, carport, garage

    var id: String { rawValue }

    var label: String {
        switch self {
        case .none: "Keiner"
        case .carport: "Carport"
        case .garage: "Garage"
        }
    }

    /// Wunschgröße (m²) und Mindestbreite (m): Carport 3 × 6 m, Garage 3,5 × 6 m.
    var area: Double { self == .carport ? 18 : 21 }
    var minWidth: Double { self == .carport ? 3 : 3.5 }
    var outdoorKind: OutdoorKind { self == .carport ? .carport : .garage }
}

/// Grundform des Hauses von oben (Auswahl vor dem Erstellen der Vorschläge).
enum HouseShape: String, CaseIterable, Codable, Identifiable {
    case rectangle, l, u

    var id: String { rawValue }

    var label: String {
        switch self {
        case .rectangle: "Rechteck"
        case .l: "L-Form"
        case .u: "U-Form"
        }
    }
}

/// Flächen und Elemente außerhalb des Hauses.
enum OutdoorKind: String, CaseIterable, Codable, Identifiable {
    case lawn, terrace, driveway, carport, garage, parking, path, bed, shed, pool, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .lawn: "Rasen"
        case .terrace: "Terrasse"
        case .driveway: "Einfahrt"
        case .carport: "Carport"
        case .garage: "Garage"
        case .parking: "Stellplatz"
        case .path: "Weg"
        case .bed: "Beet"
        case .shed: "Gartenhaus"
        case .pool: "Pool"
        case .other: "Sonstiges"
        }
    }

    /// Zählt die Fläche als versiegelt (wichtig für Bebauungsplan und Regenwasser)?
    var isSealed: Bool {
        switch self {
        case .terrace, .driveway, .carport, .garage, .parking, .path, .shed, .pool: true
        case .lawn, .bed, .other: false
        }
    }

    /// Platzhalter-Richtwert in € pro m². Nur Startwert, wird im Projekt
    /// durch eigene Recherche oder Angebote überschrieben.
    var placeholderCostPerSquareMeter: Double {
        switch self {
        case .lawn: 10
        case .terrace: 120
        case .driveway: 90
        case .carport: 400
        case .garage: 700
        case .parking: 80
        case .path: 80
        case .bed: 40
        case .shed: 300
        case .pool: 1200
        case .other: 0
        }
    }

    init(lenient raw: String) {
        self = OutdoorKind(rawValue: raw.lowercased()) ?? .other
    }
}

/// Budget-Kategorien. Welche davon zählen, wählt man pro Projekt aus.
enum BudgetCategory: String, CaseIterable, Codable, Identifiable {
    case house, plot, outdoor, interior, sideCosts, other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .house: "Haus"
        case .plot: "Grundstück"
        case .outdoor: "Außenanlagen"
        case .interior: "Einrichtung"
        case .sideCosts: "Nebenkosten"
        case .other: "Sonstiges"
        }
    }
}

/// Wie belastbar ist ein Kostenwert?
enum CostStatus: String, CaseIterable, Codable, Identifiable {
    case estimate, aiEstimate, quote, ordered, paid

    var id: String { rawValue }

    var label: String {
        switch self {
        case .estimate: "Schätzung"
        case .aiEstimate: "KI-Schätzung"
        case .quote: "Angebot"
        case .ordered: "Beauftragt"
        case .paid: "Bezahlt"
        }
    }
}

/// Hausseite mit der Haustür, von der Straße aus gesehen.
enum EntranceSide: String, CaseIterable, Identifiable {
    case street, left, right, back, any

    var id: String { rawValue }

    var label: String {
        switch self {
        case .street: "Zur Straße"
        case .left: "Links"
        case .right: "Rechts"
        case .back: "Hinten"
        case .any: "Egal"
        }
    }

    /// Seite auf dem Plan. „Links“ und „rechts“ gelten für jemanden, der von der Straße aufs Haus schaut.
    func planSide(street: PlotSide) -> PlotSide? {
        let order: [PlotSide] = [.top, .right, .bottom, .left]
        guard let index = order.firstIndex(of: street) else { return nil }
        switch self {
        case .street: return street
        case .back: return order[(index + 2) % 4]
        case .left: return order[(index + 1) % 4]
        case .right: return order[(index + 3) % 4]
        case .any: return nil
        }
    }
}
