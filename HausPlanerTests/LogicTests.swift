import XCTest
@testable import HausPlaner

final class FloorPlanImporterTests: XCTestCase {
    func testParsesJSONFromFencedBlockWithSurroundingText() throws {
        let answer = """
        Hier ist der Entwurf. Die Küche liegt im Osten.

        ```json
        {
          "rooms": [
            { "name": "Küche", "type": "kitchen", "x": 10, "y": 8, "width": 4, "depth": 3.5, "floor": 0 }
          ],
          "outdoor": [
            { "name": "Einfahrt", "kind": "driveway", "x": 0, "y": 0, "width": 3, "depth": 8 }
          ],
          "notes": "Kurze Wege"
        }
        ```
        Viel Spaß beim Planen!
        """
        let plan = try FloorPlanImporter.parse(answer)
        XCTAssertEqual(plan.rooms.count, 1)
        XCTAssertEqual(plan.rooms[0].name, "Küche")
        XCTAssertEqual(plan.rooms[0].depth, 3.5)
        XCTAssertEqual(plan.outdoor?.first?.kind, "driveway")
        XCTAssertEqual(plan.notes, "Kurze Wege")
    }

    func testParsesBareJSONWithoutFence() throws {
        let answer = #"Antwort: {"rooms":[{"name":"Bad","type":"bath","x":1,"y":2,"width":3,"depth":2.5}]}"#
        let plan = try FloorPlanImporter.parse(answer)
        XCTAssertEqual(plan.rooms.first?.type, "bath")
        XCTAssertNil(plan.outdoor)
    }

    func testRejectsTextWithoutJSON() {
        XCTAssertThrowsError(try FloorPlanImporter.parse("Leider kein Plan")) { error in
            XCTAssertEqual(error as? FloorPlanImportError, .noJSONFound)
        }
    }

    func testRejectsEmptyRooms() {
        XCTAssertThrowsError(try FloorPlanImporter.parse(#"{"rooms":[]}"#)) { error in
            XCTAssertEqual(error as? FloorPlanImportError, .emptyPlan)
        }
    }

    func testRejectsZeroSizedRoom() {
        let json = #"{"rooms":[{"name":"Flur","type":"hallway","x":0,"y":0,"width":0,"depth":2}]}"#
        XCTAssertThrowsError(try FloorPlanImporter.parse(json)) { error in
            XCTAssertEqual(error as? FloorPlanImportError, .invalidMeasure("Flur"))
        }
    }

    func testRoundTrip() throws {
        let plan = FloorPlanExchange(
            rooms: [.init(name: "Wohnen", type: "living", x: 2, y: 3, width: 6, depth: 5, floor: 0)],
            outdoor: [.init(name: "Carport", kind: "carport", x: 0, y: 0, width: 3, depth: 6)],
            notes: nil
        )
        XCTAssertEqual(try FloorPlanImporter.parse(FloorPlanImporter.encode(plan)), plan)
    }

    func testUnknownTypesFallBackToOther() {
        XCTAssertEqual(RoomType(lenient: "Ankleide"), .other)
        XCTAssertEqual(RoomType(lenient: "KITCHEN"), .kitchen)
        XCTAssertEqual(OutdoorKind(lenient: "trampoline"), .other)
    }
}

final class CostCalculatorTests: XCTestCase {
    func testHouseAndOutdoorCosts() {
        let result = CostCalculator.calculate(
            rooms: [.init(width: 10, depth: 10)],
            outdoor: [
                .init(kind: .driveway, width: 3, depth: 10, costPerSquareMeter: 100),
                .init(kind: .lawn, width: 10, depth: 10, costPerSquareMeter: nil)
            ],
            manualItems: [.init(category: .sideCosts, amount: 5_000)],
            houseCostPerSquareMeter: 2_000,
            enabledCategories: [.house, .outdoor, .sideCosts]
        )
        XCTAssertEqual(result.livingArea, 100)
        XCTAssertEqual(result.sealedArea, 30)
        XCTAssertEqual(result.byCategory[.house], 200_000)
        XCTAssertEqual(result.byCategory[.outdoor], 3_000 + 100 * OutdoorKind.lawn.placeholderCostPerSquareMeter)
        XCTAssertEqual(result.total, 200_000 + 3_000 + 1_000 + 5_000)
    }

    func testDisabledCategoriesAreExcluded() {
        let result = CostCalculator.calculate(
            rooms: [.init(width: 10, depth: 10)],
            outdoor: [],
            manualItems: [.init(category: .plot, amount: 150_000)],
            houseCostPerSquareMeter: 2_000,
            enabledCategories: [.house]
        )
        XCTAssertEqual(result.total, 200_000)
        XCTAssertNil(result.byCategory[.plot])
    }

