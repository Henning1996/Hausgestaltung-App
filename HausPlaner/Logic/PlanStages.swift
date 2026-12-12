import Foundation
import SwiftData

/// Die Stufen des Ablaufs nach den Vorschlägen.
enum PlanStage: String {
    /// Engere Auswahl: höchstens drei Entwürfe zum Anpassen und Vergleichen.
    case shortlist
    /// Euer Entwurf: genau einer.
    case chosen
    /// Verworfen, nur noch zum Ansehen.
    case archive
}

/// Was als Nächstes zu tun ist – die Startseite zeigt genau das.
enum NextStep: Equatable {
    case answerQuestions
    case createProposals
    case renewProposals
    case pickFavourites
    case compareAndChoose
    case refineDesign

    var title: String {
        switch self {
        case .answerQuestions: "Fragen beantworten"
        case .createProposals: "Vorschläge erstellen"
        case .renewProposals: "Vorschläge neu erstellen"
        case .pickFavourites: "Vorschläge ansehen"
        case .compareAndChoose: "Engere Auswahl ansehen"
        case .refineDesign: "Euren Entwurf ansehen"
        }
    }

    var hint: String {
        switch self {
        case .answerQuestions: "Aus euren Antworten entstehen die Vorschläge für Haus und Garten."
        case .createProposals: "Aus euren Angaben entstehen mehrere Vorschläge für Haus und Garten. Das dauert zwei bis drei Minuten."
        case .renewProposals: "Ihr habt Angaben geändert – die bisherigen Vorschläge passen nicht mehr dazu."
        case .pickFavourites: "Nehmt bis zu drei Vorschläge in die engere Auswahl."
        case .compareAndChoose: "Passt die Entwürfe an, vergleicht sie und wählt euren."
        case .refineDesign: "Ändert Räume, Garten, Türen und Fenster direkt im Bild."
        }
    }

    var symbol: String {
        switch self {
        case .answerQuestions: "list.bullet.clipboard"
        case .createProposals, .renewProposals: "wand.and.stars"
        case .pickFavourites: "square.stack"
        case .compareAndChoose: "rectangle.split.3x1"
        case .refineDesign: "house"
        }
    }
}

extension IdeaRecord {
    /// Kennung, an der ein Entwurf seinen Vorschlag wiedererkennt.
    var sourceKey: String { "\(batchID.uuidString)-\(Int((createdAt.timeIntervalSince1970 * 1000).rounded()))" }
}

extension Variant {
    var stage: PlanStage? {
        get { PlanStage(rawValue: stageRaw) }
        set { stageRaw = newValue?.rawValue ?? "" }
    }

    /// Die beim Übernehmen geprüften Wünsche (leer bei eigenen und älteren Entwürfen).
    var wishResults: [PlanWishResult] {
        get { wishData.flatMap { try? JSONDecoder().decode([PlanWishResult].self, from: $0) } ?? [] }
        set { wishData = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
    }
}

extension Project {
    static let shortlistLimit = 3

    private func plans(in stage: PlanStage) -> [Variant] {
        sortedVariants.filter { $0.stage == stage }
    }

    /// Engere Auswahl, älteste zuerst.
    var shortlist: [Variant] { plans(in: .shortlist) }

    /// Euer Entwurf (höchstens einer).
    var chosenPlan: Variant? { plans(in: .chosen).last }

    /// Archiv, neueste zuerst.
    var archivedPlans: [Variant] { plans(in: .archive).reversed() }

    var shortlistIsFull: Bool { shortlist.count >= Self.shortlistLimit }

    /// Ordnet Entwürfe aus älteren App-Versionen ein: Der bisherige Favorit bleibt euer Entwurf,
    /// alle anderen kommen ins Archiv. Leere Platzhalter werden gelöscht.
    func migrateStages(context: ModelContext) {
        let open = sortedVariants.filter { $0.stage == nil }
        guard !open.isEmpty else { return }
        let filled = open.filter { !($0.rooms ?? []).isEmpty || !($0.outdoorAreas ?? []).isEmpty }
        for empty in open where !filled.contains(where: { $0 === empty }) {
            variants?.removeAll { $0 === empty }
            context.delete(empty)
        }
        let favourite = chosenPlan == nil ? (filled.first(where: \.isFavorite) ?? filled.first) : nil
        for variant in filled { variant.stage = variant === favourite ? .chosen : .archive }
    }

