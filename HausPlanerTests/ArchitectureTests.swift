import XCTest
import CoreGraphics
import SwiftData
import SwiftUI
import UIKit
@testable import HausPlaner

final class ArchitectureTests: XCTestCase {
    private func room(_ key: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, type: RoomType = .living) -> PlanRoom {
        PlanRoom(key: key, name: key.uppercased(), type: type, rect: CGRect(x: x, y: y, width: w, height: h))
    }

    private func sum(_ walls: [WallSegment], _ kind: WallKind) -> CGFloat {
        walls.filter { $0.kind == kind }.reduce(0) { $0 + $1.length }
    }

    func testSingleRoomHasFourExteriorWalls() {
        let walls = WallBuilder.walls(rooms: [room("a", 0, 0, 4, 3)])
        XCTAssertEqual(walls.count, 4)
        XCTAssertTrue(walls.allSatisfy { $0.kind == .exterior })
        XCTAssertEqual(sum(walls, .exterior), 14, accuracy: 0.001)
        let top = walls.first { $0.axis == .horizontal && $0.start.y == 0 }
        XCTAssertEqual(top?.outwardNormal, CGVector(dx: 0, dy: -1))
    }

    func testTwoAdjacentRoomsShareOneInteriorWall() {
        let walls = WallBuilder.walls(rooms: [room("a", 0, 0, 4, 3), room("b", 4, 0, 3, 3)])
        let interior = walls.filter { $0.kind == .interior }
        XCTAssertEqual(interior.count, 1)
        XCTAssertEqual(interior[0].length, 3, accuracy: 0.001)
        XCTAssertEqual(interior[0].roomKeys, ["a", "b"])
        XCTAssertEqual(sum(walls, .exterior), 20, accuracy: 0.001)
    }

    func testPartialOverlapSplitsEdge() {
        let walls = WallBuilder.walls(rooms: [room("a", 0, 0, 6, 3), room("b", 2, 3, 2, 2)])
        let interior = walls.filter { $0.kind == .interior }
        XCTAssertEqual(interior.count, 1)
        XCTAssertEqual(interior[0].length, 2, accuracy: 0.001)
        XCTAssertEqual(interior[0].start.y, 3, accuracy: 0.001)
        let bottomA = walls.filter { $0.kind == .exterior && $0.roomKeys == ["a"] && $0.axis == .horizontal && abs($0.start.y - 3) < 0.001 }
        XCTAssertEqual(bottomA.count, 2)
        XCTAssertTrue(bottomA.allSatisfy { abs($0.length - 2) < 0.001 })
    }

    func testSmallGapStillCountsAsShared() {
        let walls = WallBuilder.walls(rooms: [room("a", 0, 0, 4, 3), room("b", 4.1, 0, 3, 3)])
        let interior = walls.filter { $0.kind == .interior }
        XCTAssertEqual(interior.count, 1)
        XCTAssertEqual(interior[0].length, 3, accuracy: 0.001)
        XCTAssertEqual(interior[0].start.x, 4.05, accuracy: 0.001)
        XCTAssertEqual(interior[0].axis, .vertical)
        XCTAssertNil(interior[0].outwardNormal)
        XCTAssertEqual(WallBuilder.sharedSegments(room("a", 0, 0, 4, 3), room("b", 4.1, 0, 3, 3)).count, 1)
    }

    func testGapTooLargeIsExterior() {
        let walls = WallBuilder.walls(rooms: [room("a", 0, 0, 4, 3), room("b", 4.3, 0, 3, 3)])
        XCTAssertTrue(walls.filter { $0.kind == .interior }.isEmpty)
        XCTAssertEqual(sum(walls, .exterior), 26, accuracy: 0.001)
    }

    // MARK: - OpeningPlanner

    private func onLine(_ o: OpeningSpec, _ w: WallSegment) -> Bool {
        guard o.axis == w.axis else { return false }
        if w.axis == .horizontal {
            return abs(o.center.y - w.start.y) < 0.001 && o.center.x >= w.start.x - 0.001 && o.center.x <= w.end.x + 0.001
        }
        return abs(o.center.x - w.start.x) < 0.001 && o.center.y >= w.start.y - 0.001 && o.center.y <= w.end.y + 0.001
    }

    /// Türen zwischen zwei Räumen: Öffnung (keine Haustür/Fenster) auf einer ihrer gemeinsamen Wände.
    private func doors(between a: PlanRoom, _ b: PlanRoom, in plan: OpeningPlan) -> [OpeningSpec] {
        let shared = WallBuilder.sharedSegments(a, b)
        return plan.openings.filter { o in
            (o.kind == .door || o.kind == .passage) && shared.contains { onLine(o, $0) }
        }
    }

    func testCompassFacing() {
        XCTAssertEqual(Compass.facing(CGVector(dx: 0, dy: -1), northDegrees: 0), .north)
        XCTAssertEqual(Compass.facing(CGVector(dx: 0, dy: -1), northDegrees: 90), .west)
        XCTAssertEqual(Compass.facing(CGVector(dx: 1, dy: 0), northDegrees: 0), .east)
        XCTAssertEqual(Compass.facing(CGVector(dx: 0, dy: 1), northDegrees: 180), .north)
    }

