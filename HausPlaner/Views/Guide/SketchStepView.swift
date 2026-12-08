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
    @State private var selected: String?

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
        return SketchLogic.pruned(project.sketch, rooms: ground.rooms, rootID: ground.rootID, frontDoor: PlanMapping.frontDoor(for: project))
    }

    var body: some View {
        Form {
            StepHeader(question: "Wie sollen die Räume grob liegen?",
                       explanation: "Tippt einen Raum an und dann auf ein [+], um einen weiteren Raum dort anzudocken. So entsteht eine Skizze, an der sich die Vorschläge orientieren.")
            if let ground {
                let sketch = self.sketch
                let cells = SketchLogic.cells(sketch, rooms: ground.rooms, rootID: ground.rootID)
                let warnings = SketchLogic.warnings(cells: cells, rooms: ground.rooms, rootID: ground.rootID)
                let open = ground.rooms.filter { room in room.id != ground.rootID && !cells.contains { $0.roomID == room.id } }
                let current = cells.contains { $0.roomID == selected } ? (selected ?? ground.rootID) : ground.rootID
                canvasSection(ground: ground, sketch: sketch, cells: cells, warnings: warnings, open: open, current: current)
                actionSection(ground: ground, sketch: sketch, current: current)
                if !warnings.isEmpty { warningsSection(ground: ground, cells: cells, warnings: warnings) }
                openSection(open)
                if !sketch.docks.isEmpty {
                    Section {
                        Button("Alles zurücksetzen", role: .destructive) { confirmReset = true }
                            .frame(maxWidth: .infinity)
                    }
                    .listRowBackground(Color.clear)
                }
            } else {
                Section {
                    Text("Legt zuerst unter „Räume“ eine Diele an.")
                        .foregroundStyle(.secondary)
                }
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
        .alert("Das passt nicht", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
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
                               warnings: [String: String], open: [SketchRoomInfo], current: String) -> some View {
        let layout = CanvasLayout(cells: cells, width: canvasWidth, margin: Self.margin, maxHeight: Self.maxCanvasHeight)
        let names = Dictionary(ground.rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let entrance = project.entrancePlanSide
        let rootRect = cells.first(where: { $0.roomID == ground.rootID }).map(layout.rect)
        let door = entrance.flatMap { side in rootRect.map { Self.doorMark(side: side, rect: $0) } }
        let slots = Self.nudged(plusSlots(cells: cells, sketch: sketch, open: open, ground: ground, current: current),
                                layout: layout, cells: cells, obstacle: door?.captionFrame)
        return Section {
            ZStack(alignment: .topLeading) {
                ForEach(cells, id: \.roomID) { cell in
                    roomBox(cell, layout: layout, name: names[cell.roomID] ?? cell.roomID, warning: warnings[cell.roomID],
                            isSelected: cell.roomID == current, sketch: sketch)
                        .zIndex(cell.roomID == current ? 1 : 0)
                }
                if let door { doorView(door, side: entrance) }
                ForEach(slots) { placed in
                    plusButton(placed, names: names, sketch: sketch)
                }
            }
            .frame(width: canvasWidth, height: layout.height, alignment: .topLeading)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { canvasWidth = max(200, $0) }
            .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
            .listRowBackground(Color.clear)
        }
    }

    private func roomBox(_ cell: SketchCell, layout: CanvasLayout, name: String, warning: String?, isSelected: Bool,
                         sketch: Sketch) -> some View {
        let rect = layout.rect(cell)
        let step = sketch.sizeSteps[cell.roomID] ?? 0
        let tint: Color = warning == nil ? .accentColor : .orange
        let hit = CGSize(width: max(rect.width, Self.hitSize), height: max(rect.height, Self.hitSize))
        return Button { selected = cell.roomID } label: {
            ZStack {
                Rectangle().fill(tint.opacity(isSelected ? 0.34 : 0.14))
                Rectangle().strokeBorder(tint, lineWidth: isSelected ? 3.5 : 1.5)
                VStack(spacing: 1) {
                    Text(name)
                        .font(.caption.weight(isSelected ? .bold : .semibold))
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
            .frame(width: hit.width, height: hit.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .position(x: rect.midX, y: rect.midY)
        .accessibilityLabel(isSelected ? "\(name), ausgewählt" : "\(name), \(Self.sizeWord(step))")
        .accessibilityValue([isSelected ? Self.sizeWord(step) : nil, warning].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private static func sizeWord(_ step: Int) -> String { step < 0 ? "klein" : step > 0 ? "groß" : "normal groß" }

    private struct DoorMark {
        let center: CGPoint
        let size: CGSize
        let captionCenter: CGPoint
        /// Platz der Beschriftung, damit [+] nicht darauf landen.
        let captionFrame: CGRect
    }

    private static func doorMark(side: PlotSide, rect: CGRect) -> DoorMark {
        let thickness: CGFloat = 5
        let length = min(26, (side.isHorizontal ? rect.width : rect.height) * 0.5)
        let along = 0.2
        let center: CGPoint = switch side {
        case .top: CGPoint(x: rect.minX + rect.width * along, y: rect.minY)
        case .bottom: CGPoint(x: rect.minX + rect.width * along, y: rect.maxY)
        case .left: CGPoint(x: rect.minX, y: rect.minY + rect.height * along)
        case .right: CGPoint(x: rect.maxX, y: rect.minY + rect.height * along)
        }
        let out: CGFloat = 11
        let captionCenter: CGPoint = switch side {
        case .top: CGPoint(x: center.x, y: center.y - out)
        case .bottom: CGPoint(x: center.x, y: center.y + out)
        case .left: CGPoint(x: center.x - out, y: center.y)
        case .right: CGPoint(x: center.x + out, y: center.y)
        }
        let captionSize = side.isHorizontal ? CGSize(width: 44, height: 14) : CGSize(width: 14, height: 44)
        return DoorMark(center: center,
                        size: side.isHorizontal ? CGSize(width: length, height: thickness) : CGSize(width: thickness, height: length),
                        captionCenter: captionCenter,
                        captionFrame: CGRect(x: captionCenter.x - captionSize.width / 2, y: captionCenter.y - captionSize.height / 2,
                                             width: captionSize.width, height: captionSize.height))
    }

    @ViewBuilder
    private func doorView(_ door: DoorMark, side: PlotSide?) -> some View {
        Capsule().fill(Color.primary)
            .frame(width: door.size.width, height: door.size.height)
            .position(door.center)
            .accessibilityHidden(true)
        Text("Haustür")
            .font(.caption2)
            .foregroundStyle(Color.secondary)
            .fixedSize()
            .rotationEffect(side?.isHorizontal == false ? .degrees(-90) : .zero)
            .position(door.captionCenter)
            .accessibilityLabel("Haustür \(side?.drawingLabel ?? "") an der Diele")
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

    /// Ein [+] mit fester Lage in Punkten (nach dem Auseinanderrücken).
    private struct PlacedPlus: Identifiable {
        let slot: PlusSlot
        var center: CGPoint
        var id: String { slot.id }
    }

    /// [+] nur für den gewählten Raum.
    private func plusSlots(cells: [SketchCell], sketch: Sketch, open: [SketchRoomInfo],
                           ground: (rootID: String, rooms: [SketchRoomInfo]), current: String) -> [PlusSlot] {
        guard !open.isEmpty, let parent = cells.first(where: { $0.roomID == current }) else { return [] }
        var slots: [PlusSlot] = []
        for side in [SketchSide.top, .right, .bottom, .left] {
            let candidates = open.filter {
                SketchLogic.canDock($0.id, to: parent.roomID, side: side, in: sketch, rooms: ground.rooms, rootID: ground.rootID,
                                    frontDoor: PlanMapping.frontDoor(for: project))
            }
            guard let first = candidates.first else { continue }
            var trial = sketch
            trial.docks.append(SketchDock(roomID: first.id, parentID: parent.roomID, side: side))
            guard let landed = SketchLogic.cells(trial, rooms: ground.rooms, rootID: ground.rootID).first(where: { $0.roomID == first.id }) else { continue }
            let anchor = Self.edgeMiddle(parent: parent, child: landed, side: side)
            slots.append(PlusSlot(parentID: parent.roomID, side: side, candidates: candidates, anchorX: anchor.x, anchorY: anchor.y))
        }
        return slots
    }

    /// Mittelpunkte in Punkten; überlappen sich zwei Trefferflächen (oder eine mit der Haustür-Beschriftung),
    /// rutscht das spätere [+] an seiner Seite entlang.
    private static func nudged(_ slots: [PlusSlot], layout: CanvasLayout, cells: [SketchCell], obstacle: CGRect?) -> [PlacedPlus] {
        let push = plusSize / 2 - 3
        var placed: [PlacedPlus] = slots.map { slot in
            let edge = layout.point(x: slot.anchorX, y: slot.anchorY)
            let center: CGPoint = switch slot.side {
            case .top: CGPoint(x: edge.x, y: edge.y - push)
            case .bottom: CGPoint(x: edge.x, y: edge.y + push)
            case .left: CGPoint(x: edge.x - push, y: edge.y)
            case .right: CGPoint(x: edge.x + push, y: edge.y)
            }
            return PlacedPlus(slot: slot, center: center)
        }
        func hit(_ p: CGPoint) -> CGRect { CGRect(x: p.x - hitSize / 2, y: p.y - hitSize / 2, width: hitSize, height: hitSize) }
        guard let parent = cells.first(where: { $0.roomID == slots.first?.parentID }) else { return placed }
        let box = layout.rect(parent)
        for index in placed.indices {
            let horizontal = placed[index].slot.side == .top || placed[index].slot.side == .bottom
            // Verschiebbarer Bereich entlang der Seite: die Kante des Elternraums, mindestens die Mitte.
            let range = horizontal ? (box.minX + 8)...max(box.minX + 8, box.maxX - 8) : (box.minY + 8)...max(box.minY + 8, box.maxY - 8)
            var others: [CGRect] = placed[..<index].map { hit($0.center) }
            if let obstacle { others.append(obstacle) }
            func clear(_ p: CGPoint) -> Bool { !others.contains { $0.intersects(hit(p)) } }
            if clear(placed[index].center) { continue }
            var candidates: [CGPoint] = []
            for other in others {
                for delta in [-hitSize, hitSize] {
                    var p = placed[index].center
                    if horizontal { p.x = (delta < 0 ? other.minX : other.maxX) + delta / 2 } else { p.y = (delta < 0 ? other.minY : other.maxY) + delta / 2 }
                    candidates.append(p)
                }
            }
            let ok = candidates.filter { clear($0) && range.contains(horizontal ? $0.x : $0.y) }
            let from = placed[index].center
            if let best = ok.min(by: { hypot($0.x - from.x, $0.y - from.y) < hypot($1.x - from.x, $1.y - from.y) }) {
                placed[index].center = best
            }
        }
        return placed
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

    private func plusButton(_ placed: PlacedPlus, names: [String: String], sketch: Sketch) -> some View {
        let slot = placed.slot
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
        .position(placed.center)
        .zIndex(2)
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

    private func actionSection(ground: (rootID: String, rooms: [SketchRoomInfo]), sketch: Sketch, current: String) -> some View {
        let name = ground.rooms.first { $0.id == current }?.name ?? current
        let step = sketch.sizeSteps[current] ?? 0
        return Section {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(name).font(.headline)
                    Spacer()
                    Text(step < 0 ? "klein" : step > 0 ? "groß" : "normal")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 8) {
                    Button("Kleiner") { setStep(step - 1, for: current, ground: ground) }
                        .disabled(step <= -1)
                        .accessibilityLabel("\(name) kleiner machen")
                    Button("Größer") { setStep(step + 1, for: current, ground: ground) }
                        .disabled(step >= 1)
                        .accessibilityLabel("\(name) größer machen")
                    if current != ground.rootID {
                        Button("Entfernen", role: .destructive) { askRemove(current, ground: ground, sketch: sketch) }
                            .accessibilityLabel("\(name) entfernen")
                    }
                }
                .buttonStyle(.bordered)
                .frame(minHeight: Self.hitSize)
            }
            .padding(.vertical, 2)
        } header: {
            Text("Gewählter Raum")
        }
    }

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
        selected = roomID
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
        selected = nil
    }

    /// Ändert die Größenstufe, wenn danach noch alle gelegten Räume passen.
    private func setStep(_ step: Int, for roomID: String, ground: (rootID: String, rooms: [SketchRoomInfo])) {
        let current = sketch
        var new = current
        new.sizeSteps[roomID] = step == 0 ? nil : max(-1, min(1, step))
        let before = SketchLogic.cells(current, rooms: ground.rooms, rootID: ground.rootID).count
        let after = SketchLogic.cells(new, rooms: ground.rooms, rootID: ground.rootID).count
        guard after >= before else {
            notice = "In dieser Größe passt der Raum hier nicht mehr hin."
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
