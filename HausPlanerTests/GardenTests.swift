import SwiftData
import XCTest
@testable import HausPlaner

@MainActor
final class GardenTests: XCTestCase {
    private func makeProject() throws -> (Project, Variant, ModelContext) {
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
        let variant = Variant(name: "V")
        context.insert(variant)
        variant.project = project
        let living = Room(name: "Wohnen", type: .living, x: 6, y: 8, width: 5, depth: 4, floor: 0)
        living.programID = "wohnen"
        let upstairs = Room(name: "Schlafen", type: .bedroom, x: 6, y: 8, width: 4, depth: 4, floor: 1)
        for room in [living, upstairs] {
            context.insert(room)
            variant.rooms?.append(room)
        }
        return (project, variant, context)
    }

    private func concept(hedges: [String] = ["bottom", "left"]) -> GardenConcept {
        GardenConcept(
            title: "Sonnengarten", idea: "Weil.",
            result: GardenResult(
                placed: [
                    GardenPlaced(kind: "terrace", name: "Sonnenterrasse", rect: PlanRect(xMm: 6000, yMm: 12000, widthMm: 5000, depthMm: 4000)),
                    GardenPlaced(kind: "pool", name: "", rect: PlanRect(xMm: 12000, yMm: 14000, widthMm: 3000, depthMm: 6000)),
                    GardenPlaced(kind: "play", name: "Spielfläche", rect: PlanRect(xMm: 1000, yMm: 1000, widthMm: 4000, depthMm: 5000)),
                ],
                unplaced: [], notes: [],
                metrics: GardenMetrics(sealedM2: 76, sealedShare: 0.2, greenM2: 524, maxSealedShare: 0.6, sealedOk: true)),
            hedges: hedges, plants: [], tips: [])
    }

    func testSiteUsesGroundFloorRoomsDrivewayAndRule() throws {
        let (project, variant, _) = try makeProject()
        project.ruleMaxSealedShare = 0.5
        project.poolSize = .large
        let site = GardenPlanning.site(for: project, variant: variant)
        XCTAssertEqual(site.plot, PlanPlot(widthMm: 20000, depthMm: 30000, northDegrees: 0))
        XCTAssertEqual(site.house, [GardenHouseRoom(id: "wohnen", name: "Wohnen", type: "living", xMm: 6000, yMm: 8000, widthMm: 5000, depthMm: 4000)])
        XCTAssertEqual(site.driveway, PlanRect(xMm: 2500, yMm: 24000, widthMm: 3000, depthMm: 6000))
        XCTAssertEqual(site.streetSide, "bottom")
        XCTAssertEqual(site.maxSealedShare, 0.5)
        XCTAssertEqual(site.poolSize, "large")
    }

    func testProblemsWithoutGroundFloorRooms() throws {
        let (project, variant, context) = try makeProject()
        XCTAssertTrue(GardenPlanning.problems(for: project, variant: variant).isEmpty)
        for room in variant.rooms ?? [] where room.floor == 0 { context.delete(room) }
        variant.rooms?.removeAll { $0.floor == 0 }
        XCTAssertFalse(GardenPlanning.problems(for: project, variant: variant).isEmpty)
    }

    func testHedgeLeavesDrivewayFree() {
        let rects = GardenPlanning.hedgeRects(
            sides: ["bottom", "left"], plot: CGSize(width: 20, height: 30),
            driveway: CGRect(x: 2.5, y: 24, width: 3, height: 6))
        XCTAssertEqual(rects.count, 3)
        XCTAssertTrue(rects.allSatisfy { !$0.insetBy(dx: 0.01, dy: 0.01).intersects(CGRect(x: 2.5, y: 29, width: 3, height: 1)) })
        XCTAssertTrue(rects.contains(CGRect(x: 5.5, y: 29.5, width: 14.5, height: 0.5)))
    }

