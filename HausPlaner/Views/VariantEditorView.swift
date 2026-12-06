import UIKit
import SwiftData
import SwiftUI

/// Editor für eine Variante: Grundstück, Außenflächen und Räume in 2D.
struct VariantEditorView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    @Bindable var variant: Variant

    @State private var floor = 0
    @State private var pointsPerMeter: CGFloat = 24
    @State private var zoomBase: CGFloat = 24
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
    @AppStorage("showFurniture") private var showFurniture = true

    var body: some View {
        VStack(spacing: 0) {
            if let bannerReport {
                let failed = ReportSummary(bannerReport).failed > 0
                Label(ReportSummary.bannerText(bannerReport),
                      systemImage: failed ? "xmark.octagon.fill" : "checkmark.seal.fill")
                    .font(.footnote.bold())
                    .foregroundStyle(failed ? .red : .green)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(.bar)
            }
            OpeningHintBar(lines: OpeningEditing.hintLines(
                unreachable: plannerHints.unreachable,
                withoutWindow: plannerHints.withoutWindow,
                detached: variant.detachedOpenings(floor: floor).count))
            editBar
            ScrollView([.horizontal, .vertical]) {
                FloorPlanCanvas(
                    project: project,
                    variant: variant,
                    floor: floor,
                    pointsPerMeter: pointsPerMeter,
                    onSelectRoom: { editingRoom = $0 },
                    onSelectArea: { editingArea = $0 },
                    flaggedRoomIDs: flaggedIDs,
                    mode: mode,
                    showFurniture: showFurniture,
                    onSelectOpening: { editingOpening = $0 },
                    onTapWall: addOpening
                )
                .padding(max(24, FloorPlanCanvas.wallOutset * pointsPerMeter + 8))
            }
            // Oben links beginnen, auch wenn die Hinweisleiste nach dem ersten Layout erscheint.
            .defaultScrollAnchor(.topLeading)
            .background(Color(.secondarySystemBackground))
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        pointsPerMeter = min(max(zoomBase * value.magnification, 6), 120)
                    }
                    .onEnded { _ in zoomBase = pointsPerMeter }
            )

            actionBar
            CostBar(project: project, variant: variant)
        }
        .navigationTitle(variant.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Geschoss", selection: $floor) {
                    Text("EG").tag(0)
                    Text("OG").tag(1)
                }
                .pickerStyle(.segmented)
                .frame(width: 120)
            }
            ToolbarItem(placement: .primaryAction) {
                Button(variant.isFavorite ? "Favorit entfernen" : "Als Favorit markieren",
                       systemImage: variant.isFavorite ? "star.fill" : "star") {
                    variant.isFavorite.toggle()
                }
            }
        }
        .alert("Grundriss umbenennen", isPresented: $askRename) {
            TextField("Name", text: $renameText)
            Button("Sichern") {
                let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { variant.name = name }
            }
            Button("Abbrechen", role: .cancel) {}
        }
        .confirmationDialog("Türen & Fenster neu setzen", isPresented: $confirmRegenerate, titleVisibility: .visible) {
            Button("Neu setzen", role: .destructive) { regenerateOpenings() }
        } message: {
            Text("Ersetzt alle Türen und Fenster dieses Grundrisses.")
        }
        .sheet(item: $editingOpening) { opening in
            OpeningInspector(opening: opening, walls: WallBuilder.walls(rooms: variant.planRooms(floor: opening.floor)))
        }
        .onAppear {
            generateOpeningsIfNeeded()
            updateHints()
        }
        .onChange(of: floor) { _, _ in updateHints() }
        .sheet(item: $editingRoom) { RoomInspector(room: $0) }
        .sheet(item: $editingArea) { OutdoorInspector(area: $0) }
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
        }) {
            AIExchangeView(project: project, variant: variant)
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
            Picker("Bearbeiten", selection: $mode) {
                Text("Räume").tag(PlanEditMode.rooms)
                Text("Türen & Fenster").tag(PlanEditMode.openings)
            }
            .pickerStyle(.segmented)
            Text(mode == .rooms
                 ? "Antippen zum Ändern, ziehen zum Verschieben."
                 : "Wand antippen für eine neue Tür oder ein neues Fenster.")
                .font(.caption)
                .foregroundStyle(.secondary)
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
                Button("Mit KI ändern", systemImage: "sparkles") { showAI = true }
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

    private func updateHints() {
        plannerHints = variant.openingHints(project: project, floor: floor)
    }

    private func generateOpeningsIfNeeded() {
        if !(variant.rooms ?? []).isEmpty && !variant.openingsGenerated {
            regenerateOpenings()
        }
    }

    private func regenerateOpenings() {
        variant.regenerateOpenings(project: project, context: context)
        try? context.save()
    }

    private func addOpening(at point: CGPoint) {
        let walls = WallBuilder.walls(rooms: variant.planRooms(floor: floor))
        let existing = (variant.openings ?? []).filter { $0.floor == floor }.map(\.spec)
        guard let spec = OpeningEditing.newOpening(at: point, walls: walls, existing: existing) else { return }
        let opening = Opening(spec: spec, floor: floor)
        context.insert(opening)
        variant.openings?.append(opening)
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
        let plan = PlanMapping.program(for: project)
        let mapped = PlanMapping.layout(for: variant)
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
        let room = Room(name: type.label, type: type, x: project.plotWidth / 2 - 2, y: project.plotDepth / 2 - 2, width: 4, depth: 4, floor: floor)
        context.insert(room)
        variant.rooms?.append(room)
        editingRoom = room
    }

    private func addArea(_ kind: OutdoorKind) {
        let area = OutdoorArea(name: kind.label, kind: kind, x: 1, y: 1, width: 5, depth: 5)
        context.insert(area)
        variant.outdoorAreas?.append(area)
        editingArea = area
    }
}

/// Fußleiste mit Fläche und Kosten der Variante, live.
private struct CostBar: View {
    let project: Project
    let variant: Variant

    var body: some View {
        let costs = project.costs(for: variant)
        let state = CostCalculator.state(total: costs.total, budget: project.budgetTotal, bufferPercent: project.bufferPercent)
        HStack {
            VStack(alignment: .leading) {
                Text("Wohnfläche \(PromptBuilder.format(costs.livingArea)) m²")
                Text("Befestigte Fläche \(PromptBuilder.format(costs.sealedArea)) m²")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text(PromptBuilder.formatEuro(costs.total))
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(state.color)
                Text("von \(PromptBuilder.formatEuro(project.budgetTotal))")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }
}
