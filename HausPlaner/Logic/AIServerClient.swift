import Foundation

/// Welche KI eine Anfrage beantworten soll. `.standard` überlässt die Wahl
/// der Einstellung auf dem Server (pro Aufgabe festgelegt).
enum AIProviderChoice: String, CaseIterable, Identifiable {
    case standard
    case anthropic
    case openai

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: "Standard"
        case .anthropic: "Claude"
        case .openai: "ChatGPT"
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

    var errorDescription: String? {
        switch self {
        case .notConfigured: "In dieser App-Version ist kein KI-Server eingerichtet."
        case .server(let message): message
        case .unreachable: "Der KI-Server ist nicht erreichbar. Bist du online?"
        }
    }
}

struct AIServerClient {
    var config: AIServerConfig
    var session: URLSession = .shared

    func makeRequest(task: String, prompt: String, provider: AIProviderChoice) throws -> URLRequest {
        var request = URLRequest(url: config.baseURL.appending(path: "v1/ai/complete"))
        request.httpMethod = "POST"
        // Mit Nachdenken kann die KI einige Minuten brauchen.
        request.timeoutInterval = 15 * 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
        var body = ["task": task, "prompt": prompt]
        if provider != .standard { body["provider"] = provider.rawValue }
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    func complete(task: String, prompt: String, provider: AIProviderChoice) async throws -> AIServerAnswer {
        let request = try makeRequest(task: task, prompt: prompt, provider: provider)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AIServerError.unreachable
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            struct Failure: Decodable { var error: String }
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw AIServerError.server(message ?? "Der KI-Server hat mit Fehler \(status) geantwortet.")
        }
        return try JSONDecoder().decode(AIServerAnswer.self, from: data)
    }
}
