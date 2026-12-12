import SwiftData
import SwiftUI

/// Die vier Schritte bis zum ersten Grundriss.
enum FlowStep: Int, CaseIterable, Identifiable {
    case plot = 1, requirements, connections, wishes

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .plot: "Grundstück"
        case .requirements: "Anforderungen"
        case .connections: "Raumverbindungen"
        case .wishes: "Wünsche"
        }
    }

    /// Text des Hauptknopfs, der zum nächsten Schritt führt.
    var nextLabel: String {
        switch self {
        case .plot: "Weiter zu den Anforderungen"
        case .requirements: "Weiter zu den Verbindungen"
        case .connections: "Weiter zu den Wünschen"
        case .wishes: "Grundriss generieren"
        }
    }
}

/// Geführter Ablauf in vier Schritten (wie in den Wireframes): Grundstück, Anforderungen, Verbindungen, Wünsche.
/// `single`: nur diesen einen Schritt zeigen (zum Ändern aus „Eure Angaben“).
struct PlanFlowView: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    var start: FlowStep = .plot
    var single = false
    /// `true`: direkt Grundrisse erstellen; `false`: nur schließen.
    var onFinish: (_ startProposals: Bool) -> Void

    @State private var step: FlowStep = .plot
    /// Wurde an Zimmern, Wohnfläche oder Geschossen etwas geändert? Dann wird die Raumliste neu aufgebaut.
    @State private var requirementsTouched = false
    @State private var keyboardVisible = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                StepProgressHeader(step: step.rawValue, total: FlowStep.allCases.count,
                                   onBack: single || step == .plot ? nil : { go(to: FlowStep(rawValue: step.rawValue - 1)!) },
                                   trailing: single ? nil : "Später",
                                   onTrailing: single ? nil : { close(startProposals: false) })
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                ScrollView {
                    content
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                        .padding(.bottom, 24)
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                if !keyboardVisible { footer }
            }
            .background(Theme.background)
            .foregroundStyle(Theme.ink)
            .toolbar(.hidden, for: .navigationBar)
        }
        .tint(Theme.accent)
        .onAppear { step = start }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .plot: PlotFlowStep(project: project)
        case .requirements: RequirementsFlowStep(project: project) { requirementsTouched = true }
        case .connections: ConnectionsFlowStep(project: project)
        case .wishes: WishesFlowStep(project: project)
        }
    }

    private var footer: some View {
        VStack(spacing: 12) {
            CostSummaryBar(total: flowCost(project), note: costNote)
            Button(single ? "Fertig" : step.nextLabel) {
                if single || step == .wishes { close(startProposals: !single) } else { go(to: FlowStep(rawValue: step.rawValue + 1)!) }
            }
            .buttonStyle(.primary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: 640)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
    }

    private var costNote: String? {
        switch step {
        case .plot: return nil
        case .requirements: return project.parking == .garage ? "inkl. Garage" : project.parking == .carport ? "inkl. Carport" : nil
        case .connections:
            let count = (project.programRelations ?? []).count
            return count == 0 ? nil : count == 1 ? "1 Verbindung" : "\(count) Verbindungen"
        case .wishes:
            let count = project.wishCount
            return count == 0 ? nil : count == 1 ? "1 Wunsch gewählt" : "\(count) Wünsche gewählt"
        }
    }

    private func go(to next: FlowStep) {
        if step == .requirements { syncRooms() }
        withAnimation(.easeInOut(duration: 0.2)) { step = next }
    }

    /// Die Raumliste folgt den Anforderungen, sobald dort etwas geändert wurde (oder noch keine existiert).
    private func syncRooms() {
        let empty = (project.programRooms ?? []).isEmpty
        guard requirementsTouched || empty else { return }
        if project.requirements == nil { project.requirements = project.editableRequirements }
        if empty || !Interview.programMatches(project) { Interview.applyRooms(to: project, context: context) }
        requirementsTouched = false
    }

    private func close(startProposals: Bool) {
        syncRooms()
        project.guideFinished = true
        onFinish(startProposals)
    }
}

/// Kosten während des Ablaufs: wie auf der Startseite, ohne Grundriss mit Garage oder Carport als Pauschale.
@MainActor
func flowCost(_ project: Project) -> Double {
    if !project.currentFloorPlans.isEmpty { return project.costBasis.costs.total }
    let garage: Double = switch project.parking {
    case .none: 0
    case .carport: 18
    case .garage: 18
    }
    return project.estimate(roomAreas: [max(0, project.targetLivingArea)], garageArea: garage).total
}

