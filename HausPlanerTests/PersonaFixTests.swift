import SwiftData
import XCTest
@testable import HausPlaner

/// Korrekturen aus der zweiten Testrunde mit fünf Personas: PDF zum Weitergeben, Legende,
/// Hinweis bei geänderten Angaben.
@MainActor
final class PersonaFixTests: XCTestCase {
    private func makeProject() throws -> (Project, ModelContext) {
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = ModelContext(container)
        let project = Project(name: "P")
        context.insert(project)
        return (project, context)
    }

    private func makePlan(_ project: Project, _ context: ModelContext) -> Variant {
        let variant = Variant(name: "Mitteldiele / mit Küche")
        context.insert(variant)
        variant.project = project
        for room in [Room(name: "Wohnen", type: .living, x: 4, y: 3, width: 6.5, depth: 4.5),
                     Room(name: "Diele", type: .hallway, x: 4, y: 7.5, width: 4, depth: 2),
                     Room(name: "Kind", type: .child, x: 4, y: 3, width: 4, depth: 3, floor: 1)] {
            context.insert(room)
            room.variant = variant
        }
        return variant
    }

    func testRoomListStartsWithGroundFloor() throws {
        let (project, context) = try makeProject()
        let rows = PlanExport.rows(for: makePlan(project, context))
        XCTAssertEqual(rows.map(\.name), ["Diele", "Wohnen", "Kind"])
        XCTAssertEqual(rows[1].area, 29.25)
    }

    func testFootprintIsTheGroundFloorOutline() throws {
        let (project, context) = try makeProject()
        let footprint = try XCTUnwrap(PlanExport.footprint(of: makePlan(project, context)))
        XCTAssertEqual(footprint, CGRect(x: 4, y: 3, width: 6.5, height: 6.5))
        XCTAssertNil(PlanExport.footprint(of: Variant(name: "leer")))
    }

    func testFileNameHasNoAwkwardCharacters() {
        XCTAssertEqual(PlanExport.fileName("Mitteldiele / mit Küche"), "Mitteldiele-mit-Küche.pdf")
        XCTAssertEqual(PlanExport.fileName("  "), "Entwurf.pdf")
    }

    func testPdfIsWrittenForAPlanWithRooms() throws {
        let (project, context) = try makeProject()
        let url = try XCTUnwrap(PlanExport.pdf(project: project, variant: makePlan(project, context)))
        let size = try XCTUnwrap(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        XCTAssertGreaterThan(size, 1000)
        XCTAssertNil(PlanExport.pdf(project: project, variant: Variant(name: "leer")))
    }

    func testLegendNamesEachColourOnce() {
        let entries = SketchLegend.entries(for: [(.terrace, "Terrasse"), (.driveway, "Einfahrt"), (.path, "Weg"), (.bed, "Hecke")])
        XCTAssertEqual(entries.map(\.label), ["Haus", "Garten", "Terrasse", "Einfahrt, Wege", "Hecke"])
    }

    func testGapIsNamedWhenTheProgramGrew() throws {
        let (project, context) = try makeProject()
        let plan = makePlan(project, context)
        XCTAssertNil(project.programGap(to: plan), "Ohne Raumprogramm gibt es nichts zu vergleichen.")
        for (index, area) in [30.0, 8, 12, 12, 12].enumerated() {
            let room = ProgramRoom(roomID: "r\(index)", name: "Raum \(index)", type: .other, targetArea: area)
            context.insert(room)
            room.project = project
        }
        project.targetLivingArea = 74
        XCTAssertEqual(project.programGap(to: plan), "Gewünscht sind 5 Räume mit zusammen 74 m².")
    }

    func testPlotChangeMarksProposalsOutdatedOnlyWhenThereAreSome() throws {
        let (project, context) = try makeProject()
        project.markProposalsOutdated()
        XCTAssertFalse(project.proposalsOutdated)
        let idea = IdeaRecord()
        context.insert(idea)
        idea.project = project
        project.markProposalsOutdated()
        XCTAssertTrue(project.proposalsOutdated)
    }
}
