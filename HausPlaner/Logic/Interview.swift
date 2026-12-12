import CoreGraphics
import Foundation
import SwiftData

/// Kapitel des Architekten-Interviews, in dieser Reihenfolge.
enum InterviewChapter: Int, CaseIterable, Identifiable {
    case plot, people, daily, living, outdoor, form, summary

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .plot: "Euer Grundstück"
        case .people: "Wer wohnt hier?"
        case .daily: "Euer Alltag"
        case .living: "Wohnen & Atmosphäre"
        case .outdoor: "Draußen"
        case .form: "Hausform & Budget"
        case .summary: "So habe ich euch verstanden"
        }
    }

    var symbolName: String {
        switch self {
        case .plot: "map"
        case .people: "person.2"
        case .daily: "clock"
        case .living: "sofa"
        case .outdoor: "leaf"
        case .form: "square.on.square.dashed"
        case .summary: "checklist"
        }
    }
}

struct InterviewOption: Identifiable, Equatable {
    let id: String
    let label: String
    var detail: String? = nil
}

/// Eine Frage zum Antippen. `multi`: mehrere Antworten möglich (dann ist auch keine Antwort erlaubt).
struct InterviewQuestion: Identifiable, Equatable {
    let id: String
    let chapter: InterviewChapter
    let text: String
    /// „Warum ich frage“ – ein Satz.
    let why: String
    var multi = false
    let options: [InterviewOption]
}

/// Ein Bildschirm des Interviews.
enum InterviewScreen: Hashable, Identifiable {
    case step(GuideStep)
    case question(String)
    case budget
    /// Kapitelende: Was aus den Antworten folgt.
    case recap(InterviewChapter)
    case summary

    var id: String {
        switch self {
        case .step(let step): "step-\(step.rawValue)"
        case .question(let id): "q-\(id)"
        case .budget: "budget"
        case .recap(let chapter): "recap-\(chapter.rawValue)"
        case .summary: "summary"
        }
    }
}

/// Gespeicherte Antworten: Auswahl je Frage und freie Notizen je Frage.
struct InterviewAnswers: Codable, Equatable {
    var choices: [String: [String]] = [:]
    var notes: [String: String] = [:]
    /// Übernommene Vorschläge des Architekten: Änderungen an der Raumliste, in dieser Reihenfolge.
    var adjustments: [RoomAdjustment] = []
    /// Übernommene Wünsche fürs Entwerfen (ein Satz je Wunsch).
    var wishes: [String] = []
    /// Je Wunsch (ID aus `Interview.wishList`): vom Standard abweichend „muss“ oder „wäre schön“.
    var mustOverrides: [String: Bool] = [:]
    /// Muss-Kriterien aus dem Schritt „Anforderungen“ (`nil` bei Projekten aus dem früheren Interview).
    var requirements: HouseRequirements?
    /// Ausgewählte Wünsche aus dem Katalog (`WishCatalog`).
    var catalogWishes: [String] = []

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        choices = try container.decodeIfPresent([String: [String]].self, forKey: .choices) ?? [:]
        notes = try container.decodeIfPresent([String: String].self, forKey: .notes) ?? [:]
        adjustments = try container.decodeIfPresent([RoomAdjustment].self, forKey: .adjustments) ?? []
        wishes = try container.decodeIfPresent([String].self, forKey: .wishes) ?? []
        mustOverrides = try container.decodeIfPresent([String: Bool].self, forKey: .mustOverrides) ?? [:]
        requirements = try container.decodeIfPresent(HouseRequirements.self, forKey: .requirements)
        catalogWishes = try container.decodeIfPresent([String].self, forKey: .catalogWishes) ?? []
    }
}

/// Eine übernommene Änderung an der Raumliste aus den Antworten.
struct RoomAdjustment: Codable, Equatable {
    enum Kind: String, Codable { case add, resize, remove }
    var kind: Kind
    var name: String
    var type: String = RoomType.other.rawValue
    var area: Double = 0
    var storey: Int = 0
}

/// Vorschlag des Architekten am Kapitelende (vom Server geprüft).
struct AdviceSuggestion: Codable, Equatable, Identifiable {
    var title: String
    var reason: String
    /// `add_room`, `resize_room`, `remove_room` oder `wish`.
    var action: String
    var roomName: String?
    var roomType: String?
    var areaM2: Double?
    var storey: Int?
    var wish: String?

    var id: String { "\(action)|\(roomName ?? "")|\(wish ?? "")|\(areaM2 ?? 0)" }
}

struct AdviceResponse: Codable, Equatable {
    var text: String
    var suggestions: [AdviceSuggestion]
}

struct AdviceRequestBody: Encodable, Equatable {
    struct Answer: Encodable, Equatable {
        var question: String
        var answers: [String]
        var note: String
    }
    struct Room: Encodable, Equatable {
        var name: String
        var type: String
        var areaM2: Double
        var storey: Int
    }
    var chapter: String
    var answers: [Answer]
    var rooms: [Room]
    var storeys: Int
    var site: String
    var provider: String?
}

enum Interview {
    // MARK: Fragen

