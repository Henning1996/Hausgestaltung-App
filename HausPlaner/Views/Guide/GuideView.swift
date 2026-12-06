import SwiftUI

/// Liefert den Bildschirm zu einem Schritt; im Ablauf und einzeln von „Mein Haus“ aus verwendet.
@ViewBuilder
func stepView(_ step: GuideStep, project: Project) -> some View {
    switch step {
    case .plot: PlotStepView(project: project)
    case .rules: RulesStepView(project: project)
    case .placement: PlacementStepView(project: project)
    case .size: SizeStepView(project: project)
    case .rooms: RoomsStepView(project: project)
    case .budget: BudgetStepView(project: project)
    }
}

/// Der geführte Ablauf: Begrüßung, dann sechs Schritte mit „Zurück“ und „Weiter“.
struct GuideView: View {
    @Bindable var project: Project
    /// `true`: direkt Grundriss-Vorschläge erstellen; `false`: nur schließen.
    var onFinish: (_ startProposals: Bool) -> Void

    /// `nil` = Begrüßung.
    @State private var step: GuideStep?

    private var steps: [GuideStep] { GuideStep.allCases }

    var body: some View {
        NavigationStack {
            Group {
                if let step {
                    stepView(step, project: project)
                        .id(step)
                        .safeAreaInset(edge: .top, spacing: 0) { progress(step) }
                        .safeAreaInset(edge: .bottom, spacing: 0) { buttons(step) }
                } else {
                    welcome
                }
            }
            .navigationTitle(step?.title ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Später") { finish(startProposals: false) }
                        .accessibilityHint("Beendet die Einführung. Alle Schritte bleiben unter Mein Haus erreichbar.")
                }
            }
        }
    }

    private var welcome: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "house.fill")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
            Text("Willkommen").font(.largeTitle.bold())
            Text("Wir planen jetzt Schritt für Schritt euer Haus. Das dauert etwa 5 Minuten, und alles lässt sich später ändern.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(steps) { step in
                    Label(step.title, systemImage: "\(step.rawValue + 1).circle")
                }
            }
            .font(.body)
            Spacer()
            Button {
                step = .plot
            } label: {
                Text("Los geht's").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(24)
    }

    private func progress(_ step: GuideStep) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: Double(step.rawValue + 1), total: Double(steps.count))
            Text("Schritt \(step.rawValue + 1) von \(steps.count)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .accessibilityElement(children: .combine)
    }

    private func buttons(_ step: GuideStep) -> some View {
        HStack(spacing: 12) {
            if step != steps.first {
                Button {
                    self.step = GuideStep(rawValue: step.rawValue - 1)
                } label: {
                    Text("Zurück").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
            Button {
                if let next = GuideStep(rawValue: step.rawValue + 1) {
                    self.step = next
                } else {
                    finish(startProposals: true)
                }
            } label: {
                Text(step == steps.last ? "Grundriss-Vorschläge erstellen" : "Weiter")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func finish(startProposals: Bool) {
        project.guideFinished = true
        onFinish(startProposals)
    }
}

/// Ein einzelner Schritt als Blatt, von „Mein Haus“ aus geöffnet.
struct StepSheet: View {
    @Environment(\.dismiss) private var dismiss
    let step: GuideStep
    @Bindable var project: Project

    var body: some View {
        NavigationStack {
            stepView(step, project: project)
                .navigationTitle(step.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { dismiss() }
                    }
                }
        }
    }
}
