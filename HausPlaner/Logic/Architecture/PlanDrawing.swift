import CoreGraphics
import Foundation
import SwiftData

/// Alles, was der Zeichner für einen Grundriss braucht (Meter, Lagekoordinaten).
struct PlanDrawing {
    var rooms: [PlanRoom]
    var walls: [WallSegment]
    var openings: [OpeningSpec]
    var furniture: [FurnitureItem]
    var bounds: CGRect

    static func make(rooms: [PlanRoom], openings: [OpeningSpec], showFurniture: Bool) -> PlanDrawing {
        let furniture = showFurniture ? rooms.flatMap { FurnitureLayout.items(for: $0, openings: openings) } : []
        let bounds = rooms.dropFirst().reduce(rooms.first?.rect ?? .zero) { $0.union($1.rect) }
        return PlanDrawing(rooms: rooms, walls: WallBuilder.walls(rooms: rooms), openings: openings, furniture: furniture, bounds: bounds)
    }

    /// Zeichnung eines Geschosses eines Server-Kandidaten; Öffnungen frisch vom Planer.
    static func make(layout: PlanLayout, program: PlanProgram, northDegrees: Double, showFurniture: Bool, storey: Int = 0) -> PlanDrawing {
        let info = Dictionary(program.rooms.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let rooms = layout.rooms.filter { $0.storey == storey }.map { placed in
            PlanRoom(
                key: placed.id, name: info[placed.id]?.name ?? placed.id,
                type: RoomType(lenient: info[placed.id]?.type ?? ""),
                rect: CGRect(x: PlanMapping.meters(placed.xMm), y: PlanMapping.meters(placed.yMm),
                             width: PlanMapping.meters(placed.widthMm), height: PlanMapping.meters(placed.depthMm)))
        }
        let links = program.relationships.map { RoomLink(a: $0.from, b: $0.to, open: $0.type == "open_connection") }
        let plan = OpeningPlanner.plan(rooms: rooms, links: links, northDegrees: northDegrees, includeEntrance: storey == 0,
                                       entranceSide: program.entranceSide.flatMap(PlotSide.init(rawValue:)))
        return make(rooms: rooms, openings: plan.openings, showFurniture: showFurniture)
    }
}

extension Variant {
    /// Räume eines Geschosses als Planraum; Schlüssel = Programm-ID, sonst „room-<Index>“.
    func planRooms(floor: Int) -> [PlanRoom] {
        let sorted = (rooms ?? []).filter { $0.floor == floor }.sorted {
            ($0.name, $0.x, $0.y) < ($1.name, $1.x, $1.y)
        }
        return sorted.enumerated().map { index, room in
            let id = room.programID ?? ""
            return PlanRoom(
                key: id.isEmpty ? "room-\(index)" : id, name: room.name, type: room.type,
                rect: CGRect(x: room.x, y: room.y, width: room.width, height: room.depth))
        }
    }

    /// Plant Türen und Fenster je Geschoss neu und ersetzt alle gespeicherten Öffnungen.
    @discardableResult
    func regenerateOpenings(project: Project, context: ModelContext) -> OpeningPlan {
        for opening in openings ?? [] { context.delete(opening) }
        openings = []
        let links = project.roomLinks
        var combined = OpeningPlan(openings: [], unreachable: [], withoutWindow: [])
        for floor in Set((rooms ?? []).map(\.floor)).sorted() {
            let planRooms = planRooms(floor: floor)
            guard !planRooms.isEmpty else { continue }
            let plan = OpeningPlanner.plan(rooms: planRooms, links: links, northDegrees: project.northDegrees, includeEntrance: floor == 0,
                                           entranceSide: project.entrancePlanSide)
            for spec in plan.openings {
                let opening = Opening(spec: spec, floor: floor)
                context.insert(opening)
                openings?.append(opening)
            }
            combined.openings += plan.openings
            combined.unreachable += plan.unreachable
            combined.withoutWindow += plan.withoutWindow
        }
        openingsGenerated = true
        return combined
    }

    /// Öffnungen, die auf keiner Wand (mehr) liegen, z. B. nach dem Verschieben eines Raums.
    func detachedOpenings(floor: Int) -> [Opening] {
        let walls = WallBuilder.walls(rooms: planRooms(floor: floor))
        return (openings ?? []).filter { opening in
            guard opening.floor == floor else { return false }
            let along = opening.axis == .horizontal ? opening.x : opening.y
            let across = opening.axis == .horizontal ? opening.y : opening.x
            let lo = along - opening.width / 2, hi = along + opening.width / 2
            return !walls.contains { wall in
                guard wall.axis == opening.axis else { return false }
                let wallAcross = Double(wall.axis == .horizontal ? wall.start.y : wall.start.x)
                let wallLo = Double(wall.axis == .horizontal ? wall.start.x : wall.start.y)
                let wallHi = Double(wall.axis == .horizontal ? wall.end.x : wall.end.y)
                return abs(wallAcross - across) <= 0.05 && wallLo - 0.01 <= lo && hi <= wallHi + 0.01
            }
        }
    }
}
