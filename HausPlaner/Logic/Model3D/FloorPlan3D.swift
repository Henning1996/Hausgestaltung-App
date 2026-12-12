import CoreGraphics
import Foundation

/// Oberflächen im 3D-Grundriss.
enum PlanMaterial3D: Equatable {
    // Bau
    case wall, innerWall, wallCap, glass, frame, door, foundation
    // Böden
    case wood, tile, stone, concrete, stairVoid
    // Außen
    case lawn, terrace, paving, bed, water
    // Möbel
    case oak, darkWood, fabric, accent, linen, ceramic, steel, worktop, cabinet, black, plant, pot

    /// Böden mit Muster (Dielen, Fliesen …), die je Meter wiederholt werden.
    var isPatterned: Bool {
        switch self {
        case .wood, .tile, .stone, .lawn, .terrace, .paving: true
        default: false
        }
    }
}

enum Shape3D: Equatable { case box, cylinder, sphere }

/// Ein Körper im 3D-Grundriss; `min`/`max` sind die Ecken seines Hüllquaders (x, Höhe y, z = Plan-y).
struct Solid3D: Equatable {
    var shape: Shape3D = .box
    var min: Vec3
    var max: Vec3
    var material: PlanMaterial3D

    func contains(_ p: Vec3) -> Bool {
        p.x >= min.x && p.x <= max.x && p.y >= min.y && p.y <= max.y && p.z >= min.z && p.z <= max.z
    }
}

/// Ein Geschoss als aufgeschnittenes Modell: Böden, Wände ohne Decke, Türen, Fenster, Möbel.
/// Entsteht bei jeder Änderung frisch aus dem Entwurf.
struct FloorPlan3D: Equatable {
    static let fullWallHeight = HouseModel3D.clearHeight
    static let lowWallHeight = 1.2
    static let capHeight = 0.03
    static let stairSteps = 15

    /// Bodenplatte und Bodenbelag je Raum.
    var floors: [Solid3D] = []
    /// Wände mit dunkler Oberkante, Fenster, Türen.
    var walls: [Solid3D] = []
    var furniture: [Solid3D] = []
    /// Grundstück und Außenflächen (nur im Erdgeschoss).
    var site: [Solid3D] = []
    /// Umriss aller Räume im Plan (für die Kamera).
    var footprint: CGRect = .zero
    var wallHeight = FloorPlan3D.fullWallHeight

    var isEmpty: Bool { floors.isEmpty }

    /// - Parameters:
    ///   - stairsUp: Die Treppe führt von hier nach oben (sonst wird nur das Treppenloch gezeigt).
    ///   - plot: Grundstück; `nil` blendet das Gelände aus (Obergeschoss).
    static func build(rooms: [PlanRoom], openings: [OpeningSpec], outdoor: [HouseModel3D.Area] = [], plot: CGSize? = nil,
                      wallHeight: Double = fullWallHeight, showFurniture: Bool = true, stairsUp: Bool = true) -> FloorPlan3D {
        var model = FloorPlan3D()
        model.wallHeight = wallHeight
        guard let first = rooms.first else { return model }
        model.footprint = rooms.dropFirst().reduce(first.rect) { $0.union($1.rect) }
        let edge = HouseModel3D.exteriorThickness / 2
        for room in rooms {
            model.floors.append(slab(room.rect.insetBy(dx: -edge, dy: -edge), from: -0.2, to: -0.01, .foundation))
            let isHole = room.type == .stairs && !stairsUp
            model.floors.append(slab(room.rect, from: -0.01, to: 0, isHole ? .stairVoid : floorMaterial(for: room.type)))
            if room.type == .stairs, stairsUp { model.furniture += stairs(in: room.rect) }
            if showFurniture {
                model.furniture += FurnitureLayout.items(for: room, openings: openings).flatMap(FurnitureSolids.solids)
            }
        }
        for wall in WallBuilder.walls(rooms: rooms) {
            model.walls += wallSolids(wall, openings: openings, height: wallHeight)
        }
        if let plot { model.site = siteSolids(outdoor: outdoor, plot: plot, footprint: model.footprint) }
        return model
    }

    static func floorMaterial(for type: RoomType) -> PlanMaterial3D {
        switch type {
        case .living, .dining, .kitchen, .bedroom, .child, .office, .stairs, .other: .wood
        case .bath, .wc: .tile
        case .hallway, .utility, .storage: .stone
        case .technical, .garage: .concrete
        }
    }

