import Foundation
import Observation
import SwiftData

/// Zustand und Ablauf von „Ideen entwickeln“: ein KI-Aufruf, Ergebnisse speichern.
@MainActor
@Observable
final class IdeasModel {
    enum State: Equatable {
        case idle
        case loading
        case failed(String)
        case empty(String)
        case loaded
    }

    /// (Raumprogramm, Wünsche, Projektbrief, Skizze) → Konzepte; im Test ersetzbar.
    typealias Client = (PlanProgram, String, String, PlanSketch?) async throws -> PlanConceptsResponse

    static let keyHint = "Den Schlüssel trägst du auf dem Server in /opt/hausplaner/.env ein."

    private(set) var state: State = .idle
    private(set) var usage: PlanUsage?
    /// Freitext „Was ist euch wichtig?“, geht als Wunsch an die KI.
    var wishes = ""

    private var generation = 0

    func generate(project: Project, context: ModelContext, client: Client) async {
        generation += 1
        let mine = generation
        state = .loading
        usage = nil
        let program = PlanMapping.program(for: project)
        let brief = IdeaStore.briefText(for: project)
        let trimmedWishes = wishes.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let response = try await client(program, trimmedWishes, brief, PlanMapping.sketch(for: project))
            guard mine == generation, !Task.isCancelled else { return }
            usage = response.usage
            if response.results.isEmpty {
                state = .empty("Es kamen keine brauchbaren Vorschläge zurück.")
                return
            }
            IdeaStore.save(response, to: project, context: context)
            try? context.save()
            state = .loaded
        } catch {
            guard mine == generation, !Task.isCancelled, !Self.isCancellation(error) else { return }
            state = .failed(Self.message(for: error))
        }
    }

    /// Verwirft eine laufende Anfrage; ihr Ergebnis wird nicht gespeichert.
    func cancel() {
        generation += 1
        if state == .loading { state = .idle }
    }

    static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    static func message(for error: Error) -> String {
        let text = error.localizedDescription
        if text.contains("API-Schlüssel") { return "\(text)\n\(keyHint)" }
        return text
    }
}
