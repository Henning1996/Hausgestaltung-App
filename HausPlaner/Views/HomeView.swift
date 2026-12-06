import SwiftData
import SwiftUI

/// Ziele innerhalb von „Mein Haus“.
enum HomeRoute: Hashable {
    /// Vorschläge; `true` = sofort neue erstellen.
    case proposals(generate: Bool)
    case quickProposals
    case floorPlan(Variant)
    case garden(Variant)
    case costs
    case advanced
}

/// Startseite: Zeichnung, ein großer Knopf, Stand der Angaben und die eigenen Grundrisse.
struct HomeView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    /// Zu einem anderen gespeicherten Projekt wechseln (aus „Erweitert“).
    var onSwitch: (Project) -> Void = { _ in }

    @State private var path = NavigationPath()
    @State private var showGuide = false
    @State private var sheetStep: GuideStep?
    @State private var notice: String?
    @State private var pendingProposals = false

    private var serverReady: Bool { AIServerConfig.current != nil }
    private var hasRooms: Bool { !(project.programRooms ?? []).isEmpty }
    private var hasIdeas: Bool { !(project.ideas ?? []).isEmpty }

    /// Kosten des Favoriten bzw. ersten Grundrisses; ohne Grundriss aus der gewünschten Wohnfläche.
    private var homeCosts: (title: String, costs: CostCalculator.Result) {
        let plans = project.currentFloorPlans
        if let plan = plans.first(where: \.isFavorite) ?? plans.first {
            return ("Kosten „\(plan.name)“", project.costs(for: plan))
        }
        return ("Kosten", project.estimate(roomAreas: [max(0, project.targetLivingArea)]))
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    SiteSketch(project: project, height: 220)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    CostLine(project: project, costs: homeCosts.costs, title: homeCosts.title)
                } footer: {
                    Text("Grobe Schätzung mit dem Richtwert für \(project.houseCostIsManual ? "euren eigenen Wert" : project.costRegion) (\(PromptBuilder.format(project.effectiveHouseCost)) € je m²), ohne Grundstück. Genauer wird es unter „Kosten im Detail“.")
                }
                proposalsSection
                stepsSection
                plansSection
                gardenSection
                Section {
                    NavigationLink(value: HomeRoute.costs) { Label("Kosten im Detail", systemImage: "eurosign.circle") }
                    NavigationLink(value: HomeRoute.advanced) { Label("Erweitert", systemImage: "slider.horizontal.3") }
                    Button { showGuide = true } label: { Label("Einführung nochmal ansehen", systemImage: "questionmark.circle") }
                } footer: {
                    Text(versionLabel).frame(maxWidth: .infinity).padding(.top, 8)
                }
            }
            .navigationTitle(project.name.isBlank ? "Mein Haus" : project.name)
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .proposals(let generate):
                    IdeasView(project: project, startWith: generate ? "" : nil) { path = NavigationPath() }
                case .quickProposals:
                    CandidatesView(project: project) { path = NavigationPath() }
                case .floorPlan(let variant):
                    VariantEditorView(project: project, variant: variant)
                case .garden(let variant):
                    GardenConceptsView(project: project, variant: variant)
                case .costs:
                    BudgetView(project: project)
                case .advanced:
                    AdvancedView(project: project, onSwitch: onSwitch)
                }
            }
        }
        .onAppear { if project.needsGuide { showGuide = true } }
        .fullScreenCover(isPresented: $showGuide, onDismiss: {
            if pendingProposals {
                pendingProposals = false
                startProposals()
            }
        }) {
            GuideView(project: project) { start in
                pendingProposals = start
                showGuide = false
            }
        }
        .sheet(item: $sheetStep) { StepSheet(step: $0, project: project) }
        .alert("Das geht noch nicht", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
    }

    // MARK: Vorschläge

    private var proposalsSection: some View {
        Section {
            ShapeChooser(project: project)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            Button(action: startProposals) {
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "wand.and.stars").accessibilityHidden(true)
                        Text("Grundriss-Vorschläge erstellen")
                    }
                    .font(.headline)
                    if let hint = proposalsHint {
                        Text(hint).font(.caption)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            if hasIdeas {
                NavigationLink(value: HomeRoute.proposals(generate: false)) {
                    Label("Bisherige Vorschläge ansehen", systemImage: "square.stack")
                }
            }
        } footer: {
            Text("Aus euren Angaben entstehen mehrere unterschiedliche Grundrisse zum Vergleichen. Das dauert etwa eine Minute.")
        }
    }

    private var proposalsHint: String? {
        if !hasRooms { return "Zuerst Räume anlegen" }
        if !serverReady { return "Der KI-Server ist nicht eingerichtet" }
        return nil
    }

    private func startProposals() {
        guard hasRooms else {
            sheetStep = .rooms
            return
        }
        let problems = PlanMapping.programProblems(for: project)
        guard problems.isEmpty else {
            notice = problems.joined(separator: "\n")
            return
        }
        guard serverReady else {
            notice = AIServerError.notConfigured.localizedDescription
            return
        }
        path.append(HomeRoute.proposals(generate: true))
    }

    // MARK: Angaben

    private var stepsSection: some View {
        Section("Eure Angaben") {
            ForEach(GuideStep.allCases) { step in
                let status = project.status(of: step)
                Button { sheetStep = step } label: {
                    HStack(spacing: 12) {
                        statusIcon(status)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.title).foregroundStyle(Color.primary)
                            Text(status.text)
                                .font(.subheadline)
                                .foregroundStyle(isProblem(status) ? AnyShapeStyle(.orange) : AnyShapeStyle(Color.secondary))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
                .accessibilityLabel("\(step.title): \(statusWord(status)), \(status.text)")
                .accessibilityHint("Öffnet diesen Schritt zum Ändern")
            }
        }
    }

    private func isProblem(_ status: StepStatus) -> Bool {
        if case .problem = status { return true }
        return false
    }

    private func statusWord(_ status: StepStatus) -> String {
        switch status {
        case .done: "erledigt"
        case .open: "noch offen"
        case .problem: "passt nicht"
        }
    }

    @ViewBuilder
    private func statusIcon(_ status: StepStatus) -> some View {
        switch status {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .open: Image(systemName: "circle").foregroundStyle(.secondary)
        case .problem: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }

    // MARK: Grundrisse

    private var plansSection: some View {
        Section {
            let plans = project.currentFloorPlans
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
                for index in offsets { context.delete(plans[index]) }
            }
            Button("Eigenen Grundriss zeichnen", systemImage: "pencil.and.ruler", action: addOwnPlan)
        } header: {
            Text("Meine Grundrisse")
        } footer: {
            if project.currentFloorPlans.isEmpty {
                Text("Hier erscheinen die Vorschläge, die ihr mit „Diesen Grundriss nehmen“ auswählt.")
            }
        }
    }

    // MARK: Garten & Außen

    private var gardenSection: some View {
        Section {
            Button(action: openGarden) {
                Label("Garten & Außen planen", systemImage: "leaf")
            }
        } footer: {
            Text("Terrasse, Pool, Beete und Hecken als stimmiges Konzept fürs ganze Grundstück – passend zu eurem Grundriss, mit Pflanzen fürs Münsterland.")
        }
    }

    private func openGarden() {
        let plans = project.currentFloorPlans.filter { !($0.rooms ?? []).isEmpty }
        guard let plan = plans.first(where: \.isFavorite) ?? plans.first else {
            notice = "Zuerst einen Grundriss wählen – dann passt die Terrasse zum Wohnzimmer."
            return
        }
        path.append(HomeRoute.garden(plan))
    }

    private func addOwnPlan() {
        let variant = Variant(name: "Eigener Grundriss")
        context.insert(variant)
        variant.project = project
        path.append(HomeRoute.floorPlan(variant))
    }

    private var versionLabel: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "HausPlaner \(version) (\(build)) · Testversion"
    }
}

