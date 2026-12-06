import CoreGraphics

/// Raumrechteck in Metern (Ursprung oben links, y nach unten).
struct PlanRoom: Equatable {
    var key: String
    var name: String
    var type: RoomType
    var rect: CGRect
}

enum WallKind { case exterior, interior }
enum Axis: String { case horizontal, vertical }

struct WallSegment: Equatable {
    var start: CGPoint
    var end: CGPoint
    var kind: WallKind
    var roomKeys: [String]
    var axis: Axis
    var length: CGFloat
    var outwardNormal: CGVector?
    /// Außenwand, die nicht an die Fassade, sondern an eine Lücke zwischen Räumen grenzt (Schacht).
    /// Dort gibt es keine Fenster und keine Haustür; gezeichnet wird sie dünn wie eine Innenwand.
    var facesVoid: Bool = false
}

enum WallBuilder {
    /// Maximaler Abstand zweier Raumkanten, die noch als gemeinsame Wand gelten.
    static let tolerance: CGFloat = 0.15
    /// Mindestlänge von Überlappungen bzw. Wandstücken.
    static let minLength: CGFloat = 0.05
    /// Größte Breite einer Lücke zwischen zwei gegenüberliegenden Raumkanten, die als Schacht gilt.
    static let voidDepth: CGFloat = 1.0

    private enum Side: CaseIterable { case top, bottom, left, right }

    private struct Edge {
        var axis: Axis
        var coord: CGFloat      // y bei horizontal, x bei vertikal
        var lo: CGFloat
        var hi: CGFloat
        var normal: CGVector
    }

    private static func edge(of rect: CGRect, _ side: Side) -> Edge {
        switch side {
        case .top: Edge(axis: .horizontal, coord: rect.minY, lo: rect.minX, hi: rect.maxX, normal: CGVector(dx: 0, dy: -1))
        case .bottom: Edge(axis: .horizontal, coord: rect.maxY, lo: rect.minX, hi: rect.maxX, normal: CGVector(dx: 0, dy: 1))
        case .left: Edge(axis: .vertical, coord: rect.minX, lo: rect.minY, hi: rect.maxY, normal: CGVector(dx: -1, dy: 0))
        case .right: Edge(axis: .vertical, coord: rect.maxX, lo: rect.minY, hi: rect.maxY, normal: CGVector(dx: 1, dy: 0))
        }
    }

    private static func opposite(_ s: Side) -> Side {
        switch s {
        case .top: .bottom
        case .bottom: .top
        case .left: .right
        case .right: .left
        }
    }

    /// Überlappung der Kante `e` (Seite `side` von A) mit der gegenüberliegenden Kante von B.
    private static func overlap(_ e: Edge, side: Side, with other: PlanRoom) -> (coord: CGFloat, lo: CGFloat, hi: CGFloat)? {
        let o = edge(of: other.rect, opposite(side))
        guard abs(o.coord - e.coord) <= tolerance else { return nil }
        let lo = max(e.lo, o.lo), hi = min(e.hi, o.hi)
        guard hi - lo >= minLength else { return nil }
        return ((e.coord + o.coord) / 2, lo, hi)
    }

    private static func segment(axis: Axis, coord: CGFloat, lo: CGFloat, hi: CGFloat, kind: WallKind, keys: [String], normal: CGVector?,
                                facesVoid: Bool = false) -> WallSegment {
        let start = axis == .horizontal ? CGPoint(x: lo, y: coord) : CGPoint(x: coord, y: lo)
        let end = axis == .horizontal ? CGPoint(x: hi, y: coord) : CGPoint(x: coord, y: hi)
        return WallSegment(start: start, end: end, kind: kind, roomKeys: keys, axis: axis, length: hi - lo, outwardNormal: normal,
                           facesVoid: facesVoid)
    }

    /// Lücken zwischen gegenüberliegenden Raumkanten (Abstand > `tolerance`, ≤ `voidDepth`) als Rechtecke in Metern.
    static func voids(rooms: [PlanRoom]) -> [CGRect] {
        var result: [CGRect] = []
        for (i, room) in rooms.enumerated() {
            for side in [Side.bottom, .right] {
                let e = edge(of: room.rect, side)
                for (j, other) in rooms.enumerated() where j != i {
                    let o = edge(of: other.rect, opposite(side))
                    let gap = o.coord - e.coord
                    guard gap > tolerance, gap <= voidDepth else { continue }
                    let lo = max(e.lo, o.lo), hi = min(e.hi, o.hi)
                    guard hi - lo >= minLength else { continue }
                    let rect = e.axis == .horizontal
                        ? CGRect(x: lo, y: e.coord, width: hi - lo, height: gap)
                        : CGRect(x: e.coord, y: lo, width: gap, height: hi - lo)
                    if !result.contains(rect) { result.append(rect) }
                }
            }
        }
        return result
    }

