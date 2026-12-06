import SwiftUI

/// Bearbeiten einer Tür, eines Durchgangs oder Fensters.
struct OpeningInspector: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var opening: Opening
    /// Wände des Geschosses, damit die Öffnung beim Verbreitern auf ihrem Wandstück bleibt.
    let walls: [WallSegment]

    var body: some View {
        NavigationStack {
            Form {
                Picker("Art", selection: Binding(get: { opening.kind }, set: setKind)) {
                    ForEach(OpeningKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Section("Maße") {
                    Stepper(value: Binding(get: { opening.width }, set: setWidth),
                            in: Double(OpeningEditing.minWidth)...Double(OpeningEditing.maxWidth),
                            step: Double(OpeningEditing.grid)) {
                        LabeledContent("Breite", value: "\(opening.width.formatted(.number.precision(.fractionLength(2)))) m")
                    }
                }
                if hasLeaf {
                    Section("Türblatt") {
                        Button("Aufschlag umkehren", systemImage: "arrow.up.arrow.down") {
                            opening.swingSign *= -1
                        }
                        Button("Band wechseln", systemImage: "arrow.left.arrow.right") {
                            opening.hingeAtStart.toggle()
                        }
                    }
                }
                Section {
                    Button("Löschen", role: .destructive) {
                        context.delete(opening)
                        dismiss()
                    }
                }
            }
            .navigationTitle(opening.kind.label)
            .toolbar { Button("Fertig") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }

    private var hasLeaf: Bool {
        opening.kind == .door || opening.kind == .entrance
    }

    private func setKind(_ kind: OpeningKind) {
        opening.kind = kind
        // Türen brauchen eine Aufschlagrichtung, Fenster und Durchgänge nicht.
        if kind == .door || kind == .entrance {
            if opening.swingSign == 0 { opening.swingSign = 1 }
        } else {
            opening.swingSign = 0
        }
    }

    private func setWidth(_ width: Double) {
        let clamped = min(max(width, Double(OpeningEditing.minWidth)), Double(OpeningEditing.maxWidth))
        let wall = OpeningEditing.wall(for: opening.spec, in: walls)
        opening.width = Double(OpeningEditing.snap(CGFloat(clamped)))
        // Mittelpunkt nachführen, damit die Öffnung im Wandstück bleibt.
        let moved = OpeningEditing.moved(opening.spec, by: 0, on: wall)
        opening.x = Double(moved.center.x)
        opening.y = Double(moved.center.y)
    }
}
