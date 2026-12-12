import Foundation

/// Welche KI eine Anfrage beantworten soll. `.standard` überlässt die Wahl
/// der Einstellung auf dem Server (pro Aufgabe festgelegt).
enum AIProviderChoice: String, CaseIterable, Identifiable {
    case standard
    case anthropic
    case openai
    /// KI über die Abos: Server ruft Claude Code bzw. Codex auf.
    case claudeCLI = "claude-cli"
    case codexCLI = "codex-cli"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: "Standard"
        case .anthropic: "Claude"
        case .openai: "ChatGPT"
        case .claudeCLI: "Claude (Abo)"
        case .codexCLI: "ChatGPT (Abo)"
        }
    }
}

struct AIServerConfig: Equatable {
    var baseURL: URL
    var token: String

    /// Liest Adresse und App-Schlüssel aus der Info.plist (kommen beim Bauen
    /// aus Config/Secrets.xcconfig). `nil`, wenn nichts eingerichtet ist.
    init?(info: [String: Any]?) {
        guard
            let urlString = (info?["HausPlanerServerURL"] as? String)?.trimmingCharacters(in: .whitespaces),
            let token = (info?["HausPlanerAppToken"] as? String)?.trimmingCharacters(in: .whitespaces),
            !token.isEmpty,
            let url = URL(string: urlString),
            url.scheme == "http" || url.scheme == "https",
            url.host() != nil
        else { return nil }
        self.baseURL = url
        self.token = token
    }

    static let current = AIServerConfig(info: Bundle.main.infoDictionary)
}

struct AIServerAnswer: Decodable, Equatable {
    var text: String
    var provider: String
    var model: String
}

enum AIServerError: LocalizedError, Equatable {
    case notConfigured
    case server(String)
    case unreachable
    case timeout

    var errorDescription: String? {
        switch self {
        case .notConfigured: "In dieser App-Version ist kein KI-Server eingerichtet."
        case .server(let message): message
        case .unreachable: "Der KI-Server ist nicht erreichbar. Bist du online?"
        case .timeout: "Der Server hat nicht rechtzeitig geantwortet. Bitte nochmal versuchen."
        }
    }
}

/// Fehlertext für Bauherren: Betreiber-Hinweise des Servers (SSH-Befehle) gehören nicht in die Hauptzeile.
struct AIFailure: Equatable {
    var text: String
    /// Technischer Originaltext, nur zum Aufklappen; `nil`, wenn der Text schon verständlich ist.
    var detail: String?
    /// Hilft es, eine andere KI zu wählen?
    var otherProviderHelps = false

    init(_ error: Error) {
        let message = error.localizedDescription
        if message.contains("Login auf dem Server") {
            text = "Diese KI ist auf dem Server gerade nicht angemeldet. Versucht es mit einer anderen KI – oder später noch einmal."
            detail = message
            otherProviderHelps = true
        } else if message.localizedCaseInsensitiveContains("limit") || message.localizedCaseInsensitiveContains("Kontingent") {
            text = message
            otherProviderHelps = true
        } else {
            text = message
        }
    }
}

struct AIServerClient {
    var config: AIServerConfig
    var session: URLSession = .shared

    /// Gemeinsamer Bau aller Anfragen: Adresse, Bearer-Token, JSON-Körper.
    func makeJSONRequest(path: String, method: String = "POST", body: (some Encodable)?) throws -> URLRequest {
        try makeJSONRequest(url: config.baseURL.appending(path: path), method: method, body: body)
    }

