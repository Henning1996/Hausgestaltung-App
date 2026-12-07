import SwiftData
import SwiftUI

/// „Euer Entwurf“: der gewählte Entwurf mit Haus und Garten, dazu alles, was man daran ändern kann.
struct DesignView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    var hasIdeas: Bool
    var onNewProposals: () -> Void
    var onOwnPlan: () -> Void

    private var plans: [Variant] { project.currentFloorPlans }

    var body: some View {
        List {
            if let plan = project.chosenPlan {
                Section {
                    DesignSketch(project: project, variant: plan)
                        .frame(height: 280)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    NavigationLink(value: HomeRoute.floorPlan(plan)) {
                        Label("Grundriss ansehen und ändern", systemImage: "square.split.bottomrightquarter")
                    }
                    if !(plan.rooms ?? []).isEmpty {
                        NavigationLink(value: HomeRoute.garden(plan)) {
                            Label("Garten & Außen im Detail", systemImage: "leaf")
                        }
                    }
                } header: {
                    Text("„\(plan.name)“")
                } footer: {
                    Text("Im Grundriss ändert ihr Räume, Türen und Fenster. Unter „Garten & Außen“ gibt es weitere Gartenideen mit Pflanzen fürs Münsterland.")
                }
            }
            Section {
                Button(action: onNewProposals) {
                    Label(project.proposalsOutdated ? "Vorschläge neu erstellen" : "Neue Entwürfe erstellen", systemImage: "wand.and.stars")
                }
                if hasIdeas {
                    NavigationLink(value: HomeRoute.proposals(generate: false)) {
                        Label("Bisherige Vorschläge ansehen", systemImage: "square.stack")
                    }
                }
            } footer: {
                if project.proposalsOutdated {
                    Text("Ihr habt Angaben geändert. Die bisherigen Vorschläge passen nicht mehr dazu – euer gewählter Entwurf bleibt unverändert.")
                }
            }
            Section {
                ForEach(plans) { variant in
                    NavigationLink(value: HomeRoute.floorPlan(variant)) {
                        FloorPlanRow(project: project, variant: variant)
                    }
                    .swipeActions(edge: .leading) {
                        Button("Kopie anlegen", systemImage: "plus.square.on.square") {
                            _ = variant.duplicate(named: "\(variant.name) Kopie", in: context)
                        }
                        .tint(.blue)
                    }
                }
                .onDelete { offsets in
                    let current = plans
                    for index in offsets { context.delete(current[index]) }
                }
                Button("Eigenen Grundriss zeichnen", systemImage: "pencil.and.ruler", action: onOwnPlan)
            } header: {
                Text("Alle gespeicherten Entwürfe")
            } footer: {
                Text(plans.isEmpty
                     ? "Hier erscheinen die Vorschläge, die ihr mit „Diesen Entwurf nehmen“ auswählt."
                     : "Der Entwurf mit Stern gilt als euer Entwurf. Den Stern setzt ihr im Grundriss.")
            }
        }
        .navigationTitle("Euer Entwurf")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Grundstück mit Haus und den gespeicherten Außenflächen eines Entwurfs.
struct DesignSketch: View {
    let project: Project
    let variant: Variant

    var body: some View {
        GardenSketch(project: project, variant: variant, areas: (variant.outdoorAreas ?? []).map {
            GardenPlanning.AreaDraft(name: $0.name, kind: $0.kind,
                                     rect: CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth))
        })
    }
}

struct FloorPlanRow: View {
    let project: Project
    let variant: Variant

    var body: some View {
        let costs = project.costs(for: variant)
        let state = CostCalculator.state(total: costs.total, budget: project.budgetTotal, bufferPercent: project.bufferPercent)
        HStack {
            VStack(alignment: .leading) {
                HStack {
                    Text(variant.name).font(.headline)
                    if variant.isFavorite {
                        Image(systemName: "star.fill").foregroundStyle(.yellow).accessibilityLabel("Favorit")
                    }
                }
                Text("\(PromptBuilder.format(costs.livingArea)) m² · \(variant.rooms?.count ?? 0) Räume")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(costs.rangeText)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(state.color)
        }
    }
}

extension Project {
    /// Der Entwurf, der als „eurer“ gilt: der Favorit, sonst der erste gespeicherte.
    var chosenPlan: Variant? {
        let plans = currentFloorPlans
        return plans.first(where: \.isFavorite) ?? plans.first
    }

    /// Macht diesen Entwurf zu „eurem“ (einziger Favorit).
    func choose(_ variant: Variant) {
        for other in variants ?? [] { other.isFavorite = other === variant }
    }
}
