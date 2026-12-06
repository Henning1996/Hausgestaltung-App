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
        case .other: "square.dashed"
        }
    }
}

/// Bearbeitet einen Raum des Raumprogramms.
struct ProgramRoomEditor: View {
    @Bindable var room: ProgramRoom

    var body: some View {
        Form {
            Section("Raum") {
                TextField("Name", text: $room.name)
                Picker("Typ", selection: $room.type) {
                    ForEach(RoomType.allCases) { type in
                        Label(type.label, systemImage: type.symbolName).tag(type)
                    }
                }
                Toggle("Pflichtraum", isOn: $room.isRequired)
            }
            Section("Maße") {
                numberRow("Zielfläche (m²)", value: $room.targetArea)
                numberRow("Toleranz (%)", value: $room.tolerancePercent)
                numberRow("Mindestbreite (m)", value: $room.minWidth)
            }
            Section {
                Picker("Geschoss", selection: $room.storey) {
                    Text("EG").tag(0)
                    Text("OG").tag(1)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Obergeschoss wird noch nicht geplant.")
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

/// Bearbeitet eine Beziehung zwischen zwei Räumen.
struct ProgramRelationEditor: View {
    @Environment(\.dismiss) private var dismiss
    let project: Project
    @Bindable var relation: ProgramRelation

    var body: some View {
        NavigationStack {
            Form {
                Picker("Raum A", selection: $relation.fromID) { roomOptions }
                Picker("Raum B", selection: $relation.toID) { roomOptions }
                Picker("Art", selection: $relation.typeRaw) {
                    Text("benachbart").tag("adjacent")
                    Text("offen verbunden").tag("open_connection")
                }
                Toggle("Pflicht", isOn: $relation.isRequired)
                if relation.fromID == relation.toID {
                    Text("Bitte zwei verschiedene Räume wählen.")
                        .foregroundStyle(.red)
                }
            }
            .navigationTitle("Beziehung")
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
