import SwiftUI

/// Schritt 4: Wohnfläche, Geschosse und Form (eher breit oder eher tief).
struct SizeStepView: View {
    @Bindable var project: Project

    private var findings: [RuleFinding] {
        SiteRules.check(project.siteInput).filter { [.builtShare, .sealedShare, .storeys].contains($0.id) }
    }

    private var houseArea: Double { project.envelopeWidth * project.envelopeDepth }

    var body: some View {
        Form {
            StepHeader(question: "Wie groß soll das Haus werden?",
                       explanation: "Die Wohnfläche ist alles, was ihr bewohnt. Daraus ergibt sich, wie viel Platz das Haus auf dem Grundstück braucht.")
            Section {
                LabeledNumberField(title: "Wohnfläche (m²)", value: $project.targetLivingArea)
                Picker("Geschosse", selection: $project.storeyCount) {
                    Text("1 Geschoss").tag(1)
                    Text("2 Geschosse").tag(2)
                }
                .pickerStyle(.segmented)
            } footer: {
                if project.storeyCount >= 2 {
                    Text("Das Obergeschoss wird noch nicht automatisch geplant. Die Vorschläge zeigen das Erdgeschoss.")
                }
            }
            Section {
                VStack(alignment: .leading) {
                    Slider(value: $project.houseProportion, in: 0...1) {
                        Text("Form des Hauses")
                    }
                    HStack {
                        Text("eher tief")
                        Spacer()
                        Text("eher breit")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                SiteSketch(project: project, showSetback: project.rulesConfirmed)
                    .frame(maxHeight: 300)
                    .listRowBackground(Color.clear)
                LabeledContent("Grundfläche",
                               value: "\(PromptBuilder.format(project.envelopeWidth)) × \(PromptBuilder.format(project.envelopeDepth)) m = \(PromptBuilder.format(houseArea)) m²")
                if project.rulesConfirmed, project.plotWidth > 0, project.plotDepth > 0 {
                    LabeledContent("Erlaubt",
                                   value: "höchstens \(PromptBuilder.format(project.plotWidth * project.plotDepth * project.ruleMaxBuiltShare)) m²")
                }
                RuleFindingsList(findings: findings, okText: "Die Größe passt zu euren Bauregeln.")
            } header: {
                Text("Form")
            }
            Section {
                DisclosureGroup("Genau eingeben") {
                    LabeledNumberField(title: "Haus: Breite (m)", value: $project.envelopeWidth)
                    LabeledNumberField(title: "Haus: Tiefe (m)", value: $project.envelopeDepth)
                }
            }
        }
        .onChange(of: project.targetLivingArea) { _, _ in resize() }
        .onChange(of: project.storeyCount) { _, _ in resize() }
        .onChange(of: project.houseProportion) { _, _ in resize() }
    }

    /// Hausgröße aus Wohnfläche, Geschossen und Regler ableiten; das Haus bleibt auf dem Grundstück.
    private func resize() {
        let area = SiteRules.footprint(livingArea: project.targetLivingArea, storeys: project.storeyCount)
        guard area > 0 else { return }
        let size = SiteRules.houseSize(area: area, proportion: project.houseProportion)
        var rect = project.houseRect
        rect.size = size
        project.houseRect = SiteRules.clampHouse(rect, plotWidth: project.plotWidth, plotDepth: project.plotDepth)
    }
}
