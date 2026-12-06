import SwiftData
import SwiftUI

/// „Weiterentwickeln“: Räume festhalten, optional einen Wunsch eintippen, neu berechnen,
/// zwischen zwei Vorschlägen wählen, Schritte zurückgehen und eine Variante übernehmen.
struct RefineView: View {
    @Environment(\.modelContext) private var context
    let idea: IdeaRecord
    let project: Project
    var onAdopted: () -> Void = {}

    @State private var model: RefineModel
    @State private var adoptedMessage: String?
    @State private var adoptedShown = false
    @State private var returnRequested = false
    @State private var storey = 0
    @AppStorage("showFurniture") private var showFurniture = true
    @AppStorage("showAIUsage") private var showAIUsage = false

    init(idea: IdeaRecord, project: Project, onAdopted: @escaping () -> Void = {}) {
        self.idea = idea
        self.project = project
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
                         ? "Tippt auf Räume, die so bleiben sollen. Dann schreibt, was sich ändern soll."
                         : "Das Obergeschoss wird nach jeder Änderung neu über das Erdgeschoss geplant. Räume festhalten geht im Erdgeschoss.")
                        .font(.footnote).foregroundStyle(.secondary)
                    StoreyPicker(layout: layout, storey: $storey)
                    PinnablePlan(layout: layout, envelope: envelope, program: program(envelope),
                                 northDegrees: project.northDegrees, pinned: model.pinned, showFurniture: showFurniture, storey: shown) {
                        if shown == 0 { model.togglePin($0) }
                    }
                    if !model.pinned.isEmpty {
                        Label("\(model.pinned.count) Raum\(model.pinned.count == 1 ? "" : "e") festgehalten", systemImage: "lock.fill")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    CostLine(project: project, costs: project.estimate(layout: layout, program: program(envelope),
                                                                       exteriorCorners: model.currentCandidate?.report.metrics.exteriorCorners))
                    controls
                    proposalSection
                    stepsSection
                    Button { adopt() } label: {
                        Label("Diesen Grundriss nehmen", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Text("Für diesen Vorschlag gibt es keinen Grundriss zum Anpassen.").foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .navigationTitle("Anpassen")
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
        .alert("Gespeichert", isPresented: $adoptedShown) {
            Button("Zu Mein Haus") { returnRequested = true }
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

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Was soll anders werden? z. B. Küche nach Osten", text: $model.wish, axis: .vertical)
                .lineLimit(1...3)
                .textFieldStyle(.roundedBorder)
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

    private var recomputeButton: some View {
        Button(action: recompute) {
            Label("Neu berechnen", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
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
        model.start(project: project, context: context) { program, concept, envelope, layout, pinned, wish, brief in
            try await client.refine(program: program, concept: concept, envelope: envelope, layout: layout,
                                    pinned: pinned, wish: wish, brief: brief, provider: .standard)
        }
    }

    private func adopt() {
        guard let layout = model.currentLayout else { return }
        let name = PlanMapping.uniqueName(idea.title, in: project)
        _ = PlanMapping.makeVariant(
            from: layout, project: project, name: name,
            notes: "Idee: \(idea.title) – \(idea.idea)", context: context)
        try? context.save()
        adoptedMessage = "„\(name)“ steht jetzt unter „Meine Grundrisse“."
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
            }
            .contentShape(Rectangle())
            .onTapGesture { point in
                if let id = RefineModel.roomID(at: point, in: proxy.size, layout: layout, envelope: envelope) { onTap(id) }
            }
        }
        .aspectRatio(aspect, contentMode: .fit)
        .frame(maxWidth: .infinity)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel("Grundriss, Räume antippen zum Festhalten")
    }
}
