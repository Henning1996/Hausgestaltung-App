import CoreGraphics
import Foundation
import SwiftData

/// Momentaufnahme eines Grundrisses (Räume, Außenflächen, Türen und Fenster) fürs Rückgängig-Machen.
struct PlanSnapshot: Equatable {
    struct RoomState: Equatable {
        var name: String, typeRaw: String
        var x: Double, y: Double, width: Double, depth: Double
        var floor: Int
        var programID: String?
        var locked: Bool
    }

    struct AreaState: Equatable {
        var name: String, kindRaw: String
        var x: Double, y: Double, width: Double, depth: Double
        var cost: Double?
        var locked: Bool
    }

    struct OpeningState: Equatable {
        var spec: OpeningSpec
        var floor: Int
    }

    var rooms: [RoomState]
    var areas: [AreaState]
    var openings: [OpeningState]
    var openingsGenerated: Bool

    // Nur zum Wiederfinden derselben Objekte; zählt nicht beim Vergleich.
    var roomRefs: [ObjectIdentifier] = []
    var areaRefs: [ObjectIdentifier] = []
    var openingRefs: [ObjectIdentifier] = []

    static func == (l: PlanSnapshot, r: PlanSnapshot) -> Bool {
        l.rooms == r.rooms && l.areas == r.areas && l.openings == r.openings && l.openingsGenerated == r.openingsGenerated
    }
}

extension Variant {
    var snapshot: PlanSnapshot {
        let rooms = rooms ?? [], areas = outdoorAreas ?? [], openings = openings ?? []
        return PlanSnapshot(
            rooms: rooms.map { .init(name: $0.name, typeRaw: $0.typeRaw, x: $0.x, y: $0.y, width: $0.width, depth: $0.depth,
                                     floor: $0.floor, programID: $0.programID, locked: $0.isLocked) },
            areas: areas.map { .init(name: $0.name, kindRaw: $0.kindRaw, x: $0.x, y: $0.y, width: $0.width, depth: $0.depth,
                                     cost: $0.costPerSquareMeter, locked: $0.isLocked) },
            openings: openings.map { .init(spec: $0.spec, floor: $0.floor) },
            openingsGenerated: openingsGenerated,
            roomRefs: rooms.map { ObjectIdentifier($0) }, areaRefs: areas.map { ObjectIdentifier($0) },
            openingRefs: openings.map { ObjectIdentifier($0) })
    }

    /// Stellt die Momentaufnahme wieder her. Vorhandene Objekte werden weiterverwendet, fehlende neu angelegt,
    /// überzählige gelöscht.
    func restore(_ snapshot: PlanSnapshot, context: ModelContext) {
        /// Ordnet jedem Eintrag ein vorhandenes Objekt zu (bevorzugt dasselbe wie bei der Aufnahme).
        func assign<T: AnyObject>(_ live: [T], refs: [ObjectIdentifier], count: Int) -> (matched: [T?], extra: [T]) {
            var pool = Dictionary(live.map { (ObjectIdentifier($0), $0) }, uniquingKeysWith: { a, _ in a })
            var matched: [T?] = (0..<count).map { i in i < refs.count ? pool.removeValue(forKey: refs[i]) : nil }
            var rest = live.filter { pool[ObjectIdentifier($0)] != nil }
            for i in matched.indices where matched[i] == nil && !rest.isEmpty { matched[i] = rest.removeFirst() }
            return (matched, rest)
        }

        let r = assign(rooms ?? [], refs: snapshot.roomRefs, count: snapshot.rooms.count)
        for (state, existing) in zip(snapshot.rooms, r.matched) {
            let room = existing ?? {
                let new = Room(name: state.name, type: .other, x: 0, y: 0, width: 1, depth: 1)
                context.insert(new)
                rooms?.append(new)
                return new
            }()
            room.name = state.name; room.typeRaw = state.typeRaw
            room.x = state.x; room.y = state.y; room.width = state.width; room.depth = state.depth
            room.floor = state.floor; room.programID = state.programID; room.isLocked = state.locked
        }
        for extra in r.extra {
            rooms?.removeAll { $0 === extra }
            context.delete(extra)
        }

        let a = assign(outdoorAreas ?? [], refs: snapshot.areaRefs, count: snapshot.areas.count)
        for (state, existing) in zip(snapshot.areas, a.matched) {
            let area = existing ?? {
                let new = OutdoorArea(name: state.name, kind: .other, x: 0, y: 0, width: 1, depth: 1)
                context.insert(new)
                outdoorAreas?.append(new)
                return new
            }()
            area.name = state.name; area.kindRaw = state.kindRaw
            area.x = state.x; area.y = state.y; area.width = state.width; area.depth = state.depth
            area.costPerSquareMeter = state.cost; area.isLocked = state.locked
        }
        for extra in a.extra {
            outdoorAreas?.removeAll { $0 === extra }
            context.delete(extra)
        }

        let o = assign(openings ?? [], refs: snapshot.openingRefs, count: snapshot.openings.count)
        for (state, existing) in zip(snapshot.openings, o.matched) {
            if let opening = existing {
                opening.apply(state.spec)
                opening.floor = state.floor
            } else {
                let new = Opening(spec: state.spec, floor: state.floor)
                context.insert(new)
                openings?.append(new)
            }
        }
        for extra in o.extra {
            openings?.removeAll { $0 === extra }
            context.delete(extra)
        }
        openingsGenerated = snapshot.openingsGenerated
    }
}

extension Opening {
    func apply(_ spec: OpeningSpec) {
        kindRaw = spec.kind.rawValue
        x = Double(spec.center.x)
        y = Double(spec.center.y)
        axisRaw = spec.axis.rawValue
        width = Double(spec.width)
        swingSign = spec.swingSign
        hingeAtStart = spec.hingeAtStart
    }
}

/// Verlauf fürs Rückgängig-Machen und Wiederholen.
struct UndoStack {
    static let limit = 50
    private(set) var past: [PlanSnapshot] = []
    private(set) var future: [PlanSnapshot] = []

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    /// Vor einer Änderung aufrufen: merkt sich den Stand davor.
    mutating func record(_ before: PlanSnapshot) {
        if past.last == before { return }
        past.append(before)
        if past.count > Self.limit { past.removeFirst() }
        future = []
    }

    /// Nach einer Geste ohne Wirkung: der zuletzt gemerkte Stand wird wieder vergessen.
    mutating func dropIfUnchanged(_ current: PlanSnapshot) {
        if past.last == current { past.removeLast() }
    }

    /// Gibt den Stand zurück, der wiederhergestellt werden soll.
    mutating func undo(current: PlanSnapshot) -> PlanSnapshot? {
        guard let previous = past.popLast() else { return nil }
        future.append(current)
        return previous
    }

    mutating func redo(current: PlanSnapshot) -> PlanSnapshot? {
        guard let next = future.popLast() else { return nil }
        past.append(current)
        return next
    }
}
