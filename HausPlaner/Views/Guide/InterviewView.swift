import SwiftData
import SwiftUI

/// Das Architekten-Interview: eine Frage pro Bildschirm, mit „Zurück“ und „Weiter“.
/// `only`: nur dieses Kapitel (zum Ändern von „Mein Haus“ aus); sonst der ganze Ablauf.
struct InterviewView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    var only: InterviewChapter?
    /// `true`: direkt Entwürfe erstellen; `false`: nur schließen.
    var onFinish: (_ startProposals: Bool) -> Void

    @State private var screen: InterviewScreen?
    @State private var showWelcome = false
    /// Passte die Raumliste beim Öffnen zu den Antworten? Dann darf sie still mitwandern.
    @State private var followsAnswers = true
    /// Solange der Ziffernblock offen ist, verschwinden „Zurück“ und „Weiter“ – sonst verdecken sie die Felder.
    @State private var keyboardVisible = false

    private var screens: [InterviewScreen] {
        if let only { return Interview.screens(of: only, project: project) }
        return Interview.screens(project: project)
    }

    var body: some View {
        NavigationStack {
            Group {
                if showWelcome {
                    welcome
                } else if let screen {
                    content(screen)
                        .id(screen)
                        .safeAreaInset(edge: .top, spacing: 0) { progress(screen) }
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            if !keyboardVisible { buttons(screen) }
                        }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(only == nil ? "Später" : "Fertig") { close(startProposals: false) }
                        .accessibilityHint("Schließt das Interview. Eure Antworten bleiben gespeichert.")
                }
            }
        }
        .onAppear(perform: start)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
    }

    private func start() {
        guard screen == nil else { return }
        project.prepareInterview()
        followsAnswers = (project.programRooms ?? []).isEmpty || Interview.programMatches(project)
        if only != nil {
            screen = screens.first
        } else {
            screen = Interview.resumeScreen(project: project)
            showWelcome = project.interviewPosition.isEmpty
        }
    }

    // MARK: Inhalt

    @ViewBuilder
    private func content(_ screen: InterviewScreen) -> some View {
        switch screen {
        case .step(.placement):
            PlacementStepView(project: project, showParking: false)
        case .step(let step):
            stepView(step, project: project)
        case .question(let id):
            if let question = Interview.question(id) {
                QuestionScreen(project: project, question: question) { advance(from: screen) }
            }
        case .budget:
            BudgetStepView(project: project)
        case .recap(let chapter):
            RecapScreen(project: project, chapter: chapter)
        case .summary:
            InterviewSummaryScreen(project: project, followsAnswers: followsAnswers)
        }
    }

    private var welcome: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "house.fill")
                .font(.system(size: 64))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("Willkommen").font(.largeTitle.bold())
            Text("Ich stelle euch ein paar Fragen, wie ein Architekt im ersten Gespräch. Daraus entsteht euer Haus samt Garten. Das dauert etwa 5 bis 8 Minuten – ihr könnt jederzeit aufhören und später weitermachen.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                showWelcome = false
            } label: {
                Text("Los geht's").font(.headline).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(24)
    }

    // MARK: Fortschritt und Knöpfe

    private func progress(_ screen: InterviewScreen) -> some View {
        let chapter = Interview.chapter(of: screen)
        let inChapter = Interview.screens(of: chapter, project: project)
        let position = (inChapter.firstIndex(of: screen) ?? 0) + 1
        let overall = Double((screens.firstIndex(of: screen) ?? 0) + 1) / Double(max(1, screens.count))
        return VStack(alignment: .leading, spacing: 4) {
            ProgressView(value: overall)
            Text(inChapter.count > 1 ? "\(chapter.title) · \(position) von \(inChapter.count)" : chapter.title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
        .accessibilityElement(children: .combine)
    }

    private func buttons(_ screen: InterviewScreen) -> some View {
        let index = screens.firstIndex(of: screen) ?? 0
        let isLast = index == screens.count - 1
        return HStack(spacing: 12) {
            if index > 0 {
                Button { go(to: screens[index - 1]) } label: {
                    // Mindestbreite statt fester Breite: Bei großer Schrift darf der Knopf wachsen, statt das Wort zu brechen.
                    Text("Zurück").lineLimit(1).fixedSize().frame(minWidth: 84)
                }
                .buttonStyle(.bordered)
            }
            Button {
                if isLast { close(startProposals: only == nil) } else { go(to: screens[index + 1]) }
            } label: {
                Text(isLast ? (only == nil ? "Vorschläge erstellen" : "Fertig") : "Weiter")
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canContinue(screen))
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    /// Fragen mit genau einer Antwort brauchen eine Antwort.
    private func canContinue(_ screen: InterviewScreen) -> Bool {
        guard case .question(let id) = screen, let question = Interview.question(id), !question.multi else { return true }
        return !project.interviewChoice(id).isEmpty
    }

    /// Nach einer Einfachauswahl geht es von selbst weiter – außer die Frage wurde inzwischen verlassen.
    private func advance(from current: InterviewScreen) {
        guard screen == current, let index = screens.firstIndex(of: current), index < screens.count - 1 else { return }
        withAnimation(.easeInOut(duration: 0.2)) { go(to: screens[index + 1]) }
    }

    private func go(to next: InterviewScreen) {
        // Budget und Zusammenfassung rechnen mit der Raumliste aus den Antworten, nicht mit dem Startwert.
        if next == .summary || next == .budget { syncRooms() }
        screen = next
        if only == nil { project.interviewPosition = next.id }
    }

    /// Die Raumliste folgt den Antworten, solange niemand sie von Hand geändert hat.
    private func syncRooms() {
        if followsAnswers, !Interview.programMatches(project) {
            Interview.applyRooms(to: project, context: context)
        }
    }

    private func close(startProposals: Bool) {
        if only != nil || startProposals { syncRooms() }
        project.guideFinished = true
        onFinish(startProposals)
    }
}

/// Eine Frage mit großen Antwortzeilen, dem Satz „Warum ich frage“ und einer freien Notiz.
private struct QuestionScreen: View {
    @Bindable var project: Project
    let question: InterviewQuestion
    /// Eine Antwort wurde gewählt (nur bei Fragen mit genau einer Antwort): weiter zur nächsten Frage.
    var onPicked: () -> Void = {}

    @State private var showNote = false
    @State private var note = ""

    private var selected: [String] { project.interviewChoice(question.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(question.text)
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                if question.multi {
                    Text("Mehrere Antworten möglich – oder keine.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Text("Tippt eine Antwort an – es geht von selbst weiter.").font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(spacing: 10) {
                    ForEach(question.options) { option in
                        optionRow(option)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Warum ich frage").font(.footnote.weight(.semibold))
                    Text(question.why).font(.footnote)
                }
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                if showNote {
                    TextField("Was ist euch dabei wichtig?", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: note) { _, text in project.setInterviewNote(question.id, text) }
                } else {
                    Button("Etwas dazu schreiben", systemImage: "plus") { showNote = true }
                        .font(.subheadline)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            note = project.interviewNote(question.id)
            showNote = !note.isEmpty
        }
    }

    private func optionRow(_ option: InterviewOption) -> some View {
        let isOn = selected.contains(option.id)
        return Button { toggle(option.id) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label).font(.body.weight(.medium)).foregroundStyle(Color.primary)
                    if let detail = option.detail {
                        Text(detail).font(.subheadline).foregroundStyle(Color.secondary)
                    }
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : (question.multi ? "square" : "circle"))
                    .font(.title3)
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isOn ? Color.accentColor.opacity(0.12) : Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(isOn ? Color.accentColor : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func toggle(_ id: String) {
        if question.multi {
            var values = selected
            if let index = values.firstIndex(of: id) { values.remove(at: index) } else { values.append(id) }
            project.setInterviewChoice(question.id, values)
        } else {
            project.setInterviewChoice(question.id, [id])
            // Wer gerade eine Notiz schreibt, bleibt auf der Frage.
            guard !showNote else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                onPicked()
            }
        }
    }
}

/// Kapitelende: Was aus den Antworten folgt, dazu der Rat des Architekten mit Vorschlägen.
private struct RecapScreen: View {
    @Bindable var project: Project
    let chapter: InterviewChapter

    private enum Advice: Equatable {
        case loading
        case loaded(AdviceResponse)
        case unavailable
    }

    @MainActor private static var cache: [String: AdviceResponse] = [:]

    @State private var advice: Advice = .loading
    /// Vorschläge, die schon beantwortet sind: `true` = übernommen.
    @State private var decided: [String: Bool] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Das nehme ich mit").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Interview.consequences(of: chapter, project: project), id: \.self) { line in
                        Label(line, systemImage: "checkmark")
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                adviceSection
                Text("Passt etwas nicht? Geht einfach zurück und ändert die Antwort. Größen lassen sich später genauer einstellen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.systemGroupedBackground))
        .task { await load() }
    }

    @ViewBuilder
    private var adviceSection: some View {
        switch advice {
        case .loading:
            HStack(spacing: 10) {
                ProgressView()
                Text("Ich überlege, was ich euch dazu raten würde … Das dauert einen Moment; ihr könnt auch gleich weitergehen.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        case .unavailable:
            EmptyView()
        case .loaded(let response):
            VStack(alignment: .leading, spacing: 12) {
                Text("Mein Rat").font(.headline)
                Text(response.text).font(.subheadline)
                ForEach(response.suggestions) { suggestion in
                    suggestionCard(suggestion)
                }
            }
        }
    }

    private func suggestionCard(_ suggestion: AdviceSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(suggestion.title).font(.body.weight(.semibold))
            Text(suggestion.reason).font(.subheadline).foregroundStyle(.secondary)
            if let detail = Self.detail(suggestion) {
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            if let accepted = decided[suggestion.id] {
                Label(accepted ? "Übernommen" : "Nicht übernommen", systemImage: accepted ? "checkmark.circle.fill" : "xmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(accepted ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
            } else {
                HStack(spacing: 10) {
                    Button("Übernehmen") {
                        Interview.accept(suggestion, project: project)
                        decided[suggestion.id] = true
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Nein danke") { decided[suggestion.id] = false }
                        .buttonStyle(.bordered)
                }
                .controlSize(.regular)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    /// Was genau passiert beim Übernehmen – in einem Halbsatz.
    static func detail(_ suggestion: AdviceSuggestion) -> String? {
        let area = suggestion.areaM2.map { "\(PromptBuilder.format($0)) m²" } ?? ""
        switch suggestion.action {
        case "add_room": return "Neuer Raum „\(suggestion.roomName ?? "")“ mit \(area)"
        case "resize_room": return "„\(suggestion.roomName ?? "")“ bekommt \(area)"
        case "remove_room": return "„\(suggestion.roomName ?? "")“ entfällt"
        case "wish": return suggestion.wish.map { "Merke ich mir fürs Entwerfen: \($0)" }
        default: return nil
        }
    }

    /// Der Rat ist ein Zusatz: Ohne Server oder bei einem Fehler geht es einfach ohne ihn weiter.
    private func load() async {
        guard advice == .loading, let config = AIServerConfig.current else {
            if advice == .loading { advice = .unavailable }
            return
        }
        let body = Interview.adviceRequest(chapter: chapter, project: project)
        // Gleiche Antworten, gleicher Rat: beim Zurückblättern nicht noch einmal fragen.
        let key = (try? JSONEncoder().encode(body)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        if let cached = Self.cache[key] {
            advice = .loaded(cached)
            return
        }
        do {
            let response = try await AIServerClient(config: config).interviewAdvice(body)
            Self.cache[key] = response
            advice = .loaded(response)
        } catch {
            advice = .unavailable
        }
    }
}

/// Letztes Kapitel: Raumliste, Größe und Kostenlage auf einen Blick.
private struct InterviewSummaryScreen: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    /// `false`: Die Raumliste wurde von Hand geändert – dann wird sie nur auf Wunsch ersetzt.
    let followsAnswers: Bool

    @State private var confirmReplace = false

    private var rooms: [ProgramRoom] { project.sortedProgramRooms }
    private var differs: Bool { !Interview.programMatches(project) }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("So habe ich euch verstanden").font(.title2.bold())
                    Text("\(rooms.count) Räume, zusammen etwa \(PromptBuilder.format(project.targetLivingArea)) m² Wohnfläche\(project.storeyCount >= 2 ? " auf zwei Geschossen" : " auf einer Ebene").")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
                .accessibilityElement(children: .combine)
            }
            ForEach(project.storeyCount >= 2 ? [0, 1] : [0], id: \.self) { storey in
                Section(project.storeyCount >= 2 ? (storey == 0 ? "Erdgeschoss" : "Obergeschoss") : "Räume") {
                    ForEach(rooms.filter { min($0.storey, 1) == storey || project.storeyCount < 2 }) { room in
                        LabeledContent {
                            Text("\(PromptBuilder.format(room.targetArea)) m²").monospacedDigit()
                        } label: {
                            Label(room.name, systemImage: room.type.symbolName)
                        }
                    }
                }
            }
            if differs && !followsAnswers {
                Section {
                    Button("Raumliste aus den Antworten neu aufbauen", systemImage: "arrow.triangle.2.circlepath") { confirmReplace = true }
                        .confirmationDialog("Das ersetzt eure selbst angepasste Raumliste.", isPresented: $confirmReplace, titleVisibility: .visible) {
                            Button("Neu aufbauen", role: .destructive) { Interview.applyRooms(to: project, context: context) }
                            Button("Abbrechen", role: .cancel) {}
                        }
                } footer: {
                    Text("Ihr habt die Raumliste selbst angepasst. Sie bleibt so, bis ihr sie neu aufbauen lasst.")
                }
            }
            Section {
                CostLine(project: project, costs: project.estimate(roomAreas: [max(0, project.targetLivingArea)]), title: "Erste Schätzung")
            } footer: {
                Text("Grobe Schätzung ohne Grundstück. Räume und Größen könnt ihr später unter „Genauer einstellen“ ändern.")
            }
        }
    }
}
