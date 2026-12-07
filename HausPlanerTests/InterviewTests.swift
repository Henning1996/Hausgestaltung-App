import SwiftData
import XCTest
@testable import HausPlaner

@MainActor
final class InterviewTests: XCTestCase {
    private func makeProject() throws -> (Project, ModelContext) {
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let project = Project(name: "Test")
        context.insert(project)
        return (project, context)
    }

    private func names(_ choices: [String: [String]], storeys: Int = 2) -> [String] {
        Interview.rooms(choices: choices, storeys: storeys).map(\.name)
    }

    func testWishListTurnsAnswersIntoCheckableRequirements() throws {
        let (project, _) = try makeProject()
        project.setInterviewChoice("kochen", ["offen"])
        project.setInterviewChoice("alter", ["ja"])
        project.setInterviewChoice("blick", ["kueche", "wohnen"])
        project.setInterviewChoice("abends", ["abends"])
        project.setInterviewChoice("flaechen", [GardenWish.terrace.rawValue, GardenWish.pool.rawValue])
        project.parking = .carport
        let wishes = Interview.wishList(project: project)
        let byID = Dictionary(uniqueKeysWithValues: wishes.map { ($0.id, $0) })
        XCTAssertEqual(byID["kochen"]?.kind, "adjacent")
        XCTAssertEqual(byID["kochen"]?.rooms, ["kitchen"])
        XCTAssertEqual(byID["kochen"]?.must, true)
        XCTAssertEqual(byID["alter"]?.rooms, ["bedroom", "bath"])
        XCTAssertEqual(byID["blick-kueche"]?.must, false)
        XCTAssertNotNil(byID["blick-wohnen"])
        XCTAssertNil(byID["blick-essen"])
        XCTAssertEqual(byID["garage-einfahrt"]?.label, "Carport am Hausrand vor der Einfahrt")
        XCTAssertEqual(byID["garage-haus"]?.label, "Vom Carport direkt in Diele oder Hauswirtschaft")
        XCTAssertEqual(byID["terrasse-sonne"]?.label, "Terrasse zur Abendsonne")
        XCTAssertNotNil(byID["pool-sonne"])
        XCTAssertNotNil(byID["pool-sicht"])
        XCTAssertLessThanOrEqual(wishes.map(\.label.count).max() ?? 0, 120)
    }

    func testMustCanBeSwitchedPerWish() throws {
        let (project, _) = try makeProject()
        project.setInterviewChoice("blick", ["kueche"])
        project.proposalsOutdated = false
        Interview.setMust(true, wishID: "blick-kueche", project: project)
        XCTAssertEqual(Interview.wishList(project: project).first { $0.id == "blick-kueche" }?.must, true)
        XCTAssertTrue(project.proposalsOutdated)
        Interview.setMust(false, wishID: "kochen", project: project)
        XCTAssertEqual(Interview.wishList(project: project).first { $0.id == "kochen" }?.must, false)
    }

    func testWishSummaryCountsOnlyJudgedWishes() {
        func result(_ id: String, _ met: Bool?) -> PlanWishResult {
            PlanWishResult(id: id, label: id, must: false, met: met, reason: "", rule: false)
        }
        let counts = WishSummary.counts([result("a", true), result("b", false), result("c", nil), result("d", true)])
        XCTAssertEqual(counts.met, 2)
        XCTAssertEqual(counts.total, 3)
    }

    func testFreePlacementIsOffByDefaultAndSentToTheServer() throws {
        let (project, _) = try makeProject()
        project.plotWidth = 19
        project.plotDepth = 25
        XCTAssertEqual(GardenPlanning.brief(for: project)?.freePlacement, false)
        project.houseFreePlacement = true
        XCTAssertEqual(GardenPlanning.brief(for: project)?.freePlacement, true)
    }

    func testOverviewLineCountsAnsweredChapters() throws {
        let (project, context) = try makeProject()
        let total = InterviewChapter.allCases.count
        project.plotWidth = 0
        let before = InterviewChapter.allCases.filter { Interview.isAnswered($0, project: project) }.count
        XCTAssertEqual(Interview.overviewLine(project: project),
                       before == 0 ? "Noch nichts beantwortet" : "\(before) von \(total) Kapiteln beantwortet")
        project.plotWidth = 20
        project.plotDepth = 30
        for question in Interview.questions { project.setInterviewChoice(question.id, [question.options[0].id]) }
        let room = ProgramRoom(roomID: "wohnen", name: "Wohnen", type: .other, targetArea: 30)
        context.insert(room)
        room.project = project
        XCTAssertEqual(Interview.overviewLine(project: project), "\(total) Kapitel · alles vollständig")
    }

