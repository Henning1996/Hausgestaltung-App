import CoreGraphics
import Foundation

/// Seite des Grundstücks in der Zeichnung (Ursprung oben links, y nach unten).
enum PlotSide: String, CaseIterable, Identifiable {
    case top, right, bottom, left

    var id: String { rawValue }

    /// Winkel der Seite im Uhrzeigersinn von „oben“.
    private var angle: Double {
        switch self {
        case .top: 0
        case .right: 90
        case .bottom: 180
        case .left: 270
        }
    }

    /// Lage in der Zeichnung, z. B. „unten“.
    var drawingLabel: String {
        switch self {
        case .top: "oben"
        case .right: "rechts"
        case .bottom: "unten"
        case .left: "links"
        }
    }

    var isHorizontal: Bool { self == .top || self == .bottom }

    /// Himmelsrichtung der Seite, z. B. „im Süden“.
    func label(northDegrees: Double) -> String {
        let north = northDegrees.isFinite ? northDegrees : 0
        let bearing = ((angle - north).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let names = ["im Norden", "im Nordosten", "im Osten", "im Südosten", "im Süden", "im Südwesten", "im Westen", "im Nordwesten"]
        return names[Int((bearing / 45).rounded()) % 8]
    }
}

/// Bauregeln des Grundstücks (aus dem Bebauungsplan).
struct SiteRuleSet: Equatable {
    var boundaryDistance = 3.0
    var maxBuiltShare = 0.4
    var maxSealedShare = 0.6
    var maxStoreys = 2
    var maxDrivewayWidth = 5.0
    var flatRoofRequired = false
}

/// Alles, was die Regelprüfung über Grundstück und Haus wissen muss (Meter).
struct SiteInput: Equatable {
    var plotWidth: Double
    var plotDepth: Double
    var house: CGRect
    var storeyCount: Int
    var streetSide: PlotSide
    var drivewayOffset: Double
    var drivewayWidth: Double
    var sealedOutdoorArea: Double
    var rules: SiteRuleSet
    var rulesConfirmed: Bool
    var northDegrees: Double = 0
    /// Länge der Einfahrt von der Straße ins Grundstück hinein.
    var drivewayLength: Double = SiteRules.defaultDrivewayLength

    var plotArea: Double { plotWidth > 0 && plotDepth > 0 ? plotWidth * plotDepth : 0 }
    var houseArea: Double { house.width > 0 && house.height > 0 ? Double(house.width * house.height) : 0 }
}

enum RuleID: CaseIterable {
    case insidePlot, boundaryDistance, builtShare, sealedShare, storeys, drivewayWidth
}

enum RuleState: Equatable {
    case ok
    case violated(String)
    /// Regel nicht eingegeben oder nicht prüfbar – nie als „in Ordnung“ zeigen.
    case unknown
}

struct RuleFinding: Equatable {
    var id: RuleID
    var state: RuleState
}

enum GuideStep: Int, CaseIterable, Identifiable {
    case plot, rules, placement, size, rooms, sketch, budget

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .plot: "Grundstück"
        case .rules: "Bauregeln"
        case .placement: "Haus & Einfahrt"
        case .size: "Größe"
        case .rooms: "Räume & Wünsche"
        case .sketch: "Skizze"
        case .budget: "Budget"
        }
    }
}

/// Stand eines Schritts; der Text ist die Zeile auf „Mein Haus“.
enum StepStatus: Equatable {
    case done(String)
    case open(String)
    case problem(String)

    var text: String {
        switch self {
        case .done(let text), .open(let text), .problem(let text): text
        }
    }
}

struct StarterRoom: Equatable {
    var name: String
    var type: RoomType
    var area: Double
    var storey: Int
    /// Mindestbreite in Metern; kleine Räume bekommen weniger, damit sie baubar bleiben.
    var minWidth: Double = 2
}

/// Reine Rechenlogik zu Grundstück, Bauregeln und Hausgröße.
enum SiteRules {
    /// Zuschlag von Wohnfläche auf Grundfläche (Wände, Flure).
    static let footprintFactor = 1.2
    static let grid = 0.5
    static let minHouseSide = 4.0
    private static let epsilon = 0.0001

    private static func snap(_ value: Double) -> Double { (value / grid).rounded() * grid }
    private static func f(_ value: Double) -> String { PromptBuilder.format(value) }

