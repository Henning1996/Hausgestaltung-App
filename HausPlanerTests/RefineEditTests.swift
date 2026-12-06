import SwiftData
import XCTest
@testable import HausPlaner

@MainActor
final class RefineEditTests: XCTestCase {
    private func makeProject() throws -> (Project, ModelContext) {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        let context = ModelContext(container)
        let project = Project(name: "P")
        context.insert(project)
        return (project, context)
    }

    private let layout = PlanLayout(rooms: [
        PlanPlacedRoom(id: "wohnen", xMm: 0, yMm: 0, widthMm: 5000, depthMm: 4000, storey: 0),
        PlanPlacedRoom(id: "kueche", xMm: 5000, yMm: 0, widthMm: 3000, depthMm: 4000, storey: 0),
        PlanPlacedRoom(id: "wc", xMm: 5000, yMm: 4000, widthMm: 1500, depthMm: 2000, storey: 0),
        PlanPlacedRoom(id: "ecke", xMm: 8000, yMm: 4000, widthMm: 2000, depthMm: 2000, storey: 0),
        PlanPlacedRoom(id: "kind", xMm: 5000, yMm: 0, widthMm: 3000, depthMm: 4000, storey: 1),
    ])

    func testNeighboursShareAWallOnTheSameStorey() {
        XCTAssertEqual(RefineEdit.neighbours(of: "wohnen", in: layout), ["kueche"])
        XCTAssertEqual(Set(RefineEdit.neighbours(of: "kueche", in: layout)), ["wohnen", "wc"])
        XCTAssertEqual(RefineEdit.neighbours(of: "ecke", in: layout), [])
        XCTAssertEqual(RefineEdit.neighbours(of: "gibt-es-nicht", in: layout), [])
    }

    func testAddRoomGetsUniqueNameAndID() throws {
        let (project, context) = try makeProject()
        let first = try XCTUnwrap(RefineEdit.addRoom(type: .child, name: "", area: 12, storey: 1, project: project, context: context))
        let second = try XCTUnwrap(RefineEdit.addRoom(type: .child, name: " ", area: 12, storey: 1, project: project, context: context))
        XCTAssertEqual([first.name, second.name], ["Kind", "Kind 2"])
        XCTAssertNotEqual(first.roomID, second.roomID)
        XCTAssertEqual(second.storey, 1)
        XCTAssertEqual(project.programRooms?.count, 2)
        XCTAssertGreaterThan(second.sortIndex, first.sortIndex)
        XCTAssertNil(RefineEdit.addRoom(type: .wc, name: "Mini", area: 0.5, storey: 0, project: project, context: context))
    }

    func testAddedSmallRoomIsBuildable() throws {
        let (project, context) = try makeProject()
        let wc = try XCTUnwrap(RefineEdit.addRoom(type: .wc, name: "", area: RefineEdit.defaultArea(for: .wc), storey: 0, project: project, context: context))
        XCTAssertTrue(SiteRules.roomSizeFits(area: wc.targetArea, tolerancePercent: wc.tolerancePercent, minWidth: wc.minWidth))
    }

    func testResizeStepsAndStopsAtMinimum() throws {
        let (project, context) = try makeProject()
        let room = try XCTUnwrap(RefineEdit.addRoom(type: .kitchen, name: "Küche", area: 12, storey: 0, project: project, context: context))
        XCTAssertTrue(RefineEdit.resize(room, by: RefineEdit.areaStep))
        XCTAssertEqual(room.targetArea, 14)
        while RefineEdit.canResize(room, by: -RefineEdit.areaStep) { RefineEdit.resize(room, by: -RefineEdit.areaStep) }
        XCTAssertGreaterThanOrEqual(room.targetArea, RefineEdit.minArea)
        XCTAssertFalse(RefineEdit.resize(room, by: -RefineEdit.areaStep))
        XCTAssertTrue(SiteRules.roomSizeFits(area: room.targetArea, tolerancePercent: room.tolerancePercent, minWidth: room.minWidth))
    }