/// Mehrfachauswahl der Hausform; nichts gewählt = die KI entscheidet passend zum Budget.
private struct ShapeChooser: View {
    @Bindable var project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Welche Hausformen wollt ihr sehen?").font(.subheadline.weight(.semibold)).padding(.horizontal, 4)
            HStack(spacing: 8) {
                ForEach(HouseShape.allCases) { shape in
                    let isOn = project.preferredShapes.contains(shape)
                    Button { toggle(shape) } label: {
                        VStack(spacing: 6) {
                            ShapeIcon(shape: shape)
                                .stroke(isOn ? Color.accentColor : Color.secondary, lineWidth: 2)
                                .frame(width: 34, height: 28)
                            Text(shape.label).font(.caption)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(isOn ? Color.accentColor.opacity(0.15) : Color(.secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(isOn ? Color.accentColor : .clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(shape.label)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            Text(hint).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
    }

    private var hint: String {
        let chosen = project.preferredShapes
        if chosen.isEmpty { return "Nichts gewählt: Die Form richtet sich nach eurem Budget." }
        if chosen == [.rectangle] { return "Rechtecke sind am günstigsten zu bauen." }
        return "Die Vorschläge verteilen sich auf eure Auswahl. Jede Ecke mehr kostet – das seht ihr an der Kostenzeile."
    }

    private func toggle(_ shape: HouseShape) {
        var set = project.preferredShapes
        if let index = set.firstIndex(of: shape) { set.remove(at: index) } else { set.append(shape) }
        project.preferredShapes = set
    }
}

/// Umriss der Hausform als kleines Symbol.
private struct ShapeIcon: Shape {
    let shape: HouseShape

    func path(in r: CGRect) -> Path {
        let x = { (f: CGFloat) in r.minX + r.width * f }, y = { (f: CGFloat) in r.minY + r.height * f }
        let points: [(CGFloat, CGFloat)] = switch shape {
        case .rectangle: [(0, 0), (1, 0), (1, 1), (0, 1)]
        case .l: [(0, 0), (0.5, 0), (0.5, 0.5), (1, 0.5), (1, 1), (0, 1)]
        case .u: [(0, 0), (0.33, 0), (0.33, 0.5), (0.67, 0.5), (0.67, 0), (1, 0), (1, 1), (0, 1)]
        }
        var path = Path()
        path.move(to: CGPoint(x: x(points[0].0), y: y(points[0].1)))
        for p in points.dropFirst() { path.addLine(to: CGPoint(x: x(p.0), y: y(p.1))) }
        path.closeSubpath()
        return path
    }
}

private struct FloorPlanRow: View {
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

extension CostCalculator.BudgetState {
    var color: Color {
        switch self {
        case .ok: .green
        case .tight: .orange
        case .over: .red
        }
    }
}
