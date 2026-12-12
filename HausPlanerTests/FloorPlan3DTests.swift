import XCTest
import CoreGraphics
import SceneKit
@testable import HausPlaner

final class FloorPlan3DTests: XCTestCase {
    private func room(_ key: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ d: CGFloat, type: RoomType = .living) -> PlanRoom {
        PlanRoom(key: key, name: key, type: type, rect: CGRect(x: x, y: y, width: w, height: d))
    }

    private func opening(_ kind: OpeningKind, x: CGFloat, y: CGFloat, axis: Axis = .horizontal, width: CGFloat = 1.0,
                         swing: Int = 1, hingeAtStart: Bool = true) -> OpeningSpec {
        OpeningSpec(kind: kind, center: CGPoint(x: x, y: y), axis: axis, width: width, swingSign: swing, hingeAtStart: hingeAtStart)
    }

    /// Feste Körper (ohne Glas) an einem Punkt.
    private func solid(_ solids: [Solid3D], at p: Vec3) -> [Solid3D] {
        solids.filter { $0.material != .glass && $0.contains(p) }
    }

    // MARK: Böden

    func testEmptyFloorGivesEmptyModel() {
        XCTAssertTrue(FloorPlan3D.build(rooms: [], openings: []).isEmpty)
    }

    func testFloorCoveringFollowsRoomType() {
        let model = FloorPlan3D.build(rooms: [room("wohnen", 0, 0, 5, 4), room("bad", 5, 0, 3, 4, type: .bath),
                                              room("diele", 0, 4, 8, 2, type: .hallway)], openings: [], showFurniture: false)
        func covering(_ x: Double, _ z: Double) -> PlanMaterial3D? {
            model.floors.first { $0.material != .foundation && $0.contains(Vec3(x: x, y: -0.005, z: z)) }?.material
        }
        XCTAssertEqual(covering(2, 2), .wood)
        XCTAssertEqual(covering(6, 2), .tile)
        XCTAssertEqual(covering(4, 5), .stone)
        XCTAssertEqual(model.footprint, CGRect(x: 0, y: 0, width: 8, height: 6))
    }

    // MARK: Wände

    func testWallsAreOpenOnTopAndCarryADarkCap() {
        let model = FloorPlan3D.build(rooms: [room("a", 0, 0, 5, 4)], openings: [], showFurniture: false)
        XCTAssertEqual(solid(model.walls, at: Vec3(x: 2.5, y: 1.0, z: 0)).map(\.material), [.wall])
        XCTAssertEqual(solid(model.walls, at: Vec3(x: 2.5, y: FloorPlan3D.fullWallHeight + 0.01, z: 0)).map(\.material), [.wallCap])
        // Keine Decke: Über der Raummitte ist nichts.
        XCTAssertTrue((model.walls + model.floors).allSatisfy { !$0.contains(Vec3(x: 2.5, y: 2.0, z: 2)) })
        XCTAssertLessThanOrEqual(model.walls.map(\.max.y).max() ?? 0, FloorPlan3D.fullWallHeight + FloorPlan3D.capHeight + 1e-9)
    }

    func testCornersAreClosed() {
        let model = FloorPlan3D.build(rooms: [room("a", 0, 0, 5, 4)], openings: [], showFurniture: false)
        XCTAssertFalse(solid(model.walls, at: Vec3(x: -0.1, y: 1, z: -0.1)).isEmpty)
        XCTAssertFalse(solid(model.walls, at: Vec3(x: 5.1, y: 1, z: 4.1)).isEmpty)
    }

    func testInteriorWallIsThinnerThanFacade() {
        let model = FloorPlan3D.build(rooms: [room("a", 0, 0, 4, 4), room("b", 4, 0, 4, 4)], openings: [], showFurniture: false)
        XCTAssertEqual(solid(model.walls, at: Vec3(x: 4.0, y: 1, z: 2)).map(\.material), [.innerWall])
        XCTAssertTrue(solid(model.walls, at: Vec3(x: 4.1, y: 1, z: 2)).isEmpty)
        XCTAssertFalse(solid(model.walls, at: Vec3(x: 0.1, y: 1, z: 2)).isEmpty)
    }

