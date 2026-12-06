import SwiftData
import SwiftUI

/// Ideen zum Raumprogramm: entwickeln lassen, blättern, vergleichen, übernehmen.
struct IdeasView: View {
    @Environment(\.modelContext) private var context
    let project: Project
    /// Gesetzt: sofort neue Ideen entwickeln (mit diesem Wunschtext); nil: nur ansehen.
    var startWith: String?
    /// Wird nach dem Übernehmen aufgerufen (Rücksprung zum Projekt).
    var onAdopted: () -> Void = {}

    @State private var model = IdeasModel()
    @State private var page = 0
    @State private var adoptRequest: IdeaRecord?
    @State private var task: Task<Void, Never>?
    @State private var started = false
    @AppStorage("showFurniture") private var showFurniture = true

    private var latest: [IdeaRecord] { IdeaStore.latestBatch(of: project) }
    private var earlier: [[IdeaRecord]] { IdeaStore.earlierBatches(of: project) }

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                VStack(spacing: 14) {
                    ProgressView()
                    Text("KI entwirft Ideen …").foregroundStyle(.secondary)
                    Text("Das kann bis zu einer Minute dauern.").font(.caption).foregroundStyle(.tertiary)
                    Button("Abbrechen") {
                        task?.cancel()
                        model.cancel()
                    }
                    .buttonStyle(.bordered)
                }
            case .failed(let message):
                notice(symbol: "wifi.exclamationmark", title: "Das hat nicht geklappt", message: message,
                       buttonTitle: "Nochmal versuchen", action: generate)
            case .empty(let message):
                notice(symbol: "lightbulb.slash", title: "Keine Ideen", message: message,
                       buttonTitle: "Nochmal versuchen", action: generate)
            case .idle, .loaded:
                if latest.isEmpty {
                    notice(symbol: "lightbulb", title: "Noch keine Ideen",
                           message: "Lass dir von der KI Ideen für das Raumprogramm entwerfen.",
                           buttonTitle: "Ideen entwickeln", action: generate)
                } else {
                    pager
                }
            }
        }
        .navigationTitle("Ideen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Toggle(isOn: $showFurniture) { Label("Möbel", systemImage: "sofa") }
                    .toggleStyle(.button)
                    .accessibilityHint("Möbel in der Vorschau ein- oder ausblenden")
                Button("Neue Ideen", systemImage: "arrow.clockwise", action: generate)
                    .disabled(model.state == .loading)
            }
        }
        .task {
            guard !started else { return }
            started = true
            if let startWith {
                model.wishes = startWith
                generate()
            }
        }
        .onDisappear {
            // Laufende Anfrage abbrechen; gespeicherte Ideen bleiben.
            if model.state == .loading {
                task?.cancel()
                model.cancel()
            }
        }
        .adoptIdea($adoptRequest, project: project, onAdopted: onAdopted)
    }

    private func generate() {
        guard let config = AIServerConfig.current else {
            task = Task { await model.generate(project: project, context: context) { _, _, _ in throw AIServerError.notConfigured } }
            return
        }
        page = 0
        let client = AIServerClient(config: config)
        task?.cancel()
        task = Task {
            await model.generate(project: project, context: context) { program, wishes, brief in
                try await client.concepts(program: program, wishes: wishes, brief: brief, provider: .standard)
            }
        }
    }

    private func notice(symbol: String, title: String, message: String, buttonTitle: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 44)).foregroundStyle(.secondary)
            Text(title).font(.title3.bold()).multilineTextAlignment(.center)
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(buttonTitle, action: action).buttonStyle(.borderedProminent)
        }
        .padding(24)
    }

    private var pager: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(Array(latest.enumerated()), id: \.element.persistentModelID) { index, idea in
                    ScrollView {
                        IdeaCard(idea: idea, project: project, onAdopt: { adoptRequest = $0 }, onAdopted: onAdopted)
                            .padding(.bottom, 24)
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            VStack(spacing: 6) {
                if let usage = model.usage {
                    Text(usage.displayText).font(.footnote).foregroundStyle(.secondary)
                }
                if !earlier.isEmpty {
                    NavigationLink {
                        EarlierIdeasView(project: project, onAdopted: onAdopted)
                    } label: {
                        Label("Frühere Ideen (\(earlier.reduce(0) { $0 + $1.count }))", systemImage: "clock.arrow.circlepath")
                            .font(.subheadline)
                    }
                }
            }
            .padding(.bottom, 8)
        }
    }
}

/// Ideen früherer Runden; jede lässt sich einzeln ansehen und übernehmen.
struct EarlierIdeasView: View {
    let project: Project
    var onAdopted: () -> Void

    var body: some View {
        List {
            ForEach(Array(IdeaStore.earlierBatches(of: project).enumerated()), id: \.offset) { _, batch in
                Section(batch.first?.createdAt.formatted(date: .abbreviated, time: .shortened) ?? "") {
                    ForEach(batch, id: \.persistentModelID) { idea in
                        NavigationLink(idea.title) {
                            IdeaDetailView(idea: idea, project: project, onAdopted: onAdopted)
                        }
                    }
                }
            }
        }
        .navigationTitle("Frühere Ideen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct IdeaDetailView: View {
    let idea: IdeaRecord
    let project: Project
    var onAdopted: () -> Void
    @State private var adoptRequest: IdeaRecord?

    var body: some View {
        ScrollView {
            IdeaCard(idea: idea, project: project, onAdopt: { adoptRequest = $0 }, onAdopted: onAdopted)
        }
        .navigationTitle("Idee")
        .navigationBarTitleDisplayMode(.inline)
        .adoptIdea($adoptRequest, project: project, onAdopted: onAdopted)
    }
}