    func testEntranceDoorOnHallwayExteriorWall() {
        let diele = room("diele", 0, 0, 3, 3, type: .hallway)
        let wohnen = room("wohnen", 3, 0, 5, 5, type: .living)
        let plan = OpeningPlanner.plan(rooms: [wohnen, diele], links: [], northDegrees: 0)
        let entrances = plan.openings.filter { $0.kind == .entrance }
        XCTAssertEqual(entrances.count, 1)
        XCTAssertEqual(entrances.first?.width ?? 0, 1.01, accuracy: 0.001)
        let dieleExterior = WallBuilder.walls(rooms: [wohnen, diele]).filter { $0.kind == .exterior && $0.roomKeys == ["diele"] }
        XCTAssertTrue(dieleExterior.contains { onLine(entrances[0], $0) })
    }

    func testOpenConnectionBecomesPassage() {
        let wohnen = room("wohnen", 0, 0, 5, 4, type: .living)
        let kueche = room("kueche", 5, 0, 4, 4, type: .kitchen)
        let open = OpeningPlanner.plan(rooms: [wohnen, kueche], links: [RoomLink(a: "wohnen", b: "kueche", open: true)], northDegrees: 0)
        let passages = open.openings.filter { $0.kind == .passage }
        XCTAssertEqual(passages.count, 1)
        XCTAssertEqual(passages.first?.width ?? 0, 2.5, accuracy: 0.001)
        XCTAssertTrue(open.openings.filter { $0.kind == .door }.isEmpty)

        let closed = OpeningPlanner.plan(rooms: [wohnen, kueche], links: [RoomLink(a: "wohnen", b: "kueche", open: false)], northDegrees: 0)
        let doorList = closed.openings.filter { $0.kind == .door }
        XCTAssertEqual(doorList.count, 1)
        XCTAssertEqual(doorList.first?.width ?? 0, 0.885, accuracy: 0.001)
        XCTAssertTrue(closed.openings.filter { $0.kind == .passage }.isEmpty)
    }

    private func referenceRooms() -> [PlanRoom] {
        [
            room("diele", 4, 3, 3, 3, type: .hallway),
            room("wohnen", 0, 0, 4, 6, type: .living),
            room("kueche", 4, 0, 3, 3, type: .kitchen),
            room("speis", 7, 0, 2, 3, type: .storage),
            room("buero", 7, 3, 3, 3, type: .office),
            room("wc", 4, 6, 3, 2, type: .wc),
        ]
    }

    func testEveryRoomReachable() {
        let rooms = referenceRooms()
        let byKey = Dictionary(uniqueKeysWithValues: rooms.map { ($0.key, $0) })
        let plan = OpeningPlanner.plan(rooms: rooms, links: [], northDegrees: 0)
        XCTAssertEqual(plan.unreachable, [])
        XCTAssertEqual(doors(between: byKey["kueche"]!, byKey["speis"]!, in: plan).count, 1)
        let wcDoors = doors(between: byKey["diele"]!, byKey["wc"]!, in: plan)
        XCTAssertEqual(wcDoors.count, 1)
        XCTAssertEqual(wcDoors.first?.width ?? 0, 0.76, accuracy: 0.001)
        // Speisekammer nie über das Büro (kein Durchgangsraum-Vorrang vor Küche)
        XCTAssertTrue(doors(between: byKey["buero"]!, byKey["speis"]!, in: plan).isEmpty)
    }

    func testNoDoorThroughBathroom() {
        let diele = room("diele", 0, 0, 3, 3, type: .hallway)
        let bad = room("bad", 3, 0, 3, 3, type: .bath)
        let kind = room("kind", 6, 0, 3, 3, type: .child)
        let plan = OpeningPlanner.plan(rooms: [diele, bad, kind], links: [], northDegrees: 0)
        XCTAssertEqual(plan.unreachable, ["kind"])
        XCTAssertEqual(doors(between: diele, bad, in: plan).count, 1)
        XCTAssertTrue(doors(between: bad, kind, in: plan).isEmpty)
    }

    func testUnreachableRoomReported() {
        let diele = room("diele", 0, 0, 3, 3, type: .hallway)
        let buero = room("buero", 3, 2, 3, 3, type: .office)       // nur 1,0 m gemeinsame Wand
        let gast = room("gast", 10, 10, 3, 3, type: .bedroom)      // ohne Nachbarn
        let plan = OpeningPlanner.plan(rooms: [diele, buero, gast], links: [], northDegrees: 0)
        XCTAssertEqual(plan.unreachable, ["buero", "gast"])
        XCTAssertTrue(plan.openings.filter { $0.kind == .door }.isEmpty)
    }

