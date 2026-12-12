import CoreGraphics
import SwiftData
import Foundation

/// Grundriss-Übersicht der Startseite: Räume eines Geschosses als Rechtecke, die Haustür, Partner-Räume.
enum PlanOverview {
    struct Box: Equatable, Identifiable {
        let id: String
        let name: String
        let type: RoomType
        /// Lage in Metern, relativ zur linken oberen Ecke des Geschosses.
        let rect: CGRect
        let programID: String?

        /// „29,3 m²“ – gleich gerundet wie in `dimensions`.
        var areaText: String {
            Double(rect.width * rect.height).formatted(.number.precision(.fractionLength(0...1)).locale(Locale(identifier: "de_DE"))) + " m²"
        }

        /// „6,00 × 5,00 m · 30,0 m²“
        var dimensions: String {
            let w = Double(rect.width).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "de_DE")))
            let d = Double(rect.height).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "de_DE")))
            let a = Double(rect.width * rect.height).formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "de_DE")))
            return "\(w) × \(d) m · \(a) m²"
        }
    }

    struct Floor: Equatable {
        var boxes: [Box]
        /// Größe des Geschosses (Meter).
        var size: CGSize
        /// Haustür relativ zum Geschoss: Mitte, Breite, waagerecht?
        var entrance: (center: CGPoint, width: CGFloat, horizontal: Bool)?

        static func == (a: Floor, b: Floor) -> Bool {
            a.boxes == b.boxes && a.size == b.size && a.entrance?.center == b.entrance?.center
        }
    }

    struct RoomInput {
        var id: String
        var name: String
        var type: RoomType
        var rect: CGRect
        var floor: Int
        var programID: String?
    }

    struct EntranceInput {
        var center: CGPoint
        var width: CGFloat
        var horizontal: Bool
        var floor: Int
    }

    /// Räume eines Geschosses ohne Treppe-Platzhalter; Koordinaten auf die Hausecke verschoben.
    static func floor(_ floor: Int, rooms: [RoomInput], entrance: EntranceInput?) -> Floor {
        let onFloor = rooms.filter { $0.floor == floor }
        guard let first = onFloor.first else { return Floor(boxes: [], size: .zero, entrance: nil) }
        let bounds = onFloor.dropFirst().reduce(first.rect) { $0.union($1.rect) }
        let boxes = onFloor
            .sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
            .map { Box(id: $0.id, name: $0.name, type: $0.type,
                       rect: $0.rect.offsetBy(dx: -bounds.minX, dy: -bounds.minY), programID: $0.programID) }
        var door: (CGPoint, CGFloat, Bool)?
        if let entrance, entrance.floor == floor {
            door = (CGPoint(x: entrance.center.x - bounds.minX, y: entrance.center.y - bounds.minY), entrance.width, entrance.horizontal)
        }
        return Floor(boxes: boxes, size: bounds.size, entrance: door)
    }

    /// Zuerst gewählter Raum: Wohnen, sonst der größte.
    static func defaultSelection(_ boxes: [Box]) -> Box? {
        boxes.first(where: { $0.type == .living }) ?? boxes.max { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
    }

    /// Raum, der offen mit diesem verbunden ist (laut Raumverbindungen).
    static func openPartner(of box: Box, in boxes: [Box], links: [(String, String, Bool)]) -> Box? {
        guard let id = box.programID else { return nil }
        for (a, b, open) in links where open && (a == id || b == id) {
            let other = a == id ? b : a
            if let partner = boxes.first(where: { $0.programID == other }) { return partner }
        }
        return nil
    }
}

extension Variant {
    /// Eingabe für `PlanOverview` aus den gespeicherten Räumen und Öffnungen.
    func overview(floor: Int) -> PlanOverview.Floor {
        let rooms = (rooms ?? []).filter { $0.type != .garage }.map {
            PlanOverview.RoomInput(id: "\($0.floor)|\($0.name)|\($0.x)|\($0.y)", name: $0.name, type: $0.type,
                                   rect: CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth),
                                   floor: $0.floor, programID: $0.programID)
        }
        let entrance = (openings ?? []).first { $0.kind == .entrance }.map {
            PlanOverview.EntranceInput(center: CGPoint(x: $0.x, y: $0.y), width: CGFloat($0.width),
                                       horizontal: $0.axis == .horizontal, floor: $0.floor)
        }
        return PlanOverview.floor(floor, rooms: rooms, entrance: entrance)
    }

    var hasUpperFloor: Bool { (rooms ?? []).contains { $0.floor > 0 } }
}
