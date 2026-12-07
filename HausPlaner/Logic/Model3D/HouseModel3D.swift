import CoreGraphics
import Foundation

/// Dachform des Hauses.
enum RoofShape: String, CaseIterable, Identifiable {
    case flat, gable, hip, pent

    var id: String { rawValue }

    var label: String {
        switch self {
        case .flat: "Flachdach"
        case .gable: "Satteldach"
        case .hip: "Walmdach"
        case .pent: "Pultdach"
        }
    }

    /// Übliche Neigung in Grad.
    var pitchDegrees: Double {
        switch self {
        case .flat: 0
        case .gable: 35
        case .hip: 25
        case .pent: 10
        }
    }
}

enum Material3D: Equatable {
    case wall, innerWall, glass, door, floor, slab, roof
    case ground, lawn, terrace, paving, bed, water, building, post, carportRoof
}

/// Achsparalleler Quader.
struct Box3D: Equatable {
    var min: Vec3
    var max: Vec3
    var material: Material3D

    func contains(_ p: Vec3) -> Bool {
        p.x >= min.x && p.x <= max.x && p.y >= min.y && p.y <= max.y && p.z >= min.z && p.z <= max.z
    }
}

struct Tri3D: Equatable {
    var a: Vec3
    var b: Vec3
    var c: Vec3
}

/// Höhe der Dachfläche über der Traufe, über dem Rechteck `bounds` (Plan-Koordinaten).
struct RoofField {
    var shape: RoofShape
    var bounds: CGRect

    func height(x: Double, z: Double) -> Double {
        let slope = tan(shape.pitchDegrees * .pi / 180)
        let left = x - Double(bounds.minX), right = Double(bounds.maxX) - x
        let top = z - Double(bounds.minY), bottom = Double(bounds.maxY) - z
        let ridgeAlongX = bounds.width >= bounds.height
        let d: Double
        switch shape {
        case .flat: d = 0
        case .gable: d = ridgeAlongX ? Swift.min(top, bottom) : Swift.min(left, right)
        case .hip: d = Swift.min(Swift.min(left, right), Swift.min(top, bottom))
        case .pent: d = ridgeAlongX ? top : left
        }
        return Swift.max(0, d) * slope
    }
}

/// Das Haus mit Grundstück als einfache Körper – entsteht bei jedem Öffnen frisch aus dem Entwurf.
struct HouseModel3D {
    struct Floor {
        var rooms: [PlanRoom]
        var openings: [OpeningSpec]
    }

    struct Area {
        var kind: OutdoorKind
        var rect: CGRect
    }

    /// Lichte Raumhöhe und Geschosshöhe (mit Decke).
    static let clearHeight = 2.55
    static let storeyHeight = 2.80
    static let sillHeight = 0.90
    static let headHeight = 2.10
    /// Ab dieser Breite reicht ein Fenster bis zum Boden (Terrassentür).
    static let floorWindowWidth = 2.0
    static let overhang = 0.30
    static let exteriorThickness = 0.30
    static let interiorThickness = 0.115

    /// Je Geschoss: Boden bzw. Decke darunter, Wände, Glas, Türen.
    var storeys: [[Box3D]] = []
    /// Oberste Decke bzw. Flachdach.
    var roof: [Box3D] = []
    var roofTriangles: [Tri3D] = []
    /// Giebel und Wandstreifen zwischen Wandkrone und geneigtem Dach.
    var gableTriangles: [Tri3D] = []
    var site: [Box3D] = []
    /// Höchster Punkt des Hauses.
    var height: Double = 0
    /// Umriss aller Räume im Plan (für die Kamera).
    var footprint: CGRect = .zero

