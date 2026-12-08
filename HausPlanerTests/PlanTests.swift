import XCTest
import SwiftData
@testable import HausPlaner

@MainActor
final class PlanTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(
            for: Project.self, Variant.self, Room.self, OutdoorArea.self, CostItem.self, ProgramRoom.self, ProgramRelation.self, Opening.self, IdeaRecord.self, IdeaStep.self,
            configurations: config)
        return ModelContext(container)
    }

    private func addRoom(_ project: Project, _ name: String, type: RoomType = .living, area: Double = 12, required: Bool = true, minWidth: Double = 2.0, context: ModelContext) -> ProgramRoom {
        let id = PlanMapping.makeRoomID(name: name, existing: Set((project.programRooms ?? []).map(\.roomID)))
        let room = ProgramRoom(roomID: id, name: name, type: type, targetArea: area)
        room.isRequired = required
        room.minWidth = minWidth
        room.sortIndex = project.programRooms?.count ?? 0
        context.insert(room)
        project.programRooms?.append(room)
        return room
    }

    func testRoomIDFromGermanName() {
        XCTAssertEqual(PlanMapping.makeRoomID(name: "Büro 2", existing: []), "buero-2")
        XCTAssertEqual(PlanMapping.makeRoomID(name: "Wohnen/Essen", existing: []), "wohnen-essen")
        XCTAssertEqual(PlanMapping.makeRoomID(name: "  ", existing: []), "raum")
        XCTAssertEqual(PlanMapping.makeRoomID(name: "Büro", existing: ["buero"]), "buero-2")
        XCTAssertEqual(PlanMapping.makeRoomID(name: "Büro", existing: ["buero", "buero-2"]), "buero-3")
    }

    func testProgramEncodesServerJSON() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        project.plotWidth = 17
        project.plotDepth = 28
        project.envelopeX = 2.5
        project.envelopeY = 0
        project.envelopeWidth = 12
        project.envelopeDepth = 10
        _ = addRoom(project, "Wohnen", area: 35, context: context)
        _ = addRoom(project, "Büro", type: .office, area: 12, required: false, minWidth: 2.4, context: context)
        let rel = ProgramRelation(fromID: "wohnen", toID: "buero", type: "open_connection")
        rel.isRequired = true
        context.insert(rel)
        project.programRelations?.append(rel)

        project.budgetTotal = 420_000
        let data = try JSONEncoder().encode(PlanMapping.program(for: project))
        let json = String(decoding: data, as: UTF8.self)
        for expected in ["\"budgetEur\":420000", "\"schemaVersion\":\"1.0\"", "\"widthMm\":17000", "\"xMm\":2500", "\"targetAreaM2\":35", "\"minWidthMm\":2400", "\"priority\":\"preferred\"", "\"from\":\"wohnen\"", "\"type\":\"open_connection\""] {
            XCTAssertTrue(json.contains(expected), "fehlt: \(expected) in \(json)")
        }
    }

    func testDecodesSolveResult() throws {
        let json = """
        {"status":"OK","message":null,"candidates":[{"layout":{"rooms":[{"id":"wohnen","xMm":2500,"yMm":0,"widthMm":7000,"depthMm":5000,"storey":0}]},
        "report":{"valid":false,"results":[
        {"ruleId":"R1","status":"PASS","elementIds":["wohnen"],"message":"ok"},
        {"ruleId":"R2","status":"FAIL","elementIds":[],"message":"schlecht"},
        {"ruleId":"R3","status":"NOT_CHECKED","elementIds":[],"message":"offen"}],
        "metrics":{"totalRoomAreaM2":35.0,"envelopeAreaM2":120.0,"areaDeviationM2":1.5}}}]}
        """
        let result = try JSONDecoder().decode(PlanSolveResult.self, from: Data(json.utf8))
        XCTAssertEqual(result.status, .ok)
        XCTAssertEqual(result.candidates.count, 1)
        let c = result.candidates[0]
        XCTAssertEqual(c.layout.rooms[0].widthMm, 7000)
        XCTAssertFalse(c.report.valid)
        XCTAssertEqual(c.report.results.map(\.status), [.pass, .fail, .notChecked])
        XCTAssertEqual(c.report.metrics.areaDeviationM2, 1.5)
    }

    func testRenameKeepsIDAndRelations() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        let a = addRoom(project, "Wohnen", context: context)
        _ = addRoom(project, "Küche", type: .kitchen, context: context)
        let rel = ProgramRelation(fromID: "wohnen", toID: "kueche", type: "adjacent")
        context.insert(rel)
        project.programRelations?.append(rel)
        a.name = "Wohnzimmer"
        XCTAssertEqual(a.roomID, "wohnen")
        XCTAssertEqual(rel.fromID, a.roomID)
        XCTAssertEqual(PlanMapping.program(for: project).relationships.first?.from, "wohnen")
    }

    func testDeletingRoomRemovesItsRelations() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        let a = addRoom(project, "Wohnen", context: context)
        _ = addRoom(project, "Küche", type: .kitchen, context: context)
        _ = addRoom(project, "Bad", type: .bath, context: context)
        for (f, t) in [("wohnen", "kueche"), ("bad", "wohnen"), ("kueche", "bad")] {
            let r = ProgramRelation(fromID: f, toID: t)
            context.insert(r)
            project.programRelations?.append(r)
        }
        project.deleteProgramRoom(a, context: context)
        XCTAssertEqual(project.programRooms?.count, 2)
        XCTAssertEqual(project.programRelations?.count, 1)
        XCTAssertEqual(project.programRelations?.first?.fromID, "kueche")
    }

    func testOldProjectDefaults() throws {
        let context = try makeContext()
        let project = Project(name: "Alt")
        context.insert(project)
        let program = PlanMapping.program(for: project)
        XCTAssertTrue(program.rooms.isEmpty)
        XCTAssertEqual(program.envelope.widthMm, 12000)
        XCTAssertEqual(program.envelope.depthMm, 10000)
    }

    func testMakeVariantFromLayout() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        _ = addRoom(project, "Wohnen", type: .living, area: 35, context: context)
        let layout = PlanLayout(rooms: [PlanPlacedRoom(id: "wohnen", xMm: 2500, yMm: 0, widthMm: 7000, depthMm: 5000, storey: 0)])
        let variant = PlanMapping.makeVariant(from: layout, project: project, name: "KI 1", context: context)
        let room = try XCTUnwrap(variant.rooms?.first)
        XCTAssertEqual(room.name, "Wohnen")
        XCTAssertEqual(room.type, .living)
        XCTAssertEqual(room.x, 2.5)
        XCTAssertEqual(room.width, 7.0)
        XCTAssertEqual(room.programID, "wohnen")
        XCTAssertTrue(project.variants?.contains { $0 === variant } ?? false)
        let back = PlanMapping.layout(for: variant)
        XCTAssertEqual(back.layout, layout)
        XCTAssertTrue(back.unlinkedRoomNames.isEmpty)
    }

    func testDuplicateKeepsProgramID() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        let variant = Variant(name: "V")
        context.insert(variant)
        variant.project = project
        let room = Room(name: "Wohnen", type: .living, x: 0, y: 0, width: 4, depth: 4)
        room.programID = "wohnen"
        context.insert(room)
        variant.rooms?.append(room)
        let copy = variant.duplicate(named: "Kopie", in: context)
        XCTAssertEqual(copy.rooms?.first?.programID, "wohnen")
    }

    func testReportSummaryCountsAndOrder() {
        func r(_ s: PlanCheckStatus) -> PlanCheckResult { PlanCheckResult(ruleId: "x", status: s, elementIds: [], message: "m") }
        let report = PlanReport(valid: false, results: [r(.pass), r(.notChecked), r(.fail), r(.pass), r(.warning), r(.notChecked)],
                                metrics: PlanMetrics(totalRoomAreaM2: 1, envelopeAreaM2: 1, areaDeviationM2: 0))
        XCTAssertEqual(ReportSummary(report).headline, "1 Punkt passt nicht")
        XCTAssertEqual(ReportSummary.grouped(report).map(\.status), [.fail, .warning, .notChecked, .pass])
    }

    func testFailedElementIDsAndBanner() {
        let metrics = PlanMetrics(totalRoomAreaM2: 1, envelopeAreaM2: 1, areaDeviationM2: 0)
        let bad = PlanReport(valid: false, results: [
            PlanCheckResult(ruleId: "a", status: .fail, elementIds: ["kueche"], message: "m"),
            PlanCheckResult(ruleId: "b", status: .fail, elementIds: ["kueche", "wohnen"], message: "m"),
            PlanCheckResult(ruleId: "c", status: .pass, elementIds: ["bad"], message: "m")], metrics: metrics)
        XCTAssertEqual(ReportSummary.failedElementIDs(bad), ["kueche", "wohnen"])
        XCTAssertEqual(ReportSummary.bannerText(bad), "2 Punkte passen nicht")
        let good = PlanReport(valid: true, results: [PlanCheckResult(ruleId: "c", status: .notChecked, elementIds: [], message: "m")], metrics: metrics)
        XCTAssertEqual(ReportSummary.bannerText(good), "Geprüft: passt. (Nicht alles wird schon geprüft.)")
    }

    func testDisplayMessageReplacesKnownIDs() {
        let names = ["kueche": "Küche", "speisekammer": "Speisekammer"]
        XCTAssertEqual(
            ReportSummary.displayMessage("'kueche' und 'speisekammer' haben 0 mm gemeinsame Wand, gefordert mindestens 1000 mm.", roomNames: names),
            "„Küche“ und „Speisekammer“ haben 0 mm gemeinsame Wand, gefordert mindestens 1000 mm.")
        XCTAssertEqual(
            ReportSummary.displayMessage("Fläche von 'kueche' außerhalb der Toleranz: Soll 12 m², Ist 4 m², Toleranz ±1,2 m².", roomNames: names),
            "Fläche von „Küche“ außerhalb der Toleranz: Soll 12 m², Ist 4 m², Toleranz ±1,2 m².")
        XCTAssertEqual(ReportSummary.displayMessage("'unbekannt' bleibt", roomNames: names), "'unbekannt' bleibt")
        XCTAssertEqual(ReportSummary.displayMessage("ohne Anführung", roomNames: names), "ohne Anführung")
    }

    /// Auf gelungenen Karten zählen nur die Hinweise, nicht die Zählung des Rechners.
    func testSuccessNoteDropsSolverCount() {
        XCTAssertNil(ReportSummary.successNote("1 Kandidat gefunden."))
        XCTAssertNil(ReportSummary.successNote("  "))
        XCTAssertNil(ReportSummary.successNote("Nur 1 von 3 gewünschten Kandidaten gefunden."))
        XCTAssertEqual(ReportSummary.successNote("1 Kandidat gefunden. Nicht alle Nachbarschaften aus eurer Skizze ließen sich halten. Die Hausform wurde vereinfacht."),
                       "Nicht alle Nachbarschaften aus eurer Skizze ließen sich halten. Die Hausform wurde vereinfacht.")
        XCTAssertEqual(ReportSummary.successNote("2 Kandidaten gefunden. Das Obergeschoss ließ sich über diesem Erdgeschoss nicht anordnen."),
                       "Das Obergeschoss ließ sich über diesem Erdgeschoss nicht anordnen.")
        XCTAssertEqual(ReportSummary.successNote("Die Hausform wurde vereinfacht."), "Die Hausform wurde vereinfacht.")
    }

    func testRoomIDFromDecomposedUmlauts() {
        let decomposed = "Bu\u{0308}ro"
        XCTAssertEqual(decomposed.unicodeScalars.count, 5)
        XCTAssertEqual(PlanMapping.makeRoomID(name: decomposed, existing: []), "buero")
    }

    func testProgramDropsSelfAndDuplicateRelations() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        _ = addRoom(project, "Wohnen", context: context)
        _ = addRoom(project, "Küche", context: context)
        for (a, b, t) in [("wohnen", "wohnen", "adjacent"), ("wohnen", "kueche", "adjacent"), ("kueche", "wohnen", "adjacent"), ("kueche", "wohnen", "open_connection")] {
            let r = ProgramRelation(fromID: a, toID: b, type: t)
            context.insert(r)
            project.programRelations?.append(r)
        }
        let rels = PlanMapping.program(for: project).relationships
        XCTAssertEqual(rels.map { "\($0.from)>\($0.to):\($0.type)" }, ["wohnen>kueche:adjacent", "kueche>wohnen:open_connection"])
    }

    func testProgramProblemsReportUnbuildableRoomSize() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        project.envelopeWidth = 10
        project.envelopeDepth = 8
        let wc = addRoom(project, "WC", context: context)
        wc.targetArea = 2.5
        wc.minWidth = 2
        let problems = PlanMapping.programProblems(for: project)
        XCTAssertEqual(problems.count, 1)
        XCTAssertTrue(problems[0].contains("„WC“") && problems[0].contains("2,5 m²"))
        wc.minWidth = 1
        XCTAssertEqual(PlanMapping.programProblems(for: project), [])
    }

    func testProgramProblems() throws {
        let context = try makeContext()
        let project = Project(name: "P")
        context.insert(project)
        project.envelopeWidth = 10
        project.envelopeDepth = 8
        let ok = addRoom(project, "Wohnen", context: context)
        XCTAssertEqual(PlanMapping.programProblems(for: project), [])
        ok.targetArea = 0
        let b = addRoom(project, "Bad", context: context)
        b.minWidth = 0
        let c = addRoom(project, "Test", context: context)
        c.name = "  "
        project.envelopeDepth = 0
        let problems = PlanMapping.programProblems(for: project)
        XCTAssertEqual(problems.count, 4)
        XCTAssertTrue(problems.contains { $0.contains("„Wohnen“") && $0.contains("Größe") })
        XCTAssertTrue(problems.contains { $0.contains("„Bad“") && $0.contains("Mindestbreite") })
        XCTAssertTrue(problems.contains { $0.contains("keinen Namen") })
        XCTAssertTrue(problems.contains { $0.contains("Das Haus") })

        let fine = Project(name: "Q")
        context.insert(fine)
        fine.envelopeWidth = 5; fine.envelopeDepth = 5
        let variant = Variant(name: "V")
        context.insert(variant)
        let flat = Room(name: "Flach", type: .other, x: 0, y: 0, width: 0, depth: 3)
        context.insert(flat)
        variant.rooms?.append(flat)
        XCTAssertEqual(PlanMapping.programProblems(for: fine), [])
        // Unverknüpfte Räume werden nicht gesendet und blockieren die Prüfung nicht.
        XCTAssertEqual(PlanMapping.programProblems(for: fine, variant: variant), [])
        flat.programID = "flach"
        XCTAssertEqual(PlanMapping.programProblems(for: fine, variant: variant).count, 1)
    }

    func testApplyKeepsProgramIDByName() throws {
        let context = try makeContext()
        let variant = Variant(name: "V")
        context.insert(variant)
        let old = Room(name: "Wohnen", type: .living, x: 0, y: 0, width: 4, depth: 4)
        old.programID = "wohnen"
        context.insert(old)
        variant.rooms?.append(old)
        let plan = FloorPlanExchange(rooms: [
            FloorPlanExchange.RoomDTO(name: "Wohnen", type: "living", x: 0, y: 0, width: 5, depth: 5, floor: 0),
            FloorPlanExchange.RoomDTO(name: "Neu", type: "other", x: 5, y: 0, width: 3, depth: 3, floor: 0)], outdoor: nil, notes: nil)
        variant.apply(plan, in: context)
        let byName = Dictionary(uniqueKeysWithValues: (variant.rooms ?? []).map { ($0.name, $0.programID) })
        XCTAssertEqual(byName["Wohnen"], "wohnen")
        XCTAssertEqual(byName["Neu"] ?? nil, nil)
    }

    func testProgramAddsStairsAndUpperHallwayForUpperRooms() throws {
        let context = try makeContext()
        let project = Project(name: "Test")
        context.insert(project)
        _ = addRoom(project, "Diele", type: .hallway, area: 8, context: context)
        _ = addRoom(project, "Wohnen", area: 30, context: context)
        let bed = addRoom(project, "Schlafen", type: .bedroom, area: 16, context: context)
        bed.storey = 1
        let plan = PlanMapping.program(for: project)
        let byID = Dictionary(uniqueKeysWithValues: plan.rooms.map { ($0.id, $0) })
        XCTAssertEqual(byID["treppe"]?.type, "stairs")
        XCTAssertEqual(byID["treppe"]?.storey, 0)
        XCTAssertEqual(byID["treppe"]?.targetAreaM2, 5)
        XCTAssertEqual(byID["treppe"]?.areaTolerancePct, 0)
        XCTAssertEqual(byID["treppe-og"]?.storey, 1)
        XCTAssertEqual(byID["flur-og"]?.type, "hallway")
        XCTAssertEqual(byID["flur-og"]?.storey, 1)
        XCTAssertTrue(plan.relationships.contains { Set([$0.from, $0.to]) == ["treppe", "diele"] && $0.priority == "required" })
        XCTAssertTrue(plan.relationships.contains { Set([$0.from, $0.to]) == ["treppe-og", "flur-og"] && $0.priority == "required" })
        XCTAssertTrue(plan.relationships.contains { Set([$0.from, $0.to]) == ["flur-og", "schlafen"] && $0.priority == "preferred" })
    }

    func testProgramWithoutUpperRoomsHasNoStairs() throws {
        let context = try makeContext()
        let project = Project(name: "Test")
        context.insert(project)
        _ = addRoom(project, "Wohnen", area: 30, context: context)
        XCTAssertFalse(PlanMapping.program(for: project).rooms.contains { $0.type == "stairs" })
    }

    func testProgramKeepsOwnStairsAndUpperHallway() throws {
        let context = try makeContext()
        let project = Project(name: "Test")
        context.insert(project)
        _ = addRoom(project, "Treppenhaus", type: .stairs, area: 6, context: context)
        let hall = addRoom(project, "Galerie", type: .hallway, area: 9, context: context)
        hall.storey = 1
        let plan = PlanMapping.program(for: project)
        XCTAssertEqual(plan.rooms.map(\.id), ["treppenhaus", "galerie"])
    }

    func testMakeVariantNamesStairsAndKeepsStoreys() throws {
        let context = try makeContext()
        let project = Project(name: "Test")
        context.insert(project)
        _ = addRoom(project, "Diele", type: .hallway, area: 8, context: context)
        let bed = addRoom(project, "Schlafen", type: .bedroom, area: 16, context: context)
        bed.storey = 1
        let layout = PlanLayout(rooms: [
            PlanPlacedRoom(id: "treppe", xMm: 0, yMm: 0, widthMm: 2000, depthMm: 2500, storey: 0),
            PlanPlacedRoom(id: "treppe-og", xMm: 0, yMm: 0, widthMm: 2000, depthMm: 2500, storey: 1),
            PlanPlacedRoom(id: "flur-og", xMm: 2000, yMm: 0, widthMm: 2000, depthMm: 3000, storey: 1),
        ])
        let variant = PlanMapping.makeVariant(from: layout, project: project, name: "A", context: context)
        let rooms = Dictionary(uniqueKeysWithValues: (variant.rooms ?? []).map { ($0.programID ?? "", $0) })
        XCTAssertEqual(rooms["treppe"]?.name, "Treppe")
        XCTAssertEqual(rooms["treppe"]?.type, .stairs)
        XCTAssertEqual(rooms["treppe-og"]?.floor, 1)
        XCTAssertEqual(rooms["flur-og"]?.name, "Flur oben")
    }

    func testProgramSendsChosenShapesOnly() throws {
        let context = try makeContext()
        let project = Project(name: "Test")
        context.insert(project)
        _ = addRoom(project, "Wohnen", area: 30, context: context)
        XCTAssertNil(PlanMapping.program(for: project).shapes)
        project.preferredShapes = [.u, .rectangle]
        XCTAssertEqual(PlanMapping.program(for: project).shapes, ["rectangle", "u"])
        let json = String(data: try JSONEncoder().encode(PlanMapping.program(for: project)), encoding: .utf8) ?? ""
        XCTAssertTrue(json.contains("\"shapes\":[\"rectangle\",\"u\"]"))
        project.preferredShapes = []
        let plain = String(data: try JSONEncoder().encode(PlanMapping.program(for: project)), encoding: .utf8) ?? ""
        XCTAssertFalse(plain.contains("shapes"))
    }

    func testLayoutStoreys() {
        let layout = PlanLayout(rooms: [
            PlanPlacedRoom(id: "a", xMm: 0, yMm: 0, widthMm: 1, depthMm: 1, storey: 0),
            PlanPlacedRoom(id: "b", xMm: 0, yMm: 0, widthMm: 1, depthMm: 1, storey: 1),
        ])
        XCTAssertTrue(layout.hasUpperStorey)
        XCTAssertFalse(PlanLayout(rooms: [layout.rooms[0]]).hasUpperStorey)
    }
}
