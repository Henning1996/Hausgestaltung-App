import SwiftUI

/// Zeichnet einen `PlanDrawing` im Stil eines Architekten-Grundrisses:
/// heller Boden, dunkle gefüllte Wände, Türblätter mit Aufschlagbogen, Fenster als Dreifachlinie,
/// Möbel als graue Umrisse und Raumbeschriftung mit Fläche.
enum ArchitecturalRenderer {
    static let exteriorThickness: CGFloat = 0.30
    static let interiorThickness: CGFloat = 0.115

    static let floorColor = Color(white: 0.97)
    static let wallColor = Color(white: 0.2)
    static let furnitureColor = Color(white: 0.45)
    static let furnitureFill = Color.white
    static let labelColor = Color(white: 0.15)

    /// Rand um die Raumkanten in Metern (Außenwand + etwas Luft).
    static let margin: CGFloat = 0.45

    /// Transform Meter → Punkte, das `bounds` (plus Rand) seitenverhältnistreu und zentriert in `size` einpasst.
    static func fitTransform(for bounds: CGRect, in size: CGSize, margin: CGFloat = margin) -> CGAffineTransform {
        let outer = bounds.insetBy(dx: -margin, dy: -margin)
        guard outer.width > 0, outer.height > 0, size.width > 0, size.height > 0 else { return .identity }
        let scale = min(size.width / outer.width, size.height / outer.height)
        let dx = (size.width - outer.width * scale) / 2 - outer.minX * scale
        let dy = (size.height - outer.height * scale) / 2 - outer.minY * scale
        return CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: dx, ty: dy)
    }

    static func draw(_ drawing: PlanDrawing, in ctx: inout GraphicsContext, transform: CGAffineTransform,
                     flaggedKeys: Set<String> = [], showLabels: Bool = true) {
        let s = max(abs(transform.a), 0.0001)   // Punkte je Meter
        func pt(_ p: CGPoint) -> CGPoint { p.applying(transform) }
        func rect(_ r: CGRect) -> CGRect { r.applying(transform) }

        // 1. Böden
        for room in drawing.rooms {
            let r = rect(room.rect)
            ctx.fill(Path(r), with: .color(floorColor))
            if flaggedKeys.contains(room.key) {
                ctx.fill(Path(r), with: .color(Color.red.opacity(0.08)))
            }
        }

        // 2. Möbel
        for item in drawing.furniture {
            FurnitureSymbols.draw(item, in: &ctx, transform: transform, scale: s)
        }

        // 3. Lücken zwischen Räumen (Schacht): hell schraffiert statt leer oder schwarz.
        for void in WallBuilder.voids(rooms: drawing.rooms) {
            drawVoid(rect(void), in: &ctx, scale: s)
        }

        // 4. Wände: erst Fassaden, dann Innen- und Schachtwände (dünn); Enden verlängert, damit Ecken schließen.
        for thick in [true, false] {
            var path = Path()
            for wall in drawing.walls where isThick(wall) == thick {
                path.addRect(rect(wallRect(wall)))
            }
            ctx.fill(path, with: .color(wallColor))
        }

        // 5. Öffnungen freischneiden und Symbol zeichnen
        for opening in drawing.openings {
            drawOpening(opening, thickness: thickness(at: opening, walls: drawing.walls), in: &ctx, transform: transform, scale: s)
        }

        // 6. Beanstandete Räume: rote Umrandung innen
        for room in drawing.rooms where flaggedKeys.contains(room.key) {
            let inset = interiorThickness / 2 * s + 2
            let r = rect(room.rect).insetBy(dx: inset, dy: inset)
            guard r.width > 0, r.height > 0 else { continue }
            ctx.stroke(Path(roundedRect: r, cornerRadius: 2), with: .color(.red), lineWidth: 2)
        }

        // 7. Beschriftung
        if showLabels {
            for room in drawing.rooms {
                drawLabel(room, in: &ctx, rect: rect(room.rect), wallInset: exteriorThickness / 2 * s)
            }
        }
    }

    // MARK: - Wände

    /// Fassaden sind dick; Innenwände und Wände an Lücken (Schacht) dünn.
    private static func isThick(_ wall: WallSegment) -> Bool {
        wall.kind == .exterior && !wall.facesVoid
    }

    static func wallThickness(_ wall: WallSegment) -> CGFloat {
        isThick(wall) ? exteriorThickness : interiorThickness
    }

    static let voidFill = Color(white: 0.93)
    static let voidHatch = Color(white: 0.72)

    /// Schacht: hellgrau mit 45°-Schraffur.
    private static func drawVoid(_ r: CGRect, in ctx: inout GraphicsContext, scale s: CGFloat) {
        guard r.width > 0, r.height > 0 else { return }
        var c = ctx
        c.clip(to: Path(r))
        c.fill(Path(r), with: .color(voidFill))
        let step = max(4, 0.12 * s)
        var hatch = Path()
        var d = -r.height
        while d < r.width {
            hatch.move(to: CGPoint(x: r.minX + d, y: r.maxY))
            hatch.addLine(to: CGPoint(x: r.minX + d + r.height, y: r.minY))
            d += step
        }
        c.stroke(hatch, with: .color(voidHatch), lineWidth: 0.6)
    }

    /// Wandrechteck in Metern: Achse ± halbe Dicke, an den Enden um halbe Dicke verlängert.
    static func wallRect(_ wall: WallSegment) -> CGRect {
        let t = wallThickness(wall)
        let ext = t / 2
        if wall.axis == .horizontal {
            let lo = min(wall.start.x, wall.end.x), hi = max(wall.start.x, wall.end.x)
            return CGRect(x: lo - ext, y: wall.start.y - t / 2, width: hi - lo + 2 * ext, height: t)
        }
        let lo = min(wall.start.y, wall.end.y), hi = max(wall.start.y, wall.end.y)
        return CGRect(x: wall.start.x - t / 2, y: lo - ext, width: t, height: hi - lo + 2 * ext)
    }

    /// Dicke der Wand, auf der die Öffnung liegt (Haustür/Fenster: Außenwand).
    private static func thickness(at opening: OpeningSpec, walls: [WallSegment]) -> CGFloat {
        if opening.kind == .entrance || opening.kind == .window { return exteriorThickness }
        let along = opening.axis == .horizontal ? opening.center.x : opening.center.y
        let across = opening.axis == .horizontal ? opening.center.y : opening.center.x
        let match = walls.first { wall in
            guard wall.axis == opening.axis else { return false }
            let c = wall.axis == .horizontal ? wall.start.y : wall.start.x
            let lo = wall.axis == .horizontal ? min(wall.start.x, wall.end.x) : min(wall.start.y, wall.end.y)
            let hi = wall.axis == .horizontal ? max(wall.start.x, wall.end.x) : max(wall.start.y, wall.end.y)
            return abs(c - across) <= 0.05 && along >= lo - 0.01 && along <= hi + 0.01
        }
        return match.map { wallThickness($0) } ?? interiorThickness
    }

    // MARK: - Öffnungen

    private static func drawOpening(_ o: OpeningSpec, thickness t: CGFloat, in ctx: inout GraphicsContext,
                                    transform: CGAffineTransform, scale s: CGFloat) {
        let horizontal = o.axis == .horizontal
        // Lokale Koordinaten: u entlang der Wand (ab Öffnungsmitte), v quer (ab Achse) → Meter → Punkte
        func p(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
            let m = horizontal ? CGPoint(x: o.center.x + u, y: o.center.y + v) : CGPoint(x: o.center.x + v, y: o.center.y + u)
            return m.applying(transform)
        }
        let half = o.width / 2
        let hair: CGFloat = 0.01

        // Lücke in die Wand schneiden
        var cut = Path()
        cut.addLines([p(-half, -t / 2 - hair), p(half, -t / 2 - hair), p(half, t / 2 + hair), p(-half, t / 2 + hair)])
        cut.closeSubpath()
        ctx.fill(cut, with: .color(o.kind == .window ? Color.white : floorColor))

        let thin = max(0.5, 0.012 * s)
        switch o.kind {
        case .passage:
            // Nur Lücke; feine Laibungslinien schließen die Wandenden optisch.
            var jambs = Path()
            jambs.move(to: p(-half, -t / 2)); jambs.addLine(to: p(-half, t / 2))
            jambs.move(to: p(half, -t / 2)); jambs.addLine(to: p(half, t / 2))
            ctx.stroke(jambs, with: .color(wallColor), lineWidth: thin)
        case .window:
            var lines = Path()
            for v in [-t / 2, 0, t / 2] {
                lines.move(to: p(-half, v)); lines.addLine(to: p(half, v))
            }
            lines.move(to: p(-half, -t / 2)); lines.addLine(to: p(-half, t / 2))
            lines.move(to: p(half, -t / 2)); lines.addLine(to: p(half, t / 2))
            ctx.stroke(lines, with: .color(wallColor), lineWidth: thin)
        case .door, .entrance:
            let sign: CGFloat = o.swingSign >= 0 ? 1 : -1
            let hingeU: CGFloat = o.hingeAtStart ? -half : half
            let freeU: CGFloat = -hingeU
            let face = sign * t / 2             // Wandfläche auf der Aufschlagseite
            let hinge = p(hingeU, face)
            let tip = p(hingeU, face + sign * o.width)
            let closed = p(freeU, face)

            if o.kind == .entrance {
                // Schwelle: dicke Linie auf der Außenseite der Öffnung
                var sill = Path()
                sill.move(to: p(-half, -face)); sill.addLine(to: p(half, -face))
                ctx.stroke(sill, with: .color(wallColor), style: StrokeStyle(lineWidth: max(1.6, 0.05 * s), lineCap: .butt))
            }

            // Aufschlagbogen: Viertelkreis vom Blattende zur geschlossenen Lage
            var arc = Path()
            let radius = o.width * s
            let start = atan2(tip.y - hinge.y, tip.x - hinge.x)
            let end = atan2(closed.y - hinge.y, closed.x - hinge.x)
            var delta = end - start
            while delta > .pi { delta -= 2 * .pi }
            while delta < -.pi { delta += 2 * .pi }
            arc.addArc(center: hinge, radius: radius, startAngle: .radians(start), endAngle: .radians(start + delta),
                       clockwise: delta < 0)
            ctx.stroke(arc, with: .color(wallColor.opacity(0.8)), lineWidth: max(0.5, 0.01 * s))

            // Türblatt als schmales Rechteck (≈ 4 cm)
            let leafT: CGFloat = 0.04
            let side: CGFloat = hingeU < 0 ? 1 : -1     // Blatt liegt zur Öffnungsmitte hin
            var leaf = Path()
            leaf.addLines([p(hingeU, face), p(hingeU, face + sign * o.width),
                           p(hingeU + side * leafT, face + sign * o.width), p(hingeU + side * leafT, face)])
            leaf.closeSubpath()
            ctx.fill(leaf, with: .color(.white))
            ctx.stroke(leaf, with: .color(wallColor), lineWidth: max(0.8, 0.015 * s))
        }
    }

    // MARK: - Beschriftung

    /// Ergebnis der Beschriftungs-Einpassung: Zeilen des Namens, Schriftgröße, Drehung, Flächenzeile.
    struct LabelLayout: Equatable {
        var lines: [String]
        var size: CGFloat
        var rotate: Bool
        var showArea: Bool
    }

    /// Kleinste Schrift für Raumnamen.
    static let minLabelSize: CGFloat = 6

    /// Passt den Raumnamen in `avail` (Punkte) ein, ohne abzuschneiden: erst waagerecht oder hochkant in einer Zeile,
    /// dann kleiner, dann umbrochen (Silbentrennung mit „-“), zuletzt abgekürzt („Speisek.“). `nil`, wenn nichts passt.
    /// `measure(text, größe, fett)` liefert die unbegrenzte Textgröße.
    static func labelLayout(name: String, area: String, avail: CGSize,
                            measure: (String, CGFloat, Bool) -> CGSize) -> LabelLayout? {
        let aw = avail.width, ah = avail.height
        guard aw > 4, ah > 4, !name.isEmpty else { return nil }
        func size(_ text: String, _ pt: CGFloat) -> CGSize { measure(text, pt, true) }
        func fitsLine(_ text: String, _ pt: CGFloat, _ boxW: CGFloat, _ boxH: CGFloat) -> Bool {
            let m = size(text, pt)
            return m.width <= boxW + 0.001 && m.height <= boxH + 0.001
        }
        func fitsLines(_ lines: [String], _ pt: CGFloat, _ boxW: CGFloat, _ boxH: CGFloat) -> Bool {
            let sizes = lines.map { size($0, pt) }
            let total = sizes.reduce(0) { $0 + $1.height } + CGFloat(lines.count - 1)
            return sizes.allSatisfy { $0.width <= boxW + 0.001 } && total <= boxH + 0.001
        }
        func finish(_ lines: [String], _ pt: CGFloat, _ rotate: Bool) -> LabelLayout {
            let boxW = rotate ? ah : aw, boxH = rotate ? aw : ah
            let nameH = lines.reduce(0) { $0 + size($1, pt).height } + CGFloat(lines.count - 1)
            let a = measure(area, pt * 0.85, false)
            let showArea = lines.count == 1 && boxH >= pt * 2.6 && a.width <= boxW && nameH + 1 + a.height <= boxH
            return LabelLayout(lines: lines, size: pt, rotate: rotate, showArea: showArea)
        }
        /// Schriftgröße für eine Ausrichtung: wächst mit dem Raum, schrumpft auf Namensbreite (min. 8 pt).
        func fit(_ w: CGFloat, _ h: CGFloat) -> CGFloat {
            var pt = min(15, max(8, min(w, h) * 0.13))
            let nw = size(name, pt).width
            if nw > w { pt = max(8, pt * w / nw) }
            return pt
        }

        // 1. Eine Zeile ab 8 pt, waagerecht oder hochkant.
        let h = fit(aw, ah), v = fit(ah, aw)
        let hFits = fitsLine(name, h, aw, ah), vFits = fitsLine(name, v, ah, aw)
        if hFits && vFits {
            // Schmale, hohe Räume hochkant, wenn die Schrift dadurch deutlich größer wird.
            let rotate = ah > aw * 1.5 && size(name, h).width > aw * 0.85 && v > h * 1.15
            return finish([name], rotate ? v : h, rotate)
        }
        if hFits { return finish([name], h, false) }
        if vFits { return finish([name], v, true) }

        // Weitere Stufen: zuerst die Ausrichtung mit der längeren Zeile.
        let orientations = ah > aw ? [true, false] : [false, true]
        func box(_ rotate: Bool) -> (w: CGFloat, h: CGFloat) { rotate ? (ah, aw) : (aw, ah) }
        func single(_ sizes: [CGFloat]) -> LabelLayout? {
            for pt in sizes { for r in orientations where fitsLine(name, pt, box(r).w, box(r).h) { return finish([name], pt, r) } }
            return nil
        }
        func wrapped(_ sizes: [CGFloat]) -> LabelLayout? {
            for pt in sizes {
                for r in orientations {
                    let b = box(r)
                    if let lines = wrap(name, maxWidth: b.w, width: { size($0, pt).width }), lines.count > 1,
                       fitsLines(lines, pt, b.w, b.h) {
                        return finish(lines, pt, r)
                    }
                }
            }
            return nil
        }
        if let l = single([7.5, 7]) ?? wrapped([8, 7.5, 7]) ?? single([6.5, minLabelSize]) ?? wrapped([6.5, minLabelSize]) {
            return l
        }
        // Abkürzen: „Hauswirtschaft“ → „Hausw.“
        let chars = Array(name)
        for n in stride(from: chars.count - 1, through: 1, by: -1) {
            let short = String(chars[0..<n]).trimmingCharacters(in: .whitespaces) + "."
            for r in orientations where fitsLine(short, minLabelSize, box(r).w, box(r).h) {
                return finish([short], minLabelSize, r)
            }
        }
        return nil
    }

    /// Umbruch an Leerzeichen; zu lange Wörter werden gleichmäßig getrennt („Speise-“, „kammer“), je Stück ≥ 3 Zeichen.
    static func wrap(_ text: String, maxWidth: CGFloat, width: (String) -> CGFloat) -> [String]? {
        var lines: [String] = []
        var current = ""
        for word in text.split(separator: " ").map(String.init) {
            let candidate = current.isEmpty ? word : current + " " + word
            if width(candidate) <= maxWidth { current = candidate; continue }
            if !current.isEmpty { lines.append(current); current = "" }
            if width(word) <= maxWidth { current = word; continue }
            let chars = Array(word)
            var pieces: [String]?
            for k in 2...max(2, chars.count / 3) {
                let chunk = Int((Double(chars.count) / Double(k)).rounded(.up))
                guard chunk >= 3 else { break }
                let parts = stride(from: 0, to: chars.count, by: chunk).map { String(chars[$0..<min($0 + chunk, chars.count)]) }
                guard parts.last.map({ $0.count >= 3 }) ?? false else { continue }
                let marked = parts.enumerated().map { i, p in i < parts.count - 1 && !p.hasSuffix("-") ? p + "-" : p }
                if marked.allSatisfy({ width($0) <= maxWidth }) { pieces = marked; break }
            }
            guard let pieces else { return nil }
            lines += pieces.dropLast()
            current = pieces.last ?? ""
        }
        if !current.isEmpty { lines.append(current) }
        return lines
    }

    private static func drawLabel(_ room: PlanRoom, in ctx: inout GraphicsContext, rect r: CGRect, wallInset: CGFloat) {
        let avail = r.insetBy(dx: wallInset + 3, dy: wallInset + 3)
        let areaText = "\(PromptBuilder.format(Double(room.rect.width * room.rect.height))) m²"
        func resolve(_ text: String, _ size: CGFloat, _ bold: Bool) -> GraphicsContext.ResolvedText {
            bold
                ? ctx.resolve(Text(text).font(.system(size: size, weight: .semibold)).foregroundColor(labelColor))
                : ctx.resolve(Text(text).font(.system(size: size)).foregroundColor(labelColor.opacity(0.7)))
        }
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        guard avail.width > 0, avail.height > 0,
              let layout = labelLayout(name: room.name, area: areaText, avail: avail.size,
                                       measure: { resolve($0, $1, $2).measure(in: unbounded) })
        else { return }

        var lines = layout.lines.map { resolve($0, layout.size, true) }
        if layout.showArea { lines.append(resolve(areaText, layout.size * 0.85, false)) }
        let sizes = lines.map { $0.measure(in: unbounded) }
        let gap: CGFloat = 1
        let total = sizes.reduce(0) { $0 + $1.height } + gap * CGFloat(lines.count - 1)
        let width = sizes.map(\.width).max() ?? 0

        var c = ctx
        c.clip(to: Path(r.insetBy(dx: wallInset, dy: wallInset)))
        c.translateBy(x: r.midX, y: r.midY)
        if layout.rotate { c.rotate(by: .degrees(-90)) }
        // Dezentes Schild hinter dem Text, damit Möbellinien nicht stören.
        let plate = CGRect(x: -width / 2 - 4, y: -total / 2 - 2, width: width + 8, height: total + 4)
        c.fill(Path(roundedRect: plate, cornerRadius: 3), with: .color(floorColor.opacity(0.88)))
        var y = -total / 2
        for (text, s) in zip(lines, sizes) {
            c.draw(text, in: CGRect(x: -s.width / 2, y: y, width: s.width, height: s.height))
            y += s.height + gap
        }
    }
}

