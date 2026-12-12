import XCTest
import SwiftData
@testable import HausPlaner

final class SketchTests: XCTestCase {
    private func info(_ id: String, _ type: RoomType = .living, area: Double = 16) -> SketchRoomInfo {
        SketchRoomInfo(id: id, name: id, type: type, area: area)
    }

    private func overlap(_ a: SketchCell, _ b: SketchCell) -> Bool {
        a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.depth && b.y < a.y + a.depth
    }

    func testSizePerStep() {
        XCTAssertEqual(SketchLogic.factor(step: -1), 0.8)
        XCTAssertEqual(SketchLogic.factor(step: 0), 1.0)
        XCTAssertEqual(SketchLogic.factor(step: 1), 1.25)
        let normal = SketchLogic.size(area: 20, step: 0)
        XCTAssertEqual(normal.width, 4500); XCTAssertEqual(normal.depth, 4500)
        let big = SketchLogic.size(area: 20, step: 1)
        XCTAssertEqual(big.width, 5000); XCTAssertEqual(big.depth, 5000)
        let small = SketchLogic.size(area: 20, step: -1)
        XCTAssertEqual(small.width, 4000); XCTAssertEqual(small.depth, 4000)
    }

    func testSizeHasMinimum() {
        let tiny = SketchLogic.size(area: 1, step: -1)
        XCTAssertEqual(tiny.width, 1500); XCTAssertEqual(tiny.depth, 1500)
    }

    func testSizeDoesNotTrapOnBrokenArea() {
        for area in [Double.nan, .infinity, -.infinity, -5] {
            let s = SketchLogic.size(area: area, step: 0)
            XCTAssertEqual(s.width, SketchLogic.minSide, "\(area)")
            XCTAssertEqual(s.depth, SketchLogic.minSide, "\(area)")
        }
    }

    func testNoDockOnTheFrontDoorSideOfTheRoot() {
        let rooms = [info("r", .hallway), info("a"), info("b")]
        XCTAssertFalse(SketchLogic.canDock("a", to: "r", side: .bottom, in: Sketch(), rooms: rooms, rootID: "r", frontDoor: .bottom))
        XCTAssertTrue(SketchLogic.canDock("a", to: "r", side: .right, in: Sketch(), rooms: rooms, rootID: "r", frontDoor: .bottom))
        // Nur die Diele hat eine Haustür: An anderen Räumen bleibt die Seite frei.
        let sketch = Sketch(docks: [SketchDock(roomID: "a", parentID: "r", side: .right)])
        XCTAssertTrue(SketchLogic.canDock("b", to: "a", side: .bottom, in: sketch, rooms: rooms, rootID: "r", frontDoor: .bottom))
        XCTAssertTrue(SketchLogic.canDock("a", to: "r", side: .bottom, in: Sketch(), rooms: rooms, rootID: "r"))
    }

    func testPrunedDropsStoredDockOnTheFrontDoorSide() {
        let rooms = [info("r", .hallway), info("a"), info("b"), info("c")]
        let sketch = Sketch(docks: [
            SketchDock(roomID: "a", parentID: "r", side: .bottom),
            SketchDock(roomID: "b", parentID: "a", side: .right),
            SketchDock(roomID: "c", parentID: "r", side: .left),
        ], sizeSteps: ["a": 1])
        let result = SketchLogic.pruned(sketch, rooms: rooms, rootID: "r", frontDoor: .bottom)
        XCTAssertEqual(result.docks.map(\.roomID), ["c"])
        XCTAssertEqual(SketchLogic.cells(result, rooms: rooms, rootID: "r").map(\.roomID), ["r", "c"])
        XCTAssertEqual(SketchLogic.pruned(sketch, rooms: rooms, rootID: "r").docks.count, 3)
    }

    func testRootAtOriginAndDockedRoomTouchesIt() {
        let rooms = [info("r", .hallway, area: 16), info("a", area: 16)]
        let sketch = Sketch(docks: [SketchDock(roomID: "a", parentID: "r", side: .right)])
        let cells = SketchLogic.cells(sketch, rooms: rooms, rootID: "r")
        XCTAssertEqual(cells.first, SketchCell(roomID: "r", x: 0, y: 0, width: 4000, depth: 4000))
        XCTAssertEqual(cells.last, SketchCell(roomID: "a", x: 4000, y: 0, width: 4000, depth: 4000)) // bündig mit dem Seitenanfang
    }

