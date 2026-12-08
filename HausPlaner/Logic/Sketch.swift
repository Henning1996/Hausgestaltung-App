import Foundation

/// Die Seite eines Raums, an die ein anderer andockt. `top` heißt kleineres y.
enum SketchSide: String, Codable {
    case top, right, bottom, left
}

/// Ein Raum, der an einer Seite eines anderen Raums hängt.
struct SketchDock: Codable, Equatable {
    var roomID: String
    var parentID: String
    var side: SketchSide
}

/// Die grobe Skizze des Erdgeschosses: wer wo andockt und wie groß die Räume sein sollen.
struct Sketch: Codable, Equatable {
    var docks: [SketchDock] = []
    /// Größenstufe je Raum: −1, 0, +1; fehlend = 0.
    var sizeSteps: [String: Int] = [:]

    init(docks: [SketchDock] = [], sizeSteps: [String: Int] = [:]) {
        self.docks = docks
        self.sizeSteps = sizeSteps
    }

    /// Fehlende Felder gelten als leer, damit ältere oder unvollständige Daten lesbar bleiben.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        docks = try container.decodeIfPresent([SketchDock].self, forKey: .docks) ?? []
        sizeSteps = try container.decodeIfPresent([String: Int].self, forKey: .sizeSteps) ?? [:]
    }
}

/// Was die Skizze von einem Raum wissen muss.
struct SketchRoomInfo {
    let id: String
    let name: String
    let type: RoomType
    /// Fläche in m².
    let area: Double
}

/// Ein Kästchen der Skizze in Millimetern. x nach rechts, y nach unten.
struct SketchCell: Equatable {
    let roomID: String
    let x, y, width, depth: Int
}

/// Reine Rechenlogik der Skizze (Raster 500 mm), ohne Oberfläche und ohne Speicher.
enum SketchLogic {
    static let grid = 500
    static let minSide = 1500
    /// Mindestlänge einer gemeinsamen Kante (Tür bzw. Fenster).
    static let minEdge = 1000

    static func factor(step: Int) -> Double {
        switch step {
        case ..<0: 0.8
        case 0: 1.0
        default: 1.25
        }
    }

    private static func snapped(_ value: Double) -> Int {
        max(minSide, Int((value / Double(grid)).rounded()) * grid)
    }

    static func size(area: Double, step: Int) -> (width: Int, depth: Int) {
        // Kaputte Flächen (nicht endlich oder negativ) ergeben das kleinste Kästchen statt eines Absturzes.
        let mm2 = area.isFinite ? max(area, 0) * factor(step: step) * 1_000_000 : 0
        let width = snapped(mm2.squareRoot())
        let depth = snapped(mm2 / Double(width))
        return (width, depth)
    }

    // MARK: Kästchen