// MARK: 1 Grundstück

private struct PlotFlowStep: View {
    @Bindable var project: Project
    @State private var showDetails = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenTitle(title: "Dein Grundstück",
                        subtitle: "Lade den Lageplan hoch. Daraus entsteht ein maßstäblicher Plan mit den \(PromptBuilder.format(project.ruleBoundaryDistance))-m-Abstandsflächen.")
            uploadCard
            VStack(alignment: .leading, spacing: 8) {
                FieldLabel(text: project.sitePlanImage == nil ? "Kein Lageplan zur Hand? Maße eingeben" : "Maße des Grundstücks")
                HStack(spacing: 12) {
                    UnitNumberField(title: "Breite an der Straße", unit: "m", value: $project.plotWidth, range: Project.plotSideRange)
                    UnitNumberField(title: "Tiefe", unit: "m", value: $project.plotDepth, range: Project.plotSideRange)
                }
            }
            Button("Straße, Norden und Bauregeln einstellen") { showDetails = true }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.accent)
            HintBox(lead: "Warum zuerst?", text: "Das Grundstück legt fest, wie groß das Haus höchstens werden darf und wohin Haustür und Garage zeigen.")
                .boxed()
        }
        .onChange(of: project.plotWidth) { _, _ in project.keepHouseOnPlot(); project.markProposalsOutdated() }
        .onChange(of: project.plotDepth) { _, _ in project.keepHouseOnPlot(); project.markProposalsOutdated() }
        .sheet(isPresented: $showDetails) { StepSheet(step: .plot, project: project) }
    }

    @ViewBuilder
    private var uploadCard: some View {
        VStack(spacing: 10) {
            if let data = project.sitePlanImage, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Euer Lageplan")
                Text("Lageplan geladen").font(.system(size: 15, weight: .semibold))
                Text("Maße und Straße könnt ihr aus dem Plan lesen lassen.").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Button("Plan einlesen oder austauschen") { showDetails = true }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.onInk)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: 8))
            } else {
                Image(systemName: "arrow.up.to.line").font(.system(size: 20, weight: .medium)).accessibilityHidden(true)
                Text("Lageplan oder Grundstücksplan").font(.system(size: 15, weight: .semibold))
                Text("PDF, JPG oder PNG").font(.system(size: 12)).foregroundStyle(Theme.muted)
                Button("Datei hochladen") { showDetails = true }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.onInk)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .background(Theme.ink, in: RoundedRectangle(cornerRadius: 8))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.field, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

/// Zahlenfeld im Kasten mit Einheit, deutsche Eingabe („2,5“), auf einen Bereich begrenzt.
struct UnitNumberField: View {
    let title: String
    let unit: String
    @Binding var value: Double
    var range: ClosedRange<Double>? = nil
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(text: title)
            FieldBox {
                TextField(title, text: $text)
                    .keyboardType(.decimalPad)
                    .focused($isFocused)
                    .accessibilityLabel(title)
                Text(unit).foregroundStyle(Theme.muted)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { text = NumberEntry.display(value) }
        .onChange(of: value) { _, new in if !isFocused { text = NumberEntry.display(new) } }
        .onChange(of: isFocused) { _, nowFocused in
            if nowFocused { text = NumberEntry.editing(value) } else { commit() }
        }
        .onSubmit(commit)
    }

    private func commit() {
        if let parsed = NumberEntry.parse(text) {
            value = NumberEntry.limit(parsed, to: range)
        }
        text = NumberEntry.display(value)
    }
}

// MARK: 2 Anforderungen

private struct RequirementsFlowStep: View {
    @Bindable var project: Project
    let onChange: () -> Void

