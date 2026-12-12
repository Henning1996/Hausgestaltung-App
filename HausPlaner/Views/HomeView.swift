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


    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("Eure Angaben") {
                    NavigationLink(value: HomeRoute.answers) {
                        Label(FlowStep.overview(project: project), systemImage: "list.bullet.clipboard")
                    }
                }
                designSection
                Section {
                } footer: {
                    Text(versionLabel).frame(maxWidth: .infinity).padding(.top, 8)
                }
            }
            .tint(Theme.accent)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Button { path.append(HomeRoute.costs) } label: {
                    CostSummaryBar(total: project.costBasis.costs.total, note: "Details")
                }
                .buttonStyle(.plain)
                .accessibilityHint("Öffnet die Kostenübersicht")
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(.bar)
            }
            .navigationTitle(project.name.isBlank ? "Mein Haus" : project.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: HomeRoute.advanced) {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .accessibilityLabel("Erweitert")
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
                    ShortlistView(project: project, onOwnPlan: addOwnPlan) { path = NavigationPath([HomeRoute.design]) }
                case .compare:
                    CompareView(project: project) { path = NavigationPath([HomeRoute.design]) }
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

    // MARK: Nächster Schritt und die drei Stufen

    @ViewBuilder
    private var designSection: some View {
        let step = project.nextStep
        let shown = project.chosenPlan ?? project.shortlist.first
        Section {
            if let shown {
                VStack(alignment: .leading, spacing: 8) {
                    DesignSketch(project: project, variant: shown)
                        .frame(height: 220)
                        .frame(maxWidth: .infinity)
                    Text("„\(shown.name)“").font(.headline)
                    if project.proposalsOutdated {
                        // Oben beim Bild, nicht nur klein unter der Liste: Der Entwurf stammt aus alten Angaben.
                        Label {
                            Text((project.programGap(to: shown).map { "\($0) " } ?? "")
                                 + "Ihr habt Angaben geändert – dieser Entwurf stammt noch aus den alten.")
                                .foregroundStyle(.secondary)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        }
                        .font(.footnote)
                    }
                }
                .accessibilityElement(children: .combine)
            } else {
                SiteSketch(project: project, height: 220)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            }
            Button { perform(step) } label: {
                VStack(spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: step.symbol).accessibilityHidden(true)
                        Text(step.title)
                    }
                    .font(.headline)
                    Text(proposalsHint(for: step) ?? step.hint).font(.caption).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.primary)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            if hasRooms {
                Button { showSketchStep = true } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Räume grob anordnen (Skizze)").foregroundStyle(Color.primary)
                            Text(project.status(of: .sketch).text).font(.subheadline).foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }
        } header: {
            Text("Nächster Schritt")
        }
        Section {
            NavigationLink(value: HomeRoute.proposals(generate: false)) {
                stageRow(1, "Vorschläge", hasIdeas ? "\(IdeaStore.latestBatch(of: project).count) \(project.proposalsOutdated ? "· veraltet" : "aktuell")" : "noch keine")
            }
            .disabled(!hasIdeas)
            NavigationLink(value: HomeRoute.shortlist) {
                stageRow(2, "Engere Auswahl", "\(project.shortlist.count) von \(Project.shortlistLimit)")
            }
            NavigationLink(value: HomeRoute.design) {
                stageRow(3, "Euer Entwurf", project.chosenPlan.map { "„\($0.name)“" } ?? "noch nicht gewählt")
            }
            if hasIdeas {
                Button(action: startProposals) {
                    Label(project.proposalsOutdated ? "Vorschläge neu erstellen" : "Neue Vorschläge erstellen", systemImage: "wand.and.stars")
                }
            }
        } header: {
            Text("Euer Weg zum Entwurf")
        } footer: {
            if project.proposalsOutdated && step != .renewProposals {
                Text("Ihr habt Angaben geändert. Die bisherigen Vorschläge passen nicht mehr dazu. Mit „Vorschläge neu erstellen“ bekommt ihr passende – eure engere Auswahl und euer Entwurf bleiben dabei erhalten.")
            }
        }
    }

    private func stageRow(_ number: Int, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Text("\(number)")
                .font(.subheadline.bold())
                .frame(width: 26, height: 26)
                .foregroundStyle(Theme.onInk)
                .background(Theme.ink, in: Circle())
                .accessibilityHidden(true)
            Text(title)
            Spacer()
            Text(detail).foregroundStyle(.secondary).lineLimit(1)
        }
        .accessibilityElement(children: .combine)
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
