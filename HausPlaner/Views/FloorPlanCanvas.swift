import UIKit
import SwiftUI

enum PlanEditMode { case rooms, openings }

/// Maßstäbliche 2D-Ansicht: Lageplan, Raster, Grundstücksgrenze, Außenflächen, Räume im Architektur-Stil.
/// Modus Räume: Elemente verschieben (Raster 10 cm) und per Tippen bearbeiten.
/// Modus Öffnungen: Türen/Fenster antippen, entlang der Wand ziehen, auf Wände tippen zum Anlegen.
struct FloorPlanCanvas: View {
    let project: Project
    let variant: Variant
    let floor: Int
    let pointsPerMeter: CGFloat
    var onSelectRoom: (Room) -> Void
    var onSelectArea: (OutdoorArea) -> Void
    /// Programm-IDs von Räumen, die rot umrandet werden (Prüfergebnis).
    var flaggedRoomIDs: Set<String> = []
    var mode: PlanEditMode = .rooms
    var showFurniture: Bool = true
    var onSelectOpening: (Opening) -> Void = { _ in }
    /// Tippen auf den Plan im Modus Öffnungen, in Metern.
    var onTapWall: (CGPoint) -> Void = { _ in }

    private var size: CGSize {
        CGSize(width: project.plotWidth * pointsPerMeter, height: project.plotDepth * pointsPerMeter)
    }

    var body: some View {
        let planRooms = variant.planRooms(floor: floor)
        let walls = WallBuilder.walls(rooms: planRooms)
        let detached = Set(variant.detachedOpenings(floor: floor).map { ObjectIdentifier($0) })
        let attached = (variant.openings ?? []).filter { $0.floor == floor && !detached.contains(ObjectIdentifier($0)) }
        let editingOpenings = mode == .openings

        ZStack(alignment: .topLeading) {
            sitePlan
            grid
            Rectangle()
                .strokeBorder(.primary, style: StrokeStyle(lineWidth: 2, dash: [8, 4]))
                .frame(width: size.width, height: size.height)
                .allowsHitTesting(false)

            ForEach(variant.outdoorAreas ?? []) { area in
                PlanElement(
                    title: area.name,
                    subtitle: "\(PromptBuilder.format(area.area)) m²",
                    fill: area.kind.color.opacity(0.35),
                    stroke: area.kind.color,
                    x: area.x, y: area.y, width: area.width, depth: area.depth,
                    pointsPerMeter: pointsPerMeter,
                    onMove: { area.x = $0; area.y = $1 },
                    onTap: { onSelectArea(area) }
                )
                .allowsHitTesting(!editingOpenings)
            }

            architecture(rooms: planRooms, openings: attached.map(\.spec))

            ForEach((variant.rooms ?? []).filter { $0.floor == floor }) { room in
                PlanElement(
                    title: room.name,
                    subtitle: "\(PromptBuilder.format(room.area)) m²",
                    fill: .clear,
                    stroke: isFlagged(room) ? .red : .clear,
                    strokeWidth: isFlagged(room) ? 4 : 2,
                    textColor: ArchitecturalRenderer.labelColor,
                    x: room.x, y: room.y, width: room.width, depth: room.depth,
                    pointsPerMeter: pointsPerMeter,
                    onMove: { room.x = $0; room.y = $1 },
                    onTap: { onSelectRoom(room) }
                )
                .allowsHitTesting(!editingOpenings)
            }

            if editingOpenings {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: size.width, height: size.height)
                    .onTapGesture { location in
                        onTapWall(CGPoint(x: location.x / pointsPerMeter, y: location.y / pointsPerMeter))
                    }
                ForEach(attached) { opening in
                    OpeningHandle(opening: opening, walls: walls, pointsPerMeter: pointsPerMeter,
                                  onTap: { onSelectOpening(opening) })
                }
            }

            NorthArrow(degrees: project.northDegrees)
                .offset(x: size.width - 40, y: 8)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .coordinateSpace(.named(Self.space))
    }

    static let space = "floorPlan"
    /// Überstand der Architektur-Zeichnung über das Grundstück in Metern (≥ halbe Außenwanddicke).
    static let wallOutset: CGFloat = 0.25

    /// Wände, Öffnungen und Möbel des Geschosses in Lagekoordinaten (keine Einpassung).
    private func architecture(rooms: [PlanRoom], openings: [OpeningSpec]) -> some View {
        let drawing = PlanDrawing.make(rooms: rooms, openings: openings, showFurniture: showFurniture)
        let flaggedKeys = Set(rooms.map(\.key).filter { flaggedRoomIDs.contains($0) })
        let scale = pointsPerMeter
        // Rand um die Zeichenfläche, damit Außenwände an x/y = 0 nicht abgeschnitten werden.
        let outset = Self.wallOutset * scale
        return Canvas { context, _ in
            var ctx = context
            let transform = CGAffineTransform(scaleX: scale, y: scale).concatenating(CGAffineTransform(translationX: outset, y: outset))
            ArchitecturalRenderer.draw(drawing, in: &ctx, transform: transform,
                                       flaggedKeys: flaggedKeys, showLabels: false)
        }
        .frame(width: size.width + 2 * outset, height: size.height + 2 * outset)
        .offset(x: -outset, y: -outset)
        .allowsHitTesting(false)
    }

    private func isFlagged(_ room: Room) -> Bool {
        guard let id = room.programID else { return false }
        return flaggedRoomIDs.contains(id)
    }