    func testEveryQuestionIsCalmAndComplete() {
        XCTAssertEqual(Set(Interview.questions.map(\.id)).count, Interview.questions.count)
        for question in Interview.questions {
            XCTAssertLessThanOrEqual(question.options.count, 6, question.id)
            XCTAssertGreaterThanOrEqual(question.options.count, 2, question.id)
            XCTAssertFalse(question.why.isEmpty, question.id)
            XCTAssertNotEqual(question.chapter, .plot)
            XCTAssertNotEqual(question.chapter, .summary)
        }
    }

    func testFamilyWithTwoChildrenAndHomeOffice() {
        let rooms = Interview.rooms(choices: ["kinder": ["2"], "homeoffice": ["regelmaessig"], "wohnen": ["getrennt"]], storeys: 2)
        XCTAssertEqual(rooms.filter { $0.type == .child }.map(\.area), [12, 12])
        XCTAssertEqual(rooms.first { $0.name == "Arbeiten" }?.area, 9)
        XCTAssertEqual(rooms.first { $0.name == "Arbeiten" }?.storey, 0)
        XCTAssertTrue(rooms.contains { $0.name == "Essen" })
        XCTAssertFalse(rooms.contains { $0.name == "Wohnen/Essen" })
        XCTAssertEqual(rooms.first { $0.name == "Schlafen" }?.storey, 1)
    }

    func testNoOfficeAndNoGuestRoomUnlessNeeded() {
        let rooms = names(["homeoffice": ["abundzu"], "gaeste": ["manchmal"], "kinder": ["0"]])
        XCTAssertFalse(rooms.contains("Arbeiten"))
        XCTAssertFalse(rooms.contains("Gästezimmer"))
        XCTAssertFalse(rooms.contains { $0.hasPrefix("Kind") })
        XCTAssertTrue(names(["gaeste": ["oft"]]).contains("Gästezimmer"))
    }

    func testLivingOnOneLevelLaterPutsBedroomAndShowerDownstairs() {
        let rooms = Interview.rooms(choices: ["alter": ["ja"], "kinder": ["1"]], storeys: 2)
        XCTAssertEqual(rooms.first { $0.name == "Schlafen" }?.storey, 0)
        XCTAssertEqual(rooms.first { $0.name == "Duschbad" }?.storey, 0)
        XCTAssertEqual(rooms.first { $0.name == "Kind" }?.storey, 1)
    }

    func testOneStoreyKeepsEverythingDownstairs() {
        XCTAssertTrue(Interview.rooms(choices: ["kinder": ["3"], "hobby": ["sport"]], storeys: 1).allSatisfy { $0.storey == 0 })
    }

    func testAllCombinationsAreBuildableAndUniquelyNamed() {
        for children in 0...4 {
            for living in ["offen", "getrennt"] {
                for office in ["nie", "zwei"] {
                    for storeys in [1, 2] {
                        let rooms = Interview.rooms(choices: ["kinder": ["\(children)"], "wohnen": [living], "homeoffice": [office],
                                                              "gaeste": ["oft"], "alter": ["ja"], "hobby": ["musik", "stauraum"]],
                                                    storeys: storeys)
                        XCTAssertEqual(Set(rooms.map(\.name)).count, rooms.count)
                        for room in rooms {
                            XCTAssertTrue(SiteRules.roomSizeFits(area: room.area, tolerancePercent: room.type == .wc ? 20 : 10, minWidth: room.minWidth),
                                          "\(room.name) \(room.area)")
                        }
                        XCTAssertGreaterThan(Interview.livingArea(of: rooms), rooms.reduce(0) { $0 + $1.area })
                    }
                }
            }
        }
    }

    func testFieldBackedAnswersWriteToTheProject() throws {
        let (project, _) = try makeProject()
        project.setInterviewChoice("geschosse", ["2"])
        project.setInterviewChoice("auto", ["garage"])
        project.setInterviewChoice("flaechen", ["pool", "terrace"])
        project.setInterviewChoice("charakter", ["privacy"])
        project.setInterviewChoice("formen", ["l"])
        XCTAssertEqual(project.storeyCount, 2)
        XCTAssertEqual(project.parking, .garage)
        XCTAssertEqual(Set(project.gardenWishes), [.terrace, .pool, .privacy])
        XCTAssertEqual(project.preferredShapes, [.l])
        XCTAssertEqual(project.interviewChoice("flaechen").sorted(), ["pool", "terrace"])
        // Flächen ändern lässt den Charakter in Ruhe.
        project.setInterviewChoice("flaechen", [])
        XCTAssertEqual(project.gardenWishes, [.privacy])
    }

