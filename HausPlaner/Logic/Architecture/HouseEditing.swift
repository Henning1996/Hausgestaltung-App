import CoreGraphics
import Foundation

/// Ein Raum beim Bearbeiten: Rechteck in Metern, gesperrte Räume ändern sich nicht.
struct EditRoom: Equatable {
    var rect: CGRect
    var locked = false
}

/// Reine Rechenlogik des Editors: Das Haus bleibt ein zusammenhängender Körper.
/// Gezogen werden Wände (beide Nachbarn ändern sich), nicht einzelne Kästchen.
enum HouseEditing {
    /// Raster für Wände und Flächen.
    static let grid: CGFloat = 0.25
    /// Kleinste Raumbreite beim Ziehen.
    static let minRoom: CGFloat = 1.0
    /// Kanten, die näher beieinander liegen, gelten als dieselbe Linie.
    static let eps: CGFloat = 0.02
    /// So nah an einer anderen Kante rastet eine Wand dort ein.
    static let snapDistance: CGFloat = 0.15

    /// Ein ziehbares Wandstück: alle Raumkanten, die auf einer Linie zusammenhängen.
    struct Wall: Equatable {
        /// `.vertical`: Linie bei x = `coord`; `.horizontal`: Linie bei y = `coord`.
        var axis: Axis
        var coord: CGFloat
        var lo: CGFloat
        var hi: CGFloat
        /// Räume links bzw. oberhalb der Linie (ihre rechte/untere Kante liegt darauf).
        var before: [Int]
        /// Räume rechts bzw. unterhalb der Linie.
        var after: [Int]

        var rooms: [Int] { before + after }
    }

    private static func span(_ r: CGRect, along axis: Axis) -> (lo: CGFloat, hi: CGFloat) {
        axis == .vertical ? (r.minY, r.maxY) : (r.minX, r.maxX)
    }

    private static func edges(_ r: CGRect, across axis: Axis) -> (min: CGFloat, max: CGFloat) {
        axis == .vertical ? (r.minX, r.maxX) : (r.minY, r.maxY)
    }

    /// Alle ziehbaren Wandstücke der Räume eines Geschosses.
    static func walls(_ rooms: [EditRoom]) -> [Wall] {
        struct Entry { var coord: CGFloat; var lo: CGFloat; var hi: CGFloat; var room: Int; var isBefore: Bool }
        var result: [Wall] = []
        for axis in [Axis.vertical, .horizontal] {
            var entries: [Entry] = []
            for (i, room) in rooms.enumerated() where room.rect.width > 0 && room.rect.height > 0 {
                let s = span(room.rect, along: axis), e = edges(room.rect, across: axis)
                entries.append(Entry(coord: e.min, lo: s.lo, hi: s.hi, room: i, isBefore: false))
                entries.append(Entry(coord: e.max, lo: s.lo, hi: s.hi, room: i, isBefore: true))
            }
            entries.sort { ($0.coord, $0.lo) < ($1.coord, $1.lo) }
            var index = 0
            while index < entries.count {
                var line = [entries[index]]
                var next = index + 1
                while next < entries.count, entries[next].coord - line[0].coord <= eps {
                    line.append(entries[next])
                    next += 1
                }
                index = next
                line.sort { $0.lo < $1.lo }
                var group: [Entry] = []
                var groupHi: CGFloat = 0
                func flush() {
                    guard let first = group.first else { return }
                    let wall = Wall(axis: axis, coord: first.coord, lo: group.map(\.lo).min() ?? first.lo, hi: groupHi,
                                    before: group.filter(\.isBefore).map(\.room).sorted(),
                                    after: group.filter { !$0.isBefore }.map(\.room).sorted())
                    // Eine gerade Fassade aus mehreren Räumen ist ein Stück: Sie wird als Ganzes gezogen.
                    if let last = result.last, last.axis == axis, abs(last.coord - wall.coord) <= eps, abs(last.hi - wall.lo) <= eps,
                       (last.before.isEmpty && wall.before.isEmpty) || (last.after.isEmpty && wall.after.isEmpty) {
                        result[result.count - 1].hi = wall.hi
                        result[result.count - 1].before = (last.before + wall.before).sorted()
                        result[result.count - 1].after = (last.after + wall.after).sorted()
                    } else {
                        result.append(wall)
                    }
                }
                for entry in line {
                    if group.isEmpty || entry.lo < groupHi - eps {
                        group.append(entry)
                        groupHi = group.count == 1 ? entry.hi : max(groupHi, entry.hi)
                    } else {
                        flush()
                        group = [entry]
                        groupHi = entry.hi
                    }
                }
                flush()
            }
        }
        return result
    }

