import CoreGraphics
import Foundation

enum FurnitureSymbol: String {
    case doubleBed, singleBed, nightstand, wardrobe, sofa, armchair, coffeeTable, diningTable, chair
    case kitchenCounter, sink, hob, fridge, desk, officeChair, shelf, toilet, washbasin, shower, bathtub
    case washer, dryer, plant
}

struct FurnitureItem: Equatable {
    var symbol: FurnitureSymbol
    /// Meter, achsparallel.
    var rect: CGRect
    /// 0, 90, 180, 270: Rückseite zeigt nach oben / rechts / unten / links an die Wand.
    var rotation: Int
}

enum FurnitureLayout {
    /// Stellt Möbel passend zum Raumtyp. Teile, die nicht passen (Raummaß, Türen, Durchgänge), entfallen.
    static func items(for room: PlanRoom, openings: [OpeningSpec]) -> [FurnitureItem] {
        var p = Placer(room: room, openings: openings)
        switch room.type {
        case .living:
            if let sofa = p.placeAtWall(.sofa, 2.2, 0.9, .center) {
                p.placeInFront(of: sofa, .coffeeTable, 1.1, 0.6, gaps: [0.4, 0.3], chairRotation: false)
            }
            p.placeAtWall(.armchair, 0.8, 0.8, .start)
            p.placeAtWall(.shelf, 1.6, 0.4, .start)
        case .dining:
            p.placeDiningSet()
        case .kitchen:
            p.placeKitchen()
        case .bedroom:
            p.placeDoubleBed()
            p.placeAtWall(.wardrobe, 2.0, 0.6, .start)
        case .child:
            p.placeAtWall(.singleBed, 0.9, 2.0, .start)
            p.placeAtWall(.desk, 1.2, 0.6, .start)
            p.placeAtWall(.wardrobe, 1.2, 0.6, .start)
        case .office:
            if let desk = p.placeAtWall(.desk, 1.6, 0.8, .center) {
                p.placeInFront(of: desk, .officeChair, 0.6, 0.6, gaps: [0.05], chairRotation: true)
            }
            p.placeAtWall(.shelf, 1.2, 0.4, .start)
        case .bath:
            p.placeAtWall(.toilet, 0.4, 0.6, .start)
            p.placeAtWall(.washbasin, 0.8, 0.5, .start)
            p.placeAtWall(.shower, 0.9, 0.9, .start)
            if room.rect.width * room.rect.height >= 7 {
                p.placeAtWall(.bathtub, 1.7, 0.75, .start)
            }
        case .wc:
            p.placeAtWall(.toilet, 0.4, 0.6, .start)
            p.placeAtWall(.washbasin, 0.5, 0.35, .start)
        case .utility:
            p.placeAtWall(.washer, 0.6, 0.6, .start)
            p.placeAtWall(.dryer, 0.6, 0.6, .start)
            p.placeAtWall(.shelf, 1.0, 0.4, .start)
        case .storage:
            for width in [CGFloat(1.2), 1.0, 0.8] where p.placeAtWall(.shelf, width, 0.4, .start) != nil { break }
        case .hallway:
            p.placeAtWall(.wardrobe, 1.2, 0.4, .start)
        case .technical, .stairs, .garage, .other:
            break
        }
        return p.placed
    }
}

// MARK: - Platzierung

private let halfWall: CGFloat = 0.06
private let wallGap: CGFloat = 0.05
private let step: CGFloat = 0.05
private let eps: CGFloat = 0.001
private let tallSymbols: Set<FurnitureSymbol> = [.wardrobe, .shelf, .fridge]

private enum Side: CaseIterable {
    case top, bottom, left, right
    var rotation: Int {
        switch self {
        case .top: 0
        case .right: 90
        case .bottom: 180
        case .left: 270
        }
    }
}

private enum Anchor { case start, center }

private func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
    a.minX < b.maxX - eps && b.minX < a.maxX - eps && a.minY < b.maxY - eps && b.minY < a.maxY - eps
}

