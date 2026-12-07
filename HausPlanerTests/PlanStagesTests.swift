import XCTest
import SwiftData
@testable import HausPlaner

@MainActor
final class PlanStagesTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        return ModelContext(container)
    }

    private func plan(_ name: String, in project: Project, _ context: ModelContext, stage: PlanStage? = nil, filled: Bool = true) -> Variant {
        let variant = Variant(name: name)
        variant.createdAt = Date(timeIntervalSince1970: Double((project.variants ?? []).count))
        context.insert(variant)
        variant.project = project
        if filled {
            let room = Room(name: "Wohnen", type: .living, x: 4, y: 3, width: 4, depth: 4)
            context.insert(room)
            variant.rooms?.append(room)
        }
        variant.stage = stage
        return variant
    }

    private func project(_ context: ModelContext) -> Project {
        let project = Project(name: "Test")
        context.insert(project)
        return project
    }

    func testShortlistHoldsAtMostThree() throws {
        let context = try makeContext()
        let p = project(context)
        let plans = (1...4).map { plan("E\($0)", in: p, context) }
        XCTAssertTrue(p.addToShortlist(plans[0]))
        XCTAssertTrue(p.addToShortlist(plans[1]))
        XCTAssertTrue(p.addToShortlist(plans[2]))
        XCTAssertFalse(p.addToShortlist(plans[3]))
        XCTAssertEqual(p.shortlist.map(\.name), ["E1", "E2", "E3"])
        XCTAssertNil(plans[3].stage)
    }

    func testChoosingKeepsExactlyOneAndReturnsTheOldOneToTheShortlist() throws {
        let context = try makeContext()
        let p = project(context)
        let a = plan("A", in: p, context, stage: .shortlist)
        let b = plan("B", in: p, context, stage: .shortlist)
        p.choose(a)
        XCTAssertTrue(p.chosenPlan === a)
        XCTAssertEqual(p.shortlist.map(\.name), ["B"])
        p.choose(b)
        XCTAssertTrue(p.chosenPlan === b)
        XCTAssertEqual(p.shortlist.map(\.name), ["A"])
    }

    func testOldChosenGoesToArchiveWhenShortlistIsFull() throws {
        let context = try makeContext()
        let p = project(context)
        let old = plan("Alt", in: p, context, stage: .chosen)
        for i in 1...3 { _ = plan("S\(i)", in: p, context, stage: .shortlist) }
        let fromArchive = plan("Archiv", in: p, context, stage: .archive)
        p.choose(fromArchive)
        XCTAssertEqual(old.stage, .archive)
        XCTAssertEqual(p.shortlist.count, 3)
    }

    func testMigrationKeepsFavouriteAndArchivesTheRest() throws {
        let context = try makeContext()
        let p = project(context)
        let first = plan("Erster", in: p, context)
        let favourite = plan("Favorit", in: p, context)
        favourite.isFavorite = true
        _ = plan("Leer", in: p, context, filled: false)
        p.migrateStages(context: context)
        XCTAssertEqual(favourite.stage, .chosen)
        XCTAssertEqual(first.stage, .archive)
        XCTAssertEqual((p.variants ?? []).count, 2)
        // Zweiter Lauf ändert nichts mehr.
        p.choose(first)
        p.migrateStages(context: context)
        XCTAssertTrue(p.chosenPlan === first)
    }

    func testNextStepFollowsTheStages() throws {
        let context = try makeContext()
        let p = project(context)
        XCTAssertEqual(p.nextStep, .answerQuestions)
        let room = ProgramRoom(roomID: "wohnen", name: "Wohnen", type: .living)
        context.insert(room)
        room.project = p
        XCTAssertEqual(p.nextStep, .createProposals)
        let idea = IdeaRecord()
        context.insert(idea)
        idea.project = p
        XCTAssertEqual(p.nextStep, .pickFavourites)
        p.proposalsOutdated = true
        XCTAssertEqual(p.nextStep, .renewProposals)
        let a = plan("A", in: p, context, stage: .shortlist)
        XCTAssertEqual(p.nextStep, .compareAndChoose)
        p.choose(a)
        XCTAssertEqual(p.nextStep, .refineDesign)
    }

    func testShortlistingAnIdeaCreatesAPlanWithGardenWishesAndSource() throws {
        let context = try makeContext()
        let p = project(context)
        let idea = IdeaRecord()
        idea.title = "Gartenhof"
        context.insert(idea)
        idea.project = p
        let layout = PlanLayout(rooms: [PlanPlacedRoom(id: "wohnen", xMm: 4000, yMm: 3000, widthMm: 5000, depthMm: 4000, storey: 0)])
        let wishes = [PlanWishResult(id: "w1", label: "Küche am Essen", must: true, met: true, reason: "", rule: false)]
        XCTAssertEqual(Shortlisting.add(idea: idea, layout: layout, outdoor: nil, wishes: wishes, project: p, context: context),
                       .added(name: "Gartenhof"))
        let plan = try XCTUnwrap(p.shortlist.first)
        XCTAssertEqual(plan.wishResults, wishes)
        XCTAssertTrue(p.activePlan(from: idea) === plan)
        for i in 2...3 { _ = self.plan("S\(i)", in: p, context, stage: .shortlist) }
        XCTAssertEqual(Shortlisting.add(idea: idea, layout: layout, outdoor: nil, wishes: [], project: p, context: context), .full)
        XCTAssertEqual(p.shortlist.count, 3)
    }
}
