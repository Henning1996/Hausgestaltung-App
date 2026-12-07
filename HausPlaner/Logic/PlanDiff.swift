import Foundation

/// Vorher-Nachher: Was hat sich zwischen zwei Grundrissen geändert?
enum PlanDiff {
    enum Change: Equatable {
        case added
        case removed
        /// Gleiche Größe, andere Stelle im Haus.
        case moved
        /// Größe geändert (Differenz in m², positiv = größer); `moved` sagt, ob der Raum auch woanders liegt.
        case resized(deltaM2: Double, moved: Bool)
    }

    struct Entry: Equatable, Identifiable {
        let roomID: String
        /// Geschoss im neuen Grundriss (bei entfernten Räumen im alten).
        let storey: Int
        let change: Change
        var id: String { roomID }
    }

    /// Ab dieser Verschiebung (mm) gilt ein Raum als versetzt.
    static let moveToleranceMm = 250
    /// Ab dieser Differenz (m²) gilt ein Raum als größer oder kleiner.
    static let areaToleranceM2 = 0.5

    /// Änderungen von `before` zu `after`. Lage wird relativ zur linken oberen Ecke des Hauses verglichen,
    /// damit ein nur verschobenes Haus nicht jeden Raum als „versetzt“ meldet.
    static func entries(before: PlanLayout, after: PlanLayout) -> [Entry] {
        let old = Dictionary(before.rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let oldOrigin = origin(of: before), newOrigin = origin(of: after)
        var result: [Entry] = []
        var seen = Set<String>()
        for room in after.rooms where seen.insert(room.id).inserted {
            guard let was = old[room.id] else {
                result.append(Entry(roomID: room.id, storey: room.storey, change: .added))
                continue
            }
            let delta = area(room) - area(was)
            let moved = was.storey != room.storey
                || abs((room.xMm - newOrigin.x) - (was.xMm - oldOrigin.x)) >= moveToleranceMm
                || abs((room.yMm - newOrigin.y) - (was.yMm - oldOrigin.y)) >= moveToleranceMm
            if abs(delta) >= areaToleranceM2 {
                result.append(Entry(roomID: room.id, storey: room.storey, change: .resized(deltaM2: delta, moved: moved)))
            } else if moved || abs(room.widthMm - was.widthMm) >= moveToleranceMm {
                result.append(Entry(roomID: room.id, storey: room.storey, change: .moved))
            }
        }
        for room in before.rooms where !seen.contains(room.id) {
            seen.insert(room.id)
            result.append(Entry(roomID: room.id, storey: room.storey, change: .removed))
        }
        return result
    }

    /// Räume, die im alten bzw. neuen Bild markiert werden.
    static func highlighted(_ entries: [Entry], inBefore: Bool) -> Set<String> {
        Set(entries.filter { inBefore ? $0.change != .added : $0.change != .removed }.map(\.roomID))
    }

    static func text(for entry: Entry, name: String) -> String {
        switch entry.change {
        case .added: return "\(name): neu"
        case .removed: return "\(name): entfernt"
        case .moved: return "\(name): liegt woanders"
        case .resized(let delta, let moved):
            let amount = abs(delta).formatted(.number.precision(.fractionLength(0...1)))
            return "\(name): \(amount) m² \(delta > 0 ? "größer" : "kleiner")" + (moved ? ", liegt woanders" : "")
        }
    }

    private static func area(_ room: PlanPlacedRoom) -> Double {
        Double(room.widthMm) * Double(room.depthMm) / 1_000_000
    }

    private static func origin(of layout: PlanLayout) -> (x: Int, y: Int) {
        let ground = layout.rooms.filter { $0.storey == 0 }
        let rooms = ground.isEmpty ? layout.rooms : ground
        return (rooms.map(\.xMm).min() ?? 0, rooms.map(\.yMm).min() ?? 0)
    }
}