    func testAreasMapKindsAndNames() throws {
        let (project, _, _) = try makeProject()
        let areas = GardenPlanning.areas(for: concept(hedges: []), project: project)
        XCTAssertEqual(areas.map(\.kind), [.driveway, .terrace, .pool, .lawn])
        XCTAssertEqual(areas.map(\.name), ["Einfahrt", "Sonnenterrasse", "Pool", "Spielfläche"])
        // Einfahrt 18 × 90 + Terrasse 20 × 120 + Pool 18 × 1200 + Spielrasen 20 × 10
        XCTAssertEqual(GardenPlanning.cost(of: areas), 1620 + 2400 + 21600 + 200, accuracy: 0.01)
    }

    func testCostRangeIsRoundedToThousands() {
        XCTAssertEqual(GardenPlanning.costRange(25820), 21000...30000)
        XCTAssertEqual(GardenPlanning.costRange(0), 0...0)
        XCTAssertEqual(GardenPlanning.costText(25820), "ca. 21.000–30.000 €")
    }

    func testApplyReplacesOutdoorAreasAndFeedsCosts() throws {
        let (project, variant, context) = try makeProject()
        let old = OutdoorArea(name: "Alt", kind: .parking, x: 0, y: 0, width: 2, depth: 2)
        context.insert(old)
        old.variant = variant
        GardenPlanning.apply(concept(), to: variant, project: project, context: context)
        try context.save()
        let areas = variant.outdoorAreas ?? []
        XCTAssertFalse(areas.contains { $0.name == "Alt" })
        XCTAssertEqual(areas.filter { $0.kind == .terrace }.count, 1)
        XCTAssertEqual(areas.filter { $0.name == "Hecke" }.count, 3)
        let terrace = try XCTUnwrap(areas.first { $0.kind == .terrace })
        XCTAssertEqual([terrace.x, terrace.y, terrace.width, terrace.depth], [6, 12, 5, 4])
    }

    func testStoreAndReadConcepts() throws {
        let (project, _, _) = try makeProject()
        XCTAssertNil(GardenPlanning.stored(for: project))
        let response = GardenResponse(concepts: [concept()], dropped: [],
                                      usage: PlanUsage(inputTokens: 1, outputTokens: 2, provider: "p", model: "m"))
        GardenPlanning.store(response, in: project)
        XCTAssertEqual(GardenPlanning.stored(for: project), response)
    }

    func testDecodesServerAnswer() throws {
        let json = """
        {"concepts":[{"title":"T","idea":"I","result":{"placed":[{"kind":"terrace","name":"Terrasse","rect":{"xMm":0,"yMm":0,"widthMm":4000,"depthMm":3000}}],
        "unplaced":["Pool"],"notes":["N"],"metrics":{"sealedM2":176.0,"sealedShare":0.37,"greenM2":299.0,"maxSealedShare":0.6,"sealedOk":true}},
        "hedges":["bottom"],"plants":[{"id":"weissdorn","name":"Weißdorn","botanical":"Crataegus monogyna","type":"Hecke","location":"Sonne","heightM":"2–4","care":"gering","native":true,"note":""}],
        "tips":["Tipp"]}],"dropped":[],"usage":{"inputTokens":1,"outputTokens":2,"provider":"claude-cli","model":"m"}}
        """
        let response = try JSONDecoder().decode(GardenResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.concepts.first?.plants.first?.name, "Weißdorn")
        XCTAssertEqual(response.concepts.first?.result.unplaced, ["Pool"])
    }

