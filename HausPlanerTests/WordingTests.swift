import XCTest
@testable import HausPlaner

final class WordingTests: XCTestCase {
    private func report(pass: Int, fail: Int, warn: Int) -> PlanReport {
        func results(_ count: Int, _ status: PlanCheckStatus) -> [PlanCheckResult] {
            (0..<count).map { PlanCheckResult(ruleId: "r\($0)", status: status, elementIds: [], message: "m") }
        }
        return PlanReport(valid: fail == 0, results: results(pass, .pass) + results(fail, .fail) + results(warn, .warning),
                          metrics: PlanMetrics(totalRoomAreaM2: 0, envelopeAreaM2: 0, areaDeviationM2: 0))
    }

    func testHeadline() {
        XCTAssertEqual(ReportSummary(report(pass: 3, fail: 0, warn: 0)).headline, "Alles in Ordnung")
        XCTAssertEqual(ReportSummary(report(pass: 3, fail: 1, warn: 0)).headline, "1 Punkt passt nicht")
        XCTAssertEqual(ReportSummary(report(pass: 3, fail: 2, warn: 1)).headline, "2 Punkte passen nicht")
        XCTAssertEqual(ReportSummary(report(pass: 3, fail: 0, warn: 1)).headline, "Passt, mit 1 Hinweis")
        XCTAssertEqual(ReportSummary(report(pass: 3, fail: 0, warn: 2)).headline, "Passt, mit 2 Hinweisen")
    }

    func testBannerNeverHidesFailure() {
        XCTAssertEqual(ReportSummary.bannerText(report(pass: 9, fail: 1, warn: 0)), "1 Punkt passt nicht")
        XCTAssertEqual(ReportSummary.bannerText(report(pass: 9, fail: 0, warn: 0)), "Geprüft: passt. (Nicht alles wird schon geprüft.)")
    }

    func testProgramProblemsUseEverydayWords() {
        let project = Project(name: "x")
        project.envelopeWidth = 0
        let text = PlanMapping.programProblems(for: project).joined()
        XCTAssertFalse(text.lowercased().contains("hülle"))
        XCTAssertTrue(text.contains("Haus"))
    }

    func testUniquePlanName() {
        XCTAssertEqual(PlanMapping.uniqueName("L-Form", existing: []), "L-Form")
        XCTAssertEqual(PlanMapping.uniqueName("L-Form", existing: ["L-Form"]), "L-Form (2)")
        XCTAssertEqual(PlanMapping.uniqueName("L-Form", existing: ["L-Form", "L-Form (2)"]), "L-Form (3)")
        XCTAssertEqual(PlanMapping.uniqueName("  ", existing: []), "Grundriss")
    }
}