    private static func slab(_ rect: CGRect, from: Double, to: Double, _ material: PlanMaterial3D) -> Solid3D {
        Solid3D(min: Vec3(x: Double(rect.minX), y: from, z: Double(rect.minY)), max: Vec3(x: Double(rect.maxX), y: to, z: Double(rect.maxY)),
                material: material)
    }

    // MARK: Wände

    private static func wallSolids(_ wall: WallSegment, openings: [OpeningSpec], height: Double) -> [Solid3D] {
        let thick = wall.kind == .exterior && !wall.facesVoid
        let half = (thick ? HouseModel3D.exteriorThickness : HouseModel3D.interiorThickness) / 2
        let horizontal = wall.axis == .horizontal
        let across = Double(horizontal ? wall.start.y : wall.start.x)
        let lo = Double(horizontal ? wall.start.x : wall.start.y), hi = Double(horizontal ? wall.end.x : wall.end.y)
        let material: PlanMaterial3D = thick ? .wall : .innerWall
        var result: [Solid3D] = []
        /// Quader entlang der Wand von `a` bis `b`, quer von `c0` bis `c1` (relativ zur Wandachse).
        func add(_ a: Double, _ b: Double, _ y0: Double, _ y1: Double, _ material: PlanMaterial3D, _ c0: Double, _ c1: Double) {
            guard b - a > 1e-6, y1 - y0 > 1e-6 else { return }
            result.append(horizontal
                ? Solid3D(min: Vec3(x: a, y: y0, z: across + c0), max: Vec3(x: b, y: y1, z: across + c1), material: material)
                : Solid3D(min: Vec3(x: across + c0, y: y0, z: a), max: Vec3(x: across + c1, y: y1, z: b), material: material))
        }
        /// Wandstück; reicht es bis zur Schnittkante, bekommt es die dunkle Oberkante.
        func solidWall(_ a: Double, _ b: Double, _ y0: Double, _ y1: Double) {
            let top = Swift.min(y1, height)
            add(a, b, y0, top, material, -half, half)
            if y1 >= height - 1e-6 { add(a, b, height, height + capHeight, .wallCap, -half, half) }
        }
        let holes = openings.compactMap { spec -> (lo: Double, hi: Double, spec: OpeningSpec)? in
            guard spec.axis == wall.axis else { return nil }
            let specAcross = Double(horizontal ? spec.center.y : spec.center.x)
            let along = Double(horizontal ? spec.center.x : spec.center.y)
            let a = along - Double(spec.width) / 2, b = along + Double(spec.width) / 2
            guard abs(specAcross - across) <= 0.05, a >= lo - 0.01, b <= hi + 0.01 else { return nil }
            return (Swift.max(a, lo), Swift.min(b, hi), spec)
        }.sorted { $0.lo < $1.lo }
        // Wände laufen an den Enden um die halbe Wandstärke weiter, damit Ecken geschlossen sind.
        var cursor = lo - half
        for hole in holes where hole.lo >= cursor - 1e-9 {
            solidWall(cursor, hole.lo, 0, height)
            let head = hole.spec.kind == .passage ? 2.2 : HouseModel3D.headHeight
            if height > head { solidWall(hole.lo, hole.hi, head, height) }
            let top = Swift.min(head, height)
            switch hole.spec.kind {
            case .window:
                let sill = Double(hole.spec.width) >= HouseModel3D.floorWindowWidth ? 0 : HouseModel3D.sillHeight
                if sill > 0 { add(hole.lo, hole.hi, 0, sill, material, -half, half) }
                add(hole.lo, hole.hi, sill, top, .glass, -0.015, 0.015)
                let bar = 0.05
                add(hole.lo, hole.hi, sill, sill + bar, .frame, -0.04, 0.04)
                if height > head { add(hole.lo, hole.hi, head - bar, head, .frame, -0.04, 0.04) }
                add(hole.lo, hole.lo + bar, sill, top, .frame, -0.04, 0.04)
                add(hole.hi - bar, hole.hi, sill, top, .frame, -0.04, 0.04)
            case .entrance:
                add(hole.lo, hole.hi, 0, top, .door, -0.03, 0.03)
            case .door:
                // Türblatt offen, rechtwinklig zur Wand, am Band angeschlagen.
                let hinge = hole.spec.hingeAtStart ? hole.lo : hole.hi - 0.04
                let reach = Double(hole.spec.swingSign >= 0 ? 1 : -1) * (hole.hi - hole.lo)
                add(hinge, hinge + 0.04, 0, top, .door, Swift.min(0, reach), Swift.max(0, reach))
            case .passage:
                break
            }
            cursor = hole.hi
        }
        solidWall(cursor, hi + half, 0, height)
        return result
    }

