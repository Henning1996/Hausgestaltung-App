import XCTest
import CoreGraphics
@testable import HausPlaner

final class WalkSpaceTests: XCTestCase {
    private let rooms = [
        PlanRoom(key: "a", name: "Wohnen", type: .living, rect: CGRect(x: 0, y: 0, width: 4, height: 4)),
        PlanRoom(key: "b", name: "Küche", type: .kitchen, rect: CGRect(x: 4, y: 0, width: 6, height: 4)),
    ]
    private let door = OpeningSpec(kind: .door, center: CGPoint(x: 4, y: 2), axis: .vertical, width: 0.9, swingSign: 1, hingeAtStart: true)

    func testYouStandInRoomsButNotInWallsOrOutside() {
        let space = WalkSpace(rooms: rooms, openings: [])
        XCTAssertTrue(space.canStand(at: CGPoint(x: 2, y: 2)))
        XCTAssertFalse(space.canStand(at: CGPoint(x: 4, y: 2)), "in der Wand")
        XCTAssertFalse(space.canStand(at: CGPoint(x: 0.1, y: 2)), "zu nah an der Wand")
        XCTAssertFalse(space.canStand(at: CGPoint(x: -1, y: 2)))
    }

    func testDoorsLetYouThroughButWindowsAndTheFrontDoorDoNot() {
        XCTAssertTrue(WalkSpace(rooms: rooms, openings: [door]).canStand(at: CGPoint(x: 4, y: 2)))
        XCTAssertFalse(WalkSpace(rooms: rooms, openings: [door]).canStand(at: CGPoint(x: 4, y: 3.2)), "neben der Tür steht die Wand")
        var window = door
        window.kind = .window
        XCTAssertFalse(WalkSpace(rooms: rooms, openings: [window]).canStand(at: CGPoint(x: 4, y: 2)))
        var entrance = door
        entrance.kind = .entrance
        XCTAssertFalse(WalkSpace(rooms: rooms, openings: [entrance]).canStand(at: CGPoint(x: 4, y: 2)))
    }

    func testWalkingThroughTheDoorReachesTheNextRoom() {
        let space = WalkSpace(rooms: rooms, openings: [door])
        var p = CGPoint(x: 2, y: 2)
        for _ in 0..<40 { p = space.step(from: p, by: CGVector(dx: 0.1, dy: 0)) }
        XCTAssertGreaterThan(p.x, 5)
    }

    func testAtAWallYouSlideAlongIt() {
        let space = WalkSpace(rooms: rooms, openings: [])
        let p = space.step(from: CGPoint(x: 3.5, y: 2), by: CGVector(dx: 0.2, dy: 0.2))
        XCTAssertEqual(p.x, 3.5, accuracy: 1e-9)
        XCTAssertEqual(p.y, 2.2, accuracy: 1e-9)
        XCTAssertEqual(space.step(from: CGPoint(x: 3.5, y: 2), by: CGVector(dx: 0.2, dy: 0)), CGPoint(x: 3.5, y: 2))
    }

    func testMotionFollowsTheViewDirection() {
        // Blick nach oben im Plan: vorwärts = −y.
        let ahead = WalkSpace.motion(yaw: 0, stick: CGVector(dx: 0, dy: 1), seconds: 1)
        XCTAssertEqual(ahead.dx, 0, accuracy: 1e-9)
        XCTAssertEqual(ahead.dy, -WalkSpace.speed, accuracy: 1e-9)
        // Blick nach rechts (−90°): vorwärts = +x, seitwärts rechts = +y.
        let turned = WalkSpace.motion(yaw: -.pi / 2, stick: CGVector(dx: 0, dy: 1), seconds: 1)
        XCTAssertEqual(turned.dx, WalkSpace.speed, accuracy: 1e-9)
        let strafe = WalkSpace.motion(yaw: -.pi / 2, stick: CGVector(dx: 1, dy: 0), seconds: 1)
        XCTAssertEqual(strafe.dy, WalkSpace.speed, accuracy: 1e-9)
    }

    func testStartIsTheLivingRoomLookingAlongItsLongSide() {
        let start = WalkSpace.start(in: rooms.reversed())
        XCTAssertEqual(start?.point, CGPoint(x: 2, y: 2))
        XCTAssertEqual(WalkSpace.start(in: [rooms[1]])?.yaw ?? 0, -.pi / 2, accuracy: 1e-9)
        XCTAssertNil(WalkSpace.start(in: []))
    }

    func testViewTurnsToTheWidestWindowThenTheDoor() {
        let room = PlanRoom(key: "w", name: "Wohnen", type: .living, rect: CGRect(x: 0, y: 0, width: 6, height: 4))
        func spec(_ kind: OpeningKind, _ center: CGPoint, _ axis: Axis, _ width: CGFloat) -> OpeningSpec {
            OpeningSpec(kind: kind, center: center, axis: axis, width: width, swingSign: 1, hingeAtStart: true)
        }
        let door = spec(.door, CGPoint(x: 0, y: 2), .vertical, 0.9)
        let small = spec(.window, CGPoint(x: 3, y: 0), .horizontal, 1.0)
        let wide = spec(.window, CGPoint(x: 3, y: 4), .horizontal, 2.4)
        let elsewhere = spec(.window, CGPoint(x: 9, y: 4), .horizontal, 3.0)
        XCTAssertEqual(WalkSpace.viewYaw(in: room, openings: [door, small, wide, elsewhere]), .pi, accuracy: 1e-9)
        XCTAssertEqual(WalkSpace.viewYaw(in: room, openings: [door, small]), 0, accuracy: 1e-9)
        XCTAssertEqual(WalkSpace.viewYaw(in: room, openings: [door, elsewhere]), .pi / 2, accuracy: 1e-9)
        XCTAssertEqual(WalkSpace.viewYaw(in: room, openings: []), -.pi / 2, accuracy: 1e-9)
        XCTAssertEqual(WalkSpace.start(in: [room], openings: [wide])?.yaw ?? 0, .pi, accuracy: 1e-9)
    }

    func testTinyRoomsStayWalkable() {
        let tiny = [PlanRoom(key: "s", name: "Speis", type: .storage, rect: CGRect(x: 0, y: 0, width: 0.4, height: 2))]
        XCTAssertTrue(WalkSpace(rooms: tiny, openings: []).canStand(at: CGPoint(x: 0.2, y: 1)))
    }
}
