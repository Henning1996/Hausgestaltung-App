import SwiftUI

/// Schritt 6: das Gesamtbudget als eine Zahl.
struct BudgetStepView: View {
    @Bindable var project: Project

    var body: some View {
        Form {
            StepHeader(question: "Wie viel darf alles zusammen kosten?",
                       explanation: "Haus, Außenanlagen und Nebenkosten. Die Aufteilung könnt ihr später unter „Kosten im Detail“ genauer einstellen.")
            Section {
                LabeledNumberField(title: "Budget (€)", value: $project.budgetTotal)
            } footer: {
                Text("Bei jedem Grundriss seht ihr später, ob er ins Budget passt.")
            }
        }
    }
}