    /// Bereich, in dem das Haus stehen darf; `.null`, wenn nichts übrig bleibt.
    static func buildableRect(plotWidth: Double, plotDepth: Double, boundaryDistance: Double) -> CGRect {
        let d = max(0, boundaryDistance)
        let width = plotWidth - 2 * d, depth = plotDepth - 2 * d
        guard width.isFinite, depth.isFinite, width > 0, depth > 0 else { return .null }
        return CGRect(x: d, y: d, width: width, height: depth)
    }

    /// Schiebt das Haus ins Grundstück (Raster 0,5 m); ist es größer, liegt es am Ursprung.
    static func clampHouse(_ house: CGRect, plotWidth: Double, plotDepth: Double) -> CGRect {
        func clamp(_ value: CGFloat, size: CGFloat, limit: Double) -> CGFloat {
            guard value.isFinite else { return 0 }
            return CGFloat(min(max(snap(Double(value)), 0), max(0, limit - Double(size))))
        }
        return CGRect(x: clamp(house.origin.x, size: house.width, limit: plotWidth),
                      y: clamp(house.origin.y, size: house.height, limit: plotDepth),
                      width: house.width, height: house.height)
    }

    /// Vorgeschlagene Grundfläche aus Wohnfläche und Geschosszahl.
    static func footprint(livingArea: Double, storeys: Int) -> Double {
        guard livingArea.isFinite, livingArea > 0 else { return 0 }
        return livingArea / Double(max(1, storeys)) * footprintFactor
    }

    /// Breite und Tiefe aus Fläche und Regler (0 = eher tief, 1 = eher breit), auf 0,5 m gerundet.
    static func houseSize(area: Double, proportion: Double) -> CGSize {
        guard area.isFinite, area > 0 else { return CGSize(width: minHouseSide, height: minHouseSide) }
        let p = proportion.isFinite ? min(max(proportion, 0), 1) : 0.5
        let ratio = pow(2, 2 * p - 1)
        let width = max(minHouseSide, snap((area * ratio).squareRoot()))
        let depth = max(minHouseSide, snap(area / width))
        return CGSize(width: width, height: depth)
    }

    /// Bereich, in dem die Mitte der Einfahrt entlang der Straßenkante liegen kann.
    static func drivewayRange(side: PlotSide, plotWidth: Double, plotDepth: Double) -> ClosedRange<Double> {
        0...max(0, side.isHorizontal ? plotWidth : plotDepth)
    }

    static let defaultDrivewayLength = 5.0
    static let minDrivewayLength = 3.0

    /// Länge der Einfahrt: aufs Raster gerundet, mindestens 3 m, höchstens bis zur gegenüberliegenden Grenze.
    static func clampDrivewayLength(_ length: Double, side: PlotSide, plotWidth: Double, plotDepth: Double) -> Double {
        let available = max(0, side.isHorizontal ? plotDepth : plotWidth)
        let wanted = length.isFinite ? snap(length) : defaultDrivewayLength
        return min(max(wanted, minDrivewayLength), available)
    }

    /// Fläche der Einfahrt im Grundstück: von der Straßenkante `length` Meter hinein.
    static func drivewayRect(side: PlotSide, offset: Double, width: Double, length: Double, plot: CGSize) -> CGRect {
        let depth = min(max(0, length), Double(side.isHorizontal ? plot.height : plot.width))
        let w = max(0, width)
        switch side {
        case .top: return CGRect(x: offset - w / 2, y: 0, width: w, height: depth)
        case .bottom: return CGRect(x: offset - w / 2, y: Double(plot.height) - depth, width: w, height: depth)
        case .left: return CGRect(x: 0, y: offset - w / 2, width: depth, height: w)
        case .right: return CGRect(x: Double(plot.width) - depth, y: offset - w / 2, width: depth, height: w)
        }
    }

    /// Prüft alle Regeln; liefert immer jede `RuleID` in fester Reihenfolge.
    static func check(_ input: SiteInput) -> [RuleFinding] {
        RuleID.allCases.map { RuleFinding(id: $0, state: state(of: $0, input)) }
    }

