import XCTest
import CoreGraphics
@testable import HausPlaner

final class OpeningEditingTests: XCTestCase {
    private func room(_ key: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> PlanRoom {
        PlanRoom(key: key, name: key.uppercased(), type: .living, rect: CGRect(x: x, y: y, width: w, height: h))
    }

    /// Zwei Räume nebeneinander: a (0…4 × 0…3), b (4…7 × 0…3); Innenwand bei x = 4.
    private var walls: [WallSegment] {
        WallBuilder.walls(rooms: [room("a", 0, 0, 4, 3), room("b", 4, 0, 3, 3)])
    }

    func testTapOnExteriorWallAddsWindow() {
        let spec = OpeningEditing.newOpening(at: CGPoint(x: 2.02, y: 0.2), walls: walls, existing: [])
        XCTAssertEqual(spec?.kind, .window)
        XCTAssertEqual(spec?.axis, .horizontal)
        XCTAssertEqual(spec?.width ?? 0, 1.2, accuracy: 0.001)
        XCTAssertEqual(spec?.center.x ?? 0, 2.0, accuracy: 0.001)
        XCTAssertEqual(spec?.center.y ?? 1, 0, accuracy: 0.001)
    }

    func testTapOnInteriorWallAddsDoorClampedIntoSegment() {
        let spec = OpeningEditing.newOpening(at: CGPoint(x: 4.1, y: 0.25), walls: walls, existing: [])
        XCTAssertEqual(spec?.kind, .door)
        XCTAssertEqual(spec?.axis, .vertical)
        XCTAssertEqual(spec?.width ?? 0, 0.885, accuracy: 0.001)
        XCTAssertEqual(spec?.swingSign, 1)
        XCTAssertEqual(spec?.hingeAtStart, true)
        XCTAssertEqual(spec?.center.x ?? 0, 4, accuracy: 0.001)
        // Unteres Ende darf nicht über die Wand hinausragen; auf Raster.
        let lo = (spec?.center.y ?? 0) - 0.885 / 2
        XCTAssertGreaterThanOrEqual(lo, -0.0001)
        XCTAssertEqual(spec?.center.y ?? 0, 0.45, accuracy: 0.001)
    }

    func testShortExteriorWallGetsNarrowerWindow() {
        let walls = WallBuilder.walls(rooms: [room("a", 0, 0, 1.4, 3)])
        let spec = OpeningEditing.newOpening(at: CGPoint(x: 0.7, y: 0), walls: walls, existing: [])
        XCTAssertEqual(spec?.width ?? 0, 0.8, accuracy: 0.001)
        XCTAssertNil(OpeningEditing.newOpening(at: CGPoint(x: 0.5, y: 0),
                                               walls: WallBuilder.walls(rooms: [room("a", 0, 0, 1.0, 3)]), existing: []))
    }

    func testTapFarFromWallOrOnExistingOpeningAddsNothing() {
        XCTAssertNil(OpeningEditing.newOpening(at: CGPoint(x: 2, y: 1.5), walls: walls, existing: []))
        let existing = OpeningSpec(kind: .window, center: CGPoint(x: 2, y: 0), axis: .horizontal, width: 1.2, swingSign: 0, hingeAtStart: true)
        XCTAssertNil(OpeningEditing.newOpening(at: CGPoint(x: 2.4, y: 0.1), walls: walls, existing: [existing]))
    }

    func testDragSnapsAndClampsToWallSegment() {
        let window = OpeningSpec(kind: .window, center: CGPoint(x: 2, y: 0), axis: .horizontal, width: 1.2, swingSign: 0, hingeAtStart: true)
        let wall = OpeningEditing.wall(for: window, in: walls)
        XCTAssertNotNil(wall)
        XCTAssertEqual(wall?.kind, .exterior)
        XCTAssertEqual(OpeningEditing.moved(window, by: 0.33, on: wall).center.x, 2.35, accuracy: 0.001)
        // Oberkante von a reicht bis x = 4: Fenster endet spätestens dort.
        XCTAssertEqual(OpeningEditing.moved(window, by: 5, on: wall).center.x, 3.4, accuracy: 0.001)
        XCTAssertEqual(OpeningEditing.moved(window, by: -5, on: wall).center.x, 0.6, accuracy: 0.001)
        XCTAssertEqual(OpeningEditing.moved(window, by: 5, on: wall).center.y, 0, accuracy: 0.001)
    }

    func testClampKeepsOddWidthInsideOnGrid() {
        let door = OpeningSpec(kind: .door, center: CGPoint(x: 4, y: 1.5), axis: .vertical, width: 0.885, swingSign: 1, hingeAtStart: true)
        let wall = OpeningEditing.wall(for: door, in: walls)
        let moved = OpeningEditing.moved(door, by: 10, on: wall)
        XCTAssertLessThanOrEqual(moved.center.y + 0.885 / 2, 3.0001)
        XCTAssertEqual(moved.center.y, 2.55, accuracy: 0.001)
    }

    func testHintLines() {
        XCTAssertEqual(OpeningEditing.hintLines(unreachable: [], withoutWindow: [], detached: 0), [])
        XCTAssertEqual(OpeningEditing.hintLines(unreachable: ["Bad", "WC"], withoutWindow: ["Flur"], detached: 3), [
            "Nicht erreichbar: Bad, WC",
            "Ohne Fenster: Flur",
            "3 Öffnungen liegen nicht mehr auf einer Wand – „Neu setzen“ oder verschieben.",
        ])
    }

    func testWidthIsCappedAtWallLength() {
        // Innenwand a|b ist 3 m lang: Tür lässt sich höchstens auf 3 m verbreitern und bleibt auf der Wand.
        let door = OpeningSpec(kind: .door, center: CGPoint(x: 4, y: 1.5), axis: .vertical, width: 0.885, swingSign: 1, hingeAtStart: true)
        let wall = OpeningEditing.wall(for: door, in: walls)
        XCTAssertEqual(OpeningEditing.widthLimit(on: wall), 3.0, accuracy: 0.001)
        let wide = OpeningEditing.resized(door, to: 4.0, on: wall)
        XCTAssertEqual(wide.width, 3.0, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(wide.center.y - wide.width / 2, -0.0001)
        XCTAssertLessThanOrEqual(wide.center.y + wide.width / 2, 3.0001)
        XCTAssertNotNil(OpeningEditing.wall(for: wide, in: walls))
        // Normales Verbreitern rastet auf 5 cm.
        XCTAssertEqual(OpeningEditing.resized(door, to: 1.12, on: wall).width, 1.1, accuracy: 0.001)
        // Kurzes Wandstück (2,3 m) begrenzt auf 2,30 m; ohne Wand gilt das allgemeine Maximum.
        let short = WallBuilder.walls(rooms: [room("a", 0, 0, 2.33, 3)])
        let window = OpeningSpec(kind: .window, center: CGPoint(x: 1.2, y: 0), axis: .horizontal, width: 1.2, swingSign: 0, hingeAtStart: true)
        XCTAssertEqual(OpeningEditing.widthLimit(on: OpeningEditing.wall(for: window, in: short)), 2.3, accuracy: 0.001)
        XCTAssertEqual(OpeningEditing.widthLimit(on: nil), OpeningEditing.maxWidth, accuracy: 0.001)
        XCTAssertEqual(OpeningEditing.resized(window, to: 0.2, on: nil).width, OpeningEditing.minWidth, accuracy: 0.001)
    }
}
