import XCTest
@testable import HausPlaner

final class PlanDiffTests: XCTestCase {
    private func room(_ id: String, _ x: Int, _ y: Int, _ w: Int, _ d: Int, storey: Int = 0) -> PlanPlacedRoom {
        PlanPlacedRoom(id: id, xMm: x, yMm: y, widthMm: w, depthMm: d, storey: storey)
    }

    func testSameLayoutHasNoChanges() {
        let layout = PlanLayout(rooms: [room("a", 0, 0, 4000, 3000), room("b", 4000, 0, 3000, 3000)])
        XCTAssertEqual(PlanDiff.entries(before: layout, after: layout), [])
    }

    func testShiftedHouseIsNotAChange() {
        let before = PlanLayout(rooms: [room("a", 0, 0, 4000, 3000), room("b", 4000, 0, 3000, 3000)])
        let after = PlanLayout(rooms: [room("a", 2000, 1500, 4000, 3000), room("b", 6000, 1500, 3000, 3000)])
        XCTAssertEqual(PlanDiff.entries(before: before, after: after), [])
    }

    func testAddedRemovedMovedResized() {
        let before = PlanLayout(rooms: [
            room("wohnen", 0, 0, 5000, 4000), room("kueche", 5000, 0, 3000, 4000),
            room("bad", 0, 4000, 3000, 2000), room("abstell", 3000, 4000, 2000, 2000),
        ])
        let after = PlanLayout(rooms: [
            room("wohnen", 0, 0, 5000, 5000), room("kueche", 0, 5000, 3000, 4000),
            room("bad", 0, 4000, 3000, 2000), room("buero", 5000, 0, 3000, 3000),
        ])
        let entries = PlanDiff.entries(before: before, after: after)
        XCTAssertEqual(entries.map(\.roomID), ["wohnen", "kueche", "buero", "abstell"])
        XCTAssertEqual(entries[0].change, .resized(deltaM2: 5, moved: false))
        XCTAssertEqual(entries[1].change, .moved)
        XCTAssertEqual(entries[2].change, .added)
        XCTAssertEqual(entries[3].change, .removed)
        XCTAssertEqual(PlanDiff.highlighted(entries, inBefore: true), ["wohnen", "kueche", "abstell"])
        XCTAssertEqual(PlanDiff.highlighted(entries, inBefore: false), ["wohnen", "kueche", "buero"])
    }

    func testSameAreaOtherProportionsCountsAsMoved() {
        let before = PlanLayout(rooms: [room("a", 0, 0, 4000, 3000)])
        let after = PlanLayout(rooms: [room("a", 0, 0, 3000, 4000)])
        XCTAssertEqual(PlanDiff.entries(before: before, after: after).map(\.change), [.moved])
    }

    func testOtherStoreyCountsAsMoved() {
        let before = PlanLayout(rooms: [room("eg", 0, 0, 4000, 3000), room("kind", 0, 3000, 4000, 3000)])
        let after = PlanLayout(rooms: [room("eg", 0, 0, 4000, 3000), room("kind", 0, 3000, 4000, 3000, storey: 1)])
        XCTAssertEqual(PlanDiff.entries(before: before, after: after), [.init(roomID: "kind", storey: 1, change: .moved)])
    }

    func testTexts() {
        XCTAssertEqual(PlanDiff.text(for: .init(roomID: "a", storey: 0, change: .added), name: "Büro"), "Büro: neu")
        XCTAssertEqual(PlanDiff.text(for: .init(roomID: "a", storey: 0, change: .removed), name: "Büro"), "Büro: entfernt")
        XCTAssertEqual(PlanDiff.text(for: .init(roomID: "a", storey: 0, change: .moved), name: "Küche"), "Küche: liegt woanders")
        XCTAssertEqual(PlanDiff.text(for: .init(roomID: "a", storey: 0, change: .resized(deltaM2: 2.5, moved: false)), name: "Wohnen"),
                       "Wohnen: 2,5 m² größer")
        XCTAssertEqual(PlanDiff.text(for: .init(roomID: "a", storey: 0, change: .resized(deltaM2: -4, moved: true)), name: "Bad"),
                       "Bad: 4 m² kleiner, liegt woanders")
    }
}