    func testPoolSizeIsOnlyAskedWithPool() throws {
        let (project, _) = try makeProject()
        project.gardenWishes = [.terrace]
        XCTAssertFalse(Interview.screens(of: .outdoor, project: project).contains(.question("pool")))
        project.gardenWishes = [.terrace, .pool]
        XCTAssertTrue(Interview.screens(of: .outdoor, project: project).contains(.question("pool")))
    }

    func testAnswersSurviveAndNotesReachTheBrief() throws {
        let (project, _) = try makeProject()
        project.setInterviewChoice("kinder", ["3"])
        project.setInterviewChoice("abends", ["abends"])
        project.setInterviewNote("kochen", "Kochinsel wäre toll")
        XCTAssertEqual(project.interviewChoice("kinder"), ["3"])
        let brief = IdeaStore.briefText(for: project)
        XCTAssertTrue(brief.contains("3 Kinderzimmer"))
        XCTAssertTrue(brief.contains("Westen"))
        XCTAssertTrue(brief.contains("Kochinsel wäre toll"))
    }

    func testApplyRoomsReplacesProgramAndSizesTheHouse() throws {
        let (project, context) = try makeProject()
        project.storeyCount = 2
        project.setInterviewChoice("kinder", ["2"])
        project.setInterviewChoice("kochen", ["offen"])
        XCTAssertFalse(Interview.programMatches(project))
        Interview.applyRooms(to: project, context: context)
        XCTAssertTrue(Interview.programMatches(project))
        let rooms = project.programRooms ?? []
        XCTAssertEqual(Set(rooms.map(\.roomID)).count, rooms.count)
        XCTAssertEqual(project.programRelations?.first?.typeRaw, "open_connection")
        XCTAssertEqual(project.programRelations?.first?.isRequired, false)
        XCTAssertEqual(project.targetLivingArea, Interview.livingArea(of: Interview.rooms(choices: project.interviewChoices, storeys: 2)))
        XCTAssertGreaterThanOrEqual(project.envelopeWidth * project.envelopeDepth, project.groundFloorRoomArea)
        XCTAssertTrue(PlanMapping.programProblems(for: project).isEmpty, PlanMapping.programProblems(for: project).joined())
    }

    func testExistingProjectIsPrefilledOnce() throws {
        let (project, context) = try makeProject()
        for (index, (name, type)) in [("Wohnen", RoomType.living), ("Essen", .dining), ("Kind 1", .child), ("Kind 2", .child), ("Arbeiten", .office)].enumerated() {
            let room = ProgramRoom(roomID: "r\(index)", name: name, type: type)
            context.insert(room)
            project.programRooms?.append(room)
        }
        project.prepareInterview()
        XCTAssertEqual(project.interviewChoice("kinder"), ["2"])
        XCTAssertEqual(project.interviewChoice("wohnen"), ["getrennt"])
        XCTAssertEqual(project.interviewChoice("homeoffice"), ["regelmaessig"])
        project.setInterviewChoice("kinder", ["1"])
        project.prepareInterview()
        XCTAssertEqual(project.interviewChoice("kinder"), ["1"])
    }

    func testChangingAnswersMarksProposalsOutdatedOnlyWhenThereAreSome() throws {
        let (project, _) = try makeProject()
        project.setInterviewChoice("kinder", ["1"])
        XCTAssertFalse(project.proposalsOutdated)
    }

    func testConsequencesNameTheRooms() throws {
        let (project, _) = try makeProject()
        project.storeyCount = 2
        project.setInterviewChoice("kinder", ["2"])
        project.setInterviewChoice("homeoffice", ["regelmaessig"])
        XCTAssertTrue(Interview.consequences(of: .people, project: project).contains("2 Kinderzimmer mit je 12 m²"))
        XCTAssertTrue(Interview.consequences(of: .daily, project: project).contains { $0.hasPrefix("Arbeitszimmer mit 9 m²") })
        XCTAssertEqual(Interview.summaryLine(of: .people, project: project), "Noch offen")
    }

    // MARK: Rat des Architekten

