import CoreGraphics
import Foundation

enum OpeningKind: String, CaseIterable {
    case door, passage, entrance, window

    var label: String {
        switch self {
        case .door: "Tür"
        case .passage: "Durchgang"
        case .entrance: "Haustür"
        case .window: "Fenster"
        }
    }
}

/// Öffnung auf einer Wandachse. `swingSign`: +1 Aufschlag in +y bzw. +x, −1 entgegengesetzt,
/// 0 ohne Türblatt (Durchgang, Fenster). `hingeAtStart`: Band an der Seite mit kleinerer Koordinate.
struct OpeningSpec: Equatable {
    var kind: OpeningKind
    var center: CGPoint
    var axis: Axis
    var width: CGFloat
    var swingSign: Int
    var hingeAtStart: Bool
}

enum Compass: String {
    case north, east, south, west

    /// Himmelsrichtung einer Außenwand-Normalen. Norden zeigt bei 0° nach oben (−y),
    /// positive Grad drehen Norden im Uhrzeigersinn.
    static func facing(_ normal: CGVector, northDegrees: Double) -> Compass {
        // Winkel im Uhrzeigersinn ab „oben“ auf dem Bildschirm
        let screen = atan2(Double(normal.dx), Double(-normal.dy)) * 180 / .pi
        var bearing = (screen - northDegrees).truncatingRemainder(dividingBy: 360)
        if bearing < 0 { bearing += 360 }
        switch bearing {
        case 45..<135: return .east
        case 135..<225: return .south
        case 225..<315: return .west
        default: return .north
        }
    }
}

struct RoomLink {
    var a: String
    var b: String
    var open: Bool
}

struct OpeningPlan {
    var openings: [OpeningSpec]
    var unreachable: [String]
    var withoutWindow: [String]
}

enum OpeningPlanner {
    static func doorWidth(for type: RoomType) -> CGFloat {
        switch type {
        case .wc, .storage, .technical: 0.76
        default: 0.885
        }
    }