    static func build(floors: [Floor], outdoor: [Area], plot: CGSize, roof shape: RoofShape) -> HouseModel3D {
        var model = HouseModel3D()
        model.site = siteBoxes(outdoor: outdoor, plot: plot)
        let floors = Array(floors.prefix { !$0.rooms.isEmpty })
        guard let top = floors.last else { return model }
        let allRects = floors.flatMap { $0.rooms.map(\.rect) }
        model.footprint = allRects.dropFirst().reduce(allRects[0]) { $0.union($1) }
        for (index, floor) in floors.enumerated() {
            let base = Double(index) * storeyHeight
            var boxes: [Box3D] = []
            // Boden: unten die Bodenplatte je Raum, darüber die Decke über dem ganzen Geschoss darunter.
            let slabRects = index == 0 ? floor.rooms.map(\.rect) : floors[index - 1].rooms.map(\.rect)
            for rect in slabRects {
                boxes.append(slab(rect.insetBy(dx: -exteriorThickness / 2, dy: -exteriorThickness / 2),
                                  from: index == 0 ? -0.2 : base - (storeyHeight - clearHeight), to: base, material: index == 0 ? .floor : .slab))
            }
            // Oben liegt auf der Decke ein Bodenbelag je Raum, damit sich Boden und Wand unterscheiden.
            if index > 0 {
                for room in floor.rooms { boxes.append(slab(room.rect, from: base, to: base + 0.01, material: .floor)) }
            }
            for wall in WallBuilder.walls(rooms: floor.rooms) {
                boxes += wallBoxes(wall, openings: floor.openings, base: base)
            }
            model.storeys.append(boxes)
        }
        let wallTop = Double(floors.count - 1) * storeyHeight + clearHeight
        let eave = wallTop + (storeyHeight - clearHeight)
        for room in top.rooms {
            model.roof.append(slab(room.rect.insetBy(dx: -exteriorThickness / 2, dy: -exteriorThickness / 2), from: wallTop, to: eave,
                                   material: shape == .flat ? .roof : .slab))
        }
        model.height = eave
        if shape != .flat {
            let rects = top.rooms.map(\.rect)
            let bounds = rects.dropFirst().reduce(rects[0]) { $0.union($1) }.insetBy(dx: -overhang, dy: -overhang)
            let field = RoofField(shape: shape, bounds: bounds)
            model.roofTriangles = roofSurface(field: field, rects: rects, eave: eave)
            model.gableTriangles = gables(field: field, walls: WallBuilder.walls(rooms: top.rooms), eave: eave)
            model.height = model.roofTriangles.flatMap { [$0.a.y, $0.b.y, $0.c.y] }.max() ?? eave
        }
        return model
    }

    private static func slab(_ rect: CGRect, from: Double, to: Double, material: Material3D) -> Box3D {
        Box3D(min: Vec3(x: Double(rect.minX), y: from, z: Double(rect.minY)), max: Vec3(x: Double(rect.maxX), y: to, z: Double(rect.maxY)),
              material: material)
    }

    // MARK: Wände

