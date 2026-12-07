import XCTest
import CoreGraphics
@testable import HausPlaner

final class HouseModel3DTests: XCTestCase {
    private func room(_ key: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ d: CGFloat, type: RoomType = .living) -> PlanRoom {
        PlanRoom(key: key, name: key, type: type, rect: CGRect(x: x, y: y, width: w, height: d))
    }

    private func opening(_ kind: OpeningKind, x: CGFloat, y: CGFloat, axis: Axis = .horizontal, width: CGFloat = 1.0) -> OpeningSpec {
        OpeningSpec(kind: kind, center: CGPoint(x: x, y: y), axis: axis, width: width, swingSign: 1, hingeAtStart: true)
    }

    private func solid(_ boxes: [Box3D], at p: Vec3) -> [Box3D] {
        boxes.filter { $0.material != .glass && $0.contains(p) }
    }

    private func build(_ floors: [HouseModel3D.Floor], roof: RoofShape = .flat, outdoor: [HouseModel3D.Area] = []) -> HouseModel3D {
        HouseModel3D.build(floors: floors, outdoor: outdoor, plot: CGSize(width: 20, height: 30), roof: roof)
    }

    // MARK: Sonne

    func testSunAtSolarNoonInJuneStandsHighInTheSouth() {
        let sun = SunPosition.solar(dayOfYear: 172, solarHour: 12, latitude: 51)
        XCTAssertEqual(sun.elevation, 62.4, accuracy: 0.3)
        XCTAssertEqual(sun.azimuth, 180, accuracy: 0.5)
    }

    func testSunRisesInTheEastAndIsDownAtNight() {
        let morning = SunPosition.solar(dayOfYear: 172, solarHour: 7, latitude: 51)
        XCTAssertGreaterThan(morning.elevation, 0)
        XCTAssertLessThan(morning.azimuth, 120)
        XCTAssertLessThan(SunPosition.solar(dayOfYear: 172, solarHour: 0, latitude: 51).elevation, 0)
        XCTAssertLessThan(SunPosition.solar(dayOfYear: 355, solarHour: 12, latitude: 51).elevation, 17)
    }

    func testClockTimeAccountsForSummerTime() {
        // 13:20 Sommerzeit ist ungefähr Sonnenmittag.
        XCTAssertEqual(SunPosition.at(month: 6, hour: 13.33).azimuth, 180, accuracy: 4)
        XCTAssertEqual(SunPosition.at(month: 12, hour: 12.33).azimuth, 180, accuracy: 4)
    }

    func testSunDirectionFollowsTheNorthArrow() {
        // Norden oben: Süden ist im Plan unten (+y), in der Szene +z.
        let south = SunPosition.direction(elevation: 0, azimuth: 180, northDegrees: 0)
        XCTAssertEqual(south.x, 0, accuracy: 1e-9)
        XCTAssertEqual(south.z, 1, accuracy: 1e-9)
        // Norden um 90° im Uhrzeigersinn gedreht (zeigt nach rechts): Süden ist links (−x).
        let turned = SunPosition.direction(elevation: 0, azimuth: 180, northDegrees: 90)
        XCTAssertEqual(turned.x, -1, accuracy: 1e-9)
        XCTAssertEqual(SunPosition.direction(elevation: 90, azimuth: 0, northDegrees: 0).y, 1, accuracy: 1e-9)
    }

    // MARK: Wände und Öffnungen

    func testWindowLeavesAHoleWithSillLintelAndGlass() {
        let model = build([.init(rooms: [room("a", 2, 2, 4, 4)], openings: [opening(.window, x: 4, y: 2)])])
        let boxes = model.storeys[0]
        XCTAssertTrue(solid(boxes, at: Vec3(x: 4, y: 1.5, z: 2)).isEmpty, "im Fenster steht keine Wand")
        XCTAssertFalse(solid(boxes, at: Vec3(x: 4, y: 0.4, z: 2)).isEmpty, "Brüstung")
        XCTAssertFalse(solid(boxes, at: Vec3(x: 4, y: 2.3, z: 2)).isEmpty, "Sturz")
        XCTAssertFalse(solid(boxes, at: Vec3(x: 2.6, y: 1.5, z: 2)).isEmpty, "Wand neben dem Fenster")
        XCTAssertTrue(boxes.contains { $0.material == .glass && $0.contains(Vec3(x: 4, y: 1.5, z: 2)) })
    }

    func testWideWindowReachesTheFloor() {
        let model = build([.init(rooms: [room("a", 2, 2, 6, 4)], openings: [opening(.window, x: 5, y: 6, width: 2.4)])])
        XCTAssertTrue(solid(model.storeys[0], at: Vec3(x: 5, y: 0.4, z: 6)).isEmpty)
    }

    func testDoorIsOpenBelowTheLintel() {
        let rooms = [room("a", 0, 0, 4, 4), room("b", 4, 0, 4, 4)]
        let model = build([.init(rooms: rooms, openings: [opening(.door, x: 4, y: 2, axis: .vertical, width: 0.9)])])
        XCTAssertTrue(solid(model.storeys[0], at: Vec3(x: 4, y: 1.0, z: 2)).isEmpty)
        XCTAssertFalse(solid(model.storeys[0], at: Vec3(x: 4, y: 2.3, z: 2)).isEmpty)
        XCTAssertFalse(solid(model.storeys[0], at: Vec3(x: 4, y: 1.0, z: 3.5)).isEmpty)
    }