    static let questions: [InterviewQuestion] = [
        .init(id: "erwachsene", chapter: .people, text: "Wie viele Erwachsene ziehen ein?",
              why: "Davon hängen Schlafzimmer, Bad und die Größe des Wohnbereichs ab.",
              options: [.init(id: "1", label: "Eine Person"), .init(id: "2", label: "Zwei"), .init(id: "3", label: "Drei oder mehr")]),
        .init(id: "kinder", chapter: .people, text: "Wie viele Kinderzimmer braucht ihr?",
              why: "Zählt auch Kinder mit, die ihr noch plant – ein Zimmer später anzubauen ist teuer.",
              options: [.init(id: "0", label: "Keins"), .init(id: "1", label: "Eins"), .init(id: "2", label: "Zwei"),
                        .init(id: "3", label: "Drei"), .init(id: "4", label: "Vier")]),
        .init(id: "gaeste", chapter: .people, text: "Wie oft übernachtet Besuch bei euch?",
              why: "Ein eigenes Gästezimmer kostet rund 11 m². Oft reicht ein Schlafsofa im Arbeitszimmer.",
              options: [.init(id: "nie", label: "Selten oder nie"),
                        .init(id: "manchmal", label: "Ab und zu", detail: "Schlafsofa reicht"),
                        .init(id: "oft", label: "Regelmäßig", detail: "eigenes Gästezimmer")]),
        .init(id: "alter", chapter: .people, text: "Wollt ihr im Alter auf einer Ebene wohnen können?",
              why: "Dann plane ich Schlafen und ein Duschbad ins Erdgeschoss – nachträglich geht das kaum.",
              options: [.init(id: "nein", label: "Nicht nötig"),
                        .init(id: "ja", label: "Ja, Schlafen und Bad unten")]),
        .init(id: "tiere", chapter: .people, text: "Wohnen Tiere mit im Haus?",
              why: "Mit Hund lohnt sich ein Eingang über die Hauswirtschaft, um nasse Pfoten abzufangen.",
              multi: true,
              options: [.init(id: "hund", label: "Hund"), .init(id: "katze", label: "Katze")]),

        .init(id: "homeoffice", chapter: .daily, text: "Arbeitet jemand von zu Hause?",
              why: "Davon hängt ab, ob ein ruhiges Arbeitszimmer nötig ist oder eine Nische reicht.",
              options: [.init(id: "nie", label: "Nie"),
                        .init(id: "abundzu", label: "Ab und zu", detail: "eine Nische reicht"),
                        .init(id: "regelmaessig", label: "Regelmäßig", detail: "ein Arbeitszimmer"),
                        .init(id: "zwei", label: "Zwei Personen", detail: "großes Arbeitszimmer")]),
        .init(id: "kochen", chapter: .daily, text: "Wie kocht und esst ihr am liebsten?",
              why: "Das entscheidet, ob Küche und Essplatz ein Raum werden oder getrennt bleiben.",
              options: [.init(id: "offen", label: "Offene Küche", detail: "Kochen, Essen und Reden in einem Raum"),
                        .init(id: "halboffen", label: "Offen, aber abtrennbar", detail: "zum Beispiel mit Schiebetür"),
                        .init(id: "geschlossen", label: "Eigene Küche", detail: "Gerüche und Unordnung bleiben draußen")]),
        .init(id: "hauswirtschaft", chapter: .daily, text: "Wie viel Platz brauchen Wäsche und Vorräte?",
              why: "Ein zu kleiner Hauswirtschaftsraum ist einer der häufigsten Planungsfehler.",
              options: [.init(id: "klein", label: "Wenig", detail: "Waschmaschine und Technik"),
                        .init(id: "mittel", label: "Normal", detail: "dazu Wäsche trocknen und Putzsachen"),
                        .init(id: "gross", label: "Viel", detail: "dazu Vorräte und Getränke")]),
        .init(id: "hobby", chapter: .daily, text: "Braucht ein Hobby eigenen Platz?",
              why: "Was regelmäßig Platz braucht, plane ich lieber gleich ein, statt es ins Wohnzimmer zu drängen.",
              multi: true,
              options: [.init(id: "werkstatt", label: "Werkstatt oder Basteln"), .init(id: "sport", label: "Sport oder Fitness"),
                        .init(id: "musik", label: "Musik"), .init(id: "stauraum", label: "Viel Stauraum", detail: "Fahrräder, Camping, Deko")]),

        .init(id: "wohnen", chapter: .living, text: "Wie soll sich der Wohnbereich anfühlen?",
              why: "Offen wirkt groß und hell. Getrennt ist ruhiger, wenn einer fernsieht und andere am Tisch sitzen.",
              options: [.init(id: "offen", label: "Ein großer offener Raum", detail: "Wohnen und Essen zusammen"),
                        .init(id: "getrennt", label: "Wohnen und Essen getrennt", detail: "zwei Räume mit Rückzug")]),
        .init(id: "abends", chapter: .living, text: "Wann sitzt ihr am liebsten draußen?",
              why: "Danach richte ich Terrasse und Wohnbereich zur Sonne aus.",
              options: [.init(id: "morgens", label: "Morgens zum Frühstück", detail: "Sonne aus Osten"),
                        .init(id: "mittags", label: "Tagsüber", detail: "Sonne aus Süden"),
                        .init(id: "abends", label: "Abends nach der Arbeit", detail: "Sonne aus Westen"),
                        .init(id: "egal", label: "Ganz unterschiedlich")]),
        .init(id: "blick", chapter: .living, text: "Aus welchen Räumen wollt ihr in den Garten schauen?",
              why: "Diese Räume lege ich an die Gartenseite, die anderen zur Straße oder nach Norden.",
              multi: true,
              options: [.init(id: "wohnen", label: "Wohnen"), .init(id: "essen", label: "Essplatz"),
                        .init(id: "kueche", label: "Küche", detail: "zum Beispiel mit Blick auf spielende Kinder"),
                        .init(id: "arbeiten", label: "Arbeitszimmer")]),
        .init(id: "geschosse", chapter: .living, text: "Ein Geschoss oder zwei?",
              why: "Zwei Geschosse sparen Grundstück und Geld. Ein Geschoss kommt ohne Treppe aus, braucht aber viel Fläche.",
              options: [.init(id: "1", label: "Alles auf einer Ebene"), .init(id: "2", label: "Zwei Geschosse")]),

        .init(id: "flaechen", chapter: .outdoor, text: "Was wünscht ihr euch im Garten?",
              why: "Diese Flächen plane ich zusammen mit dem Haus, damit zum Beispiel die Terrasse am Wohnbereich liegt.",
              multi: true,
              options: [GardenWish.terrace, .secondTerrace, .pool, .play, .vegetables, .shed].map { .init(id: $0.rawValue, label: $0.label) }),
        .init(id: "pool", chapter: .outdoor, text: "Wie groß soll der Pool sein?",
              why: "Ein großer Pool braucht mit Abstand zur Grenze schnell ein Viertel des Gartens.",
              options: PoolSize.allCases.map { .init(id: $0.rawValue, label: $0.label) }),
        .init(id: "charakter", chapter: .outdoor, text: "Was ist euch draußen wichtig?",
              why: "Das bestimmt, wie viel Rasen, Beete und Hecken der Garten bekommt.",
              multi: true,
              options: [GardenWish.green, .privacy, .easyCare].map { .init(id: $0.rawValue, label: $0.label) }),
        .init(id: "gartenstil", chapter: .outdoor, text: "Welcher Gartenstil gefällt euch?",
              why: "Danach wähle ich Formen und Pflanzen aus.",
              options: GardenStyle.allCases.map { .init(id: $0.rawValue, label: $0.label) }),
        .init(id: "auto", chapter: .outdoor, text: "Wo soll das Auto stehen?",
              why: "Garage oder Carport plane ich direkt am Haus, passend zur Einfahrt.",
              options: [.init(id: ParkingChoice.none.rawValue, label: "Auf der Einfahrt"),
                        .init(id: ParkingChoice.carport.rawValue, label: "Carport", detail: "offen, günstiger"),
                        .init(id: ParkingChoice.garage.rawValue, label: "Garage", detail: "geschlossen, mit Tor")]),

        .init(id: "formen", chapter: .form, text: "Welche Hausformen wollt ihr sehen?",
              why: "Ein Rechteck ist am günstigsten. Jede Ecke mehr macht Wand, Fundament und Dach teurer, schafft aber geschützte Terrassen.",
              multi: true,
              options: HouseShape.allCases.map { .init(id: $0.rawValue, label: $0.label) }),
    ]