    func testWindowsFollowOrientation() {
        let diele = room("diele", 0, 0, 2, 5, type: .hallway)
        let wohnen = room("wohnen", 2, 0, 6, 5, type: .living)
        let lager = room("lager", 8, 0, 2, 5, type: .storage)
        let plan = OpeningPlanner.plan(rooms: [diele, wohnen, lager], links: [], northDegrees: 0)
        let wohnFenster = plan.openings.filter { $0.kind == .window && $0.center.x > 2 && $0.center.x < 8 && $0.axis == .horizontal }
        XCTAssertFalse(wohnFenster.isEmpty)
        XCTAssertTrue(wohnFenster.allSatisfy { abs($0.center.y - 5) < 0.001 })
        XCTAssertGreaterThanOrEqual(wohnFenster.reduce(0) { $0 + $1.width }, 3.0 - 0.001)
        XCTAssertTrue(wohnFenster.allSatisfy { $0.width <= 2.0 + 0.001 })

        let oben = room("a_oben", 0, 0, 4, 3, type: .storage)
        let schlafen = room("schlafen", 0, 3, 4, 4, type: .bedroom)
        let unten = room("z_unten", 0, 7, 4, 3, type: .storage)
        let plan2 = OpeningPlanner.plan(rooms: [oben, schlafen, unten], links: [], northDegrees: 0)
        let fenster = plan2.openings.filter { $0.kind == .window }
        XCTAssertFalse(fenster.isEmpty)
        XCTAssertTrue(fenster.allSatisfy { $0.axis == .vertical && abs($0.center.x - 4) < 0.001 })
    }

    private func grid(center: RoomType) -> [PlanRoom] {
        var rooms: [PlanRoom] = []
        for row in 0..<3 {
            for col in 0..<3 {
                let isCenter = row == 1 && col == 1
                rooms.append(room(isCenter ? "mitte" : "r\(row)\(col)", CGFloat(col) * 3, CGFloat(row) * 3, 3, 3,
                                  type: isCenter ? center : (row == 0 && col == 1 ? .hallway : .other)))
            }
        }
        return rooms
    }

    func testInnerRoomHasNoWindow() {
        let wcPlan = OpeningPlanner.plan(rooms: grid(center: .wc), links: [], northDegrees: 0)
        let inner = CGRect(x: 3, y: 3, width: 3, height: 3)
        XCTAssertTrue(wcPlan.openings.filter { $0.kind == .window && inner.contains($0.center) }.isEmpty)
        XCTAssertTrue(wcPlan.withoutWindow.contains("mitte"))

        let lagerPlan = OpeningPlanner.plan(rooms: grid(center: .storage), links: [], northDegrees: 0)
        XCTAssertFalse(lagerPlan.withoutWindow.contains("mitte"))
    }

    func testWindowsKeepDistanceFromDoors() {
        let layouts: [[PlanRoom]] = [
            referenceRooms(),
            [room("diele", 0, 0, 2, 5, type: .hallway), room("wohnen", 2, 0, 6, 5, type: .living)],
            // Innenwand-Stück fluchtet mit Außenwand-Stück
            [room("diele", 0, 0, 3, 3, type: .hallway), room("kind", 0, 3, 6, 4, type: .child), room("bad", 3, 0, 3, 3, type: .bath)],
        ]
        for rooms in layouts {
            let plan = OpeningPlanner.plan(rooms: rooms, links: [], northDegrees: 0)
            let windows = plan.openings.filter { $0.kind == .window }
            let others = plan.openings.filter { $0.kind != .window }
            XCTAssertFalse(windows.isEmpty)
            for w in windows {
                for o in others + windows where o != w && o.axis == w.axis {
                    let sameLine = w.axis == .horizontal ? abs(o.center.y - w.center.y) <= 0.15 : abs(o.center.x - w.center.x) <= 0.15
                    guard sameLine else { continue }
                    let dist = w.axis == .horizontal ? abs(o.center.x - w.center.x) : abs(o.center.y - w.center.y)
                    XCTAssertGreaterThanOrEqual(dist - (o.width + w.width) / 2, 0.30 - 0.001, "\(w) vs \(o)")
                }
            }
        }
    }

    func testDoorWidthsAndLabels() {
        XCTAssertEqual(OpeningPlanner.doorWidth(for: .wc), 0.76, accuracy: 0.001)
        XCTAssertEqual(OpeningPlanner.doorWidth(for: .storage), 0.76, accuracy: 0.001)
        XCTAssertEqual(OpeningPlanner.doorWidth(for: .technical), 0.76, accuracy: 0.001)
        XCTAssertEqual(OpeningPlanner.doorWidth(for: .bedroom), 0.885, accuracy: 0.001)
        XCTAssertEqual(OpeningKind.entrance.label, "Haustür")
        XCTAssertEqual(OpeningKind.passage.label, "Durchgang")
    }

    func testDoorSwingAndHinge() {
        let diele = room("diele", 0, 0, 3, 3, type: .hallway)
        let kind = room("kind", 0, 3, 4, 4, type: .child)
        let plan = OpeningPlanner.plan(rooms: [diele, kind], links: [], northDegrees: 0)
        let d = doors(between: diele, kind, in: plan)
        XCTAssertEqual(d.count, 1)
        guard let door = d.first else { return }
        XCTAssertEqual(door.axis, .horizontal)
        XCTAssertEqual(door.center.x, 0.15 + 0.885 / 2, accuracy: 0.001)
        XCTAssertEqual(door.swingSign, 1)      // in das Kinderzimmer (unterhalb)
        XCTAssertTrue(door.hingeAtStart)
    }

