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
                LabeledNumberField(title: "Abstand zur Grenze (m)", value: $project.ruleBoundaryDistance, range: 0...20)
            } footer: {
                Text("So weit muss das Haus von der Grundstücksgrenze wegbleiben.")
            }
            Section {
                LabeledNumberField(title: "Bebaubar höchstens (%)", value: percent($project.ruleMaxBuiltShare), range: 5...100)
            } footer: {
                Text("So viel vom Grundstück darf das Haus bedecken. Im Bebauungsplan heißt das GRZ: 0,4 bedeutet 40 %.")
            }
            Section {
                LabeledNumberField(title: "Befestigt höchstens (%)", value: percent($project.ruleMaxSealedShare), range: 5...100)
            } footer: {
                Text("Haus, Terrasse, Einfahrt und Wege zusammen.")
            }
            Section {
                Stepper(value: $project.ruleMaxStoreys, in: 1...3) {
                    LabeledContent("Vollgeschosse höchstens", value: "\(project.ruleMaxStoreys)")
                }
                Toggle("Flachdach vorgeschrieben", isOn: $project.ruleFlatRoofRequired)
            } footer: {
                Text("Ein Vollgeschoss ist ein ganzes Stockwerk: 1 erlaubt nur ein Haus auf einer Ebene, 2 erlaubt Erdgeschoss und Obergeschoss. Ein ausgebautes Dach zählt meist nicht mit.")
            }
            Section {
                LabeledNumberField(title: "Einfahrt höchstens (m)", value: $project.ruleMaxDrivewayWidth, range: 2...20)
            } footer: {
                Text("So breit darf die Zufahrt von der Straße sein.")
            }
        }
        .onAppear { project.rulesConfirmed = true }
        .onChange(of: project.ruleBoundaryDistance) { _, _ in
            project.keepHouseOnPlot()
            project.markProposalsOutdated()
        }
        .onChange(of: project.ruleMaxBuiltShare) { _, _ in project.markProposalsOutdated() }
        .onChange(of: project.ruleMaxStoreys) { _, _ in project.markProposalsOutdated() }
    }
}
