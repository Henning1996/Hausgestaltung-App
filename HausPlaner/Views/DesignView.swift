import SwiftData
import SwiftUI

/// Stufe 3 – „Euer Entwurf“: der eine gewählte Entwurf mit Haus und Garten.
struct DesignView: View {
    @Bindable var project: Project

    var body: some View {
        List {
            if let plan = project.chosenPlan {
                OutdatedPlanNotice(project: project, variant: plan)
                Section {
                    DesignSketch(project: project, variant: plan)
                        .frame(height: 280)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    SketchLegend(variant: plan)
                    NavigationLink(value: HomeRoute.floorPlan(plan)) {
                        Label("Ansehen und ändern", systemImage: "square.split.bottomrightquarter")
                    }
                    NavigationLink(value: HomeRoute.model3D(plan)) {
                        Label("In 3D ansehen", systemImage: "cube")
                    }
                    AIChangeLink(project: project, plan: plan)
                    PlanShareButton(project: project, variant: plan)
                    PlanFacts(project: project, variant: plan)
                } header: {
                    Text("„\(plan.name)“")
                } footer: {
                    Text("Unter „Ansehen und ändern“ ändert ihr Räume, Garten, Türen und Fenster direkt im Bild. Das PDF zeigt Grundriss, Maße, Raumliste und Kosten – zum Beispiel für das Gespräch mit Architektin oder Bank.")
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
            if let first = plans.first {
                OutdatedPlanNotice(project: project, variant: first)
            }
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
                    SketchLegend(variant: plan)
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
                    PlanShareButton(project: project, variant: plan)
                    Button("Aus der Auswahl nehmen", systemImage: "archivebox") {
                        project.archive(plan)
                    }
                } header: {
                    Text("„\(plan.name)“")
                } footer: {
                    Text("„Das wird unser Entwurf“ legt diesen Entwurf als euren fest – ihr könnt ihn danach weiter ändern und die Wahl jederzeit zurücknehmen. Aus der Auswahl genommene Entwürfe liegen im Archiv und lassen sich zurückholen.")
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
Text("In die engere Auswahl passen \(Project.shortlistLimit) Entwürfe, \(plans.count) \(plans.count == 1 ? "ist" : "sind") drin. Ab zwei könnt ihr sie nebeneinander vergleichen.")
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
        VStack(alignment: .leading, spacing: 2) {
            LabeledContent("Wohnfläche", value: "\(PromptBuilder.format(costs.livingArea)) m² · \(variant.rooms?.count ?? 0) Räume")
            if let gap = project.programGap(to: variant) {
                Text(gap).font(.caption).foregroundStyle(.secondary)
            }
        }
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


/// Hinweis über einem Entwurf, wenn die Angaben seit den Vorschlägen geändert wurden.
struct OutdatedPlanNotice: View {
    let project: Project
    let variant: Variant

    var body: some View {
        if project.proposalsOutdated {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Eure Angaben haben sich geändert").font(.subheadline.bold())
                        Text((project.programGap(to: variant).map { "\($0) " } ?? "")
                             + "Dieser Entwurf stammt noch aus den alten Angaben. Neue Vorschläge erstellt ihr auf der Startseite.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
        }
    }
}

/// Erklärt die Farben der Grundstücksskizze – nur für Flächen, die es im Entwurf gibt.
struct SketchLegend: View {
    let variant: Variant

    static func entries(for areas: [(kind: OutdoorKind, name: String)]) -> [(label: String, color: Color)] {
        var seen: Set<String> = []
        var result: [(label: String, color: Color)] = [("Haus", .white), ("Garten", GardenSketch.lawn)]
        for area in areas {
            let label = area.name == "Hecke" ? "Hecke" : area.kind.legendLabel
            guard seen.insert(label).inserted else { continue }
            result.append((label, GardenSketch.color(area.kind, name: area.name)))
        }
        return result
    }

    var body: some View {
        let entries = Self.entries(for: (variant.outdoorAreas ?? []).map { ($0.kind, $0.name) })
        // Umbrechende Zeile: so viele Einträge nebeneinander, wie Platz ist.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(entries, id: \.label) { entry in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(entry.color)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.gray.opacity(0.6), lineWidth: 0.5))
                        .frame(width: 12, height: 12)
                    Text(entry.label)
                }
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Legende: " + entries.map(\.label).joined(separator: ", "))
    }
}

extension OutdoorKind {
    /// Bezeichnung in der Legende; Einfahrt, Stellplatz und Weg teilen sich eine Farbe.
    var legendLabel: String {
        switch self {
        case .terrace: "Terrasse"
        case .pool: "Pool"
        case .bed: "Beet"
        case .lawn: "Rasenfläche"
        case .driveway, .parking, .path: "Einfahrt, Wege"
        case .carport, .garage, .shed: "Carport, Gartenhaus"
        case .other: "Sonstiges"
        }
    }
}

extension Project {
    /// Ein Satz, wenn der Entwurf deutlich vom gewünschten Raumprogramm abweicht (sonst nil).
    /// Zählt wie die Zusammenfassung der Angaben: alle Räume der Liste und die dort genannte Wohnfläche.
    func programGap(to variant: Variant) -> String? {
        let wanted = (programRooms ?? []).count
        guard wanted > 0 else { return nil }
        let area = costs(for: variant).livingArea
        let roomsDiffer = (variant.rooms ?? []).count != wanted
        let areaDiffers = targetLivingArea > 0 && abs(area - targetLivingArea) / targetLivingArea > 0.15
        guard roomsDiffer || areaDiffers else { return nil }
        return "Gewünscht sind \(wanted) Räume mit zusammen \(PromptBuilder.format(targetLivingArea)) m²."
    }
}
