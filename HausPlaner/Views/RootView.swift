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

    /// Worauf sich die Kostenzahl auf der Startseite bezieht: der gewählte Entwurf, sonst der erste
    /// aus der engeren Auswahl, sonst die gewünschte Wohnfläche. So zeigen Startseite, engere Auswahl
    /// und Editor dieselbe Zahl, sobald es einen Grundriss gibt.
    var costBasis: (costs: CostCalculator.Result, title: String, note: String) {
        if let plan = chosenPlan {
            return (costs(for: plan), "Euer Entwurf", "Gerechnet für euren Entwurf „\(plan.name)“.")
        }
        if let plan = currentFloorPlans.first {
            return (costs(for: plan), "Engere Auswahl", "Gerechnet für „\(plan.name)“ aus eurer engeren Auswahl.")
        }
        let area = max(0, targetLivingArea)
        return (estimate(roomAreas: [area]), "Erste Schätzung",
                "Gerechnet aus der gewünschten Wohnfläche von \(PromptBuilder.format(area)) m² – noch ohne Grundriss.")
    }

    /// Sinnvolle Grundstücksmaße: vom Reihenhaus-Grundstück bis zum großen Hof.
    static let plotSideRange: ClosedRange<Double> = 5...200

    /// Stellt das Haus mittig in den Bereich, der nach dem Grenzabstand bebaut werden darf;
    /// die Einfahrt bleibt an der Straße innerhalb des Grundstücks.
    func placeHouseSensibly() {
        let size = houseRect.size
        let buildable = SiteRules.buildableRect(plotWidth: plotWidth, plotDepth: plotDepth, boundaryDistance: ruleBoundaryDistance)
        let area = buildable.isNull ? CGRect(x: 0, y: 0, width: plotWidth, height: plotDepth) : buildable
        var origin = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        // Passt das Haus hinein, bleibt es ganz im erlaubten Bereich (auch nach dem Runden aufs Raster).
        if size.width <= area.width { origin.x = min(max(origin.x, area.minX), area.maxX - size.width) }
        if size.height <= area.height { origin.y = min(max(origin.y, area.minY), area.maxY - size.height) }
        var placed = SiteRules.clampHouse(CGRect(origin: origin, size: size), plotWidth: plotWidth, plotDepth: plotDepth)
        if size.width <= area.width { placed.origin.x = min(max(placed.origin.x, area.minX.rounded(.up)), area.maxX - size.width) }
        if size.height <= area.height { placed.origin.y = min(max(placed.origin.y, area.minY.rounded(.up)), area.maxY - size.height) }
        let side = streetSide.isHorizontal ? plotWidth : plotDepth
        let half = drivewayWidth / 2
        drivewayOffset = min(max(drivewayOffset, half), max(half, side - half))
        // Hinter der Einfahrt braucht ein Stellplatz Platz: Das Haus rückt zur Seite, wenn es dort im Weg stünde.
        let strip = (drivewayOffset - max(half, 1.5) - 0.5)...(drivewayOffset + max(half, 1.5) + 0.5)
        if streetSide.isHorizontal {
            if placed.minX < strip.upperBound, placed.maxX > strip.lowerBound {
                if strip.upperBound + size.width <= area.maxX { placed.origin.x = strip.upperBound.rounded(.up) }
                else if strip.lowerBound - size.width >= area.minX { placed.origin.x = (strip.lowerBound - size.width).rounded(.down) }
            }
        } else if placed.minY < strip.upperBound, placed.maxY > strip.lowerBound {
            if strip.upperBound + size.height <= area.maxY { placed.origin.y = strip.upperBound.rounded(.up) }
            else if strip.lowerBound - size.height >= area.minY { placed.origin.y = (strip.lowerBound - size.height).rounded(.down) }
        }
        houseRect = placed
        drivewayLength = SiteRules.clampDrivewayLength(drivewayLength, side: streetSide, plotWidth: plotWidth, plotDepth: plotDepth)
    }

    /// Nach geänderten Grundstücksmaßen oder Grenzabstand: Steht das Haus jetzt außerhalb oder im
    /// Grenzabstand, rückt es an einen erlaubten Platz. Ein Haus, das richtig steht, bleibt, wo es ist.
    func keepHouseOnPlot() {
        guard plotWidth > 0, plotDepth > 0 else { return }
        let violated = SiteRules.check(siteInput).contains { finding in
            guard [.insidePlot, .boundaryDistance].contains(finding.id), case .violated = finding.state else { return false }
            return true
        }
        let driveway = drivewayOffset
        let side = streetSide.isHorizontal ? plotWidth : plotDepth
        if violated || driveway > side { placeHouseSensibly() }
    }
}
