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
    }

    static func calculate(
        rooms: [RoomInput],
        outdoor: [OutdoorInput],
        manualItems: [ManualItem],
        houseCostPerSquareMeter: Double,
        enabledCategories: Set<BudgetCategory>
    ) -> Result {
        let livingArea = rooms.reduce(0) { $0 + $1.width * $1.depth }
        let sealedArea = outdoor.filter { $0.kind.isSealed }.reduce(0) { $0 + $1.width * $1.depth }

        var byCategory: [BudgetCategory: Double] = [:]
        byCategory[.house, default: 0] += livingArea * houseCostPerSquareMeter
        for area in outdoor {
            let price = area.costPerSquareMeter ?? area.kind.placeholderCostPerSquareMeter
            byCategory[.outdoor, default: 0] += area.width * area.depth * price
        }
        for item in manualItems {
            byCategory[item.category, default: 0] += item.amount
        }

        byCategory = byCategory.filter { enabledCategories.contains($0.key) }
        let total = byCategory.values.reduce(0, +)
        return Result(livingArea: livingArea, sealedArea: sealedArea, byCategory: byCategory, total: total)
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