    static func question(_ id: String) -> InterviewQuestion? { questions.first { $0.id == id } }

    /// Bildschirme eines Kapitels; die Poolgröße wird nur mit Pool gefragt.
    static func screens(of chapter: InterviewChapter, project: Project) -> [InterviewScreen] {
        switch chapter {
        case .plot:
            return [.step(.plot), .step(.rules), .step(.placement)]
        case .summary:
            return [.summary]
        default:
            var screens = questions.filter { $0.chapter == chapter }
                .filter { $0.id != "pool" || project.gardenWishes.contains(.pool) }
                .map { InterviewScreen.question($0.id) }
            if chapter == .form { screens.append(.budget) }
            screens.append(.recap(chapter))
            return screens
        }
    }

    static func screens(project: Project) -> [InterviewScreen] {
        InterviewChapter.allCases.flatMap { screens(of: $0, project: project) }
    }

    static func chapter(of screen: InterviewScreen) -> InterviewChapter {
        switch screen {
        case .step: .plot
        case .question(let id): question(id)?.chapter ?? .people
        case .budget: .form
        case .recap(let chapter): chapter
        case .summary: .summary
        }
    }

    // MARK: Auswertung

    /// Standardantworten, wenn eine Frage (noch) nicht beantwortet ist.
    static let defaults: [String: String] = [
        "erwachsene": "2", "kinder": "2", "gaeste": "nie", "alter": "nein", "homeoffice": "nie",
        "kochen": "offen", "hauswirtschaft": "mittel", "wohnen": "offen", "abends": "egal",
    ]

    private static func one(_ id: String, _ choices: [String: [String]]) -> String {
        choices[id]?.first ?? defaults[id] ?? ""
    }