    /// Wohin die Wand höchstens darf: Nachbarn bleiben mindestens `minRoom` breit, nichts überlappt,
    /// alles bleibt auf dem Grundstück. `nil`, wenn ein beteiligter Raum gesperrt ist oder kein Platz bleibt.
    static func range(of wall: Wall, rooms: [EditRoom], plot: CGSize) -> ClosedRange<CGFloat>? {
        guard !wall.rooms.contains(where: { rooms[$0].locked }) else { return nil }
        var lower: CGFloat = 0
        var upper: CGFloat = wall.axis == .vertical ? plot.width : plot.height
        for i in wall.before { lower = max(lower, edges(rooms[i].rect, across: wall.axis).min + minRoom) }
        for i in wall.after { upper = min(upper, edges(rooms[i].rect, across: wall.axis).max - minRoom) }
        let moving = Set(wall.rooms)
        for (j, other) in rooms.enumerated() where !moving.contains(j) {
            let os = span(other.rect, along: wall.axis), oe = edges(other.rect, across: wall.axis)
            func faces(_ list: [Int]) -> Bool {
                list.contains { i in
                    let s = span(rooms[i].rect, along: wall.axis)
                    return min(s.hi, os.hi) - max(s.lo, os.lo) > eps
                }
            }
            // Räume hinter der Linie wachsen nach vorn und dürfen dort nichts überdecken – und umgekehrt.
            if oe.max <= wall.coord + eps, faces(wall.after) { lower = max(lower, oe.max) }
            if oe.min >= wall.coord - eps, faces(wall.before) { upper = min(upper, oe.min) }
        }
        return lower <= upper ? lower...upper : nil
    }

    /// Rastet ein: zuerst an Kanten anderer Räume in der Nähe, sonst im 25-cm-Raster.
    static func snapped(_ raw: CGFloat, wall: Wall, rooms: [EditRoom], range: ClosedRange<CGFloat>) -> CGFloat {
        let moving = Set(wall.rooms)
        var best: CGFloat?
        for (j, other) in rooms.enumerated() where !moving.contains(j) {
            let e = edges(other.rect, across: wall.axis)
            for candidate in [e.min, e.max] where range.contains(candidate) && abs(candidate - raw) <= snapDistance {
                if best == nil || abs(candidate - raw) < abs(best! - raw) { best = candidate }
            }
        }
        if let best { return best }
        let onGrid = (raw / grid).rounded() * grid
        if range.contains(onGrid) { return onGrid }
        return min(max(raw, range.lowerBound), range.upperBound)
    }

    /// Räume nach dem Verschieben der Wand auf `coord`: Die einen wachsen, die anderen schrumpfen.
    static func moved(_ wall: Wall, to coord: CGFloat, rooms: [EditRoom]) -> [EditRoom] {
        var out = rooms
        for i in wall.before {
            let r = rooms[i].rect
            out[i].rect = wall.axis == .vertical
                ? CGRect(x: r.minX, y: r.minY, width: coord - r.minX, height: r.height)
                : CGRect(x: r.minX, y: r.minY, width: r.width, height: coord - r.minY)
        }
        for i in wall.after {
            let r = rooms[i].rect
            out[i].rect = wall.axis == .vertical
                ? CGRect(x: coord, y: r.minY, width: r.maxX - coord, height: r.height)
                : CGRect(x: r.minX, y: coord, width: r.width, height: r.maxY - coord)
        }
        return out
    }

    /// Zwei Räume tauschen ihre Plätze. `nil`, wenn einer gesperrt ist.
    static func swapped(_ a: Int, _ b: Int, rooms: [EditRoom]) -> [EditRoom]? {
        guard a != b, rooms.indices.contains(a), rooms.indices.contains(b), !rooms[a].locked, !rooms[b].locked else { return nil }
        var out = rooms
        out[a].rect = rooms[b].rect
        out[b].rect = rooms[a].rect
        return out
    }

