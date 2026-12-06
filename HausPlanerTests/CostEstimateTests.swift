import XCTest
@testable import HausPlaner

final class CostEstimateTests: XCTestCase {
    private func calc(rooms: [CostCalculator.RoomInput] = [.init(width: 10, depth: 10)],
                      outdoor: [CostCalculator.OutdoorInput] = [],
                      manual: [CostCalculator.ManualItem] = [],
                      corners: Int? = nil) -> CostCalculator.Result {
        CostCalculator.calculate(rooms: rooms, outdoor: outdoor, manualItems: manual, houseCostPerSquareMeter: 3000,
                                 enabledCategories: [.house, .outdoor, .sideCosts], exteriorCorners: corners,
                                 allowances: .standard)
    }

    func testRegionPriceForSteinfurtAndFallback() {
        XCTAssertEqual(CostRegion.bauwerkPerSquareMeter(for: "Kreis Steinfurt"), 2903)
        XCTAssertEqual(CostRegion.bauwerkPerSquareMeter(for: "NRW"), 3000)
        XCTAssertNil(CostRegion.bauwerkPerSquareMeter(for: "Atlantis"))
        XCTAssertEqual(CostRegion.all.count, 49)
        XCTAssertEqual(CostRegion.defaultName, "Kreis Steinfurt")
    }

    func testAllowancesWhenNothingIsPlannedYet() {
        let r = calc()
        XCTAssertEqual(r.byCategory[.house], 300_000)
        XCTAssertEqual(r.byCategory[.sideCosts] ?? 0, 45_000, accuracy: 0.01)   // 15 % Baunebenkosten
        XCTAssertEqual(r.byCategory[.outdoor] ?? 0, 24_000, accuracy: 0.01)     // 8 % Außenanlagen
        XCTAssertEqual(r.total, 369_000, accuracy: 0.01)
        XCTAssertTrue(r.usesAllowances)
    }

    func testPlannedOutdoorAndManualSideCostsReplaceAllowances() {
        let r = calc(outdoor: [.init(kind: .terrace, width: 5, depth: 4, costPerSquareMeter: 100)],
                     manual: [.init(category: .sideCosts, amount: 30_000)])
        XCTAssertEqual(r.byCategory[.outdoor], 2_000)
        XCTAssertEqual(r.byCategory[.sideCosts], 30_000)
        XCTAssertFalse(r.usesAllowances)
    }

    func testEveryCornerBeyondFourAddsOnePercentToTheHouse() {
        XCTAssertEqual(calc(corners: 4).byCategory[.house], 300_000)
        XCTAssertEqual(calc(corners: 8).byCategory[.house] ?? 0, 312_000, accuracy: 0.01)
        XCTAssertEqual(calc(corners: 2).byCategory[.house], 300_000)
    }

    func testRangeIsRoundedAndAroundTheTotal() {
        let r = calc()
        XCTAssertEqual(r.low, 330_000)     // 369.000 × 0,9 = 332.100 → auf 10.000 abgerundet
        XCTAssertEqual(r.high, 430_000)    // 369.000 × 1,15 = 424.350 → auf 10.000 aufgerundet
    }

    func testWithoutAllowancesNothingIsAdded() {
        let r = CostCalculator.calculate(rooms: [.init(width: 10, depth: 10)], outdoor: [], manualItems: [],
                                         houseCostPerSquareMeter: 3000, enabledCategories: [.house, .outdoor, .sideCosts])
        XCTAssertEqual(r.total, 300_000)
    }

    func testDisabledCategoryGetsNoAllowance() {
        let r = CostCalculator.calculate(rooms: [.init(width: 10, depth: 10)], outdoor: [], manualItems: [],
                                         houseCostPerSquareMeter: 3000, enabledCategories: [.house], allowances: .standard)
        XCTAssertEqual(r.total, 300_000)
    }

    func testRangeText() {
        XCTAssertEqual(calc().rangeText, "ca. 330.000–430.000 €")
    }
}
