import CoreGraphics
import Foundation
import Observation
import SwiftData

/// Zustand und Ablauf von „Weiterentwickeln“: Räume festhalten, Wunsch, neu berechnen, Vorschläge, Schritte.
@MainActor
@Observable
final class RefineModel {
    enum State: Equatable {
        case idle
        case loading
        case failed(String)
    }

    /// (Raumprogramm, Konzept, Hülle, Grundriss, festgehaltene Räume, Wunsch, Projektbrief) → Vorschläge; im Test ersetzbar.
    typealias Client = (PlanProgram, PlanConcept, PlanRect, PlanLayout, [String], String, String) async throws -> PlanRefineResponse

    let idea: IdeaRecord
    private(set) var state: State = .idle
    private(set) var usage: PlanUsage?
    var pinned: Set<String> = []
    var wish = ""
    /// Per Knopf gemachte, noch nicht berechnete Änderungen (in Worten, für Anzeige und Verlauf).
    private(set) var changes: [String] = []
    /// Vorgemerkte Vierteldrehungen des Hauses im Uhrzeigersinn (0–3).
    private(set) var turns = 0
    static let turnPrefix = "Haus gedreht"
    private(set) var proposals: [PlanCandidate] = []
    private(set) var selected = 0
    private(set) var notes: [String] = []
    private(set) var explanation = ""
    /// Ausgangslage für die nächste Berechnung.
    private(set) var currentConcept: PlanConcept?
    private(set) var currentEnvelope: PlanRect?
    private(set) var currentCandidate: PlanCandidate?
    /// Stand vor der letzten Änderung – für Vorher-Nachher (nil ohne Änderung).
    private(set) var before: (layout: PlanLayout, envelope: PlanRect)?
    /// Geprüfte Wünsche zum Stand vor der letzten Änderung.
    private(set) var wishesBefore: [PlanWishResult] = []
    /// Der Schritt, dessen Vorschläge gerade angezeigt werden.
    private var activeStep: IdeaStep?
    private var generation = 0
    /// Die laufende Berechnung (über `start` gestartet); Abbrechen und Zurückgehen beenden sie.
    private var running: Task<Void, Never>?

    var currentLayout: PlanLayout? { currentCandidate?.layout }

    init(idea: IdeaRecord) {
        self.idea = idea
        if let current = IdeaStore.currentCandidate(of: idea) {
            currentConcept = current.concept
            currentEnvelope = current.envelope
            currentCandidate = current.candidate
        }
        if let last = Self.sortedSteps(of: idea).last { restore(step: last) }
    }

    static func sortedSteps(of idea: IdeaRecord) -> [IdeaStep] {
        (idea.steps ?? []).enumerated().sorted {
            ($0.element.createdAt, $0.offset) < ($1.element.createdAt, $1.offset)
        }.map(\.element)
    }

    /// Was sich mit der letzten Änderung am Grundriss getan hat.
    var diff: [PlanDiff.Entry] {
        guard let before, let layout = currentLayout else { return [] }
        return PlanDiff.entries(before: before.layout, after: layout)
    }

    /// Wünsche, die vor der letzten Änderung erfüllt waren und es jetzt nicht mehr sind (Muss zuerst).
    var brokenWishes: [PlanWishResult] {
        guard before != nil else { return [] }
        let wasMet = Set(wishesBefore.filter { $0.met == true }.map(\.id))
        let broken = IdeaStore.currentWishes(of: idea).filter { $0.met == false && wasMet.contains($0.id) }
        return broken.filter(\.must) + broken.filter { !$0.must }
    }

    /// Der Stand direkt vor einem Schritt: der gewählte Vorschlag des Schritts davor, sonst die Idee selbst.
    private func baseline(before step: IdeaStep) -> (layout: PlanLayout, envelope: PlanRect, wishes: [PlanWishResult])? {
        let steps = Self.sortedSteps(of: idea)
        let index = steps.firstIndex { $0 === step } ?? steps.count
        let decoder = JSONDecoder()
        for earlier in steps[..<index].reversed() {
            if let response = try? decoder.decode(PlanRefineResponse.self, from: earlier.responseData),
               response.candidates.indices.contains(earlier.chosenIndex) {
                let wishes = response.wishes.flatMap { $0.indices.contains(earlier.chosenIndex) ? $0[earlier.chosenIndex] : nil } ?? []
                return (response.candidates[earlier.chosenIndex].layout, response.envelope, wishes)
            }
        }
        guard let result = try? decoder.decode(PlanConceptResult.self, from: idea.resultData),
              let candidate = result.candidate else { return nil }
        return (candidate.layout, result.envelope, result.wishes ?? [])
    }

    func togglePin(_ roomID: String) {
        if pinned.contains(roomID) { pinned.remove(roomID) } else { pinned.insert(roomID) }
    }

    /// Merkt eine Änderung per Knopf vor; sie wirkt beim nächsten „Neu berechnen“.
    func note(_ change: String, replacing prefix: String? = nil) {
        changes.removeAll { $0 == change || (prefix.map($0.hasPrefix) ?? false) }
        changes.append(change)
    }

    /// Merkt eine Vierteldrehung im Uhrzeigersinn vor; vier Drehungen heben sich auf.
    func turn() {
        turns = (turns + 1) % 4
        changes.removeAll { $0.hasPrefix(Self.turnPrefix) }
        if turns > 0 { changes.append("\(Self.turnPrefix) (\(turns * 90)° im Uhrzeigersinn)") }
    }