    func testPlanIsDeterministic() {
        let rooms = referenceRooms()
        let a = OpeningPlanner.plan(rooms: rooms, links: [], northDegrees: 30)
        let b = OpeningPlanner.plan(rooms: rooms.reversed(), links: [], northDegrees: 30)
        XCTAssertEqual(a.openings, b.openings)
        XCTAssertEqual(a.unreachable, b.unreachable)
        XCTAssertEqual(a.withoutWindow, b.withoutWindow)
    }

    // MARK: - Möbel

    private func door(x: CGFloat, y: CGFloat, width: CGFloat = 0.885, swing: Int = 1) -> OpeningSpec {
        OpeningSpec(kind: .door, center: CGPoint(x: x, y: y), axis: .horizontal, width: width, swingSign: swing, hingeAtStart: true)
    }

    private func inner(_ r: PlanRoom) -> CGRect { r.rect.insetBy(dx: 0.06, dy: 0.06) }

    private func assertValid(_ items: [FurnitureItem], in r: PlanRoom, file: StaticString = #filePath, line: UInt = #line) {
        let box = inner(r).insetBy(dx: -0.001, dy: -0.001)
        for (i, a) in items.enumerated() {
            XCTAssertTrue(box.contains(a.rect), "\(a) liegt nicht im Raum", file: file, line: line)
            for b in items[(i + 1)...] {
                XCTAssertFalse(a.rect.insetBy(dx: 0.001, dy: 0.001).intersects(b.rect), "\(a) überschneidet \(b)", file: file, line: line)
            }
        }
    }

    func testBedroomGetsBedAndWardrobe() {
        let r = room("s", 0, 0, 4, 4, type: .bedroom)
        let items = FurnitureLayout.items(for: r, openings: [door(x: 0.6, y: 4)])
        XCTAssertTrue(items.contains { $0.symbol == .doubleBed })
        XCTAssertTrue(items.contains { $0.symbol == .wardrobe })
        XCTAssertEqual(items.filter { $0.symbol == .nightstand }.count, 2)
        assertValid(items, in: r)
    }

    func testNothingBlocksDoorSwing() {
        // Tür in der Unterkante, Aufschlag nach oben in den Raum.
        for type in RoomType.allCases {
            let r = room("x", 0, 0, 3, 3, type: type)
            let d = door(x: 1.0, y: 3, swing: -1)
            let items = FurnitureLayout.items(for: r, openings: [d])
            let square = CGRect(x: 1.0 - 0.885 / 2, y: 3 - 0.885, width: 0.885, height: 0.885)
            for item in items {
                XCTAssertFalse(item.rect.insetBy(dx: 0.001, dy: 0.001).intersects(square), "\(type): \(item)")
            }
            assertValid(items, in: r)
        }
    }

    func testDoorSwingingIntoNeighbourStillKeepsDoorwayClear() {
        let r = room("x", 0, 0, 3, 3, type: .living)
        let items = FurnitureLayout.items(for: r, openings: [door(x: 1.0, y: 3, swing: 1)])
        let strip = CGRect(x: 1.0 - 0.885 / 2, y: 3 - 0.6, width: 0.885, height: 0.6)
        for item in items { XCTAssertFalse(item.rect.insetBy(dx: 0.001, dy: 0.001).intersects(strip)) }
    }

    func testTinyRoomDropsWhatDoesNotFit() {
        let store = room("a", 0, 0, 1.0, 1.5, type: .storage)
        let storeItems = FurnitureLayout.items(for: store, openings: [door(x: 0.5, y: 1.5, width: 0.76, swing: -1)])
        XCTAssertTrue(storeItems.allSatisfy { $0.symbol == .shelf })
        XCTAssertLessThanOrEqual(storeItems.count, 1)
        assertValid(storeItems, in: store)

        let bath = room("b", 0, 0, 1.5, 1.5, type: .bath)
        let bathItems = FurnitureLayout.items(for: bath, openings: [door(x: 0.4, y: 1.5, swing: -1)])
        XCTAssertFalse(bathItems.contains { $0.symbol == .bathtub })
        assertValid(bathItems, in: bath)
    }

    func testItemsDoNotOverlap() {
        let r = room("w", 0, 0, 6, 5, type: .living)
        let items = FurnitureLayout.items(for: r, openings: [door(x: 1.0, y: 5, swing: -1)])
        XCTAssertTrue(items.contains { $0.symbol == .sofa })
        assertValid(items, in: r)
    }

    func testTechnicalRoomIsEmpty() {
        XCTAssertTrue(FurnitureLayout.items(for: room("t", 0, 0, 3, 3, type: .technical), openings: []).isEmpty)
        XCTAssertTrue(FurnitureLayout.items(for: room("o", 0, 0, 3, 3, type: .other), openings: []).isEmpty)
    }

    func testDiningHasTableAndSixChairs() {
        let r = room("e", 0, 0, 4, 4, type: .dining)
        let items = FurnitureLayout.items(for: r, openings: [])
        XCTAssertEqual(items.filter { $0.symbol == .diningTable }.count, 1)
        XCTAssertEqual(items.filter { $0.symbol == .chair }.count, 6)
        assertValid(items, in: r)
    }

