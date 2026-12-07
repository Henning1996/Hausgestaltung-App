import SwiftData
import SwiftUI

/// Stufe 3 – „Euer Entwurf“: der eine gewählte Entwurf mit Haus und Garten.
struct DesignView: View {
    @Bindable var project: Project

    var body: some View {
        List {
            if let plan = project.chosenPlan {
                Section {
                    DesignSketch(project: project, variant: plan)
                        .frame(height: 280)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    NavigationLink(value: HomeRoute.floorPlan(plan)) {
                        Label("Ansehen und ändern", systemImage: "square.split.bottomrightquarter")
                    }
                    NavigationLink(value: HomeRoute.model3D(plan)) {
                        Label("In 3D ansehen", systemImage: "cube")
                    }
                    AIChangeLink(project: project, plan: plan)
                    PlanFacts(project: project, variant: plan)
                } header: {
                    Text("„\(plan.name)“")
                } footer: {
                    Text("Im Bild ändert ihr Räume, Garten, Türen und Fenster.")
                }
                Section {
                    Button("Zurück in die engere Auswahl", systemImage: "arrow.uturn.backward") {
                        project.returnToShortlist(plan)
                    }
                    .disabled(project.shortlistIsFull)
                } footer: {
                    Text(project.shortlistIsFull
                         ? "Die engere Auswahl ist voll. Legt dort zuerst einen Entwurf ins Archiv."
                         : "Wenn ihr doch noch vergleichen wollt.")
                }
            } else {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "house").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("Noch kein Entwurf gewählt").font(.headline)
                        Text("In der engeren Auswahl legt ihr fest, welcher Entwurf eurer wird.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    NavigationLink(value: HomeRoute.shortlist) {
                        Label("Zur engeren Auswahl", systemImage: "rectangle.split.3x1")
                    }
                }
            }
        }
        .navigationTitle("Euer Entwurf")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Stufe 2 – „Engere Auswahl“: höchstens drei Entwürfe zum Anpassen, Vergleichen und Wählen.
struct ShortlistView: View {
    @Bindable var project: Project
    var onOwnPlan: () -> Void
    /// Nach „Das wird unser Entwurf“.
    var onChosen: () -> Void

    private var hasIdeas: Bool { !(project.ideas ?? []).isEmpty }

