import Foundation

/// Ein Wunsch aus dem Katalog.
struct CatalogWish: Identifiable, Equatable {
    let id: String
    let label: String
}

/// Ein Bereich der Wunschliste.
struct WishCategory: Identifiable, Equatable {
    let id: String
    let title: String
    /// Kurzer Name für die Umschalter oben.
    let short: String
    let wishes: [CatalogWish]
}

/// Die Wunschliste zum Stöbern (Schritt „Wünsche“): Ideen und Träume, nach Bereichen.
enum WishCatalog {
    static let categories: [WishCategory] = [
        category("wohnen", "Wohnen und Architektur", "Wohnen", [
            "Offener Wohnbereich mit Küche und Esszimmer",
            "Bodentiefe Fenster",
            "Luftraum über zwei Geschosse",
            "Hohe Decken",
            "Geschützter Innenhof",
            "Große Panorama-Schiebetüren",
            "Sitzfenster mit gemütlicher Sitznische",
            "Kamin",
            "Schwebende Treppe",
            "Indirekte Beleuchtung in Decken, Wänden und Möbeln",
            "Durchgängige Sichtachsen vom Eingangsbereich bis in den Garten",
        ]),
        category("kueche", "Küche und Haushalt", "Küche", [
            "Große Kücheninsel",
            "Hidden Kitchen (versteckte Zweitküche)",
            "Separate Speisekammer",
            "Direkter Garagenzugang zur Küche",
            "Integrierter Weinkühlschrank",
            "Separate Kaffee-Bar",
            "Wäscheabwurf zum Hauswirtschaftsraum",
            "Waschraum in der Nähe des Schlafzimmers",
            "Zentralstaubsauger",
            "Versteckte Station für Saug- und Wischroboter",
            "Integrierte Einbauschränke",
        ]),
        category("schlafen", "Schlafzimmer und Badezimmer", "Schlafen & Bad", [
            "Master Suite mit eigener Ankleide und Badezimmer",
            "Begehbarer Kleiderschrank",
            "Freistehende Badewanne",
            "Großzügige Walk-in-Dusche",
            "Doppelwaschtisch",
            "Regendusche",
            "Dusch-WC",
            "Eigene Sauna",
            "Klimaanlage",
            "Privater Balkon am Schlafzimmer",
        ]),
        category("freizeit", "Freizeit und persönliche Interessen", "Freizeit", [
            "Eigenes Heimkino",
            "Gaming-Zimmer",
            "Zwei separate Homeoffice-Räume",
            "Fitnessraum",
            "Werkstatt",
            "Maker-Raum für 3D-Drucker, Elektronik und Technik",
            "Bibliothek oder Lesezimmer",
            "Flexibel nutzbarer Hobbyraum",
            "Eigene Hausbar",
        ]),
        category("garten", "Garten und Außenbereich", "Garten", [
            "Fest eingebauter Pool",
            "Outdoor-Küche",
            "Überdachte Terrasse",
            "Lamellenpergola",
            "Whirlpool",
            "Außendusche",
            "Feuerstelle",
            "Lounge-Bereich",
            "Automatische Gartenbewässerung",
            "Elektrisches Einfahrtstor",
            "Uneinsehbarer Garten",
            "Stimmungsvolle Gartenbeleuchtung",
        ]),
        category("technik", "Technik und Smart Home", "Technik", [
            "Vollständig integriertes Smart Home",
            "Automatische Beschattung abhängig von Sonne und Temperatur",
            "Intelligente Beleuchtung mit automatischen Lichtszenen",
            "Photovoltaikanlage mit Batteriespeicher",
            "Fußbodenkühlung",
            "Zentrale Wohnraumlüftung",
            "Multiroom-Soundsystem",
            "Schlüsselloser Zugang per Fingerabdruck oder Smartphone",
            "Paketbox für Lieferungen",
            "Netzwerkanschlüsse in allen relevanten Räumen",
            "Zentraler Serverschrank für Netzwerk und Haustechnik",
            "Wallbox für Elektroautos",
        ]),
        category("vergessen", "Häufig vergessene Wünsche", "Oft vergessen", [
            "Keine sichtbaren Kabel oder Steckdosenleisten",
            "Guter Schallschutz zwischen den Zimmern",
            "Viel versteckter Stauraum",
            "Stauraum für Weihnachtsdekoration und Koffer",
            "Große Garage mit zusätzlicher Lagerfläche",
            "Steckdosen in Fensterlaibungen",
            "Automatische Nachtbeleuchtung auf Fluren und Treppen",
            "Versteckte Abstellmöglichkeiten für Schuhe und Jacken",
            "Kurze Wege bei alltäglichen Aufgaben",
            "Möglichst geringer Reinigungs- und Pflegeaufwand",
            "Altersgerechtes Wohnen",
            "Erweiterungsmöglichkeiten für zukünftige Technik",
        ]),
    ]

    /// IDs sind Bereich und laufende Nummer („kueche-3“): stabil, solange neue Wünsche hinten angehängt werden.
    private static func category(_ id: String, _ title: String, _ short: String, _ labels: [String]) -> WishCategory {
        WishCategory(id: id, title: title, short: short,
                     wishes: labels.enumerated().map { CatalogWish(id: "\(id)-\($0.offset + 1)", label: $0.element) })
    }

    static func wish(_ id: String) -> CatalogWish? {
        categories.lazy.flatMap(\.wishes).first { $0.id == id }
    }

    /// Ausgewählte Wünsche eines Bereichs, in Katalog-Reihenfolge.
    static func selected(in category: WishCategory, from ids: [String]) -> [CatalogWish] {
        let chosen = Set(ids)
        return category.wishes.filter { chosen.contains($0.id) }
    }

    /// Zeile unter dem Bereich: die gewählten Wünsche, sonst drei Beispiele.
    static func preview(of category: WishCategory, selected ids: [String]) -> String {
        let chosen = selected(in: category, from: ids)
        if chosen.isEmpty {
            return "z. B. " + category.wishes.prefix(3).map(\.label).joined(separator: ", ")
        }
        return chosen.map(\.label).joined(separator: ", ")
    }

    /// Sätze für die KI: je Bereich eine Zeile mit den gewählten Wünschen.
    static func briefLines(selected ids: [String]) -> [String] {
        categories.compactMap { category in
            let chosen = selected(in: category, from: ids)
            guard !chosen.isEmpty else { return nil }
            return "Wünsche (\(category.title)): \(chosen.map(\.label).joined(separator: ", "))."
        }
    }
}

extension Project {
    /// Ausgewählte Wünsche aus dem Katalog (IDs).
    var catalogWishIDs: [String] {
        get { interviewAnswers.catalogWishes }
        set {
            var answers = interviewAnswers
            answers.catalogWishes = newValue
            interviewAnswers = answers
            markProposalsOutdated()
        }
    }

    func toggleCatalogWish(_ id: String) {
        if catalogWishIDs.contains(id) { catalogWishIDs.removeAll { $0 == id } } else { catalogWishIDs.append(id) }
    }

    /// Eigene Wünsche in Worten (dieselbe Liste, in der früher übernommene Ratschläge landeten).
    var ownWishes: [String] {
        get { interviewAnswers.wishes }
        set {
            var answers = interviewAnswers
            answers.wishes = newValue
            interviewAnswers = answers
            markProposalsOutdated()
        }
    }

    /// Alle Wünsche zusammen (Katalog und eigene).
    var wishCount: Int { catalogWishIDs.count + ownWishes.count }
}
