import SwiftData
import XCTest
@testable import HausPlaner

/// Gesamtkonzept: Haus und Garten kommen zusammen vom Server.
@MainActor
final class OutdoorTests: XCTestCase {
    private func makeProject() throws -> (Project, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        let context = ModelContext(container)
        let project = Project(name: "P")
        context.insert(project)
        project.plotWidth = 20
        project.plotDepth = 30
        project.streetSide = .bottom
        project.drivewayOffset = 4
        project.drivewayWidth = 3
        project.drivewayLength = 6
        project.ruleBoundaryDistance = 3
        return (project, context)
    }

    private func outdoor(name: String = "Sonnenterrasse") -> PlanOutdoor {
        PlanOutdoor(
            result: GardenResult(
                placed: [GardenPlaced(kind: "terrace", name: name, rect: PlanRect(xMm: 6000, yMm: 4000, widthMm: 5000, depthMm: 4000))],
                unplaced: ["Pool"], notes: ["Engine-Hinweis"],
                metrics: GardenMetrics(sealedM2: 100, sealedShare: 0.2, greenM2: 500, maxSealedShare: 0.6, sealedOk: true)),
            paths: [PlanRect(xMm: 6000, yMm: 12000, widthMm: 1500, depthMm: 1500)],
            driveway: PlanRect(xMm: 4000, yMm: 16000, widthMm: 3000, depthMm: 14000),
            hedges: ["top"], notes: ["Server-Hinweis"],
            elements: [PlanGardenElement(kind: "terrace", name: name, size: "large", side: "S", roomId: "wohnen")],
            hedgeDirections: ["N"])
    }

    private func candidate() -> PlanCandidate {
        PlanCandidate(
            layout: PlanLayout(rooms: [PlanPlacedRoom(id: "wohnen", xMm: 6000, yMm: 8000, widthMm: 5000, depthMm: 4000, storey: 0)]),
            report: PlanReport(valid: true, results: [], metrics: PlanMetrics(totalRoomAreaM2: 20, envelopeAreaM2: 20, areaDeviationM2: 0)))
    }

    private func concept() -> PlanConcept {
        PlanConcept(title: "Idee", idea: "Text", envelopeWidthMm: 5000, envelopeDepthMm: 4000, cutouts: [], facade: [], relationships: [])
    }

    private let envelope = PlanRect(xMm: 6000, yMm: 8000, widthMm: 5000, depthMm: 4000)

    // MARK: Anfrage

    func testBriefCarriesPlotAndInterviewAnswers() throws {
        let (project, _) = try makeProject()
        project.parking = .carport
        project.gardenWishes = [.terrace, .pool]
        project.setInterviewChoice("abends", ["abends"])
        project.setInterviewChoice("blick", ["wohnen", "kueche"])
        let brief = try XCTUnwrap(GardenPlanning.brief(for: project))
        XCTAssertEqual(brief.streetSide, "bottom")
        XCTAssertEqual(brief.driveway, PlanRect(xMm: 2500, yMm: 24000, widthMm: 3000, depthMm: 6000))
        XCTAssertEqual(brief.buildable, PlanRect(xMm: 3000, yMm: 3000, widthMm: 14000, depthMm: 24000))
        XCTAssertEqual(brief.wishes, ["Terrasse", "Pool"])
        XCTAssertEqual(brief.sun, "W")
        XCTAssertTrue(brief.carport)
        XCTAssertTrue(brief.kitchenView)
        XCTAssertNil(brief.elements)
    }

    func testBriefForRefiningKeepsTheGardenOfTheIdea() throws {
        let (project, _) = try makeProject()
        let brief = try XCTUnwrap(GardenPlanning.brief(for: project, current: outdoor()))
        XCTAssertEqual(brief.elements?.first?.name, "Sonnenterrasse")
        XCTAssertEqual(brief.hedges, ["N"])
        XCTAssertNil(brief.sun)
        XCTAssertFalse(brief.carport)
    }

    func testNoBriefWithoutPlotSize() throws {
        let (project, _) = try makeProject()
        project.plotWidth = 0
        XCTAssertNil(GardenPlanning.brief(for: project))
    }

    // MARK: Flächen

    func testAreasUseExtendedDrivewayAndPath() throws {
        let (project, _) = try makeProject()
        let areas = GardenPlanning.areas(for: outdoor(), project: project)
        XCTAssertEqual(areas.map(\.name), ["Einfahrt", "Weg", "Sonnenterrasse", "Hecke"])
        XCTAssertEqual(areas[0].rect, CGRect(x: 4, y: 16, width: 3, height: 14))
        XCTAssertEqual(areas[1].kind, .path)
        XCTAssertEqual(areas[2].kind, .terrace)
    }

    func testHintsListMissingPlaceFirst() {
        XCTAssertEqual(OutdoorSummary.hints(outdoor()), ["Für „Pool“ war kein Platz.", "Server-Hinweis", "Engine-Hinweis"])
    }

    // MARK: Speichern und Stand

