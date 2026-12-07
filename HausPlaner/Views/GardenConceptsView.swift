import SwiftData
import SwiftUI

/// „Garten & Außen“: Wünsche wählen, Konzepte fürs ganze Grundstück erstellen und eines übernehmen.
struct GardenConceptsView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    let variant: Variant

    @State private var model = GardenModel()
    @State private var task: Task<Void, Never>?
    @State private var adopting: GardenConcept?
    @State private var adoptedTitle: String?
    @AppStorage("showAIUsage") private var showAIUsage = false

    private var stored: GardenResponse? { GardenPlanning.stored(for: project) }
    private var problems: [String] { GardenPlanning.problems(for: project, variant: variant) }

    var body: some View {
        List {
            wishesSection
            createSection
            if let stored {
                ForEach(Array(stored.concepts.enumerated()), id: \.offset) { index, concept in
                    conceptSection(concept, number: index + 1)
                }
                if showAIUsage {
                    Section { Text(stored.usage.displayText).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .navigationTitle("Garten & Außen")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear {
            task?.cancel()
            model.cancel()
        }
        .confirmationDialog(
            "Konzept übernehmen?", isPresented: Binding(get: { adopting != nil }, set: { if !$0 { adopting = nil } }),
            titleVisibility: .visible, presenting: adopting
        ) { concept in
            Button("Übernehmen") { adopt(concept) }
            Button("Abbrechen", role: .cancel) {}
        } message: { _ in
            Text("Die bisherigen Außenflächen von „\(variant.name)“ werden ersetzt.")
        }
        .alert("Übernommen", isPresented: Binding(get: { adoptedTitle != nil }, set: { if !$0 { adoptedTitle = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("„\(adoptedTitle ?? "")“ liegt jetzt als Außenflächen in „\(variant.name)“. Die Kosten rechnen damit; die Flächen könnt ihr im Grundriss ändern.")
        }
    }

    // MARK: Wünsche

    private var wishesSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], spacing: 8) {
                ForEach(GardenWish.allCases) { wish in
                    let isOn = project.gardenWishes.contains(wish)
                    Button { toggle(wish) } label: {
                        Text(wish.label)
                            .font(.subheadline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .padding(.horizontal, 6)
                            .background(isOn ? Color.accentColor.opacity(0.15) : Color(.secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(isOn ? Color.accentColor : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .padding(.horizontal, 2)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            Picker("Stil", selection: $project.gardenStyle) {
                ForEach(GardenStyle.allCases) { Text($0.label).tag($0) }
            }
            if project.gardenWishes.contains(.pool) {
                Picker("Pool", selection: $project.poolSize) {
                    ForEach(PoolSize.allCases) { Text($0.label).tag($0) }
                }
            }
            TextField("Sonst noch etwas? (z. B. Hochbeete, Außenküche)", text: $project.gardenNotes, axis: .vertical)
                .lineLimit(1...4)
        } header: {
            Text("Was wünscht ihr euch draußen?")
        } footer: {
            Text("Das Konzept passt zum Grundriss „\(variant.name)“: Die Terrasse kommt an Wohnen oder Essen und zur Sonne.")
        }
    }

    private func toggle(_ wish: GardenWish) {
        var set = project.gardenWishes
        if let index = set.firstIndex(of: wish) { set.remove(at: index) } else { set.append(wish) }
        project.gardenWishes = set
    }

    // MARK: Erstellen

    @ViewBuilder
    private var createSection: some View {
        Section {
            if model.state == .loading {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Die Konzepte entstehen … das dauert bis zu zwei Minuten.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button(action: generate) {
                    HStack(spacing: 8) {
                        Image(systemName: "leaf").accessibilityHidden(true)
                        Text(stored == nil ? "Grundstückskonzepte erstellen" : "Neue Konzepte erstellen")
                    }
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!problems.isEmpty)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            if case .failed(let message) = model.state {
                Label(message, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
            }
            ForEach(problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange) }
        } footer: {
            if stored != nil { Text("Neue Konzepte ersetzen die bisherigen Vorschläge unten.") }
        }
    }

    private func generate() {
        task?.cancel()
        guard let config = AIServerConfig.current else {
            task = Task { await model.generate(project: project, variant: variant) { _, _, _, _ in throw AIServerError.notConfigured } }
            return
        }
        let client = AIServerClient(config: config)
        task = Task {
            await model.generate(project: project, variant: variant) { site, wishes, style, notes in
                try await client.gardenConcepts(site: site, wishes: wishes, style: style, notes: notes, provider: .standard)
            }
        }
    }

    // MARK: Konzept

    private func conceptSection(_ concept: GardenConcept, number: Int) -> some View {
        let areas = GardenPlanning.areas(for: concept, project: project)
        let metrics = concept.result.metrics
        return Section {
            GardenSketch(project: project, variant: variant, areas: areas)
                .frame(height: 300)
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            GardenLegend(areas: areas)
            VStack(alignment: .leading, spacing: 6) {
                Text("Warum so?").font(.subheadline.weight(.semibold))
                Text(concept.idea).font(.subheadline)
            }
            ForEach(concept.result.unplaced, id: \.self) {
                Label("Für „\($0)“ war kein Platz.", systemImage: "exclamationmark.triangle").font(.subheadline).foregroundStyle(.orange)
            }
            ForEach(concept.result.notes, id: \.self) {
                Label($0, systemImage: "info.circle").font(.subheadline).foregroundStyle(.secondary)
            }
            if !concept.plants.isEmpty {
                DisclosureGroup("Pflanzen (\(concept.plants.count))") {
                    ForEach(concept.plants) { plant in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(plant.name) · \(plant.type)").font(.subheadline.weight(.medium))
                            Text("\(plant.location) · \(plant.heightM) m hoch · Pflege: \(plant.care)\(plant.native ? " · heimisch" : "")")
                                .font(.caption).foregroundStyle(.secondary)
                            if !plant.note.isBlank { Text(plant.note).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            if !concept.tips.isEmpty {
                DisclosureGroup("Tipps (\(concept.tips.count))") {
                    ForEach(concept.tips, id: \.self) { Text($0).font(.subheadline) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Außenanlagen \(GardenPlanning.costText(GardenPlanning.cost(of: areas)))")
                    .font(.subheadline.weight(.semibold))
                Label(
                    "Versiegelt \(Int((metrics.sealedShare * 100).rounded())) % (erlaubt \(Int((metrics.maxSealedShare * 100).rounded())) %)",
                    systemImage: metrics.sealedOk ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(metrics.sealedOk ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(.orange))
            }
            Button("Dieses Konzept nehmen") {
                if (variant.outdoorAreas ?? []).isEmpty { adopt(concept) } else { adopting = concept }
            }
            .frame(maxWidth: .infinity)
        } header: {
            Text("Konzept \(number) · \(concept.title)")
        } footer: {
            Text("Grobe Richtwerte ohne Rasen und Pflanzen. Die Pflanzliste ist eine Empfehlung fürs Gespräch mit dem Gärtner; Abstände (z. B. Pool 3 m zur Grenze) bitte mit dem Bebauungsplan abgleichen.")
        }
    }

    private func adopt(_ concept: GardenConcept) {
        GardenPlanning.apply(concept, to: variant, project: project, context: context)
        try? context.save()
        adoptedTitle = concept.title
    }
}

/// Zeichnung des Grundstücks mit Haus, Einfahrt und den Flächen eines Konzepts.
struct GardenSketch: View {
    struct HouseRoom: Equatable {
        var name: String
        var rect: CGRect
    }

    let project: Project
    /// Räume im Erdgeschoss (Meter, Grundstückskoordinaten).
    let rooms: [HouseRoom]
    let areas: [GardenPlanning.AreaDraft]

    init(project: Project, rooms: [HouseRoom], areas: [GardenPlanning.AreaDraft]) {
        self.project = project
        self.rooms = rooms
        self.areas = areas
    }

    init(project: Project, variant: Variant, areas: [GardenPlanning.AreaDraft]) {
        self.init(project: project, rooms: (variant.rooms ?? []).filter { $0.floor == 0 }.map {
            HouseRoom(name: $0.name, rect: CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth))
        }, areas: areas)
    }

    /// Erdgeschoss eines berechneten Grundrisses.
    init(project: Project, layout: PlanLayout, names: [String: String], areas: [GardenPlanning.AreaDraft]) {
        self.init(project: project, rooms: layout.rooms.filter { $0.storey == 0 }.map {
            HouseRoom(name: names[$0.id] ?? $0.id, rect: CGRect(
                x: PlanMapping.meters($0.xMm), y: PlanMapping.meters($0.yMm),
                width: PlanMapping.meters($0.widthMm), height: PlanMapping.meters($0.depthMm)))
        }, areas: areas)
    }

    static let lawn = Color(red: 0.72, green: 0.86, blue: 0.62)

    static func color(_ kind: OutdoorKind, name: String) -> Color {
        if name == "Hecke" { return Color(red: 0.16, green: 0.45, blue: 0.22) }
        return switch kind {
        case .terrace: Color(red: 0.80, green: 0.66, blue: 0.48)
        case .pool: Color(red: 0.35, green: 0.70, blue: 0.90)
        case .bed: Color(red: 0.55, green: 0.40, blue: 0.28)
        case .lawn: Color(red: 0.93, green: 0.82, blue: 0.45)
        case .driveway, .parking, .path: Color(white: 0.70)
        case .carport, .garage, .shed: Color(white: 0.50)
        case .other: Color(white: 0.8)
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let plot = CGSize(width: max(1, project.plotWidth), height: max(1, project.plotDepth))
            let margin: CGFloat = 14
            let s = min((size.width - 2 * margin) / plot.width, (size.height - 2 * margin) / plot.height)
            let t = CGAffineTransform(translationX: (size.width - plot.width * s) / 2, y: (size.height - plot.height * s) / 2)
                .scaledBy(x: s, y: s)
            let plotRect = CGRect(origin: .zero, size: plot).applying(t)
            ctx.fill(Path(plotRect), with: .color(Self.lawn))

            // Straße als Balken an der Straßenseite.
            let street: CGRect = switch project.streetSide {
            case .top: CGRect(x: plotRect.minX, y: plotRect.minY - 8, width: plotRect.width, height: 6)
            case .bottom: CGRect(x: plotRect.minX, y: plotRect.maxY + 2, width: plotRect.width, height: 6)
            case .left: CGRect(x: plotRect.minX - 8, y: plotRect.minY, width: 6, height: plotRect.height)
            case .right: CGRect(x: plotRect.maxX + 2, y: plotRect.minY, width: 6, height: plotRect.height)
            }
            ctx.fill(Path(street), with: .color(Color(white: 0.45)))

            for area in areas {
                let r = area.rect.applying(t)
                ctx.fill(Path(r), with: .color(Self.color(area.kind, name: area.name)))
                if area.name != "Hecke", area.kind != .path {
                    ctx.stroke(Path(r), with: .color(.black.opacity(0.25)), lineWidth: 0.5)
                    label(area.name, in: r, ctx: &ctx)
                }
            }
            for room in rooms {
                let r = room.rect.applying(t)
                // Immer hell mit dunkler Schrift, auch im dunklen Modus.
                ctx.fill(Path(r), with: .color(.white))
                ctx.stroke(Path(r), with: .color(.black), lineWidth: 1)
                label(room.name, in: r, ctx: &ctx)
            }
            ctx.stroke(Path(plotRect), with: .color(.primary.opacity(0.6)), lineWidth: 1)
        }
        .accessibilityElement()
        .accessibilityLabel("Zeichnung des Grundstücks mit " + areas.filter { $0.name != "Hecke" }.map(\.name).joined(separator: ", "))
    }

    private func label(_ text: String, in rect: CGRect, ctx: inout GraphicsContext) {
        guard rect.width > 30, rect.height > 12 else { return }
        let resolved = ctx.resolve(Text(text).font(.system(size: 9)).foregroundStyle(Color.black.opacity(0.8)))
        let needed = resolved.measure(in: CGSize(width: 400, height: 40))
        guard needed.width <= rect.width - 2 else { return }
        ctx.draw(resolved, at: CGPoint(x: rect.midX, y: rect.midY))
    }
}

/// Farben der Zeichnung in Worten.
struct GardenLegend: View {
    let areas: [GardenPlanning.AreaDraft]

    private var entries: [(String, Color)] {
        var seen: [String] = []
        var out: [(String, Color)] = []
        for area in areas {
            let title = area.name == "Hecke" ? "Hecke" : (area.name == "Spielfläche" ? "Spielfläche" : area.kind.label)
            guard !seen.contains(title) else { continue }
            seen.append(title)
            out.append((title, GardenSketch.color(area.kind, name: area.name)))
        }
        return out + [("Rasen/Grün", GardenSketch.lawn)]
    }

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(entries, id: \.0) { title, color in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 12)
                        .overlay(RoundedRectangle(cornerRadius: 2).stroke(.black.opacity(0.2), lineWidth: 0.5))
                    Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .accessibilityHidden(true)
    }
}
