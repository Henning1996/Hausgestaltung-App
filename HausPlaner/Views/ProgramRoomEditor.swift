import SwiftData
import SwiftUI

extension RoomType {
    /// SF-Symbol für die Raumliste.
    var symbolName: String {
        switch self {
        case .living: "sofa"
        case .kitchen: "fork.knife"
        case .dining: "table.furniture"
        case .bedroom: "bed.double"
        case .child: "teddybear"
        case .bath: "bathtub"
        case .wc: "toilet"
        case .office: "desktopcomputer"
        case .utility: "washer"
        case .storage: "shippingbox"
        case .hallway: "figure.walk"
        case .technical: "wrench.and.screwdriver"
        case .stairs: "stairs"
        case .garage: "car"
        case .other: "square.dashed"
        }
    }
}

/// Bearbeitet einen Raum des Raumprogramms.
struct ProgramRoomEditor: View {
    @Bindable var room: ProgramRoom

    var body: some View {
        Form {
            Section {
                TextField("Name", text: $room.name)
                Picker("Art", selection: $room.type) {
                    ForEach(RoomType.allCases.filter { $0 != .garage || room.type == .garage }) { type in
                        Label(type.label, systemImage: type.symbolName).tag(type)
                    }
                }
                numberRow("Größe (m²)", value: $room.targetArea)
            } header: {
                Text("Raum")
            }
            Section {
                Toggle("Muss rein", isOn: $room.isRequired)
            } footer: {
                Text("Aus bedeutet: wäre schön, darf bei Platzmangel aber wegfallen.")
            }
            Section {
                Picker("Geschoss", selection: $room.storey) {
                    Text("Erdgeschoss").tag(0)
                    Text("Obergeschoss").tag(1)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Für Räume im Obergeschoss plant die App Treppe und Flur oben selbst mit.")
            }
            Section {
                DisclosureGroup("Erweitert") {
                    numberRow("Erlaubte Abweichung (%)", value: $room.tolerancePercent)
                    numberRow("Mindestbreite (m)", value: $room.minWidth)
                }
            }
        }
        .navigationTitle(room.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func numberRow(_ title: String, value: Binding<Double>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, value: value, format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 100)
        }
    }
}

/// Bearbeitet, welche zwei Räume nebeneinander liegen sollen.
struct ProgramRelationEditor: View {
    @Environment(\.dismiss) private var dismiss
    let project: Project
    @Bindable var relation: ProgramRelation

    var body: some View {
        NavigationStack {
            Form {
                Picker("Erster Raum", selection: $relation.fromID) { roomOptions }
                Picker("Zweiter Raum", selection: $relation.toID) { roomOptions }
                Picker("Art", selection: $relation.typeRaw) {
                    Text("nebeneinander").tag("adjacent")
                    Text("offen ineinander").tag("open_connection")
                }
                Toggle("Muss so sein", isOn: $relation.isRequired)
                if relation.fromID == relation.toID {
                    Text("Bitte zwei verschiedene Räume wählen.")
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("Nebeneinander")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                        .disabled(relation.fromID == relation.toID)
                }
            }
        }
        .interactiveDismissDisabled(relation.fromID == relation.toID)
    }

    @ViewBuilder private var roomOptions: some View {
        ForEach(project.sortedProgramRooms, id: \.roomID) { room in
            Text(room.name).tag(room.roomID)
        }
    }
}