    func testCurrentOutdoorComesFromResultThenFromChosenStep() throws {
        let (project, context) = try makeProject()
        var result = PlanConceptResult(concept: concept(), status: .ok, candidate: candidate(), message: "", envelope: envelope, cutouts: [])
        result.outdoor = outdoor()
        let response = PlanConceptsResponse(results: [result], dropped: [], usage: PlanUsage(inputTokens: 1, outputTokens: 1, provider: "f", model: "m"))
        let idea = try XCTUnwrap(IdeaStore.save(response, to: project, context: context).first)
        XCTAssertEqual(IdeaStore.currentOutdoor(of: idea)?.result.placed.first?.name, "Sonnenterrasse")

        var refined = PlanRefineResponse(concept: concept(), explanation: "", envelope: envelope, cutouts: [], status: .ok,
                                         candidates: [candidate(), candidate()], message: "", notes: [], usage: nil)
        refined.outdoors = [outdoor(name: "Eins"), outdoor(name: "Zwei")]
        let step = try XCTUnwrap(IdeaStore.addStep(refined, wish: "x", pinned: [], to: idea, context: context))
        XCTAssertEqual(IdeaStore.currentOutdoor(of: idea)?.result.placed.first?.name, "Eins")
        step.chosenIndex = 1
        XCTAssertEqual(IdeaStore.currentOutdoor(of: idea)?.result.placed.first?.name, "Zwei")
    }

    func testRefinedStepWithoutGardenHidesTheOldGarden() throws {
        let (project, context) = try makeProject()
        var result = PlanConceptResult(concept: concept(), status: .ok, candidate: candidate(), message: "", envelope: envelope, cutouts: [])
        result.outdoor = outdoor()
        let response = PlanConceptsResponse(results: [result], dropped: [], usage: PlanUsage(inputTokens: 1, outputTokens: 1, provider: "f", model: "m"))
        let idea = try XCTUnwrap(IdeaStore.save(response, to: project, context: context).first)
        let refined = PlanRefineResponse(concept: concept(), explanation: "", envelope: envelope, cutouts: [], status: .ok,
                                         candidates: [candidate()], message: "", notes: [], usage: nil)
        XCTAssertNotNil(IdeaStore.addStep(refined, wish: "x", pinned: [], to: idea, context: context))
        XCTAssertNil(IdeaStore.currentOutdoor(of: idea))
    }

    func testApplyReplacesOutdoorAreasOfTheVariant() throws {
        let (project, context) = try makeProject()
        let variant = Variant(name: "V")
        context.insert(variant)
        variant.project = project
        let old = OutdoorArea(name: "Alt", kind: .lawn, x: 0, y: 0, width: 1, depth: 1)
        context.insert(old)
        old.variant = variant
        GardenPlanning.apply(GardenPlanning.areas(for: outdoor(), project: project), to: variant, context: context)
        XCTAssertEqual((variant.outdoorAreas ?? []).map(\.name).sorted(), ["Einfahrt", "Hecke", "Sonnenterrasse", "Weg"])
    }

    // MARK: Dekodierung

    func testDecodesServerAnswerWithAndWithoutGarden() throws {
        let json = """
        {"concept":{"title":"A","idea":"B","envelopeWidthMm":5000,"envelopeDepthMm":4000,"cutouts":[],"facade":[],"relationships":[]},
         "status":"OK","candidate":null,"message":"","envelope":{"xMm":0,"yMm":0,"widthMm":5000,"depthMm":4000},"cutouts":[],
         "outdoor":{"result":{"placed":[{"kind":"terrace","name":"Terrasse","rect":{"xMm":0,"yMm":0,"widthMm":5000,"depthMm":4000}}],
            "unplaced":[],"notes":[],"metrics":{"sealedM2":1.0,"sealedShare":0.1,"greenM2":2.0,"maxSealedShare":0.6,"sealedOk":true}},
          "paths":[{"xMm":0,"yMm":0,"widthMm":1500,"depthMm":1500}],"driveway":null,"hedges":["top"],"notes":["x"],
          "elements":[{"kind":"terrace","name":"","size":"large","side":"S","roomId":null}],"hedgeDirections":["N"]}}
        """
        let with = try JSONDecoder().decode(PlanConceptResult.self, from: Data(json.utf8))
        XCTAssertEqual(with.outdoor?.paths.count, 1)
        XCTAssertNil(with.outdoor?.driveway)
        XCTAssertNil(with.outdoor?.elements.first?.roomId)
        let old = """
        {"concept":{"title":"A","idea":"B","envelopeWidthMm":5000,"envelopeDepthMm":4000,"cutouts":[],"facade":[],"relationships":[]},
         "status":"OK","candidate":null,"message":"","envelope":{"xMm":0,"yMm":0,"widthMm":5000,"depthMm":4000},"cutouts":[]}
        """
        XCTAssertNil(try JSONDecoder().decode(PlanConceptResult.self, from: Data(old.utf8)).outdoor)
    }
}
