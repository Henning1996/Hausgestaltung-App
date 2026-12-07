import XCTest
import SwiftData
@testable import HausPlaner

@MainActor
final class IdeaTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        return ModelContext(container)
    }

    private let envelope = PlanRect(xMm: 1000, yMm: 2000, widthMm: 12000, depthMm: 10000)

    private func layout(_ x: Int) -> PlanLayout {
        PlanLayout(rooms: [PlanPlacedRoom(id: "wohnen", xMm: x, yMm: 0, widthMm: 5000, depthMm: 4000, storey: 0)])
    }

    private func candidate(_ x: Int) -> PlanCandidate {
        PlanCandidate(
            layout: layout(x),
            report: PlanReport(valid: true, results: [], metrics: PlanMetrics(totalRoomAreaM2: 20, envelopeAreaM2: 120, areaDeviationM2: 0)))
    }

    private func concept(_ title: String) -> PlanConcept {
        PlanConcept(title: title, idea: "Idee", envelopeWidthMm: 12000, envelopeDepthMm: 10000, cutouts: [], facade: [], relationships: [])
    }

    private func result(_ title: String, candidate: PlanCandidate? = nil) -> PlanConceptResult {
        PlanConceptResult(
            concept: concept(title), status: candidate == nil ? .infeasible : .ok, candidate: candidate,
            message: "", envelope: envelope, cutouts: [])
    }

    private func usage() -> PlanUsage { PlanUsage(inputTokens: 100, outputTokens: 50, provider: "fake", model: "m") }

    private func conceptsResponse(_ titles: [String]) -> PlanConceptsResponse {
        PlanConceptsResponse(results: titles.map { result($0, candidate: candidate(0)) }, dropped: [], usage: usage())
    }

    private func refineResponse(candidates: [PlanCandidate]) -> PlanRefineResponse {
        PlanRefineResponse(
            concept: concept("Neu"), explanation: "x", envelope: envelope, cutouts: [],
            status: candidates.isEmpty ? .infeasible : .ok, candidates: candidates, message: "", notes: [], usage: nil)
    }

    // MARK: Dekodierung

    func testDecodesConceptsResponseWithNullCandidate() throws {
        let json = """
        {"results":[
          {"concept":{"title":"Idee 1","idea":"Eine Idee.","envelopeWidthMm":12000,"envelopeDepthMm":10000,
            "cutouts":[{"xMm":0,"yMm":0,"widthMm":3000,"depthMm":3000}],
            "facade":[{"roomId":"wohnen","side":"S","priority":"preferred"}],
            "relationships":[{"from":"kueche","to":"essen","type":"adjacent","priority":"preferred"}]},
           "status":"OK",
           "candidate":{"layout":{"rooms":[{"id":"wohnen","xMm":0,"yMm":0,"widthMm":5000,"depthMm":4000,"storey":0}]},
             "report":{"valid":true,"results":[],"metrics":{"totalRoomAreaM2":20.0,"envelopeAreaM2":120.0,"areaDeviationM2":0.0}}},
           "message":"","envelope":{"xMm":0,"yMm":0,"widthMm":12000,"depthMm":10000},
           "cutouts":[{"xMm":0,"yMm":0,"widthMm":3000,"depthMm":3000}]},
          {"concept":{"title":"Idee 2","idea":"Zwei.","envelopeWidthMm":9000,"envelopeDepthMm":8000,"cutouts":[],"facade":[],"relationships":[]},
           "status":"INFEASIBLE","candidate":null,"message":"Passt nicht.",
           "envelope":{"xMm":0,"yMm":0,"widthMm":9000,"depthMm":8000},"cutouts":[]}],
         "dropped":["Idee 3"],
         "usage":{"inputTokens":100,"outputTokens":50,"provider":"fake","model":"fake-model"}}
        """
        let response = try JSONDecoder().decode(PlanConceptsResponse.self, from: Data(json.utf8))
        XCTAssertEqual(response.results.count, 2)
        XCTAssertEqual(response.results[0].status, .ok)
        XCTAssertNotNil(response.results[0].candidate)
        XCTAssertEqual(response.results[0].concept.facade.first?.side, "S")
        XCTAssertEqual(response.results[0].concept.cutouts.first?.widthMm, 3000)
        XCTAssertNil(response.results[1].candidate)
        XCTAssertEqual(response.results[1].status, .infeasible)
        XCTAssertEqual(response.dropped, ["Idee 3"])
        XCTAssertEqual(response.usage.outputTokens, 50)
    }

    func testDecodesRefineResponseWithNullUsage() throws {
        let json = """
        {"concept":{"title":"Kompakt","idea":"Rechteck.","envelopeWidthMm":12000,"envelopeDepthMm":10000,"cutouts":[],"facade":[],"relationships":[]},
         "explanation":"","envelope":{"xMm":0,"yMm":0,"widthMm":12000,"depthMm":10000},"cutouts":[],
         "status":"TIMEOUT","candidates":[],"message":"Zu langsam.","notes":["Hinweis"],"usage":null}
        """
        let response = try JSONDecoder().decode(PlanRefineResponse.self, from: Data(json.utf8))
        XCTAssertNil(response.usage)
        XCTAssertEqual(response.status, .timeout)
        XCTAssertEqual(response.notes, ["Hinweis"])
        XCTAssertTrue(response.candidates.isEmpty)
    }

    func testClientRequests() throws {
        let client = AIServerClient(config: AIServerConfig(info: ["HausPlanerServerURL": "https://x.test", "HausPlanerAppToken": "t"])!)
        let program = PlanProgram(
            plot: PlanPlot(widthMm: 20000, depthMm: 30000, northDegrees: 0), envelope: envelope, rooms: [], relationships: [])
        let c = try client.makeConceptsRequest(program: program, count: 4, wishes: "w", brief: "b", provider: .standard)
        XCTAssertEqual(c.timeoutInterval, 190)
        // Lange Anfragen gehen als Hintergrund-Aufgabe an den Server.
        let job = try client.makeJobRequest(wrapping: c)
        XCTAssertEqual(job.url?.path, "/v1/jobs")
        XCTAssertEqual(job.value(forHTTPHeaderField: "Authorization"), "Bearer t")
        let wrapped = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(job.httpBody)) as? [String: Any])
        XCTAssertEqual(wrapped["path"] as? String, "/v1/plan/concepts")
        XCTAssertEqual((wrapped["body"] as? [String: Any])?["wishes"] as? String, "w")
        let poll = client.makeJobPollRequest(id: "abc")
        XCTAssertEqual(poll.url?.path, "/v1/jobs/abc")
        XCTAssertEqual(poll.httpMethod, "GET")
        XCTAssertEqual(c.url?.path, "/v1/plan/concepts")
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(c.httpBody)) as? [String: Any])
        XCTAssertNil(body["provider"])
        XCTAssertEqual(body["count"] as? Int, 4)
        let r = try client.makeRefineRequest(
            program: program, concept: concept("A"), envelope: envelope, layout: layout(0),
            pinned: ["wohnen"], wish: "", brief: "", provider: .openai)
        XCTAssertEqual(r.timeoutInterval, 95)
        XCTAssertEqual(r.url?.path, "/v1/plan/refine")
        let rb = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(r.httpBody)) as? [String: Any])
        XCTAssertEqual(rb["provider"] as? String, "openai")
        XCTAssertEqual(rb["pinned"] as? [String], ["wohnen"])
    }

    func testConceptsCountIsClampedToThreeToFive() throws {
        let client = AIServerClient(config: AIServerConfig(info: ["HausPlanerServerURL": "https://x.test", "HausPlanerAppToken": "t"])!)
        let program = PlanProgram(
            plot: PlanPlot(widthMm: 20000, depthMm: 30000, northDegrees: 0), envelope: envelope, rooms: [], relationships: [])
        for (given, sent) in [(1, 3), (3, 3), (4, 4), (5, 5), (9, 5)] {
            let request = try client.makeConceptsRequest(program: program, count: given, wishes: "", brief: "", provider: .standard)
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["count"] as? Int, sent, "count \(given)")
        }
    }

    func testConceptsRequestEncodesSketchOnlyWhenPresent() throws {
        let client = AIServerClient(config: AIServerConfig(info: ["HausPlanerServerURL": "https://x.test", "HausPlanerAppToken": "t"])!)
        let program = PlanProgram(
            plot: PlanPlot(widthMm: 20000, depthMm: 30000, northDegrees: 0), envelope: envelope, rooms: [], relationships: [])
        let without = try client.makeConceptsRequest(program: program, count: 4, wishes: "", brief: "", provider: .standard)
        let plain = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(without.httpBody)) as? [String: Any])
        XCTAssertNil(plain["sketch"])
        let sketch = PlanSketch(rooms: [PlanSketchRoom(id: "diele", xMm: 0, yMm: 0, widthMm: 3000, depthMm: 2500)])
        let with = try client.makeConceptsRequest(program: program, count: 4, wishes: "", brief: "", provider: .standard, sketch: sketch)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(with.httpBody)) as? [String: Any])
        let rooms = try XCTUnwrap((body["sketch"] as? [String: Any])?["rooms"] as? [[String: Any]])
        XCTAssertEqual(rooms.count, 1)
        XCTAssertEqual(rooms[0]["id"] as? String, "diele")
        XCTAssertEqual(rooms[0]["widthMm"] as? Int, 3000)
        XCTAssertEqual(rooms[0]["depthMm"] as? Int, 2500)
    }

    func testUsageDisplayText() {
        XCTAssertEqual(PlanUsage(inputTokens: 1000, outputTokens: 234, provider: "p", model: "m").displayText, "Verbrauch: 1.234 Tokens")
        XCTAssertEqual(PlanUsage(inputTokens: 5, outputTokens: 7, provider: "p", model: "m").displayText, "Verbrauch: 12 Tokens")
    }

    // MARK: IdeaStore

    func testSaveWithNoResultsStoresNothing() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        let saved = IdeaStore.save(PlanConceptsResponse(results: [], dropped: ["x"], usage: usage()), to: project, context: context)
        XCTAssertTrue(saved.isEmpty)
        XCTAssertTrue((project.ideas ?? []).isEmpty)
        XCTAssertTrue(IdeaStore.latestBatch(of: project).isEmpty)
    }

    func testLatestAndEarlierBatches() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        _ = IdeaStore.save(conceptsResponse(["A1", "A2"]), to: project, context: context)
        _ = IdeaStore.save(conceptsResponse(["B1", "B2", "B3"]), to: project, context: context)
        _ = IdeaStore.save(conceptsResponse(["C1"]), to: project, context: context)
        XCTAssertEqual(IdeaStore.latestBatch(of: project).map(\.title), ["C1"])
        let earlier = IdeaStore.earlierBatches(of: project)
        XCTAssertEqual(earlier.map { $0.map(\.title) }, [["B1", "B2", "B3"], ["A1", "A2"]])
    }

    func testSavedRecordRoundTrips() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        let saved = IdeaStore.save(
            PlanConceptsResponse(results: [result("X", candidate: candidate(0)), result("Y")], dropped: [], usage: usage()),
            to: project, context: context)
        XCTAssertEqual(saved.count, 2)
        XCTAssertEqual(saved[0].statusRaw, "OK")
        XCTAssertEqual(saved[1].statusRaw, "INFEASIBLE")
        XCTAssertEqual(saved[0].project, project)
        XCTAssertNotNil(IdeaStore.current(of: saved[0]))
        XCTAssertNil(IdeaStore.current(of: saved[1]))
    }

    func testCurrentFollowsLastStepsChosenCandidate() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        let idea = IdeaStore.save(conceptsResponse(["A"]), to: project, context: context)[0]
        XCTAssertEqual(IdeaStore.current(of: idea)?.layout, layout(0))

        let first = try XCTUnwrap(IdeaStore.addStep(refineResponse(candidates: [candidate(100), candidate(200)]), wish: "w1", pinned: ["wohnen"], to: idea, context: context))
        first.chosenIndex = 1
        XCTAssertEqual(IdeaStore.current(of: idea)?.layout, layout(200))

        let second = try XCTUnwrap(IdeaStore.addStep(refineResponse(candidates: [candidate(300), candidate(400)]), wish: "w2", pinned: [], to: idea, context: context))
        second.chosenIndex = 0
        let current = try XCTUnwrap(IdeaStore.current(of: idea))
        XCTAssertEqual(current.layout, layout(300))
        XCTAssertEqual(current.concept.title, "Neu")
        XCTAssertEqual(current.envelope, envelope)
        XCTAssertEqual(idea.steps?.count, 2)
        XCTAssertEqual(first.pinnedIDs, ["wohnen"])
    }

    func testCurrentSkipsUndecodableLastStepToLatestValidStep() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        let idea = IdeaStore.save(conceptsResponse(["A"]), to: project, context: context)[0]
        let first = try XCTUnwrap(IdeaStore.addStep(refineResponse(candidates: [candidate(100), candidate(200)]), wish: "w1", pinned: [], to: idea, context: context))
        first.chosenIndex = 1
        let broken = try XCTUnwrap(IdeaStore.addStep(refineResponse(candidates: [candidate(300)]), wish: "w2", pinned: [], to: idea, context: context))
        broken.createdAt = first.createdAt.addingTimeInterval(1)
        broken.responseData = Data("kaputt".utf8)
        XCTAssertEqual(IdeaStore.current(of: idea)?.layout, layout(200))
    }

    func testAddStepWithoutCandidatesReturnsNil() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        let idea = IdeaStore.save(conceptsResponse(["A"]), to: project, context: context)[0]
        XCTAssertNil(IdeaStore.addStep(refineResponse(candidates: []), wish: "w", pinned: [], to: idea, context: context))
        XCTAssertTrue((idea.steps ?? []).isEmpty)
    }

    func testBriefTextIsCapped() throws {
        let project = Project(name: "P")
        project.roomProgram = String(repeating: "R", count: 1000)
        project.wishes = String(repeating: "W", count: 1000)
        project.decisions = String(repeating: "D", count: 1000)
        // Übliche Längen kommen vollständig an …
        XCTAssertTrue(IdeaStore.briefText(for: project).hasSuffix(String(repeating: "D", count: 1000)))
        // … erst sehr lange Texte werden gekürzt.
        project.decisions = String(repeating: "D", count: 9000)
        XCTAssertLessThanOrEqual(IdeaStore.briefText(for: project).count, 6000)
        let small = Project(name: "Q")
        small.wishes = "Garten"
        XCTAssertTrue(IdeaStore.briefText(for: small).contains("Garten"))
        // Auch ohne Freitext gehen Straße, Einfahrt und Geschosse an die KI.
        let empty = IdeaStore.briefText(for: Project(name: "Leer"))
        XCTAssertTrue(empty.hasPrefix("Die Straße liegt im Süden"))
        XCTAssertFalse(empty.contains("Wünsche"))
    }

    func testDeletingProjectCascadesToIdeasAndSteps() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        let idea = IdeaStore.save(conceptsResponse(["A", "B"]), to: project, context: context)[0]
        _ = IdeaStore.addStep(refineResponse(candidates: [candidate(1)]), wish: "w", pinned: [], to: idea, context: context)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IdeaRecord>()), 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IdeaStep>()), 1)
        context.delete(project)
        try context.save()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IdeaRecord>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<IdeaStep>()), 0)
    }
}

