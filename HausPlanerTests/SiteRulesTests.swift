import XCTest
@testable import HausPlaner

final class SiteRulesTests: XCTestCase {
    private func input() -> SiteInput {
        SiteInput(plotWidth: 20, plotDepth: 30, house: CGRect(x: 5, y: 5, width: 10, height: 8), storeyCount: 1,
                  streetSide: .bottom, drivewayOffset: 4, drivewayWidth: 3, sealedOutdoorArea: 0,
                  rules: SiteRuleSet(), rulesConfirmed: true)
    }

    private func state(_ id: RuleID, _ input: SiteInput) -> RuleState {
        SiteRules.check(input).first { $0.id == id }?.state ?? .unknown
    }

    private func isViolated(_ id: RuleID, _ input: SiteInput) -> Bool {
        if case .violated = state(id, input) { return true }
        return false
    }

    func testBuildableRect() {
        XCTAssertEqual(SiteRules.buildableRect(plotWidth: 20, plotDepth: 30, boundaryDistance: 3), CGRect(x: 3, y: 3, width: 14, height: 24))
    }

    func testBuildableRectNullWhenTooSmall() {
        XCTAssertTrue(SiteRules.buildableRect(plotWidth: 5, plotDepth: 30, boundaryDistance: 3).isNull)
    }

    func testFootprint() {
        XCTAssertEqual(SiteRules.footprint(livingArea: 140, storeys: 2), 84, accuracy: 0.001)
        XCTAssertEqual(SiteRules.footprint(livingArea: 140, storeys: 1), 168, accuracy: 0.001)
        XCTAssertEqual(SiteRules.footprint(livingArea: 140, storeys: 0), 168, accuracy: 0.001)
    }

    func testHouseSizeSquare() {
        XCTAssertEqual(SiteRules.houseSize(area: 84, proportion: 0.5), CGSize(width: 9.0, height: 9.5))
    }

    func testHouseSizeWideIsWiderThanDeep() {
        let s = SiteRules.houseSize(area: 84, proportion: 1)
        XCTAssertGreaterThan(s.width, s.height)
    }

    func testHouseSizeNeverBelowMinimumOrNaN() {
        XCTAssertEqual(SiteRules.houseSize(area: 0, proportion: 0.5), CGSize(width: 4, height: 4))
        XCTAssertEqual(SiteRules.houseSize(area: -.infinity, proportion: .nan), CGSize(width: 4, height: 4))
    }

    func testClampHouseMovesInsidePlot() {
        XCTAssertEqual(SiteRules.clampHouse(CGRect(x: 15, y: -2, width: 10, height: 8), plotWidth: 20, plotDepth: 30),
                       CGRect(x: 10, y: 0, width: 10, height: 8))
    }

    func testClampHouseLargerThanPlotStaysAtOrigin() {
        XCTAssertEqual(SiteRules.clampHouse(CGRect(x: 3, y: 3, width: 25, height: 8), plotWidth: 20, plotDepth: 30).origin.x, 0)
        XCTAssertEqual(SiteRules.clampHouse(CGRect(x: 3, y: 3, width: 25, height: 40), plotWidth: 20, plotDepth: 30).origin, .zero)
    }

    func testCheckAllOk() {
        XCTAssertEqual(SiteRules.check(input()).map(\.id), RuleID.allCases)
        XCTAssertTrue(SiteRules.check(input()).allSatisfy { $0.state == .ok })
    }

    func testCheckBoundaryViolation() {
        var i = input(); i.house.origin.x = 1
        XCTAssertTrue(isViolated(.boundaryDistance, i))
        XCTAssertEqual(state(.builtShare, i), .ok)
    }

    func testCheckBuiltShare() {
        var i = input(); i.house = CGRect(x: 2, y: 5, width: 16, height: 16)
        XCTAssertTrue(isViolated(.builtShare, i))
    }

    func testCheckSealedShare() {
        var i = input(); i.sealedOutdoorArea = 300
        XCTAssertTrue(isViolated(.sealedShare, i))
    }

    func testCheckStoreysAndDriveway() {
        var i = input(); i.storeyCount = 3; i.drivewayWidth = 6
        XCTAssertTrue(isViolated(.storeys, i))
        XCTAssertTrue(isViolated(.drivewayWidth, i))
    }

    func testCheckUnknownWhenRulesNotConfirmed() {
        var i = input(); i.rulesConfirmed = false; i.house.origin.x = 1
        XCTAssertEqual(state(.boundaryDistance, i), .unknown)
        XCTAssertEqual(state(.insidePlot, i), .ok)
    }