    /// Teilt einen Raum quer zur längeren Seite in zwei. `nil`, wenn ein Teil zu schmal würde.
    static func split(_ rect: CGRect) -> (CGRect, CGRect)? {
        if rect.width >= rect.height {
            let cut = ((rect.midX / grid).rounded() * grid)
            guard cut - rect.minX >= minRoom, rect.maxX - cut >= minRoom else { return nil }
            return (CGRect(x: rect.minX, y: rect.minY, width: cut - rect.minX, height: rect.height),
                    CGRect(x: cut, y: rect.minY, width: rect.maxX - cut, height: rect.height))
        }
        let cut = ((rect.midY / grid).rounded() * grid)
        guard cut - rect.minY >= minRoom, rect.maxY - cut >= minRoom else { return nil }
        return (CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: cut - rect.minY),
                CGRect(x: rect.minX, y: cut, width: rect.width, height: rect.maxY - cut))
    }

    /// Umriss-Rechteck aller Räume (`nil` ohne Räume).
    static func bounds(_ rects: [CGRect]) -> CGRect? {
        guard let first = rects.first else { return nil }
        return rects.dropFirst().reduce(first) { $0.union($1) }
    }

    /// Platz für einen neuen Raum direkt am Haus: rechts, unten, links, oben – sonst Grundstücksmitte.
    static func attachSpot(size: CGSize, rooms: [CGRect], plot: CGSize) -> CGRect {
        let plotRect = CGRect(origin: .zero, size: plot)
        func snap(_ v: CGFloat) -> CGFloat { (v / grid).rounded() * grid }
        guard let b = bounds(rooms) else {
            return CGRect(x: snap((plot.width - size.width) / 2), y: snap((plot.height - size.height) / 2),
                          width: size.width, height: size.height)
        }
        let spots = [CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.minX, y: b.maxY),
                     CGPoint(x: b.minX - size.width, y: b.minY), CGPoint(x: b.minX, y: b.minY - size.height)]
        for spot in spots {
            let rect = CGRect(origin: spot, size: size)
            let free = !rooms.contains { $0.insetBy(dx: eps, dy: eps).intersects(rect) }
            if plotRect.insetBy(dx: -eps, dy: -eps).contains(rect), free { return rect }
        }
        return CGRect(x: snap((plot.width - size.width) / 2), y: snap((plot.height - size.height) / 2),
                      width: size.width, height: size.height)
    }

    /// Verschiebung des ganzen Hauses: im Raster, das Haus bleibt auf dem Grundstück.
    static func houseOffset(_ translation: CGSize, bounds: CGRect, plot: CGSize) -> CGSize {
        func snap(_ v: CGFloat) -> CGFloat { (v / grid).rounded() * grid }
        let dx = min(max(snap(translation.width), -bounds.minX), max(-bounds.minX, plot.width - bounds.maxX))
        let dy = min(max(snap(translation.height), -bounds.minY), max(-bounds.minY, plot.height - bounds.maxY))
        return CGSize(width: dx, height: dy)
    }

    // MARK: Türen und Fenster wandern mit

    /// Öffnungen, die auf der gezogenen Wand sitzen, wandern mit ihr auf `coord`.
    static func followed(_ openings: [OpeningSpec], wall: Wall, to coord: CGFloat) -> [OpeningSpec] {
        openings.map { spec in
            guard spec.axis == wall.axis else { return spec }
            let across = wall.axis == .vertical ? spec.center.x : spec.center.y
            let along = wall.axis == .vertical ? spec.center.y : spec.center.x
            guard abs(across - wall.coord) <= 0.05, along >= wall.lo - 0.01, along <= wall.hi + 0.01 else { return spec }
            var out = spec
            out.center = wall.axis == .vertical ? CGPoint(x: coord, y: along) : CGPoint(x: along, y: coord)
            return out
        }
    }

    /// Setzt jede Öffnung wieder sauber auf ihr Wandstück (verschieben, notfalls schmaler).
    /// `nil` an einer Stelle heißt: Dort gibt es keine Wand mehr, die Öffnung entfällt.
    static func reattached(_ openings: [OpeningSpec], walls: [WallSegment]) -> [OpeningSpec?] {
        openings.map { spec in
            let across = spec.axis == .vertical ? spec.center.x : spec.center.y
            let along = spec.axis == .vertical ? spec.center.y : spec.center.x
            func lo(_ w: WallSegment) -> CGFloat { w.axis == .vertical ? min(w.start.y, w.end.y) : min(w.start.x, w.end.x) }
            func hi(_ w: WallSegment) -> CGFloat { w.axis == .vertical ? max(w.start.y, w.end.y) : max(w.start.x, w.end.x) }
            func line(_ w: WallSegment) -> CGFloat { w.axis == .vertical ? w.start.x : w.start.y }
            func distance(_ w: WallSegment) -> CGFloat { max(0, max(lo(w) - along, along - hi(w))) }
            let onLine = walls.filter { $0.axis == spec.axis && !$0.facesVoid && abs(line($0) - across) <= 0.05 }
            guard let wall = onLine.min(by: { distance($0) < distance($1) }), distance(wall) <= spec.width else { return nil }
            var out = spec
            if out.width > wall.length {
                let limit = OpeningEditing.widthLimit(on: wall)
                guard limit >= OpeningEditing.minWidth else { return nil }
                out.width = limit
            }
            let center = OpeningEditing.clampedAlong(along, width: out.width, on: wall)
            out.center = spec.axis == .vertical ? CGPoint(x: line(wall), y: center) : CGPoint(x: center, y: line(wall))
            return out
        }
    }
}