    private var requirements: HouseRequirements { project.editableRequirements }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScreenTitle(title: "Was muss das Haus haben?")
            HStack(alignment: .top, spacing: 12) {
                UnitNumberField(title: "Wohnfläche", unit: "m²", value: livingArea, range: 40...600)
                VStack(alignment: .leading, spacing: 6) {
                    FieldLabel(text: "Etagen")
                    Menu {
                        Picker("Etagen", selection: storeys) {
                            Text("1 – alles auf einer Ebene").tag(1)
                            Text("2 – mit Obergeschoss").tag(2)
                        }
                    } label: {
                        FieldBox {
                            Text("\(project.storeyCount)").foregroundStyle(Theme.ink)
                            Spacer()
                            Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                        }
                    }
                    .accessibilityLabel("Etagen: \(project.storeyCount)")
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.top, 18)

            VStack(spacing: 0) {
                CounterRow(title: "Schlafzimmer", subtitle: "mit Elternschlafzimmer", value: binding(\.bedrooms), range: HouseRequirements.bedroomRange)
                CounterRow(title: "Badezimmer", value: binding(\.bathrooms), range: HouseRequirements.bathroomRange)
                CounterRow(title: "Hauswirtschaftsraum", subtitle: "HWR · auch mehrere möglich", value: binding(\.utilityRooms), range: HouseRequirements.utilityRange)
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Technikraum").font(.system(size: 15))
                        Text("HTR · immer dabei").font(.system(size: 12)).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Toggle(isOn: Binding(get: { requirements.technicalWithUtility },
                                         set: { value in update { $0.technicalWithUtility = value } })) {
                        Text("mit HWR zusammen").font(.system(size: 13))
                    }
                    .toggleStyle(CheckboxToggleStyle())
                    .disabled(requirements.utilityRooms == 0)
                }
                .frame(minHeight: 56)
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
            }
            .padding(.top, 10)

            FieldLabel(text: "Muss vorhanden sein").padding(.top, 18)
            WrapLayout(spacing: 8) {
                ForEach(MustFeature.allCases) { feature in
                    Chip(title: feature.label, isOn: project.has(feature)) {
                        project.setFeature(feature, !project.has(feature))
                        if [.homeOffice, .stepFree, .guestWC].contains(feature) { onChange() }
                    }
                }
                ForEach(requirements.custom, id: \.self) { text in
                    Chip(title: text + "  ✕", isOn: true) { update { $0.custom.removeAll { $0 == text } } }
                        .accessibilityHint("Entfernt diese Anforderung")
                }
            }
            .padding(.top, 8)
            AddTextField(placeholder: "Eigene Anforderung schreiben …") { text in
                update { if !$0.custom.contains(text) { $0.custom.append(text) } }
            }
            .padding(.top, 12)
        }
    }

    private var livingArea: Binding<Double> {
        Binding(get: { project.targetLivingArea }, set: { value in
            guard value != project.targetLivingArea else { return }
            project.targetLivingArea = value
            project.markProposalsOutdated()
            onChange()
        })
    }

    private var storeys: Binding<Int> {
        Binding(get: { min(2, max(1, project.storeyCount)) }, set: { value in
            guard value != project.storeyCount else { return }
            project.storeyCount = value
            project.markProposalsOutdated()
            onChange()
        })
    }

    private func binding(_ path: WritableKeyPath<HouseRequirements, Int>) -> Binding<Int> {
        Binding(get: { requirements[keyPath: path] }, set: { value in update { $0[keyPath: path] = value } })
    }

    private func update(_ change: (inout HouseRequirements) -> Void) {
        var copy = requirements
        change(&copy)
        project.requirements = copy
        onChange()
    }
}

/// Kästchen zum Abhaken (schwarz, wie im Wireframe).
struct CheckboxToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22))
                    .foregroundStyle(isEnabled ? Theme.ink : Theme.control)
                configuration.label
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(configuration.isOn ? "an" : "aus")
    }
}

// MARK: 3 Verbindungen

/// Art einer Verbindung zwischen zwei Räumen (wie die Planungs-Engine sie kennt).
enum ConnectionKind: String, CaseIterable, Identifiable {
    case open = "open_connection", door = "adjacent"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .open: "Offen"
        case .door: "Tür"
        }
    }
}

private struct ConnectionsFlowStep: View {
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    @State private var adding = false

