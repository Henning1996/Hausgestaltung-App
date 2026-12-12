import SwiftData
import SwiftUI

/// Ziele innerhalb von „Mein Haus“.
enum HomeRoute: Hashable {
    case answers
    case design
    /// Vorschläge; `true` = sofort neue erstellen.
    case proposals(generate: Bool)
    case shortlist
    case compare
    case archive
    case floorPlan(Variant)
    case model3D(Variant)
    case garden(Variant)
    case costs
    case advanced
}

/// Startseite: Eure Angaben, der nächste Schritt, die drei Stufen zum Entwurf, Kosten.
struct HomeView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    /// Zu einem anderen gespeicherten Projekt wechseln (aus „Erweitert“).
    var onSwitch: (Project) -> Void = { _ in }

    @State private var path = NavigationPath()
    @State private var showGuide = false
    @State private var notice: String?
    @State private var pendingProposals = false
    @State private var offerSketch = false
    @State private var showSketch = false
    @State private var showSketchStep = false
    @State private var launchAfterSketch = false

    private var serverReady: Bool { AIServerConfig.current != nil }
    private var hasRooms: Bool { !(project.programRooms ?? []).isEmpty }
    private var hasIdeas: Bool { !(project.ideas ?? []).isEmpty }


    /// Der Grundriss, den die Startseite zeigt: der gewählte Entwurf, sonst der erste aus der engeren Auswahl.
    private var shownPlan: Variant? { project.chosenPlan ?? project.shortlist.first }

    @State private var openStep: FlowStep?

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let plan = shownPlan {
                    PlanHomeScreen(project: project, variant: plan, menu: { menuItems },
                                   onEdit: { path.append(HomeRoute.floorPlan(plan)) },
                                   onWhole3D: { path.append(HomeRoute.model3D(plan)) },
                                   onCosts: { path.append(HomeRoute.costs) })
                } else {
                    startScreen
                }
            }
            .navigationDestination(for: HomeRoute.self) { route in
                switch route {
                case .answers:
                    AnswersView(project: project) {
                        project.interviewPosition = ""
                        showGuide = true
                    }
                case .design:
                    DesignView(project: project)
                case .proposals(let generate):
                    IdeasView(project: project, startWith: generate ? "" : nil) { path = NavigationPath([HomeRoute.shortlist]) }
                case .shortlist:
                    ShortlistView(project: project, onOwnPlan: addOwnPlan) { path = NavigationPath() }
                case .compare:
                    CompareView(project: project) { path = NavigationPath() }
                case .archive:
                    ArchiveView(project: project)
                case .floorPlan(let variant):
                    VariantEditorView(project: project, variant: variant)
                case .model3D(let variant):
                    House3DView(project: project, variant: variant)
                case .garden(let variant):
                    GardenConceptsView(project: project, variant: variant)
                case .costs:
                    BudgetView(project: project)
                case .advanced:
                    AdvancedView(project: project, onSwitch: onSwitch)
                }
            }
        }
        .tint(Theme.accent)
        .onAppear {
            project.migrateStages(context: context)
            if project.needsGuide { showGuide = true }
        }
        .fullScreenCover(isPresented: $showGuide, onDismiss: {
            if pendingProposals {
                pendingProposals = false
                startProposals()
            }
        }) {
            PlanFlowView(project: project) { start in
                pendingProposals = start
                showGuide = false
            }
        }
        .fullScreenCover(item: $openStep) { step in
            PlanFlowView(project: project, start: step, single: true) { _ in openStep = nil }
        }
        .confirmationDialog("Wollt ihr die Räume erst grob anordnen?", isPresented: $offerSketch, titleVisibility: .visible) {
            Button("Skizze öffnen") { showSketch = true }
            Button("Ohne Skizze erstellen") { launchProposals() }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Freiwillig: In der Skizze schiebt ihr die Räume grob dorthin, wo ihr sie haben wollt. Ohne Skizze verteilt die App sie selbst.")
        }
        .sheet(isPresented: $showSketchStep) { StepSheet(step: .sketch, project: project) }
        .sheet(isPresented: $showSketch, onDismiss: {
            if launchAfterSketch {
                launchAfterSketch = false
                launchProposals()
            }
        }) {
            SketchOfferSheet(project: project) {
                launchAfterSketch = true
                showSketch = false
            }
        }
        .alert("Das geht noch nicht", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
    }

    // MARK: Menü

    /// Alles, was nicht auf den Grundriss-Bildschirm passt.
    @ViewBuilder
    private var menuItems: some View {
        Section {
            Button("Eure Angaben", systemImage: "list.bullet.clipboard") { path.append(HomeRoute.answers) }
            Button("Kostenübersicht", systemImage: "eurosign.circle") { path.append(HomeRoute.costs) }
        }
        Section {
            if hasIdeas {
                Button("Vorschläge ansehen", systemImage: "square.stack") { path.append(HomeRoute.proposals(generate: false)) }
            }
            Button(project.proposalsOutdated ? "Vorschläge neu erstellen" : "Neue Vorschläge erstellen", systemImage: "wand.and.stars",
                   action: startProposals)
            Button("Engere Auswahl (\(project.shortlist.count) von \(Project.shortlistLimit))", systemImage: "rectangle.split.3x1") {
                path.append(HomeRoute.shortlist)
            }
            Button("Euer Entwurf: Garten, KI, PDF", systemImage: "house") { path.append(HomeRoute.design) }
            if hasRooms {
                Button("Räume grob anordnen (Skizze)", systemImage: "square.grid.3x3") { showSketchStep = true }
            }
        }
        Section {
            Button("Erweitert", systemImage: "slider.horizontal.3") { path.append(HomeRoute.advanced) }
        }
        Section(versionLabel) {}
    }

    // MARK: Start ohne Grundriss

    /// Startseite, solange es noch keinen Grundriss gibt: die vier Schritte und der nächste Schritt.
    private var startScreen: some View {
        let step = project.nextStep
        return VStack(spacing: 0) {
            HStack {
                Spacer()
                Menu { menuItems } label: {
                    Image(systemName: "line.3.horizontal")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Menü")
            }
            .padding(.horizontal, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ScreenTitle(title: project.name.isBlank ? "Mein Haus" : project.name,
                                subtitle: hasIdeas ? "Eure Vorschläge sind da. Nehmt bis zu drei in die engere Auswahl und wählt euren Entwurf."
                                                   : "Vier Schritte bis zum ersten Grundriss. Tippt einen an, um ihn zu ändern.")
                    VStack(spacing: 0) {
                        ForEach(FlowStep.allCases) { flowStep in
                            Button { openStep = flowStep } label: {
                                HStack(spacing: 12) {
                                    Text("\(flowStep.rawValue)")
                                        .font(.system(size: 13, weight: .bold))
                                        .foregroundStyle(Theme.onInk)
                                        .frame(width: 26, height: 26)
                                        .background(Theme.ink, in: Circle())
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(flowStep.title).font(.system(size: 15, weight: .semibold))
                                        Text(flowStep.summary(project: project)).font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                                }
                                .frame(minHeight: 60)
                                .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Öffnet diesen Schritt zum Ändern")
                        }
                    }
                    .padding(.top, 14)
                    if hasIdeas {
                        VStack(spacing: 10) {
                            Button("Vorschläge ansehen") { path.append(HomeRoute.proposals(generate: false)) }.buttonStyle(.outline)
                            Button("Engere Auswahl (\(project.shortlist.count) von \(Project.shortlistLimit))") { path.append(HomeRoute.shortlist) }
                                .buttonStyle(.outline)
                        }
                        .padding(.top, 18)
                    }
                    if project.proposalsOutdated && hasIdeas {
                        HintBox(lead: "Angaben geändert:", text: "Die bisherigen Vorschläge passen nicht mehr dazu. Erstellt neue, eure engere Auswahl bleibt erhalten.")
                            .boxed()
                            .padding(.top, 14)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: 12) {
                Button { path.append(HomeRoute.costs) } label: {
                    CostSummaryBar(total: flowCost(project), note: "Details")
                }
                .buttonStyle(.plain)
                .accessibilityHint("Öffnet die Kostenübersicht")
                Button { perform(step) } label: {
                    Text(step == .createProposals ? "Grundriss generieren" : step.title)
                }
                .buttonStyle(.primary)
                if let hint = proposalsHint(for: step) {
                    Text(hint).font(.system(size: 12)).foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: 640)
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
    }

    private func perform(_ step: NextStep) {
        switch step {
        case .answerQuestions: showGuide = true
        case .createProposals, .renewProposals: startProposals()
        case .pickFavourites: path.append(HomeRoute.proposals(generate: false))
        case .compareAndChoose: path.append(HomeRoute.shortlist)
        case .refineDesign: path.append(HomeRoute.design)
        }
    }

    private func proposalsHint(for step: NextStep) -> String? {
        guard step == .createProposals || step == .renewProposals else { return nil }
        return proposalsHint
    }

    private var proposalsHint: String? {
        if !hasRooms { return "Zuerst die vier Schritte durchgehen" }
        if !serverReady { return "Der KI-Server ist nicht eingerichtet" }
        return nil
    }

    private func startProposals() {
        guard hasRooms else {
            showGuide = true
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
        if shouldOfferSketch {
            project.sketchOfferSeen = true
            offerSketch = true
            return
        }
        launchProposals()
    }

    /// Die Skizze wird einmal angeboten: vor den ersten Vorschlägen, solange noch nichts gelegt ist und es eine Diele gibt.
    private var shouldOfferSketch: Bool {
        !hasIdeas && project.sketchOfferSeen != true && project.sketch.docks.isEmpty
            && PlanMapping.groundSketchRooms(for: project) != nil
    }

    private func launchProposals() {
        project.proposalsOutdated = false
        path.append(HomeRoute.proposals(generate: true))
    }

    private func addOwnPlan() {
        guard !project.shortlistIsFull else {
            notice = Shortlisting.fullMessage
            return
        }
        let variant = Variant(name: PlanMapping.uniqueName("Eigener Entwurf", in: project))
        context.insert(variant)
        variant.project = project
        variant.stage = .shortlist
        path.append(HomeRoute.floorPlan(variant))
    }

    private var versionLabel: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "HausPlaner \(version) (\(build)) · Testversion"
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
