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
}

enum WallBuilder {
    /// Maximaler Abstand zweier Raumkanten, die noch als gemeinsame Wand gelten.
    static let tolerance: CGFloat = 0.15
    /// Mindestlänge von Überlappungen bzw. Wandstücken.
    static let minLength: CGFloat = 0.05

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

    private static func segment(axis: Axis, coord: CGFloat, lo: CGFloat, hi: CGFloat, kind: WallKind, keys: [String], normal: CGVector?) -> WallSegment {
        let start = axis == .horizontal ? CGPoint(x: lo, y: coord) : CGPoint(x: coord, y: lo)
        let end = axis == .horizontal ? CGPoint(x: hi, y: coord) : CGPoint(x: coord, y: hi)
        return WallSegment(start: start, end: end, kind: kind, roomKeys: keys, axis: axis, length: hi - lo, outwardNormal: normal)
    }

    static func walls(rooms: [PlanRoom]) -> [WallSegment] {
        var result: [WallSegment] = []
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
                // Rest der Kante = Außenwand
                var cursor = e.lo
                for s in shared.sorted(by: { $0.lo < $1.lo }) {
                    if s.lo - cursor >= minLength {
                        result.append(segment(axis: e.axis, coord: e.coord, lo: cursor, hi: s.lo, kind: .exterior, keys: [room.key], normal: e.normal))
                    }
                    cursor = max(cursor, s.hi)
                }
                if e.hi - cursor >= minLength {
                    result.append(segment(axis: e.axis, coord: e.coord, lo: cursor, hi: e.hi, kind: .exterior, keys: [room.key], normal: e.normal))
                }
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