    /// Raumliste aus den Antworten (feste Faustregeln, ohne Server).
    static func rooms(choices: [String: [String]], storeys: Int, adjustments: [RoomAdjustment] = []) -> [StarterRoom] {
        let upper = storeys >= 2 ? 1 : 0
        let adults = Int(one("erwachsene", choices)) ?? 2
        let children = min(4, max(0, Int(one("kinder", choices)) ?? 0))
        let people = adults + children
        let groundLiving = one("alter", choices) == "ja"
        // (Name, Art, Fläche, Geschoss)
        var rooms: [(String, RoomType, Double, Int)] = []

        if one("wohnen", choices) == "getrennt" {
            rooms.append(("Wohnen", .living, people >= 5 ? 26 : 23, 0))
            rooms.append(("Essen", .dining, people >= 5 ? 14 : 12, 0))
        } else {
            rooms.append(("Wohnen/Essen", .living, people >= 5 ? 38 : people >= 3 ? 34 : 30, 0))
        }
        rooms.append(("Küche", .kitchen, one("kochen", choices) == "geschlossen" ? 12 : 10, 0))
        rooms.append(("Diele", .hallway, people >= 4 ? 9 : 8, 0))
        rooms.append(("WC", .wc, 2.5, 0))
        rooms.append(("Hauswirtschaft", .utility,
                      ["klein": 6.0, "mittel": 8.0, "gross": 10.0][one("hauswirtschaft", choices)] ?? 8, 0))
        switch one("homeoffice", choices) {
        case "regelmaessig": rooms.append(("Arbeiten", .office, 9, 0))
        case "zwei": rooms.append(("Arbeiten", .office, 13, 0))
        default: break
        }
        if one("gaeste", choices) == "oft" { rooms.append(("Gästezimmer", .bedroom, 11, 0)) }
        let hobbies = Set(choices["hobby"] ?? [])
        if !hobbies.isDisjoint(with: ["werkstatt", "sport", "musik"]) { rooms.append(("Hobbyraum", .other, 11, upper)) }
        if hobbies.contains("stauraum") { rooms.append(("Abstellraum", .storage, 5, 0)) }

        rooms.append(("Schlafen", .bedroom, groundLiving ? 15 : 14, groundLiving ? 0 : upper))
        if groundLiving { rooms.append(("Duschbad", .bath, 5, 0)) }
        for index in 0..<children {
            rooms.append((children == 1 ? "Kind" : "Kind \(index + 1)", .child, 12, upper))
        }
        // Mit Schlafen unten und ohne Kinder oben reicht das Duschbad.
        if !(groundLiving && children == 0) {
            rooms.append(("Bad", .bath, people >= 4 ? 9 : 8, upper))
        }
        if children >= 3 && !groundLiving { rooms.append(("Duschbad", .bath, 5, upper)) }

        for change in adjustments {
            let index = rooms.firstIndex { $0.0 == change.name }
            switch (change.kind, index) {
            case (.add, nil): rooms.append((change.name, RoomType(lenient: change.type), change.area, storeys >= 2 ? min(1, max(0, change.storey)) : 0))
            case (.resize, let index?): rooms[index].2 = change.area
            case (.remove, let index?): rooms.remove(at: index)
            default: break
            }
        }

        return rooms.map { name, type, area, storey in
            let minWidth = [2.0, 1.5, 1.0].first { SiteRules.roomSizeFits(area: area, tolerancePercent: 10, minWidth: $0) } ?? 1
            return StarterRoom(name: name, type: type, area: area, storey: storey, minWidth: minWidth)
        }
    }

    /// Raumliste des Projekts: Antworten plus übernommene Vorschläge.
    static func rooms(for project: Project) -> [StarterRoom] {
        if let requirements = project.requirements {
            return requirements.rooms(storeys: project.storeyCount, livingArea: project.targetLivingArea)
        }
        return rooms(choices: project.interviewChoices, storeys: project.storeyCount, adjustments: project.interviewAnswers.adjustments)
    }

    /// Wohnfläche zur Raumliste: Räume plus rund 8 % für Wände und Verkehrsfläche, auf 5 m² gerundet.
    static func livingArea(of rooms: [StarterRoom]) -> Double {
        let sum = rooms.reduce(0) { $0 + $1.area }
        return (sum / 0.92 / 5).rounded(.up) * 5
    }

