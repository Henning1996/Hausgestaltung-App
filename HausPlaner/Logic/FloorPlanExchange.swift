import Foundation

/// Austauschformat zwischen App und KI (ChatGPT, Claude, später eigener Server).
///
/// Alle Maße in Metern. Ursprung (0, 0) ist die linke obere Ecke des Grundstücks,
/// x wächst nach rechts (Osten, wenn Norden oben ist), y nach unten.
struct FloorPlanExchange: Codable, Equatable {
    struct RoomDTO: Codable, Equatable {
        var name: String
        var type: String
        var x: Double
        var y: Double
        var width: Double
        var depth: Double
        var floor: Int?
    }

    struct OutdoorDTO: Codable, Equatable {
        var name: String?
        var kind: String
        var x: Double
        var y: Double
        var width: Double
        var depth: Double
    }

    var rooms: [RoomDTO]
    var outdoor: [OutdoorDTO]?
    var notes: String?
}

enum FloorPlanImportError: LocalizedError, Equatable {
    case noJSONFound
    case invalidJSON(String)
    case emptyPlan
    case invalidMeasure(String)

    var errorDescription: String? {
        switch self {
        case .noJSONFound:
            "In der eingefügten Antwort wurde kein JSON-Block gefunden."
        case .invalidJSON(let detail):
            "Das JSON passt nicht zum erwarteten Format: \(detail)"
        case .emptyPlan:
            "Die Antwort enthält keine Räume."
        case .invalidMeasure(let name):
            "„\(name)“ hat eine ungültige Größe (Breite und Tiefe müssen größer als 0 sein)."
        }
    }
}

enum FloorPlanImporter {
    /// Liest einen Grundriss aus einer KI-Antwort. Die Antwort darf Fließtext
    /// enthalten; genutzt wird der erste ```json-Block oder sonst der Bereich
    /// von der ersten `{` bis zur letzten `}`.
    static func parse(_ text: String) throws -> FloorPlanExchange {
        guard let json = extractJSON(from: text) else { throw FloorPlanImportError.noJSONFound }
        let plan: FloorPlanExchange
        do {
            plan = try JSONDecoder().decode(FloorPlanExchange.self, from: Data(json.utf8))
        } catch let DecodingError.keyNotFound(key, _) {
            throw FloorPlanImportError.invalidJSON("Feld „\(key.stringValue)“ fehlt.")
        } catch let DecodingError.typeMismatch(_, context) {
            let path = context.codingPath.map(\.stringValue).joined(separator: ".")
            throw FloorPlanImportError.invalidJSON("Falscher Typ bei „\(path)“.")
        } catch {
            throw FloorPlanImportError.invalidJSON(error.localizedDescription)
        }
        guard !plan.rooms.isEmpty else { throw FloorPlanImportError.emptyPlan }
        for room in plan.rooms where room.width <= 0 || room.depth <= 0 {
            throw FloorPlanImportError.invalidMeasure(room.name)
        }
        for area in plan.outdoor ?? [] where area.width <= 0 || area.depth <= 0 {
            throw FloorPlanImportError.invalidMeasure(area.name ?? area.kind)
        }
        return plan
    }

    static func extractJSON(from text: String) -> String? {
        if let fenceStart = text.range(of: "```json") {
            let rest = text[fenceStart.upperBound...]
            if let fenceEnd = rest.range(of: "```") {
                return String(rest[..<fenceEnd.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard let first = text.firstIndex(of: "{"), let last = text.lastIndex(of: "}"), first < last else {
            return nil
        }
        return String(text[first...last])
    }

    static func encode(_ plan: FloorPlanExchange) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(plan) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