    func testCheckOutsidePlot() {
        var i = input(); i.house.origin.x = 15
        XCTAssertTrue(isViolated(.insidePlot, i))
    }

    func testCheckZeroPlot() {
        var i = input(); i.plotWidth = 0
        XCTAssertTrue(isViolated(.insidePlot, i))
        XCTAssertEqual(state(.builtShare, i), .unknown)
    }

    func testStatusPlotOpenWhenZero() {
        var i = input(); i.plotDepth = 0
        if case .open = SiteRules.status(of: .plot, input: i, roomCount: 0, groundFloorRoomArea: 0, budget: 1) {} else { XCTFail() }
    }

    func testStatusRulesOpenUntilConfirmed() {
        var i = input(); i.rulesConfirmed = false
        if case .open = SiteRules.status(of: .rules, input: i, roomCount: 3, groundFloorRoomArea: 60, budget: 1) {} else { XCTFail() }
        if case .done = SiteRules.status(of: .rules, input: input(), roomCount: 3, groundFloorRoomArea: 60, budget: 1) {} else { XCTFail() }
    }

    func testStatusRoomsOpenWithoutRooms() {
        if case .open = SiteRules.status(of: .rooms, input: input(), roomCount: 0, groundFloorRoomArea: 0, budget: 1) {} else { XCTFail() }
    }

    func testStatusRoomsProblemWhenTooBig() {
        if case .problem = SiteRules.status(of: .rooms, input: input(), roomCount: 5, groundFloorRoomArea: 95, budget: 1) {} else { XCTFail() }
    }

    func testStatusPlacementProblem() {
        var i = input(); i.house.origin.x = 1
        if case .problem = SiteRules.status(of: .placement, input: i, roomCount: 1, groundFloorRoomArea: 1, budget: 1) {} else { XCTFail() }
    }

    func testStatusPlacementNeverDoneFromUnknownRules() {
        var i = input(); i.rulesConfirmed = false; i.house.origin.x = 1
        if case .done(let text) = SiteRules.status(of: .placement, input: i, roomCount: 1, groundFloorRoomArea: 1, budget: 1) {
            XCTAssertFalse(text.contains("in Ordnung"))
        } else { XCTFail() }
    }

    func testStatusBudgetOpen() {
        if case .open = SiteRules.status(of: .budget, input: input(), roomCount: 1, groundFloorRoomArea: 1, budget: 0) {} else { XCTFail() }
    }

    func testGuideStepOrderAndTitles() {
        XCTAssertEqual(GuideStep.allCases, [.plot, .rules, .placement, .size, .rooms, .sketch, .budget])
        XCTAssertEqual(GuideStep.sketch.title, "Skizze")
    }

    func testStatusSketchOpenWithoutDockedRooms() {
        let status = SiteRules.status(of: .sketch, input: input(), roomCount: 8, groundFloorRoomArea: 50, budget: 1,
                                      sketchPlaced: 0, sketchPlaceable: 8)
        XCTAssertEqual(status, .open("Freiwillig – zeigt der App, wo welcher Raum liegen soll"))
    }

    func testStatusSketchDoneCountsDockedRooms() {
        let status = SiteRules.status(of: .sketch, input: input(), roomCount: 12, groundFloorRoomArea: 50, budget: 1,
                                      sketchPlaced: 3, sketchPlaceable: 8)
        XCTAssertEqual(status, .done("3 von 8 Räumen gelegt"))
    }

    func testStatusSketchSingularRoom() {
        let status = SiteRules.status(of: .sketch, input: input(), roomCount: 4, groundFloorRoomArea: 50, budget: 1,
                                      sketchPlaced: 1, sketchPlaceable: 1)
        XCTAssertEqual(status, .done("1 von 1 Raum gelegt"))
    }

    func testStarterRooms() {
        for (area, storeys) in [(90.0, 1), (140.0, 2), (200.0, 2), (140.0, 1)] {
            let rooms = SiteRules.starterRooms(livingArea: area, storeys: storeys)
            let sum = rooms.reduce(0) { $0 + $1.area }
            XCTAssertFalse(rooms.isEmpty)
            XCTAssertEqual(Set(rooms.map(\.name)).count, rooms.count)
            XCTAssertLessThanOrEqual(sum, area + 0.01)
            XCTAssertGreaterThanOrEqual(sum, area * 0.85)
            XCTAssertLessThanOrEqual(rooms.filter { $0.storey == 0 }.reduce(0) { $0 + $1.area },
                                     SiteRules.footprint(livingArea: area, storeys: storeys) + 0.01)
            if storeys == 1 { XCTAssertTrue(rooms.allSatisfy { $0.storey == 0 }) }
        }
    }

