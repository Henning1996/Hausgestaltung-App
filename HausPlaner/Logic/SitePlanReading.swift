import SwiftUI
import UIKit

/// Vorschlag des Servers aus einem Planbild: Grundstücksmaße, Straßenseite, ggf. Norden.
/// Nichts davon gilt, bevor `apply(to:)` aufgerufen wird.
struct SitePlanReading: Decodable, Equatable {
    var found: Bool
    var areaM2: Double?
    /// "read" = stand als Zahl auf dem Plan, "estimated" = aus dem Bild geschätzt.
    var areaSource: String?
    var widthM: Double?
    var depthM: Double?
    var sizeSource: String?
    /// "top" | "bottom" | "left" | "right" in Planrichtung.
    var streetSide: String?
    /// Nur gesetzt, wenn ein Nordpfeil auf dem Plan ist.
    var northDegrees: Double?
    var note: String?

    /// Eine Zeile der Vorschlagskarte.
    struct Row: Equatable, Identifiable {
        var title: String
        var value: String
        var remark: String
        var id: String { title }
    }

    /// Größter Wert, den die App als Grundstücksseite annimmt (wie auf dem Server).
    static let sideRange = 5.0...200.0

    /// Brauchbar heißt: gefunden und beide Seiten in einem sinnvollen Bereich.
    var isUsable: Bool {
        guard found, let widthM, let depthM else { return false }
        return Self.sideRange.contains(widthM) && Self.sideRange.contains(depthM)
    }

    private var side: PlotSide? { streetSide.flatMap(PlotSide.init(serverValue:)) }

    private var north: Double? {
        guard let northDegrees, northDegrees.isFinite else { return nil }
        // Die App dreht Norden in 15°-Schritten.
        let snapped = (northDegrees / 15).rounded() * 15
        return snapped.truncatingRemainder(dividingBy: 360) + (snapped < 0 ? 360 : 0)
    }

    var rows: [Row] {
        func remark(_ source: String?) -> String { source == "read" ? "abgelesen" : "geschätzt" }
        func meters(_ value: Double?) -> String { value.map { "\(PromptBuilder.format($0)) m" } ?? "–" }
        var rows: [Row] = []
        if let areaM2 {
            rows.append(Row(title: "Fläche", value: "ca. \(PromptBuilder.format(areaM2)) m²", remark: remark(areaSource)))
        }
        rows.append(Row(title: "Breite", value: meters(widthM), remark: remark(sizeSource)))
        rows.append(Row(title: "Tiefe", value: meters(depthM), remark: remark(sizeSource)))
        if let side {
            rows.append(Row(title: "Straße", value: side.drawingLabel, remark: "erkannt"))
        } else {
            rows.append(Row(title: "Straße", value: "nicht erkannt", remark: "bitte unten wählen"))
        }
        if let north {
            rows.append(Row(title: "Norden", value: Self.northText(north), remark: "abgelesen"))
        } else {
            rows.append(Row(title: "Norden", value: "nicht erkannt", remark: "bitte unten einstellen"))
        }
        return rows
    }

    /// Richtung des Nordpfeils in Worten, wie im Schritt „Grundstück“.
    static func northText(_ degrees: Double) -> String {
        switch degrees {
        case 0: "oben"
        case 90: "rechts"
        case 180: "unten"
        case 270: "links"
        default: "\(PromptBuilder.format(degrees))° gedreht"
        }
    }

    /// Übernimmt den Vorschlag. Haus und Einfahrt bleiben gültig: das Haus wird ins Grundstück
    /// zurückgeschoben, die Einfahrt in den Bereich der Straßenseite geholt.
    func apply(to project: Project) {
        guard isUsable, let widthM, let depthM else { return }
        project.plotWidth = widthM
        project.plotDepth = depthM
        if let side { project.streetSide = side }
        if let north { project.northDegrees = north }
        project.houseRect = SiteRules.clampHouse(project.houseRect, plotWidth: widthM, plotDepth: depthM)
        let range = SiteRules.drivewayRange(side: project.streetSide, plotWidth: widthM, plotDepth: depthM)
        project.drivewayOffset = min(max(project.drivewayOffset, range.lowerBound), range.upperBound)
        project.drivewayLength = SiteRules.clampDrivewayLength(project.drivewayLength, side: project.streetSide, plotWidth: widthM, plotDepth: depthM)
    }

    /// Bild für den Versand: längste Seite höchstens `maxDimension` Pixel, als JPEG.
    static func preparedImage(_ data: Data, maxDimension: CGFloat = 2000) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longest = max(pixels.width, pixels.height)
        guard longest > 0 else { return nil }
        let factor = min(1, maxDimension / longest)
        let target = CGSize(width: (pixels.width * factor).rounded(), height: (pixels.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // Neu zeichnen richtet das Foto auch auf (Drehung aus den Bilddaten).
        let scaled = UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return scaled.jpegData(compressionQuality: 0.8)
    }
}

extension PlotSide {
    /// Seite aus der Server-Antwort ("top", "bottom", "left", "right").
    init?(serverValue: String) {
        self.init(rawValue: serverValue)
    }
}
