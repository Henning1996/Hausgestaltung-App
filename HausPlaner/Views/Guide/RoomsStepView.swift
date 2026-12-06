import SwiftData
import SwiftUI

/// Schritt 5: Raumliste (mit fertigem Vorschlag), Nachbarschaften und Wünsche.
struct RoomsStepView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project

    @State private var openRoom: ProgramRoom?
    @State private var editingRelation: ProgramRelation?
    @State private var askNewRoom = false
    @State private var newRoomName = ""
    @State private var confirmReplace = false

    private var rooms: [ProgramRoom] { project.sortedProgramRooms }
    private var houseArea: Double { project.envelopeWidth * project.envelopeDepth }
    private var tooBig: Bool { project.groundFloorRoomArea > houseArea + 0.0001 }

    var body: some View {
        Form {
            StepHeader(question: "Welche Räume braucht ihr?",
                       explanation: "Startet mit einem fertigen Vorschlag und passt ihn an. Größen sind Wunschgrößen, die Vorschläge dürfen leicht abweichen.")
            roomsSection
            relationsSection
            Section {
                TextEditor(text: $project.wishes)
                    .frame(minHeight: 100)
                    .accessibilityLabel("Was ist euch sonst wichtig?")
            } header: {
                Text("Was ist euch sonst wichtig?")
            } footer: {
                Text("Zum Beispiel: Terrasse nach Süden, Schlafzimmer ruhig, Küche mit Blick zur Straße.")
            }
        }
        .navigationDestination(item: $openRoom) { ProgramRoomEditor(room: $0) }
        .sheet(item: $editingRelation) { ProgramRelationEditor(project: project, relation: $0) }
        .alert("Raum hinzufügen", isPresented: $askNewRoom) {
            TextField("Name", text: $newRoomName)
            Button("Hinzufügen") { addRoom(named: newRoomName) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Wie heißt der Raum?")
        }
    }

    private var roomsSection: some View {
        Section {
            if rooms.isEmpty {
                Button {
                    loadStarter()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "wand.and.stars").accessibilityHidden(true)
                        Text("Vorschlag übernehmen")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .listRowBackground(Color.clear)
            }
            ForEach(rooms) { room in
                Button { openRoom = room } label: {
                    HStack {
                        Image(systemName: room.type.symbolName)
                            .frame(width: 28)
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading) {
                            Text(room.name).foregroundStyle(Color.primary)
                            Text("\(PromptBuilder.format(room.targetArea)) m² · \(room.isRequired ? "Muss rein" : "Wäre schön")")
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        if room.storey == 1 {
                            Text("OG")
                                .font(.caption.bold())
                                .foregroundStyle(Color.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())
                                .accessibilityLabel("Obergeschoss")
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .onDelete { offsets in
                let current = rooms
                for index in offsets { project.deleteProgramRoom(current[index], context: context) }
            }
            Button("Raum hinzufügen", systemImage: "plus") {
                newRoomName = ""
                askNewRoom = true
            }
            if !rooms.isEmpty {
                Button("Vorschlag neu laden", systemImage: "arrow.counterclockwise") { confirmReplace = true }
                    .confirmationDialog("Das ersetzt eure Raumliste.", isPresented: $confirmReplace, titleVisibility: .visible) {
                        Button("Vorschlag neu laden", role: .destructive) { loadStarter() }
                        Button("Abbrechen", role: .cancel) {}
                    }
            }
        } header: {
            Text("Räume")
        } footer: {
            if rooms.isEmpty {
                Text("Der Vorschlag passt zu \(PromptBuilder.format(project.targetLivingArea)) m² Wohnfläche.")
            } else if tooBig {
                Text("Räume im Erdgeschoss zusammen \(PromptBuilder.format(project.groundFloorRoomArea)) von \(PromptBuilder.format(houseArea)) m². Das passt nicht ins Haus – Räume verkleinern oder das Haus vergrößern.")
                    .foregroundStyle(.red)
            } else {
                Text("Räume im Erdgeschoss zusammen \(PromptBuilder.format(project.groundFloorRoomArea)) von \(PromptBuilder.format(houseArea)) m². Tippt auf einen Raum, um ihn zu ändern. Zum Löschen nach links wischen.")
            }
        }
    }

    private var relationsSection: some View {
        Section {
            ForEach(project.programRelations ?? []) { relation in
                Button { editingRelation = relation } label: {
                    HStack {
                        Text("\(roomName(relation.fromID)) ↔ \(roomName(relation.toID)) · \(relation.typeRaw == "open_connection" ? "offen ineinander" : "nebeneinander") · \(relation.isRequired ? "Muss" : "Wäre schön")")
                            .foregroundStyle(Color.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .onDelete { offsets in
                let current = project.programRelations ?? []
                for index in offsets {
                    let relation = current[index]
                    project.programRelations?.removeAll { $0 === relation }
                    context.delete(relation)
                }
            }
            Button("Hinzufügen", systemImage: "plus", action: addRelation)
                .disabled(rooms.count < 2)
        } header: {
            Text("Was soll nebeneinander liegen?")
        } footer: {
            Text("Freiwillig. Zum Beispiel: Küche und Essen offen ineinander.")
        }
    }

    private func roomName(_ id: String) -> String {
        rooms.first { $0.roomID == id }?.name ?? id
    }

    private func addRoom(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let id = PlanMapping.makeRoomID(name: name, existing: Set(rooms.map(\.roomID)))
        let room = ProgramRoom(roomID: id, name: name, type: .other)
        room.sortIndex = (rooms.map(\.sortIndex).max() ?? -1) + 1
        context.insert(room)
        project.programRooms?.append(room)
        openRoom = room
    }

    private func addRelation() {
        guard rooms.count >= 2 else { return }
        let relation = ProgramRelation(fromID: rooms[0].roomID, toID: rooms[1].roomID)
        context.insert(relation)
        project.programRelations?.append(relation)
        editingRelation = relation
    }

    /// Ersetzt Räume und Nachbarschaften durch die lokale Start-Raumliste.
    private func loadStarter() {
        for room in project.programRooms ?? [] { context.delete(room) }
        for relation in project.programRelations ?? [] { context.delete(relation) }
        project.programRooms = []
        project.programRelations = []
        var ids = Set<String>()
        for (index, starter) in SiteRules.starterRooms(livingArea: project.targetLivingArea, storeys: project.storeyCount).enumerated() {
            let id = PlanMapping.makeRoomID(name: starter.name, existing: ids)
            ids.insert(id)
            let room = ProgramRoom(roomID: id, name: starter.name, type: starter.type, targetArea: starter.area)
            room.storey = starter.storey
            room.minWidth = starter.minWidth
            room.sortIndex = index
            context.insert(room)
            project.programRooms?.append(room)
        }
        try? context.save()
    }
}
