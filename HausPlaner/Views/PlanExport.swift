import SwiftUI
import UIKit

/// Ein Entwurf als PDF zum Weitergeben: Grundriss mit Außenmaßen, Lage auf dem Grundstück,
/// Raumliste, Kosten und Wünsche. Für das Gespräch mit Architektin, Bank oder Familie.
enum PlanExport {
    struct RoomRow: Equatable, Identifiable {
        var name: String
        var floor: Int
        var width: Double
        var depth: Double

        var id: String { "\(floor)-\(name)-\(width)-\(depth)" }
        var area: Double { width * depth }
    }

    /// Raumliste: erst das Erdgeschoss, darin nach Namen.
    static func rows(for variant: Variant) -> [RoomRow] {
        (variant.rooms ?? [])
            .map { RoomRow(name: $0.name, floor: $0.floor, width: $0.width, depth: $0.depth) }
            .sorted { ($0.floor, $0.name) < ($1.floor, $1.name) }
    }

    /// Umriss des Erdgeschosses (Raumkanten) – daraus ergeben sich die Außenmaße.
    static func footprint(of variant: Variant) -> CGRect? {
        let ground = (variant.rooms ?? []).filter { $0.floor == 0 }
            .map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth) }
        guard let first = ground.first else { return nil }
        return ground.dropFirst().reduce(first) { $0.union($1) }
    }

    static func floorName(_ floor: Int) -> String {
        switch floor {
        case 0: "Erdgeschoss"
        case 1: "Obergeschoss"
        default: "\(floor). Obergeschoss"
        }
    }

    /// Dateiname ohne Zeichen, die beim Teilen stören.
    static func fileName(_ name: String) -> String {
        let cleaned = name.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : " " }
        let words = String(cleaned).split(separator: " ")
        return (words.isEmpty ? "Entwurf" : words.joined(separator: "-")) + ".pdf"
    }

    /// Schreibt das PDF in den temporären Ordner. `nil`, wenn der Entwurf noch keine Räume hat.
    @MainActor
    static func pdf(project: Project, variant: Variant) -> URL? {
        guard !(variant.rooms ?? []).isEmpty else { return nil }
        let renderer = ImageRenderer(content: PlanSheet(project: project, variant: variant))
        renderer.proposedSize = ProposedViewSize(width: PlanSheet.pageWidth, height: nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName(variant.name))
        var written = false
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            pdf.beginPDFPage(nil)
            draw(pdf)
            pdf.endPDFPage()
            pdf.closePDF()
            written = true
        }
        return written ? url : nil
    }
}

/// Eine Datei für das Teilen-Blatt.
struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

/// Das Teilen-Blatt von iOS.
struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// „Als PDF teilen“ für Listen.
struct PlanShareButton: View {
    let project: Project
    let variant: Variant
    @State private var shared: SharedFile?
    @State private var failed = false

    var body: some View {
        Button("Als PDF teilen", systemImage: "square.and.arrow.up") {
            if let url = PlanExport.pdf(project: project, variant: variant) {
                shared = SharedFile(url: url)
            } else {
                failed = true
            }
        }
        .sheet(item: $shared) { ShareSheet(url: $0.url) }
        .alert("Das PDF konnte nicht erstellt werden", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Der Entwurf hat noch keine Räume.")
        }
    }
}

/// Das Blatt selbst: eine lange Seite in A4-Breite.
struct PlanSheet: View {
    static let pageWidth: CGFloat = 595

    let project: Project
    let variant: Variant

