import SwiftData
import SwiftUI

/// Eine Ideen-Karte: Titel, Idee, Grundriss, Kennzahlen, Prüfzusammenfassung und Knöpfe.
struct IdeaCard: View {
    let idea: IdeaRecord
    let project: Project
    /// „Als Variante übernehmen“ wurde gedrückt.
    var onAdopt: (IdeaRecord) -> Void
    /// Rücksprung zum Projekt, nachdem im Weiterentwickeln-Bildschirm eine Variante übernommen wurde.
    var onAdopted: () -> Void = {}

    private func program(_ plan: PlanProgram, envelope: PlanRect) -> PlanProgram {
        var copy = plan
        copy.envelope = envelope
        return copy
    }

    var body: some View {
        let plan = PlanMapping.program(for: project)
        let names = Dictionary(plan.rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let current = IdeaStore.currentCandidate(of: idea)
        return VStack(alignment: .leading, spacing: 12) {
            Text(idea.title).font(.title3.bold())
            Text(idea.idea).font(.subheadline).foregroundStyle(.secondary)
            if let current {
                let flagged = Set(current.candidate.report.results.filter { $0.status == .fail }.flatMap(\.elementIds))
                LayoutPreview(layout: current.candidate.layout, envelope: current.envelope, program: program(plan, envelope: current.envelope),
                              flaggedIDs: flagged, northDegrees: project.northDegrees, showHull: false)
                let metrics = current.candidate.report.metrics
                VStack(spacing: 4) {
                    LabeledContent("Raumfläche", value: "\(PromptBuilder.format(metrics.totalRoomAreaM2)) m²")
                    LabeledContent("Hüllenfläche", value: "\(PromptBuilder.format(metrics.envelopeAreaM2)) m²")
                    LabeledContent("Flächenabweichung", value: "\(PromptBuilder.format(metrics.areaDeviationM2)) m²")
                }
                .font(.subheadline)
                NavigationLink {
                    ReportView(report: current.candidate.report, roomNames: names)
                } label: {
                    HStack {
                        Text(ReportSummary(current.candidate.report).text).font(.footnote).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                NavigationLink {
                    RefineView(idea: idea, project: project, onAdopted: onAdopted)
                } label: {
                    Label("Weiterentwickeln", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button { onAdopt(idea) } label: {
                    Label("Als Variante übernehmen", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "xmark.circle").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Dafür gibt es keinen gültigen Grundriss").font(.headline)
                    Text(idea.message.isEmpty ? "Die Engine konnte die Idee nicht umsetzen." : ReportSummary.displayMessage(idea.message, roomNames: names))
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            }
        }
        .padding()
    }
}

/// Übernimmt eine Idee als Variante und zeigt den Hinweis „Variante übernommen“ (wie bei den Kandidaten).
private struct AdoptIdeaModifier: ViewModifier {
    @Environment(\.modelContext) private var context
    let project: Project
    @Binding var request: IdeaRecord?
    var onAdopted: () -> Void

    @State private var message: String?
    @State private var shown = false
    /// „Zum Projekt“ gewählt: Rücksprung erst, wenn der Hinweis geschlossen ist.
    @State private var returnRequested = false

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, idea in
                guard let idea else { return }
                request = nil
                adopt(idea)
            }
            .alert("Variante übernommen", isPresented: $shown) {
                Button("Zum Projekt") { returnRequested = true }
            } message: {
                Text(message ?? "")
            }
            .onChange(of: shown) { _, isShown in
                if !isShown && returnRequested {
                    returnRequested = false
                    onAdopted()
                }
            }
    }

    private func adopt(_ idea: IdeaRecord) {
        guard let current = IdeaStore.currentCandidate(of: idea) else { return }
        let time = Date.now.formatted(date: .omitted, time: .shortened)
        let name = "Idee: \(idea.title) · \(time)"
        _ = PlanMapping.makeVariant(
            from: current.candidate.layout, project: project, name: name,
            notes: "Idee: \(idea.title) – \(idea.idea)", context: context)
        try? context.save()
        message = "„\(name)“ steht jetzt in der Variantenliste."
        shown = true
    }
}

extension View {
    func adoptIdea(_ request: Binding<IdeaRecord?>, project: Project, onAdopted: @escaping () -> Void) -> some View {
        modifier(AdoptIdeaModifier(project: project, request: request, onAdopted: onAdopted))
    }
}