    func testBudgetState() {
        XCTAssertEqual(CostCalculator.state(total: 400_000, budget: 500_000, bufferPercent: 10), .ok)
        XCTAssertEqual(CostCalculator.state(total: 460_000, budget: 500_000, bufferPercent: 10), .tight)
        XCTAssertEqual(CostCalculator.state(total: 510_000, budget: 500_000, bufferPercent: 10), .over)
    }
}

final class PromptBuilderTests: XCTestCase {
    func testPromptContainsBriefAndCurrentPlan() {
        let context = ProjectContext(
            projectName: "Unser Haus",
            roomProgram: "3 Schlafzimmer",
            wishes: "Terrasse nach Süden",
            decisions: "Einfahrt im Westen",
            plotWidth: 20,
            plotDepth: 30,
            northDegrees: 0,
            budgetTotal: 500_000,
            currentPlan: FloorPlanExchange(
                rooms: [.init(name: "Wohnen", type: "living", x: 1, y: 1, width: 5, depth: 5, floor: 0)],
                outdoor: nil,
                notes: nil
            )
        )
        let prompt = PromptBuilder.floorPlanPrompt(context: context, instruction: "Carport ergänzen")
        XCTAssertTrue(prompt.contains("3 Schlafzimmer"))
        XCTAssertTrue(prompt.contains("Terrasse nach Süden"))
        XCTAssertTrue(prompt.contains("Einfahrt im Westen"))
        XCTAssertTrue(prompt.contains("\"Wohnen\""))
        XCTAssertTrue(prompt.contains("Carport ergänzen"))
        XCTAssertTrue(prompt.contains("Norden liegt oben"))
    }

    func testEmptyBriefSectionsAreOmitted() {
        let context = ProjectContext(
            projectName: "Test", roomProgram: " ", wishes: "", decisions: "",
            plotWidth: 20, plotDepth: 30, northDegrees: 90, budgetTotal: 0, currentPlan: nil
        )
        let prompt = PromptBuilder.floorPlanPrompt(context: context, instruction: "")
        XCTAssertFalse(prompt.contains("### Raumprogramm"))
        XCTAssertFalse(prompt.contains("### Aktueller Stand"))
        XCTAssertTrue(prompt.contains("Erstelle einen ersten Entwurf."))
        XCTAssertTrue(prompt.contains("rechts"))
    }
}

final class AIServerClientTests: XCTestCase {
    private let info: [String: Any] = ["HausPlanerServerURL": "http://212.132.75.96:4020", "HausPlanerAppToken": "abc"]

    func testConfigRequiresURLAndToken() {
        XCTAssertNotNil(AIServerConfig(info: info))
        XCTAssertNil(AIServerConfig(info: nil))
        XCTAssertNil(AIServerConfig(info: ["HausPlanerServerURL": "http://212.132.75.96:4020", "HausPlanerAppToken": ""]))
        XCTAssertNil(AIServerConfig(info: ["HausPlanerServerURL": "", "HausPlanerAppToken": "abc"]))
        // Nicht ersetzte Build-Variable
        XCTAssertNil(AIServerConfig(info: ["HausPlanerServerURL": "$(HAUSPLANER_SERVER_URL)", "HausPlanerAppToken": "abc"]))
    }

    func testRequestCarriesTokenTaskAndChosenProvider() throws {
        let client = AIServerClient(config: try XCTUnwrap(AIServerConfig(info: info)))
        let request = try client.makeRequest(task: "floorplan", prompt: "Hallo", provider: .openai)
        XCTAssertEqual(request.url?.absoluteString, "http://212.132.75.96:4020/v1/ai/complete")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        let body = try JSONDecoder().decode([String: String].self, from: try XCTUnwrap(request.httpBody))
        XCTAssertEqual(body, ["task": "floorplan", "prompt": "Hallo", "provider": "openai"])
    }

    func testSubscriptionProvidersUseServerIDs() throws {
        XCTAssertEqual(AIProviderChoice.allCases.map(\.rawValue), ["standard", "anthropic", "openai", "claude-cli", "codex-cli"])
        XCTAssertEqual(AIProviderChoice.claudeCLI.label, "Claude (Abo)")
        XCTAssertEqual(AIProviderChoice.codexCLI.label, "ChatGPT (Abo)")
        let client = AIServerClient(config: try XCTUnwrap(AIServerConfig(info: info)))
        let request = try client.makeRequest(task: "floorplan", prompt: "Hallo", provider: .codexCLI)
        let body = try JSONDecoder().decode([String: String].self, from: try XCTUnwrap(request.httpBody))
        XCTAssertEqual(body["provider"], "codex-cli")
    }

    func testStandardProviderLeavesChoiceToServer() throws {
        let client = AIServerClient(config: try XCTUnwrap(AIServerConfig(info: info)))
        let request = try client.makeRequest(task: "floorplan", prompt: "Hallo", provider: .standard)
        let body = try JSONDecoder().decode([String: String].self, from: try XCTUnwrap(request.httpBody))
        XCTAssertNil(body["provider"])
    }

    // MARK: Planungs-Engine

    private func planClient(session: URLSession = .shared) throws -> AIServerClient {
        AIServerClient(config: try XCTUnwrap(AIServerConfig(info: info)), session: session)
    }