@MainActor
final class IdeasModelTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        return ModelContext(container)
    }

    private let envelope = PlanRect(xMm: 0, yMm: 0, widthMm: 12000, depthMm: 10000)

    private func usage() -> PlanUsage { PlanUsage(inputTokens: 1000, outputTokens: 234, provider: "fake", model: "m") }

    private func result(_ title: String, feasible: Bool) -> PlanConceptResult {
        let candidate = PlanCandidate(
            layout: PlanLayout(rooms: [PlanPlacedRoom(id: "wohnen", xMm: 0, yMm: 0, widthMm: 5000, depthMm: 4000, storey: 0)]),
            report: PlanReport(valid: true, results: [], metrics: PlanMetrics(totalRoomAreaM2: 20, envelopeAreaM2: 120, areaDeviationM2: 0)))
        return PlanConceptResult(
            concept: PlanConcept(title: title, idea: "Idee", envelopeWidthMm: 12000, envelopeDepthMm: 10000, cutouts: [], facade: [], relationships: []),
            status: feasible ? .ok : .infeasible, candidate: feasible ? candidate : nil,
            message: feasible ? "" : "Passt nicht.", envelope: envelope, cutouts: [])
    }

    private func makeProject(_ context: ModelContext) -> Project {
        let project = Project(name: "P")
        context.insert(project)
        return project
    }

    func testGeneratePassesSketchToClient() async throws {
        let context = try makeContext()
        let project = makeProject(context)
        let diele = ProgramRoom(roomID: "diele", name: "Diele", type: .hallway, targetArea: 9)
        let wohnen = ProgramRoom(roomID: "wohnen", name: "Wohnen", type: .living, targetArea: 20)
        for room in [diele, wohnen] { context.insert(room); project.programRooms?.append(room) }
        project.sketch = Sketch(docks: [SketchDock(roomID: "wohnen", parentID: "diele", side: .right)])
        var received: PlanSketch?
        var areas: [String: Double] = [:]
        let model = IdeasModel()
        await model.generate(project: project, context: context) { program, _, _, sketch in
            received = sketch
            areas = Dictionary(uniqueKeysWithValues: program.rooms.map { ($0.id, $0.targetAreaM2) })
            return PlanConceptsResponse(results: [self.result("A", feasible: true)], dropped: [], usage: self.usage())
        }
        XCTAssertEqual(received?.rooms.map(\.id), ["diele", "wohnen"])
        XCTAssertEqual(areas["wohnen"], 20)
    }

    func testGenerateSendsNoSketchWithoutDocks() async throws {
        let context = try makeContext()
        let project = makeProject(context)
        let diele = ProgramRoom(roomID: "diele", name: "Diele", type: .hallway, targetArea: 9)
        context.insert(diele); project.programRooms?.append(diele)
        var called = false
        var received: PlanSketch?
        let model = IdeasModel()
        await model.generate(project: project, context: context) { _, _, _, sketch in
            called = true; received = sketch
            return PlanConceptsResponse(results: [self.result("A", feasible: true)], dropped: [], usage: self.usage())
        }
        XCTAssertTrue(called)
        XCTAssertNil(received)
    }

    func testGenerateStoresBatchAndShowsUsage() async throws {
        let context = try makeContext()
        let project = makeProject(context)
        let model = IdeasModel()
        await model.generate(project: project, context: context) { _, _, _, _ in
            PlanConceptsResponse(results: [self.result("A", feasible: true), self.result("B", feasible: true)], dropped: [], usage: self.usage())
        }
        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(model.usage?.displayText, "Verbrauch: 1.234 Tokens")
        XCTAssertEqual(IdeaStore.latestBatch(of: project).map(\.title), ["A", "B"])
    }

    func testAllInfeasibleShowsRetry() async throws {
        let context = try makeContext()
        let project = makeProject(context)
        let model = IdeasModel()
        await model.generate(project: project, context: context) { _, _, _, _ in
            PlanConceptsResponse(results: [self.result("A", feasible: false)], dropped: [], usage: self.usage())
        }
        XCTAssertEqual(model.state, .loaded)
        XCTAssertEqual(IdeaStore.latestBatch(of: project).count, 1)
        XCTAssertNil(IdeaStore.current(of: IdeaStore.latestBatch(of: project)[0]))

        let empty = IdeasModel()
        let other = makeProject(context)
        await empty.generate(project: other, context: context) { _, _, _, _ in
            PlanConceptsResponse(results: [], dropped: ["x"], usage: self.usage())
        }
        XCTAssertEqual(empty.state, .empty("Es kamen keine brauchbaren Vorschläge zurück."))
        XCTAssertTrue(IdeaStore.latestBatch(of: other).isEmpty)
    }

    func testNoKeyMessage() async throws {
        let context = try makeContext()
        let project = makeProject(context)
        let model = IdeasModel()
        await model.generate(project: project, context: context) { _, _, _, _ in
            throw AIServerError.server("Auf dem Server ist noch kein KI-API-Schlüssel hinterlegt.")
        }
        XCTAssertEqual(model.state, .failed(
            "Auf dem Server ist noch kein KI-API-Schlüssel hinterlegt.\nDen Schlüssel trägst du auf dem Server in /opt/hausplaner/.env ein."))

        let other = IdeasModel()
        await other.generate(project: project, context: context) { _, _, _, _ in throw AIServerError.unreachable }
        XCTAssertEqual(other.state, .failed(AIServerError.unreachable.localizedDescription))
    }

    func testCancelLeavesNothingSaved() async throws {
        let context = try makeContext()
        let project = makeProject(context)
        let model = IdeasModel()
        let started = expectation(description: "gestartet")
        let task = Task { @MainActor in
            await model.generate(project: project, context: context) { _, _, _, _ in
                started.fulfill()
                try await Task.sleep(for: .milliseconds(200))
                return PlanConceptsResponse(results: [self.result("A", feasible: true)], dropped: [], usage: self.usage())
            }
        }
        await fulfillment(of: [started], timeout: 2)
        model.cancel()
        await task.value
        XCTAssertEqual(model.state, .idle)
        XCTAssertTrue(IdeaStore.latestBatch(of: project).isEmpty)
    }
}