// MARK: - Möbelsymbole

private enum FurnitureSymbols {
    /// Lokales Bezugssystem eines Möbels: u entlang der Wand (0…a), v von der Rückseite in den Raum (0…d).
    struct Frame {
        let item: FurnitureItem
        let transform: CGAffineTransform
        var a: CGFloat { item.rotation % 180 == 0 ? item.rect.width : item.rect.height }
        var d: CGFloat { item.rotation % 180 == 0 ? item.rect.height : item.rect.width }

        func meters(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
            let r = item.rect
            switch item.rotation {
            case 90: return CGPoint(x: r.maxX - v, y: r.minY + u)
            case 180: return CGPoint(x: r.maxX - u, y: r.maxY - v)
            case 270: return CGPoint(x: r.minX + v, y: r.maxY - u)
            default: return CGPoint(x: r.minX + u, y: r.minY + v)
            }
        }
        func point(_ u: CGFloat, _ v: CGFloat) -> CGPoint { meters(u, v).applying(transform) }
        /// Achsparalleles Rechteck in Punkten aus lokalen Koordinaten.
        func rect(_ u: CGFloat, _ v: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            let p1 = point(u, v), p2 = point(u + w, v + h)
            return CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
        }
        func line(_ u1: CGFloat, _ v1: CGFloat, _ u2: CGFloat, _ v2: CGFloat) -> Path {
            var p = Path(); p.move(to: point(u1, v1)); p.addLine(to: point(u2, v2)); return p
        }
        func circle(_ u: CGFloat, _ v: CGFloat, _ radius: CGFloat) -> Path {
            Path(ellipseIn: rect(u - radius, v - radius, radius * 2, radius * 2))
        }
    }