    private var relations: [ProgramRelation] { project.programRelations ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScreenTitle(title: "Welche Räume gehören zusammen?",
                        subtitle: "Verbundene Räume liegen im Grundriss direkt nebeneinander.")
            VStack(spacing: 0) {
                ForEach(relations, id: \.persistentModelID) { relation in
                    row(relation)
                }
            }
            .padding(.top, 10)
            Button("+ Verbindung hinzufügen") { adding = true }
                .buttonStyle(.dashedOutline)
                .padding(.top, 14)
                .disabled(project.sortedProgramRooms.count < 2)
            HintBox(lead: "Offen", text: "= ohne Wand dazwischen. Tür = eigene Räume mit Tür, direkt nebeneinander.")
                .boxed()
                .padding(.top, 14)
        }
        .sheet(isPresented: $adding) {
            AddConnectionSheet(project: project).presentationDetents([.medium])
        }
    }

    private func name(_ id: String) -> String {
        project.programRooms?.first { $0.roomID == id }?.name ?? id
    }

    private func row(_ relation: ProgramRelation) -> some View {
        HStack(spacing: 6) {
            roomTag(name(relation.fromID))
            Text("—").foregroundStyle(Theme.ink).accessibilityHidden(true)
            roomTag(name(relation.toID))
            Spacer(minLength: 8)
            Menu {
                Picker("Art", selection: Binding(get: { ConnectionKind(rawValue: relation.typeRaw) ?? .door },
                                                 set: { relation.typeRaw = $0.rawValue; project.markProposalsOutdated() })) {
                    ForEach(ConnectionKind.allCases) { Text($0.label).tag($0) }
                }
                Button("Verbindung entfernen", systemImage: "trash", role: .destructive) {
                    project.programRelations?.removeAll { $0 === relation }
                    context.delete(relation)
                    project.markProposalsOutdated()
                }
            } label: {
                HStack(spacing: 3) {
                    Text((ConnectionKind(rawValue: relation.typeRaw) ?? .door).label)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                }
                .font(.system(size: 13))
                .foregroundStyle(Theme.ink)
                .frame(minHeight: 44)
            }
        }
        .frame(minHeight: 56)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func roomTag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .lineLimit(1)
            .padding(.horizontal, 8)
            .frame(minHeight: 28)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line))
    }
}

private struct AddConnectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Bindable var project: Project
    @State private var first = ""
    @State private var second = ""
    @State private var kind: ConnectionKind = .door

    private var rooms: [ProgramRoom] { project.sortedProgramRooms.filter { $0.type != .stairs } }

    private var exists: Bool { linked(first, second) }

    private func linked(_ a: String, _ b: String) -> Bool {
        (project.programRelations ?? []).contains { Set([$0.fromID, $0.toID]) == Set([a, b]) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Raum", selection: $first) {
                    ForEach(rooms) { Text($0.name).tag($0.roomID) }
                }
                Picker("liegt neben", selection: $second) {
                    ForEach(rooms.filter { $0.roomID != first }) { Text($0.name).tag($0.roomID) }
                }
                Picker("Verbunden", selection: $kind) {
                    ForEach(ConnectionKind.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                if exists {
                    Text("Diese beiden Räume sind schon verbunden.").foregroundStyle(Theme.muted)
                }
            }
            .navigationTitle("Verbindung")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Abbrechen") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Hinzufügen", action: add).disabled(first.isEmpty || second.isEmpty || first == second || exists)
                }
            }
            .onAppear {
                // Vorschlag: das erste Paar, das noch nicht verbunden ist.
                let pairs = rooms.flatMap { a in rooms.filter { $0.roomID != a.roomID }.map { (a.roomID, $0.roomID) } }
                let open = pairs.first { pair in !linked(pair.0, pair.1) } ?? pairs.first
                first = open?.0 ?? ""
                second = open?.1 ?? ""
            }
            .onChange(of: first) { _, new in
                if second == new || linked(new, second) {
                    second = rooms.first { $0.roomID != new && !linked(new, $0.roomID) }?.roomID
                        ?? rooms.first { $0.roomID != new }?.roomID ?? ""
                }
            }
        }
    }

    private func add() {
        let relation = ProgramRelation(fromID: first, toID: second, type: kind.rawValue)
        relation.isRequired = false
        context.insert(relation)
        project.programRelations?.append(relation)
        project.markProposalsOutdated()
        dismiss()
    }
}

// MARK: 4 Wünsche