    private static func state(of id: RuleID, _ input: SiteInput) -> RuleState {
        let plotArea = input.plotArea
        let house = input.house
        if id == .insidePlot {
            guard plotArea > 0 else { return .violated("Das Grundstück hat noch keine Größe.") }
            let inside = house.minX >= -epsilon && house.minY >= -epsilon
                && Double(house.maxX) <= input.plotWidth + epsilon && Double(house.maxY) <= input.plotDepth + epsilon
            return inside ? .ok : .violated("Das Haus passt so nicht aufs Grundstück.")
        }
        guard plotArea > 0, input.rulesConfirmed else { return .unknown }
        let rules = input.rules
        switch id {
        case .insidePlot:
            return .ok
        case .boundaryDistance:
            let distance = min(Double(house.minX), Double(house.minY),
                               input.plotWidth - Double(house.maxX), input.plotDepth - Double(house.maxY))
            if distance < rules.boundaryDistance - epsilon {
                return .violated("Das Haus steht \(f(max(0, distance))) m von der Grenze, erlaubt sind mindestens \(f(rules.boundaryDistance)) m.")
            }
            return .ok
        case .builtShare:
            let allowed = plotArea * rules.maxBuiltShare
            if input.houseArea > allowed + epsilon {
                return .violated("Das Haus bedeckt \(f(input.houseArea)) m², erlaubt sind höchstens \(f(allowed)) m².")
            }
            return .ok
        case .sealedShare:
            let allowed = plotArea * rules.maxSealedShare
            let sealed = input.houseArea + max(0, input.sealedOutdoorArea)
            if sealed > allowed + epsilon {
                return .violated("Haus, Terrasse und Einfahrt bedecken zusammen \(f(sealed)) m², erlaubt sind höchstens \(f(allowed)) m².")
            }
            return .ok
        case .storeys:
            if input.storeyCount > rules.maxStoreys {
                return .violated("Geplant sind \(input.storeyCount) Geschosse, erlaubt sind höchstens \(rules.maxStoreys).")
            }
            return .ok
        case .drivewayWidth:
            if input.drivewayWidth > rules.maxDrivewayWidth + epsilon {
                return .violated("Die Einfahrt ist \(f(input.drivewayWidth)) m breit, erlaubt sind höchstens \(f(rules.maxDrivewayWidth)) m.")
            }
            return .ok
        }
    }

    private static func firstViolation(_ ids: [RuleID], _ input: SiteInput) -> String? {
        for finding in check(input) where ids.contains(finding.id) {
            if case .violated(let text) = finding.state { return text }
        }
        return nil
    }

    /// Stand eines Schritts für die Liste „Eure Angaben“.
    static func status(of step: GuideStep, input: SiteInput, roomCount: Int, groundFloorRoomArea: Double, budget: Double,
                       sketchPlaced: Int = 0, sketchPlaceable: Int = 0) -> StepStatus {
        switch step {
        case .plot:
            guard input.plotArea > 0 else { return .open("Größe fehlt noch") }
            return .done("\(f(input.plotWidth)) × \(f(input.plotDepth)) m, Straße \(input.streetSide.label(northDegrees: input.northDegrees))")
        case .rules:
            guard input.rulesConfirmed else { return .open("Noch nicht angesehen") }
            return .done("\(f(input.rules.boundaryDistance)) m Abstand, \(f(input.rules.maxBuiltShare * 100)) % bebaubar")
        case .placement:
            if let text = firstViolation([.insidePlot, .boundaryDistance, .drivewayWidth], input) { return .problem(text) }
            return .done("Haus und Einfahrt gesetzt")
        case .size:
            if let text = firstViolation([.builtShare, .sealedShare, .storeys], input) { return .problem(text) }
            guard input.houseArea > 0 else { return .open("Größe fehlt noch") }
            return .done("\(f(Double(input.house.width))) × \(f(Double(input.house.height))) m, \(input.storeyCount == 1 ? "1 Geschoss" : "\(input.storeyCount) Geschosse")")
        case .rooms:
            guard roomCount > 0 else { return .open("Noch keine Räume") }
            if input.houseArea > 0, groundFloorRoomArea > input.houseArea + epsilon {
                return .problem("Die Räume im Erdgeschoss (\(f(groundFloorRoomArea)) m²) passen nicht ins Haus (\(f(input.houseArea)) m²).")
            }
            return .done(roomCount == 1 ? "1 Raum" : "\(roomCount) Räume")
        case .sketch:
            guard sketchPlaced > 0 else { return .open("Freiwillig – zeigt der App, wo welcher Raum liegen soll") }
            return .done("\(sketchPlaced) von \(sketchPlaceable) \(sketchPlaceable == 1 ? "Raum" : "Räumen") gelegt")
        case .budget:
            guard budget.isFinite, budget > 0 else { return .open("Noch kein Budget") }
            return .done(PromptBuilder.formatEuro(budget))
        }
    }

