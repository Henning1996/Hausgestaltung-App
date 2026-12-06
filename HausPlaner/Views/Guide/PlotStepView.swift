import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Schritt 1: Größe des Grundstücks, Norden, Straßenseite; optional Lageplan als Bild.
struct PlotStepView: View {
    @Bindable var project: Project
    @State private var photoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var importError: String?

    var body: some View {
        Form {
            StepHeader(question: "Wie groß ist euer Grundstück?",
                       explanation: "Ungefähre Maße reichen für den Anfang. Die Zeichnung passt sich an.")
            Section {
                LabeledNumberField(title: "Breite (m)", value: $project.plotWidth)
                LabeledNumberField(title: "Tiefe (m)", value: $project.plotDepth)
            }
            Section {
                SiteSketch(project: project, showHouse: false, interaction: .pickStreetSide)
                    .frame(maxHeight: 300)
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
                DisclosureGroup("Lageplan als Bild unterlegen") {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label("Aus Fotos wählen", systemImage: "photo")
                    }
                    Button("Aus Dateien wählen (Bild oder PDF)", systemImage: "doc") { showFileImporter = true }
                    if project.sitePlanImage != nil {
                        LabeledNumberField(title: "Bild ist so breit (m)", value: $project.sitePlanWidthMeters)
                        LabeledNumberField(title: "Nach rechts schieben (m)", value: $project.sitePlanOffsetX)
                        LabeledNumberField(title: "Nach unten schieben (m)", value: $project.sitePlanOffsetY)
                        LabeledContent("Sichtbarkeit") {
                            Slider(value: $project.sitePlanOpacity, in: 0.1...1)
                        }
                        Button("Bild entfernen", role: .destructive) { project.sitePlanImage = nil }
                    }
                    if let importError {
                        Text(importError).foregroundStyle(.red)
                    }
                }
            } footer: {
                Text("Freiwillig. Das Bild liegt dann unter der Zeichnung und unter euren Grundrissen.")
            }
        }
        .onChange(of: photoItem) { _, item in
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self) {
                    project.sitePlanImage = data
                }
            }
        }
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

    private var northText: String {
        switch project.northDegrees {
        case 0: "oben"
        case 90: "rechts"
        case 180: "unten"
        case 270: "links"
        default: "\(PromptBuilder.format(project.northDegrees))° gedreht"
        }
    }
}