/// Zonenrechteck an einer Wand: `along` = Mitte entlang der Wand, `coord` = Wandkoordinate, `dir` = ±1 in den Raum.
private func zone(axis: Axis, coord: CGFloat, along: CGFloat, width: CGFloat, dir: CGFloat, depth: CGFloat) -> CGRect {
    let lo = dir > 0 ? coord : coord - depth
    return axis == .horizontal
        ? CGRect(x: along - width / 2, y: lo, width: width, height: depth)
        : CGRect(x: lo, y: along - width / 2, width: depth, height: width)
}

private struct Placer {
    let outer: CGRect
    let inner: CGRect
    var placed: [FurnitureItem] = []
    var blocked: [CGRect] = []
    var windowZones: [CGRect] = []
    var windowSides: Set<Int> = []
    let sides: [Side]

    init(room: PlanRoom, openings: [OpeningSpec]) {
        outer = room.rect
        inner = room.rect.insetBy(dx: halfWall, dy: halfWall)

        // Wände: längste zuerst, bei Gleichstand oben, unten, links, rechts.
        func length(_ s: Side) -> CGFloat { (s == .top || s == .bottom) ? room.rect.width : room.rect.height }
        let all = Side.allCases
        sides = all.enumerated().sorted { l, r in
            let a = length(l.element), b = length(r.element)
            return abs(a - b) > eps ? a > b : l.offset < r.offset
        }.map(\.element)

        let tol = WallBuilder.tolerance
        for (index, side) in all.enumerated() {
            let axis: Axis = (side == .top || side == .bottom) ? .horizontal : .vertical
            let coord: CGFloat, dir: CGFloat, lo: CGFloat, hi: CGFloat
            switch side {
            case .top: (coord, dir, lo, hi) = (outer.minY, 1, outer.minX, outer.maxX)
            case .bottom: (coord, dir, lo, hi) = (outer.maxY, -1, outer.minX, outer.maxX)
            case .left: (coord, dir, lo, hi) = (outer.minX, 1, outer.minY, outer.maxY)
            case .right: (coord, dir, lo, hi) = (outer.maxX, -1, outer.minY, outer.maxY)
            }
            for o in openings where o.axis == axis {
                let c = axis == .horizontal ? o.center.y : o.center.x
                let along = axis == .horizontal ? o.center.x : o.center.y
                guard abs(c - coord) <= tol, along >= lo, along <= hi else { continue }
                switch o.kind {
                case .door, .entrance:
                    blocked.append(zone(axis: axis, coord: c, along: along, width: o.width, dir: dir, depth: 0.6))
                    if CGFloat(o.swingSign) == dir {
                        blocked.append(zone(axis: axis, coord: c, along: along, width: o.width, dir: dir, depth: o.width))
                    }
                case .passage:
                    blocked.append(zone(axis: axis, coord: c, along: along, width: o.width, dir: dir, depth: 0.8))
                case .window:
                    windowZones.append(zone(axis: axis, coord: c, along: along, width: o.width, dir: dir, depth: 0.3))
                    windowSides.insert(index)
                }
            }
        }
    }

    // MARK: Prüfung

    func fits(_ rect: CGRect, _ symbol: FurnitureSymbol) -> Bool {
        guard rect.minX >= inner.minX - eps, rect.maxX <= inner.maxX + eps,
              rect.minY >= inner.minY - eps, rect.maxY <= inner.maxY + eps else { return false }
        if placed.contains(where: { overlaps($0.rect, rect) }) { return false }
        if blocked.contains(where: { overlaps($0, rect) }) { return false }
        if tallSymbols.contains(symbol), windowZones.contains(where: { overlaps($0, rect) }) { return false }
        return true
    }

    @discardableResult
    mutating func add(_ symbol: FurnitureSymbol, _ rect: CGRect, _ rotation: Int) -> FurnitureItem {
        let item = FurnitureItem(symbol: symbol, rect: rect, rotation: rotation)
        placed.append(item)
        return item
    }

    // MARK: Wandkandidaten

    private func wallLength(_ side: Side) -> CGFloat {
        (side == .top || side == .bottom) ? inner.width : inner.height
    }

