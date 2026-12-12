import SwiftData
import XCTest
@testable import HausPlaner

@MainActor
final class RequirementsTests: XCTestCase {
    private func makeProject() throws -> (Project, ModelContext) {
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let project = Project(name: "Test")
        context.insert(project)
        return (project, context)
    }

    func testCountsBecomeRooms() {
        var req = HouseRequirements()
        req.bedrooms = 3
        req.bathrooms = 2
        req.utilityRooms = 1
        req.features = [MustFeature.guestWC.rawValue, MustFeature.homeOffice.rawValue]
        let rooms = req.rooms(storeys: 2, livingArea: 140)
        let names = rooms.map(\.name)
        XCTAssertEqual(rooms.filter { $0.type == .bedroom || $0.type == .child }.count, 3)
        XCTAssertEqual(rooms.filter { $0.type == .bath }.count, 2)
        XCTAssertTrue(names.contains("WC"))
        XCTAssertTrue(names.contains("Arbeiten"))
        XCTAssertTrue(names.contains("Hauswirtschaft"))
        XCTAssertFalse(names.contains("Technik"), "Technik liegt im Hauswirtschaftsraum")
        XCTAssertEqual(Set(names).count, names.count, "Namen sind eindeutig")
        XCTAssertEqual(rooms.first { $0.name == "Schlafen" }?.storey, 1)
    }

    func testRoomsFollowTheLivingArea() {
        let req = HouseRequirements()
        let small = req.rooms(storeys: 2, livingArea: 110).reduce(0) { $0 + $1.area }
        let large = req.rooms(storeys: 2, livingArea: 180).reduce(0) { $0 + $1.area }
        XCTAssertGreaterThan(large, small)
        XCTAssertEqual(large, 180 * 0.92, accuracy: 6)
    }

    func testSeparateTechnicalRoomAndNoUtility() {
        var req = HouseRequirements()
        req.technicalWithUtility = false
        XCTAssertTrue(req.rooms(storeys: 1, livingArea: 140).contains { $0.type == .technical })
        req.technicalWithUtility = true
        req.utilityRooms = 0
        XCTAssertTrue(req.rooms(storeys: 1, livingArea: 140).contains { $0.type == .technical }, "Ohne Hauswirtschaft braucht die Technik einen Raum")
    }

    func testStepFreePutsBedroomAndShowerDownstairs() {
        var req = HouseRequirements()
        req.bathrooms = 2
        req.features = [MustFeature.stepFree.rawValue]
        let rooms = req.rooms(storeys: 2, livingArea: 150)
        XCTAssertEqual(rooms.first { $0.name == "Schlafen" }?.storey, 0)
        XCTAssertEqual(rooms.first { $0.name == "Duschbad" }?.storey, 0)
        XCTAssertEqual(rooms.first { $0.name == "Bad" }?.storey, 1)
    }

    func testAllCombinationsAreUniquelyNamed() {
        for bedrooms in HouseRequirements.bedroomRange {
            for baths in HouseRequirements.bathroomRange {
                for utilities in HouseRequirements.utilityRange {
                    for stepFree in [false, true] {
                        var req = HouseRequirements()
                        req.bedrooms = bedrooms
                        req.bathrooms = baths
                        req.utilityRooms = utilities
                        req.features = stepFree ? [MustFeature.stepFree.rawValue] : []
                        for storeys in [1, 2] {
                            let rooms = req.rooms(storeys: storeys, livingArea: 140)
                            XCTAssertEqual(Set(rooms.map(\.name)).count, rooms.count)
                            XCTAssertEqual(rooms.filter { $0.type == .bath }.count, baths)
                            XCTAssertTrue(rooms.allSatisfy { $0.area > 0 && $0.storey < storeys })
                        }
                    }
                }
            }
        }
    }

    func testGarageAndTerraceLiveOnTheProject() throws {
        let (project, _) = try makeProject()
        project.setFeature(.garage, true)
        XCTAssertEqual(project.parking, .garage)
        XCTAssertTrue(project.has(.garage))
        project.setFeature(.terrace, false)
        XCTAssertFalse(project.gardenWishes.contains(.terrace))
        project.setFeature(.cellar, true)
        XCTAssertTrue(project.requirements?.has(.cellar) == true)
        XCTAssertTrue(Interview.briefLines(project: project).contains("Muss: Keller."))
    }