    func testTwoRoomsOnSameSideDoNotOverlap() {
        let rooms = [info("r"), info("a", area: 4), info("b", area: 4)]
        let sketch = Sketch(docks: [
            SketchDock(roomID: "a", parentID: "r", side: .top),
            SketchDock(roomID: "b", parentID: "r", side: .top),
        ])
        let cells = SketchLogic.cells(sketch, rooms: rooms, rootID: "r")
        XCTAssertEqual(cells.count, 3)
        for i in cells.indices { for j in cells.indices where i < j {
            XCTAssertFalse(overlap(cells[i], cells[j]), "\(cells[i]) / \(cells[j])")
        } }
        let a = cells.first { $0.roomID == "a" }!, b = cells.first { $0.roomID == "b" }!
        XCTAssertEqual(a.y + a.depth, 0)
        XCTAssertEqual(b.y + b.depth, 0)
    }

    func testSecondRoomOnSameSideFollowsDirectlyAfterFirst() {
        let rooms = [info("r"), info("a", area: 4), info("b", area: 4)]
        let sketch = Sketch(docks: [
            SketchDock(roomID: "a", parentID: "r", side: .top),
            SketchDock(roomID: "b", parentID: "r", side: .top),
        ])
        let cells = SketchLogic.cells(sketch, rooms: rooms, rootID: "r")
        XCTAssertEqual(cells[1], SketchCell(roomID: "a", x: 0, y: -2000, width: 2000, depth: 2000))
        XCTAssertEqual(cells[2], SketchCell(roomID: "b", x: 2000, y: -2000, width: 2000, depth: 2000))
    }

    func testNegativeOffsetsUsedWhenPositiveSideIsBlocked() {
        // d (8000 x 8000) darf rechts an a nicht bei 0 stehen (würde b überdecken) und rutscht nach oben.
        let rooms = [info("r"), info("b"), info("a"), info("d", area: 64)]
        let sketch = Sketch(docks: [
            SketchDock(roomID: "b", parentID: "r", side: .right),
            SketchDock(roomID: "a", parentID: "r", side: .top),
            SketchDock(roomID: "d", parentID: "a", side: .right),
        ])
        let cells = SketchLogic.cells(sketch, rooms: rooms, rootID: "r")
        XCTAssertEqual(cells.first { $0.roomID == "d" }, SketchCell(roomID: "d", x: 4000, y: -8000, width: 8000, depth: 8000))
    }

    func testCanDockFalseWhenSideIsFull() {
        // Wurzel 4000 mm breit, Räume 2000 mm breit: a bei 0, b bei 2000, für c bleibt keine Stelle.
        let rooms = [info("r"), info("a", area: 4), info("b", area: 4), info("c", area: 4)]
        var sketch = Sketch()
        for id in ["a", "b"] {
            XCTAssertTrue(SketchLogic.canDock(id, to: "r", side: .top, in: sketch, rooms: rooms, rootID: "r"), id)
            sketch.docks.append(SketchDock(roomID: id, parentID: "r", side: .top))
        }
        XCTAssertEqual(SketchLogic.cells(sketch, rooms: rooms, rootID: "r").count, 3)
        XCTAssertFalse(SketchLogic.canDock("c", to: "r", side: .top, in: sketch, rooms: rooms, rootID: "r"))
        XCTAssertTrue(SketchLogic.canDock("c", to: "r", side: .bottom, in: sketch, rooms: rooms, rootID: "r"))
    }

    func testCanDockFalseForMissingRoomOrParent() {
        let rooms = [info("r"), info("a")]
        XCTAssertFalse(SketchLogic.canDock("zzz", to: "r", side: .left, in: Sketch(), rooms: rooms, rootID: "r"))
        XCTAssertFalse(SketchLogic.canDock("a", to: "zzz", side: .left, in: Sketch(), rooms: rooms, rootID: "r"))
        XCTAssertTrue(SketchLogic.canDock("a", to: "r", side: .left, in: Sketch(), rooms: rooms, rootID: "r"))
    }