    /// Rechteck an Wand `side`, Versatz `t` ab Innenkante, `a` entlang der Wand, `d` Tiefe.
    private func rect(_ side: Side, t: CGFloat, a: CGFloat, d: CGFloat) -> CGRect {
        switch side {
        case .top: CGRect(x: inner.minX + t, y: inner.minY + wallGap, width: a, height: d)
        case .bottom: CGRect(x: inner.minX + t, y: inner.maxY - wallGap - d, width: a, height: d)
        case .left: CGRect(x: inner.minX + wallGap, y: inner.minY + t, width: d, height: a)
        case .right: CGRect(x: inner.maxX - wallGap - d, y: inner.minY + t, width: d, height: a)
        }
    }

    private func offsets(_ side: Side, a: CGFloat, anchor: Anchor) -> [CGFloat] {
        let len = wallLength(side)
        guard len - a >= -eps else { return [] }
        let lo = wallGap, hi = len - a - wallGap
        if hi < lo { return [(len - a) / 2] }
        var grid: [CGFloat] = []
        var t = lo
        while t <= hi + eps { grid.append(t); t += step }
        if let last = grid.last, hi - last > eps { grid.append(hi) }
        switch anchor {
        case .start: return [lo, hi] + grid
        case .center:
            let mid = (lo + hi) / 2
            return [mid] + grid.sorted { abs($0 - mid) != abs($1 - mid) ? abs($0 - mid) < abs($1 - mid) : $0 < $1 }
        }
    }

    // MARK: Einzelteile

    @discardableResult
    mutating func placeAtWall(_ symbol: FurnitureSymbol, _ a: CGFloat, _ d: CGFloat, _ anchor: Anchor) -> FurnitureItem? {
        for side in sides {
            for t in offsets(side, a: a, anchor: anchor) {
                let r = rect(side, t: t, a: a, d: d)
                if fits(r, symbol) { return add(symbol, r, side.rotation) }
            }
        }
        return nil
    }

    /// Teil `a × d` vor der Vorderseite von `base` (mittig, `gap` Abstand).
    @discardableResult
    mutating func placeInFront(of base: FurnitureItem, _ symbol: FurnitureSymbol, _ a: CGFloat, _ d: CGFloat,
                               gaps: [CGFloat], chairRotation: Bool) -> FurnitureItem? {
        let b = base.rect
        for gap in gaps {
            let r: CGRect
            switch base.rotation {
            case 0: r = CGRect(x: b.midX - a / 2, y: b.maxY + gap, width: a, height: d)
            case 180: r = CGRect(x: b.midX - a / 2, y: b.minY - gap - d, width: a, height: d)
            case 90: r = CGRect(x: b.minX - gap - d, y: b.midY - a / 2, width: d, height: a)
            default: r = CGRect(x: b.maxX + gap, y: b.midY - a / 2, width: d, height: a)
            }
            if fits(r, symbol) {
                return add(symbol, r, chairRotation ? (base.rotation + 180) % 360 : base.rotation)
            }
        }
        return nil
    }

    // MARK: Zusammengesetzte Ausstattung

    mutating func placeDoubleBed() {
        let bedW: CGFloat = 1.8, bedD: CGFloat = 2.0, nsW: CGFloat = 0.45, nsD: CGFloat = 0.4
        for needBoth in [true, false] {
            for side in sides {
                for t in offsets(side, a: bedW, anchor: .center) {
                    let bed = rect(side, t: t, a: bedW, d: bedD)
                    guard fits(bed, .doubleBed) else { continue }
                    let left = rect(side, t: t - wallGap - nsW, a: nsW, d: nsD)
                    let right = rect(side, t: t + bedW + wallGap, a: nsW, d: nsD)
                    var probe = self
                    probe.add(.doubleBed, bed, side.rotation)
                    let okLeft = probe.fits(left, .nightstand), okRight = probe.fits(right, .nightstand)
                    if needBoth && !(okLeft && okRight) { continue }
                    add(.doubleBed, bed, side.rotation)
                    if okLeft { add(.nightstand, left, side.rotation) }
                    if okRight { add(.nightstand, right, side.rotation) }
                    return
                }
            }
        }
    }