    @ViewBuilder
    private var sitePlan: some View {
        if project.sitePlanAsBackground, let data = project.sitePlanImage, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(width: project.sitePlanWidthMeters * pointsPerMeter)
                .opacity(project.sitePlanOpacity)
                .offset(x: project.sitePlanOffsetX * pointsPerMeter, y: project.sitePlanOffsetY * pointsPerMeter)
                .allowsHitTesting(false)
        }
    }

    private var grid: some View {
        Canvas { context, canvasSize in
            var minor = Path()
            var major = Path()
            let columns = Int(project.plotWidth.rounded(.up))
            let rows = Int(project.plotDepth.rounded(.up))
            for i in 0...max(columns, 0) {
                let x = CGFloat(i) * pointsPerMeter
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: canvasSize.height))
                if i % 5 == 0 { major.addPath(line) } else { minor.addPath(line) }
            }
            for j in 0...max(rows, 0) {
                let y = CGFloat(j) * pointsPerMeter
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: canvasSize.width, y: y))
                if j % 5 == 0 { major.addPath(line) } else { minor.addPath(line) }
            }
            context.stroke(minor, with: .color(.gray.opacity(0.15)), lineWidth: 0.5)
            context.stroke(major, with: .color(.gray.opacity(0.35)), lineWidth: 1)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }
}

/// Ein verschiebbares Rechteck im Plan.
private struct PlanElement: View {
    let title: String
    let subtitle: String
    let fill: Color
    let stroke: Color
    var strokeWidth: CGFloat = 2
    var textColor: Color?
    let x: Double
    let y: Double
    let width: Double
    let depth: Double
    let pointsPerMeter: CGFloat
    var onMove: (Double, Double) -> Void
    var onTap: () -> Void

    @State private var dragOffset: CGSize = .zero

    var body: some View {
        ZStack {
            Rectangle().fill(fill)
            Rectangle().strokeBorder(stroke, lineWidth: strokeWidth)
            VStack(spacing: 2) {
                Text(title).font(.caption.bold())
                    .foregroundStyle(textColor ?? .primary)
                Text(subtitle).font(.caption2)
                    .foregroundStyle(textColor.map { AnyShapeStyle($0.opacity(0.7)) } ?? AnyShapeStyle(.secondary))
            }
            .padding(2)
            .minimumScaleFactor(0.5)
        }
        .frame(width: width * pointsPerMeter, height: depth * pointsPerMeter)
        .contentShape(Rectangle())
        .offset(x: x * pointsPerMeter + dragOffset.width, y: y * pointsPerMeter + dragOffset.height)
        .onTapGesture(perform: onTap)
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { dragOffset = $0.translation }
                .onEnded { value in
                    let newX = snap(x + value.translation.width / pointsPerMeter)
                    let newY = snap(y + value.translation.height / pointsPerMeter)
                    dragOffset = .zero
                    onMove(newX, newY)
                }
        )
    }

    private func snap(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}

/// Unsichtbare Tipp- und Ziehfläche über einer Öffnung; Ziehen verschiebt sie entlang ihrer Wand.
private struct OpeningHandle: View {
    let opening: Opening
    let walls: [WallSegment]
    let pointsPerMeter: CGFloat

    var onTap: () -> Void

    @State private var dragStart: OpeningSpec?
    @State private var dragWall: WallSegment?

    var body: some View {
        let spec = opening.spec
        let wall = OpeningEditing.wall(for: spec, in: walls)
        let thickness = wall?.kind == .interior ? ArchitecturalRenderer.interiorThickness : ArchitecturalRenderer.exteriorThickness
        let along = max(spec.width * pointsPerMeter, 30)
        let across = max(max(thickness, 0.5) * pointsPerMeter, 30)
        let w = spec.axis == .horizontal ? along : across
        let h = spec.axis == .horizontal ? across : along
        Color.clear
            .contentShape(Rectangle())
            .frame(width: w, height: h)
            .offset(x: spec.center.x * pointsPerMeter - w / 2, y: spec.center.y * pointsPerMeter - h / 2)
            .onTapGesture(perform: onTap)
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(FloorPlanCanvas.space))
                    .onChanged { value in
                        if dragStart == nil {
                            dragStart = spec
                            dragWall = wall
                        }
                        guard let start = dragStart else { return }
                        let delta = (start.axis == .horizontal ? value.translation.width : value.translation.height) / pointsPerMeter
                        let moved = OpeningEditing.moved(start, by: delta, on: dragWall)
                        if Double(moved.center.x) != opening.x { opening.x = Double(moved.center.x) }
                        if Double(moved.center.y) != opening.y { opening.y = Double(moved.center.y) }
                    }
                    .onEnded { _ in
                        dragStart = nil
                        dragWall = nil
                    }
            )
    }
}

private struct NorthArrow: View {
    let degrees: Double

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "location.north.fill")
            Text("N").font(.caption2.bold())
        }
        .rotationEffect(.degrees(degrees))
        .frame(width: 32, height: 32)
        .allowsHitTesting(false)
    }
}

extension OutdoorKind {
    var color: Color {
        switch self {
        case .lawn, .bed: .green
        case .terrace: .orange
        case .driveway, .parking, .path: .gray
        case .carport, .garage, .shed: .brown
        case .pool: .blue
        case .other: .purple
        }
    }
}