    /// Was aus den Antworten eines Kapitels folgt – die Zeilen am Kapitelende.
    static func consequences(of chapter: InterviewChapter, project: Project) -> [String] {
        let choices = project.interviewChoices
        let rooms = rooms(for: project)
        func room(_ name: String) -> StarterRoom? { rooms.first { $0.name == name } }
        func size(_ room: StarterRoom) -> String { "\(PromptBuilder.format(room.area)) m²" }
        var lines: [String] = []
        switch chapter {
        case .plot, .summary:
            break
        case .people:
            let children = rooms.filter { $0.type == .child }
            if let bed = room("Schlafen") {
                lines.append("Schlafzimmer mit \(size(bed))\(bed.storey == 0 && project.storeyCount >= 2 ? " im Erdgeschoss" : "")")
            }
            if let first = children.first {
                lines.append(children.count == 1 ? "Ein Kinderzimmer mit \(size(first))" : "\(children.count) Kinderzimmer mit je \(size(first))")
            }
            let baths = rooms.filter { $0.type == .bath }
            lines.append(baths.count == 1 ? "Ein Bad und ein Gäste-WC" : "\(baths.count) Bäder und ein Gäste-WC")
            if let guest = room("Gästezimmer") { lines.append("Gästezimmer mit \(size(guest))") }
            else if one("gaeste", choices) == "manchmal" { lines.append("Kein eigenes Gästezimmer – Besuch schläft auf dem Schlafsofa") }
            if one("alter", choices) == "ja" { lines.append("Schlafen und Bad im Erdgeschoss – auch im Alter ohne Treppe erreichbar") }
            if (choices["tiere"] ?? []).contains("hund") { lines.append("Zugang von draußen in die Hauswirtschaft, für nasse Pfoten") }
        case .daily:
            if let office = room("Arbeiten") { lines.append("Arbeitszimmer mit \(size(office)) im Erdgeschoss, nahe am Eingang") }
            else if one("homeoffice", choices) == "abundzu" { lines.append("Kein Arbeitszimmer – eine Arbeitsnische im Wohnbereich oder Flur") }
            if let kitchen = room("Küche") {
                let kind = ["offen": "offen zum Essplatz", "halboffen": "zum Essplatz, abtrennbar", "geschlossen": "als eigener Raum"][one("kochen", choices)] ?? ""
                lines.append("Küche mit \(size(kitchen)), \(kind)")
            }
            if let utility = room("Hauswirtschaft") { lines.append("Hauswirtschaftsraum mit \(size(utility))") }
            if let hobby = room("Hobbyraum") { lines.append("Hobbyraum mit \(size(hobby))") }
            if let storage = room("Abstellraum") { lines.append("Abstellraum mit \(size(storage))") }
        case .living:
            if let living = room("Wohnen/Essen") { lines.append("Ein offener Wohn- und Essbereich mit \(size(living))") }
            if let living = room("Wohnen"), let dining = room("Essen") {
                lines.append("Wohnzimmer mit \(size(living)) und Esszimmer mit \(size(dining))")
            }
            if let sun = sunSentence(choices) { lines.append(sun) }
            let views = (choices["blick"] ?? []).compactMap { viewNames[$0] }
            if !views.isEmpty { lines.append("An die Gartenseite: \(views.joined(separator: ", "))") }
            lines.append(project.storeyCount >= 2 ? "Zwei Geschosse – Treppe und Flur oben kommen dazu" : "Alles auf einer Ebene, ohne Treppe")
        case .outdoor:
            let wishes = project.gardenWishes
            if wishes.isEmpty { lines.append("Ein einfacher Garten mit Rasen") }
            else { lines.append("Im Garten: \(wishes.map(\.label).joined(separator: ", "))") }
            if wishes.contains(.pool) { lines.append("Pool: \(project.poolSize.label)") }
            lines.append("Stil: \(project.gardenStyle.label)")
            switch project.parking {
            case .none: lines.append("Das Auto steht auf der Einfahrt")
            case .carport: lines.append("Carport direkt hinter der Einfahrt")
            case .garage: lines.append("Garage am Haus, an der Einfahrt")
            }
        case .form:
            let shapes = project.preferredShapes
            lines.append(shapes.isEmpty ? "Die Hausform richtet sich nach eurem Budget" : "Vorschläge als \(shapes.map(\.label).joined(separator: ", "))")
            lines.append("Budget: \(Int(project.budgetTotal).formatted(.number.locale(Locale(identifier: "de_DE")))) € für Haus, Außenanlagen und Nebenkosten")
        }
        return lines
    }

    private static let viewNames = ["wohnen": "Wohnen", "essen": "Essplatz", "kueche": "Küche", "arbeiten": "Arbeitszimmer"]

    private static func sunSentence(_ choices: [String: [String]]) -> String? {
        switch one("abends", choices) {
        case "morgens": "Terrasse und Essplatz nach Osten, für die Morgensonne"
        case "mittags": "Terrasse und Wohnbereich nach Süden"
        case "abends": "Terrasse und Wohnbereich nach Westen, für die Abendsonne"
        default: nil
        }
    }

    /// Eine Zeile Zusammenfassung je Kapitel für „Mein Haus“.
    static func summaryLine(of chapter: InterviewChapter, project: Project) -> String {
        switch chapter {
        case .plot:
            return "\(PromptBuilder.format(project.plotWidth)) × \(PromptBuilder.format(project.plotDepth)) m, Straße \(project.streetSide.label(northDegrees: project.northDegrees))"
        case .summary:
            let rooms = project.programRooms ?? []
            return rooms.isEmpty ? "Noch keine Raumliste" : "\(rooms.count) Räume, \(PromptBuilder.format(project.targetLivingArea)) m² Wohnfläche"
        default:
            guard isAnswered(chapter, project: project) else { return "Noch offen" }
            return consequences(of: chapter, project: project).prefix(2).joined(separator: " · ")
        }
    }

    /// Sind alle Fragen mit genau einer Antwort in diesem Kapitel beantwortet?
    static func isAnswered(_ chapter: InterviewChapter, project: Project) -> Bool {
        switch chapter {
        case .plot: return project.plotWidth > 0 && project.plotDepth > 0
        case .summary: return !(project.programRooms ?? []).isEmpty
        default:
            return screens(of: chapter, project: project).allSatisfy { screen in
                guard case .question(let id) = screen, let question = question(id), !question.multi else { return true }
                return !project.interviewChoice(id).isEmpty
            }
        }
    }

