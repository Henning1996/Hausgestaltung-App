import Foundation

/// Schickt lange Anfragen (Entwürfe, Anpassen) so ab, dass sie weiterlaufen, wenn das iPhone gesperrt
/// oder die App in den Hintergrund gelegt wird. Das System überträgt dann selbst; die Antwort kommt an,
/// sobald die App wieder vorn ist.
final class BackgroundSender: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let shared = BackgroundSender()

    private struct Pending {
        var data = Data()
        var file: URL
        var continuation: CheckedContinuation<(Data, URLResponse), Error>
    }

    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]

    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: "de.henning.hausplaner.ai")
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = false
        // Der Server antwortet erst nach bis zu zwei Minuten: nicht vorher abbrechen oder neu senden.
        config.timeoutIntervalForRequest = 240
        config.timeoutIntervalForResource = 300
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    /// Wie `URLSession.data(for:)`, aber die Übertragung überlebt das Sperren des Geräts.
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let file = FileManager.default.temporaryDirectory.appending(path: "anfrage-\(UUID().uuidString).json")
        try (request.httpBody ?? Data()).write(to: file)
        var upload = request
        upload.httpBody = nil
        let task = session.uploadTask(with: upload, fromFile: file)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { pending[task.taskIdentifier] = Pending(file: file, continuation: continuation) }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.withLock { pending[dataTask.taskIdentifier]?.data.append(data) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let entry = lock.withLock({ pending.removeValue(forKey: task.taskIdentifier) }) else { return }
        try? FileManager.default.removeItem(at: entry.file)
        if let error {
            entry.continuation.resume(throwing: error)
        } else if let response = task.response {
            entry.continuation.resume(returning: (entry.data, response))
        } else {
            entry.continuation.resume(throwing: URLError(.badServerResponse))
        }
    }
}
