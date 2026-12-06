import SwiftUI

/// Bearbeiten einer Tür, eines Durchgangs oder Fensters.
struct OpeningInspector: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var opening: Opening
    /// Wände des Geschosses, damit die Öffnung beim Verbreitern auf ihrem Wandstück bleibt.
    let walls: [WallSegment]

    /// Wandstück der Öffnung; begrenzt die Breite, damit sie nicht über die Wand hinausragt.
    private var wall: WallSegment? { OpeningEditing.wall(for: opening.spec, in: walls) }

    var body: some View {
        let upper = max(Double(OpeningEditing.minWidth), Double(OpeningEditing.widthLimit(on: wall)))
        NavigationStack {
            Form {
                Picker("Art", selection: Binding(get: { opening.kind }, set: setKind)) {
                    ForEach(OpeningKind.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                Section("Maße") {
                    Stepper(value: Binding(get: { opening.width }, set: setWidth),
                            in: Double(OpeningEditing.minWidth)...upper,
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
        // Breite auf die Wandlänge begrenzen und Mittelpunkt nachführen, damit die Öffnung im Wandstück bleibt.
        let resized = OpeningEditing.resized(opening.spec, to: CGFloat(width), on: wall)
        opening.width = Double(resized.width)
        opening.x = Double(resized.center.x)
        opening.y = Double(resized.center.y)
    }
}