@MainActor
final class RefineModelTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        return ModelContext(container)
    }

    private let envelope = PlanRect(xMm: 0, yMm: 0, widthMm: 12000, depthMm: 10000)

    private func candidate(_ x: Int) -> PlanCandidate {
        PlanCandidate(
            layout: PlanLayout(rooms: [PlanPlacedRoom(id: "wohnen", xMm: x, yMm: 0, widthMm: 5000, depthMm: 4000, storey: 0)]),
            report: PlanReport(valid: true, results: [], metrics: PlanMetrics(totalRoomAreaM2: 20, envelopeAreaM2: 120, areaDeviationM2: 0)))
    }

    private func concept(_ title: String) -> PlanConcept {
        PlanConcept(title: title, idea: "Idee", envelopeWidthMm: 12000, envelopeDepthMm: 10000, cutouts: [], facade: [], relationships: [])
    }

    private func response(_ xs: [Int], title: String = "Neu", explanation: String = "Küche nach Osten") -> PlanRefineResponse {
        PlanRefineResponse(
            concept: concept(title), explanation: explanation, envelope: envelope, cutouts: [],
            status: xs.isEmpty ? .infeasible : .ok, candidates: xs.map(candidate),
            message: xs.isEmpty ? "Das geht so nicht." : "", notes: ["Hinweis"],
            usage: PlanUsage(inputTokens: 10, outputTokens: 5, provider: "fake", model: "m"))
    }

    private func makeIdea(_ context: ModelContext) -> (Project, IdeaRecord) {
        let project = Project(name: "P")
        context.insert(project)
        let result = PlanConceptResult(concept: concept("Start"), status: .ok, candidate: candidate(0), message: "", envelope: envelope, cutouts: [])
        let idea = IdeaStore.save(PlanConceptsResponse(results: [result], dropped: [], usage: PlanUsage(inputTokens: 1, outputTokens: 1, provider: "f", model: "m")), to: project, context: context)[0]
        return (project, idea)
    }

    func testTogglePin() throws {
        let context = try makeContext()
        let (_, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        model.togglePin("wohnen")
        XCTAssertEqual(model.pinned, ["wohnen"])
        model.togglePin("wohnen")
        XCTAssertTrue(model.pinned.isEmpty)
    }

    func testRecomputeWithoutWishSendsEmptyWish() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        model.togglePin("wohnen")
        model.wish = "   \n"
        var sentWish: String?
        var sentPinned: [String]?
        await model.recompute(project: project, context: context) { _, _, _, _, pinned, wish, _ in
            sentWish = wish
            sentPinned = pinned
            return self.response([100, 200])
        }
        XCTAssertEqual(sentWish, "")
        XCTAssertEqual(sentPinned, ["wohnen"])
    }

    func testTurnIsNotedAndFourTurnsCancelOut() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        model.turn()
        model.turn()
        XCTAssertEqual(model.turns, 2)
        XCTAssertEqual(model.changes, ["Haus gedreht (180° im Uhrzeigersinn)"])
        model.turn()
        model.turn()
        XCTAssertEqual(model.turns, 0)
        XCTAssertTrue(model.changes.isEmpty)
        model.turn()
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in self.response([100]) }
        XCTAssertEqual(model.turns, 0)
        XCTAssertEqual(idea.steps?.first?.wish, "Haus gedreht (90° im Uhrzeigersinn)")
    }

    func testButtonChangesGoIntoHistoryButNotToTheAI() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        model.note("Küche größer (14 m²)")
        model.note("Küche größer (14 m²)")
        model.note("WC entfernt")
        model.togglePin("wc")
        model.forget(roomID: "wc")
        var sentWish: String?
        await model.recompute(project: project, context: context) { _, _, _, _, _, wish, _ in
            sentWish = wish
            return self.response([100])
        }
        XCTAssertEqual(sentWish, "")
        XCTAssertEqual(idea.steps?.first?.wish, "Küche größer (14 m²) · WC entfernt")
        XCTAssertTrue(model.changes.isEmpty)
        XCTAssertTrue(model.pinned.isEmpty)
    }

    func testRecomputeStoresStepAndSelectsFirst() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        model.wish = "Küche nach Osten"
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in self.response([100, 200]) }
        XCTAssertEqual(idea.steps?.count, 1)
        XCTAssertEqual(idea.steps?.first?.wish, "Küche nach Osten")
        XCTAssertEqual(model.proposals.count, 2)
        XCTAssertEqual(model.selected, 0)
        XCTAssertEqual(model.explanation, "Küche nach Osten")
        XCTAssertEqual(model.notes, ["Hinweis"])
        XCTAssertEqual(model.usage?.displayText, "Verbrauch: 15 Tokens")
        XCTAssertEqual(model.state, .idle)
        model.choose(1)
        XCTAssertEqual(model.selected, 1)
        XCTAssertEqual(idea.steps?.first?.chosenIndex, 1)
        XCTAssertEqual(IdeaStore.current(of: idea)?.layout, candidate(200).layout)
        XCTAssertEqual(model.currentLayout, candidate(200).layout)
    }

    func testInfeasibleKeepsPreviousState() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        let before = model.currentLayout
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in self.response([]) }
        XCTAssertEqual(model.state, .failed("Das geht so nicht."))
        XCTAssertTrue((idea.steps ?? []).isEmpty)
        XCTAssertEqual(model.currentLayout, before)
        XCTAssertEqual(model.currentConcept?.title, "Start")
        XCTAssertTrue(model.proposals.isEmpty)
    }

    func testRestoreOlderStepThenRecomputeAppends() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        model.togglePin("wohnen")
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in self.response([100, 200], title: "Eins") }
        model.togglePin("wohnen")
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in self.response([300, 400], title: "Zwei") }
        XCTAssertEqual(idea.steps?.count, 2)
        let first = try XCTUnwrap((idea.steps ?? []).min { $0.createdAt < $1.createdAt })
        model.restore(step: first)
        XCTAssertEqual(model.pinned, ["wohnen"])
        XCTAssertEqual(model.currentLayout, candidate(100).layout)
        XCTAssertEqual(model.currentConcept?.title, "Eins")
        var sentX: Int?
        await model.recompute(project: project, context: context) { _, concept, _, layout, _, _, _ in
            sentX = layout.rooms.first?.xMm
            XCTAssertEqual(concept.title, "Eins")
            return self.response([500])
        }
        XCTAssertEqual(sentX, 100)
        XCTAssertEqual(idea.steps?.count, 3)
    }

    func testRestoreDuringLoadingCancelsAndIgnoresLateAnswer() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        await model.recompute(project: project, context: context) { _, _, _, _, _, _, _ in self.response([100, 200], title: "Eins") }
        let first = try XCTUnwrap(idea.steps?.first)
        model.choose(1, context: context)

        var resume: CheckedContinuation<Void, Never>?
        var sawCancel = false
        model.wish = "Mehr Licht"
        let task = model.start(project: project, context: context) { _, _, _, _, _, _, _ in
            // Langsamer Server, der Abbrechen ignoriert und trotzdem spät antwortet.
            await withCheckedContinuation { resume = $0 }
            sawCancel = Task.isCancelled
            return self.response([900], title: "Spät")
        }
        while resume == nil { await Task.yield() }
        XCTAssertEqual(model.state, .loading)

        model.restore(step: first, context: context)
        XCTAssertEqual(model.state, .idle)
        resume?.resume()
        await task.value

        XCTAssertTrue(sawCancel)
        XCTAssertEqual(idea.steps?.count, 1)
        XCTAssertEqual(model.state, .idle)
        XCTAssertEqual(model.currentConcept?.title, "Eins")
        XCTAssertEqual(model.currentLayout, candidate(200).layout)
        XCTAssertEqual(model.selected, 1)
        XCTAssertEqual(IdeaStore.current(of: idea)?.layout, candidate(200).layout)
        XCTAssertFalse(context.hasChanges)
    }

    func testCancelStopsRunningStart() async throws {
        let context = try makeContext()
        let (project, idea) = makeIdea(context)
        let model = RefineModel(idea: idea)
        var resume: CheckedContinuation<Void, Never>?
        let task = model.start(project: project, context: context) { _, _, _, _, _, _, _ in
            await withCheckedContinuation { resume = $0 }
            return self.response([900])
        }
        while resume == nil { await Task.yield() }
        model.cancel()
        XCTAssertEqual(model.state, .idle)
        resume?.resume()
        await task.value
        XCTAssertTrue((idea.steps ?? []).isEmpty)
        XCTAssertEqual(model.currentConcept?.title, "Start")
    }

    func testRoomHitTest() {
        let layout = candidate(0).layout
        let size = CGSize(width: 400, height: 400)
        let hull = CGRect(x: 0, y: 0, width: 12, height: 10)
        let t = ArchitecturalRenderer.fitTransform(for: hull, in: size)
        let inside = CGPoint(x: 2.5, y: 2).applying(t)
        XCTAssertEqual(RefineModel.roomID(at: inside, in: size, layout: layout, envelope: envelope), "wohnen")
        let outside = CGPoint(x: 9, y: 8).applying(t)
        XCTAssertNil(RefineModel.roomID(at: outside, in: size, layout: layout, envelope: envelope))
    }
}
