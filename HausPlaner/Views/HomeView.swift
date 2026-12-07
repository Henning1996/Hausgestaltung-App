import SwiftData
import SwiftUI

/// Ziele innerhalb von „Mein Haus“.
enum HomeRoute: Hashable {
    case answers
    case design
    /// Vorschläge; `true` = sofort neue erstellen.
    case proposals(generate: Bool)
    case quickProposals
    case floorPlan(Variant)
    case garden(Variant)
    case costs
    case advanced
}

/// Startseite mit drei Bereichen: Eure Angaben, Euer Entwurf, Kosten.
struct HomeView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    /// Zu einem anderen gespeicherten Projekt wechseln (aus „Erweitert“).
    var onSwitch: (Project) -> Void = { _ in }

    @State private var path = NavigationPath()
    @State private var showGuide = false
    @State private var notice: String?
    @State private var pendingProposals = false

    private var serverReady: Bool { AIServerConfig.current != nil }
    private var hasRooms: Bool { !(project.programRooms ?? []).isEmpty }
    private var hasIdeas: Bool { !(project.ideas ?? []).isEmpty }

    /// Kosten des gewählten Entwurfs; ohne Entwurf aus der gewünschten Wohnfläche.
    private var homeCosts: CostCalculator.Result {
        if let plan = project.chosenPlan { return project.costs(for: plan) }
        return project.estimate(roomAreas: [max(0, project.targetLivingArea)])
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section("Eure Angaben") {
                    NavigationLink(value: HomeRoute.answers) {
                        Label(Interview.overviewLine(project: project), systemImage: "list.bullet.clipboard")
                    }
                }
                designSection
                Section {
                    NavigationLink(value: HomeRoute.costs) {
                        CostLine(project: project, costs: homeCosts, title: "Geschätzt")
                    }
                } header: {
                    Text("Kosten")
                } footer: {
                    Text(versionLabel).frame(maxWidth: .infinity).padding(.top, 24)
                }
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
                    DesignView(project: project, hasIdeas: hasIdeas, onNewProposals: startProposals, onOwnPlan: addOwnPlan)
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
            InterviewView(project: project) { start in
                pendingProposals = start
                showGuide = false
            }
        }
        .alert("Das geht noch nicht", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
    }

    // MARK: Euer Entwurf

    @ViewBuilder
    private var designSection: some View {
        let plan = project.chosenPlan
        Section {
            if let plan {
                NavigationLink(value: HomeRoute.design) {
                    VStack(alignment: .leading, spacing: 8) {
                        DesignSketch(project: project, variant: plan)
                            .frame(height: 220)
                            .frame(maxWidth: .infinity)
                            .allowsHitTesting(false)
                        Text("„\(plan.name)“").font(.headline)
                    }
                }
                .accessibilityLabel("Euer Entwurf: \(plan.name)")
            } else {
                SiteSketch(project: project, height: 220)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                if hasIdeas || !project.currentFloorPlans.isEmpty {
                    NavigationLink(value: HomeRoute.design) {
                        Label("Bisherige Vorschläge und Entwürfe", systemImage: "square.stack")
                    }
                }
            }
            if plan == nil || project.proposalsOutdated {
                Button(action: startProposals) {
                    VStack(spacing: 4) {
                        HStack(spacing: 8) {
                            Image(systemName: "wand.and.stars").accessibilityHidden(true)
                            Text(project.proposalsOutdated ? "Vorschläge neu erstellen" : "Entwürfe erstellen")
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
            }
        } header: {
            Text("Euer Entwurf")
        } footer: {
            if project.proposalsOutdated {
                Text("Ihr habt Angaben geändert – die bisherigen Vorschläge passen nicht mehr dazu.")
            } else if plan == nil {
                Text("Aus euren Angaben entstehen mehrere Entwürfe für Haus und Garten zum Vergleichen.")
            }
        }
    }

    private var proposalsHint: String? {
        if !hasRooms { return "Zuerst die Fragen beantworten" }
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
        project.proposalsOutdated = false
        path.append(HomeRoute.proposals(generate: true))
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

extension CostCalculator.BudgetState {
    var color: Color {
        switch self {
        case .ok: .green
        case .tight: .orange
        case .over: .red
        }
    }
}
