import Foundation
import SwiftData

/// Was im Haus vorhanden sein muss (Schritt „Anforderungen“).
enum MustFeature: String, CaseIterable, Codable, Identifiable {
    case garage, cellar = "keller", homeOffice = "homeoffice", stepFree = "barrierefrei", guestWC = "gaeste-wc", terrace = "terrasse"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .garage: "Garage"
        case .cellar: "Keller"
        case .homeOffice: "Homeoffice"
        case .stepFree: "Barrierefrei"
        case .guestWC: "Gäste-WC"
        case .terrace: "Terrasse"
        }
    }
}

/// Muss-Kriterien: Zahl der Zimmer und was das Haus haben muss.
/// Wohnfläche und Geschosse liegen am Projekt (`targetLivingArea`, `storeyCount`), Garage und Terrasse ebenfalls
/// (`parking`, `gardenWishes`), damit Grundstück, Kosten und Garten sie weiter kennen.
struct HouseRequirements: Codable, Equatable {
    /// Schlafzimmer einschließlich Elternschlafzimmer.
    var bedrooms: Int = 3
    var bathrooms: Int = 1
    var utilityRooms: Int = 1
    /// Technik (Heizung, Hausanschluss) im Hauswirtschaftsraum statt in einem eigenen Raum.
    var technicalWithUtility: Bool = true
    /// rawValues von `MustFeature`, die nicht am Projekt liegen (Keller, Homeoffice, Barrierefrei, Gäste-WC).
    var features: [String] = [MustFeature.guestWC.rawValue]
    /// Eigene Anforderungen in Worten.
    var custom: [String] = []

    static let bedroomRange = 1...8
    static let bathroomRange = 1...4
    static let utilityRange = 0...3

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bedrooms = try c.decodeIfPresent(Int.self, forKey: .bedrooms) ?? 3
        bathrooms = try c.decodeIfPresent(Int.self, forKey: .bathrooms) ?? 1
        utilityRooms = try c.decodeIfPresent(Int.self, forKey: .utilityRooms) ?? 1
        technicalWithUtility = try c.decodeIfPresent(Bool.self, forKey: .technicalWithUtility) ?? true
        features = try c.decodeIfPresent([String].self, forKey: .features) ?? []
        custom = try c.decodeIfPresent([String].self, forKey: .custom) ?? []
    }

    func has(_ feature: MustFeature) -> Bool { features.contains(feature.rawValue) }

    /// Raumliste aus den Muss-Kriterien, auf die gewünschte Wohnfläche gebracht (feste Faustregeln, ohne Server).
    func rooms(storeys: Int, livingArea: Double) -> [StarterRoom] {
        let upper = storeys >= 2 ? 1 : 0
        let bedrooms = min(Self.bedroomRange.upperBound, max(Self.bedroomRange.lowerBound, self.bedrooms))
        let bathrooms = min(Self.bathroomRange.upperBound, max(Self.bathroomRange.lowerBound, self.bathrooms))
        let utilities = min(Self.utilityRange.upperBound, max(Self.utilityRange.lowerBound, utilityRooms))
        let stepFree = has(.stepFree)
        // (Name, Art, Fläche, Geschoss, wächst mit der Wohnfläche)
        var rooms: [(String, RoomType, Double, Int, Bool)] = []

        rooms.append(("Wohnen/Essen", .living, bedrooms >= 4 ? 38 : bedrooms >= 3 ? 34 : 30, 0, true))
        rooms.append(("Küche", .kitchen, 10, 0, true))
        rooms.append(("Diele", .hallway, bedrooms >= 4 ? 9 : 8, 0, false))
        if has(.guestWC) { rooms.append(("WC", .wc, 2.5, 0, false)) }
        for index in 0..<utilities {
            let withTechnical = index == 0 && technicalWithUtility
            rooms.append((index == 0 ? "Hauswirtschaft" : "Hauswirtschaft \(index + 1)", .utility,
                          index == 0 ? (withTechnical ? 9 : 7) : 6, 0, false))
        }
        if !technicalWithUtility || utilities == 0 { rooms.append(("Technik", .technical, 5, 0, false)) }
        if has(.homeOffice) { rooms.append(("Arbeiten", .office, 10, 0, true)) }

        rooms.append(("Schlafen", .bedroom, 14, stepFree ? 0 : upper, true))
        for index in 1..<bedrooms {
            rooms.append(("Zimmer \(index + 1)", .child, 12, upper, true))
        }
        // Barrierefrei auf zwei Geschossen: zuerst ein Duschbad unten am Schlafzimmer, dann das große Bad oben.
        var baths: [(String, Double, Int)] = []
        if stepFree && upper == 1 { baths.append(("Duschbad", 6, 0)) }
        baths.append(("Bad", bedrooms >= 4 ? 9 : 8, upper))
        while baths.count < bathrooms { baths.append(("Duschbad", 5, upper)) }
        let showers = baths.prefix(bathrooms).filter { $0.0 == "Duschbad" }.count
        var showerNumber = 0
        for (name, area, storey) in baths.prefix(bathrooms) {
            var label = name
            if name == "Duschbad" {
                showerNumber += 1
                if showers > 1 { label = "Duschbad \(showerNumber)" }
            }
            rooms.append((label, .bath, area, storey, false))
        }

        // Auf die Wohnfläche bringen: Räume (ohne Wände und Wege, rund 8 %) wachsen oder schrumpfen in Grenzen.
        let net = max(0, livingArea) * 0.92
        let fixed = rooms.filter { !$0.4 }.reduce(0) { $0 + $1.2 }
        let flexible = rooms.filter(\.4).reduce(0) { $0 + $1.2 }
        let factor = flexible > 0 && net > 0 ? min(1.8, max(0.75, (net - fixed) / flexible)) : 1
        return rooms.map { name, type, area, storey, grows in
            let sized = grows ? (area * factor * 2).rounded() / 2 : area
            let minWidth = [2.0, 1.5, 1.0].first { SiteRules.roomSizeFits(area: sized, tolerancePercent: 10, minWidth: $0) } ?? 1
            return StarterRoom(name: name, type: type, area: sized, storey: storey, minWidth: minWidth)
        }
    }

    /// Sätze für die KI: was die Raumliste allein nicht ausdrückt.
    var briefLines: [String] {
        var lines: [String] = []
        if has(.cellar) { lines.append("Muss: Keller.") }
        if has(.stepFree) { lines.append("Muss: barrierefrei – Schlafen und Duschbad im Erdgeschoss, schwellenlos.") }
        lines += custom.map { "Muss: \($0)" }
        return lines
    }
}