    /// Nimmt den Entwurf in die engere Auswahl. `false`, wenn sie voll ist.
    @discardableResult
    func addToShortlist(_ variant: Variant) -> Bool {
        if variant.stage == .shortlist { return true }
        guard !shortlistIsFull else { return false }
        variant.stage = .shortlist
        return true
    }

    /// Macht den Entwurf zu „eurem“. Der bisherige geht zurück in die engere Auswahl, bei vollem Platz ins Archiv.
    func choose(_ variant: Variant) {
        let previous = plans(in: .chosen).filter { $0 !== variant }
        variant.stage = .chosen
        for old in previous { old.stage = shortlistIsFull ? .archive : .shortlist }
    }

    /// Nimmt „euren Entwurf“ zurück in die engere Auswahl. `false`, wenn sie voll ist.
    @discardableResult
    func returnToShortlist(_ variant: Variant) -> Bool {
        guard !shortlistIsFull else { return false }
        variant.stage = .shortlist
        return true
    }

    func archive(_ variant: Variant) {
        variant.stage = .archive
    }

    /// Gibt es schon einen Entwurf aus diesem Vorschlag in der engeren Auswahl oder als euren Entwurf?
    func activePlan(from idea: IdeaRecord) -> Variant? {
        let key = idea.sourceKey
        return sortedVariants.first { $0.sourceKey == key && ($0.stage == .shortlist || $0.stage == .chosen) }
    }

    /// Der Vorschlag, aus dem ein Entwurf stammt (nil bei eigenen Entwürfen oder gelöschten Vorschlägen).
    func sourceIdea(of variant: Variant) -> IdeaRecord? {
        guard !variant.sourceKey.isEmpty else { return nil }
        return (ideas ?? []).first { $0.sourceKey == variant.sourceKey }
    }

    /// Grundstück oder Bauregeln haben sich geändert: Vorhandene Vorschläge passen nicht mehr sicher dazu.
    func markProposalsOutdated() {
        if !(ideas ?? []).isEmpty { proposalsOutdated = true }
    }

    /// Der nächste sinnvolle Schritt.
    var nextStep: NextStep {
        if (programRooms ?? []).isEmpty && chosenPlan == nil && shortlist.isEmpty { return .answerQuestions }
        if chosenPlan != nil { return .refineDesign }
        if !shortlist.isEmpty { return .compareAndChoose }
        if (ideas ?? []).isEmpty { return .createProposals }
        return proposalsOutdated ? .renewProposals : .pickFavourites
    }
}

/// Übernimmt einen Vorschlag als Entwurf in die engere Auswahl.
enum Shortlisting {
    enum Outcome: Equatable {
        case added(name: String)
        case full
    }

    static let fullMessage = "Die engere Auswahl ist voll (3 Entwürfe). Legt dort zuerst einen ins Archiv."

    @MainActor
    static func add(idea: IdeaRecord, layout: PlanLayout, outdoor: PlanOutdoor?, wishes: [PlanWishResult],
                    project: Project, context: ModelContext) -> Outcome {
        guard !project.shortlistIsFull else { return .full }
        let name = PlanMapping.uniqueName(idea.title, in: project)
        let variant = PlanMapping.makeVariant(from: layout, project: project, name: name,
                                              notes: "Idee: \(idea.title) – \(idea.idea)", context: context)
        if let outdoor {
            GardenPlanning.apply(GardenPlanning.areas(for: outdoor, project: project), to: variant, context: context)
        }
        variant.wishResults = wishes
        variant.sourceKey = idea.sourceKey
        variant.stage = .shortlist
        try? context.save()
        return .added(name: name)
    }

    /// Ersetzt Haus und Garten eines Entwurfs durch den neuen Stand seines Vorschlags (nach „Mit KI ändern“).
    /// Name, Stufe und Herkunft bleiben; was im Bild von Hand geändert wurde, geht dabei verloren.
    @MainActor
    static func replace(_ variant: Variant, layout: PlanLayout, outdoor: PlanOutdoor?, wishes: [PlanWishResult],
                        project: Project, context: ModelContext) {
        PlanMapping.fill(variant, from: layout, project: project, context: context)
        GardenPlanning.apply(outdoor.map { GardenPlanning.areas(for: $0, project: project) } ?? [], to: variant, context: context)
        variant.wishResults = wishes
        try? context.save()
    }
}
