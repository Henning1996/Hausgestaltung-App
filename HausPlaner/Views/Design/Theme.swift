import SwiftUI
import UIKit

/// Farben und Bausteine im Stil der Wireframes: schlicht schwarz-weiß, Blau nur für Kosten und Hauptaktion.
enum Theme {
    /// Text und ausgewählte Elemente (#1A1A1A, im Dunkelmodus hell).
    static let ink = dynamic(light: 0x1A1A1A, dark: 0xF2F2F2)
    /// Zweitrangiger Text (#5F5F5F).
    static let muted = dynamic(light: 0x5F5F5F, dark: 0xA3A3A3)
    /// Trennlinien und leere Fortschrittsbalken (#E3E3E3).
    static let line = dynamic(light: 0xE3E3E3, dark: 0x3A3A3A)
    /// Rand von Knöpfen und Zählern (#BDBDBD).
    static let control = dynamic(light: 0xBDBDBD, dark: 0x5A5A5A)
    /// Rand von Eingabefeldern und nicht gewählten Chips (#767676).
    static let field = dynamic(light: 0x767676, dark: 0x8A8A8A)
    /// Akzent: Hauptknopf, Kosten, Hinweise (#1F5FD1).
    static let accent = dynamic(light: 0x1F5FD1, dark: 0x5B8DEF)
    /// Fläche hinter Plänen und Hinweisboxen.
    static let surface = dynamic(light: 0xF7F7F7, dark: 0x1C1C1E)
    /// Seitenhintergrund.
    static let background = Color(uiColor: .systemBackground)
    /// Text auf schwarzer oder blauer Fläche.
    static let onInk = dynamic(light: 0xFFFFFF, dark: 0x111111)

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

// MARK: Knöpfe

/// Hauptaktion: blaue Fläche, 52 pt hoch, über die ganze Breite.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.accent.opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.4),
                        in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
    }
}

/// Zweitrangige Aktion: weiße Fläche mit grauem Rand.
struct OutlineButtonStyle: ButtonStyle {
    var dashed = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(Theme.ink)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(configuration.isPressed ? Theme.surface : Theme.background, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Theme.control, style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 3] : [])))
            .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var primary: PrimaryButtonStyle { PrimaryButtonStyle() }
}

extension ButtonStyle where Self == OutlineButtonStyle {
    static var outline: OutlineButtonStyle { OutlineButtonStyle() }
    static var dashedOutline: OutlineButtonStyle { OutlineButtonStyle(dashed: true) }
}

// MARK: Chips und Umschalter

/// Runder Chip zum An- und Abwählen: gewählt schwarz gefüllt.
struct Chip: View {
    let title: String
    let isOn: Bool
    var height: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Theme.onInk : Theme.ink)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: height)
                .background(isOn ? Theme.ink : Theme.background, in: Capsule())
                .overlay(Capsule().strokeBorder(isOn ? Theme.ink : Theme.field, lineWidth: isOn ? 2 : 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Umschalter mit schwarzem gewähltem Feld (z. B. „2D | 3D | Lage“).
struct SegmentedBar<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var compact = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                let isOn = option.0 == selection
                Button { selection = option.0 } label: {
                    Text(option.1)
                        .font(.system(size: compact ? 13 : 14, weight: .semibold))
                        .foregroundStyle(isOn ? Theme.onInk : Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, compact ? 10 : 8)
                        .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 34 : 40)
                        .background(isOn ? Theme.ink : .clear)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                if index < options.count - 1 && !isOn && options[index + 1].0 != selection {
                    Rectangle().fill(Theme.control).frame(width: 1)
                }
            }
        }
        .fixedSize(horizontal: compact, vertical: true)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.control))
    }
}