    static func cells(_ sketch: Sketch, rooms: [SketchRoomInfo], rootID: String) -> [SketchCell] {
        let byID = Dictionary(rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func box(_ id: String, x: Int, y: Int) -> SketchCell? {
            guard let room = byID[id] else { return nil }
            let s = size(area: room.area, step: sketch.sizeSteps[id] ?? 0)
            return SketchCell(roomID: id, x: x, y: y, width: s.width, depth: s.depth)
        }
        guard let root = box(rootID, x: 0, y: 0) else { return [] }
        var placed = [root]
        for dock in sketch.docks {
            guard !placed.contains(where: { $0.roomID == dock.roomID }),
                  let parent = placed.first(where: { $0.roomID == dock.parentID }),
                  let own = box(dock.roomID, x: 0, y: 0) else { continue }
            if let cell = position(own, at: dock.side, of: parent, among: placed) {
                placed.append(cell)
            }
        }
        return placed
    }

    /// Die erste freie Stelle entlang der Seite: erst bündig mit dem Seitenanfang und weiter nach hinten
    /// (0, +500 … Elternlänge − 1000), nur wenn dort nichts passt auch davor (−500 … −(eigene Länge − 1000)).
    private static func position(_ own: SketchCell, at side: SketchSide, of parent: SketchCell, among placed: [SketchCell]) -> SketchCell? {
        let horizontal = side == .top || side == .bottom
        let ownLength = horizontal ? own.width : own.depth
        let parentLength = horizontal ? parent.width : parent.depth
        let forward = Array(stride(from: 0, through: parentLength - minEdge, by: grid))
        let backward = Array(stride(from: -grid, through: -(ownLength - minEdge), by: -grid))
        for offset in forward + backward {
            let x: Int, y: Int
            switch side {
            case .top: x = parent.x + offset; y = parent.y - own.depth
            case .bottom: x = parent.x + offset; y = parent.y + parent.depth
            case .left: x = parent.x - own.width; y = parent.y + offset
            case .right: x = parent.x + parent.width; y = parent.y + offset
            }
            let candidate = SketchCell(roomID: own.roomID, x: x, y: y, width: own.width, depth: own.depth)
            if !placed.contains(where: { overlaps($0, candidate) }) { return candidate }
        }
        return nil
    }

    private static func overlaps(_ a: SketchCell, _ b: SketchCell) -> Bool {
        a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.depth && b.y < a.y + a.depth
    }

    // MARK: Ändern

    /// Ob der Raum an dieser Seite andocken kann. Ein bisheriges Andocken des Raums samt
    /// allem, was daran hängt, bleibt dabei außen vor (es würde mit ihm weichen).
    /// An der Haustür-Seite der Diele (`frontDoor`) liegt nie ein Raum: Dort muss die Diele an die Außenwand.
    static func canDock(_ roomID: String, to parentID: String, side: SketchSide, in sketch: Sketch, rooms: [SketchRoomInfo], rootID: String,
                        frontDoor: SketchSide? = nil) -> Bool {
        guard roomID != rootID, roomID != parentID else { return false }
        if parentID == rootID, side == frontDoor { return false }
        var trial = removing(roomID, from: sketch)
        trial.docks.append(SketchDock(roomID: roomID, parentID: parentID, side: side))
        return cells(trial, rooms: rooms, rootID: rootID).contains { $0.roomID == roomID }
    }

    /// Alle Räume, die direkt oder über Ketten an diesem Raum hängen, in Reihenfolge der Docks.
    static func dependants(of roomID: String, in sketch: Sketch) -> [String] {
        var result: [String] = []
        var parents: Set<String> = [roomID]
        var changed = true
        while changed {
            changed = false
            for dock in sketch.docks where parents.contains(dock.parentID) && !parents.contains(dock.roomID) {
                parents.insert(dock.roomID)
                changed = true
            }
        }
        for dock in sketch.docks where parents.contains(dock.roomID) && dock.roomID != roomID && !result.contains(dock.roomID) {
            result.append(dock.roomID)
        }
        return result
    }

    static func removing(_ roomID: String, from sketch: Sketch) -> Sketch {
        let gone = Set([roomID] + dependants(of: roomID, in: sketch))
        var result = sketch
        result.docks.removeAll { gone.contains($0.roomID) }
        return result
    }

    /// Wirft Docks (und Größenstufen) von Räumen weg, die es nicht mehr gibt, samt allem, was daran hängt.
    /// Ebenso ein Dock an der Haustür-Seite der Diele (etwa wenn die Haustür später umgezogen ist).
    static func pruned(_ sketch: Sketch, rooms: [SketchRoomInfo], rootID: String, frontDoor: SketchSide? = nil) -> Sketch {
        let known = Set(rooms.map(\.id))
        var result = sketch
        result.docks.removeAll { $0.roomID == rootID || ($0.parentID == rootID && $0.side == frontDoor) }
        var changed = true
        while changed {
            changed = false
            var reachable: Set<String> = known.contains(rootID) ? [rootID] : []
            for dock in result.docks where known.contains(dock.roomID) && reachable.contains(dock.parentID) {
                reachable.insert(dock.roomID)
            }
            let before = result.docks.count
            result.docks.removeAll { !reachable.contains($0.roomID) || !reachable.contains($0.parentID) }
            changed = result.docks.count != before
        }
        result.sizeSteps = result.sizeSteps.filter { known.contains($0.key) }
        return result
    }

    // MARK: Hinweise

    static func warnings(cells: [SketchCell], rooms: [SketchRoomInfo], rootID: String) -> [String: String] {
        let types = Dictionary(rooms.map { ($0.id, $0.type) }, uniquingKeysWith: { first, _ in first })
        var result: [String: String] = [:]
        for cell in cells {
            guard let type = types[cell.roomID] else { continue }
            if type == .wc {
                let touchesHallway = cells.contains { other in
                    other.roomID != cell.roomID && types[other.roomID] == .hallway && sharedEdge(cell, other) >= minEdge
                }
                if !touchesHallway { result[cell.roomID] = "Das Gäste-WC gehört an die Diele." }
            } else if livingTypes.contains(type), !hasFreeOuterEdge(cell, among: cells) {
                result[cell.roomID] = "Dieser Raum bekäme kein Fenster."
            }
        }
        return result
    }

    private static let livingTypes: Set<RoomType> = [.living, .dining, .kitchen, .office, .bedroom, .child]

    /// Länge der gemeinsamen Kante zweier Kästchen (0, wenn sie sich nicht berühren).
    private static func sharedEdge(_ a: SketchCell, _ b: SketchCell) -> Int {
        func span(_ a0: Int, _ a1: Int, _ b0: Int, _ b1: Int) -> Int { max(0, min(a1, b1) - max(a0, b0)) }
        if a.x + a.width == b.x || b.x + b.width == a.x { return span(a.y, a.y + a.depth, b.y, b.y + b.depth) }
        if a.y + a.depth == b.y || b.y + b.depth == a.y { return span(a.x, a.x + a.width, b.x, b.x + b.width) }
        return 0
    }

    /// Ob mindestens eine Seite ein zusammenhängendes Stück von ≥ 1000 mm hat, an das kein anderes Kästchen grenzt.
    private static func hasFreeOuterEdge(_ cell: SketchCell, among cells: [SketchCell]) -> Bool {
        let others = cells.filter { $0.roomID != cell.roomID }
        // (Seitenanfang, Seitenende, grenzende Abschnitte) je Seite
        let sides: [(Int, Int, [(Int, Int)])] = [
            (cell.x, cell.x + cell.width, others.filter { $0.y + $0.depth == cell.y }.map { ($0.x, $0.x + $0.width) }),
            (cell.x, cell.x + cell.width, others.filter { $0.y == cell.y + cell.depth }.map { ($0.x, $0.x + $0.width) }),
            (cell.y, cell.y + cell.depth, others.filter { $0.x + $0.width == cell.x }.map { ($0.y, $0.y + $0.depth) }),
            (cell.y, cell.y + cell.depth, others.filter { $0.x == cell.x + cell.width }.map { ($0.y, $0.y + $0.depth) }),
        ]
        for (start, end, blocked) in sides {
            var cursor = start
            let inside = blocked
                .map { (max($0.0, start), min($0.1, end)) }
                .filter { $0.0 < $0.1 }
            for block in inside.sorted(by: { $0.0 < $1.0 }) {
                if block.0 - cursor >= minEdge { return true }
                cursor = max(cursor, block.1)
            }
            if end - cursor >= minEdge { return true }
        }
        return false
    }
}
