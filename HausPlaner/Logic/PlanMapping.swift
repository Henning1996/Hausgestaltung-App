import Foundation
import SwiftData

/// Übersetzt zwischen App-Modell (Meter) und Server-Format (Millimeter).
enum PlanMapping {
    static func mm(_ meters: Double) -> Int { Int((meters * 1000).rounded()) }
    static func meters(_ mm: Int) -> Double { Double(mm) / 1000 }

    static func makeRoomID(name: String, existing: Set<String>) -> String {
        var slug = ""
        // Zerlegte Umlaute (a + ¨) vorher zu einem Zeichen zusammenfassen.
        for ch in name.precomposedStringWithCanonicalMapping.lowercased() {
            switch ch {
            case "ä": slug += "ae"
            case "ö": slug += "oe"
            case "ü": slug += "ue"
            case "ß": slug += "ss"
            case "a"..."z", "0"..."9": slug.append(ch)
            default: slug += "-"
            }
        }
        while slug.contains("--") { slug = slug.replacingOccurrences(of: "--", with: "-") }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.isEmpty { slug = "raum" }
        guard existing.contains(slug) else { return slug }
        var n = 2
        while existing.contains("\(slug)-\(n)") { n += 1 }
        return "\(slug)-\(n)"
    }

    /// Der Eingangsraum (Diele im Erdgeschoss) und alle Erdgeschoss-Räume als Skizzen-Räume; `nil` ohne Diele.
    static func groundSketchRooms(for project: Project) -> (rootID: String, rooms: [SketchRoomInfo])? {
        // Garage und Carport stehen nicht in der Skizze: Der Server zählt sie dort nicht mit.
        let ground = project.sortedProgramRooms.filter { $0.storey == 0 && $0.type != .garage }
        guard let root = ground.first(where: { $0.typeRaw == RoomType.hallway.rawValue }) else { return nil }
        let infos = ground.map { SketchRoomInfo(id: $0.roomID, name: $0.name, type: $0.type, area: $0.targetArea) }
        return (root.roomID, infos)
    }

    /// Die Seite der Diele mit der Haustür, in Richtung der Skizze; `nil`, wenn die Haustür-Seite offen ist.
    static func frontDoor(for project: Project) -> SketchSide? {
        project.entrancePlanSide.flatMap { SketchSide(rawValue: $0.rawValue) }
    }

    /// Wie viele Erdgeschoss-Räume (ohne die Diele) in der Skizze liegen, von wie vielen möglichen.
    static func sketchProgress(for project: Project) -> (placed: Int, placeable: Int) {
        guard let ground = groundSketchRooms(for: project) else { return (0, 0) }
        let placed = sketchState(for: project).cells.count - 1
        return (max(0, placed), ground.rooms.count - 1)
    }

    /// Die Kästchen der Skizze (Eingangsraum plus alles Angedockte); leer, wenn nichts angedockt ist
    /// oder es keinen Eingangsraum im Erdgeschoss gibt.
    private static func sketchState(for project: Project) -> (sketch: Sketch, cells: [SketchCell]) {
        guard let ground = groundSketchRooms(for: project) else { return (Sketch(), []) }
        let sketch = SketchLogic.pruned(project.sketch, rooms: ground.rooms, rootID: ground.rootID, frontDoor: frontDoor(for: project))
        let cells = SketchLogic.cells(sketch, rooms: ground.rooms, rootID: ground.rootID)
        return cells.count > 1 ? (sketch, cells) : (Sketch(), [])
    }

    /// Die Skizze für die Vorschläge; `nil`, wenn nichts angedockt ist. Ursprung = kleinste x/y der Kästchen.
    static func sketch(for project: Project) -> PlanSketch? {
        let cells = sketchState(for: project).cells
        guard let minX = cells.map(\.x).min(), let minY = cells.map(\.y).min() else { return nil }
        return PlanSketch(rooms: cells.map {
            PlanSketchRoom(id: $0.roomID, xMm: $0.x - minX, yMm: $0.y - minY, widthMm: $0.width, depthMm: $0.depth)
        })
    }

