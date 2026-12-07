import SwiftData
import SwiftUI

/// „Weiterentwickeln“: Räume per Knopf ändern oder festhalten, optional einen Wunsch eintippen, neu berechnen,
/// zwischen zwei Vorschlägen wählen, Schritte zurückgehen und eine Variante übernehmen.
struct RefineView: View {
    @Environment(\.modelContext) private var context
    let idea: IdeaRecord
    let project: Project
    var onAdopted: () -> Void = {}
    /// Gesetzt bei „Mit KI ändern“ aus der engeren Auswahl: Dieser Entwurf wird mit dem neuen Stand ersetzt.
    var replacing: Variant?

    @Environment(\.dismiss) private var dismiss
    @State private var showBefore = false
    @State private var confirmReplace = false
    @FocusState private var wishFocused: Bool
    @State private var model: RefineModel
    @State private var adoptedMessage: String?
    @State private var adoptedShown = false
    @State private var adoptedOK = false
    @State private var returnRequested = false
    @State private var storey = 0
    @State private var selectedID: String?
    @State private var addingRoom = false
    @State private var removing: ProgramRoom?
    @AppStorage("showFurniture") private var showFurniture = true
    @AppStorage("showAIUsage") private var showAIUsage = false

    init(idea: IdeaRecord, project: Project, replacing: Variant? = nil, onAdopted: @escaping () -> Void = {}) {
        self.idea = idea
        self.project = project
        self.replacing = replacing
        self.onAdopted = onAdopted
        _model = State(initialValue: RefineModel(idea: idea))
    }

