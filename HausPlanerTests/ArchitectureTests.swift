import XCTest
import CoreGraphics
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
}