    /// Die Antworten als prüfbare Anforderungen: Der Server prüft jede am fertigen Entwurf.
    static func wishList(project: Project) -> [PlanWish] {
        let choices = project.interviewChoices
        let garden = project.gardenWishes
        var list: [PlanWish] = []
        func add(_ id: String, _ kind: String, _ label: String, must: Bool, rooms: [RoomType] = [], others: [RoomType] = []) {
            list.append(PlanWish(id: id, kind: kind, label: label, must: must,
                                 rooms: rooms.map(\.rawValue), others: others.map(\.rawValue)))
        }
        if !one("kochen", choices).isEmpty {
            add("kochen", "adjacent", "Küche direkt am Essplatz", must: true, rooms: [.kitchen], others: [.dining, .living])
        }
        if one("alter", choices) == "ja" || project.requirements?.has(.stepFree) == true {
            add("alter", "ground_floor", "Schlafen und Bad im Erdgeschoss", must: true, rooms: [.bedroom, .bath])
        }
        let views: [(String, String, RoomType)] = [("wohnen", "Wohnen", .living), ("essen", "Essplatz", .dining),
                                                   ("kueche", "Küche", .kitchen), ("arbeiten", "Arbeitszimmer", .office)]
        for (id, name, type) in views where (choices["blick"] ?? []).contains(id) {
            add("blick-\(id)", "garden_view", "Blick in den Garten aus: \(name)", must: false, rooms: [type])
        }
        if (choices["tiere"] ?? []).contains("hund") {
            add("hund", "exterior", "Hauswirtschaft mit Tür nach draußen (Hund)", must: false, rooms: [.utility])
        }
        if project.parking != .none {
            let name = project.parking == .carport ? "Carport" : "Garage"
            add("garage-einfahrt", "garage_at_driveway",
                project.parking == .carport ? "Carport direkt hinter der Einfahrt" : "Garage am Hausrand vor der Einfahrt", must: true)
            add("garage-haus", "garage_to_house",
                "\(project.parking == .carport ? "Vom Carport" : "Von der Garage") direkt in Diele oder Hauswirtschaft", must: false)
        }
        if garden.contains(.terrace) {
            add("terrasse-wohnen", "terrace_at_living", "Terrasse direkt am Wohn- oder Essbereich", must: true)
            let sun = ["morgens": "Morgensonne", "mittags": "Mittagssonne", "abends": "Abendsonne"][one("abends", choices)]
            add("terrasse-sonne", "terrace_sun", "Terrasse zur \(sun ?? "Sonne (Süden oder Westen)")", must: false)
        }
        if garden.contains(.pool) {
            add("pool-sonne", "pool_sun", "Pool in der Sonne, nicht im Hausschatten", must: false)
            add("pool-sicht", "pool_visible", "Pool vom Wohnbereich aus sichtbar", must: false)
        }
        let overrides = project.interviewAnswers.mustOverrides
        return list.map { wish in
            var wish = wish
            if let must = overrides[wish.id] { wish.must = must }
            return wish
        }
    }

    /// Schaltet einen Wunsch zwischen „muss“ und „wäre schön“ um.
    static func setMust(_ must: Bool, wishID: String, project: Project) {
        var answers = project.interviewAnswers
        answers.mustOverrides[wishID] = must
        project.interviewAnswers = answers
        project.proposalsOutdated = true
    }

    /// Eine Zeile für die Startseite: wie weit die Angaben sind.
    static func overviewLine(project: Project) -> String {
        let all = InterviewChapter.allCases
        let done = all.filter { isAnswered($0, project: project) }.count
        if done == all.count { return "\(all.count) Kapitel · alles vollständig" }
        if done == 0 { return "Noch nichts beantwortet" }
        return "\(done) von \(all.count) Kapiteln beantwortet"
    }

    /// Erster Bildschirm mit offener Frage – dort geht es weiter.
    static func resumeScreen(project: Project) -> InterviewScreen {
        let all = screens(project: project)
        if let saved = all.first(where: { $0.id == project.interviewPosition }) { return saved }
        return all.first ?? .summary
    }

    /// Sätze für die KI: was die Antworten über Ausrichtung und Alltag sagen (was keine Raumliste ausdrückt).
    static func briefLines(project: Project) -> [String] {
        let choices = project.interviewChoices
        guard !choices.isEmpty else { return [] }
        if let requirements = project.requirements {
            var lines = requirements.briefLines
            let wishes = project.gardenWishes
            if !wishes.isEmpty { lines.append("Garten: \(wishes.map(\.prompt).joined(separator: ", ")).") }
            lines += WishCatalog.briefLines(selected: project.interviewAnswers.catalogWishes)
            lines += project.interviewAnswers.wishes.map { "Wunsch: \($0)" }
            return lines
        }
        var lines: [String] = []
        let adults = one("erwachsene", choices), children = one("kinder", choices)
        lines.append("Bewohner: \(adults == "3" ? "3 oder mehr" : adults) Erwachsene, \(children) Kinderzimmer.")
        if let sun = sunSentence(choices) { lines.append(sun + ".") }
        let views = (choices["blick"] ?? []).compactMap { viewNames[$0] }
        if !views.isEmpty { lines.append("Blick in den Garten aus: \(views.joined(separator: ", ")).") }
        switch one("kochen", choices) {
        case "offen": lines.append("Küche offen zum Essplatz.")
        case "halboffen": lines.append("Küche am Essplatz, abtrennbar.")
        case "geschlossen": lines.append("Küche als eigener, geschlossener Raum neben dem Essplatz.")
        default: break
        }
        if one("homeoffice", choices) == "abundzu" { lines.append("Arbeitsnische statt Arbeitszimmer.") }
        if one("gaeste", choices) == "manchmal" { lines.append("Besuch schläft auf dem Schlafsofa.") }
        if one("alter", choices) == "ja" { lines.append("Schlafen und Duschbad im Erdgeschoss, schwellenarm.") }
        if (choices["tiere"] ?? []).contains("hund") { lines.append("Hund: Hauswirtschaft mit Zugang von draußen.") }
        let wishes = project.gardenWishes
        if !wishes.isEmpty { lines.append("Garten: \(wishes.map(\.prompt).joined(separator: ", ")); Stil \(project.gardenStyle.label).") }
        lines += project.interviewAnswers.wishes
        for (id, note) in project.interviewAnswers.notes.sorted(by: { $0.key < $1.key }) {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, let question = question(id) { lines.append("\(question.text) \(trimmed)") }
        }
        return lines
    }