    var body: some View {
        let plans = project.shortlist
        List {
            if plans.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Image(systemName: "rectangle.split.3x1").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("Noch nichts in der engeren Auswahl").font(.headline)
                        Text("Nehmt aus den Vorschlägen bis zu drei Entwürfe hierher. Hier passt ihr sie an und vergleicht sie.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                }
            }
            ForEach(plans) { plan in
                Section {
                    DesignSketch(project: project, variant: plan)
                        .frame(height: 220)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    PlanFacts(project: project, variant: plan)
                    NavigationLink(value: HomeRoute.floorPlan(plan)) {
                        Label("Ansehen und ändern", systemImage: "square.split.bottomrightquarter")
                    }
                    NavigationLink(value: HomeRoute.model3D(plan)) {
                        Label("In 3D ansehen", systemImage: "cube")
                    }
                    AIChangeLink(project: project, plan: plan)
                    Button("Das wird unser Entwurf", systemImage: "checkmark.circle") {
                        project.choose(plan)
                        onChosen()
                    }
                    Button("Ins Archiv", systemImage: "archivebox", role: .destructive) {
                        project.archive(plan)
                    }
                } header: {
                    Text("„\(plan.name)“")
                }
            }
            Section {
                if plans.count >= 2 {
                    NavigationLink(value: HomeRoute.compare) {
                        Label("Entwürfe vergleichen", systemImage: "rectangle.split.3x1")
                    }
                }
                if hasIdeas {
                    NavigationLink(value: HomeRoute.proposals(generate: false)) {
                        Label("Vorschläge ansehen", systemImage: "square.stack")
                    }
                }
                Button("Eigenen Entwurf zeichnen", systemImage: "pencil.and.ruler", action: onOwnPlan)
                    .disabled(project.shortlistIsFull)
                if !project.archivedPlans.isEmpty {
                    NavigationLink(value: HomeRoute.archive) {
                        Label("Archiv (\(project.archivedPlans.count))", systemImage: "archivebox")
                    }
                }
            } footer: {
                Text("\(plans.count) von \(Project.shortlistLimit) Plätzen belegt.")
            }
        }
        .navigationTitle("Engere Auswahl")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// „Mit KI ändern“: größere Wünsche in Worten, mit Vorher-Nachher. Nur für Entwürfe aus einem Vorschlag.
struct AIChangeLink: View {
    let project: Project
    let plan: Variant

    var body: some View {
        if let idea = project.sourceIdea(of: plan) {
            NavigationLink {
                RefineView(idea: idea, project: project, replacing: plan)
            } label: {
                Label("Mit KI ändern", systemImage: "wand.and.stars")
            }
        }
    }
}

/// Fläche, Kosten und Wünsche eines Entwurfs in wenigen Zeilen.
struct PlanFacts: View {
    let project: Project
    let variant: Variant

    var body: some View {
        let costs = project.costs(for: variant)
        LabeledContent("Wohnfläche", value: "\(PromptBuilder.format(costs.livingArea)) m² · \(variant.rooms?.count ?? 0) Räume")
            .font(.subheadline)
        CostLine(project: project, costs: costs)
        if !variant.wishResults.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                WishSummary(results: variant.wishResults)
                Text("Stand beim Vorschlag – eigene Änderungen sind hier nicht eingerechnet.")
                    .font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}

/// Die Entwürfe der engeren Auswahl nebeneinander.
struct CompareView: View {
    @Bindable var project: Project
    var onChosen: () -> Void

    var body: some View {
        let plans = project.shortlist
        let costs = plans.map { project.costs(for: $0) }
        let wishes = plans.map { WishSummary.counts($0.wishResults) }
        let cheapest = costs.map(\.total).min()
        let mostWishes = wishes.map(\.met).max()
        ScrollView([.horizontal, .vertical]) {
            Grid(alignment: .topLeading, horizontalSpacing: 14, verticalSpacing: 12) {
                GridRow {
                    ForEach(plans) { plan in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(plan.name).font(.headline).lineLimit(2)
                            DesignSketch(project: project, variant: plan).frame(height: 190)
                        }
                        .frame(width: columnWidth, alignment: .leading)
                    }
                }
                row("Wohnfläche", plans.indices.map { ("\(PromptBuilder.format(costs[$0].livingArea)) m²", false) })
                row("Räume", plans.map { ("\($0.rooms?.count ?? 0)", false) })
                row("Kosten", plans.indices.map { (costs[$0].rangeText, plans.count > 1 && costs[$0].total == cheapest) })
                row("Befestigte Fläche", plans.indices.map { ("\(PromptBuilder.format(costs[$0].sealedArea)) m²", false) })
                row("Wünsche erfüllt", plans.indices.map {
                    wishes[$0].total == 0 ? ("–", false) : ("\(wishes[$0].met) von \(wishes[$0].total)", plans.count > 1 && wishes[$0].met == mostWishes)
                })
                GridRow {
                    ForEach(plans) { plan in
                        let open = plan.wishResults.filter { $0.met == false }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Offen").font(.caption).foregroundStyle(.secondary)
                            if open.isEmpty {
                                Text("–").font(.subheadline)
                            }
                            ForEach(open) { wish in
                                Label(wish.label, systemImage: "xmark.circle")
                                    .font(.footnote)
                                    .foregroundStyle(wish.must ? AnyShapeStyle(.red) : AnyShapeStyle(.orange))
                            }
                        }
                        .frame(width: columnWidth, alignment: .leading)
                    }
                }
                GridRow {
                    ForEach(plans) { plan in
                        VStack(spacing: 8) {
                            NavigationLink(value: HomeRoute.floorPlan(plan)) {
                                Text("Ansehen und ändern").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            Button {
                                project.choose(plan)
                                onChosen()
                            } label: {
                                Text("Das wird unser Entwurf").frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .font(.footnote)
                        .frame(width: columnWidth)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Vergleich")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Eine Zeile mit einem Wert je Entwurf; der beste Wert ist grün.
    /// Zwei Entwürfe passen nebeneinander auf ein iPhone; bei dreien wird seitlich gewischt.
    private var columnWidth: CGFloat { 158 }

    private func row(_ title: String, _ values: [(text: String, best: Bool)]) -> some View {
        GridRow {
            ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.caption).foregroundStyle(.secondary)
                    Text(value.text)
                        .font(.subheadline.weight(value.best ? .bold : .regular))
                        .monospacedDigit()
                        .foregroundStyle(value.best ? AnyShapeStyle(.green) : AnyShapeStyle(Color.primary))
                }
                .frame(width: columnWidth, alignment: .leading)
            }
        }
    }
}

/// Archiv: verworfene Entwürfe, nur zum Ansehen. Zurückholen oder endgültig löschen.
struct ArchiveView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    @State private var deleting: Variant?

    var body: some View {
        List {
            ForEach(project.archivedPlans) { plan in
                Section {
                    DesignSketch(project: project, variant: plan)
                        .frame(height: 180)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    FloorPlanRow(project: project, variant: plan)
                    Button("Zurück in die engere Auswahl", systemImage: "arrow.uturn.backward") {
                        project.addToShortlist(plan)
                    }
                    .disabled(project.shortlistIsFull)
                    Button("Endgültig löschen", systemImage: "trash", role: .destructive) { deleting = plan }
                }
            }
        }
        .overlay {
            if project.archivedPlans.isEmpty {
                ContentUnavailableView("Das Archiv ist leer", systemImage: "archivebox",
                                       description: Text("Hier landen Entwürfe, die ihr aus der engeren Auswahl nehmt."))
            }
        }
        .navigationTitle("Archiv")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Entwurf endgültig löschen?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { plan in
            Button("Löschen", role: .destructive) {
                project.variants?.removeAll { $0 === plan }
                context.delete(plan)
            }
            Button("Abbrechen", role: .cancel) {}
        } message: { plan in
            Text("„\(plan.name)“ lässt sich danach nicht wiederherstellen.")
        }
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
                Text(variant.name).font(.headline)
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