    func testWindowHasParapetGlassAndLintel() {
        let model = FloorPlan3D.build(rooms: [room("a", 0, 0, 5, 4)], openings: [opening(.window, x: 2.5, y: 0, width: 1.2)], showFurniture: false)
        XCTAssertEqual(solid(model.walls, at: Vec3(x: 2.5, y: 0.5, z: 0)).map(\.material), [.wall])
        XCTAssertTrue(solid(model.walls, at: Vec3(x: 2.5, y: 1.5, z: 0)).isEmpty)
        XCTAssertTrue(model.walls.contains { $0.material == .glass && $0.contains(Vec3(x: 2.5, y: 1.5, z: 0)) })
        XCTAssertEqual(solid(model.walls, at: Vec3(x: 2.5, y: 2.3, z: 0)).map(\.material), [.wall])
        XCTAssertTrue(model.walls.contains { $0.material == .frame })
    }

    func testWideWindowReachesTheFloor() {
        let model = FloorPlan3D.build(rooms: [room("a", 0, 0, 5, 4)], openings: [opening(.window, x: 2.5, y: 4, width: 2.4)], showFurniture: false)
        XCTAssertTrue(solid(model.walls, at: Vec3(x: 2.5, y: 0.5, z: 4.1)).isEmpty)
        XCTAssertTrue(model.walls.contains { $0.material == .glass && $0.contains(Vec3(x: 2.5, y: 0.5, z: 4)) })
    }

    func testDoorLeavesAGapWithAnOpenLeafOnTheSwingSide() {
        let rooms = [room("a", 0, 0, 4, 4), room("b", 4, 0, 4, 4)]
        let door = opening(.door, x: 4, y: 2, axis: .vertical, width: 0.9, swing: -1, hingeAtStart: true)
        let model = FloorPlan3D.build(rooms: rooms, openings: [door], showFurniture: false)
        // Durchgang frei …
        XCTAssertTrue(solid(model.walls, at: Vec3(x: 4, y: 1, z: 2.2)).isEmpty)
        // … Sturz darüber, Türblatt steht am Band in Raum a.
        XCTAssertEqual(solid(model.walls, at: Vec3(x: 4, y: 2.3, z: 2)).map(\.material), [.innerWall])
        XCTAssertEqual(solid(model.walls, at: Vec3(x: 3.5, y: 1, z: 1.57)).map(\.material), [.door])
        XCTAssertTrue(solid(model.walls, at: Vec3(x: 4.5, y: 1, z: 1.57)).isEmpty)
    }

    func testPassageStaysOpen() {
        let rooms = [room("a", 0, 0, 4, 4), room("b", 4, 0, 4, 4)]
        let model = FloorPlan3D.build(rooms: rooms, openings: [opening(.passage, x: 4, y: 2, axis: .vertical, width: 1.6)], showFurniture: false)
        XCTAssertTrue(model.walls.allSatisfy { !$0.contains(Vec3(x: 4, y: 1, z: 2)) })
    }

    func testLowWallsCutEverythingAtTheSameHeight() {
        let model = FloorPlan3D.build(rooms: [room("a", 0, 0, 5, 4)],
                                      openings: [opening(.window, x: 2.5, y: 0, width: 1.2), opening(.entrance, x: 2.5, y: 4)],
                                      wallHeight: FloorPlan3D.lowWallHeight, showFurniture: false)
        XCTAssertLessThanOrEqual(model.walls.map(\.max.y).max() ?? 9, FloorPlan3D.lowWallHeight + FloorPlan3D.capHeight + 1e-9)
        XCTAssertEqual(solid(model.walls, at: Vec3(x: 1, y: FloorPlan3D.lowWallHeight + 0.01, z: 0)).map(\.material), [.wallCap])
        // Kein Sturz über dem Fenster, wenn die Wand darunter endet.
        XCTAssertTrue(solid(model.walls, at: Vec3(x: 2.5, y: 1.1, z: 0)).allSatisfy { $0.material == .frame })
    }

    // MARK: Möbel und Treppe