    static func draw(_ item: FurnitureItem, in ctx: inout GraphicsContext, transform: CGAffineTransform, scale s: CGFloat) {
        let f = Frame(item: item, transform: transform)
        let a = f.a, d = f.d
        let lw: CGFloat = 0.8
        let color = ArchitecturalRenderer.furnitureColor
        func stroke(_ p: Path, width: CGFloat = lw) { ctx.stroke(p, with: .color(color), lineWidth: width) }
        func outline(_ r: CGRect, radius: CGFloat = 0) {
            let p = radius > 0 ? Path(roundedRect: r, cornerRadius: radius * s) : Path(r)
            ctx.fill(p, with: .color(ArchitecturalRenderer.furnitureFill))
            stroke(p)
        }
        let body = f.rect(0, 0, a, d)

        switch item.symbol {
        case .doubleBed, .singleBed:
            outline(body, radius: 0.03)
            let pillows = item.symbol == .doubleBed ? 2 : 1
            let gap: CGFloat = 0.1
            let pw = (a - gap * CGFloat(pillows + 1)) / CGFloat(pillows)
            for i in 0..<pillows {
                let u = gap + CGFloat(i) * (pw + gap)
                stroke(Path(roundedRect: f.rect(u, 0.08, pw, 0.32), cornerRadius: 0.06 * s))
            }
            // Decke mit umgeschlagener Kante
            stroke(f.line(0, 0.5, a, 0.5))
            stroke(f.line(0, 0.62, a, 0.62), width: lw * 0.6)
        case .nightstand:
            outline(body)
            stroke(f.circle(a / 2, d / 2, min(a, d) * 0.25), width: lw * 0.7)
        case .wardrobe:
            outline(body)
            stroke(f.line(0.05, d / 2, a - 0.05, d / 2), width: lw * 0.7)       // Kleiderstange
            let doors = max(1, Int((a / 0.5).rounded()))
            for i in 1..<doors {
                let u = a * CGFloat(i) / CGFloat(doors)
                stroke(f.line(u, d - 0.06, u, d), width: lw * 0.6)
            }
            stroke(f.line(0, d - 0.06, a, d - 0.06), width: lw * 0.6)
        case .sofa, .armchair:
            outline(body, radius: 0.06)
            let back: CGFloat = min(0.22, d * 0.28), arm: CGFloat = min(0.2, a * 0.22)
            stroke(Path(roundedRect: f.rect(0, 0, a, back), cornerRadius: 0.05 * s))
            stroke(Path(roundedRect: f.rect(0, 0, arm, d), cornerRadius: 0.05 * s))
            stroke(Path(roundedRect: f.rect(a - arm, 0, arm, d), cornerRadius: 0.05 * s))
            if item.symbol == .sofa {
                let seat = a - 2 * arm
                for i in 1..<3 {
                    let u = arm + seat * CGFloat(i) / 3
                    stroke(f.line(u, back, u, d - 0.04), width: lw * 0.6)
                }
            }
        case .coffeeTable:
            outline(body, radius: 0.05)
        case .diningTable, .desk:
            outline(body, radius: 0.02)
        case .chair:
            outline(f.rect(0.03, 0, a - 0.06, d), radius: 0.06)
            stroke(f.line(0.05, 0.08, a - 0.05, 0.08))
        case .officeChair:
            outline(f.rect(0.08, 0.12, a - 0.16, d - 0.16), radius: 0.12)
            stroke(f.line(0.06, 0.06, a - 0.06, 0.06), width: lw * 1.6)
        case .kitchenCounter:
            outline(body)
            stroke(f.line(0, d - 0.04, a, d - 0.04), width: lw * 0.6)
        case .sink:
            outline(body)
            stroke(Path(roundedRect: f.rect(0.08, 0.1, a - 0.16, d - 0.2), cornerRadius: 0.06 * s))
            stroke(f.circle(a / 2, 0.06, 0.025), width: lw * 0.7)
        case .hob:
            outline(body)
            let rBig = min(a, d) * 0.16, rSmall = min(a, d) * 0.12
            stroke(f.circle(a * 0.28, d * 0.3, rSmall))
            stroke(f.circle(a * 0.72, d * 0.3, rBig))
            stroke(f.circle(a * 0.28, d * 0.72, rBig))
            stroke(f.circle(a * 0.72, d * 0.72, rSmall))
        case .fridge:
            outline(body)
            stroke(f.line(0, 0, a, d), width: lw * 0.6)
            stroke(f.line(0.04, d - 0.05, a - 0.04, d - 0.05), width: lw * 0.6)
        case .shelf:
            outline(body)
            let bays = max(1, Int((a / 0.4).rounded()))
            for i in 1..<bays {
                let u = a * CGFloat(i) / CGFloat(bays)
                stroke(f.line(u, 0, u, d), width: lw * 0.6)
            }
        case .toilet:
            let tank: CGFloat = min(0.18, d * 0.3)
            outline(f.rect(0, 0, a, tank), radius: 0.03)
            let bowl = f.rect(0.03, tank, a - 0.06, d - tank)
            ctx.fill(Path(ellipseIn: bowl), with: .color(ArchitecturalRenderer.furnitureFill))
            stroke(Path(ellipseIn: bowl))
            stroke(Path(ellipseIn: bowl.insetBy(dx: bowl.width * 0.2, dy: bowl.height * 0.2)), width: lw * 0.6)
        case .washbasin:
            outline(body, radius: 0.03)
            stroke(Path(ellipseIn: f.rect(a * 0.15, d * 0.22, a * 0.7, d * 0.62)))
            stroke(f.circle(a / 2, d * 0.12, 0.02), width: lw * 0.7)
        case .shower:
            outline(body)
            stroke(f.line(0, 0, a, d), width: lw * 0.6)
            stroke(f.line(a, 0, 0, d), width: lw * 0.6)
            stroke(f.circle(a / 2, d / 2, 0.04), width: lw * 0.7)
        case .bathtub:
            outline(body, radius: 0.04)
            stroke(Path(roundedRect: f.rect(0.08, 0.08, a - 0.16, d - 0.16), cornerRadius: 0.22 * s))
            stroke(f.circle(a - 0.25, d / 2, 0.03), width: lw * 0.7)
        case .washer, .dryer:
            outline(body, radius: 0.02)
            stroke(f.circle(a / 2, d / 2 + 0.03, min(a, d) * 0.3))
            if item.symbol == .washer {
                stroke(f.circle(a / 2, d / 2 + 0.03, min(a, d) * 0.18), width: lw * 0.6)
            }
            stroke(f.line(0.05, 0.08, a - 0.05, 0.08), width: lw * 0.6)
        case .plant:
            let r = min(a, d) / 2
            let c = f.point(a / 2, d / 2)
            ctx.fill(f.circle(a / 2, d / 2, r * 0.45), with: .color(ArchitecturalRenderer.furnitureFill))
            stroke(f.circle(a / 2, d / 2, r * 0.45))
            var leaves = Path()
            for k in 0..<8 {
                let ang = CGFloat(k) * .pi / 4
                leaves.move(to: CGPoint(x: c.x + cos(ang) * r * 0.5 * s, y: c.y + sin(ang) * r * 0.5 * s))
                leaves.addLine(to: CGPoint(x: c.x + cos(ang) * r * s, y: c.y + sin(ang) * r * s))
            }
            stroke(leaves, width: lw * 0.7)
        }
    }
}