/// Außenflächen verschieben und in der Größe ändern – mit Einrasten an Haus, Grenze und anderen Flächen.
enum AreaEditing {
    static let snapDistance: CGFloat = 0.2
    static let minSize: CGFloat = 0.5

    enum Corner: CaseIterable { case topLeft, topRight, bottomLeft, bottomRight }

    private static func lines(_ guides: [CGRect], plot: CGSize, vertical: Bool) -> [CGFloat] {
        (vertical ? [0, plot.width] : [0, plot.height])
            + guides.flatMap { vertical ? [$0.minX, $0.maxX] : [$0.minY, $0.maxY] }
    }

    private static func grid(_ v: CGFloat) -> CGFloat { (v / HouseEditing.grid).rounded() * HouseEditing.grid }

    /// Nächste Führungslinie zu `value` innerhalb der Fangweite.
    private static func nearest(_ value: CGFloat, in lines: [CGFloat]) -> CGFloat? {
        lines.filter { abs($0 - value) <= snapDistance }.min { abs($0 - value) < abs($1 - value) }
    }

    /// Fläche an der gezogenen Stelle: Kanten rasten an Führungslinien ein, sonst im Raster; bleibt auf dem Grundstück.
    static func moved(_ rect: CGRect, guides: [CGRect], plot: CGSize) -> CGRect {
        func axis(_ lo: CGFloat, _ size: CGFloat, _ lines: [CGFloat], _ limit: CGFloat) -> CGFloat {
            var origin: CGFloat
            let a = nearest(lo, in: lines), b = nearest(lo + size, in: lines)
            switch (a, b) {
            case let (a?, b?): origin = abs(a - lo) <= abs(b - lo - size) ? a : b - size
            case let (a?, nil): origin = a
            case let (nil, b?): origin = b - size
            default: origin = grid(lo)
            }
            return min(max(origin, 0), max(0, limit - size))
        }
        return CGRect(x: axis(rect.minX, rect.width, lines(guides, plot: plot, vertical: true), plot.width),
                      y: axis(rect.minY, rect.height, lines(guides, plot: plot, vertical: false), plot.height),
                      width: rect.width, height: rect.height)
    }

    /// Fläche, deren Ecke `corner` auf `point` gezogen wird; die gegenüberliegende Ecke bleibt stehen.
    static func resized(_ rect: CGRect, corner: Corner, to point: CGPoint, guides: [CGRect], plot: CGSize) -> CGRect {
        func value(_ raw: CGFloat, _ lines: [CGFloat], _ limit: CGFloat) -> CGFloat {
            min(max(nearest(raw, in: lines) ?? grid(raw), 0), limit)
        }
        let x = value(point.x, lines(guides, plot: plot, vertical: true), plot.width)
        let y = value(point.y, lines(guides, plot: plot, vertical: false), plot.height)
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        switch corner {
        case .topLeft: minX = min(x, maxX - minSize); minY = min(y, maxY - minSize)
        case .topRight: maxX = max(x, minX + minSize); minY = min(y, maxY - minSize)
        case .bottomLeft: minX = min(x, maxX - minSize); maxY = max(y, minY + minSize)
        case .bottomRight: maxX = max(x, minX + minSize); maxY = max(y, minY + minSize)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