    func testRoomSizeFits() {
        XCTAssertFalse(SiteRules.roomSizeFits(area: 2.5, tolerancePercent: 10, minWidth: 2))
        XCTAssertTrue(SiteRules.roomSizeFits(area: 2.5, tolerancePercent: 10, minWidth: 1))
        XCTAssertTrue(SiteRules.roomSizeFits(area: 12, tolerancePercent: 10, minWidth: 2))
        XCTAssertFalse(SiteRules.roomSizeFits(area: 4.5, tolerancePercent: 10, minWidth: 2))
        XCTAssertFalse(SiteRules.roomSizeFits(area: 0, tolerancePercent: 10, minWidth: 2))
        XCTAssertFalse(SiteRules.roomSizeFits(area: .nan, tolerancePercent: 10, minWidth: .infinity))
    }

    func testStarterRoomsAreBuildable() {
        for area in stride(from: 60.0, through: 260.0, by: 5) {
            for storeys in [1, 2] {
                for room in SiteRules.starterRooms(livingArea: area, storeys: storeys) {
                    XCTAssertTrue(SiteRules.roomSizeFits(area: room.area, tolerancePercent: 10, minWidth: room.minWidth),
                                  "\(room.name) \(room.area) m² bei \(area) m², \(storeys) Geschosse")
                }
            }
        }
    }

    func testBriefLinesMentionStreetAndStoreys() {
        let t = SiteRules.briefLines(input(), northDegrees: 0).joined(separator: " ")
        XCTAssertTrue(t.contains("Straße"))
        XCTAssertTrue(t.contains("Süden"))
        XCTAssertTrue(t.contains("Einfahrt"))
    }

    func testStreetSideLabelFollowsNorth() {
        XCTAssertEqual(PlotSide.bottom.label(northDegrees: 0), "im Süden")
        XCTAssertEqual(PlotSide.bottom.label(northDegrees: 180), "im Norden")
        XCTAssertEqual(PlotSide.right.label(northDegrees: 0), "im Osten")
    }

    func testDrivewayRectUsesLength() {
        let plot = CGSize(width: 20, height: 30)
        XCTAssertEqual(SiteRules.drivewayRect(side: .bottom, offset: 4, width: 3, length: 12, plot: plot),
                       CGRect(x: 2.5, y: 18, width: 3, height: 12))
        XCTAssertEqual(SiteRules.drivewayRect(side: .top, offset: 4, width: 3, length: 12, plot: plot),
                       CGRect(x: 2.5, y: 0, width: 3, height: 12))
        XCTAssertEqual(SiteRules.drivewayRect(side: .left, offset: 4, width: 3, length: 8, plot: plot),
                       CGRect(x: 0, y: 2.5, width: 8, height: 3))
        XCTAssertEqual(SiteRules.drivewayRect(side: .right, offset: 4, width: 3, length: 8, plot: plot),
                       CGRect(x: 12, y: 2.5, width: 8, height: 3))
    }

    func testDrivewayLengthIsClampedToPlot() {
        XCTAssertEqual(SiteRules.clampDrivewayLength(50, side: .bottom, plotWidth: 20, plotDepth: 30), 30)
        XCTAssertEqual(SiteRules.clampDrivewayLength(50, side: .left, plotWidth: 20, plotDepth: 30), 20)
        XCTAssertEqual(SiteRules.clampDrivewayLength(0.2, side: .bottom, plotWidth: 20, plotDepth: 30), 3)
        XCTAssertEqual(SiteRules.clampDrivewayLength(.nan, side: .bottom, plotWidth: 20, plotDepth: 30), 5)
        XCTAssertEqual(SiteRules.clampDrivewayLength(7.3, side: .bottom, plotWidth: 20, plotDepth: 30), 7.5)
        XCTAssertEqual(SiteRules.clampDrivewayLength(5, side: .bottom, plotWidth: 20, plotDepth: 2), 2)
    }

    func testBriefLinesMentionDrivewayLength() {
        var i = input(); i.drivewayLength = 14
        XCTAssertTrue(SiteRules.briefLines(i, northDegrees: 0).joined(separator: " ").contains("14 m lang"))
    }
}
