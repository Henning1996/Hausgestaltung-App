import Foundation
import SwiftData

/// Änderungen am Raumprogramm direkt aus „Anpassen“: Raum größer/kleiner, dazu, weg, Wand weg.
/// Die Räume sind dieselben wie unter „Räume & Wünsche“.
@MainActor
enum RefineEdit {
    /// Schrittweite für „Größer“ und „Kleiner“ in m².
    static let areaStep = 2.0
    static let minArea = 2.0
    /// Ab dieser gemeinsamen Wandlänge (mm) gelten zwei Räume als Nachbarn.
    static let minSharedWallMm = 1000

    static func room(_ id: String, in project: Project) -> ProgramRoom? {
        (project.programRooms ?? []).first { $0.roomID == id }
    }

    static func defaultArea(for type: RoomType) -> Double {
        switch type {
        case .living: 30
        case .kitchen, .dining, .bedroom, .child, .office: 12
        case .bath, .utility, .technical: 8
        case .hallway: 6
        case .wc, .storage: 4
        case .stairs: 5
        case .garage: 18
        case .other: 10
        }
    }

    /// Name für einen neuen Raum: die Art, bei Doppelten mit Nummer („Kind 2“).
    static func suggestedName(for type: RoomType, in project: Project) -> String {
        let names = Set((project.programRooms ?? []).map { $0.name.lowercased() })
        let base = type == .hallway ? "Flur" : type.label
        if !names.contains(base.lowercased()) { return base }
        var number = 2
        while names.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }

    /// Mindestbreite, mit der die Größe im Raster baubar ist (die bisherige, sonst eine kleinere).
    private static func fittingMinWidth(area: Double, tolerance: Double, current: Double) -> Double? {
        ([current] + [2.0, 1.5, 1.0].filter { $0 < current })
            .first { SiteRules.roomSizeFits(area: area, tolerancePercent: tolerance, minWidth: $0) }
    }

    static func canResize(_ room: ProgramRoom, by delta: Double) -> Bool {
        let area = room.targetArea + delta
        return area >= minArea && fittingMinWidth(area: area, tolerance: room.tolerancePercent, current: room.minWidth) != nil
    }

    @discardableResult
    static func resize(_ room: ProgramRoom, by delta: Double) -> Bool {
        let area = room.targetArea + delta
        guard area >= minArea,
              let width = fittingMinWidth(area: area, tolerance: room.tolerancePercent, current: room.minWidth) else { return false }
        room.targetArea = area
        room.minWidth = width
        return true
    }

    @discardableResult
    static func addRoom(type: RoomType, name rawName: String, area: Double, storey: Int,
                        project: Project, context: ModelContext) -> ProgramRoom? {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? suggestedName(for: type, in: project) : trimmed
        guard area.isFinite, area >= minArea,
              let width = fittingMinWidth(area: area, tolerance: 10, current: 2.0) else { return nil }
        let rooms = project.programRooms ?? []
        let room = ProgramRoom(roomID: PlanMapping.makeRoomID(name: name, existing: Set(rooms.map(\.roomID))),
                               name: name, type: type, targetArea: area)
        room.minWidth = width
        room.storey = max(0, min(storey, 1))
        room.sortIndex = (rooms.map(\.sortIndex).max() ?? -1) + 1
        context.insert(room)
        if project.programRooms == nil { project.programRooms = [] }
        project.programRooms?.append(room)
        return room
    }

    /// Räume im selben Geschoss, die im Grundriss eine Wand mit dem Raum teilen.
    static func neighbours(of id: String, in layout: PlanLayout) -> [String] {
        guard let room = layout.rooms.first(where: { $0.id == id }) else { return [] }
        func overlap(_ a0: Int, _ a1: Int, _ b0: Int, _ b1: Int) -> Int { min(a1, b1) - max(a0, b0) }
        return layout.rooms.filter { other in
            guard other.id != id, other.storey == room.storey else { return false }
            let sideBySide = room.xMm + room.widthMm == other.xMm || other.xMm + other.widthMm == room.xMm
            let stacked = room.yMm + room.depthMm == other.yMm || other.yMm + other.depthMm == room.yMm
            return (sideBySide && overlap(room.yMm, room.yMm + room.depthMm, other.yMm, other.yMm + other.depthMm) >= minSharedWallMm)
                || (stacked && overlap(room.xMm, room.xMm + room.widthMm, other.xMm, other.xMm + other.widthMm) >= minSharedWallMm)
        }.map(\.id)
    }

    private static func relation(_ a: String, _ b: String, in project: Project) -> ProgramRelation? {
        (project.programRelations ?? []).first { Set([$0.fromID, $0.toID]) == Set([a, b]) }
    }

    static func isOpen(_ a: String, _ b: String, in project: Project) -> Bool {
        relation(a, b, in: project)?.typeRaw == "open_connection"
    }

    /// „Wand weg“: die zwei Räume sollen offen ineinander übergehen (Pflicht).
    static func openWall(_ a: String, _ b: String, project: Project, context: ModelContext) {
        guard a != b else { return }
        if let existing = relation(a, b, in: project) {
            existing.typeRaw = "open_connection"
            existing.isRequired = true
            return
        }
        let new = ProgramRelation(fromID: a, toID: b, type: "open_connection")
        context.insert(new)
        if project.programRelations == nil { project.programRelations = [] }
        project.programRelations?.append(new)
    }
}
