import SwiftData
import SwiftUI
import UIKit

/// KI-Entwurf per Kopieren und Einfügen:
/// 1. Aufgabe eingeben, 2. Anfrage (mit Projektbrief und aktuellem Plan) kopieren
/// und in ChatGPT oder Claude einfügen, 3. Antwort zurück einfügen und übernehmen.
struct AIExchangeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.openURL) private var openURL
    let project: Project
    let variant: Variant

    @State private var instruction = ""
    @State private var includeCurrentPlan = true
    @State private var answer = ""
    @State private var copied = false
    @State private var importError: String?
    @State private var asNewVariant = true

    private var prompt: String {
        let hasPlan = !(variant.rooms ?? []).isEmpty
        let context = project.context(currentPlan: includeCurrentPlan && hasPlan ? variant.exchange : nil)
        return PromptBuilder.floorPlanPrompt(context: context, instruction: instruction)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("z. B. Erster Entwurf, oder: Küche 2 m breiter, Carport an die Nordseite",
                              text: $instruction, axis: .vertical)
                        .lineLimit(2...6)
                    Toggle("Aktuellen Plan mitschicken", isOn: $includeCurrentPlan)
                } header: {
                    Text("1. Aufgabe")
                } footer: {
                    Text("Projektbrief, Grundstück und Budget gehen automatisch mit.")
                }

                Section("2. Anfrage kopieren") {
                    Button(copied ? "Kopiert" : "Anfrage kopieren", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = prompt
                        copied = true
                    }
                    ShareLink(item: prompt) {
                        Label("Anfrage teilen (z. B. an ChatGPT oder Claude)", systemImage: "square.and.arrow.up")
                    }
                    DisclosureGroup("Anfrage ansehen") {
                        Text(prompt)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }

                Section {
                    TextEditor(text: $answer)
                        .frame(minHeight: 160)
                        .font(.caption.monospaced())
                    Button("Aus Zwischenablage einfügen", systemImage: "doc.on.clipboard") {
                        answer = UIPasteboard.general.string ?? ""
                    }
                    Toggle("Als neue Variante speichern", isOn: $asNewVariant)
                    Button("Grundriss übernehmen", systemImage: "square.and.arrow.down", action: importAnswer)
                        .disabled(answer.isBlank)
                } header: {
                    Text("3. Antwort einfügen")
                } footer: {
                    if let importError {
                        Text(importError).foregroundStyle(.red)
                    } else {
                        Text("Die komplette Antwort einfügen; die App sucht den JSON-Block selbst heraus.")
                    }
                }
            }
            .navigationTitle("KI-Entwurf")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Schließen") { dismiss() } }
            }
            .onChange(of: instruction) { copied = false }
            .onChange(of: includeCurrentPlan) { copied = false }
        }
    }

    private func importAnswer() {
        do {
            let plan = try FloorPlanImporter.parse(answer)
            let target: Variant
            if asNewVariant {
                target = Variant(name: "\(variant.name) · KI \(Date().formatted(date: .omitted, time: .shortened))")
                context.insert(target)
                target.project = project
            } else {
                target = variant
            }
            target.apply(plan, in: context)
            dismiss()
        } catch {
            importError = error.localizedDescription
        }
    }
}
