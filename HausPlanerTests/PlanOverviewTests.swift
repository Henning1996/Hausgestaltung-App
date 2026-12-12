import XCTest
@testable import HausPlaner

final class PlanOverviewTests: XCTestCase {
    private let rooms: [PlanOverview.RoomInput] = [
        .init(id: "a", name: "Küche", type: .kitchen, rect: CGRect(x: 9, y: 5, width: 4, height: 5), floor: 0, programID: "kueche"),
        .init(id: "b", name: "Wohnen/Essen", type: .living, rect: CGRect(x: 3, y: 5, width: 6, height: 5), floor: 0, programID: "wohnen"),
        .init(id: "c", name: "Diele", type: .hallway, rect: CGRect(x: 3, y: 10, width: 4, height: 3), floor: 0, programID: "diele"),
        .init(id: "d", name: "Schlafen", type: .bedroom, rect: CGRect(x: 3, y: 5, width: 5, height: 4), floor: 1, programID: "schlafen"),
    ]

    func testFloorIsShiftedToItsCornerAndSorted() {
        let floor = PlanOverview.floor(0, rooms: rooms, entrance: .init(center: CGPoint(x: 5, y: 13), width: 1, horizontal: true, floor: 0))
        XCTAssertEqual(floor.size, CGSize(width: 10, height: 8))
        XCTAssertEqual(floor.boxes.map(\.name), ["Wohnen/Essen", "Küche", "Diele"])
        XCTAssertEqual(floor.boxes.first?.rect.origin, .zero)
        XCTAssertEqual(floor.entrance?.center, CGPoint(x: 2, y: 8))
        XCTAssertNil(PlanOverview.floor(1, rooms: rooms, entrance: .init(center: .zero, width: 1, horizontal: true, floor: 0)).entrance)
    }

    func testLivingRoomIsPickedFirstAndHasOpenPartner() {
        let boxes = PlanOverview.floor(0, rooms: rooms, entrance: nil).boxes
        let living = PlanOverview.defaultSelection(boxes)
        XCTAssertEqual(living?.name, "Wohnen/Essen")
        XCTAssertEqual(PlanOverview.openPartner(of: living!, in: boxes, links: [("kueche", "wohnen", true)])?.name, "Küche")
        XCTAssertNil(PlanOverview.openPartner(of: living!, in: boxes, links: [("kueche", "wohnen", false)]))
    }

    func testDimensionsReadInGerman() {
        let box = PlanOverview.Box(id: "x", name: "Wohnen", type: .living, rect: CGRect(x: 0, y: 0, width: 6, height: 5), programID: nil)
        XCTAssertEqual(box.dimensions, "6,00 × 5,00 m · 30,0 m²")
    }

    func testEmptyFloor() {
        XCTAssertTrue(PlanOverview.floor(2, rooms: rooms, entrance: nil).boxes.isEmpty)
    }
}
