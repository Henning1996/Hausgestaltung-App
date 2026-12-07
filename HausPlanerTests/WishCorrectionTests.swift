import XCTest
import SwiftData
@testable import HausPlaner

@MainActor
final class WishCorrectionTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        return ModelContext(container)
    }

    private let envelope = PlanRect(xMm: 0, yMm: 0, widthMm: 8000, depthMm: 8000)
    private let usage = PlanUsage(inputTokens: 1, outputTokens: 1, provider: "f", model: "m")

    private func candidate(kitchenX: Int) -> PlanCandidate {
        PlanCandidate(
            layout: PlanLayout(rooms: [
                PlanPlacedRoom(id: "wohnen", xMm: 0, yMm: 0, widthMm: 5000, depthMm: 4000, storey: 0),
                PlanPlacedRoom(id: "kueche", xMm: kitchenX, yMm: 4000, widthMm: 3000, depthMm: 4000, storey: 0),
            ]),
            report: PlanReport(valid: true, results: [], metrics: PlanMetrics(totalRoomAreaM2: 32, envelopeAreaM2: 64, areaDeviationM2: 0)))
    }

    private func concept(_ title: String) -> PlanConcept {
        PlanConcept(title: title, idea: "Idee", envelopeWidthMm: 8000, envelopeDepthMm: 8000, cutouts: [], facade: [], relationships: [])
    }

    private func wish(_ id: String, met: Bool?, must: Bool = false) -> PlanWishResult {
        PlanWishResult(id: id, label: "Wunsch \(id)", must: must, met: met, reason: met == false ? "Grund \(id)" : "", rule: false)
    }

    private func response(_ candidates: [PlanCandidate], wishes: [[PlanWishResult]]?) -> PlanRefineResponse {
        var response = PlanRefineResponse(concept: concept("Neu"), explanation: "", envelope: envelope, cutouts: [], status: .ok,
                                          candidates: candidates, message: "", notes: [], usage: usage)
        response.wishes = wishes
        return response
    }

    private func makeIdea(_ context: ModelContext, wishes: [PlanWishResult]) -> (Project, IdeaRecord) {
        let project = Project(name: "P")
        context.insert(project)
        var result = PlanConceptResult(concept: concept("Start"), status: .ok, candidate: candidate(kitchenX: 0),
                                       message: "", envelope: envelope, cutouts: [])
        result.wishes = wishes
        let idea = IdeaStore.save(PlanConceptsResponse(results: [result], dropped: [], usage: usage), to: project, context: context)[0]
        return (project, idea)
    }

    func testNothingBrokenWithoutAChange() throws {
        let context = try makeContext()
        let (_, idea) = makeIdea(context, wishes: [wish("a", met: true), wish("b", met: false)])
        XCTAssertTrue(RefineModel(idea: idea).brokenWishes.isEmpty)
    }

    func testOnlyWishesTheChangeBrokeAreListedMustFirst() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context, wishes: [wish("a", met: true), wish("b", met: false), wish("c", met: true, must: true), wish("d", met: true)])
        let model = RefineModel(idea: idea)
        let changed = response([candidate(kitchenX: 5000)],
                               wishes: [[wish("a", met: false), wish("b", met: false), wish("c", met: false, must: true), wish("d", met: nil)]])
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in changed }
        XCTAssertEqual(model.brokenWishes.map(\.id), ["c", "a"])
    }

    func testBrokenWishesFollowTheChosenProposalAndTheStepBefore() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context, wishes: [wish("a", met: true)])
        let model = RefineModel(idea: idea)
        let first = response([candidate(kitchenX: 5000), candidate(kitchenX: 2000)], wishes: [[wish("a", met: false)], [wish("a", met: true)]])
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in first }
        XCTAssertEqual(model.brokenWishes.map(\.id), ["a"])
        model.choose(1, context: context)
        XCTAssertTrue(model.brokenWishes.isEmpty)
        model.choose(0, context: context)
        // Der zweite Schritt startet vom kaputten Stand: Dort war „a“ schon offen, also nichts neu verletzt.
        let second = response([candidate(kitchenX: 1000)], wishes: [[wish("a", met: false)]])
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in second }
        XCTAssertTrue(model.brokenWishes.isEmpty)
    }

    func testCorrectionTextNamesTheWishesAndAsksToKeepTheRest() {
        let text = WishCorrection.text(for: [wish("a", met: false), wish("b", met: false)])
        XCTAssertTrue(text.contains("Wunsch a"))
        XCTAssertTrue(text.contains("Grund a"))
        XCTAssertTrue(text.contains("Wunsch b"))
        XCTAssertTrue(text.contains("Alles andere soll so bleiben"))
    }
}
