import SwiftUI

/// Zahlenfeld mit Titel, für Meter- und Euro-Werte.
struct LabeledNumberField: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 12)
            TextField(title, value: $value, format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 110)
        }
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
