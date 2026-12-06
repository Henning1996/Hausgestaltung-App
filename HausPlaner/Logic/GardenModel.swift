import Foundation
import Observation

/// Zustand und Ablauf von „Grundstückskonzepte erstellen“: ein KI-Aufruf, Ergebnis am Projekt speichern.
@MainActor
@Observable
final class GardenModel {
    enum State: Equatable {
        case idle
        case loading
        case failed(String)
    }

    /// (Lage, Wünsche, Stil, Freitext) → Konzepte; im Test ersetzbar.
    typealias Client = (GardenSite, [String], String, String) async throws -> GardenResponse

    private(set) var state: State = .idle
    private var generation = 0

    func generate(project: Project, variant: Variant, client: Client) async {
        generation += 1
        let mine = generation
        state = .loading
        let site = GardenPlanning.site(for: project, variant: variant)
        let wishes = project.gardenWishes.map(\.prompt)
        do {
            let response = try await client(site, wishes, project.gardenStyle.label,
                                            project.gardenNotes.trimmingCharacters(in: .whitespacesAndNewlines))
            guard mine == generation, !Task.isCancelled else { return }
            if response.concepts.isEmpty {
                state = .failed("Es kamen keine brauchbaren Konzepte zurück. Bitte nochmal versuchen.")
                return
            }
            GardenPlanning.store(response, in: project)
            state = .idle
        } catch {
            guard mine == generation, !Task.isCancelled, !IdeasModel.isCancellation(error) else { return }
            state = .failed(IdeasModel.message(for: error))
        }
    }

    /// Verwirft eine laufende Anfrage; ihr Ergebnis wird nicht gespeichert.
    func cancel() {
        generation += 1
        if state == .loading { state = .idle }
    }
}