    var body: some View {
        let costs = project.costs(for: variant)
        let rows = PlanExport.rows(for: variant)
        let floors = Array(Set(rows.map(\.floor))).sorted()
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(variant.name).font(.system(size: 24, weight: .bold))
                Text("\(project.name.isBlank ? "Mein Haus" : project.name) · Vorentwurf, Stand \(Date.now.formatted(.dateTime.day().month().year().locale(Locale(identifier: "de_DE"))))")
                    .font(.system(size: 11)).foregroundStyle(.gray)
            }
            ForEach(floors, id: \.self) { floor in
                VStack(alignment: .leading, spacing: 4) {
                    Text(PlanExport.floorName(floor)).font(.system(size: 14, weight: .semibold))
                    ExportPlan(drawing: drawing(floor: floor)).frame(height: 340)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Lage auf dem Grundstück").font(.system(size: 14, weight: .semibold))
                DesignSketch(project: project, variant: variant).frame(height: 230)
                SketchLegend(variant: variant).foregroundStyle(.gray)
                Text(StreetNote.text(street: project.streetSide, northDegrees: project.northDegrees, entrance: project.entranceSide))
                    .font(.system(size: 10)).foregroundStyle(.gray)
            }
            table("Eckdaten", facts(costs).map { ($0.0, "", $0.1) })
            table("Räume", rows.map { row in
                (floors.count > 1 ? "\(row.name) (\(row.floor == 0 ? "EG" : "OG"))" : row.name,
                 PlanFormat.size(row.width, row.depth), "\(PromptBuilder.format(row.area)) m²")
            })
            wishes
            Text("Vorentwurf aus der App HausPlaner. Maße sind Rohmaße von Wandmitte zu Wandmitte, Kosten eine grobe Schätzung. Kein Bauantrag und keine Bauzeichnung – Statik, Bauordnung und Bebauungsplan prüft eure Architektin oder euer Architekt.")
                .font(.system(size: 9)).foregroundStyle(.gray)
        }
        .padding(36)
        .frame(width: Self.pageWidth, alignment: .leading)
        .background(Color.white)
        .foregroundStyle(Color.black)
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.medium)
    }

    private func drawing(floor: Int) -> PlanDrawing {
        let detached = Set(variant.detachedOpenings(floor: floor).map(ObjectIdentifier.init))
        let openings = (variant.openings ?? []).filter { $0.floor == floor && !detached.contains(ObjectIdentifier($0)) }
        return PlanDrawing.make(rooms: variant.planRooms(floor: floor), openings: openings.map(\.spec), showFurniture: true)
    }

    private func facts(_ costs: CostCalculator.Result) -> [(String, String)] {
        var facts = [("Wohnfläche", "\(PromptBuilder.format(costs.livingArea)) m²")]
        if let footprint = PlanExport.footprint(of: variant) {
            facts.append(("Hausmaße (Erdgeschoss)", PlanFormat.size(footprint.width, footprint.height)))
        }
        facts.append(("Grundstück", PlanFormat.size(project.plotWidth, project.plotDepth)))
        facts.append(("Befestigte Fläche", "\(PromptBuilder.format(costs.sealedArea)) m²"))
        facts.append(("Kosten (Schätzung)", costs.rangeText))
        facts.append(("Budget", PromptBuilder.formatEuro(project.budgetTotal)))
        return facts
    }

    private func table(_ title: String, _ lines: [(String, String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    GridRow {
                        Text(line.0)
                        Text(line.1).foregroundStyle(.gray)
                        Text(line.2).gridColumnAlignment(.trailing)
                    }
                }
            }
            .font(.system(size: 11).monospacedDigit())
        }
    }

    @ViewBuilder
    private var wishes: some View {
        let results = variant.wishResults
        let counts = WishSummary.counts(results)
        if counts.total > 0 {
            VStack(alignment: .leading, spacing: 4) {
                Text("Wünsche: \(counts.met) von \(counts.total) erfüllt").font(.system(size: 14, weight: .semibold))
                ForEach(results.filter { $0.met == false }) { wish in
                    Text("Offen: \(wish.label)\(wish.must ? " (Muss)" : "")").font(.system(size: 11))
                }
                Text("Stand beim Vorschlag – spätere Änderungen von Hand sind nicht eingerechnet.")
                    .font(.system(size: 9)).foregroundStyle(.gray)
            }
        }
    }
}

/// Grundriss eines Geschosses mit den Außenmaßen oben und links.
struct ExportPlan: View {
    let drawing: PlanDrawing

    var body: some View {
        Canvas { context, size in
            var ctx = context
            let bounds = drawing.bounds
            guard bounds.width > 0, bounds.height > 0 else { return }
            // Platz für die Maßketten oben und links.
            let pad: CGFloat = 24
            let fit = ArchitecturalRenderer.fitTransform(for: bounds, in: CGSize(width: size.width - pad, height: size.height - pad))
                .concatenating(CGAffineTransform(translationX: pad, y: pad))
            ArchitecturalRenderer.draw(drawing, in: &ctx, transform: fit)

            let house = bounds.applying(fit)
            let gap = ArchitecturalRenderer.margin * fit.a + 8
            let line = GraphicsContext.Shading.color(.gray)
            // Breite oben.
            var top = Path()
            top.move(to: CGPoint(x: house.minX, y: house.minY - gap))
            top.addLine(to: CGPoint(x: house.maxX, y: house.minY - gap))
            for x in [house.minX, house.maxX] {
                top.move(to: CGPoint(x: x, y: house.minY - gap - 4))
                top.addLine(to: CGPoint(x: x, y: house.minY - gap + 4))
            }
            ctx.stroke(top, with: line, lineWidth: 0.7)
            ctx.draw(Text("\(PlanFormat.meters(bounds.width)) m").font(.system(size: 10)).foregroundStyle(.black),
                     at: CGPoint(x: house.midX, y: house.minY - gap - 8))
            // Tiefe links, Schrift gedreht.
            var left = Path()
            left.move(to: CGPoint(x: house.minX - gap, y: house.minY))
            left.addLine(to: CGPoint(x: house.minX - gap, y: house.maxY))
            for y in [house.minY, house.maxY] {
                left.move(to: CGPoint(x: house.minX - gap - 4, y: y))
                left.addLine(to: CGPoint(x: house.minX - gap + 4, y: y))
            }
            ctx.stroke(left, with: line, lineWidth: 0.7)
            var turned = ctx
            turned.translateBy(x: house.minX - gap - 8, y: house.midY)
            turned.rotate(by: .degrees(-90))
            turned.draw(Text("\(PlanFormat.meters(bounds.height)) m").font(.system(size: 10)).foregroundStyle(.black), at: .zero)
        }
        .frame(maxWidth: .infinity)
    }
}
