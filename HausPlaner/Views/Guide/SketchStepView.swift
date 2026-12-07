import SwiftData
import SwiftUI

/// Schritt „Skizze“: die Erdgeschoss-Räume grob anordnen, indem man sie an andere andockt (nur tippen).
struct SketchStepView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    /// Gesetzt, wenn die Skizze vor dem Erstellen der Vorschläge angeboten wird: zeigt „Vorschläge erstellen“.
    var onGenerate: (() -> Void)?

    @State private var canvasWidth: CGFloat = 320
    @State private var pendingRemoval: PendingRemoval?
    @State private var confirmReset = false
    @State private var notice: String?

    private struct PendingRemoval: Identifiable {
        let id: String
        let dependantNames: [String]
    }

    /// Platz um die Zeichnung für die [+] (Kreis 26 pt, Trefferfläche 44 pt).
    private static let margin: CGFloat = 32
    private static let maxCanvasHeight: CGFloat = 420
    private static let plusSize: CGFloat = 26
    private static let hitSize: CGFloat = 44

    // MARK: Daten

    private var ground: (rootID: String, rooms: [SketchRoomInfo])? { PlanMapping.groundSketchRooms(for: project) }

    private var sketch: Sketch {
        guard let ground else { return project.sketch }
        return SketchLogic.pruned(project.sketch, rooms: ground.rooms, rootID: ground.rootID)
    }

    var body: some View {
        Form {
            StepHeader(question: "Wie sollen die Räume grob liegen?",
                       explanation: "Tippt auf ein [+] und wählt einen Raum – er dockt dort an. So entsteht eine Skizze, an der sich die Vorschläge orientieren.")
            if let ground {
                let sketch = self.sketch
                let cells = SketchLogic.cells(sketch, rooms: ground.rooms, rootID: ground.rootID)
                let warnings = SketchLogic.warnings(cells: cells, rooms: ground.rooms, rootID: ground.rootID)
                let open = ground.rooms.filter { room in room.id != ground.rootID && !cells.contains { $0.roomID == room.id } }
                canvasSection(ground: ground, sketch: sketch, cells: cells, warnings: warnings, open: open)
                if !warnings.isEmpty { warningsSection(ground: ground, cells: cells, warnings: warnings) }
                openSection(open)
            } else {
                Section {
                    Text("Legt zuerst unter „Räume“ eine Diele an.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Alles zurücksetzen") { confirmReset = true }
                    .disabled(sketch.docks.isEmpty && sketch.sizeSteps.isEmpty)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let onGenerate {
                Button(action: onGenerate) {
                    Label("Vorschläge erstellen", systemImage: "wand.and.stars")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(.bar)
            }
        }
        .onAppear(perform: pruneStored)
        .confirmationDialog("Alles zurücksetzen?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Alles zurücksetzen", role: .destructive) { store(Sketch()) }
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text("Alle gelegten Räume und Größenänderungen der Skizze werden entfernt. Euer Raumprogramm bleibt unverändert.")
        }
        .alert(removalTitle, isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } })) {
            Button("Entfernen", role: .destructive) {
                if let pendingRemoval { remove(pendingRemoval.id) }
                pendingRemoval = nil
            }
            Button("Abbrechen", role: .cancel) { pendingRemoval = nil }
        }
        .alert("Das geht nicht", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(notice ?? "")
        }
    }

    private var removalTitle: String {
        guard let pendingRemoval else { return "" }
        return "Auch entfernen: \(pendingRemoval.dependantNames.joined(separator: ", "))?"
    }

    // MARK: Zeichenfläche

    private func canvasSection(ground: (rootID: String, rooms: [SketchRoomInfo]), sketch: Sketch, cells: [SketchCell],
                               warnings: [String: String], open: [SketchRoomInfo]) -> some View {
        let layout = CanvasLayout(cells: cells, width: canvasWidth, margin: Self.margin, maxHeight: Self.maxCanvasHeight)
        let names = Dictionary(ground.rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let entrance = project.entrancePlanSide
        return Section {
            ZStack(alignment: .topLeading) {
                ForEach(cells, id: \.roomID) { cell in
                    roomBox(cell, layout: layout, name: names[cell.roomID] ?? cell.roomID, isRoot: cell.roomID == ground.rootID,
                            warning: warnings[cell.roomID], sketch: sketch, ground: ground)
                }
                if let entrance, let root = cells.first(where: { $0.roomID == ground.rootID }) {
                    doorMark(side: entrance, rect: layout.rect(root))
                }
                ForEach(plusSlots(cells: cells, sketch: sketch, open: open, ground: ground)) { slot in
                    plusButton(slot, layout: layout, names: names, sketch: sketch)
                }
            }
            .frame(width: canvasWidth, height: layout.height, alignment: .topLeading)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { canvasWidth = max(200, $0) }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
            if entrance != nil {
                Label("Haustür", systemImage: "door.left.hand.closed")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .listRowBackground(Color.clear)
            }
        }
    }

    private func roomBox(_ cell: SketchCell, layout: CanvasLayout, name: String, isRoot: Bool, warning: String?,
                         sketch: Sketch, ground: (rootID: String, rooms: [SketchRoomInfo])) -> some View {
        let rect = layout.rect(cell)
        let step = sketch.sizeSteps[cell.roomID] ?? 0
        let sizeWord = step < 0 ? "klein" : step > 0 ? "groß" : "normal groß"
        let tint: Color = warning == nil ? .accentColor : .orange
        return Menu {
            Button("Größer", systemImage: "plus.magnifyingglass") { setStep(step + 1, for: cell.roomID, ground: ground) }
                .disabled(step >= 1)
            Button("Kleiner", systemImage: "minus.magnifyingglass") { setStep(step - 1, for: cell.roomID, ground: ground) }
                .disabled(step <= -1)
            if !isRoot {
                Button("Entfernen", systemImage: "trash", role: .destructive) { askRemove(cell.roomID, ground: ground, sketch: sketch) }
            }
        } label: {
            ZStack {
                Rectangle()
                    .fill(tint.opacity(isRoot ? 0.28 : 0.16))
                Rectangle()
                    .strokeBorder(tint, lineWidth: warning == nil ? 1.5 : 2.5)
                VStack(spacing: 1) {
                    Text(name)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    if step != 0 {
                        Text(step < 0 ? "kleiner" : "größer")
                            .font(.caption2)
                            .foregroundStyle(Color.secondary)
                    }
                }
                .padding(3)
            }
            .overlay(alignment: .topTrailing) {
                if warning != nil {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .background(Circle().fill(Color(.systemBackground)).padding(2))
                        .offset(x: 7, y: -7)
                }
            }
            .frame(width: rect.width, height: rect.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityLabel("\(name), \(sizeWord)")
        .accessibilityValue(warning ?? "")
        .accessibilityHint("Größe ändern\(isRoot ? "" : " oder entfernen")")
    }

    private func doorMark(side: PlotSide, rect: CGRect) -> some View {
        let thickness: CGFloat = 5, length: CGFloat = min(26, (side.isHorizontal ? rect.width : rect.height) * 0.6)
        let center: CGPoint = switch side {
        case .top: CGPoint(x: rect.minX + rect.width * 0.22, y: rect.minY)
        case .bottom: CGPoint(x: rect.minX + rect.width * 0.22, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.22)
        case .right: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.22)
        }
        return Capsule()
            .fill(Color.primary)
            .frame(width: side.isHorizontal ? length : thickness, height: side.isHorizontal ? thickness : length)
            .position(center)
            .accessibilityLabel("Haustür \(side.drawingLabel) an der Diele")
    }

    // MARK: [+]

    private struct PlusSlot: Identifiable {
        let parentID: String
        let side: SketchSide
        let candidates: [SketchRoomInfo]
        /// Mitte der Kante, an der der erste Kandidat andocken würde (Millimeter).
        let anchorX, anchorY: Double
        var id: String { "\(parentID)-\(side.rawValue)" }
    }

    private func plusSlots(cells: [SketchCell], sketch: Sketch, open: [SketchRoomInfo],
                           ground: (rootID: String, rooms: [SketchRoomInfo])) -> [PlusSlot] {
        guard !open.isEmpty else { return [] }
        var slots: [PlusSlot] = []
        for parent in cells {
            for side in [SketchSide.top, .right, .bottom, .left] {
                let candidates = open.filter {
                    SketchLogic.canDock($0.id, to: parent.roomID, side: side, in: sketch, rooms: ground.rooms, rootID: ground.rootID)
                }
                guard let first = candidates.first else { continue }
                var trial = sketch
                trial.docks.append(SketchDock(roomID: first.id, parentID: parent.roomID, side: side))
                guard let landed = SketchLogic.cells(trial, rooms: ground.rooms, rootID: ground.rootID).first(where: { $0.roomID == first.id }) else { continue }
                let anchor = Self.edgeMiddle(parent: parent, child: landed, side: side)
                slots.append(PlusSlot(parentID: parent.roomID, side: side, candidates: candidates, anchorX: anchor.x, anchorY: anchor.y))
            }
        }
        return slots
    }

    /// Mitte des Kantenstücks, an dem Kind und Elternraum aneinanderstoßen.
    private static func edgeMiddle(parent: SketchCell, child: SketchCell, side: SketchSide) -> (x: Double, y: Double) {
        switch side {
        case .top, .bottom:
            let from = max(parent.x, child.x), to = min(parent.x + parent.width, child.x + child.width)
            return (Double(from + to) / 2, Double(side == .top ? parent.y : parent.y + parent.depth))
        case .left, .right:
            let from = max(parent.y, child.y), to = min(parent.y + parent.depth, child.y + child.depth)
            return (Double(side == .left ? parent.x : parent.x + parent.width), Double(from + to) / 2)
        }
    }

    private func plusButton(_ slot: PlusSlot, layout: CanvasLayout, names: [String: String], sketch: Sketch) -> some View {
        let edge = layout.point(x: slot.anchorX, y: slot.anchorY)
        let push = Self.plusSize / 2 - 3
        let center: CGPoint = switch slot.side {
        case .top: CGPoint(x: edge.x, y: edge.y - push)
        case .bottom: CGPoint(x: edge.x, y: edge.y + push)
        case .left: CGPoint(x: edge.x - push, y: edge.y)
        case .right: CGPoint(x: edge.x + push, y: edge.y)
        }
        let parentName = names[slot.parentID] ?? slot.parentID
        return Menu {
            Section("Noch offen") {
                ForEach(slot.candidates, id: \.id) { room in
                    Button(room.name) { dock(room.id, to: slot.parentID, side: slot.side, sketch: sketch) }
                }
            }
        } label: {
            ZStack {
                Circle().fill(Color(.systemBackground))
                Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
                Image(systemName: "plus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: Self.plusSize, height: Self.plusSize)
            .frame(width: Self.hitSize, height: Self.hitSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(center)
        .accessibilityLabel("Raum \(Self.sideWord(slot.side)) an \(parentName) andocken")
    }

    private static func sideWord(_ side: SketchSide) -> String {
        switch side {
        case .top: "oben"
        case .right: "rechts"
        case .bottom: "unten"
        case .left: "links"
        }
    }

    // MARK: Listen unter der Zeichnung

    private func warningsSection(ground: (rootID: String, rooms: [SketchRoomInfo]), cells: [SketchCell], warnings: [String: String]) -> some View {
        Section {
            ForEach(cells.filter { warnings[$0.roomID] != nil }, id: \.roomID) { cell in
                let name = ground.rooms.first { $0.id == cell.roomID }?.name ?? cell.roomID
                Label {
                    Text("\(name): \(warnings[cell.roomID] ?? "")")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            Text("Hinweise")
        }
    }

    private func openSection(_ open: [SketchRoomInfo]) -> some View {
        Section {
            if open.isEmpty {
                Text("Alle Räume des Erdgeschosses liegen.").foregroundStyle(.secondary)
            } else {
                ForEach(open, id: \.id) { room in
                    HStack {
                        Text(room.name)
                        Spacer()
                        Text("\(PromptBuilder.format(room.area)) m²").foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } header: {
            Text("Noch offen")
        } footer: {
            Text("Freiwillig. Räume, die ihr nicht legt, verteilt die App selbst.")
        }
    }

    // MARK: Ändern

    private func pruneStored() {
        guard ground != nil, project.sketchData != nil else { return }
        let pruned = sketch
        if pruned != project.sketch { store(pruned) }
    }

    private func store(_ new: Sketch) {
        project.sketch = new
        if !(project.ideas ?? []).isEmpty { project.proposalsOutdated = true }
        try? context.save()
    }

    private func dock(_ roomID: String, to parentID: String, side: SketchSide, sketch: Sketch) {
        var new = SketchLogic.removing(roomID, from: sketch)
        new.docks.append(SketchDock(roomID: roomID, parentID: parentID, side: side))
        store(new)
    }

    private func askRemove(_ roomID: String, ground: (rootID: String, rooms: [SketchRoomInfo]), sketch: Sketch) {
        let names = Dictionary(ground.rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let dependants = SketchLogic.dependants(of: roomID, in: sketch).compactMap { names[$0] }
        if dependants.isEmpty {
            remove(roomID)
        } else {
            pendingRemoval = PendingRemoval(id: roomID, dependantNames: dependants)
        }
    }

    private func remove(_ roomID: String) {
        var new = SketchLogic.removing(roomID, from: sketch)
        for gone in [roomID] + SketchLogic.dependants(of: roomID, in: sketch) { new.sizeSteps[gone] = nil }
        store(new)
    }

    /// Ändert die Größenstufe, wenn danach noch alle gelegten Räume passen.
    private func setStep(_ step: Int, for roomID: String, ground: (rootID: String, rooms: [SketchRoomInfo])) {
        let current = sketch
        var new = current
        new.sizeSteps[roomID] = step == 0 ? nil : max(-1, min(1, step))
        let before = SketchLogic.cells(current, rooms: ground.rooms, rootID: ground.rootID).count
        let after = SketchLogic.cells(new, rooms: ground.rooms, rootID: ground.rootID).count
        guard after >= before else {
            notice = "Dann würde ein anderer Raum der Skizze nicht mehr passen. Entfernt zuerst einen Raum oder wählt eine andere Größe."
            return
        }
        store(new)
    }
}

/// Umrechnung der Skizzen-Millimeter in Punkte, eingepasst in Breite und Höchsthöhe.
private struct CanvasLayout {
    let scale: CGFloat
    let originX: CGFloat
    let originY: CGFloat
    let height: CGFloat

    init(cells: [SketchCell], width: CGFloat, margin: CGFloat, maxHeight: CGFloat) {
        let minX = cells.map(\.x).min() ?? 0, minY = cells.map(\.y).min() ?? 0
        let spanX = max(1, (cells.map { $0.x + $0.width }.max() ?? 1) - minX)
        let spanY = max(1, (cells.map { $0.y + $0.depth }.max() ?? 1) - minY)
        let fit = min((width - 2 * margin) / CGFloat(spanX), (maxHeight - 2 * margin) / CGFloat(spanY))
        scale = max(0.001, min(fit, 0.035))
        originX = margin + (width - 2 * margin - CGFloat(spanX) * scale) / 2 - CGFloat(minX) * scale
        originY = margin - CGFloat(minY) * scale
        height = CGFloat(spanY) * scale + 2 * margin
    }

    func point(x: Double, y: Double) -> CGPoint {
        CGPoint(x: originX + CGFloat(x) * scale, y: originY + CGFloat(y) * scale)
    }

    func rect(_ cell: SketchCell) -> CGRect {
        CGRect(x: originX + CGFloat(cell.x) * scale, y: originY + CGFloat(cell.y) * scale,
               width: CGFloat(cell.width) * scale, height: CGFloat(cell.depth) * scale)
    }
}

/// Die Skizze als eigenes Blatt, wenn sie vor dem Erstellen der Vorschläge angeboten wird.
struct SketchOfferSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var project: Project
    let onGenerate: () -> Void

    var body: some View {
        NavigationStack {
            SketchStepView(project: project, onGenerate: onGenerate)
            .navigationTitle("Skizze")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
        }
    }
}