    // MARK: Treppe

    /// Gerade Treppe entlang der langen Raumseite; jede Stufe steht als Block auf dem Boden.
    static func stairs(in rect: CGRect) -> [Solid3D] {
        let inner = rect.insetBy(dx: 0.12, dy: 0.12)
        guard inner.width > 0.5, inner.height > 0.5 else { return [] }
        let alongX = inner.width >= inner.height
        let length = Double(alongX ? inner.width : inner.height)
        let tread = length / Double(stairSteps), rise = HouseModel3D.storeyHeight / Double(stairSteps)
        return (0..<stairSteps).map { i in
            let a = Double(i) * tread, b = a + tread, top = Double(i + 1) * rise
            return alongX
                ? Solid3D(min: Vec3(x: Double(inner.minX) + a, y: 0, z: Double(inner.minY)),
                          max: Vec3(x: Double(inner.minX) + b, y: top, z: Double(inner.maxY)), material: .oak)
                : Solid3D(min: Vec3(x: Double(inner.minX), y: 0, z: Double(inner.minY) + a),
                          max: Vec3(x: Double(inner.maxX), y: top, z: Double(inner.minY) + b), material: .oak)
        }
    }

    // MARK: Grundstück

    private static func siteSolids(outdoor: [HouseModel3D.Area], plot: CGSize, footprint: CGRect) -> [Solid3D] {
        // Ohne Grundstücksmaße: Rasen rund ums Haus.
        var ground = footprint.insetBy(dx: -4, dy: -4)
        if plot.width > 0, plot.height > 0 { ground = ground.insetBy(dx: 2, dy: 2).union(CGRect(origin: .zero, size: plot)) }
        var result = [slab(ground, from: -0.3, to: -0.2, .lawn)]
        for area in outdoor {
            let r = area.rect
            switch area.kind {
            case .lawn: break
            case .bed: result.append(slab(r, from: -0.2, to: -0.12, .bed))
            case .terrace: result.append(slab(r, from: -0.2, to: -0.03, .terrace))
            case .driveway, .parking, .path, .other, .carport: result.append(slab(r, from: -0.2, to: -0.16, .paving))
            case .pool:
                result.append(slab(r, from: -0.2, to: -0.1, .paving))
                result.append(slab(r.insetBy(dx: 0.25, dy: 0.25), from: -0.2, to: -0.08, .water))
            case .garage, .shed:
                // Wie das Haus: offen von oben, mit Wänden ringsum.
                result.append(slab(r, from: -0.2, to: -0.05, .concrete))
                let t: CGFloat = 0.2, h = area.kind == .garage ? 2.3 : 2.0
                let sides = [CGRect(x: r.minX, y: r.minY, width: r.width, height: t), CGRect(x: r.minX, y: r.maxY - t, width: r.width, height: t),
                             CGRect(x: r.minX, y: r.minY, width: t, height: r.height), CGRect(x: r.maxX - t, y: r.minY, width: t, height: r.height)]
                for side in sides {
                    result.append(slab(side, from: -0.05, to: h, .wall))
                    result.append(slab(side, from: h, to: h + capHeight, .wallCap))
                }
            }
            if area.kind == .carport {
                let post: CGFloat = 0.14
                for x in [r.minX, r.maxX - post] {
                    for y in [r.minY, r.maxY - post] {
                        result.append(slab(CGRect(x: x, y: y, width: post, height: post), from: -0.16, to: 2.3, .darkWood))
                    }
                }
            }
        }
        return result
    }
}

// MARK: - Möbel

