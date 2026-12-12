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
    @AppStorage("showAIUsage") private var showAIUsage = false

    private var latest: [IdeaRecord] { IdeaStore.latestBatch(of: project) }
    private var earlier: [[IdeaRecord]] { IdeaStore.earlierBatches(of: project) }

    var body: some View {
        Group {
            switch model.state {
            case .loading:
                IdeasLoadingView {
                    task?.cancel()
                    model.cancel()
                }
            case .failed(let message):
                notice(symbol: "wifi.exclamationmark", title: "Das hat nicht geklappt", message: message,
                       buttonTitle: "Nochmal versuchen", action: generate)
            case .empty(let message):
                notice(symbol: "lightbulb.slash", title: "Keine Vorschläge", message: message,
                       buttonTitle: "Nochmal versuchen", action: generate)
            case .idle, .loaded:
                if latest.isEmpty {
                    notice(symbol: "lightbulb", title: "Noch keine Vorschläge",
                           message: "Lasst euch Grundrisse vorschlagen.",
                           buttonTitle: "Vorschläge erstellen", action: generate)
                } else {
                    pager
                }
            }
        }
        .navigationTitle("Vorschläge")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Während des Wartens gibt es nichts zu schalten.
            if model.state != .loading {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Toggle(isOn: $showFurniture) { Label("Möbel", systemImage: "sofa") }
                        .toggleStyle(.button)
                        .accessibilityHint("Möbel in der Vorschau ein- oder ausblenden")
                    Button("Neue Vorschläge", systemImage: "arrow.clockwise", action: generate)
                }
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
            task = Task { await model.generate(project: project, context: context) { _, _, _, _ in throw AIServerError.notConfigured } }
            return
        }
        page = 0
        let client = AIServerClient(config: config)
        task?.cancel()
        // Mit den Grundstücksangaben entstehen Haus und Garten zusammen.
        let outdoor = GardenPlanning.brief(for: project)
        task = Task {
            await model.generate(project: project, context: context) { program, wishes, brief, sketch in
                try await client.concepts(program: program, wishes: wishes, brief: brief, provider: .standard, outdoor: outdoor,
                                          requirements: Interview.wishList(project: project), sketch: sketch)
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
            if latest.count > 1 {
                // Die Punkte der Seitenanzeige sind auf Weiß kaum zu sehen – deshalb in Worten, mit Pfeilen.
                HStack {
                    Button { withAnimation { page = max(0, page - 1) } } label: {
                        Image(systemName: "chevron.left").frame(width: 44, height: 36)
                    }
                    .disabled(page == 0)
                    .accessibilityLabel("Vorheriger Vorschlag")
                    Spacer()
                    Text("Vorschlag \(min(page, latest.count - 1) + 1) von \(latest.count)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Button { withAnimation { page = min(latest.count - 1, page + 1) } } label: {
                        Image(systemName: "chevron.right").frame(width: 44, height: 36)
                    }
                    .disabled(page >= latest.count - 1)
                    .accessibilityLabel("Nächster Vorschlag")
                }
                .padding(.horizontal, 8)
                .background(.bar)
            }
            TabView(selection: $page) {
                ForEach(Array(latest.enumerated()), id: \.element.persistentModelID) { index, idea in
                    ScrollView {
                        IdeaCard(idea: idea, project: project, onAdopt: { adoptRequest = $0 }, onAdopted: onAdopted)
                            .padding(.bottom, 24)
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            VStack(spacing: 6) {
                if showAIUsage, let usage = model.usage {
                    Text(usage.displayText).font(.footnote).foregroundStyle(.secondary)
                }
                if !earlier.isEmpty {
                    NavigationLink {
                        EarlierIdeasView(project: project, onAdopted: onAdopted)
                    } label: {
                        Label("Frühere Vorschläge (\(earlier.reduce(0) { $0 + $1.count }))", systemImage: "clock.arrow.circlepath")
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
        .navigationTitle("Frühere Vorschläge")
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
        .navigationTitle("Vorschlag")
        .navigationBarTitleDisplayMode(.inline)
        .adoptIdea($adoptRequest, project: project, onAdopted: onAdopted)
    }
}

/// Wartebildschirm der Vorschläge: zeigt, was gerade passiert und wie lange es schon dauert –
/// zwei bis drei Minuten ohne Rückmeldung wirken sonst wie ein Hänger.
private struct IdeasLoadingView: View {
    let onCancel: () -> Void
    @State private var start = Date()

    private static let stages: [(from: TimeInterval, text: String)] = [
        (0, "Eure Wünsche werden gelesen …"),
        (20, "Die KI überlegt sich verschiedene Aufteilungen …"),
        (70, "Die Grundrisse werden maßgenau gezeichnet …"),
        (130, "Garten, Kosten und Wünsche werden geprüft …"),
        (200, "Gleich fertig – die letzten Vorschläge kommen …"),
    ]

    var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { timeline in
            let elapsed = max(0, timeline.date.timeIntervalSince(start))
            let stage = Self.stages.last { elapsed >= $0.from }?.text ?? Self.stages[0].text
            VStack(spacing: 16) {
                ProgressView(value: min(elapsed / 180, 0.97))
                    .frame(maxWidth: 240)
                Text("Vorschläge werden entworfen").font(.title3.bold())
                Text(stage).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .animation(.default, value: stage)
                Text("\(Self.clock(elapsed)) · dauert meist zwei bis drei Minuten")
                    .font(.footnote).monospacedDigit().foregroundStyle(.tertiary)
                Text("Bitte bleibt auf dieser Seite – wer zurückgeht, bricht ab. Das iPhone dürft ihr sperren.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Abbrechen", action: onCancel).buttonStyle(.bordered)
            }
            .padding(28)
        }
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