    func testKitchenHasCounterWithAppliances() {
        let r = room("k", 0, 0, 4, 3.5, type: .kitchen)
        let items = FurnitureLayout.items(for: r, openings: [door(x: 3.0, y: 3.5, swing: -1)])
        for s in [FurnitureSymbol.sink, .hob, .fridge] { XCTAssertTrue(items.contains { $0.symbol == s }, "\(s)") }
        assertValid(items, in: r)
    }

    func testTallItemsStayAwayFromWindows() {
        let r = room("h", 0, 0, 4, 3, type: .hallway)
        let win = OpeningSpec(kind: .window, center: CGPoint(x: 2, y: 0), axis: .horizontal, width: 3.6, swingSign: 0, hingeAtStart: true)
        let items = FurnitureLayout.items(for: r, openings: [win])
        let zone = CGRect(x: 0.2, y: 0, width: 3.6, height: 0.3)
        for item in items { XCTAssertFalse(item.rect.intersects(zone)) }
    }

    func testFurnitureIsDeterministic() {
        let r = room("w", 0, 0, 5, 4, type: .bedroom)
        let o = [door(x: 1.0, y: 4, swing: -1)]
        XCTAssertEqual(FurnitureLayout.items(for: r, openings: o), FurnitureLayout.items(for: r, openings: o))
    }