    func testRemovingTakesDependantsAlong() {
        let sketch = Sketch(docks: [
            SketchDock(roomID: "a", parentID: "r", side: .right),
            SketchDock(roomID: "b", parentID: "a", side: .right),
            SketchDock(roomID: "c", parentID: "b", side: .bottom),
            SketchDock(roomID: "d", parentID: "r", side: .left),
        ], sizeSteps: ["a": 1])
        XCTAssertEqual(SketchLogic.dependants(of: "a", in: sketch), ["b", "c"])
        let result = SketchLogic.removing("a", from: sketch)
        XCTAssertEqual(result.docks.map(\.roomID), ["d"])
    }

    func testPrunedDropsUnknownRooms() {
        let rooms = [info("r"), info("a"), info("c")]
        let sketch = Sketch(docks: [
            SketchDock(roomID: "a", parentID: "r", side: .right),
            SketchDock(roomID: "x", parentID: "a", side: .right),
            SketchDock(roomID: "c", parentID: "x", side: .bottom),
        ], sizeSteps: ["a": 1, "x": -1])
        let result = SketchLogic.pruned(sketch, rooms: rooms, rootID: "r")
        XCTAssertEqual(result.docks.map(\.roomID), ["a"])
        XCTAssertEqual(result.sizeSteps, ["a": 1])
    }

    func testGuestWCWarning() {
        let rooms = [info("r", .living), info("w", .wc, area: 4), info("h", .hallway, area: 9)]
        let far = Sketch(docks: [SketchDock(roomID: "w", parentID: "r", side: .right)])
        let cellsFar = SketchLogic.cells(far, rooms: rooms, rootID: "r")
        XCTAssertEqual(SketchLogic.warnings(cells: cellsFar, rooms: rooms, rootID: "r")["w"], "Das Gäste-WC gehört an die Diele.")
        let near = Sketch(docks: [SketchDock(roomID: "h", parentID: "r", side: .right),
                                  SketchDock(roomID: "w", parentID: "h", side: .bottom)])
        let cellsNear = SketchLogic.cells(near, rooms: rooms, rootID: "r")
        XCTAssertNil(SketchLogic.warnings(cells: cellsNear, rooms: rooms, rootID: "r")["w"])
    }

    func testNoWindowWarning() {
        let rooms = [info("r", .hallway), info("m", .living, area: 4)] + ["t", "b", "l"].map { info($0, .storage) }
        let sketch = Sketch(docks: [
            SketchDock(roomID: "m", parentID: "r", side: .right),
        ])
        // Nur an einer Seite angedockt: Außenkanten frei.
        let open = SketchLogic.cells(sketch, rooms: rooms, rootID: "r")
        XCTAssertNil(SketchLogic.warnings(cells: open, rooms: rooms, rootID: "r")["m"])
        // Umschlossen: 4 Meter Diele (links), Räume oben/unten/rechts.
        let cells = [
            SketchCell(roomID: "m", x: 0, y: 0, width: 2000, depth: 2000),
            SketchCell(roomID: "r", x: -4000, y: -1000, width: 4000, depth: 4000),
            SketchCell(roomID: "t", x: 0, y: -2000, width: 2000, depth: 2000),
            SketchCell(roomID: "b", x: 0, y: 2000, width: 2000, depth: 2000),
            SketchCell(roomID: "l", x: 2000, y: -1000, width: 2000, depth: 4000),
        ]
        let warnings = SketchLogic.warnings(cells: cells, rooms: rooms, rootID: "r")
        XCTAssertEqual(warnings["m"], "Dieser Raum bekäme kein Fenster.")
        XCTAssertNil(warnings["t"]) // Abstellraum ist kein Aufenthaltsraum
    }

