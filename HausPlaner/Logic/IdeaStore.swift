import Foundation
import SwiftData

/// Reine Logik rund um gespeicherte Ideen (Konzepte) und ihre Weiterentwicklung.
enum IdeaStore {
    static let briefLimit = 6000

    /// Speichert alle Ergebnisse einer Ideen-Runde unter einer neuen `batchID`.
    /// Ohne Ergebnisse wird nichts gespeichert.
    @discardableResult
    static func save(_ response: PlanConceptsResponse, to project: Project, context: ModelContext) -> [IdeaRecord] {
        guard !response.results.isEmpty else { return [] }
        let batchID = UUID()
        let start = Date()
        var saved: [IdeaRecord] = []
        for (index, result) in response.results.enumerated() {
            guard let conceptData = try? JSONEncoder().encode(result.concept),
                  let resultData = try? JSONEncoder().encode(result) else { continue }
            let record = IdeaRecord()
            // Kleine Abstände halten die Reihenfolge innerhalb der Runde stabil.
            record.createdAt = start.addingTimeInterval(Double(index) * 0.001)
            record.batchID = batchID
            record.title = result.concept.title
            record.idea = result.concept.idea
            record.statusRaw = result.status.rawValue
            record.message = result.message
            record.conceptData = conceptData
            record.resultData = resultData
            context.insert(record)
            record.project = project
            saved.append(record)
        }
        return saved
    }

    /// Alle Runden, neueste zuerst; innerhalb einer Runde in Speicherreihenfolge.
    private static func batches(of project: Project) -> [[IdeaRecord]] {
        let grouped = Dictionary(grouping: project.ideas ?? [], by: \.batchID).values.map {
            $0.sorted { $0.createdAt < $1.createdAt }
        }
        return grouped.sorted { ($0.first?.createdAt ?? .distantPast) > ($1.first?.createdAt ?? .distantPast) }
    }

    static func latestBatch(of project: Project) -> [IdeaRecord] {
        batches(of: project).first ?? []
    }

    static func earlierBatches(of project: Project) -> [[IdeaRecord]] {
        Array(batches(of: project).dropFirst())
    }

    /// Aktueller Stand einer Idee: gewählter Kandidat des letzten lesbaren Schritts,
    /// sonst der Ursprungskandidat (nil, wenn es keinen gibt).
    static func current(of idea: IdeaRecord) -> (concept: PlanConcept, envelope: PlanRect, layout: PlanLayout)? {
        currentCandidate(of: idea).map { ($0.concept, $0.envelope, $0.candidate.layout) }
    }

    /// Wie `current`, aber mit dem ganzen Kandidaten (Grundriss und Prüfbericht).
    static func currentCandidate(of idea: IdeaRecord) -> (concept: PlanConcept, envelope: PlanRect, candidate: PlanCandidate)? {
        let decoder = JSONDecoder()
        let steps = (idea.steps ?? []).enumerated().sorted {
            ($0.element.createdAt, $0.offset) < ($1.element.createdAt, $1.offset)
        }.map(\.element)
        for step in steps.reversed() {
            if let response = try? decoder.decode(PlanRefineResponse.self, from: step.responseData),
               response.candidates.indices.contains(step.chosenIndex) {
                return (response.concept, response.envelope, response.candidates[step.chosenIndex])
            }
        }
        guard let result = try? decoder.decode(PlanConceptResult.self, from: idea.resultData),
              let candidate = result.candidate else { return nil }
        return (result.concept, result.envelope, candidate)
    }

    /// Außenanlagen zum aktuellen Stand einer Idee (nil bei Vorschlägen ohne Garten).
    static func currentOutdoor(of idea: IdeaRecord) -> PlanOutdoor? {
        let decoder = JSONDecoder()
        let steps = (idea.steps ?? []).enumerated().sorted {
            ($0.element.createdAt, $0.offset) < ($1.element.createdAt, $1.offset)
        }.map(\.element)
        for step in steps.reversed() {
            if let response = try? decoder.decode(PlanRefineResponse.self, from: step.responseData),
               response.candidates.indices.contains(step.chosenIndex) {
                guard let outdoors = response.outdoors, outdoors.indices.contains(step.chosenIndex) else { return nil }
                return outdoors[step.chosenIndex]
            }
        }
        return (try? decoder.decode(PlanConceptResult.self, from: idea.resultData))?.outdoor
    }

    /// Geprüfte Wünsche zum aktuellen Stand einer Idee (leer bei älteren Vorschlägen).
    static func currentWishes(of idea: IdeaRecord) -> [PlanWishResult] {
        let decoder = JSONDecoder()
        let steps = (idea.steps ?? []).enumerated().sorted {
            ($0.element.createdAt, $0.offset) < ($1.element.createdAt, $1.offset)
        }.map(\.element)
        for step in steps.reversed() {
            if let response = try? decoder.decode(PlanRefineResponse.self, from: step.responseData),
               response.candidates.indices.contains(step.chosenIndex) {
                guard let all = response.wishes, all.indices.contains(step.chosenIndex) else { return [] }
                return all[step.chosenIndex]
            }
        }
        return (try? decoder.decode(PlanConceptResult.self, from: idea.resultData))?.wishes ?? []
    }

    /// Hängt einen Weiterentwickeln-Schritt an; nil (und nichts gespeichert) ohne Kandidaten.
    @discardableResult
    static func addStep(
        _ response: PlanRefineResponse, wish: String, pinned: [String], to idea: IdeaRecord, context: ModelContext
    ) -> IdeaStep? {
        guard !response.candidates.isEmpty,
              let conceptData = try? JSONEncoder().encode(response.concept),
              let responseData = try? JSONEncoder().encode(response) else { return nil }
        let step = IdeaStep()
        step.wish = wish
        step.pinnedIDs = pinned
        step.conceptData = conceptData
        step.responseData = responseData
        step.chosenIndex = 0
        context.insert(step)
        step.idea = idea
        return step
    }

    /// Kompakter Projektbrief für die KI (Raumprogramm, Wünsche, Entscheidungen), höchstens 1500 Zeichen.
    static func briefText(for project: Project) -> String {
        var parts = SiteRules.briefLines(project.siteInput, northDegrees: project.northDegrees)
        parts += Interview.briefLines(project: project)
        for (title, text) in [("Raumprogramm", project.roomProgram), ("Wünsche", project.wishes), ("Entscheidungen", project.decisions)] {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { parts.append("\(title): \(trimmed)") }
        }
        return String(parts.joined(separator: "\n").prefix(briefLimit))
    }
}