    /// Die Größenstufen der Skizze gelten für jede Anfrage, die aus dem Programm gebaut wird (Vorschläge, Prüfen,
    /// Weiterentwickeln), damit alles an denselben Zielgrößen gemessen wird. Die gespeicherte Raumliste ändert sich nie.
    static func program(for project: Project) -> PlanProgram {
        let state = sketchState(for: project)
        let sketchRooms = Set(state.cells.map(\.roomID))
        var rooms = project.sortedProgramRooms.map { room in
            let scale = sketchRooms.contains(room.roomID) ? SketchLogic.factor(step: state.sketch.sizeSteps[room.roomID] ?? 0) : 1
            return PlanRoomRequirement(
                id: room.roomID, name: room.name, type: room.typeRaw, storey: room.storey,
                targetAreaM2: room.targetArea * scale,
                areaTolerancePct: room.tolerancePercent,
                minWidthMm: mm(room.minWidth), priority: room.isRequired ? "required" : "preferred")
        }
        var relations = relationships(of: project)
        addStairs(to: &rooms, relations: &relations)
        let parking = project.parking
        if parking != .none, !rooms.contains(where: { $0.type == RoomType.garage.rawValue }) {
            rooms.append(PlanRoomRequirement(
                id: makeRoomID(name: parking.label, existing: Set(rooms.map(\.id))), name: parking.label,
                type: RoomType.garage.rawValue, storey: 0, targetAreaM2: parking.area, areaTolerancePct: 15,
                minWidthMm: mm(parking.minWidth), priority: "required"))
        }
        return PlanProgram(
            plot: PlanPlot(widthMm: mm(project.plotWidth), depthMm: mm(project.plotDepth), northDegrees: project.northDegrees),
            envelope: PlanRect(xMm: mm(project.envelopeX), yMm: mm(project.envelopeY), widthMm: mm(project.envelopeWidth), depthMm: mm(project.envelopeDepth)),
            rooms: rooms,
            relationships: relations,
            budgetEur: project.budgetTotal > 0 ? project.budgetTotal : nil,
            shapes: project.preferredShapes.isEmpty ? nil : project.preferredShapes.map(\.rawValue),
            entranceSide: project.entrancePlanSide?.rawValue,
            garageSide: project.parking == .none ? nil : project.streetSide.rawValue)
    }

    /// Programm für die Prüfung eines fertigen Grundrisses: Steht der Carport draußen (kein Raum der Art
    /// Garage im Grundriss), gehört er nicht zu den Räumen des Hauses und darf dort nicht „fehlen“.
    static func checkProgram(for project: Project, layout: PlanLayout) -> PlanProgram {
        var plan = program(for: project)
        guard project.parking == .carport else { return plan }
        let garages = Set(plan.rooms.filter { $0.storey == 0 && $0.type == RoomType.garage.rawValue }.map(\.id))
        guard !garages.isEmpty, !layout.rooms.contains(where: { garages.contains($0.id) }) else { return plan }
        plan.rooms.removeAll { garages.contains($0.id) }
        plan.relationships.removeAll { garages.contains($0.from) || garages.contains($0.to) }
        return plan
    }

    /// Grundfläche der Treppe (2 × 2,5 m) und Wunschgröße des Flurs im Obergeschoss.
    static let stairsArea = 5.0
    static let upperHallwayArea = 7.0

