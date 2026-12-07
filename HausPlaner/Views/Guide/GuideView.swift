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
    case .sketch: SketchStepView(project: project)
    case .budget: BudgetStepView(project: project)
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
