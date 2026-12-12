import UIKit
import SwiftData
import SwiftUI

/// Editor für einen Entwurf: Grundstück, Garten und Haus in einem Bild.
struct VariantEditorView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    @Bindable var variant: Variant

    @State private var editor: PlanEditor?
    @State private var floor = 0
    @State private var pointsPerMeter: CGFloat = 24
    @State private var zoomBase: CGFloat = 24
    @State private var viewport: CGSize = .zero
    @State private var didFit = false
    @State private var scrollPosition = ScrollPosition()
    @State private var editingRoom: Room?
    @State private var editingArea: OutdoorArea?
    @State private var showAI = false
    @State private var isChecking = false
    @State private var checkReport: PlanReport?
    @State private var checkNames: [String: String] = [:]
    @State private var checkNotes: [String] = []
    @State private var showReport = false
    @State private var flaggedIDs: Set<String> = []
    @State private var bannerReport: PlanReport?
    @State private var checkError: String?
    @State private var checkTitle = "Prüfung fehlgeschlagen"
    @State private var mode: PlanEditMode = .rooms
    @State private var editingOpening: Opening?
    @State private var plannerHints: (unreachable: [String], withoutWindow: [String]) = ([], [])
    @State private var confirmRegenerate = false
    @State private var askRename = false
    @State private var renameText = ""
    @State private var notice: String?
    @State private var showGarden = false
    @State private var show3D = false
    /// Grundriss als 3D-Modell statt als Zeichnung.
    @State private var in3D = false
    @State private var sharedPlan: SharedFile?
    @State private var hintExpanded = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("showFurniture") private var showFurniture = true

    /// Rand um das Grundstück im Bild (Punkte).
    private static let pad: CGFloat = 40
    private static let zoomRange: ClosedRange<CGFloat> = 6...120

    var body: some View {
        VStack(spacing: 0) {
            if let bannerReport {
                let failed = ReportSummary(bannerReport).failed > 0
                // Antippen zeigt, was genau nicht passt.
                Button { showReport = checkReport != nil } label: {
                    HStack(spacing: 6) {
                        Label(ReportSummary.bannerText(bannerReport),
                              systemImage: failed ? "xmark.octagon.fill" : "checkmark.seal.fill")
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                    .font(.footnote.bold())
                    .foregroundStyle(failed ? .red : .green)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(.bar)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Zeigt die Prüfung")
            }
            OpeningHintBar(lines: OpeningEditing.hintLines(
                unreachable: plannerHints.unreachable,
                withoutWindow: plannerHints.withoutWindow,
                detached: variant.detachedOpenings(floor: floor).count))
            editBar
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    if let editor {
                        FloorPlanCanvas(
                            editor: editor,
                            floor: floor,
                            pointsPerMeter: pointsPerMeter,
                            flaggedRoomIDs: flaggedIDs,
                            mode: mode,
                            showFurniture: showFurniture,
                            onSelectOpening: { opening in
                                editor.begin()
                                editingOpening = opening
                            }
                        )
                        .padding(Self.pad)
                        // Kleiner als der Bildschirm: mittig zeigen.
                        .frame(minWidth: geo.size.width, minHeight: geo.size.height)
                    }
                }
                .scrollPosition($scrollPosition)
                .defaultScrollAnchor(.topLeading)
                .background(Color(.secondarySystemBackground))
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { value in
                            pointsPerMeter = min(max(zoomBase * value.magnification, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
                        }
                        .onEnded { _ in zoomBase = pointsPerMeter }
                )
                .overlay(alignment: .topLeading) { undoControls }
                .overlay(alignment: .topTrailing) { zoomControls }
                .overlay(alignment: .bottom) { noticeBanner }
                .onAppear {
                    viewport = geo.size
                    if !didFit {
                        didFit = true
                        // Mit Grundriss gleich nah ans Haus: Auf dem ganzen Grundstück sind die Räume zu klein zum Lesen.
                        if (variant.rooms ?? []).isEmpty {
                            showPlot()
                        } else {
                            showHouse()
                            // Beim ersten Erscheinen ist das Bild noch nicht in der neuen Größe ausgelegt;
                            // danach noch einmal mittig auf das Haus rollen.
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showHouse() }
                        }
                    }
                }
                .onChange(of: geo.size) { _, new in viewport = new }
                // Die Zeichnung bleibt darunter liegen: Beim Zurückschalten stehen Ausschnitt und Zoom wie vorher.
                .overlay {
                    if in3D {
                        FloorPlan3DView(project: project, variant: variant, floor: floor, showFurniture: showFurniture)
                    }
                }
            }

            if let editor, let selection = editor.selection, mode == .rooms, !in3D {
                SelectionBar(editor: editor, selection: selection,
                             onMore: { openInspector(selection) }, onNotice: show)
            } else {
                actionBar
            }
            CostBar(project: project, variant: variant)
        }
        .navigationTitle(variant.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Ein Haus auf einer Ebene braucht keinen Umschalter fürs Obergeschoss.
            if hasUpperStorey {
                ToolbarItem(placement: .principal) {
                    Picker("Geschoss", selection: $floor) {
                        Text("EG").tag(0)
                        Text("OG").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Picker("Darstellung", selection: $in3D) {
                    Text("2D").tag(false)
                    Text("3D").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 96)
            }
        }
        .navigationDestination(isPresented: $showGarden) {
            GardenConceptsView(project: project, variant: variant)
        }
        .navigationDestination(isPresented: $show3D) {
            House3DView(project: project, variant: variant)
        }
        .sheet(item: $sharedPlan) { ShareSheet(url: $0.url) }
        // Mit sehr großer Schrift bliebe vom Plan kaum etwas übrig: Die Leisten wachsen nur bis zu einer festen Größe,
        // der Plan selbst lässt sich mit zwei Fingern beliebig vergrößern.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .alert("Entwurf umbenennen", isPresented: $askRename) {
            TextField("Name", text: $renameText)
            Button("Sichern") {
                let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { variant.name = name }
            }
            Button("Abbrechen", role: .cancel) {}
        }
        .confirmationDialog("Türen & Fenster neu setzen", isPresented: $confirmRegenerate, titleVisibility: .visible) {
            Button("Neu setzen", role: .destructive) { editor?.regenerateOpenings() }
        } message: {
            Text("Ersetzt alle Türen und Fenster dieses Grundrisses.")
        }
        .sheet(item: $editingOpening, onDismiss: { editor?.end() }) { opening in
            OpeningInspector(opening: opening, walls: WallBuilder.walls(rooms: variant.planRooms(floor: opening.floor)))
        }
        .onAppear {
            if editor == nil { editor = PlanEditor(project: project, variant: variant, context: context) }
            generateOpeningsIfNeeded()
            updateHints()
        }
        .onChange(of: floor) { _, _ in
            editor?.selection = nil
            updateHints()
        }
        .onChange(of: mode) { _, _ in editor?.selection = nil }
        .onChange(of: in3D) { _, _ in editor?.selection = nil }
        .sheet(item: $editingRoom, onDismiss: { editor?.end() }) { RoomInspector(room: $0) }
        .sheet(item: $editingArea, onDismiss: { editor?.end() }) { OutdoorInspector(area: $0) }
        .onChange(of: roomFingerprint) { _, _ in
            clearCheck()
            updateHints()
        }
        .sheet(isPresented: $showReport) {
            NavigationStack {
                if let checkReport {
                    ReportView(report: checkReport, roomNames: checkNames, extraNotes: checkNotes)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Fertig") { showReport = false }
                            }
                        }
                }
            }
        }
        .alert(checkTitle, isPresented: Binding(get: { checkError != nil }, set: { if !$0 { checkError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(checkError ?? "")
        }
        // Ein übernommener KI-Entwurf löscht die Öffnungen; nach dem Schließen neu setzen.
        .sheet(isPresented: $showAI, onDismiss: {
            generateOpeningsIfNeeded()
            updateHints()
            editor?.end()
        }) {
            AIExchangeView(project: project, variant: variant)
        }
    }

    // MARK: Zoom

    /// Ganzes Grundstück zeigen.
    private func showPlot() {
        guard viewport.width > 0, project.plotWidth > 0, project.plotDepth > 0 else { return }
        let fit = min((viewport.width - 2 * Self.pad) / project.plotWidth, (viewport.height - 2 * Self.pad) / project.plotDepth)
        setZoom(fit)
        scrollPosition.scrollTo(point: .zero)
    }

    /// Nah ans Haus: Grundriss mit Türen, Fenstern und Möbeln.
    private func showHouse() {
        let rects = (variant.rooms ?? []).filter { $0.floor == floor }.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.depth) }
        guard viewport.width > 0, let house = HouseEditing.bounds(rects)?.insetBy(dx: -1.5, dy: -1.5) else { return showPlot() }
        setZoom(min(viewport.width / house.width, viewport.height / house.height))
        let scale = pointsPerMeter
        // Ist das Bild schmaler als der Bildschirm, steht es mittig – das zählt beim Rollen mit.
        let slackX = max(0, viewport.width - (project.plotWidth * scale + 2 * Self.pad)) / 2
        let slackY = max(0, viewport.height - (project.plotDepth * scale + 2 * Self.pad)) / 2
        let target = CGPoint(x: max(0, slackX + Self.pad + house.midX * scale - viewport.width / 2),
                             y: max(0, slackY + Self.pad + house.midY * scale - viewport.height / 2))
        DispatchQueue.main.async { scrollPosition.scrollTo(point: target) }
    }

    private func setZoom(_ value: CGFloat) {
        pointsPerMeter = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        zoomBase = pointsPerMeter
    }

    private var zoomControls: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 0) {
                Button("Grundstück") { showPlot() }
                    .padding(.horizontal, 10).frame(height: 32)
                Divider().frame(height: 18)
                Button("Haus") { showHouse() }
                    .padding(.horizontal, 10).frame(height: 32)
            }
            .font(.footnote.weight(.semibold))
            .background(.regularMaterial, in: Capsule())
            HStack(spacing: 0) {
                Button { setZoom(pointsPerMeter / 1.3) } label: {
                    Image(systemName: "minus").frame(width: 36, height: 32)
                }
                .accessibilityLabel("Kleiner")
                Divider().frame(height: 18)
                Button { setZoom(pointsPerMeter * 1.3) } label: {
                    Image(systemName: "plus").frame(width: 36, height: 32)
                }
                .accessibilityLabel("Größer")
            }
            .background(.regularMaterial, in: Capsule())
        }
        .padding(8)
    }

    private var undoControls: some View {
        HStack(spacing: 0) {
            Button { editor?.undo() } label: {
                Image(systemName: "arrow.uturn.backward").frame(width: 40, height: 32)
            }
            .disabled(!(editor?.undoStack.canUndo ?? false))
            .accessibilityLabel("Rückgängig")
            Divider().frame(height: 18)
            Button { editor?.redo() } label: {
                Image(systemName: "arrow.uturn.forward").frame(width: 40, height: 32)
            }
            .disabled(!(editor?.undoStack.canRedo ?? false))
            .accessibilityLabel("Wiederholen")
        }
        .background(.regularMaterial, in: Capsule())
        .padding(8)
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice {
            Text(notice)
                .font(.footnote)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 10)
                .transition(.opacity)
        }
    }

    /// Kurzer Hinweis unten im Bild, verschwindet von selbst.
    private func show(_ text: String) {
        withAnimation { notice = text }
        Task {
            try? await Task.sleep(for: .seconds(3))
            if notice == text { withAnimation { notice = nil } }
        }
    }

    private func openInspector(_ selection: PlanSelection) {
        editor?.begin()
        switch selection {
        case .room(let room): editingRoom = room
        case .area(let area): editingArea = area
        }
    }

    /// Billiger Fingerabdruck der Räume: ändert sich er, sind Prüfmarkierungen veraltet.
    /// Enthält auch einen Hash des Raumprogramms, damit Markierungen bei dessen Änderung verschwinden.
    private var roomFingerprint: [String] {
        (variant.rooms ?? []).map { "\($0.programID ?? "-")|\($0.x)|\($0.y)|\($0.width)|\($0.depth)|\($0.floor)" }.sorted()
            + ["programm:\(programHash)"]
    }

    private var programHash: Int {
        var hasher = Hasher()
        for r in project.sortedProgramRooms {
            hasher.combine(r.roomID); hasher.combine(r.targetArea); hasher.combine(r.tolerancePercent)
            hasher.combine(r.minWidth); hasher.combine(r.isRequired); hasher.combine(r.storey)
        }
        for r in (project.programRelations ?? []).sorted(by: { ($0.fromID, $0.toID, $0.typeRaw) < ($1.fromID, $1.toID, $1.typeRaw) }) {
            hasher.combine(r.fromID); hasher.combine(r.toID); hasher.combine(r.typeRaw); hasher.combine(r.isRequired)
        }
        return hasher.finalize()
    }

    /// Leiste über dem Plan: Was wird bearbeitet, mit einer Hilfezeile.
    private var editBar: some View {
        VStack(spacing: 4) {
            if in3D {
                Text("So sieht euer Grundriss in 3D aus. Geändert wird in 2D – oben umschalten.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            } else {
            Picker("Bearbeiten", selection: $mode) {
                Text("Räume & Garten").tag(PlanEditMode.rooms)
                Text("Türen & Fenster").tag(PlanEditMode.openings)
            }
            .pickerStyle(.segmented)
            // Bei großer Schrift nimmt die Hilfe dem Plan zu viel Platz weg: dann erst auf Antippen.
            if typeSize < .xLarge || hintExpanded {
                Text(mode == .rooms
                     ? "Wand ziehen ändert die Größe. Raum gedrückt halten und ziehen tauscht. Antippen zeigt mehr."
                     : "Wand antippen für eine neue Tür oder ein neues Fenster.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            } else {
                Button("So geht’s", systemImage: "questionmark.circle") { hintExpanded = true }
                    .font(.caption)
            }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
    }

    /// Beschriftete Leiste unter dem Plan: Prüfen, Hinzufügen, Möbel, Mehr.
    private var actionBar: some View {
        HStack(alignment: .top, spacing: 0) {
            Button {
                runCheck()
            } label: {
                if isChecking {
                    VStack(spacing: 3) {
                        ProgressView().frame(height: 22)
                        Text("Prüfen").font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                } else {
                    barLabel("Prüfen", "checkmark.seal")
                }
            }
            .disabled(isChecking)
            addMenu
            Button {
                showFurniture.toggle()
            } label: {
                barLabel("Möbel", showFurniture ? "sofa.fill" : "sofa")
            }
            .accessibilityValue(showFurniture ? "an" : "aus")
            Menu {
                Button("Mit KI ändern", systemImage: "sparkles") {
                    editor?.begin()
                    showAI = true
                }
                Button("Ganzes Haus mit Dach in 3D", systemImage: "house") { show3D = true }
                    .disabled((variant.rooms ?? []).isEmpty)
                Button("Als PDF teilen", systemImage: "square.and.arrow.up") {
                    if let url = PlanExport.pdf(project: project, variant: variant) { sharedPlan = SharedFile(url: url) }
                }
                .disabled((variant.rooms ?? []).isEmpty)
                Button("Garten neu vorschlagen", systemImage: "leaf") { showGarden = true }
                    .disabled((variant.rooms ?? []).isEmpty)
                Button("Türen & Fenster neu setzen", systemImage: "door.left.hand.open") {
                    confirmRegenerate = true
                }
                .disabled((variant.rooms ?? []).isEmpty)
                Button("Umbenennen", systemImage: "pencil") {
                    renameText = variant.name
                    askRename = true
                }
            } label: {
                barLabel("Mehr", "ellipsis.circle")
            }
        }
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func barLabel(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 20)).frame(height: 22)
            Text(title).font(.caption2)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var hasUpperStorey: Bool {
        project.storeyCount > 1 || floor != 0 || (variant.rooms ?? []).contains { $0.floor != 0 }
    }

    private func updateHints() {
        plannerHints = variant.openingHints(project: project, floor: floor)
    }

    private func generateOpeningsIfNeeded() {
        if !(variant.rooms ?? []).isEmpty && !variant.openingsGenerated {
            variant.regenerateOpenings(project: project, context: context)
            try? context.save()
        }
    }

    private func clearCheck() {
        flaggedIDs = []
        bannerReport = nil
    }

    private func runCheck() {
        guard !isChecking else { return }
        guard let config = AIServerConfig.current else {
            checkTitle = "Prüfung fehlgeschlagen"
            checkError = AIServerError.notConfigured.localizedDescription
            return
        }
        let problems = PlanMapping.programProblems(for: project, variant: variant)
        guard problems.isEmpty else {
            checkTitle = "Prüfung nicht möglich"
            checkError = problems.joined(separator: "\n")
            return
        }
        let mapped = PlanMapping.layout(for: variant)
        let plan = PlanMapping.checkProgram(for: project, layout: mapped.layout)
        guard !mapped.layout.rooms.isEmpty else {
            checkTitle = "Prüfung nicht möglich"
            checkError = "Dieser Grundriss ist selbst gezeichnet und kann noch nicht geprüft werden. Geprüft werden Grundrisse, die aus einem Vorschlag entstanden sind."
            return
        }
        let names = Dictionary(plan.rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let fingerprint = roomFingerprint
        clearCheck()
        isChecking = true
        Task {
            defer { isChecking = false }
            do {
                let report = try await AIServerClient(config: config).validate(program: plan, layout: mapped.layout)
                checkReport = report
                checkNames = names
                checkNotes = mapped.unlinkedRoomNames.isEmpty ? [] :
                    ["Nicht in eurer Raumliste (nicht geprüft): \(mapped.unlinkedRoomNames.joined(separator: ", "))"]
                if roomFingerprint == fingerprint {
                    flaggedIDs = ReportSummary.failedElementIDs(report)
                    bannerReport = report
                }
                showReport = true
            } catch is CancellationError {
            } catch {
                checkTitle = "Prüfung fehlgeschlagen"
                checkError = error.localizedDescription
            }
        }
    }

    private var addMenu: some View {
        Menu {
            Section("Raum") {
                ForEach(RoomType.allCases) { type in
                    Button(type.label) { addRoom(type) }
                }
            }
            Section("Außenfläche") {
                ForEach(OutdoorKind.allCases) { kind in
                    Button(kind.label) { addArea(kind) }
                }
            }
        } label: {
            barLabel("Hinzufügen", "plus.circle")
        }
    }

    private func addRoom(_ type: RoomType) {
        mode = .rooms
        editor?.addRoom(type, floor: floor)
    }

    private func addArea(_ kind: OutdoorKind) {
        mode = .rooms
        editor?.addArea(kind)
    }
}

/// Leiste zum ausgewählten Raum oder zur ausgewählten Fläche: Name, Maße, Art, Sperren, Teilen, Löschen.
private struct SelectionBar: View {
    let editor: PlanEditor
    let selection: PlanSelection
    var onMore: () -> Void
    var onNotice: (String) -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.subheadline.bold()).lineLimit(1)
                Text(detail).font(.footnote).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Button { editor.selection = nil } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("Auswahl aufheben")
            }
            .padding(.horizontal)
            HStack(alignment: .top, spacing: 0) {
                typeMenu
                Button { toggleLock() } label: { label(isLocked ? "Entsperren" : "Sperren", isLocked ? "lock.fill" : "lock.open") }
                if case .room(let room) = selection {
                    Button {
                        if !editor.split(room) {
                            onNotice(room.isLocked ? "Der Raum ist gesperrt." : "Zum Aufteilen ist der Raum zu klein.")
                        }
                    } label: { label("Aufteilen", "rectangle.split.2x1") }
                }
                Button(role: .destructive) { delete() } label: { label("Löschen", "trash") }
                Button(action: onMore) { label("Mehr", "ellipsis.circle") }
            }
        }
        .padding(.vertical, 6)
        .background(.bar)
    }

    private var title: String {
        switch selection {
        case .room(let room): room.name
        case .area(let area): area.name
        }
    }

    private var detail: String {
        switch selection {
        case .room(let room): "\(PlanFormat.size(room.width, room.depth)) · \(PromptBuilder.format(room.area)) m²"
        case .area(let area): "\(PlanFormat.size(area.width, area.depth)) · \(PromptBuilder.format(area.area)) m²"
        }
    }

    private var isLocked: Bool {
        switch selection {
        case .room(let room): room.isLocked
        case .area(let area): area.isLocked
        }
    }

    private func toggleLock() {
        editor.begin()
        switch selection {
        case .room(let room): room.isLocked.toggle()
        case .area(let area): area.isLocked.toggle()
        }
        editor.end()
        if isLocked { onNotice("Gesperrt: Lage und Größe bleiben, wie sie sind.") }
    }

    private func delete() {
        switch selection {
        case .room(let room): editor.delete(room)
        case .area(let area): editor.delete(area)
        }
    }

    @ViewBuilder
    private var typeMenu: some View {
        Menu {
            switch selection {
            case .room(let room):
                ForEach(RoomType.allCases) { type in
                    Button(type.label) {
                        editor.begin()
                        // Trägt der Raum noch den Namen seiner Art, wandert der Name mit.
                        if room.name == room.type.label { room.name = type.label }
                        room.type = type
                        editor.end()
                    }
                }
            case .area(let area):
                ForEach(OutdoorKind.allCases) { kind in
                    Button(kind.label) {
                        editor.begin()
                        if area.name == area.kind.label { area.name = kind.label }
                        area.kind = kind
                        editor.end()
                    }
                }
            }
        } label: {
            label("Art", "tag")
        }
    }

    private func label(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 20)).frame(height: 22)
            Text(title).font(.caption2)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Fußleiste mit Fläche und Kosten der Variante, live.
private struct CostBar: View {
    let project: Project
    let variant: Variant
    @State private var showDetail = false

    var body: some View {
        let costs = project.costs(for: variant)
        let state = CostCalculator.state(total: costs.total, budget: project.budgetTotal, bufferPercent: project.bufferPercent)
        Button { showDetail = true } label: { bar(costs, state) }
            .buttonStyle(.plain)
            .accessibilityHint("Zeigt, woraus sich die Kosten zusammensetzen")
            .sheet(isPresented: $showDetail) {
                NavigationStack {
                    List {
                        Section {
                            CostLine(project: project, costs: costs, title: "Geschätzt")
                            ForEach(BudgetCategory.allCases.filter { (costs.byCategory[$0] ?? 0) > 0 }) { category in
                                LabeledContent(category.label,
                                               value: "ca. \(PromptBuilder.formatEuro(((costs.byCategory[category] ?? 0) / 1000).rounded() * 1000))")
                                    .font(.subheadline)
                            }
                        } footer: {
                            Text("Gerechnet für diesen Grundriss. Preise und Budget ändert ihr auf der Startseite unter „Kosten“.")
                        }
                    }
                    .navigationTitle("Kosten dieses Grundrisses")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Fertig") { showDetail = false } }
                    }
                }
                .presentationDetents([.medium, .large])
            }
    }

    private func bar(_ costs: CostCalculator.Result, _ state: CostCalculator.BudgetState) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text("Wohnfläche \(PromptBuilder.format(costs.livingArea)) m²")
                Text("Befestigte Fläche \(PromptBuilder.format(costs.sealedArea)) m²")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text(costs.rangeText)
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(state.color)
                Text("von \(PromptBuilder.formatEuro(project.budgetTotal))")
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.up").font(.caption2).foregroundStyle(.tertiary)
        }
        .font(.footnote)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
        .contentShape(Rectangle())
    }
}