    /// Fertige Raumliste passend zur Wohnfläche (lokal, ohne Server).
    static func starterRooms(livingArea: Double, storeys: Int) -> [StarterRoom] {
        let two = storeys >= 2
        let upper = two ? 1 : 0
        // (Name, Art, Gewicht, Geschoss)
        var rooms: [(String, RoomType, Double, Int)]
        if livingArea <= 110 {
            rooms = [("Wohnen/Essen", .living, 30, 0), ("Küche", .kitchen, 10, 0), ("Flur", .hallway, 8, 0),
                     ("Hauswirtschaft", .utility, 6, 0),
                     ("Schlafen", .bedroom, 14, upper), ("Kind", .child, 11, upper), ("Bad", .bath, 7, upper)]
        } else if livingArea <= 160 {
            rooms = [("Wohnen", .living, 28, 0), ("Essen", .dining, 14, 0), ("Küche", .kitchen, 12, 0),
                     ("Diele", .hallway, 10, 0), ("WC", .wc, 3, 0), ("Hauswirtschaft", .utility, 8, 0),
                     ("Arbeiten", .office, 10, 0),
                     ("Schlafen", .bedroom, 16, upper), ("Kind 1", .child, 13, upper), ("Kind 2", .child, 13, upper),
                     ("Bad", .bath, 9, upper)]
        } else {
            rooms = [("Wohnen", .living, 28, 0), ("Essen", .dining, 16, 0), ("Küche", .kitchen, 14, 0),
                     ("Diele", .hallway, 12, 0), ("WC", .wc, 3, 0), ("Hauswirtschaft", .utility, 9, 0),
                     ("Arbeiten", .office, 11, 0), ("Gästezimmer", .bedroom, 12, 0), ("Abstellraum", .storage, 5, 0),
                     ("Schlafen", .bedroom, 18, upper), ("Kind 1", .child, 14, upper), ("Kind 2", .child, 14, upper),
                     ("Bad", .bath, 10, upper), ("Duschbad", .bath, 6, upper)]
        }
        let weightSum = rooms.reduce(0) { $0 + $1.2 }
        let target = max(0, livingArea.isFinite ? livingArea : 0) * 0.92
        return rooms.map { name, type, weight, storey in
            // Abrunden, damit die Summe sicher unter der Wohnfläche bleibt.
            let area = max(1, (target * weight / weightSum / grid).rounded(.down) * grid)
            let minWidth = [2.0, 1.5, 1.0].first { roomSizeFits(area: area, tolerancePercent: 10, minWidth: $0) } ?? 1
            return StarterRoom(name: name, type: type, area: area, storey: storey, minWidth: minWidth)
        }
    }

    /// Größtes Seitenverhältnis eines Raums (wie auf dem Server).
    static let maxRoomAspect = 2.5

    /// Gibt es im 0,5-m-Raster ein Rechteck, das Wunschgröße (± Toleranz), Mindestbreite und
    /// Seitenverhältnis zugleich erfüllt? Gleiche Regel wie die Planungs-Engine auf dem Server.
    static func roomSizeFits(area: Double, tolerancePercent: Double, minWidth: Double) -> Bool {
        guard area.isFinite, minWidth.isFinite, tolerancePercent.isFinite, area > 0, minWidth > 0 else { return false }
        let tolerance = area * max(0, tolerancePercent) / 100 + 1e-9
        let start = max(1, Int((minWidth / grid - 1e-9).rounded(.up)))
        guard start <= 200 else { return false }
        for w in start...200 {
            let side = Double(w) * grid
            if side * side > area + tolerance { break }
            for d in w...Int((Double(w) * maxRoomAspect).rounded(.down)) {
                let actual = side * Double(d) * grid
                if actual > area + tolerance { break }
                if abs(actual - area) <= tolerance { return true }
            }
        }
        return false
    }

    /// Sätze für den KI-Kontext: Straße, Einfahrt, Geschosse, Dach.
    static func briefLines(_ input: SiteInput, northDegrees: Double) -> [String] {
        var lines = [
            "Die Straße liegt \(input.streetSide.label(northDegrees: northDegrees)) (\(input.streetSide.drawingLabel) im Plan).",
            "Die Einfahrt ist \(f(input.drivewayWidth)) m breit und \(f(input.drivewayLength)) m lang; sie beginnt an der Straßenseite, Mitte bei \(f(input.drivewayOffset)) m.",
            input.storeyCount >= 2 ? "Das Haus bekommt \(input.storeyCount) Geschosse." : "Das Haus bekommt ein Geschoss.",
        ]
        if input.rulesConfirmed, input.rules.flatRoofRequired { lines.append("Vorgeschrieben ist ein Flachdach.") }
        return lines
    }
}