    /// Antworten aus einem bestehenden Projekt ableiten (einmalig, damit niemand von vorn beginnt).
    static func inferredChoices(from project: Project) -> [String: [String]] {
        let rooms = project.programRooms ?? []
        guard !rooms.isEmpty else { return [:] }
        func has(_ type: RoomType) -> Bool { rooms.contains { $0.type == type } }
        var choices: [String: [String]] = [:]
        choices["kinder"] = ["\(min(4, rooms.filter { $0.type == .child }.count))"]
        choices["erwachsene"] = ["2"]
        choices["wohnen"] = [has(.dining) ? "getrennt" : "offen"]
        choices["homeoffice"] = [has(.office) ? "regelmaessig" : "nie"]
        choices["gaeste"] = [rooms.contains { $0.name.lowercased().contains("gäste") } ? "oft" : "nie"]
        choices["alter"] = [project.storeyCount >= 2 && rooms.contains { $0.type == .bedroom && $0.storey == 0 && !$0.name.lowercased().contains("gäste") } ? "ja" : "nein"]
        if has(.storage) { choices["hobby"] = ["stauraum"] }
        return choices
    }

    // MARK: Rat des Architekten

    /// Anfrage für den Rat am Kapitelende: Fragen mit Antworten im Klartext und die aktuelle Raumliste.
    static func adviceRequest(chapter: InterviewChapter, project: Project) -> AdviceRequestBody {
        let answers: [AdviceRequestBody.Answer] = screens(of: chapter, project: project).compactMap { screen in
            guard case .question(let id) = screen, let question = question(id) else { return nil }
            let chosen = project.interviewChoice(id)
            let labels = question.options.filter { chosen.contains($0.id) }.map(\.label)
            return .init(question: question.text, answers: labels, note: String(project.interviewNote(id).prefix(400)))
        }
        let rooms = rooms(for: project).map {
            AdviceRequestBody.Room(name: $0.name, type: $0.type.rawValue, areaM2: $0.area, storey: $0.storey)
        }
        let site = SiteRules.briefLines(project.siteInput, northDegrees: project.northDegrees).joined(separator: " ")
        return AdviceRequestBody(chapter: chapter.title, answers: answers, rooms: rooms,
                                 storeys: min(2, max(1, project.storeyCount)), site: String(site.prefix(600)), provider: nil)
    }

    /// Übernimmt einen Vorschlag: als Änderung der Raumliste oder als Wunsch fürs Entwerfen.
    static func accept(_ suggestion: AdviceSuggestion, project: Project) {
        var answers = project.interviewAnswers
        switch suggestion.action {
        case "add_room":
            guard let name = suggestion.roomName, let area = suggestion.areaM2 else { return }
            answers.adjustments.append(.init(kind: .add, name: name, type: suggestion.roomType ?? RoomType.other.rawValue,
                                             area: area, storey: suggestion.storey ?? 0))
        case "resize_room":
            guard let name = suggestion.roomName, let area = suggestion.areaM2 else { return }
            answers.adjustments.removeAll { $0.kind == .resize && $0.name == name }
            answers.adjustments.append(.init(kind: .resize, name: name, area: area))
        case "remove_room":
            guard let name = suggestion.roomName else { return }
            answers.adjustments.append(.init(kind: .remove, name: name))
        case "wish":
            guard let wish = suggestion.wish, !answers.wishes.contains(wish) else { return }
            answers.wishes.append(wish)
        default:
            return
        }
        project.interviewAnswers = answers
        if !(project.ideas ?? []).isEmpty { project.proposalsOutdated = true }
    }

    // MARK: Übernehmen

    /// Stimmt die Raumliste des Projekts mit der aus den Antworten überein (Name, Größe, Geschoss)?
    static func programMatches(_ project: Project) -> Bool {
        let derived = rooms(for: project)
            .map { "\($0.name)|\($0.area)|\($0.storey)" }.sorted()
        let current = (project.programRooms ?? []).filter { $0.type != .stairs && $0.type != .garage }
            .map { "\($0.name)|\($0.targetArea)|\($0.storey)" }.sorted()
        return derived == current
    }