    func testRequestBodyAndTimeout() throws {
        let (project, variant, _) = try makeProject()
        let client = AIServerClient(config: AIServerConfig(info: ["HausPlanerServerURL": "https://x.test", "HausPlanerAppToken": "t"])!)
        let request = try client.makeGardenRequest(
            site: GardenPlanning.site(for: project, variant: variant), wishes: ["Pool"], style: "Natürlich", notes: "",
            provider: .standard)
        XCTAssertEqual(request.url?.path, "/v1/site/concepts")
        XCTAssertEqual(request.timeoutInterval, 180)
        let body = try XCTUnwrap(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(body["wishes"] as? [String], ["Pool"])
        XCTAssertEqual(body["count"] as? Int, 3)
        XCTAssertNil(body["provider"])
    }

    func testModelStoresConceptsAndReportsErrors() async throws {
        let (project, variant, _) = try makeProject()
        project.gardenWishes = [.pool, .secondTerrace]
        let model = GardenModel()
        let response = GardenResponse(concepts: [concept()], dropped: [],
                                      usage: PlanUsage(inputTokens: 1, outputTokens: 2, provider: "p", model: "m"))
        var sentWishes: [String] = []
        await model.generate(project: project, variant: variant) { _, wishes, _, _ in
            sentWishes = wishes
            return response
        }
        XCTAssertEqual(sentWishes, ["2 Terrassen", "Pool"])
        XCTAssertEqual(model.state, .idle)
        XCTAssertEqual(GardenPlanning.stored(for: project), response)

        await model.generate(project: project, variant: variant) { _, _, _, _ in throw AIServerError.timeout }
        if case .failed = model.state {} else { XCTFail() }
        XCTAssertEqual(GardenPlanning.stored(for: project), response)
    }
}

@MainActor
final class ParkingTests: XCTestCase {
    private func makeProject() throws -> (Project, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        let context = ModelContext(container)
        let project = Project(name: "P")
        context.insert(project)
        return (project, context)
    }

    func testProgramHasNoGarageByDefault() throws {
        let (project, _) = try makeProject()
        let program = PlanMapping.program(for: project)
        XCTAssertFalse(program.rooms.contains { $0.type == "garage" })
        XCTAssertNil(program.garageSide)
    }

    func testProgramAddsGarageTowardsTheStreet() throws {
        let (project, _) = try makeProject()
        project.streetSide = .left
        project.parking = .garage
        let program = PlanMapping.program(for: project)
        let garage = try XCTUnwrap(program.rooms.first { $0.type == "garage" })
        XCTAssertEqual(garage.name, "Garage")
        XCTAssertEqual(garage.storey, 0)
        XCTAssertEqual(garage.targetAreaM2, 21)
        XCTAssertEqual(garage.minWidthMm, 3500)
        XCTAssertEqual(program.garageSide, "left")
        project.parking = .carport
        XCTAssertEqual(PlanMapping.program(for: project).rooms.first { $0.type == "garage" }?.targetAreaM2, 18)
    }

    func testGarageIsCheaperThanLivingSpace() throws {
        let (project, _) = try makeProject()
        project.parking = .carport
        let program = PlanMapping.program(for: project)
        let living = PlanPlacedRoom(id: "w", xMm: 0, yMm: 0, widthMm: 5000, depthMm: 4000, storey: 0)
        let garage = PlanPlacedRoom(id: program.rooms.first { $0.type == "garage" }!.id, xMm: 5000, yMm: 0, widthMm: 3000, depthMm: 6000, storey: 0)
        let withGarage = project.estimate(layout: PlanLayout(rooms: [living, garage]), program: program, exteriorCorners: 4)
        let onlyLiving = project.estimate(layout: PlanLayout(rooms: [living]), program: program, exteriorCorners: 4)
        let extra = withGarage.total - onlyLiving.total
        XCTAssertEqual(extra, 18 * OutdoorKind.carport.placeholderCostPerSquareMeter, accuracy: 0.01)
        XCTAssertLessThan(extra, 18 * project.effectiveHouseCost)
    }

    func testGardenWishesNoLongerOfferCarportOrGarage() {
        XCTAssertFalse(GardenWish.allCases.map(\.label).contains("Carport"))
        XCTAssertFalse(GardenWish.allCases.map(\.label).contains("Garage"))
    }
}