/// Macht aus einem Möbelsymbol des 2D-Plans einfache Körper (Bett mit Kissen, Sofa mit Lehne …).
enum FurnitureSolids {
    static func solids(for item: FurnitureItem) -> [Solid3D] {
        var b = Builder(item: item)
        let a = b.a, d = b.d
        switch item.symbol {
        case .doubleBed, .singleBed:
            b.box(0, a, 0, d, 0.08, 0.30, .oak)
            b.box(0, a, 0, 0.08, 0, 0.95, .oak)
            b.box(0.04, a - 0.04, 0.08, d - 0.04, 0.30, 0.50, .linen)
            b.box(0.02, a - 0.02, 0.75, d - 0.02, 0.50, 0.55, .accent)
            if item.symbol == .doubleBed {
                b.box(0.12, a / 2 - 0.06, 0.16, 0.58, 0.50, 0.61, .linen)
                b.box(a / 2 + 0.06, a - 0.12, 0.16, 0.58, 0.50, 0.61, .linen)
            } else {
                b.box(0.12, a - 0.12, 0.16, 0.58, 0.50, 0.61, .linen)
            }
        case .nightstand:
            b.box(0, a, 0, d, 0, 0.45, .oak)
            b.box(a / 2 - 0.06, a / 2 + 0.06, d / 2 - 0.06, d / 2 + 0.06, 0.45, 0.75, .linen, .cylinder)
        case .wardrobe:
            b.box(0, a, 0, d, 0, 2.1, .cabinet)
            b.box(a / 2 - 0.006, a / 2 + 0.006, d - 0.01, d + 0.004, 0.05, 2.05, .darkWood)
        case .shelf:
            b.box(0, a, 0, d, 0, 1.8, .oak)
            for y in [0.45, 0.9, 1.35] { b.box(0.03, a - 0.03, 0.03, d + 0.004, y, y + 0.3, .darkWood) }
        case .sofa, .armchair:
            b.box(0, a, 0, d, 0.05, 0.40, .fabric)
            b.box(0, a, 0, 0.22, 0.40, 0.82, .fabric)
            b.box(0, 0.16, 0.22, d, 0.40, 0.60, .fabric)
            b.box(a - 0.16, a, 0.22, d, 0.40, 0.60, .fabric)
            let seats = item.symbol == .sofa ? 3 : 1, width = (a - 0.36) / Double(seats)
            for i in 0..<seats {
                let x = 0.18 + Double(i) * width
                b.box(x + 0.01, x + width - 0.01, 0.24, d - 0.02, 0.40, 0.48, .linen)
            }
            if item.symbol == .sofa {
                b.box(0.22, 0.60, 0.20, 0.34, 0.48, 0.78, .accent)
                b.box(a - 0.60, a - 0.22, 0.20, 0.34, 0.48, 0.78, .accent)
            }
        case .coffeeTable:
            b.table(top: 0.40, thickness: 0.04, .oak, legs: .darkWood)
        case .diningTable:
            b.table(top: 0.75, thickness: 0.04, .oak, legs: .oak)
        case .desk:
            b.table(top: 0.74, thickness: 0.03, .oak, legs: .black)
        case .chair:
            b.table(top: 0.46, thickness: 0.05, .fabric, legs: .oak, leg: 0.035)
            b.box(0, a, 0, 0.05, 0.46, 0.90, .fabric)
        case .officeChair:
            b.box(a / 2 - 0.03, a / 2 + 0.03, d / 2 - 0.03, d / 2 + 0.03, 0.05, 0.42, .black, .cylinder)
            b.box(0.08, a - 0.08, 0.08, d - 0.08, 0, 0.05, .black, .cylinder)
            b.box(0.06, a - 0.06, 0.06, d - 0.04, 0.42, 0.50, .black)
            b.box(0.08, a - 0.08, 0.04, 0.10, 0.50, 0.95, .black)
        case .kitchenCounter, .sink, .hob:
            b.box(0, a, 0, d - 0.02, 0, 0.86, .cabinet)
            b.box(0, a, 0, d, 0.86, 0.90, .worktop)
            if item.symbol == .sink {
                b.box(0.12, a - 0.12, 0.12, d - 0.12, 0.90, 0.905, .steel)
                b.box(a / 2 - 0.015, a / 2 + 0.015, 0.05, 0.08, 0.90, 1.15, .steel, .cylinder)
            } else if item.symbol == .hob {
                b.box(0.04, a - 0.04, 0.06, d - 0.06, 0.90, 0.906, .black)
            }
        case .fridge:
            b.box(0, a, 0, d, 0, 1.9, .steel)
        case .toilet:
            b.box(0, a, 0, 0.18, 0, 0.78, .ceramic)
            b.box(0.02, a - 0.02, 0.18, d, 0, 0.42, .ceramic, .cylinder)
        case .washbasin:
            b.box(0, a, 0, d, 0.25, 0.80, .oak)
            b.box(0, a, 0, d, 0.80, 0.86, .ceramic)
            b.box(a / 2 - 0.015, a / 2 + 0.015, 0.04, 0.07, 0.86, 1.02, .steel, .cylinder)
        case .shower:
            b.box(0, a, 0, d, 0, 0.05, .ceramic)
            b.box(0, a, d - 0.02, d, 0.05, 2.0, .glass)
            b.box(a - 0.02, a, 0, d, 0.05, 2.0, .glass)
            b.box(0.05, 0.09, 0.02, 0.06, 0.05, 2.05, .steel, .cylinder)
        case .bathtub:
            b.box(0, a, 0, d, 0, 0.56, .ceramic)
            b.box(0.08, a - 0.08, 0.08, d - 0.08, 0.56, 0.565, .water)
        case .washer, .dryer:
            b.box(0, a, 0, d, 0, 0.85, .ceramic)
            b.box(0.12, a - 0.12, d - 0.005, d + 0.006, 0.25, 0.25 + (a - 0.24), .black, .cylinder)
        case .plant:
            b.box(a * 0.25, a * 0.75, d * 0.25, d * 0.75, 0, 0.35, .pot, .cylinder)
            b.box(0, a, 0, d, 0.30, 0.30 + Swift.max(a, d), .plant, .sphere)
        }
        return b.out
    }

