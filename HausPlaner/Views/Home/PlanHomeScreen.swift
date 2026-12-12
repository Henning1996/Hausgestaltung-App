import SwiftUI

/// Ansicht auf dem Grundriss-Bildschirm (wie im Wireframe: „2D | 3D | Lage“).
enum PlanViewMode: Hashable { case plan, model, site }

/// Grundriss als Startseite (Wireframe 05): Geschoss oben, Plan auf Raster, gewählter Raum und Kosten unten.
struct PlanHomeScreen<MenuContent: View>: View {
    @Bindable var project: Project
    @Bindable var variant: Variant
    /// Inhalt des Menüs oben links (alles, was nicht auf diesen Bildschirm passt).
    @ViewBuilder var menu: () -> MenuContent
    var onEdit: () -> Void
    var onWhole3D: () -> Void
    var onCosts: () -> Void

    @State private var mode: PlanViewMode = .plan
    @State private var floor = 0
    @State private var selectedID: String?

    private var overview: PlanOverview.Floor { variant.overview(floor: floor) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if project.proposalsOutdated {
                Label("Eure Angaben haben sich geändert – dieser Grundriss stammt noch aus den alten.", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            stage
                .frame(maxHeight: .infinity)
                .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            panel
                .padding(.horizontal, 16)
                .padding(.top, 12)
            Button(action: onCosts) {
                CostSummaryBar(total: project.costs(for: variant).total, note: "Details")
            }
            .buttonStyle(.plain)
            .accessibilityHint("Öffnet die Kostenübersicht")
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: floor) { _, _ in selectedID = nil }
    }

    // MARK: Kopfzeile

    private var topBar: some View {
        HStack(spacing: 8) {
            Menu(content: menu) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Menü")
            if variant.hasUpperFloor {
                Menu {
                    Picker("Geschoss", selection: $floor) {
                        Text("Erdgeschoss").tag(0)
                        Text("Obergeschoss").tag(1)
                    }
                } label: {
                    Text(floor == 0 ? "Erdgeschoss ▾" : "Obergeschoss ▾")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(minHeight: 44)
                }
            } else {
                Text("Erdgeschoss").font(.system(size: 16, weight: .semibold))
            }
            Spacer(minLength: 4)
            SegmentedBar(options: [(.plan, "2D"), (.model, "3D"), (.site, "Lage")], selection: $mode, compact: true)
                .accessibilityLabel("Ansicht")
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    // MARK: Plan, Modell, Lage

    @ViewBuilder
    private var stage: some View {
        switch mode {
        case .plan:
            GridBackground {
                PlanCanvas(floor: overview, selectedID: currentBox?.id) { selectedID = $0 }
                    .padding(24)
            }
            .overlay(alignment: .bottomLeading) {
                Text("Raum antippen · Blau: Haustür, unter „Lage“ ändern")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .padding(.leading, 16)
                    .padding(.bottom, 10)
            }
        case .model:
            FloorPlan3DView(project: project, variant: variant, floor: floor, showFurniture: true)
        case .site:
            GridBackground {
                SiteCanvas(project: project, variant: variant).padding(20)
            }
            .overlay(alignment: .top) {
                Text("\(NumberEntry.display(project.plotWidth)) × \(NumberEntry.display(project.plotDepth)) m · schraffiert: \(NumberEntry.display(project.ruleBoundaryDistance)) m Abstandsfläche")
                    .font(.system(size: 11)).foregroundStyle(Theme.muted).padding(.top, 6)
            }
        }
    }

    private var currentBox: PlanOverview.Box? {
        let boxes = overview.boxes
        return boxes.first { $0.id == selectedID } ?? PlanOverview.defaultSelection(boxes)
    }

    // MARK: Unten: Raum, Modell oder Lage

    @ViewBuilder
    private var panel: some View {
        switch mode {
        case .plan:
            if let box = currentBox {
                let links = (project.programRelations ?? []).map { ($0.fromID, $0.toID, $0.typeRaw == "open_connection") }
                let partner = PlanOverview.openPartner(of: box, in: overview.boxes, links: links)
                VStack(alignment: .leading, spacing: 4) {
                    (Text(box.name).font(.system(size: 16, weight: .bold))
                     + Text("  ·  \(box.dimensions)").font(.system(size: 13)).foregroundColor(Theme.muted))
                    Text(partner.map { "Offen verbunden mit \($0.name). Größe, Türen und Fenster ändert ihr im Editor." }
                         ?? "Größe, Lage, Türen und Fenster dieses Raums anpassen.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Raum bearbeiten", action: onEdit)
                        .buttonStyle(InkButtonStyle())
                        .padding(.top, 6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Button("Grundriss bearbeiten", action: onEdit).buttonStyle(InkButtonStyle())
            }
        case .model:
            Button("Ganzes Haus mit Dach ansehen", action: onWhole3D).buttonStyle(InkButtonStyle())
        case .site:
            VStack(alignment: .leading, spacing: 6) {
                FieldLabel(text: "Haustür zeigt nach")
                SegmentedBar(options: [(EntranceSide.street, "Straße"), (.left, "Links"), (.right, "Rechts"), (.back, "Hinten")],
                             selection: Binding(get: { project.entranceSide },
                                                set: { project.entranceSide = $0; project.markProposalsOutdated() }))
                Text("Haus hält \(PromptBuilder.format(project.ruleBoundaryDistance)) m Abstand zu den Nachbargrundstücken. Verschieben könnt ihr es im Editor unter „Grundstück“.")
                    .font(.system(size: 12)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Schwarzer Knopf über die ganze Breite (zweite Ebene neben dem blauen Hauptknopf).
struct InkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.onInk)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(Theme.ink.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

/// Hellgraue Fläche mit 24-pt-Raster, wie hinter den Plänen im Wireframe.
struct GridBackground<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ZStack {
            Canvas { context, size in
                var path = Path()
                var x: CGFloat = 0
                while x <= size.width { path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: size.height)); x += 24 }
                var y: CGFloat = 0
                while y <= size.height { path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: size.width, y: y)); y += 24 }
                context.stroke(path, with: .color(Theme.line.opacity(0.7)), lineWidth: 1)
            }
            .background(Theme.surface)
            .accessibilityHidden(true)
            content
        }
        .clipped()
    }
}

/// Räume als Rechtecke mit Namen und Fläche; antippen wählt aus. Blau markiert die Haustür.
struct PlanCanvas: View {
    let floor: PlanOverview.Floor
    let selectedID: String?
    var onSelect: (String) -> Void = { _ in }

    var body: some View {
        GeometryReader { geo in
            let scale = floor.size.width > 0 && floor.size.height > 0
                ? min(geo.size.width / floor.size.width, geo.size.height / floor.size.height) : 1
            let drawn = CGSize(width: floor.size.width * scale, height: floor.size.height * scale)
            let origin = CGPoint(x: (geo.size.width - drawn.width) / 2, y: (geo.size.height - drawn.height) / 2)
            ZStack(alignment: .topLeading) {
                ForEach(floor.boxes) { box in
                    let rect = CGRect(x: origin.x + box.rect.minX * scale, y: origin.y + box.rect.minY * scale,
                                      width: box.rect.width * scale, height: box.rect.height * scale)
                    roomBox(box, size: rect.size, selected: box.id == selectedID)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
                // Außenkante kräftiger, wie die Außenwand im Wireframe.
                Rectangle()
                    .strokeBorder(Theme.ink, lineWidth: 3)
                    .frame(width: drawn.width, height: drawn.height)
                    .position(x: origin.x + drawn.width / 2, y: origin.y + drawn.height / 2)
                    .allowsHitTesting(false)
                if let door = floor.entrance {
                    let length = door.width * scale
                    Rectangle()
                        .fill(Theme.accent)
                        .frame(width: door.horizontal ? length : 6, height: door.horizontal ? 6 : length)
                        .position(x: origin.x + door.center.x * scale, y: origin.y + door.center.y * scale)
                        .allowsHitTesting(false)
                        .accessibilityLabel("Haustür")
                }
            }
        }
    }

    private func roomBox(_ box: PlanOverview.Box, size: CGSize, selected: Bool) -> some View {
        Button { onSelect(box.id) } label: {
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Theme.background)
                if selected { Rectangle().fill(Theme.accent.opacity(0.08)) }
                Rectangle().strokeBorder(selected ? Theme.accent : Theme.ink, lineWidth: selected ? 2.5 : 1.5)
                if size.width > 34 && size.height > 24 {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(box.name).font(.system(size: size.width < 70 ? 10 : 12, weight: .semibold))
                        Text(box.areaText)
                            .font(.system(size: 10)).foregroundStyle(Theme.muted)
                    }
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .padding(5)
                    .foregroundStyle(Theme.ink)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(box.name), \(box.dimensions)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Lage auf dem Grundstück (Wireframe 05c): Grundstück schwarz, Abstandsflächen schraffiert, Haus blau,
/// Garage, Carport und Einfahrt grau, die Straße als Balken.
struct SiteCanvas: View {
    let project: Project
    let variant: Variant

    var body: some View {
        GeometryReader { geo in
            let plot = CGSize(width: project.plotWidth, height: project.plotDepth)
            let street: CGFloat = 18
            let available = CGSize(width: geo.size.width - (project.streetSide.isHorizontal ? 0 : street),
                                   height: geo.size.height - (project.streetSide.isHorizontal ? street : 0))
            let scale = plot.width > 0 && plot.height > 0 ? min(available.width / plot.width, available.height / plot.height) : 1
            let drawn = CGSize(width: plot.width * scale, height: plot.height * scale)
            let origin = CGPoint(x: (geo.size.width - drawn.width) / 2, y: (geo.size.height - drawn.height) / 2)
            let toView = { (r: CGRect) in
                CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: r.height * scale)
            }
            let gap = project.ruleBoundaryDistance
            let buildable = CGRect(x: gap, y: gap, width: max(0, plot.width - 2 * gap), height: max(0, plot.height - 2 * gap))
            let rooms = (variant.rooms ?? []).filter { $0.floor == 0 && $0.type != .garage }
            let house = rooms.dropFirst().reduce(rooms.first.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth) } ?? .zero) {
                $0.union(CGRect(x: $1.x, y: $1.y, width: $1.width, height: $1.depth))
            }
            let parking = (variant.rooms ?? []).filter { $0.type == .garage }.map { (CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth), $0.name) }
                + (variant.outdoorAreas ?? []).filter { [.driveway, .carport, .garage, .parking].contains($0.kind) }
                    .map { (CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth), $0.kind.label) }
            ZStack(alignment: .topLeading) {
                // Abstandsflächen: schraffiert zwischen Grundstücksgrenze und Baufenster.
                Canvas { context, _ in
                    let outer = toView(CGRect(origin: .zero, size: plot))
                    let inner = toView(buildable)
                    var ring = Path(outer)
                    ring.addPath(Path(inner))
                    context.clip(to: ring, style: FillStyle(eoFill: true))
                    var hatch = Path()
                    var x = outer.minX - outer.height
                    while x < outer.maxX {
                        hatch.move(to: CGPoint(x: x, y: outer.maxY))
                        hatch.addLine(to: CGPoint(x: x + outer.height, y: outer.minY))
                        x += 7
                    }
                    context.stroke(hatch, with: .color(Theme.field.opacity(0.7)), lineWidth: 1)
                }
                .allowsHitTesting(false)
                let inner = toView(buildable)
                Rectangle().fill(Theme.background).frame(width: inner.width, height: inner.height).position(x: inner.midX, y: inner.midY)
                Rectangle().strokeBorder(Theme.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .frame(width: inner.width, height: inner.height).position(x: inner.midX, y: inner.midY)
                ForEach(Array(parking.enumerated()), id: \.offset) { _, item in
                    let r = toView(item.0)
                    Rectangle().fill(Theme.line).overlay(Rectangle().strokeBorder(Theme.field))
                        .overlay(Text(item.1).font(.system(size: 9)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.4).padding(2))
                        .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                }
                if !rooms.isEmpty {
                    let r = toView(house)
                    Rectangle().fill(Theme.accent.opacity(0.08)).overlay(Rectangle().strokeBorder(Theme.accent, lineWidth: 2))
                        .overlay(
                            VStack(spacing: 1) {
                                Text("Grundriss EG").font(.system(size: 11, weight: .semibold))
                                Text("\(NumberEntry.display(house.width)) × \(NumberEntry.display(house.height)) m").font(.system(size: 10))
                            }
                            .foregroundStyle(Theme.ink)
                            .minimumScaleFactor(0.5)
                            .padding(2)
                        )
                        .frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                }
                if let door = (variant.openings ?? []).first(where: { $0.kind == .entrance && $0.floor == 0 }) {
                    let length = CGFloat(door.width) * scale
                    let horizontal = door.axis == .horizontal
                    Rectangle().fill(Theme.accent)
                        .frame(width: horizontal ? length : 5, height: horizontal ? 5 : length)
                        .position(x: origin.x + door.x * scale, y: origin.y + door.y * scale)
                }
                let outer = toView(CGRect(origin: .zero, size: plot))
                Rectangle().strokeBorder(Theme.ink, lineWidth: 3)
                    .frame(width: outer.width, height: outer.height).position(x: outer.midX, y: outer.midY)
                streetBar(outer: outer, thickness: street)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Lage auf dem Grundstück, \(NumberEntry.display(plot.width)) mal \(NumberEntry.display(plot.height)) Meter")
        }
    }

    @ViewBuilder
    private func streetBar(outer: CGRect, thickness: CGFloat) -> some View {
        let side = project.streetSide
        let rect: CGRect = switch side {
        case .bottom: CGRect(x: outer.minX, y: outer.maxY, width: outer.width, height: thickness)
        case .top: CGRect(x: outer.minX, y: outer.minY - thickness, width: outer.width, height: thickness)
        case .left: CGRect(x: outer.minX - thickness, y: outer.minY, width: thickness, height: outer.height)
        case .right: CGRect(x: outer.maxX, y: outer.minY, width: thickness, height: outer.height)
        }
        Rectangle().fill(Theme.line)
            .overlay(Text("Straße").font(.system(size: 10)).foregroundStyle(Theme.muted)
                .rotationEffect(side.isHorizontal ? .zero : .degrees(-90)).fixedSize())
            .frame(width: rect.width, height: rect.height)
            .position(x: rect.midX, y: rect.midY)
    }
}