    /// Gibt es Räume im Obergeschoss, braucht das Haus eine Treppe (in beiden Geschossen an derselben
    /// Stelle) und oben einen Flur, von dem die Zimmer abgehen. Eigene Treppen der Bauherren bleiben.
    private static func addStairs(to rooms: inout [PlanRoomRequirement], relations: inout [PlanRelationship]) {
        let upper = rooms.filter { $0.storey >= 1 }
        guard !upper.isEmpty, !rooms.contains(where: { $0.type == RoomType.stairs.rawValue }) else { return }
        var ids = Set(rooms.map(\.id))
        func add(_ name: String, idName: String, type: RoomType, storey: Int, area: Double, tolerance: Double, minWidth: Int) -> String {
            let id = makeRoomID(name: idName, existing: ids)
            ids.insert(id)
            rooms.append(PlanRoomRequirement(id: id, name: name, type: type.rawValue, storey: storey, targetAreaM2: area,
                                             areaTolerancePct: tolerance, minWidthMm: minWidth, priority: "required"))
            return id
        }
        let hallway = RoomType.hallway.rawValue
        let down = add("Treppe", idName: "Treppe", type: .stairs, storey: 0, area: stairsArea, tolerance: 0, minWidth: 2000)
        let up = add("Treppe", idName: "Treppe OG", type: .stairs, storey: 1, area: stairsArea, tolerance: 0, minWidth: 2000)
        if let entry = rooms.first(where: { $0.storey == 0 && $0.type == hallway }) {
            relations.append(PlanRelationship(from: down, to: entry.id, type: "open_connection", priority: "required"))
        }
        let upperHall = upper.first(where: { $0.type == hallway })?.id
            ?? add("Flur oben", idName: "Flur OG", type: .hallway, storey: 1, area: upperHallwayArea, tolerance: 30, minWidth: 1000)
        relations.append(PlanRelationship(from: upperHall, to: up, type: "open_connection", priority: "required"))
        let linked = Set(relations.filter { $0.from == upperHall || $0.to == upperHall }.flatMap { [$0.from, $0.to] })
        for room in upper where room.id != upperHall && !linked.contains(room.id) {
            relations.append(PlanRelationship(from: upperHall, to: room.id, type: "adjacent", priority: "preferred"))
        }
    }

    /// Beziehungen ohne Selbstbezug und ohne Doppelte (gleiches ungeordnetes Paar + Art; die erste gewinnt).
    private static func relationships(of project: Project) -> [PlanRelationship] {
        var seen = Set<String>()
        var result: [PlanRelationship] = []
        for r in project.programRelations ?? [] {
            guard r.fromID != r.toID else { continue }
            let key = ([r.fromID, r.toID].sorted() + [r.typeRaw]).joined(separator: "|")
            guard seen.insert(key).inserted else { continue }
            result.append(PlanRelationship(from: r.fromID, to: r.toID, type: r.typeRaw, priority: r.isRequired ? "required" : "preferred"))
        }
        return result
    }

    /// Vorabprüfung vor dem Serveraufruf: deutsche Meldungen zu unbrauchbaren Eingaben.
    /// Mit `variant` werden zusätzlich die Maße der Variantenräume geprüft (für „Prüfen“).
    static func programProblems(for project: Project, variant: Variant? = nil) -> [String] {
        var problems: [String] = []
        if project.envelopeWidth <= 0 || project.envelopeDepth <= 0 {
            problems.append("Das Haus braucht eine Breite und Tiefe größer als 0.")
        }
        for room in project.sortedProgramRooms {
            let name = room.name.trimmingCharacters(in: .whitespaces)
            if name.isEmpty {
                problems.append("Ein Raum (\(room.roomID)) hat keinen Namen.")
                continue
            }
            if room.targetArea <= 0 { problems.append("„\(name)“: Die Größe muss größer als 0 sein.") }
            if room.minWidth <= 0 { problems.append("„\(name)“: Die Mindestbreite muss größer als 0 sein.") }
            if variant == nil, room.targetArea > 0, room.minWidth > 0,
               !SiteRules.roomSizeFits(area: room.targetArea, tolerancePercent: room.tolerancePercent, minWidth: room.minWidth) {
                problems.append("„\(name)“: Mit \(PromptBuilder.format(room.targetArea)) m² und mindestens \(PromptBuilder.format(room.minWidth)) m Breite lässt sich kein Raum bauen. Tippt unter „Räume & Wünsche“ auf den Raum und macht ihn größer oder die Mindestbreite kleiner.")
            }
        }
        if let variant {
            for room in variant.rooms ?? [] where room.programID != nil && (room.width <= 0 || room.depth <= 0) {
                problems.append("„\(room.name)“ im Grundriss: Breite und Tiefe müssen größer als 0 sein.")
            }
        }
        return problems
    }

