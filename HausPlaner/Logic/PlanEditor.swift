import CoreGraphics
import Foundation
import Observation
import SwiftData

/// Was im Bild gerade ausgewählt ist.
enum PlanSelection: Equatable {
    case room(Room)
    case area(OutdoorArea)

    static func == (l: PlanSelection, r: PlanSelection) -> Bool {
        switch (l, r) {
        case let (.room(a), .room(b)): a === b
        case let (.area(a), .area(b)): a === b
        default: false
        }
    }
}

/// Alle Änderungen am Grundriss laufen hier durch: So bleibt das Haus zusammenhängend,
/// Türen und Fenster wandern mit, und jeder Schritt lässt sich zurücknehmen.
@MainActor
@Observable
final class PlanEditor {
    let project: Project
    let variant: Variant
    @ObservationIgnored private let context: ModelContext

    var selection: PlanSelection?
    private(set) var undoStack = UndoStack()
    /// Räume, deren Größe sich gerade durch Ziehen ändert (zeigen ihre Maße).
    private(set) var resizing: [Room] = []
    /// Lage der gerade gezogenen Wand (für die Hervorhebung).
    private(set) var activeWall: (wall: HouseEditing.Wall, coord: CGFloat)?

    private struct WallDrag {
        var wall: HouseEditing.Wall
        var floor: Int
        var rooms: [Room]
        var start: [EditRoom]
        var openings: [(opening: Opening, spec: OpeningSpec)]
        var range: ClosedRange<CGFloat>
    }

    private struct HouseDrag {
        var rooms: [(room: Room, origin: CGPoint)]
        var openings: [(opening: Opening, origin: CGPoint)]
        var bounds: CGRect
    }

    @ObservationIgnored private var wallDrag: WallDrag?
    @ObservationIgnored private var houseDrag: HouseDrag?

    init(project: Project, variant: Variant, context: ModelContext) {
        self.project = project
        self.variant = variant
        self.context = context
    }

    var plot: CGSize { CGSize(width: project.plotWidth, height: project.plotDepth) }

    func rooms(floor: Int) -> [Room] { (variant.rooms ?? []).filter { $0.floor == floor } }

    static func edit(_ room: Room) -> EditRoom {
        EditRoom(rect: CGRect(x: room.x, y: room.y, width: room.width, height: room.depth), locked: room.isLocked)
    }

    private static func set(_ room: Room, _ rect: CGRect) {
        if room.x != rect.minX { room.x = rect.minX }
        if room.y != rect.minY { room.y = rect.minY }
        if room.width != rect.width { room.width = rect.width }
        if room.depth != rect.height { room.depth = rect.height }
    }

    /// Ziehbare Wände eines Geschosses.
    func walls(floor: Int) -> [HouseEditing.Wall] {
        HouseEditing.walls(rooms(floor: floor).map(Self.edit))
    }

    /// Darf diese Wand bewegt werden (kein gesperrter Raum, noch Platz)?
    func canMove(_ wall: HouseEditing.Wall, floor: Int) -> Bool {
        HouseEditing.range(of: wall, rooms: rooms(floor: floor).map(Self.edit), plot: plot) != nil
    }

    // MARK: Rückgängig

    /// Vor jeder Änderung: Stand merken.
    func begin() { undoStack.record(variant.snapshot) }

    /// Nach einer Änderung: leere Schritte vergessen, sichern, Auswahl prüfen.
    func end() {
        undoStack.dropIfUnchanged(variant.snapshot)
        validateSelection()
        try? context.save()
    }

    func undo() {
        guard let target = undoStack.undo(current: variant.snapshot) else { return }
        variant.restore(target, context: context)
        validateSelection()
        try? context.save()
    }

    func redo() {
        guard let target = undoStack.redo(current: variant.snapshot) else { return }
        variant.restore(target, context: context)
        validateSelection()
        try? context.save()
    }

    /// Hebt die Auswahl auf, wenn das Element nicht mehr zum Grundriss gehört.
    func validateSelection() {
        switch selection {
        case .room(let room): if !(variant.rooms ?? []).contains(where: { $0 === room }) || room.isDeleted { selection = nil }
        case .area(let area): if !(variant.outdoorAreas ?? []).contains(where: { $0 === area }) || area.isDeleted { selection = nil }
        case nil: break
        }
    }

    // MARK: Wand ziehen

