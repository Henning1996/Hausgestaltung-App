import SwiftUI

struct RoomInspector: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var room: Room

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $room.name)
                Picker("Art", selection: Binding(get: { room.type }, set: { room.type = $0 })) {
                    ForEach(RoomType.allCases) { Text($0.label).tag($0) }
                }
                Picker("Geschoss", selection: $room.floor) {
                    Text("Erdgeschoss").tag(0)
                    Text("Obergeschoss").tag(1)
                }
                Section("Maße") {
                    LabeledNumberField(title: "Breite (m)", value: $room.width)
                    LabeledNumberField(title: "Tiefe (m)", value: $room.depth)
                    LabeledContent("Fläche", value: "\(PromptBuilder.format(room.area)) m²")
                }
                Section {
                    DisclosureGroup("Lage genau eingeben") {
                        LabeledNumberField(title: "Abstand von links (m)", value: $room.x)
                        LabeledNumberField(title: "Abstand von oben (m)", value: $room.y)
                    }
                }
                Section {
                    Button("Raum löschen", role: .destructive) {
                        context.delete(room)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Raum")
            .toolbar { Button("Fertig") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}

struct OutdoorInspector: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var area: OutdoorArea

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $area.name)
                Picker("Art", selection: Binding(get: { area.kind }, set: { area.kind = $0 })) {
                    ForEach(OutdoorKind.allCases) { Text($0.label).tag($0) }
                }
                Section("Maße") {
                    LabeledNumberField(title: "Breite (m)", value: $area.width)
                    LabeledNumberField(title: "Tiefe (m)", value: $area.depth)
                    LabeledContent("Fläche", value: "\(PromptBuilder.format(area.area)) m²")
                }
                Section {
                    DisclosureGroup("Lage genau eingeben") {
                        LabeledNumberField(title: "Abstand von links (m)", value: $area.x)
                        LabeledNumberField(title: "Abstand von oben (m)", value: $area.y)
                    }
                }
                Section {
                    LabeledNumberField(
                        title: "€ pro m²",
                        value: Binding(
                            get: { area.costPerSquareMeter ?? area.kind.placeholderCostPerSquareMeter },
                            set: { area.costPerSquareMeter = $0 }
                        )
                    )
                    if area.costPerSquareMeter != nil {
                        Button("Auf Richtwert zurücksetzen") { area.costPerSquareMeter = nil }
                    }
                } header: {
                    Text("Kosten")
                } footer: {
                    Text(area.costPerSquareMeter == nil
                         ? "Platzhalter-Richtwert. Ersetzt ihn durch eure Recherche oder ein Angebot."
                         : "Eigener Preis.")
                }
                Section {
                    Button("Fläche löschen", role: .destructive) {
                        context.delete(area)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Außenfläche")
            .toolbar { Button("Fertig") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}