    /// `includeEntrance`: nur im Erdgeschoss eine Haustür setzen; der Eingangsraum bleibt Startpunkt der Erreichbarkeit.
    /// `entranceSide`: Hausseite, an der die Haustür liegen soll, wenn der Eingangsraum dort eine Außenwand hat.
    static func plan(rooms input: [PlanRoom], links: [RoomLink], northDegrees: Double, includeEntrance: Bool = true,
                     entranceSide: PlotSide? = nil) -> OpeningPlan {
        let rooms = input.sorted { $0.key < $1.key }
        guard !rooms.isEmpty else { return OpeningPlan(openings: [], unreachable: [], withoutWindow: []) }
        let byKey = Dictionary(rooms.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let walls = WallBuilder.walls(rooms: rooms)
        // Nur echte Fassaden: Wände an Lücken zwischen Räumen bekommen weder Fenster noch Haustür.
        let exterior = walls.filter { $0.kind == .exterior && !$0.facesVoid }

        var openings: [OpeningSpec] = []
        var edges: Set<Pair> = []

        // 1. Haustür
        let entranceRoom = pickEntranceRoom(rooms, exterior: exterior)
        let entranceWalls = exterior.filter { $0.roomKeys == [entranceRoom.key] }
        let wanted = entranceWalls.filter { wall in entranceSide.map { faces(wall, $0) } ?? false }
        if includeEntrance, let wall = longest(wanted.filter { $0.length >= entranceWidth + 0.2 }) ?? longest(entranceWalls) {
            openings.append(entrance(on: wall))
        }

        // 2. Vorgegebene Verbindungen
        let sortedLinks = links
            .map { $0.a <= $0.b ? $0 : RoomLink(a: $0.b, b: $0.a, open: $0.open) }
            .sorted { ($0.a, $0.b) < ($1.a, $1.b) }
        for link in sortedLinks {
            guard link.a != link.b, let a = byKey[link.a], let b = byKey[link.b] else { continue }
            let pair = Pair(a.key, b.key)
            guard !edges.contains(pair), let wall = longest(WallBuilder.sharedSegments(a, b)) else { continue }
            if link.open {
                let width = min(wall.length - 0.40, passageMax)
                if width >= passageMin {
                    openings.append(OpeningSpec(kind: .passage, center: point(on: wall, at: (wallLo(wall) + wallHi(wall)) / 2),
                                                axis: wall.axis, width: width, swingSign: 0, hingeAtStart: true))
                    edges.insert(pair)
                    continue
                }
            }
            if let door = door(between: a, b, on: wall) {
                openings.append(door)
                edges.insert(pair)
            }
        }

        // 3. Erreichbarkeit
        var reachable = reach(from: entranceRoom.key, edges: edges, byKey: byKey)
        while reachable.count < rooms.count {
            var best: (prio: Int, a: PlanRoom, b: PlanRoom, wall: WallSegment)?
            for r in rooms where reachable.contains(r.key) && canPassThrough(r, entrance: entranceRoom.key) {
                for u in rooms where !reachable.contains(u.key) {
                    let width = pairDoorWidth(r, u)
                    guard let wall = longest(WallBuilder.sharedSegments(r, u)), wall.length >= width + doorMargin * 2 else { continue }
                    let prio = priority(r.type)
                    if best == nil || prio < best!.prio { best = (prio, r, u, wall) }
                }
            }
            guard let found = best, let door = door(between: found.a, found.b, on: found.wall) else { break }
            openings.append(door)
            edges.insert(Pair(found.a.key, found.b.key))
            reachable = reach(from: entranceRoom.key, edges: edges, byKey: byKey)
        }
        let unreachable = rooms.map(\.key).filter { !reachable.contains($0) }

        // 5. Fenster
        var withoutWindow: [String] = []
        for room in rooms {
            let need = windowNeed(room)
            guard need.target > 0 else { continue }
            let roomWalls = exterior.filter { $0.roomKeys == [room.key] }
            let ordered = orderWalls(roomWalls, for: room.type, northDegrees: northDegrees)
            var remaining = need.target
            var placed = 0
            for wall in ordered where remaining > 0.001 {
                for section in freeSections(on: wall, avoiding: openings) where remaining > 0.001 {
                    let windows = fill(section: section, remaining: remaining, single: need.single, on: wall)
                    if need.single && windows.isEmpty { continue }
                    openings.append(contentsOf: windows)
                    placed += windows.count
                    remaining -= windows.reduce(0) { $0 + $1.width }
                    if need.single && !windows.isEmpty { remaining = 0 }
                }
            }
            if placed == 0 && need.required { withoutWindow.append(room.key) }
        }

        return OpeningPlan(openings: openings, unreachable: unreachable, withoutWindow: withoutWindow)
    }
}

// MARK: - Hilfsfunktionen

private let entranceWidth: CGFloat = 1.01
private let entranceOffset: CGFloat = 0.30
private let doorOffset: CGFloat = 0.15
private let doorMargin: CGFloat = 0.15          // Tür braucht Wand ≥ Breite + 2 × 0,15
private let passageMax: CGFloat = 2.50
private let passageMin: CGFloat = 1.00
private let windowMargin: CGFloat = 0.30
private let windowMax: CGFloat = 2.0
private let windowMin: CGFloat = 0.5
private let windowGap: CGFloat = 0.60           // Pfeiler zwischen zwei Fenstern im selben Abschnitt
private let endRooms: Set<RoomType> = [.bath, .wc, .storage, .technical]

private struct Pair: Hashable {
    let a: String, b: String
    init(_ x: String, _ y: String) { (a, b) = x <= y ? (x, y) : (y, x) }
}

private func wallLo(_ w: WallSegment) -> CGFloat { w.axis == .horizontal ? w.start.x : w.start.y }
private func wallHi(_ w: WallSegment) -> CGFloat { w.axis == .horizontal ? w.end.x : w.end.y }
private func wallCoord(_ w: WallSegment) -> CGFloat { w.axis == .horizontal ? w.start.y : w.start.x }

private func point(on w: WallSegment, at t: CGFloat) -> CGPoint {
    w.axis == .horizontal ? CGPoint(x: t, y: w.start.y) : CGPoint(x: w.start.x, y: t)
}

/// Längste Wand; bei Gleichstand stabil nach Achse, Lage, Anfang.
/// Zeigt die Außenwand zur Planseite `side`? (y wächst nach unten.)
private func faces(_ wall: WallSegment, _ side: PlotSide) -> Bool {
    guard let n = wall.outwardNormal else { return false }
    switch side {
    case .top: return n.dy < -0.5
    case .bottom: return n.dy > 0.5
    case .left: return n.dx < -0.5
    case .right: return n.dx > 0.5
    }
}

private func longest(_ walls: [WallSegment]) -> WallSegment? {
    walls.sorted(by: wallOrder).first
}

private func wallOrder(_ l: WallSegment, _ r: WallSegment) -> Bool {
    if abs(l.length - r.length) > 0.001 { return l.length > r.length }
    if l.axis != r.axis { return l.axis == .horizontal }
    if abs(wallCoord(l) - wallCoord(r)) > 0.001 { return wallCoord(l) < wallCoord(r) }
    return wallLo(l) < wallLo(r)
}

private func pickEntranceRoom(_ rooms: [PlanRoom], exterior: [WallSegment]) -> PlanRoom {
    let withExterior = rooms.filter { r in exterior.contains { $0.roomKeys == [r.key] } }
    return withExterior.first { $0.type == .hallway }
        ?? withExterior.first { $0.type == .living }
        ?? rooms[0]
}

private func entrance(on wall: WallSegment) -> OpeningSpec {
    let lo = wallLo(wall), hi = wallHi(wall)
    let center = wall.length < 2 ? (lo + hi) / 2 : lo + entranceOffset + entranceWidth / 2
    // Aufschlag nach innen = entgegen der Außennormalen
    let n = wall.outwardNormal ?? .zero
    let inward = wall.axis == .horizontal ? -n.dy : -n.dx
    return OpeningSpec(kind: .entrance, center: point(on: wall, at: center), axis: wall.axis,
                       width: entranceWidth, swingSign: inward >= 0 ? 1 : -1, hingeAtStart: true)
}

private func pairDoorWidth(_ a: PlanRoom, _ b: PlanRoom) -> CGFloat {
    min(OpeningPlanner.doorWidth(for: a.type), OpeningPlanner.doorWidth(for: b.type))
}

private func door(between a: PlanRoom, _ b: PlanRoom, on wall: WallSegment) -> OpeningSpec? {
    let width = pairDoorWidth(a, b)
    guard wall.length >= width + doorMargin * 2 else { return nil }
    let center = wallLo(wall) + doorOffset + width / 2
    // Aufschlag in den Raum, der kein Flur ist; sonst in den kleineren.
    let target: PlanRoom
    if (a.type == .hallway) != (b.type == .hallway) {
        target = a.type == .hallway ? b : a
    } else {
        let areaA = a.rect.width * a.rect.height, areaB = b.rect.width * b.rect.height
        target = abs(areaA - areaB) > 0.001 ? (areaA < areaB ? a : b) : (a.key < b.key ? a : b)
    }
    let targetMid = wall.axis == .horizontal ? target.rect.midY : target.rect.midX
    return OpeningSpec(kind: .door, center: point(on: wall, at: center), axis: wall.axis, width: width,
                       swingSign: targetMid >= wallCoord(wall) ? 1 : -1, hingeAtStart: true)
}

private func canPassThrough(_ room: PlanRoom, entrance: String) -> Bool {
    room.key == entrance || !endRooms.contains(room.type)
}

private func reach(from start: String, edges: Set<Pair>, byKey: [String: PlanRoom]) -> Set<String> {
    var seen: Set<String> = [start]
    var queue = [start]
    while !queue.isEmpty {
        let key = queue.removeFirst()
        guard let room = byKey[key], canPassThrough(room, entrance: start) else { continue }
        for e in edges where e.a == key || e.b == key {
            let other = e.a == key ? e.b : e.a
            if seen.insert(other).inserted { queue.append(other) }
        }
    }
    return seen
}

private func priority(_ type: RoomType) -> Int {
    switch type {
    case .hallway: 0
    case .living, .dining: 1
    case .kitchen: 2
    default: 3
    }
}

/// Zielbreite, ob nur ein Fenster, ob fehlendes Fenster gemeldet wird.
private func windowNeed(_ room: PlanRoom) -> (target: CGFloat, single: Bool, required: Bool) {
    switch room.type {
    case .storage, .technical, .stairs, .garage: (0, false, false)
    case .bath, .wc, .utility: (0.6, true, true)
    case .hallway: (0.8, true, false)
    default: (max(0.8, room.rect.width * room.rect.height * 0.10), false, true)
    }
}

private func directionRank(_ type: RoomType) -> [Compass]? {
    switch type {
    case .living, .dining, .kitchen, .child: [.south, .west, .east, .north]
    case .bedroom: [.east, .north, .west, .south]
    case .office: [.north, .east, .west, .south]
    default: nil
    }
}

private func orderWalls(_ walls: [WallSegment], for type: RoomType, northDegrees: Double) -> [WallSegment] {
    guard let ranks = directionRank(type) else { return walls.sorted(by: wallOrder) }
    func rank(_ w: WallSegment) -> Int {
        guard let n = w.outwardNormal else { return ranks.count }
        return ranks.firstIndex(of: Compass.facing(n, northDegrees: northDegrees)) ?? ranks.count
    }
    return walls.sorted { l, r in
        let rl = rank(l), rr = rank(r)
        return rl != rr ? rl < rr : wallOrder(l, r)
    }
}

/// Freie Abschnitte einer Außenwand: 0,30 Abstand zu Wandenden und zu allen Öffnungen auf derselben Linie.
private func freeSections(on wall: WallSegment, avoiding openings: [OpeningSpec]) -> [(lo: CGFloat, hi: CGFloat)] {
    var sections: [(lo: CGFloat, hi: CGFloat)] = [(wallLo(wall) + windowMargin, wallHi(wall) - windowMargin)]
    let coord = wallCoord(wall)
    for o in openings where o.axis == wall.axis {
        let oCoord = o.axis == .horizontal ? o.center.y : o.center.x
        guard abs(oCoord - coord) <= WallBuilder.tolerance else { continue }
        let c = o.axis == .horizontal ? o.center.x : o.center.y
        let blockLo = c - o.width / 2 - windowMargin, blockHi = c + o.width / 2 + windowMargin
        sections = sections.flatMap { s -> [(lo: CGFloat, hi: CGFloat)] in
            guard blockHi > s.lo && blockLo < s.hi else { return [s] }
            return [(s.lo, min(s.hi, blockLo)), (max(s.lo, blockHi), s.hi)].filter { $0.hi > $0.lo }
        }
    }
    return sections.filter { $0.hi - $0.lo >= windowMin }.sorted { $0.lo < $1.lo }
}

/// Fenster für einen freien Abschnitt; als Gruppe mittig im Abschnitt.
private func fill(section: (lo: CGFloat, hi: CGFloat), remaining: CGFloat, single: Bool, on wall: WallSegment) -> [OpeningSpec] {
    let length = section.hi - section.lo
    var count = 1, width: CGFloat
    if single {
        guard length >= remaining else { return [] }
        width = remaining
    } else {
        var bestTotal: CGFloat = 0
        width = 0
        let maxCount = max(1, Int((remaining / windowMax).rounded(.up)))
        for k in 1...maxCount {
            let kf = CGFloat(k)
            let w = min(windowMax, remaining / kf, (length - (kf - 1) * windowGap) / kf)
            guard w >= windowMin else { continue }
            if w * kf > bestTotal + 0.001 { bestTotal = w * kf; count = k; width = w }
        }
        guard bestTotal > 0 else { return [] }
    }
    let total = CGFloat(count) * width + CGFloat(count - 1) * windowGap
    var cursor = (section.lo + section.hi) / 2 - total / 2
    var result: [OpeningSpec] = []
    for _ in 0..<count {
        result.append(OpeningSpec(kind: .window, center: point(on: wall, at: cursor + width / 2), axis: wall.axis,
                                  width: width, swingSign: 0, hingeAtStart: true))
        cursor += width + windowGap
    }
    return result
}