    private var steps: [IdeaStep] { RefineModel.sortedSteps(of: idea) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let layout = model.currentLayout, let envelope = model.currentEnvelope {
                    let shown = layout.hasUpperStorey ? storey : 0
                    Text(shown == 0
                         ? "Tippt einen Raum an: größer, kleiner, festhalten, Wand weg oder entfernen. Oder schreibt unten, was sich ändern soll."
                         : "Tippt einen Raum an, um ihn zu ändern. Das Obergeschoss wird nach jeder Änderung neu über das Erdgeschoss geplant; festhalten geht nur im Erdgeschoss.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if replacing != nil {
                        Label("Die KI arbeitet mit dem Stand des Vorschlags. Was ihr selbst im Bild geändert habt, kennt sie nicht.",
                              systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    StoreyPicker(layout: layout, storey: $storey)
                    let diff = model.diff
                    if !diff.isEmpty {
                        Picker("Stand", selection: $showBefore) {
                            Text("Vorher").tag(true)
                            Text("Nachher").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                    if showBefore, !diff.isEmpty, let before = model.before {
                        PinnablePlan(layout: before.layout, envelope: before.envelope, program: program(before.envelope),
                                     northDegrees: project.northDegrees, pinned: [], selected: nil,
                                     highlighted: PlanDiff.highlighted(diff, inBefore: true),
                                     showFurniture: showFurniture, storey: before.layout.hasUpperStorey ? storey : 0) { _ in }
                    } else {
                        PinnablePlan(layout: layout, envelope: envelope, program: program(envelope),
                                     northDegrees: project.northDegrees, pinned: model.pinned, selected: selectedID,
                                     highlighted: PlanDiff.highlighted(diff, inBefore: false),
                                     showFurniture: showFurniture, storey: shown) {
                            selectedID = selectedID == $0 ? nil : $0
                        }
                    }
                    diffList(diff, layout: layout)
                    if !showBefore { roomActions(layout: layout, storey: shown) }
                    StreetNote(project: project)
                    if !model.pinned.isEmpty {
                        Label("\(model.pinned.count) Raum\(model.pinned.count == 1 ? "" : "e") festgehalten", systemImage: "lock.fill")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    CostLine(project: project, costs: project.estimate(layout: layout, program: program(envelope),
                                                                       exteriorCorners: model.currentCandidate?.report.metrics.exteriorCorners))
                    if let outdoor = IdeaStore.currentOutdoor(of: idea) {
                        OutdoorDetails(project: project, layout: layout, names: Dictionary(program(envelope).rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
                                       outdoor: outdoor)
                    }
                    WishSummary(results: IdeaStore.currentWishes(of: idea))
                    correctionCard
                    controls
                    proposalSection
                    stepsSection
                    if let replacing {
                        Button { confirmReplace = true } label: {
                            Label("Diesen Stand übernehmen", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.state == .loading)
                        .confirmationDialog("„\(replacing.name)“ ersetzen?", isPresented: $confirmReplace, titleVisibility: .visible) {
                            Button("Ersetzen") {
                                Shortlisting.replace(replacing, layout: layout, outdoor: IdeaStore.currentOutdoor(of: idea),
                                                     wishes: IdeaStore.currentWishes(of: idea), project: project, context: context)
                                dismiss()
                            }
                        } message: {
                            Text("Haus und Garten des Entwurfs werden durch diesen Stand ersetzt. Was ihr selbst im Bild geändert habt, geht dabei verloren.")
                        }
                    } else {
                        Button { adopt() } label: {
                            Label("In die engere Auswahl", systemImage: "plus.circle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else {
                    Text("Für diesen Vorschlag gibt es keinen Grundriss zum Anpassen.").foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle(replacing == nil ? "Anpassen" : "Mit KI ändern")
        .onChange(of: model.before?.layout) { _, _ in showBefore = false }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Toggle(isOn: $showFurniture) { Label("Möbel", systemImage: "sofa") }.toggleStyle(.button)
            }
        }
        .onDisappear {
            if model.state == .loading {
                model.cancel()
            }
        }
        .sheet(isPresented: $addingRoom) {
            AddRoomSheet(project: project, storey: storey) { room in
                model.note("\(room.name) dazu (\(Self.squareMeters(room.targetArea)))")
            }
        }
        .confirmationDialog("Raum entfernen?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { room in
            Button("„\(room.name)“ entfernen", role: .destructive) { remove(room) }
        } message: { _ in
            Text("Der Raum verschwindet auch aus „Räume & Wünsche“.")
        }
        .alert(adoptedOK ? "In der engeren Auswahl" : "Die engere Auswahl ist voll", isPresented: $adoptedShown) {
            if adoptedOK {
                Button("Zur engeren Auswahl") { returnRequested = true }
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: {
            Text(adoptedMessage ?? "")
        }
        .onChange(of: adoptedShown) { _, isShown in
            if !isShown && returnRequested {
                returnRequested = false
                onAdopted()
            }
        }
    }

    private func program(_ envelope: PlanRect) -> PlanProgram {
        var copy = PlanMapping.program(for: project)
        copy.envelope = envelope
        return copy
    }

    static func squareMeters(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + " m²"
    }

    /// „Das ist anders“: die Unterschiede zum Stand davor in Worten; Antippen wählt den Raum.
    @ViewBuilder private func diffList(_ diff: [PlanDiff.Entry], layout: PlanLayout) -> some View {
        if !diff.isEmpty {
            let names = Dictionary(PlanMapping.program(for: project).rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            VStack(alignment: .leading, spacing: 6) {
                Text("Das ist anders als vorher (im Bild orange):").font(.footnote.weight(.semibold))
                ForEach(diff) { entry in
                    Button {
                        guard entry.change != .removed else { return }
                        showBefore = false
                        if layout.hasUpperStorey { storey = entry.storey }
                        selectedID = entry.roomID
                    } label: {
                        Label(PlanDiff.text(for: entry, name: names[entry.roomID] ?? entry.roomID), systemImage: Self.symbol(for: entry.change))
                            .font(.footnote)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private static func symbol(for change: PlanDiff.Change) -> String {
        switch change {
        case .added: "plus.circle"
        case .removed: "minus.circle"
        case .moved: "arrow.up.and.down.and.arrow.left.and.right"
        case .resized: "arrow.up.left.and.arrow.down.right"
        }
    }

    /// Knöpfe für den angetippten Raum, „Raum hinzufügen“ und die vorgemerkten Änderungen.
    @ViewBuilder private func roomActions(layout: PlanLayout, storey: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let id = selectedID, layout.rooms.contains(where: { $0.id == id && $0.storey == storey }) {
                selectedRoomCard(id: id, layout: layout, storey: storey)
            }
            HStack(spacing: 8) {
                Button { addingRoom = true } label: {
                    Label("Raum hinzufügen", systemImage: "plus").frame(maxWidth: .infinity)
                }
                Button { model.turn() } label: {
                    Label("Haus drehen", systemImage: "rotate.right").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            if !model.changes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Vorgemerkt – wirkt mit „Neu berechnen“:").font(.footnote.weight(.semibold))
                    ForEach(model.changes, id: \.self) { change in
                        Label(change, systemImage: "pencil.circle").font(.footnote)
                    }
                    Text("Die Änderungen stehen auch unter „Räume & Wünsche“.").font(.caption).foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .disabled(model.state == .loading)
    }

    @ViewBuilder private func selectedRoomCard(id: String, layout: PlanLayout, storey: Int) -> some View {
        let planned = PlanMapping.program(for: project).rooms.first { $0.id == id }
        let room = RefineEdit.room(id, in: project)
        VStack(alignment: .leading, spacing: 8) {
            if let room {
                Text("\(room.name) · Wunsch \(Self.squareMeters(room.targetArea))").font(.subheadline.weight(.semibold))
            } else if let planned {
                Text(planned.name).font(.subheadline.weight(.semibold))
                Text("Treppe, Flur oben, Garage und Carport legt die App selbst an. Ihr könnt sie nur festhalten. Garage oder Carport wählt ihr unter „Haus & Einfahrt“.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Dieser Raum ist entfernt und verschwindet beim nächsten Berechnen.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 8)], alignment: .leading, spacing: 8) {
                if let room {
                    actionButton("Größer", "plus.magnifyingglass") { resize(room, by: RefineEdit.areaStep) }
                        .disabled(!RefineEdit.canResize(room, by: RefineEdit.areaStep))
                    actionButton("Kleiner", "minus.magnifyingglass") { resize(room, by: -RefineEdit.areaStep) }
                        .disabled(!RefineEdit.canResize(room, by: -RefineEdit.areaStep))
                }
                if storey == 0, planned != nil {
                    let isPinned = model.pinned.contains(id)
                    actionButton(isPinned ? "Lösen" : "Festhalten", isPinned ? "lock.open" : "lock") { model.togglePin(id) }
                }
                if let room {
                    wallMenu(for: room, layout: layout)
                    actionButton("Entfernen", "trash", role: .destructive) { removing = room }
                }
                if let name = room?.name ?? planned?.name {
                    actionButton("Kommentar", "text.bubble") {
                        if !model.wish.hasPrefix("\(name): ") { model.wish = "\(name): " + model.wish }
                        wishFocused = true
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
    }

    private func actionButton(_ title: String, _ symbol: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            Label(title, systemImage: symbol).font(.footnote).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }

    /// „Wand weg“: Nachbarn im Grundriss, zu denen noch eine Wand steht.
    private func wallMenu(for room: ProgramRoom, layout: PlanLayout) -> some View {
        let names = Dictionary(uniqueKeysWithValues: (project.programRooms ?? []).map { ($0.roomID, $0.name) })
        let options = RefineEdit.neighbours(of: room.roomID, in: layout)
            .filter { names[$0] != nil && !RefineEdit.isOpen(room.roomID, $0, in: project) }
        return Menu {
            ForEach(options, id: \.self) { other in
                Button("zu \(names[other] ?? other)") {
                    RefineEdit.openWall(room.roomID, other, project: project, context: context)
                    model.note("Wand weg: \(room.name) – \(names[other] ?? other)")
                }
            }
        } label: {
            Label("Wand weg", systemImage: "rectangle.split.2x1").font(.footnote).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .disabled(options.isEmpty)
    }

    private func resize(_ room: ProgramRoom, by delta: Double) {
        guard RefineEdit.resize(room, by: delta) else { return }
        model.note("\(room.name): \(Self.squareMeters(room.targetArea))", replacing: "\(room.name): ")
    }

    private func remove(_ room: ProgramRoom) {
        let name = room.name
        model.forget(roomID: room.roomID)
        project.deleteProgramRoom(room, context: context)
        model.note("\(name) entfernt", replacing: "\(name): ")
        selectedID = nil
        removing = nil
    }

    /// Die letzte Änderung hat Wünsche verletzt: benennen und eine Korrektur anbieten.
    @ViewBuilder private var correctionCard: some View {
        let broken = model.brokenWishes
        if !broken.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label(broken.count == 1 ? "Die Änderung verletzt einen Wunsch" : "Die Änderung verletzt \(broken.count) Wünsche",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                ForEach(broken) { wish in
                    Text("• " + wish.label + (wish.must ? " (Muss)" : "")).font(.footnote)
                }
                Text("Die KI stellt das wieder her und lässt den Rest möglichst stehen. Ihr seht das Ergebnis als Vorher/Nachher und könnt jederzeit zurück.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button {
                    model.wish = WishCorrection.text(for: broken)
                    recompute()
                } label: {
                    Label("Korrigieren lassen", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.state == .loading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Was soll anders werden? z. B. Küche nach Osten", text: $model.wish, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
                .focused($wishFocused)
            switch model.state {
            case .loading:
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Rechne …").foregroundStyle(.secondary)
                    Spacer()
                    Button("Abbrechen") {
                        model.cancel()
                    }
                    .buttonStyle(.bordered)
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
                recomputeButton
            case .idle:
                recomputeButton
            }
        }
    }

    @ViewBuilder private var recomputeButton: some View {
        let label = Label("Neu berechnen", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
        if model.changes.isEmpty {
            Button(action: recompute) { label }.buttonStyle(.bordered)
        } else {
            Button(action: recompute) { label }.buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private var proposalSection: some View {
        if model.proposals.count > 1 {
            Picker("Vorschlag", selection: Binding(get: { model.selected }, set: { model.choose($0, context: context) })) {
                ForEach(model.proposals.indices, id: \.self) { Text("Vorschlag \($0 + 1)").tag($0) }
            }
            .pickerStyle(.segmented)
        } else if model.proposals.count == 1 {
            Text("Vorschlag 1 von 1").font(.subheadline.bold())
        }
        if !model.explanation.isEmpty {
            Text("Das wurde geändert: \(model.explanation)").font(.subheadline)
        }
        ForEach(Array(model.notes.enumerated()), id: \.offset) { _, note in
            Label(note, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
        }
        if showAIUsage, let usage = model.usage {
            Text(usage.displayText).font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var stepsSection: some View {
        if !steps.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Bisherige Änderungen").font(.headline)
                ForEach(Array(steps.enumerated()), id: \.element.persistentModelID) { index, step in
                    Button { model.restore(step: step, context: context) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(index + 1). " + step.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
                                Text(step.wish.isEmpty ? "ohne Text" : "„\(step.wish)“").font(.footnote).foregroundStyle(.secondary)
                                Text("\(step.pinnedIDs.count) festgehalten").font(.caption).foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Image(systemName: "arrow.uturn.backward").foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Zu diesem Stand zurückgehen")
                    Divider()
                }
            }
        }
    }

    private func recompute() {
        guard let config = AIServerConfig.current else {
            model.start(project: project, context: context) { _, _, _, _, _, _, _ in throw AIServerError.notConfigured }
            return
        }
        let client = AIServerClient(config: config)
        let turn = model.turns
        // Hatte die Idee einen Garten, wird er zum neuen Grundriss neu gesetzt.
        let outdoor = IdeaStore.currentOutdoor(of: idea).flatMap { GardenPlanning.brief(for: project, current: $0) }
        let requirements = Interview.wishList(project: project)
        model.start(project: project, context: context) { program, concept, envelope, layout, pinned, wish, brief in
            try await client.refine(program: program, concept: concept, envelope: envelope, layout: layout,
                                    pinned: pinned, wish: wish, brief: brief, provider: .standard, turn: turn,
                                    outdoor: outdoor, requirements: requirements)
        }
    }

    private func adopt() {
        guard let layout = model.currentLayout else { return }
        switch Shortlisting.add(idea: idea, layout: layout, outdoor: IdeaStore.currentOutdoor(of: idea),
                                wishes: IdeaStore.currentWishes(of: idea), project: project, context: context) {
        case .added(let name):
            adoptedOK = true
            adoptedMessage = "„\(name)“ liegt jetzt in eurer engeren Auswahl (\(project.shortlist.count) von \(Project.shortlistLimit))."
        case .full:
            adoptedOK = false
            adoptedMessage = Shortlisting.fullMessage
        }
        adoptedShown = true
    }
}

/// Grundriss mit antippbaren Räumen; festgehaltene Räume sind getönt und tragen ein Schloss.
private struct PinnablePlan: View {
    let layout: PlanLayout
    let envelope: PlanRect
    let program: PlanProgram
    let northDegrees: Double
    let pinned: Set<String>
    var selected: String?
    /// Räume, die sich gegenüber dem Stand davor geändert haben (orange).
    var highlighted: Set<String> = []
    let showFurniture: Bool
    var storey = 0
    var onTap: (String) -> Void

    private var hull: CGRect {
        CGRect(x: PlanMapping.meters(envelope.xMm), y: PlanMapping.meters(envelope.yMm),
               width: PlanMapping.meters(envelope.widthMm), height: PlanMapping.meters(envelope.depthMm))
    }

    private var aspect: CGFloat {
        guard envelope.widthMm > 0, envelope.depthMm > 0 else { return 1 }
        let outer = hull.insetBy(dx: -ArchitecturalRenderer.margin, dy: -ArchitecturalRenderer.margin)
        return outer.width / outer.height
    }

    var body: some View {
        let drawing = PlanDrawing.make(layout: layout, program: program, northDegrees: northDegrees, showFurniture: showFurniture, storey: storey)
        GeometryReader { proxy in
            Canvas { ctx, size in
                let transform = ArchitecturalRenderer.fitTransform(for: hull, in: size)
                ArchitecturalRenderer.draw(drawing, in: &ctx, transform: transform)
                for room in layout.rooms where storey == 0 && room.storey == 0 && pinned.contains(room.id) {
                    let rect = CGRect(x: PlanMapping.meters(room.xMm), y: PlanMapping.meters(room.yMm),
                                      width: PlanMapping.meters(room.widthMm), height: PlanMapping.meters(room.depthMm))
                        .applying(transform)
                    ctx.fill(Path(rect), with: .color(.accentColor.opacity(0.28)))
                    ctx.draw(Text(Image(systemName: "lock.fill")).font(.footnote).foregroundStyle(Color.accentColor),
                             at: CGPoint(x: rect.minX + 12, y: rect.minY + 12))
                }
                for room in layout.rooms where room.storey == storey && highlighted.contains(room.id) {
                    let rect = CGRect(x: PlanMapping.meters(room.xMm), y: PlanMapping.meters(room.yMm),
                                      width: PlanMapping.meters(room.widthMm), height: PlanMapping.meters(room.depthMm))
                        .applying(transform)
                    ctx.fill(Path(rect), with: .color(.orange.opacity(0.25)))
                    ctx.stroke(Path(rect.insetBy(dx: 1, dy: 1)), with: .color(.orange), lineWidth: 2)
                }
                if let room = layout.rooms.first(where: { $0.id == selected && $0.storey == storey }) {
                    let rect = CGRect(x: PlanMapping.meters(room.xMm), y: PlanMapping.meters(room.yMm),
                                      width: PlanMapping.meters(room.widthMm), height: PlanMapping.meters(room.depthMm))
                        .applying(transform)
                    ctx.stroke(Path(rect.insetBy(dx: 1.5, dy: 1.5)), with: .color(.accentColor), lineWidth: 3)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { point in
                if let id = RefineModel.roomID(at: point, in: proxy.size, layout: layout, envelope: envelope, storey: storey) { onTap(id) }
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Grundriss, Räume antippen zum Ändern")
    }
}

/// Neuen Raum direkt aus „Anpassen“ anlegen.
private struct AddRoomSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let project: Project
    var onAdded: (ProgramRoom) -> Void

    @State private var type: RoomType = .bedroom
    @State private var name = ""
    @State private var area = RefineEdit.defaultArea(for: .bedroom)
    @State private var storey: Int

    init(project: Project, storey: Int, onAdded: @escaping (ProgramRoom) -> Void) {
        self.project = project
        self.onAdded = onAdded
        _storey = State(initialValue: storey)
    }

    private var hasUpper: Bool {
        project.storeyCount > 1 || (project.programRooms ?? []).contains { $0.storey >= 1 }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Art", selection: $type) {
                        ForEach(RoomType.allCases.filter { $0 != .stairs && $0 != .garage }) { kind in
                            Label(kind.label, systemImage: kind.symbolName).tag(kind)
                        }
                    }
                    TextField(RefineEdit.suggestedName(for: type, in: project), text: $name)
                    HStack {
                        Text("Größe (m²)")
                        Spacer()
                        TextField("Größe", value: $area, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 100)
                    }
                    if hasUpper {
                        Picker("Geschoss", selection: $storey) {
                            Text("Erdgeschoss").tag(0)
                            Text("Obergeschoss").tag(1)
                        }
                        .pickerStyle(.segmented)
                    }
                } footer: {
                    Text("Der Raum kommt in eure Raumliste. Mit „Neu berechnen“ wird er eingeplant; das Haus wird dafür bei Bedarf etwas größer.")
                }
            }
            .onChange(of: type) { _, new in area = RefineEdit.defaultArea(for: new) }
            .navigationTitle("Raum hinzufügen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Hinzufügen") {
                        if let room = RefineEdit.addRoom(type: type, name: name, area: area, storey: hasUpper ? storey : 0,
                                                         project: project, context: context) {
                            onAdded(room)
                            dismiss()
                        }
                    }
                    .disabled(!(area.isFinite && area >= RefineEdit.minArea))
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