private struct WishesFlowStep: View {
    @Bindable var project: Project

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScreenTitle(title: "Was wünschst du dir?",
                        subtitle: "Optional. Stöbere in sieben Bereichen. Jeder Wunsch geht mit in die Planung.")
            VStack(spacing: 0) {
                ForEach(WishCatalog.categories) { category in
                    NavigationLink {
                        WishCategoryView(project: project, start: category.id)
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(category.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                                Text(WishCatalog.preview(of: category, selected: project.catalogWishIDs))
                                    .font(.system(size: 12)).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            CountBadge(count: WishCatalog.selected(in: category, from: project.catalogWishIDs).count)
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.muted)
                        }
                        .frame(minHeight: 60)
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 10)
            if !project.ownWishes.isEmpty {
                FieldLabel(text: "Eigene Wünsche").padding(.top, 16)
                WrapLayout(spacing: 8) {
                    ForEach(project.ownWishes, id: \.self) { wish in
                        Chip(title: wish + "  ✕", isOn: true, height: 36) { project.ownWishes.removeAll { $0 == wish } }
                            .accessibilityHint("Entfernt diesen Wunsch")
                    }
                }
                .padding(.top, 8)
            }
            AddTextField(placeholder: "Eigenen Wunsch schreiben …") { text in
                if !project.ownWishes.contains(text) { project.ownWishes.append(text) }
            }
            .padding(.top, 12)
        }
    }
}

/// Ein Bereich der Wunschliste zum Abhaken; oben lässt sich der Bereich wechseln.
struct WishCategoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var project: Project
    @State var start: String
    @State private var current = ""

    private var category: WishCategory {
        WishCatalog.categories.first { $0.id == current } ?? WishCatalog.categories[0]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold))
                        Text("Wünsche").font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(Theme.ink)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Spacer()
            }
            .padding(.horizontal, 20)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(WishCatalog.categories) { item in
                            Chip(title: item.short, isOn: item.id == current, height: 36) { current = item.id }
                                .id(item.id)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .onChange(of: current) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
                .onAppear { proxy.scrollTo(current, anchor: .center) }
            }
            .padding(.vertical, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let chosen = WishCatalog.selected(in: category, from: project.catalogWishIDs).count
                    Text(category.title).font(.system(size: 22, weight: .bold)).accessibilityAddTraits(.isHeader)
                    Text("\(chosen) von \(category.wishes.count) ausgewählt").font(.system(size: 12)).foregroundStyle(Theme.muted)
                        .padding(.bottom, 6)
                    ForEach(category.wishes) { wish in
                        let isOn = project.catalogWishIDs.contains(wish.id)
                        Toggle(isOn: Binding(get: { isOn }, set: { _ in project.toggleCatalogWish(wish.id) })) {
                            Text(wish.label).font(.system(size: 14)).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .toggleStyle(CheckboxToggleStyle())
                        .padding(.vertical, 2)
                        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line).frame(height: 1) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            VStack(spacing: 12) {
                CostSummaryBar(total: flowCost(project), note: project.wishCount == 0 ? nil : project.wishCount == 1 ? "1 Wunsch gewählt" : "\(project.wishCount) Wünsche gewählt")
                Button("Fertig mit \(category.short)") { dismiss() }.buttonStyle(.primary)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(maxWidth: 640)
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.background)
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { if current.isEmpty { current = start } }
    }
}

// MARK: Zusammenfassung

extension FlowStep {
    /// Eine Zeile für „Eure Angaben“: was in diesem Schritt eingetragen ist.
    @MainActor
    func summary(project: Project) -> String {
        switch self {
        case .plot:
            return "\(PromptBuilder.format(project.plotWidth)) × \(PromptBuilder.format(project.plotDepth)) m"
                + (project.sitePlanImage != nil ? " · Lageplan geladen" : "")
        case .requirements:
            let rooms = (project.programRooms ?? []).count
            let base = "\(PromptBuilder.format(project.targetLivingArea)) m² · \(project.storeyCount == 1 ? "1 Etage" : "\(project.storeyCount) Etagen")"
            return rooms == 0 ? base : "\(base) · \(rooms) Räume"
        case .connections:
            let count = (project.programRelations ?? []).count
            return count == 0 ? "Noch keine" : count == 1 ? "1 Verbindung" : "\(count) Verbindungen"
        case .wishes:
            let count = project.wishCount
            return count == 0 ? "Noch keine gewählt" : count == 1 ? "1 Wunsch" : "\(count) Wünsche"
        }
    }

    /// Eine Zeile für die Startseite.
    @MainActor
    static func overview(project: Project) -> String {
        let rooms = (project.programRooms ?? []).count
        guard rooms > 0 else { return "Noch nichts eingetragen" }
        let wishes = project.wishCount
        return "\(rooms) Räume · \(PromptBuilder.format(project.targetLivingArea)) m²" + (wishes == 0 ? "" : wishes == 1 ? " · 1 Wunsch" : " · \(wishes) Wünsche")
    }
}