    /// Ein Raum wurde entfernt: Er kann nicht mehr festgehalten sein.
    func forget(roomID: String) {
        pinned.remove(roomID)
    }

    /// Text für den Verlauf: Knopf-Änderungen und getippter Wunsch.
    static func stepLabel(changes: [String], wish: String) -> String {
        (changes + (wish.isEmpty ? [] : [wish])).joined(separator: " · ")
    }

    /// Startet eine Berechnung als Task; eine laufende wird vorher abgebrochen.
    @discardableResult
    func start(project: Project, context: ModelContext, client: @escaping Client) -> Task<Void, Never> {
        stopRunning()
        let task = Task { await self.recompute(project: project, context: context, client: client) }
        running = task
        return task
    }

    func recompute(project: Project, context: ModelContext, client: Client) async {
        guard let concept = currentConcept, let envelope = currentEnvelope, let layout = currentLayout else {
            state = .failed("Für diesen Vorschlag gibt es keinen Grundriss zum Anpassen.")
            return
        }
        generation += 1
        let mine = generation
        state = .loading
        let program = PlanMapping.program(for: project)
        let brief = IdeaStore.briefText(for: project)
        let sentWish = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        let sentPinned = pinned.sorted()
        let label = Self.stepLabel(changes: changes, wish: sentWish)
        do {
            let response = try await client(program, concept, envelope, layout, sentPinned, sentWish, brief)
            guard mine == generation, !Task.isCancelled else { return }
            guard let step = IdeaStore.addStep(response, wish: label, pinned: sentPinned, to: idea, context: context) else {
                // Nichts Neues: Plan, Konzept und Vorschläge bleiben, die zurückgegebene Konzeptänderung wird ignoriert.
                let text = response.message.trimmingCharacters(in: .whitespacesAndNewlines)
                state = .failed(text.isEmpty ? "Mit diesen Vorgaben gibt es keinen passenden Grundriss." : text)
                return
            }
            try? context.save()
            usage = response.usage
            wish = ""
            changes = []
            turns = 0
            apply(step: step, response: response)
            state = .idle
        } catch {
            guard mine == generation, !Task.isCancelled, !IdeasModel.isCancellation(error) else { return }
            state = .failed(IdeasModel.message(for: error))
        }
    }

    func cancel() {
        stopRunning()
        if state == .loading { state = .idle }
    }

    /// Macht eine laufende Berechnung ungültig: eine späte Antwort wird verworfen.
    private func stopRunning() {
        generation += 1
        running?.cancel()
        running = nil
    }

    func choose(_ index: Int, context: ModelContext? = nil) {
        guard proposals.indices.contains(index) else { return }
        selected = index
        activeStep?.chosenIndex = index
        currentCandidate = proposals[index]
        try? context?.save()
    }

    /// Geht zu einem früheren Schritt zurück (Plan, Konzept, Festgehaltenes); gelöscht wird nichts.
    /// Eine laufende Berechnung wird abgebrochen, damit ihre späte Antwort den Schritt nicht überschreibt.
    func restore(step: IdeaStep, context: ModelContext? = nil) {
        guard let response = try? JSONDecoder().decode(PlanRefineResponse.self, from: step.responseData),
              !response.candidates.isEmpty else { return }
        stopRunning()
        let index = response.candidates.indices.contains(step.chosenIndex) ? step.chosenIndex : 0
        step.chosenIndex = index
        pinned = Set(step.pinnedIDs)
        wish = ""
        changes = []
        turns = 0
        usage = response.usage
        state = .idle
        apply(step: step, response: response)
        try? context?.save()
    }

    private func apply(step: IdeaStep, response: PlanRefineResponse) {
        let index = response.candidates.indices.contains(step.chosenIndex) ? step.chosenIndex : 0
        activeStep = step
        let base = baseline(before: step)
        before = base.map { ($0.layout, $0.envelope) }
        wishesBefore = base?.wishes ?? []
        proposals = response.candidates
        selected = index
        notes = response.notes
        explanation = response.explanation
        currentConcept = response.concept
        currentEnvelope = response.envelope
        currentCandidate = response.candidates[index]
    }

    /// Welcher Raum liegt unter dem Tippunkt? (gleiche Abbildung wie die Vorschau)
    static func roomID(at point: CGPoint, in size: CGSize, layout: PlanLayout, envelope: PlanRect, storey: Int = 0) -> String? {
        guard envelope.widthMm > 0, envelope.depthMm > 0 else { return nil }
        let hull = CGRect(x: PlanMapping.meters(envelope.xMm), y: PlanMapping.meters(envelope.yMm),
                          width: PlanMapping.meters(envelope.widthMm), height: PlanMapping.meters(envelope.depthMm))
        let transform = ArchitecturalRenderer.fitTransform(for: hull, in: size)
        for room in layout.rooms.reversed() where room.storey == storey {
            let rect = CGRect(x: PlanMapping.meters(room.xMm), y: PlanMapping.meters(room.yMm),
                              width: PlanMapping.meters(room.widthMm), height: PlanMapping.meters(room.depthMm))
            if rect.applying(transform).contains(point) { return room.id }
        }
        return nil
    }
}

/// Der Auftrag an die KI, wenn eine Änderung Wünsche verletzt hat.
enum WishCorrection {
    static func text(for wishes: [PlanWishResult]) -> String {
        let items = wishes.map { wish in
            wish.reason.isEmpty ? wish.label : "\(wish.label) (\(wish.reason))"
        }
        return "Bitte wieder erfüllen: " + items.joined(separator: "; ") + ". Alles andere soll so bleiben."
    }
}