    /// Beginnt das Ziehen; `false`, wenn die Wand nicht bewegt werden darf.
    func startWallDrag(_ wall: HouseEditing.Wall, floor: Int) -> Bool {
        let objects = rooms(floor: floor)
        let start = objects.map(Self.edit)
        // Dieselbe Wand in der aktuellen Reihenfolge der Räume wiederfinden.
        guard let current = HouseEditing.walls(start).first(where: {
            $0.axis == wall.axis && abs($0.coord - wall.coord) <= HouseEditing.eps && abs($0.lo - wall.lo) <= HouseEditing.eps
        }), let range = HouseEditing.range(of: current, rooms: start, plot: plot) else { return false }
        begin()
        let openings = (variant.openings ?? []).filter { $0.floor == floor }.map { ($0, $0.spec) }
        wallDrag = WallDrag(wall: current, floor: floor, rooms: objects, start: start, openings: openings, range: range)
        resizing = current.rooms.map { objects[$0] }
        activeWall = (current, current.coord)
        return true
    }

    /// Zieht die Wand auf `raw` (Meter); rastet ein und bleibt im erlaubten Bereich.
    func updateWallDrag(to raw: CGFloat) {
        guard let drag = wallDrag else { return }
        let clamped = min(max(raw, drag.range.lowerBound), drag.range.upperBound)
        let coord = HouseEditing.snapped(clamped, wall: drag.wall, rooms: drag.start, range: drag.range)
        guard coord != activeWall?.coord else { return }
        let moved = HouseEditing.moved(drag.wall, to: coord, rooms: drag.start)
        for (room, state) in zip(drag.rooms, moved) { Self.set(room, state.rect) }
        let followed = HouseEditing.followed(drag.openings.map(\.spec), wall: drag.wall, to: coord)
        for (entry, spec) in zip(drag.openings, followed) where entry.opening.spec != spec { entry.opening.apply(spec) }
        activeWall = (drag.wall, coord)
    }

    func endWallDrag() {
        guard let drag = wallDrag else { return }
        wallDrag = nil
        resizing = []
        activeWall = nil
        fixOpenings(floor: drag.floor)
        end()
    }

    /// Setzt Türen und Fenster des Geschosses wieder sauber auf ihre Wände; ohne Wand entfallen sie.
    func fixOpenings(floor: Int) {
        let openings = (variant.openings ?? []).filter { $0.floor == floor }
        let fixed = HouseEditing.reattached(openings.map(\.spec), walls: WallBuilder.walls(rooms: variant.planRooms(floor: floor)))
        for (opening, spec) in zip(openings, fixed) {
            if let spec {
                if opening.spec != spec { opening.apply(spec) }
            } else {
                variant.openings?.removeAll { $0 === opening }
                context.delete(opening)
            }
        }
    }

    // MARK: Räume

    /// Tauscht zwei Räume. `false`, wenn einer gesperrt ist.
    @discardableResult
    func swap(_ a: Room, _ b: Room) -> Bool {
        guard a !== b, a.floor == b.floor, !a.isLocked, !b.isLocked else { return false }
        begin()
        let ra = Self.edit(a).rect, rb = Self.edit(b).rect
        Self.set(a, rb)
        Self.set(b, ra)
        end()
        return true
    }

    /// Raum an dieser Stelle (Meter), außer `except`.
    func room(at point: CGPoint, floor: Int, except: Room? = nil) -> Room? {
        rooms(floor: floor).first { $0 !== except && Self.edit($0).rect.contains(point) }
    }

    /// Teilt den Raum in zwei; der neue Teil bekommt eine Tür zum alten.
    @discardableResult
    func split(_ room: Room) -> Bool {
        guard !room.isLocked, let parts = HouseEditing.split(Self.edit(room).rect) else { return false }
        begin()
        Self.set(room, parts.0)
        let new = Room(name: PlanMapping.uniqueName(room.name, existing: Set((variant.rooms ?? []).map(\.name))),
                       type: room.type, x: parts.1.minX, y: parts.1.minY, width: parts.1.width, depth: parts.1.height, floor: room.floor)
        context.insert(new)
        variant.rooms?.append(new)
        fixOpenings(floor: room.floor)
        let cut = CGPoint(x: parts.1.minX == parts.0.minX ? parts.1.midX : parts.1.minX,
                          y: parts.1.minY == parts.0.minY ? parts.1.midY : parts.1.minY)
        let walls = WallBuilder.walls(rooms: variant.planRooms(floor: room.floor))
        let existing = (variant.openings ?? []).filter { $0.floor == room.floor }.map(\.spec)
        if let spec = OpeningEditing.newOpening(at: cut, walls: walls, existing: existing) {
            let opening = Opening(spec: spec, floor: room.floor)
            context.insert(opening)
            variant.openings?.append(opening)
        }
        selection = .room(new)
        end()
        return true
    }

