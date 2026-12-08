import SwiftData
import SwiftUI

/// Eine Ideen-Karte: Titel, Idee, Grundriss, Kennzahlen, Prüfzusammenfassung und Knöpfe.
struct IdeaCard: View {
    let idea: IdeaRecord
    let project: Project
    /// „In die engere Auswahl“ wurde gedrückt.
    var onAdopt: (IdeaRecord) -> Void
    /// Rücksprung zum Projekt, nachdem im Weiterentwickeln-Bildschirm eine Variante übernommen wurde.
    var onAdopted: () -> Void = {}
    @State private var storey = 0
    /// Zuerst der Grundriss; das ganze Grundstück ist eine Umschaltung darüber.
    @State private var showSite = false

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
            if let current {
                let flagged = Set(current.candidate.report.results.filter { $0.status == .fail }.flatMap(\.elementIds))
                let shown = current.candidate.layout.hasUpperStorey ? storey : 0
                let outdoor = IdeaStore.currentOutdoor(of: idea)
                if let outdoor {
                    Picker("Ansicht", selection: $showSite) {
                        Text("Grundriss").tag(false)
                        Text("Grundstück").tag(true)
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
                Text(idea.idea).font(.subheadline).foregroundStyle(.secondary)
                if let note = ReportSummary.successNote(idea.message) {
                    Label(ReportSummary.displayMessage(note, roomNames: names), systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                StreetNote(project: project)
                let metrics = current.candidate.report.metrics
                LabeledContent(current.candidate.layout.hasUpperStorey ? "Fläche beider Geschosse" : "Wohnfläche im Erdgeschoss",
                               value: "\(PromptBuilder.format(metrics.totalRoomAreaM2)) m²")
                    .font(.subheadline)
                CostLine(project: project, costs: project.estimate(layout: current.candidate.layout, program: plan, exteriorCorners: metrics.exteriorCorners))
                if let outdoor {
                    OutdoorSummary(project: project, outdoor: outdoor)
                    WishSummary(results: IdeaStore.currentWishes(of: idea))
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
                if let active = project.activePlan(from: idea) {
                    Label(active.stage == .chosen ? "Das ist euer Entwurf" : "Schon in eurer engeren Auswahl", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                } else {
                    Button { onAdopt(idea) } label: {
                        Label("In die engere Auswahl", systemImage: "plus.circle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else {
                Text(idea.idea).font(.subheadline).foregroundStyle(.secondary)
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
    @State private var title = ""
    @State private var added = false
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
            .alert(title, isPresented: $shown) {
                if added {
                    Button("Weitere ansehen", role: .cancel) {}
                    Button("Zur engeren Auswahl") { returnRequested = true }
                } else {
                    Button("OK", role: .cancel) {}
                }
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
        switch Shortlisting.add(idea: idea, layout: current.candidate.layout, outdoor: IdeaStore.currentOutdoor(of: idea),
                                wishes: IdeaStore.currentWishes(of: idea), project: project, context: context) {
        case .added(let name):
            added = true
            title = "In der engeren Auswahl"
            message = "„\(name)“ liegt jetzt in eurer engeren Auswahl (\(project.shortlist.count) von \(Project.shortlistLimit))."
        case .full:
            added = false
            title = "Die engere Auswahl ist voll"
            message = Shortlisting.fullMessage
        }
        shown = true
    }
}

/// „Eure Wünsche: 10 von 12 erfüllt“ – offene Punkte mit Grund, erfüllte zum Aufklappen.
struct WishSummary: View {
    let results: [PlanWishResult]

    static func counts(_ results: [PlanWishResult]) -> (met: Int, total: Int) {
        let judged = results.filter { $0.met != nil }
        return (judged.filter { $0.met == true }.count, judged.count)
    }

    var body: some View {
        let counts = Self.counts(results)
        let open = results.filter { $0.met == false }
        let met = results.filter { $0.met == true }
        if counts.total > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Label("Eure Wünsche: \(counts.met) von \(counts.total) erfüllt",
                      systemImage: open.isEmpty ? "checkmark.seal.fill" : "checklist")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(open.isEmpty ? AnyShapeStyle(.green) : AnyShapeStyle(Color.primary))
                ForEach(open) { wish in
                    VStack(alignment: .leading, spacing: 1) {
                        Label(wish.label + (wish.must ? " (Muss)" : ""), systemImage: "xmark.circle")
                            .foregroundStyle(wish.must ? AnyShapeStyle(.red) : AnyShapeStyle(.orange))
                        if !wish.reason.isEmpty {
                            Text(wish.reason).foregroundStyle(.secondary).padding(.leading, 28)
                        }
                    }
                    .font(.footnote)
                }
                if !met.isEmpty {
                    DisclosureGroup("Erfüllt (\(met.count))") {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(met) { wish in
                                Label(wish.label, systemImage: "checkmark.circle")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.footnote)
                }
            }
            .accessibilityElement(children: .contain)
        }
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
