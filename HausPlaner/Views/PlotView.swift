import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Grundstücksmaße, Ausrichtung und Lageplan als Hintergrundbild.
struct PlotView: View {
    @Bindable var project: Project
    @State private var photoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var importError: String?

    var body: some View {
        Form {
            Section("Maße") {
                LabeledNumberField(title: "Breite (m)", value: $project.plotWidth)
                LabeledNumberField(title: "Tiefe (m)", value: $project.plotDepth)
                Stepper(value: $project.northDegrees, in: 0...345, step: 15) {
                    LabeledContent("Norden", value: PromptBuilder.northDescription(project.northDegrees))
                }
            }

            Section {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("Lageplan aus Fotos wählen", systemImage: "photo")
                }
                Button("Lageplan aus Dateien (Bild oder PDF)", systemImage: "doc") {
                    showFileImporter = true
                }
                if project.sitePlanImage != nil {
                    LabeledNumberField(title: "Bildbreite entspricht (m)", value: $project.sitePlanWidthMeters)
                    LabeledNumberField(title: "Verschiebung x (m)", value: $project.sitePlanOffsetX)
                    LabeledNumberField(title: "Verschiebung y (m)", value: $project.sitePlanOffsetY)
                    LabeledContent("Deckkraft") {
                        Slider(value: $project.sitePlanOpacity, in: 0.1...1)
                    }
                    Button("Lageplan entfernen", role: .destructive) {
                        project.sitePlanImage = nil
                    }
                }
            } header: {
                Text("Lageplan")
            } footer: {
                Text("Der Lageplan liegt im Editor unter dem Grundriss. Über die Bildbreite in Metern wird er maßstäblich eingepasst. Bei PDFs wird die erste Seite verwendet.")
            }

            if let importError {
                Section { Text(importError).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Grundstück")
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
}

/// Zahlenfeld mit Titel, für Meter- und Euro-Werte.
struct LabeledNumberField: View {
    let title: String
    @Binding var value: Double

    var body: some View {
        LabeledContent(title) {
            TextField(title, value: $value, format: .number.precision(.fractionLength(0...2)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
        }
    }
}
