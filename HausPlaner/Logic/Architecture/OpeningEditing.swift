import CoreGraphics
import Foundation

/// Reine Hilfsfunktionen für das Bearbeiten von Öffnungen im Editor (Meter, Lagekoordinaten).
enum OpeningEditing {
    /// Raster für Lage und Breite von Öffnungen.
    static let grid: CGFloat = 0.05
    /// Größter Abstand eines Tippens zur Wandachse.
    static let tapDistance: CGFloat = 0.3
    static let windowWidth: CGFloat = 1.2
    static let doorWidth: CGFloat = 0.885
    /// Fenster halten zusammen so viel Abstand zu den Wandenden.
    static let windowEndClearance: CGFloat = 0.6
    static let minWidth: CGFloat = 0.5
    static let maxWidth: CGFloat = 4.0

    static func snap(_ value: CGFloat) -> CGFloat {
        (value / grid).rounded() * grid
    }

    private static func span(_ wall: WallSegment) -> (lo: CGFloat, hi: CGFloat, across: CGFloat) {
        wall.axis == .horizontal
            ? (min(wall.start.x, wall.end.x), max(wall.start.x, wall.end.x), wall.start.y)
            : (min(wall.start.y, wall.end.y), max(wall.start.y, wall.end.y), wall.start.x)
    }

    private static func components(_ p: CGPoint, axis: Axis) -> (along: CGFloat, across: CGFloat) {
        axis == .horizontal ? (p.x, p.y) : (p.y, p.x)
    }

    private static func point(along: CGFloat, across: CGFloat, axis: Axis) -> CGPoint {
        axis == .horizontal ? CGPoint(x: along, y: across) : CGPoint(x: across, y: along)
    }

    /// Wandstück, auf dem die Öffnung sitzt (gleiche Achse, Mittelpunkt innerhalb).
    static func wall(for spec: OpeningSpec, in walls: [WallSegment]) -> WallSegment? {
        let c = components(spec.center, axis: spec.axis)
        return walls
            .filter { wall in
                guard wall.axis == spec.axis else { return false }
                let s = span(wall)
                return abs(s.across - c.across) <= 0.05 && s.lo - 0.01 <= c.along && c.along <= s.hi + 0.01
            }
            .min { abs(span($0).across - c.across) < abs(span($1).across - c.across) }
    }

    /// Mittelpunkt entlang der Wand: aufs Raster gerundet und so begrenzt, dass die Öffnung im Wandstück bleibt.
    static func clampedAlong(_ along: CGFloat, width: CGFloat, on wall: WallSegment) -> CGFloat {
        let s = span(wall)
        let lo = s.lo + width / 2, hi = s.hi - width / 2
        guard lo <= hi else { return (s.lo + s.hi) / 2 }
        let snapped = snap(along)
        if snapped < lo - 0.0001 {
            let up = (lo / grid - 0.0001).rounded(.up) * grid
            return up <= hi ? up : lo
        }
        if snapped > hi + 0.0001 {
            let down = (hi / grid + 0.0001).rounded(.down) * grid
            return down >= lo ? down : hi
        }
        return snapped
    }

    /// Öffnung um `delta` Meter entlang ihrer Achse verschoben (Raster, auf ihr Wandstück begrenzt).
    /// `wall` ist das Wandstück zu Beginn des Ziehens; ohne Wand wird nur gerastert.
    static func moved(_ spec: OpeningSpec, by delta: CGFloat, on wall: WallSegment?) -> OpeningSpec {
        let c = components(spec.center, axis: spec.axis)
        var result = spec
        let along: CGFloat
        if let wall {
            along = clampedAlong(c.along + delta, width: spec.width, on: wall)
        } else {
            along = snap(c.along + delta)
        }
        result.center = point(along: along, across: c.across, axis: spec.axis)
        return result
    }

    /// Größte Breite einer Öffnung auf `wall`: Wandlänge (auf 5 cm abgerundet), höchstens `maxWidth`.
    static func widthLimit(on wall: WallSegment?) -> CGFloat {
        guard let wall else { return maxWidth }
        return min(maxWidth, snapDown(wall.length))
    }

    /// Öffnung auf `width` gebracht: gerastert, zwischen `minWidth` und Wandlänge, Mittelpunkt im Wandstück.
    static func resized(_ spec: OpeningSpec, to width: CGFloat, on wall: WallSegment?) -> OpeningSpec {
        var result = spec
        result.width = min(max(snap(width), minWidth), widthLimit(on: wall))
        return moved(result, by: 0, on: wall)
    }