    mutating func placeDiningSet() {
        let tableL: CGFloat = 1.8, tableW: CGFloat = 0.9, chair: CGFloat = 0.45
        let horizontalFirst = inner.width >= inner.height
        let center = CGPoint(x: inner.midX, y: inner.midY)
        var shifts: [(CGFloat, CGFloat)] = []
        let maxShift = max(inner.width, inner.height) / 2
        var dx = -maxShift
        while dx <= maxShift + eps {
            var dy = -maxShift
            while dy <= maxShift + eps { shifts.append((dx, dy)); dy += 0.1 }
            dx += 0.1
        }
        shifts.sort { l, r in
            let a = l.0 * l.0 + l.1 * l.1, b = r.0 * r.0 + r.1 * r.1
            if abs(a - b) > eps { return a < b }
            return l.0 != r.0 ? l.0 < r.0 : l.1 < r.1
        }
        var best: (table: CGRect, horizontal: Bool, chairs: [FurnitureItem])?
        for horizontal in [horizontalFirst, !horizontalFirst] {
            let size = horizontal ? CGSize(width: tableL, height: tableW) : CGSize(width: tableW, height: tableL)
            for s in shifts {
                let table = CGRect(x: center.x + s.0 - size.width / 2, y: center.y + s.1 - size.height / 2,
                                   width: size.width, height: size.height)
                guard fits(table, .diningTable) else { continue }
                var probe = self
                probe.add(.diningTable, table, horizontal ? 0 : 90)
                var chairs: [FurnitureItem] = []
                for k in 0..<6 {
                    let first = k < 3
                    let pos = (CGFloat(k % 3) * 2 + 1) / 6 * tableL
                    let r: CGRect, rot: Int
                    if horizontal {
                        let x = table.minX + pos - chair / 2
                        r = first ? CGRect(x: x, y: table.minY - wallGap - chair, width: chair, height: chair)
                                  : CGRect(x: x, y: table.maxY + wallGap, width: chair, height: chair)
                        rot = first ? 0 : 180
                    } else {
                        let y = table.minY + pos - chair / 2
                        r = first ? CGRect(x: table.minX - wallGap - chair, y: y, width: chair, height: chair)
                                  : CGRect(x: table.maxX + wallGap, y: y, width: chair, height: chair)
                        rot = first ? 270 : 90
                    }
                    if probe.fits(r, .chair) {
                        probe.add(.chair, r, rot)
                        chairs.append(FurnitureItem(symbol: .chair, rect: r, rotation: rot))
                    }
                }
                if best == nil || chairs.count > best!.chairs.count {
                    best = (table, horizontal, chairs)
                }
                if chairs.count == 6 { break }
            }
            if best?.chairs.count == 6 { break }
        }
        if let best {
            add(.diningTable, best.table, best.horizontal ? 0 : 90)
            placed.append(contentsOf: best.chairs)
        }
    }

    mutating func placeKitchen() {
        let depth: CGFloat = 0.6
        // Wände ohne Fenster zuerst, danach die längste.
        let all = Side.allCases
        let order = sides.enumerated().sorted { l, r in
            let wl = windowSides.contains(all.firstIndex(of: l.element)!) ? 1 : 0
            let wr = windowSides.contains(all.firstIndex(of: r.element)!) ? 1 : 0
            return wl != wr ? wl < wr : l.offset < r.offset
        }.map(\.element)
        for side in order {
            let wall = (side == .top || side == .bottom) ? outer.width : outer.height
            var length = min(wall - 0.3, 4.2)
            while length >= 2.0 - eps {
                for flip in [false, true] {
                    var pieces: [(FurnitureSymbol, CGFloat)] = [(.sink, 0.8)]
                    let filler = length - 0.8 - 0.6 - 0.6
                    if filler > 0.01 { pieces.append((.kitchenCounter, filler)) }
                    pieces.append(contentsOf: [(.hob, 0.6), (.fridge, 0.6)])
                    if flip { pieces.reverse() }
                    for t in offsets(side, a: length, anchor: .start) {
                        var probe = self
                        var cursor = t
                        var items: [FurnitureItem] = []
                        var ok = true
                        for (symbol, w) in pieces {
                            let r = rect(side, t: cursor, a: w, d: depth)
                            guard probe.fits(r, symbol) else { ok = false; break }
                            probe.add(symbol, r, side.rotation)
                            items.append(FurnitureItem(symbol: symbol, rect: r, rotation: side.rotation))
                            cursor += w
                        }
                        if ok { placed.append(contentsOf: items); return }
                    }
                }
                length -= 0.2
            }
        }
    }
}
