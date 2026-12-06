import SwiftUI

/// Maßstäbliche Vorschau eines berechneten Grundrisses im Architektur-Stil (Erdgeschoss).
/// Wände, Türen, Fenster und – je nach Schalter – Möbel; beanstandete Räume rot markiert.
struct LayoutPreview: View {
    let layout: PlanLayout
    let envelope: PlanRect
    let program: PlanProgram
    var flaggedIDs: Set<String> = []
    var northDegrees: Double = 0
    /// Die gestrichelte Hüllenlinie zeigen (Ideen-Karten blenden sie aus).
    var showHull = true
    /// Gezeigtes Geschoss (0 = Erdgeschoss, 1 = Obergeschoss).
    var storey = 0

    @AppStorage("showFurniture") private var showFurniture = true

    private var hull: CGRect {
        CGRect(x: PlanMapping.meters(envelope.xMm), y: PlanMapping.meters(envelope.yMm),
               width: PlanMapping.meters(envelope.widthMm), height: PlanMapping.meters(envelope.depthMm))
    }

    private var aspect: CGFloat {
        guard envelope.widthMm > 0, envelope.depthMm > 0 else { return 1 }
        let outer = hull.insetBy(dx: -ArchitecturalRenderer.margin, dy: -ArchitecturalRenderer.margin)
        return outer.width / outer.height
    }

    var body: some View {
        let drawing = PlanDrawing.make(layout: layout, program: program, northDegrees: northDegrees, showFurniture: showFurniture, storey: storey)
        Canvas { ctx, size in
            guard envelope.widthMm > 0, envelope.depthMm > 0 else { return }
            // Hülle füllt die Breite, Ursprung an der Hüllenecke (plus Rand für die Außenwände).
            let transform = ArchitecturalRenderer.fitTransform(for: hull, in: size)
            if showHull {
                ctx.stroke(Path(hull.applying(transform)), with: .color(.gray.opacity(0.5)),
                           style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
            }
            ArchitecturalRenderer.draw(drawing, in: &ctx, transform: transform, flaggedKeys: flaggedIDs)
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Grundriss-Vorschau mit \(drawing.rooms.count) Räumen")
    }
}

/// Kostenzeile: geschätzte Spanne mit Ampelfarbe und dem Budget daneben.
struct CostLine: View {
    let project: Project
    let costs: CostCalculator.Result
    var title = "Kosten"

    var body: some View {
        let state = project.budgetState(costs)
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: "eurosign.circle")
                Spacer()
                Text(costs.rangeText).monospacedDigit().bold().foregroundStyle(state.color)
            }
            Text(detail(state)).font(.caption).foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ state: CostCalculator.BudgetState) -> String {
        let verdict = switch state {
        case .ok: "passt ins Budget"
        case .tight: "knapp am Budget"
        case .over: "über dem Budget"
        }
        let basis = costs.usesAllowances ? "Haus, Außenanlagen und Nebenkosten (teils pauschal)" : "Haus, Außenanlagen und Nebenkosten"
        return "\(basis) · \(verdict) von \(PromptBuilder.formatEuro(project.budgetTotal))"
    }
}

/// Umschalter Erdgeschoss / Obergeschoss; nur sichtbar, wenn der Grundriss ein Obergeschoss hat.
struct StoreyPicker: View {
    let layout: PlanLayout
    @Binding var storey: Int

    var body: some View {
        if layout.hasUpperStorey {
            Picker("Geschoss", selection: $storey) {
                Text("Erdgeschoss").tag(0)
                Text("Obergeschoss").tag(1)
            }
            .pickerStyle(.segmented)
        }
    }
}

/// Kurzer Hinweis unter einem Grundriss: wo auf dem Bild die Straße liegt und wo die Haustür hin soll.
struct StreetNote: View {
    let project: Project

    static func text(street: PlotSide, northDegrees: Double, entrance: EntranceSide) -> String {
        var text = "Straße: \(street.drawingLabel) im Bild (\(street.label(northDegrees: northDegrees)))"
        if entrance != .any { text += " · Haustür: \(entrance == .street ? "zur Straße" : entrance.label.lowercased())" }
        return text
    }

    var body: some View {
        Label(Self.text(street: project.streetSide, northDegrees: project.northDegrees, entrance: project.entranceSide),
              systemImage: "road.lanes")
            .font(.caption).foregroundStyle(.secondary)
    }
}