    private var sampleProgram: PlanProgram {
        PlanProgram(
            plot: PlanPlot(widthMm: 20000, depthMm: 30000, northDegrees: 0),
            envelope: PlanRect(xMm: 0, yMm: 0, widthMm: 10000, depthMm: 8000),
            rooms: [PlanRoomRequirement(id: "wohnen", name: "Wohnen", type: "living", storey: 0,
                                        targetAreaM2: 30, areaTolerancePct: 10, minWidthMm: 3000, priority: "must")],
            relationships: [])
    }

    private func jsonBody(_ request: URLRequest) throws -> [String: Any] {
        let data = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    func testSolveRequestBody() throws {
        let request = try planClient().makeSolveRequest(program: sampleProgram, candidates: 3, timeLimit: 20)
        XCTAssertEqual(request.url?.path, "/v1/plan/solve")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        XCTAssertEqual(request.timeoutInterval, 60)
        let body = try jsonBody(request)
        XCTAssertEqual(body["candidates"] as? Int, 3)
        XCTAssertEqual(body["timeLimitS"] as? Int, 20)
        let program = try XCTUnwrap(body["program"] as? [String: Any])
        XCTAssertEqual(program["schemaVersion"] as? String, "1.0")
    }

    func testValidateRequestBody() throws {
        let layout = PlanLayout(rooms: [PlanPlacedRoom(id: "wohnen", xMm: 0, yMm: 0, widthMm: 6000, depthMm: 5000, storey: 0)])
        let request = try planClient().makeValidateRequest(program: sampleProgram, layout: layout)
        XCTAssertEqual(request.url?.path, "/v1/plan/validate")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
        let body = try jsonBody(request)
        XCTAssertNotNil(body["program"])
        let layoutJSON = try XCTUnwrap(body["layout"] as? [String: Any])
        XCTAssertEqual((layoutJSON["rooms"] as? [Any])?.count, 1)
    }

    func testFixtureRequestIsGET() throws {
        let request = try planClient().makeFixtureRequest(id: "efh-1")
        XCTAssertEqual(request.url?.path, "/v1/plan/fixtures/efh-1")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertNil(request.httpBody)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer abc")
    }

    func testServerErrorMessagePassedThrough() async throws {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 422, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"error":"Ungültige Eingabe: zu viele Räume"}"#.utf8))
        }
        defer { StubURLProtocol.handler = nil }
        do {
            _ = try await planClient(session: StubURLProtocol.session()).solve(program: sampleProgram)
            XCTFail("Fehler erwartet")
        } catch let error as AIServerError {
            XCTAssertEqual(error, .server("Ungültige Eingabe: zu viele Räume"))
        }
    }

    func testUnreachable() async throws {
        StubURLProtocol.handler = { _ in throw URLError(.notConnectedToInternet) }
        defer { StubURLProtocol.handler = nil }
        do {
            _ = try await planClient(session: StubURLProtocol.session()).fixture(id: "efh-1")
            XCTFail("Fehler erwartet")
        } catch let error as AIServerError {
            XCTAssertEqual(error, .unreachable)
        }
    }

    func testFixtureIDIsOnePathComponent() throws {
        let request = try planClient().makeFixtureRequest(id: "a/b c")
        XCTAssertTrue(request.url?.absoluteString.hasSuffix("/v1/plan/fixtures/a%2Fb%20c") ?? false, "\(String(describing: request.url))")
    }

    func testTimeoutIsDistinct() async throws {
        StubURLProtocol.handler = { _ in throw URLError(.timedOut) }
        defer { StubURLProtocol.handler = nil }
        do {
            _ = try await planClient(session: StubURLProtocol.session()).solve(program: sampleProgram)
            XCTFail("Fehler erwartet")
        } catch let error as AIServerError {
            XCTAssertEqual(error, .timeout)
            XCTAssertEqual(error.localizedDescription, "Der Server hat nicht rechtzeitig geantwortet. Bitte nochmal versuchen.")
        }
    }

    func testDecodeErrorBecomesServerError() async throws {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"unerwartet":1}"#.utf8))
        }
        defer { StubURLProtocol.handler = nil }
        do {
            _ = try await planClient(session: StubURLProtocol.session()).solve(program: sampleProgram)
            XCTFail("Fehler erwartet")
        } catch let error as AIServerError {
            XCTAssertEqual(error, .server("Die Antwort des Servers konnte nicht gelesen werden."))
        }
    }

    func testSolveDecodesResult() async throws {
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"status":"INFEASIBLE","candidates":[],"message":"Nicht lösbar"}"#.utf8))
        }
        defer { StubURLProtocol.handler = nil }
        let result = try await planClient(session: StubURLProtocol.session()).solve(program: sampleProgram)
        XCTAssertEqual(result.status, .infeasible)
        XCTAssertEqual(result.message, "Nicht lösbar")
    }
}

final class StubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = StubURLProtocol.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