/// Zeile mit Zähler: „−  3  +“.
struct CounterRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 15))
                if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.muted) }
            }
            Spacer()
            HStack(spacing: 6) {
                stepButton("minus", enabled: value > range.lowerBound, label: "Weniger \(title)") { value -= 1 }
                Text("\(value)").font(.system(size: 15, weight: .semibold)).monospacedDigit().frame(width: 28)
                stepButton("plus", enabled: value < range.upperBound, label: "Mehr \(title)") { value += 1 }
            }
        }
        .frame(minHeight: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityValue("\(value)")
    }

    private func stepButton(_ symbol: String, enabled: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(enabled ? Theme.ink : Theme.control)
                .frame(width: 44, height: 44)
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.control))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// Zahl im Kreis neben einem Bereich: wie viel darin gewählt ist; leer nur ein Ring.
struct CountBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.onInk)
                .padding(.horizontal, 7)
                .frame(minWidth: 24, minHeight: 24)
                .background(Theme.ink, in: Capsule())
        } else {
            Circle().strokeBorder(Theme.control).frame(width: 24, height: 24)
        }
    }
}

// MARK: Felder

/// Eingabefeld mit grauem Rand, 46 pt hoch.
struct FieldBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack { content }
            .font(.system(size: 16))
            .padding(.horizontal, 12)
            .frame(minHeight: 46)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.field))
    }
}

/// Textfeld „Eigenes … schreiben“: Eingabe mit Return übernehmen.
struct AddTextField: View {
    let placeholder: String
    let onAdd: (String) -> Void
    @State private var text = ""

    var body: some View {
        FieldBox {
            TextField(placeholder, text: $text)
                .submitLabel(.done)
                .onSubmit(add)
            if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                Button("Hinzufügen", action: add)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    private func add() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onAdd(trimmed)
        text = ""
    }
}

/// Feldüberschrift über einem Eingabefeld.
struct FieldLabel: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 13, weight: .semibold)) }
}

// MARK: Hinweise und Kosten

/// Graue Hinweisbox mit fettem Anfang („Warum zuerst? …“).
struct HintBox: View {
    var lead: String? = nil
    let text: String

    var body: some View {
        (lead.map { Text($0 + " ").bold() } ?? Text("")) + Text(text)
    }
}

extension HintBox {
    func boxed() -> some View {
        self.font(.system(size: 13))
            .foregroundStyle(Theme.ink)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line))
    }
}

/// Kostenleiste unten: „Geschätzte Kosten · ca. 524.000 €“, rechts ein blauer Hinweis.
struct CostSummaryBar: View {
    let total: Double
    var note: String? = nil
    var noteAction: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Geschätzte Kosten").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Text(CostSummaryBar.format(total)).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.ink).monospacedDigit()
            }
            Spacer(minLength: 8)
            if let note {
                if let noteAction {
                    Button(note, action: noteAction).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                } else {
                    Text(note).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.accent)
                        .multilineTextAlignment(.trailing)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent))
        .accessibilityElement(children: .combine)
    }

    /// „ca. 524.000 €“ – auf tausend Euro gerundet.
    static func format(_ value: Double) -> String {
        let rounded = (value / 1000).rounded() * 1000
        return "ca. " + rounded.formatted(.number.locale(Locale(identifier: "de_DE")).precision(.fractionLength(0))) + " €"
    }
}

// MARK: Ablauf

/// Kopf eines Schritts: Zurück, Fortschrittsbalken, „Schritt 2 von 4“.
struct StepProgressHeader: View {
    let step: Int
    let total: Int
    var onBack: (() -> Void)?
    var trailing: String? = nil
    var onTrailing: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, -12)
                .accessibilityLabel("Zurück")
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.line)
                    Capsule().fill(Theme.ink).frame(width: geo.size.width * CGFloat(step) / CGFloat(max(1, total)))
                }
            }
            .frame(height: 4)
            Text("Schritt \(step) von \(total)").font(.system(size: 12)).foregroundStyle(Theme.muted).fixedSize()
            if let trailing, let onTrailing {
                Button(trailing, action: onTrailing).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.accent)
            }
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .contain)
    }
}

/// Große Überschrift mit grauer Unterzeile.
struct ScreenTitle: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 26, weight: .bold)).accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle).font(.system(size: 14)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Zeilenumbruch für Chips.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}
