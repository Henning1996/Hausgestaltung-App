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
    @State private var storey = 0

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
                let shown = current.candidate.layout.hasUpperStorey ? storey : 0
                StoreyPicker(layout: current.candidate.layout, storey: $storey)
                LayoutPreview(layout: current.candidate.layout, envelope: current.envelope, program: program(plan, envelope: current.envelope),
                              flaggedIDs: flagged, northDegrees: project.northDegrees, showHull: false, storey: shown)
                StreetNote(project: project)
                let metrics = current.candidate.report.metrics
                LabeledContent(current.candidate.layout.hasUpperStorey ? "Fläche beider Geschosse" : "Wohnfläche im Erdgeschoss",
                               value: "\(PromptBuilder.format(metrics.totalRoomAreaM2)) m²")
                    .font(.subheadline)
                CostLine(project: project, costs: project.estimate(layout: current.candidate.layout, program: plan, exteriorCorners: metrics.exteriorCorners))
                NavigationLink {
                    ReportView(report: current.candidate.report, roomNames: names)
                } label: {
                    HStack {
                        ReportBadge(report: current.candidate.report)
                        Spacer()
                        Text("Details").font(.footnote).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                NavigationLink {
                    RefineView(idea: idea, project: project, onAdopted: onAdopted)
                } label: {
                    Label("Anpassen", systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button { onAdopt(idea) } label: {
                    Label("Diesen Grundriss nehmen", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "xmark.circle").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Dieser Vorschlag ließ sich nicht bauen.").font(.headline)
                    Text(idea.message.isEmpty ? "Mit euren Räumen und der Hausgröße geht dieser Vorschlag nicht auf." : ReportSummary.displayMessage(idea.message, roomNames: names))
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
            .alert("Gespeichert", isPresented: $shown) {
                Button("Zu Mein Haus") { returnRequested = true }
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
        let name = PlanMapping.uniqueName(idea.title, in: project)
        _ = PlanMapping.makeVariant(
            from: current.candidate.layout, project: project, name: name,
            notes: "Idee: \(idea.title) – \(idea.idea)", context: context)
        try? context.save()
        message = "„\(name)“ steht jetzt unter „Meine Grundrisse“."
        shown = true
    }
}

/// Prüfergebnis in einem Satz mit Symbol.
struct ReportBadge: View {
    let report: PlanReport

    var body: some View {
        let summary = ReportSummary(report)
        Label(summary.headline, systemImage: summary.failed > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.footnote.weight(.medium))
            .foregroundStyle(summary.failed > 0 ? .orange : .green)
            .multilineTextAlignment(.leading)
    }
}

extension View {
    func adoptIdea(_ request: Binding<IdeaRecord?>, project: Project, onAdopted: @escaping () -> Void) -> some View {
        modifier(AdoptIdeaModifier(project: project, request: request, onAdopted: onAdopted))
    }
}
