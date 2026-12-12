import SwiftUI

/// Zahlenfeld mit Titel, für Meter- und Euro-Werte.
///
/// Die ganze Zeile ist antippbar. Beim Antippen wird der alte Wert markiert, sodass die neue Zahl ihn
/// ersetzt statt sich davor zu setzen. Über dem Ziffernblock schließt „Fertig“ die Eingabe.
/// Mit `range` bleibt der Wert in sinnvollen Grenzen; ein Hinweis nennt sie, wenn die Eingabe darüber hinausgeht.
struct LabeledNumberField: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double>? = nil

    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var outOfRange = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer(minLength: 12)
                TextField(title, text: $text, selection: $selection)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 130)
                    .focused($focused)
            }
            if outOfRange, let range {
                Text("Möglich sind \(NumberEntry.display(range.lowerBound)) bis \(NumberEntry.display(range.upperBound)).")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onAppear { text = NumberEntry.display(value) }
        .onChange(of: value) { _, new in
            if !focused { text = NumberEntry.display(new) }
        }
        .onChange(of: text) { _, new in
            guard focused, let parsed = NumberEntry.parse(new) else { return }
            let limited = NumberEntry.limit(parsed, to: range)
            outOfRange = limited != parsed
            if limited != value { value = limited }
        }
        .onChange(of: focused) { _, isFocused in
            if isFocused {
                text = NumberEntry.editing(value)
                // Nach dem Tippen setzt das System den Cursor; erst danach alles markieren.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    guard focused else { return }
                    selection = TextSelection(range: text.startIndex..<text.endIndex)
                }
            } else {
                outOfRange = false
                text = NumberEntry.display(value)
            }
        }
        .toolbar {
            // Jedes Feld bringt den Knopf mit; gezeigt wird nur der des aktiven Felds.
            ToolbarItemGroup(placement: .keyboard) {
                if focused {
                    Spacer()
                    Button("Fertig") { focused = false }.bold()
                }
            }
        }
    }
}

/// Zahlen lesen und schreiben wie in Deutschland üblich: Komma als Dezimalzeichen, Punkt als Tausenderpunkt.
enum NumberEntry {
    private static let locale = Locale(identifier: "de_DE")

    /// Anzeige außerhalb der Eingabe, mit Tausenderpunkt: 500.000 · 2,5
    static func display(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        return value.formatted(.number.precision(.fractionLength(0...2)).locale(locale))
    }

    /// Text während der Eingabe, ohne Tausenderpunkt: 500000 · 2,5
    static func editing(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        return value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(locale))
    }

    /// Liest „2,5“, „2.5“ und „500.000“; `nil`, solange der Text keine Zahl ist.
    static func parse(_ text: String) -> Double? {
        var cleaned = text.trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.contains(",") {
            cleaned = cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        } else if cleaned.filter({ $0 == "." }).count > 1 || isThousandsGrouped(cleaned) {
            cleaned = cleaned.replacingOccurrences(of: ".", with: "")
        }
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return value
    }

    /// „500.000“ ist eine halbe Million, „2.5“ zweieinhalb.
    private static func isThousandsGrouped(_ text: String) -> Bool {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 2 && parts[1].count == 3 && !parts[0].isEmpty
    }

    static func limit(_ value: Double, to range: ClosedRange<Double>?) -> Double {
        guard let range else { return value }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Große Frage mit einem erklärenden Satz, oben in jedem Schritt des Ablaufs.
struct StepHeader: View {
    let question: String
    let explanation: String

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(question).font(.title2.bold())
                Text(explanation).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }
}

/// Ergebnis der Regelprüfung: Häkchen oder Warnung mit Text; nicht prüfbare Regeln erscheinen nicht.
struct RuleFindingsList: View {
    let findings: [RuleFinding]
    /// Text, wenn alle gezeigten Regeln eingehalten sind.
    var okText = "Passt zu euren Bauregeln."

    var body: some View {
        let violations = findings.compactMap { finding -> String? in
            if case .violated(let text) = finding.state { return text }
            return nil
        }
        if !violations.isEmpty {
            ForEach(violations, id: \.self) { text in
                Label(text, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .font(.subheadline)
            }
        } else if findings.contains(where: { $0.state == .ok }) && !findings.contains(where: { $0.state == .unknown }) {
            Label(okText, systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.subheadline)
        }
    }
}
