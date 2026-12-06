import Foundation
import SwiftData

/// Übersetzt zwischen App-Modell (Meter) und Server-Format (Millimeter).
enum PlanMapping {
    static func mm(_ meters: Double) -> Int { Int((meters * 1000).rounded()) }
    static func meters(_ mm: Int) -> Double { Double(mm) / 1000 }

    static func makeRoomID(name: String, existing: Set<String>) -> String {
        var slug = ""
        for ch in name.lowercased() {
            switch ch {
            case "ä": slug += "ae"
            case "ö": slug += "oe"
            case "ü": slug += "ue"
            case "ß": slug += "ss"
            case "a"..."z", "0"..."9": slug.append(ch)
            default: slug += "-"
            }
        }
        while slug.contains("--") { slug = slug.replacingOccurrences(of: "--", with: "-") }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.isEmpty { slug = "raum" }
        guard existing.contains(slug) else { return slug }
        var n = 2
        while existing.contains("\(slug)-\(n)") { n += 1 }
        return "\(slug)-\(n)"
    }

    static func program(for project: Project) -> PlanProgram {
        PlanProgram(
            plot: PlanPlot(widthMm: mm(project.plotWidth), depthMm: mm(project.plotDepth), northDegrees: project.northDegrees),
            envelope: PlanRect(xMm: mm(project.envelopeX), yMm: mm(project.envelopeY), widthMm: mm(project.envelopeWidth), depthMm: mm(project.envelopeDepth)),
            rooms: project.sortedProgramRooms.map {
                PlanRoomRequirement(
                    id: $0.roomID, name: $0.name, type: $0.typeRaw, storey: $0.storey,
                    targetAreaM2: $0.targetArea, areaTolerancePct: $0.tolerancePercent,
                    minWidthMm: mm($0.minWidth), priority: $0.isRequired ? "required" : "preferred")
            },
            relationships: (project.programRelations ?? []).map {
                PlanRelationship(from: $0.fromID, to: $0.toID, type: $0.typeRaw, priority: $0.isRequired ? "required" : "preferred")
            })
    }

    static func layout(for variant: Variant) -> (layout: PlanLayout, unlinkedRoomNames: [String]) {
        var placed: [PlanPlacedRoom] = []
        var unlinked: [String] = []
        for room in variant.rooms ?? [] {
            guard let id = room.programID, !id.isEmpty else {
                unlinked.append(room.name)
                continue
            }
            placed.append(PlanPlacedRoom(id: id, xMm: mm(room.x), yMm: mm(room.y), widthMm: mm(room.width), depthMm: mm(room.depth), storey: room.floor))
        }
        return (PlanLayout(rooms: placed), unlinked)
    }

    /// Ersetzt Programm-Räume, Beziehungen und Hülle (für Vorlagen).
    static func importProgram(_ program: PlanProgram, into project: Project, context: ModelContext) {
        for room in project.programRooms ?? [] { context.delete(room) }
        for relation in project.programRelations ?? [] { context.delete(relation) }
        project.programRooms = []
        project.programRelations = []
        project.envelopeX = meters(program.envelope.xMm)
        project.envelopeY = meters(program.envelope.yMm)
        project.envelopeWidth = meters(program.envelope.widthMm)
        project.envelopeDepth = meters(program.envelope.depthMm)
        for (index, dto) in program.rooms.enumerated() {
            let room = ProgramRoom(roomID: dto.id, name: dto.name, type: RoomType(lenient: dto.type), targetArea: dto.targetAreaM2)
            room.tolerancePercent = dto.areaTolerancePct
            room.minWidth = meters(dto.minWidthMm)
            room.isRequired = dto.priority == "required"
            room.storey = dto.storey
            room.sortIndex = index
            context.insert(room)
            project.programRooms?.append(room)
        }
        for dto in program.relationships {
            let relation = ProgramRelation(fromID: dto.from, toID: dto.to, type: dto.type)
            relation.isRequired = dto.priority == "required"
            context.insert(relation)
            project.programRelations?.append(relation)
        }
    }

    static func makeVariant(from layout: PlanLayout, project: Project, name: String, context: ModelContext) -> Variant {
        let variant = Variant(name: name)
        context.insert(variant)
        variant.project = project
        let byID = Dictionary((project.programRooms ?? []).map { ($0.roomID, $0) }, uniquingKeysWith: { first, _ in first })
        for placed in layout.rooms {
            let source = byID[placed.id]
            let room = Room(
                name: source?.name ?? placed.id, type: source?.type ?? .other,
                x: meters(placed.xMm), y: meters(placed.yMm),
                width: meters(placed.widthMm), depth: meters(placed.depthMm), floor: placed.storey)
            room.programID = placed.id
            context.insert(room)
            variant.rooms?.append(room)
        }
        return variant
    }
}
