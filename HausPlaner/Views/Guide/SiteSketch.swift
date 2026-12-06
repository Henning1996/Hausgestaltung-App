import SwiftUI
import UIKit

/// Zeichnung des Grundstücks von oben: Straße, Nordpfeil, Grenzabstand, Haus und Einfahrt.
/// Je nach `interaction` lässt sich die Straßenseite antippen oder Haus und Einfahrt verschieben.
struct SiteSketch: View {
    enum Interaction { case none, pickStreetSide, moveHouseAndDriveway }

    @Bindable var project: Project
    var showHouse = true
    var showSetback = false
    var interaction: Interaction = .none
    /// Feste Höhe; die Zeichnung wird darin eingepasst (in Listen ist die Zeilenhöhe sonst unbestimmt).
    var height: CGFloat = 280

    private enum DragTarget { case house(CGRect), driveway(Double), drivewayLength(Double) }
    @State private var dragTarget: DragTarget?

    /// Rand um das Grundstück in Metern (Platz für Straße und Nordpfeil).
    private static let margin: CGFloat = 3.5

    private var plot: CGSize {
        let w = project.plotWidth, d = project.plotDepth
        guard w.isFinite, d.isFinite, w > 0, d > 0 else { return CGSize(width: 20, height: 30) }
        return CGSize(width: w, height: d)
    }

    private func scale(in size: CGSize) -> CGFloat {
        min(size.width / (plot.width + 2 * Self.margin), size.height / (plot.height + 2 * Self.margin))
    }

    /// Meter → Punkte.
    private func transform(in size: CGSize) -> CGAffineTransform {
        let s = scale(in: size)
        let dx = (size.width - plot.width * s) / 2, dy = (size.height - plot.height * s) / 2
        return CGAffineTransform(translationX: dx, y: dy).scaledBy(x: s, y: s)
    }

    private var drivewayRect: CGRect {
        SiteRules.drivewayRect(side: project.streetSide, offset: project.drivewayOffset, width: project.drivewayWidth,
                               length: project.drivewayLength, plot: plot)
    }

    /// Griff am inneren Ende der Einfahrt (in Metern), an dem sie länger oder kürzer gezogen wird.
    private var drivewayHandle: CGPoint {
        let r = drivewayRect
        switch project.streetSide {
        case .top: return CGPoint(x: r.midX, y: r.maxY)
        case .bottom: return CGPoint(x: r.midX, y: r.minY)
        case .left: return CGPoint(x: r.maxX, y: r.midY)
        case .right: return CGPoint(x: r.minX, y: r.midY)
        }
    }

