import Charts
import SwiftData
import SwiftUI

struct BudgetView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project

    var body: some View {
        Form {
            Section("Rahmen") {
                LabeledNumberField(title: "Gesamtbudget (€)", value: $project.budgetTotal)
                LabeledNumberField(title: "Puffer (%)", value: $project.bufferPercent)
            }

            Section {
                Picker("Region", selection: $project.costRegion) {
                    ForEach(CostRegion.all, id: \.name) { Text($0.name).tag($0.name) }
                }
                .disabled(project.houseCostIsManual)
                Toggle("Eigenen Wert verwenden", isOn: $project.houseCostIsManual)
                if project.houseCostIsManual {
                    LabeledNumberField(title: "Baukosten Haus (€/m²)", value: $project.houseCostPerSquareMeter)
                } else {
                    LabeledContent("Baukosten Haus", value: "\(PromptBuilder.format(project.effectiveHouseCost)) € je m²")
                }
            } header: {
                Text("Baukosten")
            } footer: {
                Text("Richtwert: \(CostRegion.source). Er stammt aus dem geförderten Mietwohnungsbau und ist für ein Einfamilienhaus nur ein Anhaltswert – mit einem Angebot eures Bauunternehmens ersetzt ihr ihn durch den eigenen Wert. Solange nichts Genaues geplant ist, rechnet die App pauschal 15 % Baunebenkosten und 8 % Außenanlagen dazu; jede Ecke über vier macht das Haus 1 % teurer. Ohne Grundstück.")
            }

            Section {
                ForEach(BudgetCategory.allCases) { category in
                    Toggle(category.label, isOn: Binding(
                        get: { project.enabledCategories.contains(category) },
                        set: { isOn in
                            var set = project.enabledCategories
                            if isOn { set.insert(category) } else { set.remove(category) }
                            project.enabledCategories = set
                        }
                    ))
                }
            } header: {
                Text("Was zählt ins Budget?")
            }

            Section("Grundrisse im Vergleich") {
                let rows = project.currentFloorPlans.map { VariantCost(name: $0.name, total: project.costs(for: $0).total) }
                if rows.isEmpty {
                    Text("Noch keine Grundrisse.").foregroundStyle(.secondary)
                } else {
                    Chart {
                        ForEach(rows) { row in
                            BarMark(x: .value("Kosten", row.total), y: .value("Grundriss", row.name))
                        }
                        RuleMark(x: .value("Budget", project.budgetTotal))
                            .foregroundStyle(.red)
                            .annotation(position: .top, alignment: .trailing) {
                                Text("Budget").font(.caption2).foregroundStyle(.red)
                            }
                    }
                    .frame(height: CGFloat(rows.count) * 44 + 40)
                }
            }

            Section {
                ForEach(project.costItems ?? []) { item in
                    CostItemRow(item: item)
                }
                .onDelete { offsets in
                    let items = project.costItems ?? []
                    for index in offsets { context.delete(items[index]) }
                }
                Button("Position hinzufügen", systemImage: "plus") {
                    let item = CostItem(title: "Neue Position", amount: 0, category: .sideCosts)
                    context.insert(item)
                    item.project = project
                }
            } header: {
                Text("Eigene Positionen")
            } footer: {
                Text("Zum Beispiel Grundstückspreis, Notar, Grunderwerbsteuer, Hausanschlüsse oder ein Angebot für den Carport.")
            }
        }
        .navigationTitle("Kosten im Detail")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct VariantCost: Identifiable {
    let name: String
    let total: Double
    var id: String { name }
}

private struct CostItemRow: View {
    @Bindable var item: CostItem

    var body: some View {
        VStack(alignment: .leading) {
            TextField("Bezeichnung", text: $item.title)
            HStack {
                TextField("Betrag", value: $item.amount, format: .currency(code: "EUR"))
                    .keyboardType(.decimalPad)
                Picker("Kategorie", selection: Binding(get: { item.category }, set: { item.category = $0 })) {
                    ForEach(BudgetCategory.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
                Picker("Status", selection: Binding(get: { item.status }, set: { item.status = $0 })) {
                    ForEach(CostStatus.allCases) { Text($0.label).tag($0) }
                }
                .labelsHidden()
            }
        }
    }
}
