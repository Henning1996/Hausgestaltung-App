import SwiftData
import SwiftUI

/// Lässt die Planungs-Engine Grundrisse berechnen; Kandidaten blättern, prüfen, übernehmen.
struct CandidatesView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let project: Project
    /// Wird nach dem Übernehmen aufgerufen (Rücksprung zum Projekt).
    var onAdopted: () -> Void = {}

    private enum Phase {
        case loading
        case result(PlanSolveResult)
        case failed(String)
    }

    @State private var phase: Phase = .loading
    @State private var program: PlanProgram?
    @State private var page = 0
    @State private var storey = 0
    @State private var adoptedMessage: String?
    @State private var adopted = false
    /// „Zum Projekt“ gewählt: Rücksprung erst, wenn der Hinweis geschlossen ist.
    @State private var returnRequested = false
    @State private var solveTask: Task<Void, Never>?
    @AppStorage("showFurniture") private var showFurniture = true

    var body: some View {
        Group {
            switch phase {
            case .loading:
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Grundriss wird berechnet …").foregroundStyle(.secondary)
                    Text("Das kann bis zu 20 Sekunden dauern.").font(.caption).foregroundStyle(.tertiary)
                }
            case .failed(let message):
                notice(symbol: "wifi.exclamationmark", title: "Das hat nicht geklappt", message: message, buttonTitle: "Nochmal versuchen", action: start)
            case .result(let result):
                switch result.status {
                case .ok where !result.candidates.isEmpty:
                    candidatesPager(result)
                case .ok, .infeasible:
                    notice(symbol: "xmark.circle", title: "Dafür gibt es keinen Grundriss",
                           message: result.message.map { ReportSummary.displayMessage($0, roomNames: roomNames) } ?? "Mit diesen Räumen und dieser Hausgröße geht es nicht auf.",
                           buttonTitle: "Zurück") { dismiss() }
                case .timeout:
                    notice(symbol: "clock.badge.exclamationmark", title: "Keine Lösung in der Zeit gefunden",
                           message: result.message.map { ReportSummary.displayMessage($0, roomNames: roomNames) } ?? "In 20 Sekunden wurde kein Grundriss gefunden.",
                           buttonTitle: "Nochmal versuchen", action: start)
                }
            }
        }
        .navigationTitle("Schnelle Vorschläge")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Toggle(isOn: $showFurniture) {
                    Label("Möbel", systemImage: "sofa")
                }
                .toggleStyle(.button)
                .accessibilityHint("Möbel in der Vorschau ein- oder ausblenden")
            }
        }
        .task { if program == nil { start() } }
        .onDisappear {
            // Nur eine laufende Berechnung abbrechen; beim Wiedererscheinen startet .task sie neu.
            if case .loading = phase {
                solveTask?.cancel()
                program = nil
            }
        }
        .alert("Gespeichert", isPresented: $adopted) {
            Button("Zu Mein Haus") { returnRequested = true }
        } message: {
            Text(adoptedMessage ?? "")
        }
        .onChange(of: adopted) { _, shown in
            // Aus der Schließen-Transaktion des Hinweises heraus würde der Rücksprung verworfen.
            if !shown && returnRequested {
                returnRequested = false
                onAdopted()
            }
        }
    }

    private var roomNames: [String: String] {
        let plan = program ?? PlanMapping.program(for: project)
        return Dictionary(plan.rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    private func start() {
        guard let config = AIServerConfig.current else {
            phase = .failed(AIServerError.notConfigured.localizedDescription)
            return
        }
        let plan = PlanMapping.program(for: project)
        program = plan
        phase = .loading
        page = 0
        solveTask?.cancel()
        solveTask = Task {
            do {
                let result = try await AIServerClient(config: config).solve(program: plan, candidates: 3, timeLimit: 20)
                guard !Task.isCancelled else { return }
                phase = .result(result)
            } catch is CancellationError {
            } catch let error as URLError where error.code == .cancelled {
            } catch {
                guard !Task.isCancelled else { return }
                phase = .failed(error.localizedDescription)
            }
        }
    }

    private func notice(symbol: String, title: String, message: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 44)).foregroundStyle(.secondary)
            Text(title).font(.title3.bold()).multilineTextAlignment(.center)
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(buttonTitle, action: action).buttonStyle(.borderedProminent)
        }
        .padding(24)
    }

    // MARK: Kandidaten

    private func candidatesPager(_ result: PlanSolveResult) -> some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(result.candidates.indices, id: \.self) { index in
                    candidatePage(index: index, total: result.candidates.count, candidate: result.candidates[index])
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            if let message = result.message, !message.isEmpty {
                Text(ReportSummary.displayMessage(message, roomNames: roomNames)).font(.footnote).foregroundStyle(.secondary).padding(.horizontal).padding(.bottom, 8)
            }
        }
    }

    private func candidatePage(index: Int, total: Int, candidate: PlanCandidate) -> some View {
        let plan = program ?? PlanMapping.program(for: project)
        let names = roomNames
        let flagged = Set(candidate.report.results.filter { $0.status == .fail }.flatMap(\.elementIds))
        let placed = Set(candidate.layout.rooms.map(\.id))
        let missing = plan.rooms.filter { !placed.contains($0.id) }.map(\.name)
        let notes = missing.isEmpty ? [] : ["Nicht im Grundriss: \(missing.joined(separator: ", "))"]
        let metrics = candidate.report.metrics
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Vorschlag \(index + 1) von \(total)").font(.title3.bold())
                StoreyPicker(layout: candidate.layout, storey: $storey)
                LayoutPreview(layout: candidate.layout, envelope: plan.envelope, program: plan, flaggedIDs: flagged,
                              northDegrees: project.northDegrees, storey: candidate.layout.hasUpperStorey ? storey : 0)
                StreetNote(project: project)
                LabeledContent("Wohnfläche im Erdgeschoss", value: "\(PromptBuilder.format(metrics.totalRoomAreaM2)) m²")
                CostLine(project: project, costs: project.estimate(layout: candidate.layout, program: plan, exteriorCorners: metrics.exteriorCorners))
                NavigationLink {
                    ReportView(report: candidate.report, roomNames: names, extraNotes: notes)
                } label: {
                    HStack {
                        ReportBadge(report: candidate.report)
                        Spacer()
                        Text("Details").font(.footnote).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                Button {
                    adopt(candidate, number: index + 1)
                } label: {
                    Label("Diesen Grundriss nehmen", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding(.bottom, 36)
            }
            .padding()
        }
    }

    private func adopt(_ candidate: PlanCandidate, number: Int) {
        let name = PlanMapping.uniqueName("Schneller Vorschlag \(number)", in: project)
        _ = PlanMapping.makeVariant(from: candidate.layout, project: project, name: name, context: context)
        try? context.save()
        adoptedMessage = "„\(name)“ steht jetzt unter „Meine Grundrisse“."
        adopted = true
    }
}