    private var houseViolates: Bool {
        SiteRules.check(project.siteInput).contains { finding in
            guard finding.id == .insidePlot || finding.id == .boundaryDistance else { return false }
            if case .violated = finding.state { return true }
            return false
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let t = transform(in: size)
            Canvas { ctx, _ in draw(&ctx, t) }
            .contentShape(Rectangle())
            .gesture(tapGesture(t), including: interaction == .pickStreetSide ? .all : .none)
            .gesture(dragGesture(scale: scale(in: size), t), including: interaction == .moveHouseAndDriveway ? .all : .none)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var text = "Zeichnung: Grundstück \(PromptBuilder.format(project.plotWidth)) mal \(PromptBuilder.format(project.plotDepth)) Meter, Straße \(project.streetSide.label(northDegrees: project.northDegrees))"
        if showHouse {
            text += ", Haus \(PromptBuilder.format(project.envelopeWidth)) mal \(PromptBuilder.format(project.envelopeDepth)) Meter"
        }
        return text
    }

    // MARK: Zeichnen

    private func draw(_ ctx: inout GraphicsContext, _ t: CGAffineTransform) {
        let plotRect = CGRect(origin: .zero, size: plot)
        let side = project.streetSide
        let m = Self.margin

        // Straße: grauer Streifen außen an der Straßenseite.
        let street: CGRect = switch side {
        case .top: CGRect(x: -m, y: -m, width: plot.width + 2 * m, height: m - 0.4)
        case .bottom: CGRect(x: -m, y: plot.height + 0.4, width: plot.width + 2 * m, height: m - 0.4)
        case .left: CGRect(x: -m, y: -m, width: m - 0.4, height: plot.height + 2 * m)
        case .right: CGRect(x: plot.width + 0.4, y: -m, width: m - 0.4, height: plot.height + 2 * m)
        }
        let streetPoints = street.applying(t)
        ctx.fill(Path(streetPoints), with: .color(Color(.systemGray3)))
        var label = ctx
        label.translateBy(x: streetPoints.midX, y: streetPoints.midY)
        if !side.isHorizontal { label.rotate(by: .degrees(-90)) }
        label.draw(Text("Straße").font(.caption.weight(.semibold)).foregroundStyle(Color(.label)), at: .zero)

        // Grundstück.
        ctx.fill(Path(plotRect.applying(t)), with: .color(.green.opacity(0.18)))

        // Grenzabstand: schraffierter Rand.
        if showSetback, project.ruleBoundaryDistance > 0 {
            let inner = SiteRules.buildableRect(plotWidth: Double(plot.width), plotDepth: Double(plot.height), boundaryDistance: project.ruleBoundaryDistance)
            var ring = Path(plotRect.applying(t))
            if !inner.isNull { ring.addRect(inner.applying(t)) }
            ctx.fill(ring, with: .color(.orange.opacity(0.16)), style: FillStyle(eoFill: true))
            var hatch = ctx
            hatch.clip(to: ring, style: FillStyle(eoFill: true))
            let bounds = plotRect.applying(t)
            var lines = Path()
            var x = bounds.minX - bounds.height
            while x < bounds.maxX {
                lines.move(to: CGPoint(x: x, y: bounds.maxY))
                lines.addLine(to: CGPoint(x: x + bounds.height, y: bounds.minY))
                x += 8
            }
            hatch.stroke(lines, with: .color(.orange.opacity(0.55)), lineWidth: 1)
        }
        ctx.stroke(Path(plotRect.applying(t)), with: .color(Color(.label)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 3]))

        drawPlotMeasures(&ctx, plotRect.applying(t))

        if showHouse {
            // Einfahrt.
            let drive = drivewayRect.intersection(plotRect).applying(t)
            if !drive.isNull, drive.width > 0, drive.height > 0 {
                ctx.fill(Path(drive), with: .color(Color(.systemGray)))
                ctx.stroke(Path(drive), with: .color(Color(.label).opacity(0.5)), lineWidth: 1)
                if min(drive.width, drive.height) > 14 {
                    ctx.draw(Text(Image(systemName: "car.fill")).font(.caption2).foregroundStyle(.white), at: CGPoint(x: drive.midX, y: drive.midY))
                }
                if interaction == .moveHouseAndDriveway {
                    let h = drivewayHandle.applying(t)
                    let knob = CGRect(x: h.x - 7, y: h.y - 7, width: 14, height: 14)
                    ctx.fill(Path(ellipseIn: knob), with: .color(.white))
                    ctx.stroke(Path(ellipseIn: knob), with: .color(.accentColor), lineWidth: 2.5)
                }
            }
            // Haus.
            let house = project.houseRect
            if house.width > 0, house.height > 0 {
                let rect = house.applying(t)
                let bad = houseViolates
                ctx.fill(Path(rect), with: .color(Color(.systemBackground)))
                ctx.stroke(Path(rect), with: .color(bad ? .red : Color(.label)), lineWidth: bad ? 3 : 2)
                if rect.width > 44, rect.height > 30 {
                    ctx.draw(Text("Haus").font(.footnote.weight(.semibold)).foregroundStyle(Color(.label)),
                             at: CGPoint(x: rect.midX, y: rect.midY - 7))
                    ctx.draw(Text("\(PromptBuilder.format(Double(house.width))) × \(PromptBuilder.format(Double(house.height))) m")
                        .font(.caption2).foregroundStyle(Color(.secondaryLabel)),
                             at: CGPoint(x: rect.midX, y: rect.midY + 8))
                }
            }
        }

        // Nordpfeil: kleine Plakette in einer Grundstücksecke abseits der Straße.
        let inset = min(2.4, plot.width / 4, plot.height / 4)
        let cornerMeters: CGPoint = switch side {
        case .top: CGPoint(x: inset, y: plot.height - inset)
        case .right: CGPoint(x: inset, y: inset)
        case .bottom, .left: CGPoint(x: plot.width - inset, y: inset)
        }
        let center = cornerMeters.applying(t)
        ctx.fill(Path(ellipseIn: CGRect(x: center.x - 15, y: center.y - 15, width: 30, height: 30)),
                 with: .color(Color(.systemBackground).opacity(0.9)))
        var north = ctx
        north.translateBy(x: center.x, y: center.y)
        north.rotate(by: .degrees(project.northDegrees.isFinite ? project.northDegrees : 0))
        var arrow = Path()
        arrow.move(to: CGPoint(x: 0, y: -12))
        arrow.addLine(to: CGPoint(x: 5, y: 1))
        arrow.addLine(to: CGPoint(x: 0, y: -2))
        arrow.addLine(to: CGPoint(x: -5, y: 1))
        arrow.closeSubpath()
        north.fill(arrow, with: .color(.red))
        north.draw(Text("N").font(.system(size: 9, weight: .bold)).foregroundStyle(Color(.label)), at: CGPoint(x: 0, y: 8))
    }

