import Foundation

/// Alles, was die KI über das Projekt wissen muss. Wird aus dem SwiftData-Modell
/// erzeugt, ist selbst aber reines Swift (dadurch testbar und für den späteren
/// Server wiederverwendbar).
struct ProjectContext: Equatable {
    var projectName: String
    var roomProgram: String
    var wishes: String
    var decisions: String
    var plotWidth: Double
    var plotDepth: Double
    var northDegrees: Double
    var budgetTotal: Double
    var currentPlan: FloorPlanExchange?
}

enum PromptBuilder {
    /// Baut die Anfrage, die man in ChatGPT oder Claude einfügt.
    /// `instruction` ist der aktuelle Wunsch, z. B. „Erster Entwurf“ oder
    /// „Küche 2 m breiter, Carport an die Nordseite“.
    static func floorPlanPrompt(context: ProjectContext, instruction: String) -> String {
        var parts: [String] = []

        parts.append("""
        Du hilfst uns, ein Einfamilienhaus samt Außenanlagen zu planen. \
        Antworte mit einer kurzen Erklärung (höchstens 5 Sätze) und danach genau einem ```json-Block im unten beschriebenen Format.
        """)

        parts.append("""
        ## Projekt: \(context.projectName)

        Grundstück: \(format(context.plotWidth)) m breit (x), \(format(context.plotDepth)) m tief (y). \
        Norden liegt \(northDescription(context.northDegrees)).
        Gesamtbudget: \(formatEuro(context.budgetTotal)).
        """)

        if !context.roomProgram.isBlank {
            parts.append("### Raumprogramm\n\(context.roomProgram)")
        }
        if !context.wishes.isBlank {
            parts.append("### Wünsche\n\(context.wishes)")
        }
        if !context.decisions.isBlank {
            parts.append("### Bereits entschieden (bitte beibehalten)\n\(context.decisions)")
        }

        if let plan = context.currentPlan {
            parts.append("""
            ### Aktueller Stand
            Ändere diesen Plan nur so weit, wie die Aufgabe es verlangt:
            ```json
            \(FloorPlanImporter.encode(plan))
            ```
            """)
        }

        parts.append("### Aufgabe\n\(instruction.isBlank ? "Erstelle einen ersten Entwurf." : instruction)")

        parts.append("""
        ### Antwortformat
        Alle Maße in Metern. (0, 0) ist die linke obere Ecke des Grundstücks, x nach rechts, y nach unten. \
        Räume sind Rechtecke; Räume eines Geschosses dürfen sich nicht überlappen und liegen innerhalb des Grundstücks. \
        `floor`: 0 = Erdgeschoss, 1 = Obergeschoss.
        Erlaubte Raumtypen: \(RoomType.allCases.map(\.rawValue).joined(separator: ", ")).
        Erlaubte Außenflächen: \(OutdoorKind.allCases.map(\.rawValue).joined(separator: ", ")).

        ```json
        {
          "rooms": [
            { "name": "Wohnen", "type": "living", "x": 6.0, "y": 8.0, "width": 6.0, "depth": 5.0, "floor": 0 }
          ],
          "outdoor": [
            { "name": "Einfahrt", "kind": "driveway", "x": 0.0, "y": 0.0, "width": 3.0, "depth": 8.0 }
          ],
          "notes": "Kurze Begründung der wichtigsten Entscheidungen"
        }
        ```
        """)

        return parts.joined(separator: "\n\n")
    }

    static func northDescription(_ degrees: Double) -> String {
        let normalized = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        switch normalized {
        case 0..<22.5, 337.5..<360: return "oben (y = 0)"
        case 67.5..<112.5: return "rechts (x = Grundstücksbreite)"
        case 157.5..<202.5: return "unten (y = Grundstückstiefe)"
        case 247.5..<292.5: return "links (x = 0)"
        default: return "\(format(normalized))° im Uhrzeigersinn von oben gedreht"
        }
    }

    static func format(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func formatEuro(_ value: Double) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.numberStyle = .currency
        formatter.currencyCode = "EUR"
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(Int(value)) €"
    }
}

extension String {
    var isBlank: Bool { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}
