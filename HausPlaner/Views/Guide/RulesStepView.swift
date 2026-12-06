import SwiftUI

/// Schritt 2: Bauregeln des Grundstücks (aus dem Bebauungsplan).
struct RulesStepView: View {
    @Bindable var project: Project

    private func percent(_ value: Binding<Double>) -> Binding<Double> {
        Binding(get: { (value.wrappedValue * 100).rounded() }, set: { value.wrappedValue = min(max($0, 0), 100) / 100 })
    }

    var body: some View {
        Form {
            StepHeader(question: "Was ist auf dem Grundstück erlaubt?",
                       explanation: "Das steht im Bebauungsplan eurer Gemeinde. Wenn ihr es noch nicht wisst, lasst die Standardwerte stehen.")
            Section {
                LabeledNumberField(title: "Abstand zur Grenze (m)", value: $project.ruleBoundaryDistance)
            } footer: {
                Text("So weit muss das Haus von der Grundstücksgrenze wegbleiben.")
            }
            Section {
                LabeledNumberField(title: "Bebaubar höchstens (%)", value: percent($project.ruleMaxBuiltShare))
            } footer: {
                Text("So viel vom Grundstück darf das Haus bedecken. Im Bebauungsplan heißt das GRZ: 0,4 bedeutet 40 %.")
            }
            Section {
                LabeledNumberField(title: "Befestigt höchstens (%)", value: percent($project.ruleMaxSealedShare))
            } footer: {
                Text("Haus, Terrasse, Einfahrt und Wege zusammen.")
            }
            Section {
                Stepper(value: $project.ruleMaxStoreys, in: 1...3) {
                    LabeledContent("Vollgeschosse höchstens", value: "\(project.ruleMaxStoreys)")
                }
                Toggle("Flachdach vorgeschrieben", isOn: $project.ruleFlatRoofRequired)
            }
            Section {
                LabeledNumberField(title: "Einfahrt höchstens (m)", value: $project.ruleMaxDrivewayWidth)
            } footer: {
                Text("So breit darf die Zufahrt von der Straße sein.")
            }
        }
        .onAppear { project.rulesConfirmed = true }
    }
}