    func testDeterministic() {
        let rooms = [info("r"), info("a"), info("b"), info("c", area: 25)]
        let sketch = Sketch(docks: [
            SketchDock(roomID: "a", parentID: "r", side: .top),
            SketchDock(roomID: "b", parentID: "r", side: .top),
            SketchDock(roomID: "c", parentID: "a", side: .left),
        ], sizeSteps: ["b": 1, "c": -1])
        let first = SketchLogic.cells(sketch, rooms: rooms, rootID: "r")
        for _ in 0..<20 { XCTAssertEqual(SketchLogic.cells(sketch, rooms: rooms, rootID: "r"), first) }
    }

    func testSkipsDockWithMissingParentOrRoom() {
        let rooms = [info("r"), info("a")]
        let sketch = Sketch(docks: [
            SketchDock(roomID: "a", parentID: "ghost", side: .top),
            SketchDock(roomID: "ghost2", parentID: "r", side: .top),
        ])
        XCTAssertEqual(SketchLogic.cells(sketch, rooms: rooms, rootID: "r").map(\.roomID), ["r"])
    }

    func testNonTouchingCellOnSameLineDoesNotHideBlockedEdge() {
        // m: x 0..2000. Oben deckt t x -500..1500 ab (nur 500 mm frei); u liegt auf derselben Linie, berührt m aber nicht.
        let rooms = [info("r", .hallway), info("m", .living, area: 4), info("t", .storage), info("u", .storage),
                     info("b", .storage), info("l", .storage), info("p", .storage)]
        let cells = [
            SketchCell(roomID: "m", x: 0, y: 0, width: 2000, depth: 2000),
            SketchCell(roomID: "t", x: -500, y: -2000, width: 2000, depth: 2000),
            SketchCell(roomID: "u", x: 3000, y: -2000, width: 1000, depth: 2000),
            SketchCell(roomID: "b", x: 0, y: 2000, width: 2000, depth: 2000),
            SketchCell(roomID: "l", x: -2000, y: 0, width: 2000, depth: 2000),
            SketchCell(roomID: "p", x: 2000, y: 0, width: 2000, depth: 2000),
        ]
        XCTAssertEqual(SketchLogic.warnings(cells: cells, rooms: rooms, rootID: "r")["m"], "Dieser Raum bekäme kein Fenster.")
    }

