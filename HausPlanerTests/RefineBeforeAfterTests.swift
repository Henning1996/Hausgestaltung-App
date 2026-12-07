import XCTest
import SwiftData
@testable import HausPlaner

@MainActor
final class RefineBeforeAfterTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        return ModelContext(container)
    }

    private let envelope = PlanRect(xMm: 0, yMm: 0, widthMm: 8000, depthMm: 8000)

    /// Wohnen fest oben links, die Küche an wechselnder Stelle.
    private func candidate(kitchenX: Int, kitchenY: Int) -> PlanCandidate {
        PlanCandidate(
            layout: PlanLayout(rooms: [
                PlanPlacedRoom(id: "wohnen", xMm: 0, yMm: 0, widthMm: 5000, depthMm: 4000, storey: 0),
                PlanPlacedRoom(id: "kueche", xMm: kitchenX, yMm: kitchenY, widthMm: 3000, depthMm: 4000, storey: 0),
            ]),
            report: PlanReport(valid: true, results: [], metrics: PlanMetrics(totalRoomAreaM2: 32, envelopeAreaM2: 64, areaDeviationM2: 0)))
    }

    private func concept(_ title: String) -> PlanConcept {
        PlanConcept(title: title, idea: "Idee", envelopeWidthMm: 8000, envelopeDepthMm: 8000, cutouts: [], facade: [], relationships: [])
    }

    private func response(_ candidates: [PlanCandidate]) -> PlanRefineResponse {
        PlanRefineResponse(concept: concept("Neu"), explanation: "", envelope: envelope, cutouts: [], status: .ok,
                           candidates: candidates, message: "", notes: [],
                           usage: PlanUsage(inputTokens: 1, outputTokens: 1, provider: "f", model: "m"))
    }

    private func makeIdea(_ context: ModelContext) -> (Project, IdeaRecord) {
        let project = Project(name: "P")
        context.insert(project)
        let result = PlanConceptResult(concept: concept("Start"), status: .ok, candidate: candidate(kitchenX: 5000, kitchenY: 0),
                                       message: "", envelope: envelope, cutouts: [])
        let idea = IdeaStore.save(PlanConceptsResponse(results: [result], dropped: [], usage: PlanUsage(inputTokens: 1, outputTokens: 1, provider: "f", model: "m")),
                                  to: project, context: context)[0]
        return (project, idea)
    }

    func testNoBeforeWithoutAChange() throws {
        let context = try makeContext()
        let (_, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        XCTAssertNil(model.before)
        XCTAssertTrue(model.diff.isEmpty)
    }

    func testBeforeIsTheStandBeforeEachStep() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        let first = response([candidate(kitchenX: 0, kitchenY: 4000)])
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in first }
        XCTAssertEqual(model.before?.layout, candidate(kitchenX: 5000, kitchenY: 0).layout)
        XCTAssertEqual(model.diff, [.init(roomID: "kueche", storey: 0, change: .moved)])

        let second = response([candidate(kitchenX: 5000, kitchenY: 4000)])
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in second }
        XCTAssertEqual(model.before?.layout, candidate(kitchenX: 0, kitchenY: 4000).layout)

        let steps = RefineModel.sortedSteps(of: idea)
        XCTAssertEqual(steps.count, 2)
        model.restore(step: steps[0])
        XCTAssertEqual(model.before?.layout, candidate(kitchenX: 5000, kitchenY: 0).layout)

        // Ein neues Modell (Ansicht neu geöffnet) zeigt denselben Vergleich wie zuletzt.
        XCTAssertEqual(RefineModel(idea: idea).before?.layout, candidate(kitchenX: 0, kitchenY: 4000).layout)
    }

    func testReplaceKeepsNameStageAndSourceButTakesTheNewPlan() throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context)
        let old = candidate(kitchenX: 5000, kitchenY: 0).layout
        guard case .added = Shortlisting.add(idea: idea, layout: old, outdoor: nil, wishes: [], project: project, context: context) else {
            return XCTFail("nicht übernommen")
        }
        let plan = try XCTUnwrap(project.shortlist.first)
        XCTAssertTrue(project.sourceIdea(of: plan) === idea)
        plan.name = "Unser Liebling"
        plan.rooms?.first?.width = 9  // eigene Änderung im Bild
        let terrace = OutdoorArea(name: "Terrasse", kind: .terrace, x: 1, y: 1, width: 3, depth: 3)
        context.insert(terrace)
        terrace.variant = plan

        let new = candidate(kitchenX: 0, kitchenY: 4000).layout
        let wish = PlanWishResult(id: "w", label: "Küche am Garten", must: false, met: true, reason: "", rule: false)
        Shortlisting.replace(plan, layout: new, outdoor: nil, wishes: [wish], project: project, context: context)

        XCTAssertEqual(plan.name, "Unser Liebling")
        XCTAssertEqual(plan.stage, .shortlist)
        XCTAssertTrue(project.sourceIdea(of: plan) === idea)
        XCTAssertEqual(project.shortlist.count, 1)
        let rooms = (plan.rooms ?? []).sorted { ($0.programID ?? "") < ($1.programID ?? "") }
        XCTAssertEqual(rooms.map(\.programID), ["kueche", "wohnen"])
        XCTAssertEqual(rooms[0].y, 4, accuracy: 0.001)
        XCTAssertEqual(rooms[1].width, 5, accuracy: 0.001)
        XCTAssertTrue((plan.outdoorAreas ?? []).isEmpty)
        XCTAssertEqual(plan.wishResults.map(\.label), ["Küche am Garten"])
    }

    func testOwnPlanHasNoSourceIdea() throws {
        let context = try makeContext()
        let (project, _) = makeIdea(context)
        let own = Variant(name: "Eigener")
        context.insert(own)
        own.project = project
        XCTAssertNil(project.sourceIdea(of: own))
    }
}
