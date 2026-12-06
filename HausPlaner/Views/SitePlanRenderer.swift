import PDFKit
import UIKit

enum SitePlanRenderer {
    /// Rendert die erste Seite eines PDFs als PNG (für den Lageplan-Hintergrund).
    static func renderFirstPage(of url: URL, maxDimension: CGFloat = 3000) -> Data? {
        guard let document = PDFDocument(url: url), let page = document.page(at: 0) else { return nil }
        let bounds = page.bounds(for: .mediaBox)
        let scale = min(maxDimension / max(bounds.width, bounds.height), 4)
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let image = page.thumbnail(of: size, for: .mediaBox)
        return image.pngData()
    }
}