    func testDecodesWithoutDocksOrSizeSteps() throws {
        let empty = try JSONDecoder().decode(Sketch.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, Sketch())
        let onlySteps = try JSONDecoder().decode(Sketch.self, from: Data(#"{"sizeSteps":{"a":1}}"#.utf8))
        XCTAssertEqual(onlySteps, Sketch(docks: [], sizeSteps: ["a": 1]))
        let onlyDocks = try JSONDecoder().decode(Sketch.self, from: Data(#"{"docks":[{"roomID":"a","parentID":"r","side":"top"}]}"#.utf8))
        XCTAssertEqual(onlyDocks.docks, [SketchDock(roomID: "a", parentID: "r", side: .top)])
    }

    func testSecondFullWidthRoomOnSameSideIsSkipped() {
        let rooms = [info("r"), info("a"), info("b")]
        let sketch = Sketch(docks: [
            SketchDock(roomID: "a", parentID: "r", side: .top),
            SketchDock(roomID: "b", parentID: "r", side: .top),
        ])
        XCTAssertEqual(SketchLogic.cells(sketch, rooms: rooms, rootID: "r").map(\.roomID), ["r", "a"])
    }
}

// MARK: Speichern und Anfrage

@MainActor
final class SketchStorageTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        return ModelContext(container)
    }

    private func makeProject(_ context: ModelContext, rooms: [(String, RoomType, Double, Int)]) -> Project {
        let project = Project(name: "P")
        context.insert(project)
        for (index, spec) in rooms.enumerated() {
            let room = ProgramRoom(roomID: spec.0, name: spec.0, type: spec.1, targetArea: spec.2)
            room.storey = spec.3
            room.sortIndex = index
            context.insert(room)
            project.programRooms?.append(room)
        }
        return project
    }

    func testProjectSketchRoundTrip() throws {
        let project = Project(name: "P")
        XCTAssertNil(project.sketchData)
        XCTAssertEqual(project.sketch, Sketch())
        let sketch = Sketch(docks: [SketchDock(roomID: "a", parentID: "b", side: .left)], sizeSteps: ["a": 1])
        project.sketch = sketch
        XCTAssertNotNil(project.sketchData)
        XCTAssertEqual(project.sketch, sketch)
        XCTAssertNil(project.sketchOfferSeen)
    }

    func testBrokenSketchDataGivesEmptySketch() {
        let project = Project(name: "P")
        project.sketchData = Data("kaputt".utf8)
        XCTAssertEqual(project.sketch, Sketch())
    }

    func testNoSketchWithoutDocksOrRoot() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("wohnen", .living, 20, 0)])
        XCTAssertNil(PlanMapping.sketch(for: project))
        let noRoot = makeProject(context, rooms: [("wohnen", .living, 20, 0)])
        noRoot.sketch = Sketch(docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .right)])
        XCTAssertNil(PlanMapping.sketch(for: noRoot))
    }

    func testSketchContainsRootAndDockedCells() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("wohnen", .living, 16, 0), ("bad", .bath, 6, 0)])
        project.sketch = Sketch(docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .right)])
        let sketch = try XCTUnwrap(PlanMapping.sketch(for: project))
        XCTAssertEqual(sketch.rooms.map(\.id), ["diele", "wohnen"])
        let diele = sketch.rooms[0], wohnen = sketch.rooms[1]
        XCTAssertEqual(diele.xMm, 0); XCTAssertEqual(diele.yMm, 0)
        XCTAssertEqual(diele.widthMm, 3000); XCTAssertEqual(diele.depthMm, 3000)
        XCTAssertEqual(wohnen.xMm, 3000); XCTAssertEqual(wohnen.yMm, 0)
        XCTAssertEqual(wohnen.widthMm, 4000); XCTAssertEqual(wohnen.depthMm, 4000)
    }

    func testSketchOriginIsSmallestCorner() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("wohnen", .living, 16, 0)])
        project.sketch = Sketch(docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .left)])
        let sketch = try XCTUnwrap(PlanMapping.sketch(for: project))
        XCTAssertEqual(sketch.rooms.map(\.xMm), [4000, 0])
        XCTAssertEqual(sketch.rooms.map(\.yMm), [0, 0])
    }

    func testUpperFloorRoomsAreNotInSketch() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("schlafen", .bedroom, 14, 1)])
        project.sketch = Sketch(docks: [SketchDock(roomID: "schlafen", parentID: "diele", side: .right)])
        XCTAssertNil(PlanMapping.sketch(for: project))
    }

    func testSizeStepScalesOnlyRequestAreas() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("wohnen", .living, 20, 0), ("bad", .bath, 6, 0)])
        project.sketch = Sketch(
            docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .right)],
            sizeSteps: ["wohnen": 1, "bad": 1])
        let program = PlanMapping.program(for: project)
        let areas = Dictionary(uniqueKeysWithValues: program.rooms.map { ($0.id, $0.targetAreaM2) })
        XCTAssertEqual(try XCTUnwrap(areas["wohnen"]), 25, accuracy: 0.0001)
        XCTAssertEqual(areas["diele"], 9)
        XCTAssertEqual(areas["bad"], 6, "nicht angedockt, bleibt unverändert")
        XCTAssertEqual(project.sortedProgramRooms.first { $0.roomID == "wohnen" }?.targetArea, 20)
    }

    func testSmallStepShrinksArea() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 10, 0), ("wohnen", .living, 20, 0)])
        project.sketch = Sketch(docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .right)], sizeSteps: ["wohnen": -1, "diele": 1])
        let program = PlanMapping.program(for: project)
        let areas = Dictionary(uniqueKeysWithValues: program.rooms.map { ($0.id, $0.targetAreaM2) })
        XCTAssertEqual(try XCTUnwrap(areas["wohnen"]), 16, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(areas["diele"]), 12.5, accuracy: 0.0001)
    }

    func testStaleDocksAndStepsAreDropped() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("wohnen", .living, 16, 0), ("schlafen", .bedroom, 14, 1)])
        project.sketch = Sketch(
            docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .right),
                    SketchDock(roomID: "schlafen", parentID: "diele", side: .bottom),
                    SketchDock(roomID: "geloescht", parentID: "diele", side: .top)],
            sizeSteps: ["wohnen": 1, "schlafen": 1, "geloescht": 1])
        XCTAssertEqual(PlanMapping.sketch(for: project)?.rooms.map(\.id), ["diele", "wohnen"])
        let areas = Dictionary(uniqueKeysWithValues: PlanMapping.program(for: project).rooms.map { ($0.id, $0.targetAreaM2) })
        XCTAssertEqual(try XCTUnwrap(areas["wohnen"]), 20, accuracy: 0.0001)
        XCTAssertEqual(areas["schlafen"], 14)
        XCTAssertNil(areas["geloescht"])
    }

    func testRootOnlyHasNoSketchAndNoScaling() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("wohnen", .living, 16, 0)])
        project.sketch = Sketch(docks: [], sizeSteps: ["diele": 1, "wohnen": 1])
        XCTAssertNil(PlanMapping.sketch(for: project))
        let areas = Dictionary(uniqueKeysWithValues: PlanMapping.program(for: project).rooms.map { ($0.id, $0.targetAreaM2) })
        XCTAssertEqual(areas["diele"], 9)
        XCTAssertEqual(areas["wohnen"], 16)
    }

    /// Entscheidung: Die Größenstufe steckt im Programm selbst, also rechnen auch Prüfen und Weiterentwickeln damit.
    func testProgramCarriesSizeStepForValidateAndRefine() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("wohnen", .living, 16, 0)])
        project.sketch = Sketch(docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .right)], sizeSteps: ["wohnen": 1])
        let wohnen = try XCTUnwrap(PlanMapping.program(for: project).rooms.first { $0.id == "wohnen" })
        XCTAssertEqual(wohnen.targetAreaM2, 20, accuracy: 0.0001)
    }

    func testGaragesAreNotInTheSketch() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("garage", .garage, 18, 0), ("wohnen", .living, 16, 0)])
        let ground = try XCTUnwrap(PlanMapping.groundSketchRooms(for: project))
        XCTAssertEqual(ground.rooms.map(\.id), ["diele", "wohnen"])
        project.sketch = Sketch(docks: [SketchDock(roomID: "garage", parentID: "diele", side: .right)])
        XCTAssertNil(PlanMapping.sketch(for: project))
    }

    func testStoredDockOnFrontDoorSideIsNotSent() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("wohnen", .living, 16, 0), ("kueche", .kitchen, 12, 0)])
        project.streetSide = .bottom
        project.entranceSide = .street
        XCTAssertEqual(PlanMapping.frontDoor(for: project), .bottom)
        project.sketch = Sketch(docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .bottom),
                                        SketchDock(roomID: "kueche", parentID: "diele", side: .right)])
        XCTAssertEqual(PlanMapping.sketch(for: project)?.rooms.map(\.id), ["diele", "kueche"])
        project.entranceSide = .any
        XCTAssertNil(PlanMapping.frontDoor(for: project))
        XCTAssertEqual(PlanMapping.sketch(for: project)?.rooms.map(\.id), ["diele", "wohnen", "kueche"])
    }

    func testLoadingTheStarterRoomsClearsTheSketch() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 9, 0), ("wohnen", .living, 16, 0)])
        project.sketch = Sketch(docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .right)], sizeSteps: ["wohnen": 1])
        RoomsStepView.loadStarter(into: project, context: context)
        XCTAssertFalse(project.sortedProgramRooms.isEmpty)
        XCTAssertEqual(project.sketch, Sketch())
    }

    func testProjectStatusCountsDockedRoomsOnGroundFloor() throws {
        let context = try makeContext()
        let project = makeProject(context, rooms: [("diele", .hallway, 10, 0), ("wohnen", .living, 20, 0), ("kueche", .kitchen, 12, 0), ("schlafen", .bedroom, 14, 1)])
        XCTAssertEqual(project.status(of: .sketch), .open("Freiwillig – zeigt der App, wo welcher Raum liegen soll"))
        project.sketch = Sketch(docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .right)])
        XCTAssertEqual(project.status(of: .sketch), .done("1 von 2 Räumen gelegt"))
    }
}
