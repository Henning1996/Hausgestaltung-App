import SwiftUI

/// Maßstäbliche Vorschau eines berechneten Grundrisses (mm, y nach unten wie im Editor).
/// Zeichnet nur Erdgeschoss und Obergeschoss gemeinsam; beanstandete Räume rot umrandet.
struct LayoutPreview: View {
    let layout: PlanLayout
    let envelope: PlanRect
    let program: PlanProgram
    var flaggedIDs: Set<String> = []

    private var aspect: CGFloat {
        guard envelope.widthMm > 0, envelope.depthMm > 0 else { return 1 }
        return CGFloat(envelope.widthMm) / CGFloat(envelope.depthMm)
    }

    var body: some View {
        Canvas { ctx, size in
            guard envelope.widthMm > 0, envelope.depthMm > 0 else { return }
            let scale = min(size.width / CGFloat(envelope.widthMm), size.height / CGFloat(envelope.depthMm))
            func rect(_ x: Int, _ y: Int, _ w: Int, _ d: Int) -> CGRect {
                CGRect(x: CGFloat(x - envelope.xMm) * scale, y: CGFloat(y - envelope.yMm) * scale,
                       width: CGFloat(w) * scale, height: CGFloat(d) * scale)
            }
            let hull = rect(envelope.xMm, envelope.yMm, envelope.widthMm, envelope.depthMm)
            ctx.stroke(Path(hull), with: .color(.secondary), style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))

            let names = Dictionary(program.rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            for placed in layout.rooms {
                let r = rect(placed.xMm, placed.yMm, placed.widthMm, placed.depthMm)
                let flagged = flaggedIDs.contains(placed.id)
                ctx.fill(Path(r), with: .color(flagged ? Color.red.opacity(0.15) : Color.accentColor.opacity(0.18)))
                ctx.stroke(Path(r), with: .color(flagged ? .red : .accentColor), lineWidth: flagged ? 2.5 : 1)
                let area = Double(placed.widthMm) * Double(placed.depthMm) / 1_000_000
                let label = "\(names[placed.id] ?? placed.id)\n\(PromptBuilder.format(area)) m²"
                let text = Text(label).font(.system(size: 10)).foregroundColor(.primary)
                ctx.draw(ctx.resolve(text), in: r.insetBy(dx: 2, dy: 2))
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Grundriss-Vorschau mit \(layout.rooms.count) Räumen")
    }
}
