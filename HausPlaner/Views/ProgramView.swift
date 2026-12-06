import SwiftData
import SwiftUI

/// Raumprogramm: Gebäudehülle, Räume, Beziehungen und Vorlage.
struct ProgramView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project

    @State private var editingRelation: ProgramRelation?
    @State private var confirmTemplate = false
    @State private var templateError: String?
    @State private var loadingTemplate = false
    @State private var openRoom: ProgramRoom?
    @State private var showCandidates = false
    @State private var ideaWishes = ""
    @State private var ideasStart: String?
    @State private var showIdeas = false
    @State private var returnToProject = false
    @State private var askNewRoom = false
    @State private var newRoomName = ""
    @Environment(\.dismiss) private var dismiss

    private var rooms: [ProgramRoom] { project.sortedProgramRooms }
    private var envelopeArea: Double { project.envelopeWidth * project.envelopeDepth }
    private var totalTarget: Double { rooms.reduce(0) { $0 + $1.targetArea } }
    private var requiredTarget: Double { rooms.filter(\.isRequired).reduce(0) { $0 + $1.targetArea } }
    private var overflowsPlot: Bool {
        project.envelopeX < 0 || project.envelopeY < 0
            || project.envelopeX + project.envelopeWidth > project.plotWidth + 0.0001
            || project.envelopeY + project.envelopeDepth > project.plotDepth + 0.0001
    }

    var body: some View {
        List {
            envelopeSection
            roomsSection
            relationsSection
            templateSection
            solveSection
            ideasSection
        }
        .navigationTitle("Raumprogramm")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $openRoom) { ProgramRoomEditor(room: $0) }
        .navigationDestination(isPresented: $showCandidates) {
            CandidatesView(project: project) {
                returnToProject = true
                showCandidates = false
            }
        }
        .navigationDestination(isPresented: $showIdeas) {
            IdeasView(project: project, startWith: ideasStart) {
                returnToProject = true
                showIdeas = false
            }
        }
        .onAppear {
            // Erst wenn die Kandidaten- oder Ideen-Ansicht ganz zurückgenommen ist, weiter zum Projekt.
            if returnToProject {
                returnToProject = false
                dismiss()
            }
        }
        .alert("Raum hinzufügen", isPresented: $askNewRoom) {
            TextField("Name", text: $newRoomName)
            Button("Hinzufügen") { addRoom(named: newRoomName) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Wie heißt der Raum?")
        }
        .sheet(item: $editingRelation) { ProgramRelationEditor(project: project, relation: $0) }
        .confirmationDialog("Ersetzt das aktuelle Raumprogramm.", isPresented: $confirmTemplate, titleVisibility: .visible) {
            Button("Referenz-Erdgeschoss laden", role: .destructive) { loadTemplate() }
            Button("Abbrechen", role: .cancel) {}
        }
    }

    // MARK: Hülle

    private var envelopeSection: some View {
        Section {
            envelopeRow("x (m)", $project.envelopeX)
            envelopeRow("y (m)", $project.envelopeY)
            envelopeRow("Breite (m)", $project.envelopeWidth)
            envelopeRow("Tiefe (m)", $project.envelopeDepth)
            LabeledContent("Fläche", value: "\(PromptBuilder.format(envelopeArea)) m²")
        } header: {
            Text("Gebäudehülle")
        } footer: {
            if overflowsPlot {
                Text("Die Hülle ragt über das Grundstück (\(PromptBuilder.format(project.plotWidth)) × \(PromptBuilder.format(project.plotDepth)) m) hinaus.")
                    .foregroundStyle(.red)
            }
        }
    }

    private func envelopeRow(_ title: String, _ value: Binding<Double>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(title, value: value, format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 90)
            Stepper("", value: value, in: 0...200, step: 0.5)
                .labelsHidden()
        }
    }

    // MARK: Räume

    private var roomsSection: some View {
        Section {
            ForEach(rooms) { room in
                Button { openRoom = room } label: {
                    HStack {
                        Image(systemName: room.type.symbolName)
                            .frame(width: 28)
                            .foregroundStyle(.tint)
                        VStack(alignment: .leading) {
                            Text(room.name).foregroundStyle(.primary)
                            Text("\(PromptBuilder.format(room.targetArea)) m² · \(room.isRequired ? "Pflicht" : "Wunsch")")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if room.storey == 1 {
                            Text("OG")
                                .font(.caption.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.quaternary, in: Capsule())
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
        } header: {
            Text("Räume")
        } footer: {
            let text = "\(PromptBuilder.format(totalTarget)) m² von \(PromptBuilder.format(envelopeArea)) m²"
            if requiredTarget > envelopeArea + 0.0001 {
                Text("\(text) – die Pflichträume allein (\(PromptBuilder.format(requiredTarget)) m²) passen nicht in die Hülle.")
                    .foregroundStyle(.red)
            } else {
                Text(text)
            }
        }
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

    // MARK: Beziehungen

    private var relationsSection: some View {
        Section {
            ForEach(project.programRelations ?? []) { relation in
                Button { editingRelation = relation } label: {
                    HStack {
                        Text("\(roomName(relation.fromID)) ↔ \(roomName(relation.toID)) · \(relation.typeRaw == "open_connection" ? "offen" : "benachbart") · \(relation.isRequired ? "Pflicht" : "Wunsch")")
                            .foregroundStyle(.primary)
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
            Button("Beziehung hinzufügen", systemImage: "plus", action: addRelation)
                .disabled(rooms.count < 2)
        } header: {
            Text("Beziehungen")
        }
    }

    private func roomName(_ id: String) -> String {
        rooms.first { $0.roomID == id }?.name ?? id
    }

    private func addRelation() {
        guard rooms.count >= 2 else { return }
        let relation = ProgramRelation(fromID: rooms[0].roomID, toID: rooms[1].roomID)
        context.insert(relation)
        project.programRelations?.append(relation)
        editingRelation = relation
    }

    // MARK: Vorlage

    private var templateSection: some View {
        Section {
            Button {
                confirmTemplate = true
            } label: {
                if loadingTemplate {
                    HStack { ProgressView(); Text("Lädt …") }
                } else {
                    Label("Referenz-Erdgeschoss laden", systemImage: "square.and.arrow.down")
                }
            }
            .disabled(loadingTemplate)
        } header: {
            Text("Vorlage")
        } footer: {
            if let templateError {
                Text(templateError).foregroundStyle(.red)
            }
        }
    }

    // MARK: Berechnen

    private var problems: [String] { PlanMapping.programProblems(for: project) }

    private var solveSection: some View {
        Section {
            Button { showCandidates = true } label: {
                Label("Grundrisse berechnen", systemImage: "square.split.2x2")
            }
            .disabled(AIServerConfig.current == nil || rooms.isEmpty || !problems.isEmpty)
        } header: {
            Text("Grundrisse berechnen")
        } footer: {
            if AIServerConfig.current == nil {
                Text("Dafür muss der KI-Server eingerichtet sein.")
            } else if rooms.isEmpty {
                Text("Lege zuerst Räume an oder lade die Vorlage.")
            } else if !problems.isEmpty {
                Text(problems.joined(separator: "\n")).foregroundStyle(.red)
            } else {
                Text("Die Engine konstruiert gültige Grundrisse aus dem Raumprogramm und prüft sie.")
            }
        }
    }

    private var ideasSection: some View {
        Section {
            TextField("Was ist euch wichtig? (optional)", text: $ideaWishes, axis: .vertical)
                .lineLimit(1...4)
            Button {
                ideasStart = ideaWishes
                showIdeas = true
            } label: {
                Label("Ideen entwickeln", systemImage: "lightbulb")
            }
            .disabled(AIServerConfig.current == nil || rooms.isEmpty || !problems.isEmpty)
            if !(project.ideas ?? []).isEmpty {
                Button {
                    ideasStart = nil
                    showIdeas = true
                } label: {
                    Label("Ideen ansehen", systemImage: "square.stack")
                }
            }
        } header: {
            Text("Ideen")
        } footer: {
            Text("Die KI entwirft einige Grundidee-Varianten (Hüllenform, Fassadenwünsche); die Engine konstruiert und prüft daraus Grundrisse.")
        }
    }

    private func loadTemplate() {
        guard let config = AIServerConfig.current else {
            templateError = "Der KI-Server ist nicht eingerichtet."
            return
        }
        templateError = nil
        loadingTemplate = true
        Task {
            defer { loadingTemplate = false }
            do {
                let program = try await AIServerClient(config: config).fixture(id: "referenz-eg")
                PlanMapping.importProgram(program, into: project, context: context)
                try? context.save()
            } catch {
                templateError = error.localizedDescription
            }
        }
    }
}
