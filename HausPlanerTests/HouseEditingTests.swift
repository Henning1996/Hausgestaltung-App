import XCTest
import CoreGraphics
import SwiftData
@testable import HausPlaner

final class HouseEditingTests: XCTestCase {
    private func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, locked: Bool = false) -> EditRoom {
        EditRoom(rect: CGRect(x: x, y: y, width: w, height: h), locked: locked)
    }

    private let plot = CGSize(width: 19, height: 25)

    /// a links (4…8 × 3…7), b rechts oben (8…12 × 3…5), c rechts unten (8…12 × 5…7), d darunter über die ganze Breite.
    private var house: [EditRoom] { [r(4, 3, 4, 4), r(8, 3, 4, 2), r(8, 5, 4, 2), r(4, 7, 8, 3)] }

    private func wall(_ axis: Axis, _ coord: CGFloat, in rooms: [EditRoom], containing along: CGFloat) -> HouseEditing.Wall? {
        HouseEditing.walls(rooms).first { $0.axis == axis && abs($0.coord - coord) < 0.01 && $0.lo <= along && along <= $0.hi }
    }

    func testSharedWallKnowsBothNeighbours() throws {
        let w = try XCTUnwrap(wall(.vertical, 8, in: house, containing: 4))
        XCTAssertEqual(w.before, [0])
        XCTAssertEqual(w.after, [1, 2])
        XCTAssertEqual(w.lo, 3, accuracy: 0.001)
        XCTAssertEqual(w.hi, 7, accuracy: 0.001)
    }

    func testMovingWallChangesBothNeighboursWithoutGap() throws {
        let w = try XCTUnwrap(wall(.vertical, 8, in: house, containing: 4))
        let out = HouseEditing.moved(w, to: 9, rooms: house)
        XCTAssertEqual(out[0].rect, CGRect(x: 4, y: 3, width: 5, height: 4))
        XCTAssertEqual(out[1].rect, CGRect(x: 9, y: 3, width: 3, height: 2))
        XCTAssertEqual(out[2].rect, CGRect(x: 9, y: 5, width: 3, height: 2))
        XCTAssertEqual(out[3].rect, house[3].rect)
        let area = out.reduce(CGFloat(0)) { $0 + $1.rect.width * $1.rect.height }
        XCTAssertEqual(area, 56, accuracy: 0.001)
    }

    func testRangeKeepsNeighboursAtLeastOneMetreWide() throws {
        let w = try XCTUnwrap(wall(.vertical, 8, in: house, containing: 4))
        let range = try XCTUnwrap(HouseEditing.range(of: w, rooms: house, plot: plot))
        XCTAssertEqual(range.lowerBound, 5, accuracy: 0.001)
        XCTAssertEqual(range.upperBound, 11, accuracy: 0.001)
    }

    func testStraightFacadeMovesAsOnePieceUpToThePlotEdge() throws {
        let w = try XCTUnwrap(wall(.vertical, 4, in: house, containing: 4))
        XCTAssertEqual(w.before, [])
        XCTAssertEqual(w.after, [0, 3])
        let range = try XCTUnwrap(HouseEditing.range(of: w, rooms: house, plot: plot))
        XCTAssertEqual(range.lowerBound, 0, accuracy: 0.001)
        XCTAssertEqual(range.upperBound, 7, accuracy: 0.001)
    }

    func testGrowingRoomStopsAtARoomAcrossAGap() throws {
        // a (0…4), Lücke, b (6…9): a darf nur bis an b wachsen.
        let rooms = [r(0, 0, 4, 4), r(6, 0, 3, 4)]
        let w = try XCTUnwrap(wall(.vertical, 4, in: rooms, containing: 2))
        let range = try XCTUnwrap(HouseEditing.range(of: w, rooms: rooms, plot: plot))
        XCTAssertEqual(range.upperBound, 6, accuracy: 0.001)
    }

    func testLockedRoomBlocksItsWalls() throws {
        var rooms = house
        rooms[1].locked = true
        let w = try XCTUnwrap(wall(.vertical, 8, in: rooms, containing: 4))
        XCTAssertNil(HouseEditing.range(of: w, rooms: rooms, plot: plot))
        XCTAssertNil(HouseEditing.swapped(0, 1, rooms: rooms))
    }

    func testSnapsToQuarterMetreGridAndToOtherEdges() throws {
        let w = try XCTUnwrap(wall(.vertical, 8, in: house, containing: 4))
        let range = try XCTUnwrap(HouseEditing.range(of: w, rooms: house, plot: plot))
        XCTAssertEqual(HouseEditing.snapped(8.62, wall: w, rooms: house, range: range), 8.5, accuracy: 0.001)
        XCTAssertEqual(HouseEditing.snapped(20, wall: w, rooms: house, range: range), 11, accuracy: 0.001)
        // Eine Kante eines unbeteiligten Raums bei 9,1 fängt die Wand ein.
        let rooms = house + [r(4, 10, 5.1, 2)]
        XCTAssertEqual(HouseEditing.snapped(9.2, wall: w, rooms: rooms, range: range), 9.1, accuracy: 0.001)
    }

    func testSwapExchangesPlaces() throws {
        let out = try XCTUnwrap(HouseEditing.swapped(0, 3, rooms: house))
        XCTAssertEqual(out[0].rect, house[3].rect)
        XCTAssertEqual(out[3].rect, house[0].rect)
    }

    func testSplitCutsAcrossTheLongerSide() throws {
        let parts = try XCTUnwrap(HouseEditing.split(CGRect(x: 4, y: 7, width: 8, height: 3)))
        XCTAssertEqual(parts.0, CGRect(x: 4, y: 7, width: 4, height: 3))
        XCTAssertEqual(parts.1, CGRect(x: 8, y: 7, width: 4, height: 3))
        XCTAssertNil(HouseEditing.split(CGRect(x: 0, y: 0, width: 1.5, height: 1.2)))
    }

    func testNewRoomAttachesToTheHouse() {
        let spot = HouseEditing.attachSpot(size: CGSize(width: 3, height: 3), rooms: house.map(\.rect), plot: plot)
        XCTAssertEqual(spot, CGRect(x: 12, y: 3, width: 3, height: 3))
    }

    func testHouseOffsetStaysOnThePlot() {
        let bounds = CGRect(x: 4, y: 3, width: 8, height: 7)
        XCTAssertEqual(HouseEditing.houseOffset(CGSize(width: 1.1, height: -0.6), bounds: bounds, plot: plot), CGSize(width: 1, height: -0.5))
        XCTAssertEqual(HouseEditing.houseOffset(CGSize(width: 30, height: -30), bounds: bounds, plot: plot), CGSize(width: 7, height: -3))
    }

    func testOpeningsOnTheWallFollowAndOthersAreClampedOntoTheirWall() throws {
        let w = try XCTUnwrap(wall(.vertical, 8, in: house, containing: 4))
        let door = OpeningSpec(kind: .door, center: CGPoint(x: 8, y: 4), axis: .vertical, width: 0.885, swingSign: 1, hingeAtStart: true)
        // Fenster oben in Raum b, nah an der gezogenen Wand.
        let window = OpeningSpec(kind: .window, center: CGPoint(x: 8.8, y: 3), axis: .horizontal, width: 1.2, swingSign: 0, hingeAtStart: true)
        let moved = HouseEditing.moved(w, to: 9, rooms: house)
        let followed = HouseEditing.followed([door, window], wall: w, to: 9)
        XCTAssertEqual(followed[0].center.x, 9, accuracy: 0.001)
        let planRooms = moved.enumerated().map { PlanRoom(key: "r\($0.offset)", name: "R", type: .living, rect: $0.element.rect) }
        let fixed = HouseEditing.reattached(followed, walls: WallBuilder.walls(rooms: planRooms))
        XCTAssertEqual(fixed[0]?.center.x ?? 0, 9, accuracy: 0.001)
        // Das Fenster ragte über die neue Ecke bei x = 9; es rückt ganz in das Wandstück, in dem seine Mitte liegt.
        let win = try XCTUnwrap(fixed[1])
        XCTAssertLessThanOrEqual(win.center.x + win.width / 2, 9 + 0.001)
        XCTAssertEqual(win.center.y, 3, accuracy: 0.001)
    }

    func testOpeningWithoutWallIsDropped() {
        let lost = OpeningSpec(kind: .window, center: CGPoint(x: 30, y: 30), axis: .horizontal, width: 1.2, swingSign: 0, hingeAtStart: true)
        let planRooms = house.enumerated().map { PlanRoom(key: "r\($0.offset)", name: "R", type: .living, rect: $0.element.rect) }
        XCTAssertEqual(HouseEditing.reattached([lost], walls: WallBuilder.walls(rooms: planRooms)), [nil])
    }

    // MARK: Außenflächen

    func testAreaSnapsToHouseEdgeAndGrid() {
        let houseRect = CGRect(x: 4, y: 3, width: 8, height: 7)
        let out = AreaEditing.moved(CGRect(x: 5.1, y: 10.12, width: 4, height: 3), guides: [houseRect], plot: plot)
        XCTAssertEqual(out.minY, 10, accuracy: 0.001)   // an die Hauskante
        XCTAssertEqual(out.minX, 5, accuracy: 0.001)    // Raster
    }

    func testAreaStaysOnThePlot() {
        let out = AreaEditing.moved(CGRect(x: 18, y: -2, width: 4, height: 3), guides: [], plot: plot)
        XCTAssertEqual(out.origin, CGPoint(x: 15, y: 0))
    }

    func testResizeKeepsOppositeCornerAndMinimumSize() {
        let rect = CGRect(x: 5, y: 10, width: 4, height: 3)
        let out = AreaEditing.resized(rect, corner: .bottomRight, to: CGPoint(x: 10.6, y: 14.1), guides: [], plot: plot)
        XCTAssertEqual(out, CGRect(x: 5, y: 10, width: 5.5, height: 4))
        let tiny = AreaEditing.resized(rect, corner: .bottomRight, to: CGPoint(x: 0, y: 0), guides: [], plot: plot)
        XCTAssertEqual(tiny, CGRect(x: 5, y: 10, width: 0.5, height: 0.5))
    }

    // MARK: Rückgängig

    @MainActor
    func testUndoRestoresRoomsAreasAndOpenings() throws {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        let context = ModelContext(container)
        let variant = Variant(name: "Test")
        context.insert(variant)
        let a = Room(name: "Wohnen", type: .living, x: 4, y: 3, width: 4, depth: 4)
        let b = Room(name: "Küche", type: .kitchen, x: 8, y: 3, width: 4, depth: 4)
        let terrace = OutdoorArea(name: "Terrasse", kind: .terrace, x: 4, y: 7, width: 4, depth: 3)
        for room in [a, b] { context.insert(room); variant.rooms?.append(room) }
        context.insert(terrace); variant.outdoorAreas?.append(terrace)

        var stack = UndoStack()
        let before = variant.snapshot
        stack.record(before)
        a.width = 5; b.x = 9; b.width = 3
        variant.outdoorAreas?.removeAll { $0 === terrace }
        context.delete(terrace)
        let extra = Room(name: "Büro", type: .office, x: 12, y: 3, width: 3, depth: 3)
        context.insert(extra); variant.rooms?.append(extra)
        let after = variant.snapshot
        XCTAssertNotEqual(before, after)

        let target = try XCTUnwrap(stack.undo(current: after))
        variant.restore(target, context: context)
        XCTAssertEqual(variant.snapshot, before)
        XCTAssertEqual(a.width, 4)
        XCTAssertEqual(variant.rooms?.count, 2)
        XCTAssertEqual(variant.outdoorAreas?.first?.name, "Terrasse")

        let again = try XCTUnwrap(stack.redo(current: variant.snapshot))
        variant.restore(again, context: context)
        XCTAssertEqual(variant.snapshot, after)
        XCTAssertFalse(stack.canRedo)
    }

    func testGestureWithoutEffectLeavesNoUndoStep() {
        var stack = UndoStack()
        let snap = PlanSnapshot(rooms: [], areas: [], openings: [], openingsGenerated: false)
        stack.record(snap)
        stack.dropIfUnchanged(snap)
        XCTAssertFalse(stack.canUndo)
    }
}