    func makeJSONRequest(url: URL, method: String = "POST", body: (some Encodable)?) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        return request
    }

    func makeRequest(task: String, prompt: String, provider: AIProviderChoice) throws -> URLRequest {
        var body = ["task": task, "prompt": prompt]
        if provider != .standard { body["provider"] = provider.rawValue }
        var request = try makeJSONRequest(path: "v1/ai/complete", body: body)
        // Mit Nachdenken kann die KI einige Minuten brauchen.
        request.timeoutInterval = 15 * 60
        return request
    }

    private struct SolveBody: Encodable {
        var program: PlanProgram
        var candidates: Int
        var timeLimitS: Int
    }

    private struct ValidateBody: Encodable {
        var program: PlanProgram
        var layout: PlanLayout
    }

    func makeSolveRequest(program: PlanProgram, candidates: Int, timeLimit: Int) throws -> URLRequest {
        var request = try makeJSONRequest(
            path: "v1/plan/solve",
            body: SolveBody(program: program, candidates: candidates, timeLimitS: timeLimit))
        request.timeoutInterval = 60
        return request
    }

    private struct ConceptsBody: Encodable {
        var program: PlanProgram
        var count: Int
        var wishes: String
        var brief: String
        var provider: String?
        var outdoor: PlanOutdoorBrief?
        var requirements: [PlanWish]?
        var sketch: PlanSketch?
    }

    private struct RefineBody: Encodable {
        var program: PlanProgram
        var concept: PlanConcept
        var envelope: PlanRect
        var layout: PlanLayout
        var pinned: [String]
        var wish: String
        var brief: String
        var provider: String?
        /// Vierteldrehungen im Uhrzeigersinn; fehlt ohne Drehung.
        var turn: Int?
        var outdoor: PlanOutdoorBrief?
        var requirements: [PlanWish]?
    }

    func makeConceptsRequest(
        program: PlanProgram, count: Int, wishes: String, brief: String, provider: AIProviderChoice,
        outdoor: PlanOutdoorBrief? = nil, requirements: [PlanWish] = [], sketch: PlanSketch? = nil
    ) throws -> URLRequest {
        var request = try makeJSONRequest(
            path: "v1/plan/concepts",
            body: ConceptsBody(
                program: program, count: min(max(count, 3), 5), wishes: wishes, brief: brief,
                provider: provider == .standard ? nil : provider.rawValue, outdoor: outdoor,
                requirements: requirements.isEmpty ? nil : requirements, sketch: sketch))
        // Server-Budget: 90 s mit API, 170 s mit Abo-Anbieter (claude-cli/codex-cli) – plus Puffer.
        request.timeoutInterval = 190
        return request
    }

    func makeRefineRequest(
        program: PlanProgram, concept: PlanConcept, envelope: PlanRect, layout: PlanLayout,
        pinned: [String], wish: String, brief: String, provider: AIProviderChoice, turn: Int = 0,
        outdoor: PlanOutdoorBrief? = nil, requirements: [PlanWish] = []
    ) throws -> URLRequest {
        var request = try makeJSONRequest(
            path: "v1/plan/refine",
            body: RefineBody(
                program: program, concept: concept, envelope: envelope, layout: layout,
                pinned: pinned, wish: wish, brief: brief,
                provider: provider == .standard ? nil : provider.rawValue, turn: turn > 0 ? turn % 4 : nil,
                outdoor: outdoor, requirements: requirements.isEmpty ? nil : requirements))
        // Server-Budget: 40 s mit API, 80 s mit Abo-Anbieter – plus Puffer.
        request.timeoutInterval = 95
        return request
    }

    func makeValidateRequest(program: PlanProgram, layout: PlanLayout) throws -> URLRequest {
        try makeJSONRequest(path: "v1/plan/validate", body: ValidateBody(program: program, layout: layout))
    }

    func makeFixtureRequest(id: String) throws -> URLRequest {
        // Die ID ist genau eine Pfadkomponente (Schrägstriche usw. werden maskiert).
        let url = config.baseURL.appending(path: "v1/plan/fixtures").appending(component: id)
        return try makeJSONRequest(url: url, method: "GET", body: Optional<String>.none)
    }

    /// Schickt die Anfrage ab und liefert die Antwortdaten; Fehler wie gehabt
    /// als `AIServerError` (Servertext bei Nicht-200, `.unreachable` bei Netzfehlern).
    /// `long`: Die Anfrage dauert lange und soll weiterlaufen, wenn das iPhone gesperrt wird.
    /// Lange Aufgaben (`long`) laufen als Hintergrund-Aufgabe auf dem Server: Die App startet sie und
    /// fragt das Ergebnis ab. So muss keine Verbindung minutenlang offen bleiben, und das iPhone darf
    /// zwischendurch gesperrt sein – das Ergebnis wartet auf dem Server.
    private func send(_ request: URLRequest, long: Bool = false) async throws -> Data {
        guard long else {
            let (data, status) = try await perform(request)
            return try Self.checked(data, status: status)
        }
        let (started, status) = try await perform(try makeJobRequest(wrapping: request))
        struct Started: Decodable { var jobId: String }
        guard status == 202, let job = try? JSONDecoder().decode(Started.self, from: started) else {
            return try Self.checked(started, status: status == 202 ? 0 : status)
        }
        let poll = makeJobPollRequest(id: job.jobId)
        let deadline = Date().addingTimeInterval(Self.jobPatience)
        while true {
            try await Task.sleep(for: .seconds(Self.jobPollSeconds))
            do {
                let (data, status) = try await perform(poll)
                if status != 202 { return try Self.checked(data, status: status) }
            } catch let error as AIServerError {
                // Kurze Aussetzer (gesperrtes Gerät, Funkloch) überbrücken: Das Ergebnis bleibt auf dem Server.
                guard case .server = error else {
                    if Date() > deadline { throw error }
                    continue
                }
                throw error
            }
            if Date() > deadline { throw AIServerError.timeout }
        }
    }

    /// So lange wartet die App höchstens auf eine Hintergrund-Aufgabe.
    static let jobPatience: TimeInterval = 600
    static let jobPollSeconds = 3

    /// Verpackt eine lange Anfrage als Hintergrund-Aufgabe für den Server.
    func makeJobRequest(wrapping request: URLRequest) throws -> URLRequest {
        let base = config.baseURL.path
        var path = request.url?.path ?? ""
        if path.hasPrefix(base) { path = String(path.dropFirst(base.count)) }
        if !path.hasPrefix("/") { path = "/" + path }
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data("{}".utf8))
        var job = URLRequest(url: config.baseURL.appending(path: "v1/jobs"))
        job.httpMethod = "POST"
        job.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        job.setValue("application/json", forHTTPHeaderField: "Content-Type")
        job.httpBody = try JSONSerialization.data(withJSONObject: ["path": path, "body": body])
        job.timeoutInterval = 30
        return job
    }

    func makeJobPollRequest(id: String) -> URLRequest {
        var request = URLRequest(url: config.baseURL.appending(path: "v1/jobs").appending(path: id))
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 20
        return request
    }

    private func perform(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where error.code == .timedOut {
            throw AIServerError.timeout
        } catch {
            throw AIServerError.unreachable
        }
    }

    private static func checked(_ data: Data, status: Int) throws -> Data {
        guard status == 200 else {
            struct Failure: Decodable { var error: String }
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw AIServerError.server(message ?? "Der KI-Server hat mit Fehler \(status) geantwortet.")
        }
        return data
    }

    /// Antwort lesen; kaputtes JSON wird zu einem verständlichen Serverfehler.
    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch is DecodingError {
            throw AIServerError.server("Die Antwort des Servers konnte nicht gelesen werden.")
        }
    }

    func makeSitePlanRequest(jpeg: Data, plotLabel: String) throws -> URLRequest {
        var body = ["imageBase64": jpeg.base64EncodedString(), "mediaType": "image/jpeg"]
        let label = plotLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if !label.isEmpty { body["plotLabel"] = label }
        var request = try makeJSONRequest(path: "v1/site/read", body: body)
        // Über das Abo braucht die KI für ein Bild bis zu zweieinhalb Minuten.
        request.timeoutInterval = 180
        return request
    }

    /// Liest aus einem Planbild einen Vorschlag für Grundstücksmaße und Straßenseite.
    func readSitePlan(jpeg: Data, plotLabel: String) async throws -> SitePlanReading {
        let data = try await send(try makeSitePlanRequest(jpeg: jpeg, plotLabel: plotLabel))
        return try decode(SitePlanReading.self, from: data)
    }

    func complete(task: String, prompt: String, provider: AIProviderChoice) async throws -> AIServerAnswer {
        let data = try await send(try makeRequest(task: task, prompt: prompt, provider: provider))
        return try decode(AIServerAnswer.self, from: data)
    }

    func solve(program: PlanProgram, candidates: Int = 3, timeLimit: Int = 20) async throws -> PlanSolveResult {
        let data = try await send(try makeSolveRequest(program: program, candidates: candidates, timeLimit: timeLimit))
        return try decode(PlanSolveResult.self, from: data)
    }

    func concepts(
        program: PlanProgram, count: Int = 4, wishes: String, brief: String, provider: AIProviderChoice,
        outdoor: PlanOutdoorBrief? = nil, requirements: [PlanWish] = [], sketch: PlanSketch? = nil
    ) async throws -> PlanConceptsResponse {
        let data = try await send(try makeConceptsRequest(
            program: program, count: count, wishes: wishes, brief: brief, provider: provider, outdoor: outdoor,
            requirements: requirements, sketch: sketch), long: true)
        return try decode(PlanConceptsResponse.self, from: data)
    }

    func makeGardenRequest(
        site: GardenSite, wishes: [String], style: String, notes: String, count: Int = 3, provider: AIProviderChoice
    ) throws -> URLRequest {
        let body = GardenRequestBody(
            site: site, wishes: wishes, style: style, notes: String(notes.prefix(600)), count: count,
            provider: provider == .standard ? nil : provider.rawValue)
        var request = try makeJSONRequest(path: "v1/site/concepts", body: body)
        // Über das Abo braucht die KI bis zu zweieinhalb Minuten.
        request.timeoutInterval = 180
        return request
    }

    func makeAdviceRequest(_ body: AdviceRequestBody) throws -> URLRequest {
        var request = try makeJSONRequest(path: "v1/interview/advice", body: body)
        // Der Rat ist ein Zusatz: lieber ohne ihn weiter als lange warten.
        request.timeoutInterval = 50
        return request
    }

    /// Rat des Architekten am Ende eines Interview-Kapitels.
    func interviewAdvice(_ body: AdviceRequestBody) async throws -> AdviceResponse {
        let data = try await send(try makeAdviceRequest(body))
        return try decode(AdviceResponse.self, from: data)
    }

    /// Grundstückskonzepte: Die KI entwirft, der Server setzt die Flächen maßgenau.
    func gardenConcepts(
        site: GardenSite, wishes: [String], style: String, notes: String, provider: AIProviderChoice
    ) async throws -> GardenResponse {
        let data = try await send(try makeGardenRequest(site: site, wishes: wishes, style: style, notes: notes, provider: provider), long: true)
        return try decode(GardenResponse.self, from: data)
    }

    func refine(
        program: PlanProgram, concept: PlanConcept, envelope: PlanRect, layout: PlanLayout,
        pinned: [String], wish: String, brief: String, provider: AIProviderChoice, turn: Int = 0,
        outdoor: PlanOutdoorBrief? = nil, requirements: [PlanWish] = []
    ) async throws -> PlanRefineResponse {
        let data = try await send(try makeRefineRequest(
            program: program, concept: concept, envelope: envelope, layout: layout,
            pinned: pinned, wish: wish, brief: brief, provider: provider, turn: turn, outdoor: outdoor,
            requirements: requirements), long: true)
        return try decode(PlanRefineResponse.self, from: data)
    }

    func validate(program: PlanProgram, layout: PlanLayout) async throws -> PlanReport {
        let data = try await send(try makeValidateRequest(program: program, layout: layout))
        return try decode(PlanReport.self, from: data)
    }

    func fixture(id: String) async throws -> PlanProgram {
        let data = try await send(try makeFixtureRequest(id: id))
        return try decode(PlanProgram.self, from: data)
    }
}
