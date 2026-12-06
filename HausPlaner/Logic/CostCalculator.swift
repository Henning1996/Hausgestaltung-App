import Foundation

/// Reine Kostenrechnung ohne SwiftData, damit sie testbar bleibt.
enum CostCalculator {
    struct RoomInput {
        var width: Double
        var depth: Double
    }

    struct OutdoorInput {
        var kind: OutdoorKind
        var width: Double
        var depth: Double
        /// Projektspezifischer Preis; `nil` = Platzhalter-Richtwert der Art.
        var costPerSquareMeter: Double?
    }

    struct ManualItem {
        var category: BudgetCategory
        var amount: Double
    }

    struct Result: Equatable {
        var livingArea: Double
        var sealedArea: Double
        var byCategory: [BudgetCategory: Double]
        var total: Double
        /// Enthält die Summe Pauschalen (Nebenkosten oder Außenanlagen), weil dazu noch nichts geplant ist?
        var usesAllowances = false

        /// Spanne einer frühen Schätzung: 10 % darunter bis 15 % darüber, auf 10.000 € gerundet.
        var low: Double { (total * 0.9 / 10_000).rounded(.down) * 10_000 }
        var high: Double { (total * 1.15 / 10_000).rounded(.up) * 10_000 }

        var rangeText: String {
            let f = NumberFormatter()
            f.locale = Locale(identifier: "de_DE")
            f.numberStyle = .decimal
            f.maximumFractionDigits = 0
            let a = f.string(from: low as NSNumber) ?? "\(Int(low))", b = f.string(from: high as NSNumber) ?? "\(Int(high))"
            return "ca. \(a)–\(b) €"
        }
    }

    /// Pauschalen, solange nichts Genaues geplant ist, und der Zuschlag für Ecken.
    struct Allowances: Equatable {
        /// Baunebenkosten (Planung, Genehmigung, Anschlüsse) als Anteil der Hauskosten.
        var sideCostShare: Double
        /// Außenanlagen als Anteil der Hauskosten.
        var outdoorShare: Double
        /// Zuschlag auf die Hauskosten je Außenecke über vier.
        var perExtraCorner: Double

        static let none = Allowances(sideCostShare: 0, outdoorShare: 0, perExtraCorner: 0)
        static let standard = Allowances(sideCostShare: 0.15, outdoorShare: 0.08, perExtraCorner: 0.01)
    }

    static func calculate(
        rooms: [RoomInput],
        outdoor: [OutdoorInput],
        manualItems: [ManualItem],
        houseCostPerSquareMeter: Double,
        enabledCategories: Set<BudgetCategory>,
        exteriorCorners: Int? = nil,
        allowances: Allowances = .none
    ) -> Result {
        let livingArea = rooms.reduce(0) { $0 + $1.width * $1.depth }
        let sealedArea = outdoor.filter { $0.kind.isSealed }.reduce(0) { $0 + $1.width * $1.depth }

        var byCategory: [BudgetCategory: Double] = [:]
        let extraCorners = Double(max(0, (exteriorCorners ?? 4) - 4))
        let house = livingArea * houseCostPerSquareMeter * (1 + extraCorners * allowances.perExtraCorner)
        byCategory[.house, default: 0] += house
        for area in outdoor {
            let price = area.costPerSquareMeter ?? area.kind.placeholderCostPerSquareMeter
            byCategory[.outdoor, default: 0] += area.width * area.depth * price
        }
        for item in manualItems {
            byCategory[item.category, default: 0] += item.amount
        }

        var usesAllowances = false
        if outdoor.isEmpty, allowances.outdoorShare > 0, enabledCategories.contains(.outdoor) {
            byCategory[.outdoor, default: 0] += house * allowances.outdoorShare
            usesAllowances = true
        }
        if !manualItems.contains(where: { $0.category == .sideCosts }), allowances.sideCostShare > 0, enabledCategories.contains(.sideCosts) {
            byCategory[.sideCosts, default: 0] += house * allowances.sideCostShare
            usesAllowances = true
        }

        byCategory = byCategory.filter { enabledCategories.contains($0.key) }
        let total = byCategory.values.reduce(0, +)
        return Result(livingArea: livingArea, sealedArea: sealedArea, byCategory: byCategory, total: total, usesAllowances: usesAllowances)
    }

    enum BudgetState: Equatable {
        case ok, tight, over
    }

    /// Ampel: über Budget = rot, im Puffer = gelb, sonst grün.
    static func state(total: Double, budget: Double, bufferPercent: Double) -> BudgetState {
        guard budget > 0 else { return .ok }
        if total > budget { return .over }
        if total > budget * (1 - bufferPercent / 100) { return .tight }
        return .ok
    }
}