    // MARK: - Öffnungen speichern (Task 4)

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return ModelContext(container)
    }

    private func houseVariant(_ context: ModelContext) -> (Project, Variant) {
        let project = Project(name: "P")
        context.insert(project)
        let variant = Variant(name: "V")
        context.insert(variant)
        variant.project = project
        for (name, type, x, w) in [("Diele", RoomType.hallway, 0.0, 3.0), ("Wohnen", RoomType.living, 3.0, 5.0)] {
            let r = Room(name: name, type: type, x: x, y: 0, width: w, depth: 4)
            r.programID = name.lowercased()
            context.insert(r)
            variant.rooms?.append(r)
        }
        return (project, variant)
    }

    func testOldVariantDefaults() throws {
        let context = try makeContext()
        let variant = Variant(name: "V")
        context.insert(variant)
        XCTAssertEqual(variant.openings?.count, 0)
        XCTAssertFalse(variant.openingsGenerated)
    }

    func testRegenerateCreatesOpeningsAndSetsFlag() throws {
        let context = try makeContext()
        let (project, variant) = houseVariant(context)
        let plan = variant.regenerateOpenings(project: project, context: context)
        XCTAssertFalse(plan.openings.isEmpty)
        XCTAssertTrue(variant.openingsGenerated)
        let count = variant.openings?.count ?? 0
        XCTAssertEqual(count, plan.openings.count)
        XCTAssertTrue((variant.openings ?? []).contains { $0.kind == .entrance })
        _ = variant.regenerateOpenings(project: project, context: context)
        XCTAssertEqual(variant.openings?.count, count)
    }

    func testDuplicateCopiesOpenings() throws {
        let context = try makeContext()
        let (project, variant) = houseVariant(context)
        _ = variant.regenerateOpenings(project: project, context: context)
        let copy = variant.duplicate(named: "K", in: context)
        XCTAssertEqual(copy.openings?.count, variant.openings?.count)
        XCTAssertTrue(copy.openingsGenerated)
        XCTAssertFalse((copy.openings ?? []).isEmpty)
    }

    func testApplyClearsOpenings() throws {
        let context = try makeContext()
        let (project, variant) = houseVariant(context)
        _ = variant.regenerateOpenings(project: project, context: context)
        variant.apply(FloorPlanExchange(rooms: [], outdoor: nil, notes: nil), in: context)
        XCTAssertEqual(variant.openings?.count, 0)
        XCTAssertFalse(variant.openingsGenerated)
    }

    func testMakeVariantPlacesOpenings() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        for (id, name, type) in [("diele", "Diele", RoomType.hallway), ("wohnen", "Wohnen", .living)] {
            let r = ProgramRoom(roomID: id, name: name, type: type)
            context.insert(r)
            project.programRooms?.append(r)
        }
        let layout = PlanLayout(rooms: [
            PlanPlacedRoom(id: "diele", xMm: 0, yMm: 0, widthMm: 3000, depthMm: 4000, storey: 0),
            PlanPlacedRoom(id: "wohnen", xMm: 3000, yMm: 0, widthMm: 5000, depthMm: 4000, storey: 0)])
        let variant = PlanMapping.makeVariant(from: layout, project: project, name: "K", context: context)
        XCTAssertFalse((variant.openings ?? []).isEmpty)
        XCTAssertTrue(variant.openingsGenerated)
    }

    func testMovedRoomDetachesOpening() throws {
        let context = try makeContext()
        let (project, variant) = houseVariant(context)
        _ = variant.regenerateOpenings(project: project, context: context)
        XCTAssertTrue(variant.detachedOpenings(floor: 0).isEmpty)
        let wohnen = (variant.rooms ?? []).first { $0.programID == "wohnen" }!
        wohnen.y += 1
        let detached = variant.detachedOpenings(floor: 0)
        XCTAssertFalse(detached.isEmpty)
        XCTAssertTrue(detached.contains { $0.kind == .window })
        _ = variant.regenerateOpenings(project: project, context: context)
        XCTAssertTrue(variant.detachedOpenings(floor: 0).isEmpty)
    }

    func testDrawingFromLayoutHasWallsAndOpenings() {
        let layout = PlanLayout(rooms: [
            PlanPlacedRoom(id: "diele", xMm: 0, yMm: 0, widthMm: 3000, depthMm: 4000, storey: 0),
            PlanPlacedRoom(id: "wohnen", xMm: 3000, yMm: 0, widthMm: 5000, depthMm: 4000, storey: 0)])
        let program = PlanProgram(
            plot: PlanPlot(widthMm: 20000, depthMm: 30000, northDegrees: 0),
            envelope: PlanRect(xMm: 0, yMm: 0, widthMm: 8000, depthMm: 4000),
            rooms: [
                PlanRoomRequirement(id: "diele", name: "Diele", type: "hallway", storey: 0, targetAreaM2: 12, areaTolerancePct: 10, minWidthMm: 1000, priority: "required"),
                PlanRoomRequirement(id: "wohnen", name: "Wohnen", type: "living", storey: 0, targetAreaM2: 20, areaTolerancePct: 10, minWidthMm: 2000, priority: "required")],
            relationships: [])
        let drawing = PlanDrawing.make(layout: layout, program: program, northDegrees: 0, showFurniture: true)
        XCTAssertFalse(drawing.walls.isEmpty)
        XCTAssertTrue(drawing.openings.contains { $0.kind == .entrance })
        XCTAssertFalse(drawing.furniture.isEmpty)
        XCTAssertEqual(drawing.bounds, CGRect(x: 0, y: 0, width: 8, height: 4))
        let plain = PlanDrawing.make(layout: layout, program: program, northDegrees: 0, showFurniture: false)
        XCTAssertTrue(plain.furniture.isEmpty)
    }

    // MARK: - Darstellung

    /// Referenzähnliches Erdgeschoss (Hülle 12 × 10 m), angelehnt an die Server-Fixture referenz-eg.
    private func referenceDrawing(showFurniture: Bool) -> PlanDrawing {
        func placed(_ id: String, _ x: Double, _ y: Double, _ w: Double, _ d: Double) -> PlanPlacedRoom {
            PlanPlacedRoom(id: id, xMm: Int(x * 1000), yMm: Int(y * 1000), widthMm: Int(w * 1000), depthMm: Int(d * 1000), storey: 0)
        }
        func req(_ id: String, _ name: String, _ type: String, _ area: Double) -> PlanRoomRequirement {
            PlanRoomRequirement(id: id, name: name, type: type, storey: 0, targetAreaM2: area, areaTolerancePct: 15, minWidthMm: 1200, priority: "required")
        }
        let layout = PlanLayout(rooms: [
            placed("wohnen", 0, 0, 6, 6),
            placed("kueche", 6, 0, 4.5, 4),
            placed("speisekammer", 10.5, 0, 1.5, 4),
            placed("wc", 6, 4, 1.5, 2),
            placed("hauswirtschaft", 7.5, 4, 4.5, 2),
            placed("buero-1", 0, 6, 4, 4),
            placed("diele", 4, 6, 3.5, 4),
            placed("buero-2", 7.5, 6, 4.5, 4)])
        let program = PlanProgram(
            plot: PlanPlot(widthMm: 17000, depthMm: 28000, northDegrees: 0),
            envelope: PlanRect(xMm: 0, yMm: 0, widthMm: 12000, depthMm: 10000),
            rooms: [
                req("wohnen", "Wohnen/Essen", "living", 35), req("kueche", "Küche", "kitchen", 18),
                req("speisekammer", "Speisekammer", "storage", 6), req("wc", "WC", "wc", 3),
                req("hauswirtschaft", "Hauswirtschaft", "utility", 9), req("buero-1", "Büro 1", "office", 16),
                req("diele", "Diele", "hallway", 14), req("buero-2", "Büro 2", "office", 18)],
            relationships: [
                PlanRelationship(from: "wohnen", to: "kueche", type: "open_connection", priority: "required"),
                PlanRelationship(from: "kueche", to: "speisekammer", type: "adjacent", priority: "required"),
                PlanRelationship(from: "kueche", to: "hauswirtschaft", type: "adjacent", priority: "preferred")])
        return PlanDrawing.make(layout: layout, program: program, northDegrees: 0, showFurniture: showFurniture)
    }

    @MainActor
    private func render(_ drawing: PlanDrawing, file: String, flagged: Set<String> = []) throws -> UIImage {
        let size = CGSize(width: 800, height: 600)
        let view = Canvas { ctx, canvasSize in
            let transform = ArchitecturalRenderer.fitTransform(for: drawing.bounds, in: canvasSize)
            ArchitecturalRenderer.draw(drawing, in: &ctx, transform: transform, flaggedKeys: flagged)
        }
        .frame(width: size.width, height: size.height)
        .background(Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertEqual(image.size, size)
        let data = try XCTUnwrap(image.pngData())
        // PNG nur zur Sichtprüfung ablegen, wenn ein Zielordner gesetzt ist
        // (xcodebuild: TEST_RUNNER_HAUSPLANER_RENDER_DIR=/pfad).
        if let dir = ProcessInfo.processInfo.environment["HAUSPLANER_RENDER_DIR"], !dir.isEmpty {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let path = (dir as NSString).appendingPathComponent(file)
            try data.write(to: URL(fileURLWithPath: path))
            print("RENDER:", path)
        }
        return image
    }

    @MainActor
    func testRendererDrawsReferencePlan() throws {
        let drawing = referenceDrawing(showFurniture: true)
        XCTAssertEqual(drawing.rooms.count, 8)
        XCTAssertTrue(drawing.openings.contains { $0.kind == .passage })
        _ = try render(drawing, file: "hausplaner-render.png", flagged: ["wc"])
        _ = try render(referenceDrawing(showFurniture: false), file: "hausplaner-render-nofurniture.png")
        let rooms = enclosedGapRooms()
        let gap = PlanDrawing.make(rooms: rooms, openings: OpeningPlanner.plan(rooms: rooms, links: [], northDegrees: 0).openings,
                                   showFurniture: true)
        _ = try render(gap, file: "hausplaner-render-gap.png")
    }

    func testFitTransformKeepsWallsInside() {
        let t = ArchitecturalRenderer.fitTransform(for: CGRect(x: 2, y: 1, width: 12, height: 10), in: CGSize(width: 800, height: 600))
        let outer = CGRect(x: 2, y: 1, width: 12, height: 10).insetBy(dx: -0.15, dy: -0.15).applying(t)
        XCTAssertGreaterThanOrEqual(outer.minX, 0)
        XCTAssertGreaterThanOrEqual(outer.minY, 0)
        XCTAssertLessThanOrEqual(outer.maxX, 800.001)
        XCTAssertLessThanOrEqual(outer.maxY, 600.001)
        XCTAssertEqual(t.a, t.d, accuracy: 0.0001)
    }

    // MARK: - Gesamtprüfung: Lücken, Obergeschoss, Beschriftung

    /// Diele (oben) und Wohnen (unten) mit 0,5 m Lücke, links und rechts von WC und Kammer geschlossen,
    /// die Diele oben halb von einem Abstellraum verdeckt: Die längste „Außenwand“ der Diele grenzt an die Lücke.
    private func enclosedGapRooms() -> [PlanRoom] {
        [
            room("diele", 0, 0, 6, 2, type: .hallway),
            room("abstell", 0, -2, 4, 2, type: .storage),
            room("wohnen", 0, 2.5, 6, 4, type: .living),
            room("wc", -1.5, 0, 1.5, 6.5, type: .wc),
            room("kammer", 6, 0, 1.5, 6.5, type: .storage),
        ]
    }

    func testWallsFacingEnclosedGapAreMarkedVoid() {
        let walls = WallBuilder.walls(rooms: enclosedGapRooms())
        let void = walls.filter(\.facesVoid)
        // Unterkante Diele, Oberkante Wohnen, je ein Stück von WC und Kammer an den Enden der Lücke.
        XCTAssertTrue(void.contains { $0.roomKeys == ["diele"] && $0.axis == .horizontal && abs($0.start.y - 2) < 0.001 && abs($0.length - 6) < 0.001 })
        XCTAssertTrue(void.contains { $0.roomKeys == ["wohnen"] && $0.axis == .horizontal && abs($0.start.y - 2.5) < 0.001 })
        XCTAssertTrue(void.contains { $0.roomKeys == ["wc"] && $0.axis == .vertical && abs($0.length - 0.5) < 0.001 })
        XCTAssertTrue(void.contains { $0.roomKeys == ["kammer"] && $0.axis == .vertical && abs($0.length - 0.5) < 0.001 })
        XCTAssertTrue(void.allSatisfy { $0.kind == .exterior })
        // Echte Fassaden bleiben normale Außenwände.
        XCTAssertTrue(walls.contains { $0.roomKeys == ["wohnen"] && $0.kind == .exterior && !$0.facesVoid && abs($0.start.y - 6.5) < 0.001 })
        XCTAssertEqual(WallBuilder.voids(rooms: enclosedGapRooms()), [CGRect(x: 0, y: 2, width: 6, height: 0.5)])
    }

    func testNoWindowOrEntranceOnGapWalls() {
        let rooms = enclosedGapRooms()
        let walls = WallBuilder.walls(rooms: rooms)
        let plan = OpeningPlanner.plan(rooms: rooms, links: [], northDegrees: 0)
        let facade = plan.openings.filter { $0.kind == .window || $0.kind == .entrance }
        XCTAssertFalse(facade.isEmpty)
        for o in facade {
            XCTAssertFalse(walls.filter(\.facesVoid).contains { onLine(o, $0) }, "\(o.kind) liegt an der Lücke: \(o.center)")
        }
        let entrance = plan.openings.first { $0.kind == .entrance }
        XCTAssertNotNil(entrance)
        XCTAssertEqual(entrance?.center.y ?? -1, 0, accuracy: 0.001)   // Oberkante der Diele (echte Fassade)
    }

    func testGapWallTapAddsNoWindow() {
        let walls = WallBuilder.walls(rooms: enclosedGapRooms())
        XCTAssertNil(OpeningEditing.newOpening(at: CGPoint(x: 3, y: 2.05), walls: walls, existing: []))
    }

    func testUpperFloorGetsNoEntrance() throws {
        let rooms = [room("flur", 0, 0, 3, 4, type: .hallway), room("schlafen", 3, 0, 5, 4, type: .bedroom)]
        let og = OpeningPlanner.plan(rooms: rooms, links: [], northDegrees: 0, includeEntrance: false)
        XCTAssertFalse(og.openings.contains { $0.kind == .entrance })
        XCTAssertEqual(og.unreachable, [])
        XCTAssertTrue(og.openings.contains { $0.kind == .door })

        let context = try makeContext()
        let (project, variant) = houseVariant(context)
        for (name, type, x, w) in [("Flur", RoomType.hallway, 0.0, 3.0), ("Schlafen", RoomType.bedroom, 3.0, 5.0)] {
            let r = Room(name: name, type: type, x: x, y: 0, width: w, depth: 4, floor: 1)
            context.insert(r)
            variant.rooms?.append(r)
        }
        _ = variant.regenerateOpenings(project: project, context: context)
        let openings = variant.openings ?? []
        XCTAssertEqual(openings.filter { $0.floor == 0 && $0.kind == .entrance }.count, 1)
        XCTAssertTrue(openings.filter { $0.floor == 1 }.contains { $0.kind == .door })
        XCTAssertFalse(openings.contains { $0.floor == 1 && $0.kind == .entrance })
    }

    /// Unabhängiges Textmaß: feste Zeichenbreite, Zeilenhöhe 1,2 × Schriftgröße.
    private func fakeMeasure(_ text: String, _ size: CGFloat, _ bold: Bool) -> CGSize {
        CGSize(width: CGFloat(text.count) * size * (bold ? 0.57 : 0.5), height: size * 1.2)
    }

    func testNarrowTallRoomLabelIsRotated() {
        // Speisekammer 1,5 × 4 m bei 28 pt/m: Platz ≈ 27,6 × 97,6 pt.
        let layout = ArchitecturalRenderer.labelLayout(name: "Speisekammer", area: "6 m²", avail: CGSize(width: 27.6, height: 97.6),
                                                       measure: fakeMeasure)
        XCTAssertEqual(layout?.rotate, true)
        XCTAssertEqual(layout?.lines, ["Speisekammer"])
        XCTAssertEqual(layout?.size ?? 0, 8, accuracy: 0.001)
        // Breiter Raum bleibt waagerecht und größer.
        let wide = ArchitecturalRenderer.labelLayout(name: "Wohnen", area: "30 m²", avail: CGSize(width: 150, height: 120), measure: fakeMeasure)
        XCTAssertEqual(wide?.rotate, false)
        XCTAssertEqual(wide?.lines, ["Wohnen"])
        XCTAssertGreaterThan(wide?.size ?? 0, 8)
        XCTAssertEqual(wide?.showArea, true)
    }

    func testLabelsNeverExceedTheirBox() {
        let names = ["Speisekammer", "Hauswirtschaft", "Gäste-WC", "Schlafen Eltern", "Abstellraum", "Bad"]
        let boxes = [CGSize(width: 27.6, height: 97.6), CGSize(width: 18, height: 40), CGSize(width: 40, height: 18),
                     CGSize(width: 30, height: 30), CGSize(width: 12, height: 60), CGSize(width: 60, height: 60)]
        for name in names {
            for avail in boxes {
                guard let l = ArchitecturalRenderer.labelLayout(name: name, area: "4,5 m²", avail: avail, measure: fakeMeasure) else { continue }
                let boxW = l.rotate ? avail.height : avail.width
                let boxH = l.rotate ? avail.width : avail.height
                let heights = l.lines.map { fakeMeasure($0, l.size, true).height }
                    + (l.showArea ? [fakeMeasure("4,5 m²", l.size * 0.85, false).height] : [])
                let total = heights.reduce(0, +) + CGFloat(heights.count - 1)
                XCTAssertLessThanOrEqual(total, boxH + 0.001, "\(name) in \(avail)")
                for line in l.lines {
                    XCTAssertLessThanOrEqual(fakeMeasure(line, l.size, true).width, boxW + 0.001, "\(name) in \(avail): \(line)")
                }
                XCTAssertGreaterThanOrEqual(l.size, 6)
                func letters(_ s: String) -> String { s.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "") }
                XCTAssertTrue(letters(l.lines.joined()) == letters(name) || l.lines.last?.hasSuffix(".") == true,
                              "\(name) → \(l.lines)")
            }
        }
        // Hauswirtschaft passt im schmalen Raum nicht in eine Zeile: wird umbrochen statt abgeschnitten.
        let hw = ArchitecturalRenderer.labelLayout(name: "Hauswirtschaft", area: "5 m²", avail: CGSize(width: 30, height: 55), measure: fakeMeasure)
        XCTAssertNotNil(hw)
        XCTAssertGreaterThan(hw?.lines.count ?? 0, 1)
    }
}
