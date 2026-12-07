import CoreGraphics
import Foundation

/// Wo man in einem Geschoss stehen kann: in den Räumen und in Türen und Durchgängen dazwischen.
struct WalkSpace {
    /// Abstand zur Wand, den man beim Gehen hält.
    static let margin: CGFloat = 0.4
    /// Augenhöhe über dem Boden.
    static let eyeHeight = 1.6
    /// Gehgeschwindigkeit in Metern pro Sekunde.
    static let speed = 1.8

    var rooms: [CGRect]
    /// Schmale Zonen quer durch eine Wand an Türen und Durchgängen.
    var gaps: [CGRect]

    init(rooms: [PlanRoom], openings: [OpeningSpec]) {
        self.rooms = rooms.map(\.rect)
        gaps = openings.filter { $0.kind == .door || $0.kind == .passage }.map { spec in
            let along = max(spec.width - 0.2, 0.3), across = 2 * Self.margin + 0.3
            return spec.axis == .horizontal
                ? CGRect(x: spec.center.x - along / 2, y: spec.center.y - across / 2, width: along, height: across)
                : CGRect(x: spec.center.x - across / 2, y: spec.center.y - along / 2, width: across, height: along)
        }
    }

    func canStand(at p: CGPoint) -> Bool {
        rooms.contains { room in
            // Sehr kleine Räume: wenigstens die Mitte bleibt begehbar.
            let dx = min(Self.margin, room.width / 2 - 0.05), dy = min(Self.margin, room.height / 2 - 0.05)
            return room.insetBy(dx: dx, dy: dy).contains(p)
        } || gaps.contains { $0.contains(p) }
    }

    /// Ein Schritt; an einer Wand gleitet man an ihr entlang statt stehen zu bleiben.
    func step(from p: CGPoint, by d: CGVector) -> CGPoint {
        for candidate in [CGPoint(x: p.x + d.dx, y: p.y + d.dy), CGPoint(x: p.x + d.dx, y: p.y), CGPoint(x: p.x, y: p.y + d.dy)]
        where canStand(at: candidate) {
            return candidate
        }
        return p
    }

    /// Bewegung aus Blickrichtung und Steuerknüppel. `yaw` 0 = Blick im Plan nach oben, positiv dreht nach links.
    /// `stick`: x nach rechts, y nach vorn, jeweils −1 … 1.
    static func motion(yaw: Double, stick: CGVector, seconds: Double) -> CGVector {
        let forward = (x: -sin(yaw), z: -cos(yaw)), right = (x: cos(yaw), z: -sin(yaw))
        let distance = speed * seconds
        return CGVector(dx: (forward.x * Double(stick.dy) + right.x * Double(stick.dx)) * distance,
                        dy: (forward.z * Double(stick.dy) + right.z * Double(stick.dx)) * distance)
    }

    /// Startpunkt: der Wohnraum, sonst der größte Raum. Blick zum Fenster.
    static func start(in rooms: [PlanRoom], openings: [OpeningSpec] = []) -> (point: CGPoint, yaw: Double)? {
        let room = rooms.first { $0.type == .living } ?? rooms.max { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }
        guard let room else { return nil }
        return (CGPoint(x: room.rect.midX, y: room.rect.midY), viewYaw(in: room, openings: openings))
    }

    /// Blickrichtung beim Betreten eines Raums: zum breitesten Fenster, sonst zur Tür, sonst entlang der langen Seite.
    static func viewYaw(in room: PlanRoom, openings: [OpeningSpec]) -> Double {
        let r = room.rect, near: CGFloat = 0.35
        func yaw(to spec: OpeningSpec) -> Double? {
            let c = spec.center
            if spec.axis == .horizontal, c.x > r.minX, c.x < r.maxX {
                if abs(c.y - r.minY) < near { return 0 }
                if abs(c.y - r.maxY) < near { return .pi }
            }
            if spec.axis == .vertical, c.y > r.minY, c.y < r.maxY {
                if abs(c.x - r.minX) < near { return .pi / 2 }
                if abs(c.x - r.maxX) < near { return -.pi / 2 }
            }
            return nil
        }
        let sorted = openings.sorted { $0.width > $1.width }
        for group in [sorted.filter { $0.kind == .window }, sorted.filter { $0.kind != .window }] {
            if let found = group.lazy.compactMap(yaw).first { return found }
        }
        return r.width > r.height ? -.pi / 2 : 0
    }
}