    /// Baut Teile in Möbel-Koordinaten: `x` entlang der Rückseite, `d` von der Rückseite nach vorn, `y` Höhe.
    private struct Builder {
        let item: FurnitureItem
        var out: [Solid3D] = []

        /// Länge entlang der Rückseite und Tiefe.
        var a: Double { Double(item.rotation % 180 == 0 ? item.rect.width : item.rect.height) }
        var d: Double { Double(item.rotation % 180 == 0 ? item.rect.height : item.rect.width) }

        mutating func box(_ x0: Double, _ x1: Double, _ d0: Double, _ d1: Double, _ y0: Double, _ y1: Double,
                          _ material: PlanMaterial3D, _ shape: Shape3D = .box) {
            let r = item.rect
            let (xa, xb, za, zb): (Double, Double, Double, Double)
            switch ((item.rotation % 360) + 360) % 360 {
            case 0: (xa, xb, za, zb) = (Double(r.minX) + x0, Double(r.minX) + x1, Double(r.minY) + d0, Double(r.minY) + d1)
            case 180: (xa, xb, za, zb) = (Double(r.maxX) - x1, Double(r.maxX) - x0, Double(r.maxY) - d1, Double(r.maxY) - d0)
            case 90: (xa, xb, za, zb) = (Double(r.maxX) - d1, Double(r.maxX) - d0, Double(r.minY) + x0, Double(r.minY) + x1)
            default: (xa, xb, za, zb) = (Double(r.minX) + d0, Double(r.minX) + d1, Double(r.maxY) - x1, Double(r.maxY) - x0)
            }
            out.append(Solid3D(shape: shape, min: Vec3(x: xa, y: y0, z: za), max: Vec3(x: xb, y: y1, z: zb), material: material))
        }

        /// Platte auf vier Beinen.
        mutating func table(top: Double, thickness: Double, _ material: PlanMaterial3D, legs: PlanMaterial3D, leg: Double = 0.05) {
            box(0, a, 0, d, top - thickness, top, material)
            let inset = 0.04
            for x in [inset, a - inset - leg] {
                for z in [inset, d - inset - leg] {
                    box(x, x + leg, z, z + leg, 0, top - thickness, legs)
                }
            }
        }
    }
}

extension Variant {
    /// Der 3D-Grundriss eines Geschosses zum aktuellen Stand des Entwurfs.
    func floorPlan3D(project: Project, floor: Int, showFurniture: Bool, lowWalls: Bool) -> FloorPlan3D {
        let levels = Set((rooms ?? []).map(\.floor))
        let outdoor = (outdoorAreas ?? []).map { HouseModel3D.Area(kind: $0.kind, rect: CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth)) }
        let lowest = floor == (levels.min() ?? 0)
        return FloorPlan3D.build(
            rooms: planRooms(floor: floor),
            openings: (openings ?? []).filter { $0.floor == floor }.map(\.spec),
            outdoor: lowest ? outdoor : [],
            plot: lowest ? CGSize(width: project.plotWidth, height: project.plotDepth) : nil,
            wallHeight: lowWalls ? FloorPlan3D.lowWallHeight : FloorPlan3D.fullWallHeight,
            showFurniture: showFurniture,
            stairsUp: levels.contains { $0 > floor })
    }
}