    func testExteriorCornersAreClosed() {
        let model = build([.init(rooms: [room("a", 2, 2, 4, 4)], openings: [])])
        XCTAssertFalse(solid(model.storeys[0], at: Vec3(x: 1.9, y: 1, z: 1.9)).isEmpty)
    }

    // MARK: Geschosse

    func testUpperStoreySitsOnASlabAboveTheGroundFloor() {
        let model = build([.init(rooms: [room("a", 0, 0, 8, 6)], openings: []), .init(rooms: [room("b", 0, 0, 5, 6)], openings: [])])
        XCTAssertEqual(model.storeys.count, 2)
        XCTAssertTrue(model.storeys[1].allSatisfy { $0.min.y >= HouseModel3D.clearHeight - 1e-9 })
        // Die Decke liegt über dem ganzen Erdgeschoss – auch dort, wo oben kein Raum ist.
        XCTAssertFalse(solid(model.storeys[1], at: Vec3(x: 7, y: HouseModel3D.clearHeight + 0.1, z: 3)).isEmpty)
        XCTAssertEqual(model.height, 2 * HouseModel3D.storeyHeight, accuracy: 1e-9)
    }

    // MARK: Dach

    func testFlatRoofIsASlabWithoutSlopes() {
        let model = build([.init(rooms: [room("a", 0, 0, 10, 8)], openings: [])], roof: .flat)
        XCTAssertTrue(model.roofTriangles.isEmpty)
        XCTAssertFalse(solid(model.roof, at: Vec3(x: 5, y: HouseModel3D.clearHeight + 0.1, z: 4)).isEmpty)
    }

    func testGableRoofHasItsRidgeAlongTheLongSide() {
        let model = build([.init(rooms: [room("a", 0, 0, 10, 8)], openings: [])], roof: .gable)
        let eave = HouseModel3D.storeyHeight
        let ridge = (4 + HouseModel3D.overhang) * tan(RoofShape.gable.pitchDegrees * .pi / 180)
        let top = model.roofTriangles.flatMap { [$0.a, $0.b, $0.c] }.max { $0.y < $1.y }!
        XCTAssertEqual(top.y, eave + ridge, accuracy: 0.01)
        XCTAssertEqual(top.z, 4, accuracy: 0.01, "First in der Mitte der kurzen Seite")
        XCTAssertEqual(model.height, eave + ridge, accuracy: 0.01)
        // Giebelwand: unter dem First ist die Stirnseite bis zum Dach geschlossen.
        XCTAssertFalse(model.gableTriangles.isEmpty)
        XCTAssertGreaterThan(model.gableTriangles.flatMap { [$0.a, $0.b, $0.c] }.map(\.y).max()!, eave + ridge - 0.4)
    }

    func testHipRoofSlopesOnAllFourSides() {
        let field = RoofField(shape: .hip, bounds: CGRect(x: 0, y: 0, width: 10, height: 8))
        XCTAssertEqual(field.height(x: 0, z: 4), 0, accuracy: 1e-9)
        XCTAssertEqual(field.height(x: 5, z: 0), 0, accuracy: 1e-9)
        XCTAssertGreaterThan(field.height(x: 5, z: 4), field.height(x: 1, z: 4))
    }

    func testPentRoofRisesToOneSide() {
        let field = RoofField(shape: .pent, bounds: CGRect(x: 0, y: 0, width: 10, height: 8))
        XCTAssertEqual(field.height(x: 5, z: 0), 0, accuracy: 1e-9)
        XCTAssertGreaterThan(field.height(x: 5, z: 8), field.height(x: 5, z: 4))
    }

    func testRoofOnlyCoversTheFootprintOfAnLShape() {
        let rooms = [room("a", 0, 0, 10, 4), room("b", 0, 4, 4, 6)]
        let model = build([.init(rooms: rooms, openings: [])], roof: .gable)
        let reach = HouseModel3D.overhang + 0.3
        for tri in model.roofTriangles {
            let cx = (tri.a.x + tri.b.x + tri.c.x) / 3, cz = (tri.a.z + tri.b.z + tri.c.z) / 3
            XCTAssertTrue(rooms.contains { $0.rect.insetBy(dx: -reach, dy: -reach).contains(CGPoint(x: cx, y: cz)) }, "Dach über der Lücke bei \(cx), \(cz)")
        }
        XCTAssertFalse(model.roofTriangles.isEmpty)
    }

    // MARK: Grundstück

    func testCarportHasPostsAndARoofAndThePoolLiesInTheGround() {
        let model = build([.init(rooms: [room("a", 8, 8, 6, 6)], openings: [])], outdoor: [
            .init(kind: .carport, rect: CGRect(x: 1, y: 1, width: 3, height: 5)),
            .init(kind: .pool, rect: CGRect(x: 10, y: 20, width: 3, height: 6)),
            .init(kind: .lawn, rect: CGRect(x: 0, y: 15, width: 20, height: 15)),
        ])
        XCTAssertEqual(model.site.filter { $0.material == .post }.count, 4)
        XCTAssertTrue(model.site.contains { $0.material == .carportRoof && $0.min.y > 2 })
        XCTAssertTrue(model.site.contains { $0.material == .water })
        XCTAssertTrue(model.site.contains { $0.material == .lawn })
        XCTAssertTrue(model.site.contains { $0.material == .ground && $0.max.x == 20 && $0.max.z == 30 })
    }

    func testEmptyPlanBuildsOnlyTheSite() {
        let model = build([])
        XCTAssertTrue(model.storeys.isEmpty)
        XCTAssertTrue(model.roof.isEmpty)
        XCTAssertEqual(model.height, 0)
    }
}
