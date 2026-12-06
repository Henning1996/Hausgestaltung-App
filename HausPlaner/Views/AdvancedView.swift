import SwiftData
import SwiftUI

/// Seltene Funktionen und Einstellungen; hier dürfen Fachbegriffe stehen.
struct AdvancedView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    var onSwitch: (Project) -> Void = { _ in }

    @Query(sort: \Project.createdAt) private var projects: [Project]
    @AppStorage("showAIUsage") private var showAIUsage = false
    @State private var confirmTemplate = false
    @State private var loadingTemplate = false
    @State private var templateError: String?
    @State private var deleteRequest: Project?

    private var others: [Project] { projects.filter { $0 !== project } }
    private var serverReady: Bool { AIServerConfig.current != nil }
    private var canSolve: Bool {
        serverReady && !(project.programRooms ?? []).isEmpty && PlanMapping.programProblems(for: project).isEmpty
    }

    var body: some View {
        Form {
            Section("Name") {
                TextField("Name des Hauses", text: $project.name)
            }
            Section {
                NavigationLink(value: HomeRoute.quickProposals) {
                    Label("Schnelle Vorschläge ohne KI", systemImage: "square.split.2x2")
                }
                .disabled(!canSolve)
            } header: {
                Text("Weitere Wege zum Grundriss")
            } footer: {
                Text(canSolve
                     ? "Berechnet drei Grundrisse direkt aus eurer Raumliste. Schneller, aber die Ergebnisse ähneln sich stärker. „Mit KI ändern“ und Kopieren/Einfügen findet ihr im Grundriss unter „Mehr“."
                     : "Dafür braucht es Räume und den eingerichteten Server.")
            }
            Section {
                Button {
                    confirmTemplate = true
                } label: {
                    if loadingTemplate {
                        HStack { ProgressView(); Text("Lädt …") }
                    } else {
                        Label("Beispiel-Raumliste vom Server laden", systemImage: "square.and.arrow.down")
                    }
                }
                .disabled(loadingTemplate || !serverReady)
            } footer: {
                if let templateError {
                    Text(templateError).foregroundStyle(.red)
                } else {
                    Text("Ersetzt Räume und Hausgröße durch ein Referenz-Erdgeschoss.")
                }
            }
            if !project.roomProgram.isBlank || !project.decisions.isBlank {
                Section {
                    TextEditor(text: $project.roomProgram).frame(minHeight: 80)
                    TextEditor(text: $project.decisions).frame(minHeight: 80)
                } header: {
                    Text("Notizen für die KI")
                } footer: {
                    Text("Frühere Texte aus „Raumprogramm“ und „Bereits entschieden“. Sie gehen weiter an die KI.")
                }
            }
            Section {
                Toggle("KI-Verbrauch anzeigen", isOn: $showAIUsage)
            } footer: {
                Text("Zeigt bei Vorschlägen, wie viel die KI-Anfrage verbraucht hat.")
            }
            if !others.isEmpty {
                Section {
                    ForEach(others) { other in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(other.name)
                                Text("\(other.currentFloorPlans.count) Grundrisse · angelegt \(other.createdAt.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Öffnen") { onSwitch(other) }
                                .buttonStyle(.bordered)
                        }
                        .swipeActions {
                            Button("Löschen", role: .destructive) { deleteRequest = other }
                        }
                    }
                } header: {
                    Text("Andere Projekte")
                } footer: {
                    Text("Ältere Projekte auf diesem Gerät. Zum Löschen nach links wischen.")
                }
            }
        }
        .navigationTitle("Erweitert")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Ersetzt eure Raumliste und die Hausgröße.", isPresented: $confirmTemplate, titleVisibility: .visible) {
            Button("Beispiel laden", role: .destructive) { loadTemplate() }
            Button("Abbrechen", role: .cancel) {}
        }
        .confirmationDialog("Dieses Projekt mit allen Grundrissen löschen? Das lässt sich nicht rückgängig machen.",
                            isPresented: Binding(get: { deleteRequest != nil }, set: { if !$0 { deleteRequest = nil } }),
                            titleVisibility: .visible) {
            Button("Löschen", role: .destructive) {
                if let deleteRequest { context.delete(deleteRequest) }
                deleteRequest = nil
            }
            Button("Abbrechen", role: .cancel) { deleteRequest = nil }
        }
    }

    private func loadTemplate() {
        guard let config = AIServerConfig.current else {
            templateError = AIServerError.notConfigured.localizedDescription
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