    func testFurnitureStandsInsideItsRoomAndCanBeHidden() {
        let rooms = [room("schlafen", 0, 0, 4, 4, type: .bedroom), room("wohnen", 4, 0, 5, 4), room("bad", 0, 4, 3, 3, type: .bath),
                     room("kueche", 3, 4, 6, 3, type: .kitchen)]
        let model = FloorPlan3D.build(rooms: rooms, openings: [])
        XCTAssertFalse(model.furniture.isEmpty)
        let house = model.footprint
        for piece in model.furniture {
            XCTAssertGreaterThanOrEqual(piece.min.x, Double(house.minX), "\(piece)")
            XCTAssertLessThanOrEqual(piece.max.x, Double(house.maxX), "\(piece)")
            XCTAssertGreaterThanOrEqual(piece.min.z, Double(house.minY), "\(piece)")
            XCTAssertLessThanOrEqual(piece.max.z, Double(house.maxY), "\(piece)")
            XCTAssertGreaterThanOrEqual(piece.min.y, 0)
            XCTAssertLessThan(piece.min.y, piece.max.y)
        }
        XCTAssertTrue(FloorPlan3D.build(rooms: rooms, openings: [], showFurniture: false).furniture.isEmpty)
    }

    func testFurnitureSolidsStayWithinTheSymbolFootprintForEveryRotation() {
        let symbols: [FurnitureSymbol] = [.doubleBed, .singleBed, .nightstand, .wardrobe, .sofa, .armchair, .coffeeTable, .diningTable, .chair,
                                          .kitchenCounter, .sink, .hob, .fridge, .desk, .officeChair, .shelf, .toilet, .washbasin, .shower,
                                          .bathtub, .washer, .dryer, .plant]
        for symbol in symbols {
            for rotation in [0, 90, 180, 270] {
                let rect = rotation % 180 == 0 ? CGRect(x: 1, y: 2, width: 1.8, height: 0.9) : CGRect(x: 1, y: 2, width: 0.9, height: 1.8)
                let solids = FurnitureSolids.solids(for: FurnitureItem(symbol: symbol, rect: rect, rotation: rotation))
                XCTAssertFalse(solids.isEmpty, "\(symbol)")
                for s in solids {
                    XCTAssertGreaterThanOrEqual(s.min.x, Double(rect.minX) - 0.011, "\(symbol) \(rotation)")
                    XCTAssertLessThanOrEqual(s.max.x, Double(rect.maxX) + 0.011, "\(symbol) \(rotation)")
                    XCTAssertGreaterThanOrEqual(s.min.z, Double(rect.minY) - 0.011, "\(symbol) \(rotation)")
                    XCTAssertLessThanOrEqual(s.max.z, Double(rect.maxY) + 0.011, "\(symbol) \(rotation)")
                    XCTAssertLessThan(s.min.x, s.max.x)
                    XCTAssertLessThan(s.min.z, s.max.z)
                }
            }
        }
    }

    func testBedHeadboardStandsAtTheBackOfTheBed() {
        let rect = CGRect(x: 0, y: 0, width: 2.0, height: 1.8)
        // Rückseite rechts (90°): Das Kopfteil ist der höchste Teil und steht an der rechten Kante.
        let solids = FurnitureSolids.solids(for: FurnitureItem(symbol: .doubleBed, rect: rect, rotation: 90))
        let head = solids.max { $0.max.y < $1.max.y }!
        XCTAssertEqual(head.max.x, 2.0, accuracy: 1e-9)
        XCTAssertGreaterThan(head.min.x, 1.8)
    }

    func testStairsRiseOnlyWhereAnUpperFloorExists() {
        let rooms = [room("diele", 0, 0, 4, 4, type: .hallway), room("treppe", 4, 0, 1.2, 4, type: .stairs)]
        let up = FloorPlan3D.build(rooms: rooms, openings: [], showFurniture: false, stairsUp: true)
        XCTAssertEqual(up.furniture.count, FloorPlan3D.stairSteps)
        XCTAssertEqual(up.furniture.map(\.max.y).max() ?? 0, HouseModel3D.storeyHeight, accuracy: 1e-9)
        // Stufen steigen entlang der langen Seite an.
        let ordered = up.furniture.sorted { $0.min.z < $1.min.z }
        XCTAssertEqual(ordered.map(\.max.y), ordered.map(\.max.y).sorted())
        let top = FloorPlan3D.build(rooms: rooms, openings: [], showFurniture: false, stairsUp: false)
        XCTAssertTrue(top.furniture.isEmpty)
        XCTAssertTrue(top.floors.contains { $0.material == .stairVoid })
    }