    func testAcceptedSuggestionsChangeTheRoomList() throws {
        let (project, context) = try makeProject()
        project.storeyCount = 2
        project.setInterviewChoice("homeoffice", ["regelmaessig"])
        Interview.applyRooms(to: project, context: context)
        Interview.accept(.init(title: "Speisekammer", reason: "r", action: "add_room", roomName: "Speisekammer", roomType: "storage", areaM2: 3, storey: 0), project: project)
        Interview.accept(.init(title: "Büro", reason: "r", action: "resize_room", roomName: "Arbeiten", areaM2: 11), project: project)
        Interview.accept(.init(title: "Büro", reason: "r", action: "resize_room", roomName: "Arbeiten", areaM2: 12), project: project)
        Interview.accept(.init(title: "WC", reason: "r", action: "remove_room", roomName: "WC"), project: project)
        Interview.accept(.init(title: "Blick", reason: "r", action: "wish", wish: "Küche mit Blick in den Garten."), project: project)
        let rooms = Interview.rooms(for: project)
        XCTAssertEqual(rooms.first { $0.name == "Speisekammer" }?.type, .storage)
        XCTAssertEqual(rooms.first { $0.name == "Arbeiten" }?.area, 12)
        XCTAssertFalse(rooms.contains { $0.name == "WC" })
        XCTAssertEqual(project.interviewAnswers.adjustments.filter { $0.kind == .resize }.count, 1)
        XCTAssertTrue(IdeaStore.briefText(for: project).contains("Küche mit Blick in den Garten."))
        // Die Raumliste folgt erst beim Übernehmen ins Programm.
        XCTAssertFalse(Interview.programMatches(project))
        Interview.applyRooms(to: project, context: context)
        XCTAssertTrue(Interview.programMatches(project))
        XCTAssertTrue(PlanMapping.programProblems(for: project).isEmpty)
    }

    func testAdjustmentsForMissingRoomsAreIgnored() {
        let rooms = Interview.rooms(choices: [:], storeys: 1, adjustments: [
            .init(kind: .resize, name: "Gibt es nicht", area: 10),
            .init(kind: .remove, name: "Gibt es nicht"),
            .init(kind: .add, name: "Küche", area: 20),
            .init(kind: .add, name: "Hobby", area: 10, storey: 1),
        ])
        XCTAssertEqual(rooms.filter { $0.name == "Küche" }.count, 1)
        XCTAssertEqual(rooms.first { $0.name == "Hobby" }?.storey, 0)
    }

    func testAdviceRequestCarriesAnswersAsPlainText() throws {
        let (project, _) = try makeProject()
        project.setInterviewChoice("homeoffice", ["regelmaessig"])
        project.setInterviewNote("homeoffice", "viele Videocalls")
        let body = Interview.adviceRequest(chapter: .daily, project: project)
        XCTAssertEqual(body.chapter, "Euer Alltag")
        XCTAssertEqual(body.answers.first, .init(question: "Arbeitet jemand von zu Hause?", answers: ["Regelmäßig"], note: "viele Videocalls"))
        XCTAssertTrue(body.rooms.contains { $0.name == "Arbeiten" && $0.areaM2 == 9 })
        XCTAssertTrue(body.site.contains("Straße"))
        let json = String(decoding: try JSONEncoder().encode(body), as: UTF8.self)
        XCTAssertTrue(json.contains("\"areaM2\""))
    }

    func testAdviceResponseDecodesServerJSON() throws {
        let json = #"{"text":"Rat.","suggestions":[{"title":"Speisekammer","reason":"Vorräte.","action":"add_room","roomName":"Speisekammer","roomType":"storage","areaM2":3.0,"storey":0},{"title":"Blick","reason":"r","action":"wish","wish":"Küche zum Garten."}],"usage":{"inputTokens":1,"outputTokens":2,"provider":"x","model":"y"}}"#
        let response = try JSONDecoder().decode(AdviceResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.suggestions.map(\.action), ["add_room", "wish"])
        XCTAssertEqual(response.suggestions[0].areaM2, 3)
    }

    func testOldAnswersWithoutNewFieldsStillLoad() throws {
        let (project, _) = try makeProject()
        project.interviewData = Data(#"{"choices":{"kinder":["3"]},"notes":{}}"#.utf8)
        XCTAssertEqual(project.interviewChoice("kinder"), ["3"])
        XCTAssertEqual(project.interviewAnswers.adjustments, [])
    }
}
