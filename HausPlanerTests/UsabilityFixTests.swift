import SwiftData
import XCTest
@testable import HausPlaner

/// Korrekturen aus den Usability-Tests: Zahleneingabe, Haus auf dem Grundstück, verständliche Prüfung.
@MainActor
final class UsabilityFixTests: XCTestCase {
    private func makeProject() throws -> (Project, ModelContext) {
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let project = Project(name: "P")
        context.insert(project)
        return (project, context)
    }

    private func violatesPlacement(_ project: Project) -> Bool {
        SiteRules.check(project.siteInput).contains { finding in
            guard [.insidePlot, .boundaryDistance].contains(finding.id), case .violated = finding.state else { return false }
            return true
        }
    }

    func testNumberEntryReadsGermanNumbers() {
        XCTAssertEqual(NumberEntry.parse("2,5"), 2.5)
        XCTAssertEqual(NumberEntry.parse("2.5"), 2.5)
        XCTAssertEqual(NumberEntry.parse("500.000"), 500_000)
        XCTAssertEqual(NumberEntry.parse("1.250.000"), 1_250_000)
        XCTAssertEqual(NumberEntry.parse("25"), 25)
        XCTAssertNil(NumberEntry.parse(""))
        XCTAssertNil(NumberEntry.parse("abc"))
    }

    func testNumberEntryKeepsValuesPlausible() {
        XCTAssertEqual(NumberEntry.limit(252_025, to: Project.plotSideRange), 200)
        XCTAssertEqual(NumberEntry.limit(1, to: Project.plotSideRange), 5)
        XCTAssertEqual(NumberEntry.limit(25, to: Project.plotSideRange), 25)
        XCTAssertEqual(NumberEntry.limit(7, to: nil), 7)
        XCTAssertEqual(NumberEntry.editing(500_000), "500000")
        XCTAssertEqual(NumberEntry.display(500_000), "500.000")
    }

    func testHouseFollowsWhenPlotShrinks() throws {
        let (project, _) = try makeProject()
        project.applyStarterDefaults()
        project.plotWidth = 25
        project.plotDepth = 22
        project.keepHouseOnPlot()
        XCTAssertFalse(violatesPlacement(project), "Nach neuen Grundstücksmaßen steht das Haus wieder erlaubt.")
    }

    func testHouseThatFitsStaysWhereItIs() throws {
        let (project, _) = try makeProject()
        project.plotWidth = 30
        project.plotDepth = 30
        project.houseRect = CGRect(x: 12, y: 10, width: 10, height: 8)
        project.keepHouseOnPlot()
        XCTAssertEqual(project.houseRect, CGRect(x: 12, y: 10, width: 10, height: 8))
    }

    func testSensiblePlacementLeavesRoomBehindDriveway() throws {
        let (project, _) = try makeProject()
        project.plotWidth = 25
        project.plotDepth = 22
        project.streetSide = .bottom
        project.drivewayOffset = 4
        project.houseRect = CGRect(x: 0, y: 0, width: 10, height: 9)
        project.placeHouseSensibly()
        let house = project.houseRect
        XCTAssertFalse(violatesPlacement(project))
        XCTAssertTrue(house.minX >= 4 + 1.5 || house.maxX <= 4 - 1.5, "Hinter der Einfahrt bleibt Platz für den Carport.")
    }

    func testReportHidesPlaceholders() {
        let results = [
            PlanCheckResult(ruleId: "access.doors", status: .notChecked, elementIds: [], message: "Noch nicht implementiert."),
            PlanCheckResult(ruleId: "walls", status: .notChecked, elementIds: [], message: "Noch nicht implementiert."),
            PlanCheckResult(ruleId: "stairs.aligned", status: .notChecked, elementIds: [], message: "Nur ein Geschoss geplant."),
            PlanCheckResult(ruleId: "room.present", status: .notChecked, elementIds: ["kind"], message: "Obergeschoss noch nicht geplant."),
        ]
        let readable = ReportSummary.readable(results)
        XCTAssertEqual(readable.count, 2)
        XCTAssertFalse(readable.contains { $0.message.contains("implementiert") })
        XCTAssertTrue(readable.contains { $0.message.contains("Tür") && $0.message.contains("Wandstärken") })
        XCTAssertTrue(readable.contains { $0.elementIds == ["kind"] })
    }

    func testOutsideCarportIsNotAMissingRoom() throws {
        let (project, _) = try makeProject()
        project.parking = .carport
        let full = PlanMapping.program(for: project)
        XCTAssertTrue(full.rooms.contains { $0.type == RoomType.garage.rawValue })
        let layout = PlanLayout(rooms: [])
        let checked = PlanMapping.checkProgram(for: project, layout: layout)
        XCTAssertFalse(checked.rooms.contains { $0.type == RoomType.garage.rawValue })
    }

    func testOperatorErrorIsTranslatedForUsers() {
        let failure = AIFailure(AIServerError.server(
            "Der Claude-Login auf dem Server ist abgelaufen oder fehlt. Per SSH einloggen: docker compose exec -it hausplaner-server claude"))
        XCTAssertFalse(failure.text.contains("SSH"))
        XCTAssertTrue(failure.otherProviderHelps)
        XCTAssertNotNil(failure.detail)
        let plain = AIFailure(AIServerError.timeout)
        XCTAssertNil(plain.detail)
        XCTAssertFalse(plain.otherProviderHelps)
    }
}