    static func layout(for variant: Variant) -> (layout: PlanLayout, unlinkedRoomNames: [String]) {
        var placed: [PlanPlacedRoom] = []
        var unlinked: [String] = []
        for room in variant.rooms ?? [] {
            guard let id = room.programID, !id.isEmpty else {
                unlinked.append(room.name)
                continue
            }
            placed.append(PlanPlacedRoom(id: id, xMm: mm(room.x), yMm: mm(room.y), widthMm: mm(room.width), depthMm: mm(room.depth), storey: room.floor))
        }
        return (PlanLayout(rooms: placed), unlinked)
    }

    /// Ersetzt Programm-Räume, Beziehungen und Hülle (für Vorlagen).
    static func importProgram(_ program: PlanProgram, into project: Project, context: ModelContext) {
        for room in project.programRooms ?? [] { context.delete(room) }
        for relation in project.programRelations ?? [] { context.delete(relation) }
        project.programRooms = []
        project.programRelations = []
        project.envelopeX = meters(program.envelope.xMm)
        project.envelopeY = meters(program.envelope.yMm)
        project.envelopeWidth = meters(program.envelope.widthMm)
        project.envelopeDepth = meters(program.envelope.depthMm)
        for (index, dto) in program.rooms.enumerated() {
            let room = ProgramRoom(roomID: dto.id, name: dto.name, type: RoomType(lenient: dto.type), targetArea: dto.targetAreaM2)
            room.tolerancePercent = dto.areaTolerancePct
            room.minWidth = meters(dto.minWidthMm)
            room.isRequired = dto.priority == "required"
            room.storey = dto.storey
            room.sortIndex = index
            context.insert(room)
            project.programRooms?.append(room)
        }
        for dto in program.relationships {
            let relation = ProgramRelation(fromID: dto.from, toID: dto.to, type: dto.type)
            relation.isRequired = dto.priority == "required"
            context.insert(relation)
            project.programRelations?.append(relation)
        }
    }

    /// Name für einen neuen Grundriss; bei Gleichheit wird „ (2)“, „ (3)“ … angehängt.
    static func uniqueName(_ raw: String, existing: Set<String>) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "Grundriss" : trimmed
        guard existing.contains(base) else { return base }
        var n = 2
        while existing.contains("\(base) (\(n))") { n += 1 }
        return "\(base) (\(n))"
    }

    static func uniqueName(_ raw: String, in project: Project) -> String {
        uniqueName(raw, existing: Set((project.variants ?? []).map(\.name)))
    }

    static func makeVariant(from layout: PlanLayout, project: Project, name: String, notes: String = "", context: ModelContext) -> Variant {
        let variant = Variant(name: name)
        variant.notes = notes
        context.insert(variant)
        variant.project = project
        fill(variant, from: layout, project: project, context: context)
        return variant
    }

    /// Setzt die Räume eines Entwurfs neu aus einem Grundriss; vorhandene Räume, Türen und Fenster werden ersetzt.
    static func fill(_ variant: Variant, from layout: PlanLayout, project: Project, context: ModelContext) {
        for old in variant.rooms ?? [] { context.delete(old) }
        for old in variant.openings ?? [] { context.delete(old) }
        variant.rooms = []
        variant.openings = []
        // Aus dem Server-Programm, damit auch Treppe und Flur oben ihren Namen bekommen.
        let byID = Dictionary(program(for: project).rooms.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for placed in layout.rooms {
            let source = byID[placed.id]
            let room = Room(
                name: source?.name ?? placed.id, type: source.map { RoomType(lenient: $0.type) } ?? .other,
                x: meters(placed.xMm), y: meters(placed.yMm),
                width: meters(placed.widthMm), depth: meters(placed.depthMm), floor: placed.storey)
            room.programID = placed.id
            context.insert(room)
            variant.rooms?.append(room)
        }
        _ = variant.regenerateOpenings(project: project, context: context)
    }
}