    // MARK: Grundstück

    func testSiteIsShownOnlyWithAPlot() {
        let rooms = [room("a", 5, 5, 6, 5)]
        let terrace = HouseModel3D.Area(kind: .terrace, rect: CGRect(x: 5, y: 10, width: 4, height: 3))
        let ground = FloorPlan3D.build(rooms: rooms, openings: [], outdoor: [terrace], plot: CGSize(width: 20, height: 30))
        XCTAssertTrue(ground.site.contains { $0.material == .lawn && $0.min.x <= 0 && $0.max.x >= 20 && $0.max.z >= 30 })
        XCTAssertTrue(ground.site.contains { $0.material == .terrace })
        // Alles Gelände liegt unter dem Fußboden – außer Garagen und Pfosten.
        XCTAssertTrue(ground.site.filter { $0.material == .lawn || $0.material == .terrace }.allSatisfy { $0.max.y < 0 })
        XCTAssertTrue(FloorPlan3D.build(rooms: rooms, openings: [], outdoor: [terrace], plot: nil).site.isEmpty)
    }

    // MARK: Bild

    /// Zeichnet ein Beispielhaus aus zwei Blickwinkeln. Mit `PLAN3D_SNAPSHOT=<Ordner>` landen die Bilder dort zum Ansehen.
    @MainActor
    func testStageRendersAPicture() throws {
        let rooms = [room("wohnen", 0, 0, 5.5, 5), room("essen", 0, 5, 5.5, 3.5, type: .dining), room("kueche", 0, 8.5, 5.5, 3, type: .kitchen),
                     room("diele", 5.5, 5, 3, 6.5, type: .hallway), room("treppe", 5.5, 3.2, 3, 1.8, type: .stairs),
                     room("schlafen", 8.5, 0, 4.5, 5, type: .bedroom), room("bad", 8.5, 5, 4.5, 3, type: .bath),
                     room("buero", 8.5, 8, 4.5, 3.5, type: .office), room("wc", 5.5, 0, 3, 3.2, type: .wc)].map {
            PlanRoom(key: $0.key, name: $0.name, type: $0.type, rect: $0.rect.offsetBy(dx: 4, dy: 6))
        }
        let links = [RoomLink(a: "wohnen", b: "essen", open: true), RoomLink(a: "essen", b: "kueche", open: true),
                     RoomLink(a: "diele", b: "essen", open: false), RoomLink(a: "diele", b: "bad", open: false),
                     RoomLink(a: "diele", b: "buero", open: false), RoomLink(a: "diele", b: "treppe", open: true),
                     RoomLink(a: "schlafen", b: "bad", open: false), RoomLink(a: "diele", b: "wc", open: false)]
        let plan = OpeningPlanner.plan(rooms: rooms, links: links, northDegrees: 0)
        let terrace = HouseModel3D.Area(kind: .terrace, rect: CGRect(x: 0.5, y: 6, width: 3.5, height: 6))
        let drive = HouseModel3D.Area(kind: .driveway, rect: CGRect(x: 10, y: 18, width: 3, height: 8))
        for (name, height) in [("hoch", FloorPlan3D.fullWallHeight), ("niedrig", FloorPlan3D.lowWallHeight)] {
            let model = FloorPlan3D.build(rooms: rooms, openings: plan.openings, outdoor: [terrace, drive], plot: CGSize(width: 22, height: 28),
                                          wallHeight: height)
            let stage = FloorPlan3DStage()
            stage.show(model, resetCamera: true)
            let renderer = SCNRenderer(device: nil, options: nil)
            renderer.scene = stage.scene
            for view in [FloorPlan3DStage.Viewpoint.angled, .top] {
                stage.setView(view, animated: false)
                renderer.pointOfView = stage.scene.rootNode.childNodes.first { $0.camera != nil }
                let image = renderer.snapshot(atTime: 0, with: CGSize(width: 1200, height: 900), antialiasingMode: .multisampling4X)
                XCTAssertEqual(image.size.width, 1200)
                if let folder = ProcessInfo.processInfo.environment["PLAN3D_SNAPSHOT"] {
                    try image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("plan3d-\(name)-\(view).png"))
                }
            }
        }
    }
}