    func testApplyRoomsUsesRequirementsAndKeepsOwnConnections() throws {
        let (project, context) = try makeProject()
        project.storeyCount = 2
        project.targetLivingArea = 150
        var req = HouseRequirements()
        req.bedrooms = 2
        project.requirements = req
        Interview.applyRooms(to: project, context: context)
        XCTAssertEqual(project.targetLivingArea, 150, "Die Wohnfläche bleibt, wie sie eingegeben wurde")
        let id = { (name: String) in project.programRooms!.first { $0.name == name }!.roomID }
        let own = ProgramRelation(fromID: id("Schlafen"), toID: id("Bad"), type: "adjacent")
        context.insert(own)
        project.programRelations?.append(own)

        req.bedrooms = 3
        project.requirements = req
        Interview.applyRooms(to: project, context: context)
        XCTAssertTrue(project.programRooms!.contains { $0.name == "Zimmer 3" })
        let links = (project.programRelations ?? []).map { link in
            Set([link.fromID, link.toID].compactMap { lid in project.programRooms!.first { $0.roomID == lid }?.name })
        }
        XCTAssertTrue(links.contains(["Schlafen", "Bad"]))
        XCTAssertEqual(links.filter { $0 == ["Küche", "Wohnen/Essen"] }.count, 1)
        XCTAssertTrue(Interview.programMatches(project))
    }

    func testInferredFromExistingRoomList() throws {
        let (project, context) = try makeProject()
        project.storeyCount = 2
        Interview.applyRooms(to: project, context: context) // altes Interview mit Standardantworten
        let inferred = Requirements.inferred(from: project)
        XCTAssertEqual(inferred.bedrooms, 3)
        XCTAssertTrue(inferred.has(.guestWC))
    }

    func testOldAnswersWithoutRequirementsStillLoad() throws {
        let json = #"{"choices":{"kinder":["1"]},"notes":{}}"#
        let answers = try JSONDecoder().decode(InterviewAnswers.self, from: Data(json.utf8))
        XCTAssertNil(answers.requirements)
        XCTAssertEqual(answers.catalogWishes, [])
    }

    // MARK: Wunschkatalog

    func testCatalogHasSevenAreasWithUniqueIDs() {
        XCTAssertEqual(WishCatalog.categories.count, 7)
        let ids = WishCatalog.categories.flatMap(\.wishes).map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(WishCatalog.wish("kueche-1")?.label, "Große Kücheninsel")
        XCTAssertEqual(WishCatalog.categories.map(\.wishes.count), [11, 11, 10, 9, 12, 12, 12])
    }

    func testChosenWishesReachTheBrief() throws {
        let (project, _) = try makeProject()
        project.requirements = HouseRequirements()
        project.toggleCatalogWish("wohnen-8")
        project.toggleCatalogWish("wohnen-2")
        project.toggleCatalogWish("technik-12")
        project.ownWishes = ["Hundedusche im Eingang"]
        XCTAssertEqual(project.wishCount, 4)
        let lines = Interview.briefLines(project: project)
        XCTAssertTrue(lines.contains("Wünsche (Wohnen und Architektur): Bodentiefe Fenster, Kamin."))
        XCTAssertTrue(lines.contains("Wünsche (Technik und Smart Home): Wallbox für Elektroautos."))
        XCTAssertTrue(lines.contains("Wunsch: Hundedusche im Eingang"))
        project.toggleCatalogWish("wohnen-8")
        XCTAssertEqual(project.catalogWishIDs, ["wohnen-2", "technik-12"])
    }

    func testPreviewShowsChoiceOrExamples() {
        let living = WishCatalog.categories[0]
        XCTAssertEqual(WishCatalog.preview(of: living, selected: ["wohnen-8", "wohnen-1"]), "Offener Wohnbereich mit Küche und Esszimmer, Kamin")
        XCTAssertTrue(WishCatalog.preview(of: living, selected: []).hasPrefix("z. B. Offener Wohnbereich"))
    }
}
