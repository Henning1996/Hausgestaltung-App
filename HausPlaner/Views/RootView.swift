import SwiftData
import SwiftUI

/// Einstieg: Es wird genau ein Haus geplant. Ohne Projekt wird eines angelegt;
/// gibt es mehrere, öffnet sich das zuletzt angelegte (die anderen stehen unter „Erweitert“).
struct RootView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Project.createdAt) private var projects: [Project]
    @State private var selected: Project?

    private var current: Project? {
        if let selected, projects.contains(where: { $0 === selected }) { return selected }
        return projects.last
    }

    var body: some View {
        Group {
            if let project = current {
                HomeView(project: project, onSwitch: { selected = $0 })
                    .id(project.persistentModelID)
            } else {
                ProgressView()
            }
        }
        .task { createProjectIfNeeded() }
        .onChange(of: projects.count) { _, _ in createProjectIfNeeded() }
    }

    private func createProjectIfNeeded() {
        guard projects.isEmpty else { return }
        let project = Project(name: "Mein Haus")
        project.applyStarterDefaults()
        context.insert(project)
        try? context.save()
    }
}

extension Project {
    /// Sinnvolle Startwerte für ein neues Haus: Größe passend zur Wohnfläche, mittig auf dem Grundstück.
    func applyStarterDefaults() {
        let size = SiteRules.houseSize(area: SiteRules.footprint(livingArea: targetLivingArea, storeys: storeyCount),
                                       proportion: houseProportion)
        let origin = CGPoint(x: (plotWidth - Double(size.width)) / 2, y: (plotDepth - Double(size.height)) / 2)
        houseRect = SiteRules.clampHouse(CGRect(origin: origin, size: size), plotWidth: plotWidth, plotDepth: plotDepth)
        drivewayOffset = max(drivewayWidth / 2, ruleBoundaryDistance)
    }
}
