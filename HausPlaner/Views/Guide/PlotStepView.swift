import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Schritt 1: Größe des Grundstücks, Norden, Straßenseite; ein Planbild kann eingelesen werden.
struct PlotStepView: View {
    @Bindable var project: Project
    @State private var photoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var importError: String?
    @State private var reading: ReadState = .idle
    @State private var readTask: Task<Void, Never>?

    /// Stand des Einlesens. Ein Vorschlag ändert nichts, bis „Übernehmen“ getippt wird.
    private enum ReadState: Equatable {
        case idle
        case running
        case proposal(SitePlanReading)
        case notice(String)
    }

    private var serverReady: Bool { AIServerConfig.current != nil }

    var body: some View {
        Form {
            StepHeader(question: "Wie groß ist euer Grundstück?",
                       explanation: "Ungefähre Maße reichen für den Anfang. Habt ihr einen Plan vom Baugebiet, kann die App die Maße daraus vorschlagen.")
            readSection
            Section {
                LabeledNumberField(title: "Breite (m)", value: $project.plotWidth, range: Project.plotSideRange)
                LabeledNumberField(title: "Tiefe (m)", value: $project.plotDepth, range: Project.plotSideRange)
            } footer: {
                Text("Die Breite liegt in der Zeichnung waagerecht, die Tiefe senkrecht.")
            }
            Section {
                SiteSketch(project: project, showHouse: false, interaction: .pickStreetSide, height: 280)
                    .listRowBackground(Color.clear)
                Picker("Straße liegt", selection: $project.streetSide) {
                    ForEach(PlotSide.allCases) { side in
                        Text("\(side.drawingLabel) (\(side.label(northDegrees: project.northDegrees)))").tag(side)
                    }
                }
            } header: {
                Text("An welcher Seite liegt die Straße?")
            } footer: {
                Text("Tippt in der Zeichnung auf die Seite, an der die Straße liegt.")
            }
            Section {
                Stepper(value: $project.northDegrees, in: 0...345, step: 15) {
                    LabeledContent("Norden zeigt nach", value: northText)
                }
            } header: {
                Text("Wo ist Norden?")
            } footer: {
                Text("Der rote Pfeil in der Zeichnung zeigt nach Norden. Mit + und − dreht ihr ihn.")
            }
            Section {
                DisclosureGroup("Bild später unter den Grundriss legen") {
                    if project.sitePlanImage != nil {
                        Toggle("Im Grundriss-Editor zeigen", isOn: $project.sitePlanAsBackground)
                        LabeledNumberField(title: "Bild ist so breit (m)", value: $project.sitePlanWidthMeters)
                        LabeledNumberField(title: "Nach rechts schieben (m)", value: $project.sitePlanOffsetX)
                        LabeledNumberField(title: "Nach unten schieben (m)", value: $project.sitePlanOffsetY)
                        LabeledContent("Sichtbarkeit") {
                            Slider(value: $project.sitePlanOpacity, in: 0.1...1)
                        }
                        Button("Bild entfernen", role: .destructive) { project.sitePlanImage = nil }
                    } else {
                        Text("Wählt oben zuerst ein Bild.").foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Freiwillig. Die Zeichnung hier zeigt euer Grundstück immer sauber mit Maßen; das Foto kann später unter euren Grundrissen liegen.")
            }
        }
        // Neue Maße: Ein Haus, das dadurch im Grenzabstand oder außerhalb steht, rückt wieder an einen erlaubten Platz.
        .onChange(of: project.plotWidth) { _, _ in
            project.keepHouseOnPlot()
            project.markProposalsOutdated()
        }
        .onChange(of: project.plotDepth) { _, _ in
            project.keepHouseOnPlot()
            project.markProposalsOutdated()
        }
        .onChange(of: project.streetSide) { _, _ in project.markProposalsOutdated() }
        .onChange(of: photoItem) { _, item in
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self) {
                    project.sitePlanImage = data
                }
            }
        }
        // Neues oder entferntes Bild: laufendes Lesen und alter Vorschlag gelten nicht mehr.
        .onChange(of: project.sitePlanImage) { _, _ in resetReading() }
        .onDisappear { resetReading() }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.image, .pdf]) { result in
            importError = nil
            do {
                let url = try result.get()
                let accessing = url.startAccessingSecurityScopedResource()
                defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                if UTType(filenameExtension: url.pathExtension)?.conforms(to: .pdf) == true {
                    guard let image = SitePlanRenderer.renderFirstPage(of: url) else {
                        importError = "Das PDF konnte nicht gelesen werden."
                        return
                    }
                    project.sitePlanImage = image
                } else {
                    project.sitePlanImage = try Data(contentsOf: url)
                }
            } catch {
                importError = error.localizedDescription
            }
        }
    }

    private var northText: String { SitePlanReading.northText(project.northDegrees) }

    // MARK: Lageplan einlesen

    @ViewBuilder
    private var readSection: some View {
        Section {
            if let data = project.sitePlanImage, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 180)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .accessibilityLabel("Euer gewähltes Planbild")
            }
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label(project.sitePlanImage == nil ? "Bild aus Fotos wählen" : "Anderes Bild aus Fotos", systemImage: "photo")
            }
            Button(project.sitePlanImage == nil ? "Bild aus Dateien wählen (auch PDF)" : "Anderes Bild aus Dateien (auch PDF)",
                   systemImage: "doc") { showFileImporter = true }
            if let importError {
                Text(importError).foregroundStyle(.red)
            }
            if project.sitePlanImage != nil {
                HStack {
                    Text("Nummer eures Grundstücks")
                    Spacer(minLength: 8)
                    TextField("z. B. 93", text: $project.sitePlanLabel)
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .frame(maxWidth: 90)
                }
                readControls
            }
        } header: {
            Text("Lageplan einlesen")
        } footer: {
            if project.sitePlanImage == nil {
                Text("Freiwillig. Ein Foto vom Plan des Baugebiets reicht – euer Grundstück sollte gut zu erkennen sein.")
            } else if !serverReady {
                Text("Zum Einlesen fehlt der KI-Server. Er wird unter „Erweitert“ eingerichtet. Die Maße könnt ihr unten von Hand eintragen.")
            } else {
                Text("Die Nummer steht auf dem Plan in oder an eurem Grundstück; ohne Nummer sucht die App nach einer Markierung. Das Bild wird zum Lesen an euren KI-Server geschickt.")
            }
        }
    }

    @ViewBuilder
    private var readControls: some View {
        switch reading {
        case .idle:
            readButton
        case .running:
            HStack(spacing: 12) {
                ProgressView()
                Text("Der Plan wird gelesen … Das kann ein bis zwei Minuten dauern.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Button("Abbrechen", role: .cancel) { resetReading() }
        case .notice(let text):
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
            readButton
        case .proposal(let proposal):
            proposalCard(proposal)
        }
    }

    private var readButton: some View {
        Button(action: startReading) {
            HStack(spacing: 8) {
                Image(systemName: "text.viewfinder").accessibilityHidden(true)
                Text("Grundstück aus dem Bild lesen")
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!serverReady)
    }

    @ViewBuilder
    private func proposalCard(_ proposal: SitePlanReading) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Vorschlag aus dem Bild").font(.headline)
            ForEach(proposal.rows) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.title).frame(width: 64, alignment: .leading)
                    Text(row.value).bold()
                    Spacer(minLength: 8)
                    Text(row.remark)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.trailing)
                }
                .accessibilityElement(children: .combine)
            }
            if let note = proposal.note, !note.isEmpty {
                Text("„\(note)“").font(.footnote).foregroundStyle(Color.secondary)
            }
            Text("Geschätzte Maße können 1–2 m abweichen. Genaue Maße stehen im amtlichen Lageplan.")
                .font(.footnote)
                .foregroundStyle(Color.secondary)
        }
        Button {
            proposal.apply(to: project)
            reading = .idle
        } label: {
            Text("Übernehmen").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        Button("Verwerfen", role: .cancel) { reading = .idle }
    }

    private func resetReading() {
        readTask?.cancel()
        readTask = nil
        reading = .idle
    }

    private func startReading() {
        guard let config = AIServerConfig.current, let data = project.sitePlanImage else { return }
        readTask?.cancel()
        reading = .running
        let label = project.sitePlanLabel
        readTask = Task {
            let result: ReadState
            do {
                guard let jpeg = SitePlanReading.preparedImage(data) else {
                    throw AIServerError.server("Das Bild konnte nicht gelesen werden. Bitte ein anderes Bild wählen.")
                }
                let proposal = try await AIServerClient(config: config).readSitePlan(jpeg: jpeg, plotLabel: label)
                if proposal.isUsable {
                    result = .proposal(proposal)
                } else {
                    let which = label.trimmingCharacters(in: .whitespaces).isEmpty ? "kein markiertes Grundstück" : "das Grundstück „\(label)“ nicht sicher"
                    result = .notice("Auf dem Bild war \(which) zu erkennen. Tragt die Maße unten von Hand ein oder versucht ein schärferes Bild.")
                }
            } catch is CancellationError {
                return
            } catch {
                result = .notice(error.localizedDescription)
            }
            // Abgebrochen oder Bild gewechselt: Ergebnis nicht mehr zeigen.
            guard !Task.isCancelled else { return }
            reading = result
        }
    }
}