// MARK: Am Projekt

extension Project {
    /// Muss-Kriterien des neuen Ablaufs (`nil`, solange sie nie gesetzt wurden).
    var requirements: HouseRequirements? {
        get { interviewAnswers.requirements }
        set {
            var answers = interviewAnswers
            answers.requirements = newValue
            interviewAnswers = answers
            markProposalsOutdated()
        }
    }

    /// Die Muss-Kriterien zum Bearbeiten: gespeicherte oder aus den bisherigen Angaben abgeleitete.
    var editableRequirements: HouseRequirements {
        get { requirements ?? Requirements.inferred(from: self) }
        set { requirements = newValue }
    }

    func has(_ feature: MustFeature) -> Bool {
        switch feature {
        case .garage: parking == .garage
        case .terrace: gardenWishes.contains(.terrace)
        default: editableRequirements.has(feature)
        }
    }

    func setFeature(_ feature: MustFeature, _ on: Bool) {
        switch feature {
        case .garage:
            parking = on ? .garage : .none
            markProposalsOutdated()
        case .terrace:
            gardenWishes = on ? gardenWishes + [.terrace] : gardenWishes.filter { $0 != .terrace }
            markProposalsOutdated()
        default:
            var requirements = editableRequirements
            requirements.features.removeAll { $0 == feature.rawValue }
            if on { requirements.features.append(feature.rawValue) }
            self.requirements = requirements
        }
    }
}

enum Requirements {
    /// Muss-Kriterien aus einer bestehenden Raumliste ableiten, damit niemand von vorn beginnt.
    static func inferred(from project: Project) -> HouseRequirements {
        var result = HouseRequirements()
        let rooms = project.programRooms ?? []
        guard !rooms.isEmpty else { return result }
        func count(_ type: RoomType) -> Int { rooms.filter { $0.type == type }.count }
        result.bedrooms = max(1, count(.bedroom) + count(.child))
        result.bathrooms = max(1, count(.bath))
        result.utilityRooms = count(.utility)
        result.technicalWithUtility = count(.technical) == 0
        var features: [MustFeature] = []
        if count(.wc) > 0 { features.append(.guestWC) }
        if count(.office) > 0 { features.append(.homeOffice) }
        if project.storeyCount >= 2, rooms.contains(where: { $0.type == .bedroom && $0.storey == 0 }) { features.append(.stepFree) }
        result.features = features.map(\.rawValue)
        return result
    }
}