    /// Nächstes Wandstück innerhalb von `tapDistance`, dessen Ausdehnung den Punkt enthält.
    static func nearestWall(to p: CGPoint, in walls: [WallSegment]) -> WallSegment? {
        walls
            .compactMap { wall -> (WallSegment, CGFloat)? in
                let s = span(wall)
                let c = components(p, axis: wall.axis)
                guard s.lo <= c.along, c.along <= s.hi else { return nil }
                let distance = abs(c.across - s.across)
                return distance <= tapDistance ? (wall, distance) : nil
            }
            .min { $0.1 < $1.1 }?.0
    }

    /// Neue Öffnung an der getippten Stelle: Außenwand → Fenster 1,2 m, Innenwand → Tür 0,885 m.
    /// `nil`, wenn keine Wand in der Nähe ist, dort schon eine Öffnung sitzt oder die Wand zu kurz ist.
    static func newOpening(at p: CGPoint, walls: [WallSegment], existing: [OpeningSpec]) -> OpeningSpec? {
        guard let wall = nearestWall(to: p, in: walls), !wall.facesVoid else { return nil }
        let s = span(wall)
        let along = components(p, axis: wall.axis).along
        let occupied = existing.contains { o in
            guard o.axis == wall.axis else { return false }
            let c = components(o.center, axis: o.axis)
            return abs(c.across - s.across) <= 0.05 && abs(c.along - along) <= o.width / 2
        }
        guard !occupied else { return nil }

        let spec: OpeningSpec
        switch wall.kind {
        case .exterior:
            let width = min(windowWidth, snapDown(wall.length - windowEndClearance))
            guard width >= minWidth else { return nil }
            spec = OpeningSpec(kind: .window, center: .zero, axis: wall.axis, width: width, swingSign: 0, hingeAtStart: true)
        case .interior:
            guard wall.length >= doorWidth else { return nil }
            spec = OpeningSpec(kind: .door, center: .zero, axis: wall.axis, width: doorWidth, swingSign: 1, hingeAtStart: true)
        }
        var result = spec
        result.center = point(along: clampedAlong(along, width: spec.width, on: wall), across: s.across, axis: wall.axis)
        return result
    }

    private static func snapDown(_ value: CGFloat) -> CGFloat {
        (value / grid + 0.0001).rounded(.down) * grid
    }

    /// Hinweiszeilen über dem Plan; leer, wenn nichts zutrifft.
    static func hintLines(unreachable: [String], withoutWindow: [String], detached: Int) -> [String] {
        var lines: [String] = []
        if !unreachable.isEmpty { lines.append("Nicht erreichbar: \(unreachable.joined(separator: ", "))") }
        if !withoutWindow.isEmpty { lines.append("Ohne Fenster: \(withoutWindow.joined(separator: ", "))") }
        if detached == 1 {
            lines.append("1 Öffnung liegt nicht mehr auf einer Wand – „Neu setzen“ oder verschieben.")
        } else if detached > 1 {
            lines.append("\(detached) Öffnungen liegen nicht mehr auf einer Wand – „Neu setzen“ oder verschieben.")
        }
        return lines
    }
}

extension Project {
    /// Raumbeziehungen des Programms als Verbindungen für den Öffnungsplaner.
    var roomLinks: [RoomLink] {
        (programRelations ?? []).map { RoomLink(a: $0.fromID, b: $0.toID, open: $0.typeRaw == "open_connection") }
    }
}

extension Variant {
    /// Planer-Hinweise eines Geschosses als Raumnamen: nicht erreichbare Räume und Räume ohne Fenster.
    func openingHints(project: Project, floor: Int) -> (unreachable: [String], withoutWindow: [String]) {
        let rooms = planRooms(floor: floor)
        guard !rooms.isEmpty else { return ([], []) }
        let names = Dictionary(rooms.map { ($0.key, $0.name) }, uniquingKeysWith: { a, _ in a })
        let plan = OpeningPlanner.plan(rooms: rooms, links: project.roomLinks, northDegrees: project.northDegrees,
                                       includeEntrance: floor == 0, entranceSide: project.entrancePlanSide)
        return (plan.unreachable.map { names[$0] ?? $0 }, plan.withoutWindow.map { names[$0] ?? $0 })
    }
}
