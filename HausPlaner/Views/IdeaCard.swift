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
    /// Bei Gesamtkonzepten zuerst das ganze Grundstück zeigen.
    @State private var showSite = true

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
                let outdoor = IdeaStore.currentOutdoor(of: idea)
                if let outdoor {
                    Picker("Ansicht", selection: $showSite) {
                        Text("Grundstück").tag(true)
                        Text("Grundriss").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if showSite {
                        let areas = GardenPlanning.areas(for: outdoor, project: project)
                        GardenSketch(project: project, layout: current.candidate.layout, names: names, areas: areas)
                            .frame(height: 300)
                        GardenLegend(areas: areas)
                    }
                }
                if outdoor == nil || !showSite {
                    StoreyPicker(layout: current.candidate.layout, storey: $storey)
                    LayoutPreview(layout: current.candidate.layout, envelope: current.envelope, program: program(plan, envelope: current.envelope),
                                  flaggedIDs: flagged, northDegrees: project.northDegrees, showHull: false, storey: shown)
                }
                StreetNote(project: project)
                let metrics = current.candidate.report.metrics
                LabeledContent(current.candidate.layout.hasUpperStorey ? "Fläche beider Geschosse" : "Wohnfläche im Erdgeschoss",
                               value: "\(PromptBuilder.format(metrics.totalRoomAreaM2)) m²")
                    .font(.subheadline)
                CostLine(project: project, costs: project.estimate(layout: current.candidate.layout, program: plan, exteriorCorners: metrics.exteriorCorners))
                if let outdoor {
                    OutdoorSummary(project: project, outdoor: outdoor)
                }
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
                    Label(outdoor == nil ? "Diesen Grundriss nehmen" : "Diesen Entwurf nehmen", systemImage: "checkmark.circle")
                        .frame(maxWidth: .infinity)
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
        let variant = PlanMapping.makeVariant(
            from: current.candidate.layout, project: project, name: name,
            notes: "Idee: \(idea.title) – \(idea.idea)", context: context)
        let outdoor = IdeaStore.currentOutdoor(of: idea)
        if let outdoor {
            GardenPlanning.apply(GardenPlanning.areas(for: outdoor, project: project), to: variant, context: context)
        }
        project.choose(variant)
        try? context.save()
        message = outdoor == nil
            ? "„\(name)“ ist jetzt euer Entwurf."
            : "„\(name)“ ist jetzt euer Entwurf – mit Garten."
        shown = true
    }
}

/// Außenanlagen eines Gesamtkonzepts in zwei Zeilen; Hinweise liegen hinter „Hinweise zum Garten“.
struct OutdoorSummary: View {
    let project: Project
    let outdoor: PlanOutdoor

    /// Alles, was noch nicht passt: fehlender Platz, Hinweise des Servers und der Garten-Engine.
    static func hints(_ outdoor: PlanOutdoor) -> [String] {
        outdoor.result.unplaced.map { "Für „\($0)“ war kein Platz." } + outdoor.notes + outdoor.result.notes
    }

    var body: some View {
        let areas = GardenPlanning.areas(for: outdoor, project: project)
        let metrics = outdoor.result.metrics
        let hints = Self.hints(outdoor)
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Außenanlagen", value: GardenPlanning.costText(GardenPlanning.cost(of: areas)))
                .font(.subheadline)
            Label("Versiegelt \(Int((metrics.sealedShare * 100).rounded())) % (erlaubt \(Int((metrics.maxSealedShare * 100).rounded())) %)",
                  systemImage: metrics.sealedOk ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(metrics.sealedOk ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(.orange))
            if !hints.isEmpty {
                DisclosureGroup("Hinweise zum Garten (\(hints.count))") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(hints, id: \.self) {
                            Label($0, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.footnote)
            }
        }
    }
}

/// Beim Anpassen: Grundstück mit Garten zum Aufklappen.
struct OutdoorDetails: View {
    let project: Project
    let layout: PlanLayout
    let names: [String: String]
    let outdoor: PlanOutdoor

    var body: some View {
        let areas = GardenPlanning.areas(for: outdoor, project: project)
        DisclosureGroup("Grundstück mit Garten") {
            VStack(alignment: .leading, spacing: 8) {
                GardenSketch(project: project, layout: layout, names: names, areas: areas).frame(height: 260)
                GardenLegend(areas: areas)
                OutdoorSummary(project: project, outdoor: outdoor)
            }
        }
        .font(.subheadline)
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