    private static func wallBoxes(_ wall: WallSegment, openings: [OpeningSpec], base: Double) -> [Box3D] {
        let thick = wall.kind == .exterior && !wall.facesVoid
        let half = (thick ? exteriorThickness : interiorThickness) / 2
        let horizontal = wall.axis == .horizontal
        let across = Double(horizontal ? wall.start.y : wall.start.x)
        let lo = Double(horizontal ? wall.start.x : wall.start.y), hi = Double(horizontal ? wall.end.x : wall.end.y)
        let material: Material3D = thick ? .wall : .innerWall
        func box(_ a: Double, _ b: Double, _ y0: Double, _ y1: Double, _ material: Material3D, half: Double) -> Box3D {
            horizontal
                ? Box3D(min: Vec3(x: a, y: base + y0, z: across - half), max: Vec3(x: b, y: base + y1, z: across + half), material: material)
                : Box3D(min: Vec3(x: across - half, y: base + y0, z: a), max: Vec3(x: across + half, y: base + y1, z: b), material: material)
        }
        let holes = openings.compactMap { spec -> (lo: Double, hi: Double, spec: OpeningSpec)? in
            guard spec.axis == wall.axis else { return nil }
            let specAcross = Double(horizontal ? spec.center.y : spec.center.x)
            let along = Double(horizontal ? spec.center.x : spec.center.y)
            let a = along - Double(spec.width) / 2, b = along + Double(spec.width) / 2
            guard abs(specAcross - across) <= 0.05, a >= lo - 0.01, b <= hi + 0.01 else { return nil }
            return (Swift.max(a, lo), Swift.min(b, hi), spec)
        }.sorted { $0.lo < $1.lo }
        var result: [Box3D] = []
        // Außenwände laufen an den Ecken um die halbe Wandstärke weiter, damit die Ecke geschlossen ist.
        var cursor = thick ? lo - half : lo
        let end = thick ? hi + half : hi
        for hole in holes where hole.lo >= cursor - 1e-9 {
            if hole.lo - cursor > 1e-6 { result.append(box(cursor, hole.lo, 0, clearHeight, material, half: half)) }
            let head = hole.spec.kind == .passage ? 2.2 : headHeight
            result.append(box(hole.lo, hole.hi, head, clearHeight, material, half: half))
            switch hole.spec.kind {
            case .window:
                let sill = Double(hole.spec.width) >= floorWindowWidth ? 0 : sillHeight
                if sill > 0 { result.append(box(hole.lo, hole.hi, 0, sill, material, half: half)) }
                result.append(box(hole.lo, hole.hi, sill, head, .glass, half: 0.02))
            case .entrance:
                result.append(box(hole.lo, hole.hi, 0, head, .door, half: 0.03))
            case .door, .passage:
                break
            }
            cursor = hole.hi
        }
        if end - cursor > 1e-6 { result.append(box(cursor, end, 0, clearHeight, material, half: half)) }
        return result
    }

    // MARK: Dach

    /// Dachfläche als Dreiecke: ein Raster über dem Dachrechteck, nur über dem Haus (mit Überstand).
    private static func roofSurface(field: RoofField, rects: [CGRect], eave: Double) -> [Tri3D] {
        let bounds = field.bounds
        let covered = rects.map { $0.insetBy(dx: -overhang, dy: -overhang) }
        // Gerade Zellenzahl: First und Grat liegen auf einer Rasterlinie.
        func cells(_ length: CGFloat) -> Int { Swift.max(2, Int((Double(length) / 0.25).rounded(.up)) / 2 * 2) }
        let nx = cells(bounds.width), nz = cells(bounds.height)
        let dx = Double(bounds.width) / Double(nx), dz = Double(bounds.height) / Double(nz)
        func point(_ i: Int, _ j: Int) -> Vec3 {
            let x = Double(bounds.minX) + Double(i) * dx, z = Double(bounds.minY) + Double(j) * dz
            return Vec3(x: x, y: eave + field.height(x: x, z: z), z: z)
        }
        var result: [Tri3D] = []
        for i in 0..<nx {
            for j in 0..<nz {
                let centre = CGPoint(x: Double(bounds.minX) + (Double(i) + 0.5) * dx, y: Double(bounds.minY) + (Double(j) + 0.5) * dz)
                guard covered.contains(where: { $0.contains(centre) }) else { continue }
                let p00 = point(i, j), p10 = point(i + 1, j), p01 = point(i, j + 1), p11 = point(i + 1, j + 1)
                result.append(Tri3D(a: p00, b: p01, c: p11))
                result.append(Tri3D(a: p00, b: p11, c: p10))
            }
        }
        return result
    }