    /// Ersetzt Raumliste und Nachbarschaften durch die Liste aus den Antworten und passt die Hausgröße an.
    static func applyRooms(to project: Project, context: ModelContext) {
        // Selbst gesetzte Verbindungen bleiben, solange es beide Räume (nach Namen) weiter gibt.
        let nameByID = Dictionary((project.programRooms ?? []).map { ($0.roomID, $0.name) }, uniquingKeysWith: { a, _ in a })
        let keptLinks = (project.programRelations ?? []).compactMap { relation -> (String, String, String, Bool)? in
            guard let from = nameByID[relation.fromID], let to = nameByID[relation.toID] else { return nil }
            return (from, to, relation.typeRaw, relation.isRequired)
        }
        for room in project.programRooms ?? [] { context.delete(room) }
        for relation in project.programRelations ?? [] { context.delete(relation) }
        project.programRooms = []
        project.programRelations = []
        let derived = rooms(for: project)
        var ids = Set<String>()
        var idByName: [String: String] = [:]
        for (index, starter) in derived.enumerated() {
            let id = PlanMapping.makeRoomID(name: starter.name, existing: ids)
            ids.insert(id)
            idByName[starter.name] = id
            let room = ProgramRoom(roomID: id, name: starter.name, type: starter.type, targetArea: starter.area)
            room.storey = starter.storey
            room.minWidth = starter.minWidth
            if starter.type == .wc { room.tolerancePercent = 20 }
            room.sortIndex = index
            context.insert(room)
            project.programRooms?.append(room)
        }
        for (from, to, type, required) in keptLinks {
            guard let a = idByName[from], let b = idByName[to] else { continue }
            let relation = ProgramRelation(fromID: a, toID: b, type: type)
            relation.isRequired = required
            context.insert(relation)
            project.programRelations?.append(relation)
        }
        // Küche und Essplatz gehören zusammen – offen, außer bei eigener Küche.
        if let kitchen = idByName["Küche"], let dining = idByName["Essen"] ?? idByName["Wohnen/Essen"],
           !(project.programRelations ?? []).contains(where: { Set([$0.fromID, $0.toID]) == Set([kitchen, dining]) }) {
            let open = one("kochen", project.interviewChoices) != "geschlossen"
            let relation = ProgramRelation(fromID: kitchen, toID: dining, type: open ? "open_connection" : "adjacent")
            relation.isRequired = false
            context.insert(relation)
            project.programRelations?.append(relation)
        }
        // Im neuen Ablauf gibt die Wohnfläche selbst den Rahmen vor; sonst folgt sie der Raumliste.
        if project.requirements == nil { project.targetLivingArea = livingArea(of: derived) }
        let size = SiteRules.houseSize(area: SiteRules.footprint(livingArea: project.targetLivingArea, storeys: project.storeyCount),
                                       proportion: project.houseProportion)
        var rect = project.houseRect
        rect.size = size
        project.houseRect = SiteRules.clampHouse(rect, plotWidth: project.plotWidth, plotDepth: project.plotDepth)
        try? context.save()
    }
}

// MARK: Antworten am Projekt

extension Project {
    /// Die grobe Erdgeschoss-Skizze; fehlende oder kaputte Daten ergeben eine leere Skizze.
    var sketch: Sketch {
        get { sketchData.flatMap { try? JSONDecoder().decode(Sketch.self, from: $0) } ?? Sketch() }
        set { sketchData = try? JSONEncoder().encode(newValue) }
    }

    var interviewAnswers: InterviewAnswers {
        get { interviewData.flatMap { try? JSONDecoder().decode(InterviewAnswers.self, from: $0) } ?? InterviewAnswers() }
        set { interviewData = try? JSONEncoder().encode(newValue) }
    }

    /// Alle Antworten, auch die, die in eigenen Feldern des Projekts liegen.
    var interviewChoices: [String: [String]] {
        var choices = interviewAnswers.choices
        for id in Self.fieldBacked { choices[id] = interviewChoice(id) }
        return choices
    }

    private static let fieldBacked = ["geschosse", "flaechen", "charakter", "pool", "gartenstil", "auto", "formen"]
    private static let areaWishes: [GardenWish] = [.terrace, .secondTerrace, .pool, .play, .vegetables, .shed]
    private static let characterWishes: [GardenWish] = [.green, .privacy, .easyCare]

    func interviewChoice(_ id: String) -> [String] {
        switch id {
        case "geschosse": ["\(min(2, max(1, storeyCount)))"]
        case "flaechen": gardenWishes.filter(Self.areaWishes.contains).map(\.rawValue)
        case "charakter": gardenWishes.filter(Self.characterWishes.contains).map(\.rawValue)
        case "pool": [poolSize.rawValue]
        case "gartenstil": [gardenStyle.rawValue]
        case "auto": [parking.rawValue]
        case "formen": preferredShapes.map(\.rawValue)
        default: interviewAnswers.choices[id] ?? []
        }
    }

    func setInterviewChoice(_ id: String, _ values: [String]) {
        guard values != interviewChoice(id) else { return }
        switch id {
        case "geschosse": storeyCount = Int(values.first ?? "") ?? storeyCount
        case "flaechen":
            gardenWishes = gardenWishes.filter { !Self.areaWishes.contains($0) } + values.compactMap(GardenWish.init(rawValue:))
        case "charakter":
            gardenWishes = gardenWishes.filter { !Self.characterWishes.contains($0) } + values.compactMap(GardenWish.init(rawValue:))
        case "pool": poolSize = values.first.flatMap(PoolSize.init(rawValue:)) ?? poolSize
        case "gartenstil": gardenStyle = values.first.flatMap(GardenStyle.init(rawValue:)) ?? gardenStyle
        case "auto": parking = values.first.flatMap(ParkingChoice.init(rawValue:)) ?? parking
        case "formen": preferredShapes = values.compactMap(HouseShape.init(rawValue:))
        default:
            var answers = interviewAnswers
            answers.choices[id] = values
            interviewAnswers = answers
        }
        if !(ideas ?? []).isEmpty { proposalsOutdated = true }
    }

    func interviewNote(_ id: String) -> String { interviewAnswers.notes[id] ?? "" }

    func setInterviewNote(_ id: String, _ text: String) {
        guard text != interviewNote(id) else { return }
        var answers = interviewAnswers
        answers.notes[id] = text.isBlank ? nil : text
        interviewAnswers = answers
        if !(ideas ?? []).isEmpty { proposalsOutdated = true }
    }

    /// Beim ersten Öffnen: Antworten aus den bisherigen Angaben vorbelegen.
    func prepareInterview() {
        guard interviewData == nil else { return }
        var answers = InterviewAnswers()
        answers.choices = Interview.inferredChoices(from: self)
        interviewAnswers = answers
    }
}
