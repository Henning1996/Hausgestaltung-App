import UIKit
import SwiftUI

/// Maßstäbliche 2D-Ansicht: Lageplan, Raster, Grundstücksgrenze, Außenflächen, Räume.
/// Elemente lassen sich verschieben (Raster 10 cm) und per Tippen bearbeiten.
struct FloorPlanCanvas: View {
    let project: Project
    let variant: Variant
    let floor: Int
    let pointsPerMeter: CGFloat
    var onSelectRoom: (Room) -> Void
    var onSelectArea: (OutdoorArea) -> Void
    /// Programm-IDs von Räumen, die rot umrandet werden (Prüfergebnis).
    var flaggedRoomIDs: Set<String> = []

    private var size: CGSize {
        CGSize(width: project.plotWidth * pointsPerMeter, height: project.plotDepth * pointsPerMeter)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            sitePlan
            grid
            Rectangle()
                .strokeBorder(.primary, style: StrokeStyle(lineWidth: 2, dash: [8, 4]))
                .frame(width: size.width, height: size.height)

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
            }

            ForEach((variant.rooms ?? []).filter { $0.floor == floor }) { room in
                PlanElement(
                    title: room.name,
                    subtitle: "\(PromptBuilder.format(room.area)) m²",
                    fill: Color(.systemBackground).opacity(0.9),
                    stroke: isFlagged(room) ? .red : .primary,
                    strokeWidth: isFlagged(room) ? 4 : 2,
                    x: room.x, y: room.y, width: room.width, depth: room.depth,
                    pointsPerMeter: pointsPerMeter,
                    onMove: { room.x = $0; room.y = $1 },
                    onTap: { onSelectRoom(room) }
                )
            }

            NorthArrow(degrees: project.northDegrees)
                .offset(x: size.width - 40, y: 8)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func isFlagged(_ room: Room) -> Bool {
        guard let id = room.programID else { return false }
        return flaggedRoomIDs.contains(id)
    }

    @ViewBuilder
    private var sitePlan: some View {
        if let data = project.sitePlanImage, let image = UIImage(data: data) {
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
                Text(subtitle).font(.caption2).foregroundStyle(.secondary)
            }
            .padding(2)
            .minimumScaleFactor(0.5)
        }
        .frame(width: width * pointsPerMeter, height: depth * pointsPerMeter)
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