    /// Schließt die Fassade zwischen Wandkrone und geneigtem Dach (Giebeldreiecke, Streifen an der Traufe).
    private static func gables(field: RoofField, walls: [WallSegment], eave: Double) -> [Tri3D] {
        var result: [Tri3D] = []
        for wall in walls where wall.kind == .exterior && !wall.facesVoid {
            let steps = Swift.max(1, Int((Double(wall.length) / 0.25).rounded(.up)))
            func point(_ t: Double) -> (x: Double, z: Double) {
                (Double(wall.start.x) + (Double(wall.end.x) - Double(wall.start.x)) * t, Double(wall.start.y) + (Double(wall.end.y) - Double(wall.start.y)) * t)
            }
            for step in 0..<steps {
                let p = point(Double(step) / Double(steps)), q = point(Double(step + 1) / Double(steps))
                let hp = field.height(x: p.x, z: p.z), hq = field.height(x: q.x, z: q.z)
                guard hp > 1e-6 || hq > 1e-6 else { continue }
                let p0 = Vec3(x: p.x, y: eave, z: p.z), q0 = Vec3(x: q.x, y: eave, z: q.z)
                let p1 = Vec3(x: p.x, y: eave + hp, z: p.z), q1 = Vec3(x: q.x, y: eave + hq, z: q.z)
                result.append(Tri3D(a: p0, b: q0, c: q1))
                result.append(Tri3D(a: p0, b: q1, c: p1))
            }
        }
        return result
    }

    // MARK: Grundstück

    private static func siteBoxes(outdoor: [Area], plot: CGSize) -> [Box3D] {
        var result = [slab(CGRect(origin: .zero, size: plot), from: -0.3, to: -0.2, material: .ground)]
        for area in outdoor {
            let r = area.rect
            switch area.kind {
            case .lawn: result.append(slab(r, from: -0.2, to: -0.17, material: .lawn))
            case .bed: result.append(slab(r, from: -0.2, to: -0.12, material: .bed))
            case .terrace: result.append(slab(r, from: -0.2, to: -0.02, material: .terrace))
            case .driveway, .parking, .path, .other: result.append(slab(r, from: -0.2, to: -0.15, material: .paving))
            case .pool:
                result.append(slab(r, from: -0.2, to: -0.1, material: .paving))
                result.append(slab(r.insetBy(dx: 0.25, dy: 0.25), from: -0.2, to: -0.08, material: .water))
            case .garage: result.append(slab(r, from: -0.2, to: 2.6, material: .building))
            case .shed: result.append(slab(r, from: -0.2, to: 2.2, material: .building))
            case .carport:
                result.append(slab(r, from: -0.2, to: -0.15, material: .paving))
                let post: CGFloat = 0.14
                for x in [r.minX, r.maxX - post] {
                    for y in [r.minY, r.maxY - post] {
                        result.append(slab(CGRect(x: x, y: y, width: post, height: post), from: -0.15, to: 2.3, material: .post))
                    }
                }
                result.append(slab(r.insetBy(dx: -0.15, dy: -0.15), from: 2.3, to: 2.45, material: .carportRoof))
            }
        }
        return result
    }
}

extension Variant {
    /// Dachform dieses Entwurfs; ohne eigene Wahl Flachdach, wenn der Bebauungsplan es verlangt, sonst Satteldach.
    var roofShape: RoofShape {
        get { RoofShape(rawValue: roofRaw) ?? (project?.ruleFlatRoofRequired == true ? .flat : .gable) }
        set { roofRaw = newValue.rawValue }
    }

    /// Das 3D-Modell zum aktuellen Stand des Entwurfs.
    func model3D(project: Project) -> HouseModel3D {
        let levels = Set((rooms ?? []).map(\.floor)).sorted()
        let floors = levels.map { level in
            HouseModel3D.Floor(rooms: planRooms(floor: level), openings: (openings ?? []).filter { $0.floor == level }.map(\.spec))
        }
        let outdoor = (outdoorAreas ?? []).map { HouseModel3D.Area(kind: $0.kind, rect: CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth)) }
        return HouseModel3D.build(floors: floors, outdoor: outdoor, plot: CGSize(width: project.plotWidth, height: project.plotDepth), roof: roofShape)
    }
}