    func testEntranceSideIsSeenFromTheStreet() {
        XCTAssertEqual(EntranceSide.street.planSide(street: .bottom), .bottom)
        XCTAssertEqual(EntranceSide.back.planSide(street: .bottom), .top)
        XCTAssertEqual(EntranceSide.left.planSide(street: .bottom), .left)
        XCTAssertEqual(EntranceSide.right.planSide(street: .bottom), .right)
        XCTAssertEqual(EntranceSide.left.planSide(street: .top), .right)
        XCTAssertEqual(EntranceSide.left.planSide(street: .left), .top)
        XCTAssertEqual(EntranceSide.right.planSide(street: .right), .top)
        XCTAssertNil(EntranceSide.any.planSide(street: .bottom))
    }

    func testProgramSendsEntranceSideUnlessAny() throws {
        let (project, context) = try makeProject()
        RefineEdit.addRoom(type: .hallway, name: "Diele", area: 8, storey: 0, project: project, context: context)
        project.streetSide = .left
        XCTAssertEqual(PlanMapping.program(for: project).entranceSide, "left")
        project.entranceSide = .back
        XCTAssertEqual(PlanMapping.program(for: project).entranceSide, "right")
        project.entranceSide = .any
        XCTAssertNil(PlanMapping.program(for: project).entranceSide)
    }

    func testFrontDoorGoesToTheWantedSide() {
        // Diele in der linken unteren Ecke: Außenwände links (3 m) und unten (2 m).
        let rooms = [
            PlanRoom(key: "diele", name: "Diele", type: .hallway, rect: CGRect(x: 0, y: 3, width: 2, height: 3)),
            PlanRoom(key: "wohnen", name: "Wohnen", type: .living, rect: CGRect(x: 2, y: 0, width: 5, height: 6)),
            PlanRoom(key: "kueche", name: "Küche", type: .kitchen, rect: CGRect(x: 0, y: 0, width: 2, height: 3)),
        ]
        func door(_ side: PlotSide?) -> OpeningSpec? {
            OpeningPlanner.plan(rooms: rooms, links: [], northDegrees: 0, entranceSide: side).openings.first { $0.kind == .entrance }
        }
        XCTAssertEqual(door(nil)?.center.x ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(door(.bottom)?.center.y ?? -1, 6, accuracy: 0.01)
        XCTAssertEqual(door(.left)?.center.x ?? -1, 0, accuracy: 0.01)
        // Die Diele hat oben keine Außenwand: Es bleibt bei der längsten.
        XCTAssertEqual(door(.top)?.center.x ?? -1, 0, accuracy: 0.01)
    }

    func testStreetNoteText() {
        XCTAssertEqual(StreetNote.text(street: .bottom, northDegrees: 0, entrance: .street),
                       "Straße: unten im Bild (im Süden) · Haustür: zur Straße")
        XCTAssertEqual(StreetNote.text(street: .left, northDegrees: 0, entrance: .any), "Straße: links im Bild (im Westen)")
    }

    func testOpenWallCreatesOrUpgradesOneRelation() throws {
        let (project, context) = try makeProject()
        XCTAssertFalse(RefineEdit.isOpen("wohnen", "kueche", in: project))
        RefineEdit.openWall("wohnen", "kueche", project: project, context: context)
        RefineEdit.openWall("kueche", "wohnen", project: project, context: context)
        XCTAssertEqual(project.programRelations?.count, 1)
        XCTAssertTrue(RefineEdit.isOpen("kueche", "wohnen", in: project))

        let soft = ProgramRelation(fromID: "wc", toID: "kueche")
        soft.isRequired = false
        context.insert(soft)
        project.programRelations?.append(soft)
        RefineEdit.openWall("kueche", "wc", project: project, context: context)
        XCTAssertEqual(project.programRelations?.count, 2)
        XCTAssertEqual(soft.typeRaw, "open_connection")
        XCTAssertTrue(soft.isRequired)
    }
}
