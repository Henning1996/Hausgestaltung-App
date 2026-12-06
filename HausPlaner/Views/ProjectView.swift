import SwiftData
import SwiftUI

/// Übersicht eines Projekts: Projektbrief, Grundstück, Varianten, Budget.
struct ProjectView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project

    var body: some View {
        List {
            Section {
                NavigationLink {
                    BriefView(project: project)
                } label: {
                    Label("Projektbrief", systemImage: "text.book.closed")
                }
                NavigationLink {
                    ProgramView(project: project)
                } label: {
                    Label("Raumprogramm", systemImage: "square.grid.3x3")
                }
                NavigationLink {
                    PlotView(project: project)
                } label: {
                    Label("Grundstück und Lageplan", systemImage: "map")
                }
                NavigationLink {
                    BudgetView(project: project)
                } label: {
                    Label("Budget", systemImage: "eurosign.circle")
                }
            } footer: {
                Text("Der Projektbrief wird bei jeder KI-Anfrage mitgeschickt, damit kein Kontext verloren geht.")
            }

            Section("Varianten") {
                ForEach(project.sortedVariants) { variant in
                    NavigationLink {
                        VariantEditorView(project: project, variant: variant)
                    } label: {
                        VariantRow(project: project, variant: variant)
                    }
                    .swipeActions(edge: .leading) {
                        Button("Duplizieren", systemImage: "plus.square.on.square") {
                            _ = variant.duplicate(named: "\(variant.name) Kopie", in: context)
                        }
                        .tint(.blue)
                    }
                }
                .onDelete { offsets in
                    let variants = project.sortedVariants
                    for index in offsets { context.delete(variants[index]) }
                }
                Button("Neue Variante", systemImage: "plus", action: addVariant)
            }
        }
        .navigationTitle(project.name)
        .toolbar {
            ToolbarItem(placement: .principal) {
                TextField("Projektname", text: $project.name)
                    .font(.headline)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func addVariant() {
        let letter = String(UnicodeScalar(UInt8(65 + min(project.variants?.count ?? 0, 25))))
        let variant = Variant(name: "Variante \(letter)")
        context.insert(variant)
        variant.project = project
    }
}

private struct VariantRow: View {
    let project: Project
    let variant: Variant

    var body: some View {
        let costs = project.costs(for: variant)
        let state = CostCalculator.state(total: costs.total, budget: project.budgetTotal, bufferPercent: project.bufferPercent)
        HStack {
            VStack(alignment: .leading) {
                HStack {
                    Text(variant.name).font(.headline)
                    if variant.isFavorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                }
                Text("\(PromptBuilder.format(costs.livingArea)) m² · \(variant.rooms?.count ?? 0) Räume")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(PromptBuilder.formatEuro(costs.total))
                .monospacedDigit()
                .foregroundStyle(state.color)
        }
    }
}

extension CostCalculator.BudgetState {
    var color: Color {
        switch self {
        case .ok: .green
        case .tight: .orange
        case .over: .red
        }
    }
}