    /// Maße des Grundstücks an den Kanten, die nicht an der Straße liegen.
    private func drawPlotMeasures(_ ctx: inout GraphicsContext, _ rect: CGRect) {
        let side = project.streetSide
        let widthText = Text("\(PromptBuilder.format(Double(plot.width))) m").font(.caption2).foregroundStyle(Color(.secondaryLabel))
        let depthText = Text("\(PromptBuilder.format(Double(plot.height))) m").font(.caption2).foregroundStyle(Color(.secondaryLabel))
        ctx.draw(widthText, at: CGPoint(x: rect.midX, y: side == .top ? rect.maxY + 9 : rect.minY - 9))
        var turned = ctx
        turned.translateBy(x: side == .left ? rect.maxX + 9 : rect.minX - 9, y: rect.midY)
        turned.rotate(by: .degrees(-90))
        turned.draw(depthText, at: .zero)
    }

    // MARK: Gesten

    private func tapGesture(_ t: CGAffineTransform) -> some Gesture {
        SpatialTapGesture().onEnded { value in
            let p = value.location.applying(t.inverted())
            let dx = (p.x - plot.width / 2) / (plot.width / 2), dy = (p.y - plot.height / 2) / (plot.height / 2)
            let side: PlotSide = abs(dx) > abs(dy) ? (dx > 0 ? .right : .left) : (dy > 0 ? .bottom : .top)
            guard side != project.streetSide else { return }
            project.streetSide = side
            let range = SiteRules.drivewayRange(side: side, plotWidth: project.plotWidth, plotDepth: project.plotDepth)
            project.drivewayOffset = min(max(project.drivewayOffset, range.lowerBound), range.upperBound)
            project.drivewayLength = SiteRules.clampDrivewayLength(project.drivewayLength, side: side, plotWidth: project.plotWidth, plotDepth: project.plotDepth)
        }
    }

    private func dragGesture(scale: CGFloat, _ t: CGAffineTransform) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                if dragTarget == nil {
                    let start = value.startLocation.applying(t.inverted())
                    let handle = drivewayHandle
                    if hypot(start.x - handle.x, start.y - handle.y) < max(1.5, 22 / scale) {
                        dragTarget = .drivewayLength(project.drivewayLength)
                    } else if project.houseRect.insetBy(dx: -0.5, dy: -0.5).contains(start) {
                        dragTarget = .house(project.houseRect)
                    } else if drivewayRect.insetBy(dx: -1.5, dy: -1.5).contains(start) {
                        dragTarget = .driveway(project.drivewayOffset)
                    } else {
                        return
                    }
                }
                guard scale > 0 else { return }
                let dx = Double(value.translation.width / scale), dy = Double(value.translation.height / scale)
                switch dragTarget {
                case .house(let start):
                    project.houseRect = SiteRules.clampHouse(start.offsetBy(dx: dx, dy: dy), plotWidth: project.plotWidth, plotDepth: project.plotDepth)
                case .driveway(let start):
                    let range = SiteRules.drivewayRange(side: project.streetSide, plotWidth: project.plotWidth, plotDepth: project.plotDepth)
                    let half = project.drivewayWidth / 2
                    let moved = start + (project.streetSide.isHorizontal ? dx : dy)
                    let snapped = (moved / SiteRules.grid).rounded() * SiteRules.grid
                    project.drivewayOffset = min(max(snapped, min(half, range.upperBound)), max(range.upperBound - half, 0))
                case .drivewayLength(let start):
                    let inward: Double = switch project.streetSide {
                    case .top: dy
                    case .bottom: -dy
                    case .left: dx
                    case .right: -dx
                    }
                    project.drivewayLength = SiteRules.clampDrivewayLength(start + inward, side: project.streetSide,
                                                                           plotWidth: project.plotWidth, plotDepth: project.plotDepth)
                case nil:
                    break
                }
            }
            .onEnded { _ in dragTarget = nil }
    }
}