    /// Neuer Raum direkt am Haus.
    func addRoom(_ type: RoomType, floor: Int) {
        begin()
        let size = CGSize(width: 3, height: 3)
        let spot = HouseEditing.attachSpot(size: size, rooms: rooms(floor: floor).map { Self.edit($0).rect }, plot: plot)
        let room = Room(name: PlanMapping.uniqueName(type.label, existing: Set((variant.rooms ?? []).map(\.name))),
                        type: type, x: spot.minX, y: spot.minY, width: spot.width, depth: spot.height, floor: floor)
        context.insert(room)
        variant.rooms?.append(room)
        selection = .room(room)
        end()
    }

    func delete(_ room: Room) {
        begin()
        let floor = room.floor
        variant.rooms?.removeAll { $0 === room }
        context.delete(room)
        fixOpenings(floor: floor)
        selection = nil
        end()
    }

    // MARK: Ganzes Haus verschieben

    func startHouseDrag() -> Bool {
        let all = variant.rooms ?? []
        guard !all.isEmpty, !all.contains(where: \.isLocked),
              let bounds = HouseEditing.bounds(all.map { Self.edit($0).rect }) else { return false }
        begin()
        houseDrag = HouseDrag(rooms: all.map { ($0, CGPoint(x: $0.x, y: $0.y)) },
                              openings: (variant.openings ?? []).map { ($0, CGPoint(x: $0.x, y: $0.y)) }, bounds: bounds)
        return true
    }

    func updateHouseDrag(translation: CGSize) {
        guard let drag = houseDrag else { return }
        let offset = HouseEditing.houseOffset(translation, bounds: drag.bounds, plot: plot)
        for entry in drag.rooms {
            let x = entry.origin.x + offset.width, y = entry.origin.y + offset.height
            if entry.room.x != x { entry.room.x = x }
            if entry.room.y != y { entry.room.y = y }
        }
        for entry in drag.openings {
            let x = entry.origin.x + offset.width, y = entry.origin.y + offset.height
            if entry.opening.x != x { entry.opening.x = x }
            if entry.opening.y != y { entry.opening.y = y }
        }
    }

    func endHouseDrag() {
        guard houseDrag != nil else { return }
        houseDrag = nil
        end()
    }

    // MARK: Außenflächen

    /// Führungslinien fürs Einrasten einer Fläche: Haus (Erdgeschoss) und die anderen Flächen.
    func guides(for area: OutdoorArea?) -> [CGRect] {
        rooms(floor: 0).map { Self.edit($0).rect }
            + (variant.outdoorAreas ?? []).filter { $0 !== area }.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth) }
    }

    func addArea(_ kind: OutdoorKind) {
        begin()
        let size = CGSize(width: 4, height: 3)
        let house = HouseEditing.bounds(rooms(floor: 0).map { Self.edit($0).rect })
        // Unter dem Haus, sonst in der Grundstücksmitte.
        let raw = house.map { CGRect(x: $0.minX, y: $0.maxY, width: size.width, height: size.height) }
            ?? CGRect(x: (plot.width - size.width) / 2, y: (plot.height - size.height) / 2, width: size.width, height: size.height)
        let rect = AreaEditing.moved(raw, guides: guides(for: nil), plot: plot)
        let area = OutdoorArea(name: kind.label, kind: kind, x: rect.minX, y: rect.minY, width: rect.width, depth: rect.height)
        context.insert(area)
        variant.outdoorAreas?.append(area)
        selection = .area(area)
        end()
    }

    func delete(_ area: OutdoorArea) {
        begin()
        variant.outdoorAreas?.removeAll { $0 === area }
        context.delete(area)
        selection = nil
        end()
    }

    static func set(_ area: OutdoorArea, _ rect: CGRect) {
        if area.x != rect.minX { area.x = rect.minX }
        if area.y != rect.minY { area.y = rect.minY }
        if area.width != rect.width { area.width = rect.width }
        if area.depth != rect.height { area.depth = rect.height }
    }

    // MARK: Türen und Fenster

    func addOpening(at point: CGPoint, floor: Int) {
        let walls = WallBuilder.walls(rooms: variant.planRooms(floor: floor))
        let existing = (variant.openings ?? []).filter { $0.floor == floor }.map(\.spec)
        guard let spec = OpeningEditing.newOpening(at: point, walls: walls, existing: existing) else { return }
        begin()
        let opening = Opening(spec: spec, floor: floor)
        context.insert(opening)
        variant.openings?.append(opening)
        end()
    }

    func regenerateOpenings() {
        begin()
        variant.regenerateOpenings(project: project, context: context)
        end()
    }
}