    /// Teile von [lo, hi] auf der Kante `e`, die an eine Lücke grenzen (Kante liegt auf dem Lückenrand, Normale zeigt hinein).
    private static func voidIntervals(_ e: Edge, lo: CGFloat, hi: CGFloat, voids: [CGRect]) -> [(lo: CGFloat, hi: CGFloat)] {
        let eps: CGFloat = 0.001
        return voids.compactMap { v in
            let border: CGFloat, vLo: CGFloat, vHi: CGFloat
            switch (e.axis, e.normal.dx + e.normal.dy > 0) {
            case (.horizontal, true): (border, vLo, vHi) = (v.minY, v.minX, v.maxX)
            case (.horizontal, false): (border, vLo, vHi) = (v.maxY, v.minX, v.maxX)
            case (.vertical, true): (border, vLo, vHi) = (v.minX, v.minY, v.maxY)
            case (.vertical, false): (border, vLo, vHi) = (v.maxX, v.minY, v.maxY)
            }
            guard abs(border - e.coord) <= eps else { return nil }
            let l = max(lo, vLo), h = min(hi, vHi)
            return h - l >= minLength ? (l, h) : nil
        }.sorted { $0.lo < $1.lo }
    }

    static func walls(rooms: [PlanRoom]) -> [WallSegment] {
        var result: [WallSegment] = []
        let voids = voids(rooms: rooms)
        /// Außenwandstück [lo, hi], aufgeteilt in Fassade und Schachtwand.
        func exterior(_ e: Edge, _ lo: CGFloat, _ hi: CGFloat, _ key: String) {
            var cursor = lo
            for v in voidIntervals(e, lo: lo, hi: hi, voids: voids) {
                if v.lo - cursor >= minLength {
                    result.append(segment(axis: e.axis, coord: e.coord, lo: cursor, hi: v.lo, kind: .exterior, keys: [key], normal: e.normal))
                }
                let start = max(cursor, v.lo)
                if v.hi - start >= minLength {
                    result.append(segment(axis: e.axis, coord: e.coord, lo: start, hi: v.hi, kind: .exterior, keys: [key], normal: e.normal,
                                          facesVoid: true))
                }
                cursor = max(cursor, v.hi)
            }
            if hi - cursor >= minLength {
                result.append(segment(axis: e.axis, coord: e.coord, lo: cursor, hi: hi, kind: .exterior, keys: [key], normal: e.normal))
            }
        }
        for (i, room) in rooms.enumerated() {
            for side in Side.allCases {
                let e = edge(of: room.rect, side)
                var shared: [(lo: CGFloat, hi: CGFloat)] = []
                for (j, other) in rooms.enumerated() where j != i {
                    guard let ov = overlap(e, side: side, with: other) else { continue }
                    shared.append((ov.lo, ov.hi))
                    // Innenwand nur einmal je Paar: von der unteren/rechten Seite aus.
                    if side == .bottom || side == .right {
                        result.append(segment(axis: e.axis, coord: ov.coord, lo: ov.lo, hi: ov.hi, kind: .interior,
                                              keys: [room.key, other.key].sorted(), normal: nil))
                    }
                }
                // Rest der Kante = Außenwand (Fassade oder Schachtwand)
                var cursor = e.lo
                for s in shared.sorted(by: { $0.lo < $1.lo }) {
                    if s.lo - cursor >= minLength { exterior(e, cursor, s.lo, room.key) }
                    cursor = max(cursor, s.hi)
                }
                if e.hi - cursor >= minLength { exterior(e, cursor, e.hi, room.key) }
            }
        }
        return result
    }

    /// Gemeinsame Innenwand-Stücke zweier Räume (leer, wenn keine Nachbarschaft).
    static func sharedSegments(_ a: PlanRoom, _ b: PlanRoom) -> [WallSegment] {
        var result: [WallSegment] = []
        for side in [Side.bottom, .right, .top, .left] {
            let e = edge(of: a.rect, side)
            if let ov = overlap(e, side: side, with: b) {
                result.append(segment(axis: e.axis, coord: ov.coord, lo: ov.lo, hi: ov.hi, kind: .interior,
                                      keys: [a.key, b.key].sorted(), normal: nil))
            }
        }
        return result
    }
}
