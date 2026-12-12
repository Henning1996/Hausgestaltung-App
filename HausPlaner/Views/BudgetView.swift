import Charts
import SwiftData
import SwiftUI

struct BudgetView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project

    var body: some View {
        Form {
            breakdownSection
            Section("Rahmen") {
                LabeledNumberField(title: "Gesamtbudget (€)", value: $project.budgetTotal, range: 0...20_000_000)
                LabeledNumberField(title: "Puffer (%)", value: $project.bufferPercent, range: 0...50)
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
        .navigationTitle("Kostenübersicht")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Oben die Gesamtsumme wie im Wireframe, darunter die Posten.
    @ViewBuilder private var breakdownSection: some View {
        let basis = project.costBasis
        let costs = basis.costs
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Geschätzte Gesamtkosten").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Text(CostSummaryBar.format(costs.total)).font(.system(size: 34, weight: .bold)).monospacedDigit()
                Text("Spanne \(PromptBuilder.formatEuro(costs.low)) – \(PromptBuilder.formatEuro(costs.high)) · Richtwert, kein Angebot")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                if project.budgetTotal > 0 {
                    let rest = project.budgetTotal - costs.high
                    Text(rest >= 0 ? "Budget \(PromptBuilder.formatEuro(project.budgetTotal)) · bleibt mindestens \(PromptBuilder.formatEuro(abs(rest))) übrig"
                                   : "Budget \(PromptBuilder.formatEuro(project.budgetTotal)) · im ungünstigen Fall fehlen \(PromptBuilder.formatEuro(abs(rest)))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(rest >= 0 ? Theme.accent : Color.red)
                        .padding(.top, 2)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.accent))
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .accessibilityElement(children: .combine)
        }
        Section {
            ForEach(BudgetCategory.allCases.filter { (costs.byCategory[$0] ?? 0) > 0 }) { category in
                HStack {
                    Text(category.label).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text(PromptBuilder.formatEuro(Self.rounded(costs.byCategory[category] ?? 0)))
                        .font(.system(size: 15, weight: .bold)).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("So setzt sich die Schätzung zusammen")
        } footer: {
            Text("\(basis.note) Die Spanne reicht von 10 % darunter bis 15 % darüber, weil in dieser frühen Phase noch vieles offen ist.")
        }
    }

    private static func rounded(_ value: Double) -> Double { (value / 1000).rounded() * 1000 }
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
