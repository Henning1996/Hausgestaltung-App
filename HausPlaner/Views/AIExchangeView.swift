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
    @State private var provider: AIProviderChoice = .standard
    @State private var isGenerating = false
    @State private var serverError: String?
    private let server = AIServerConfig.current.map { AIServerClient(config: $0) }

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
                    Text("Was soll die KI tun?")
                } footer: {
                    Text("Eure Wünsche, das Grundstück und das Budget gehen automatisch mit.")
                }

                Section {
                    Picker("KI", selection: $provider) {
                        ForEach(AIProviderChoice.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Als neuen Grundriss speichern", isOn: $asNewVariant)
                    Button(action: generate) {
                        HStack {
                            Label(isGenerating ? "KI plant …" : "Grundriss erstellen", systemImage: "sparkles")
                            if isGenerating {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isGenerating || server == nil)
                } header: {
                    Text("Erstellen")
                } footer: {
                    if let serverError {
                        Text(serverError).foregroundStyle(.red)
                    } else if server == nil {
                        Text(AIServerError.notConfigured.localizedDescription)
                    } else {
                        Text("Dauert meist ein bis drei Minuten. Die App bitte so lange geöffnet lassen.")
                    }
                }

                Section {
                  DisclosureGroup("Mit eigener KI (Kopieren/Einfügen)") {
                    Text("Für Fortgeschrittene: Anfrage kopieren, in ChatGPT oder Claude einfügen und die Antwort hier wieder einfügen.")
                        .font(.footnote).foregroundStyle(.secondary)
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

                    TextEditor(text: $answer)
                        .frame(minHeight: 160)
                        .font(.caption.monospaced())
                    Button("Aus Zwischenablage einfügen", systemImage: "doc.on.clipboard") {
                        answer = UIPasteboard.general.string ?? ""
                    }
                    Button("Grundriss übernehmen", systemImage: "square.and.arrow.down", action: importAnswer)
                        .disabled(answer.isBlank)
                    if let importError {
                        Text(importError).foregroundStyle(.red)
                    } else {
                        Text("Die komplette Antwort einfügen; die App sucht den passenden Teil selbst heraus.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                  }
                }
            }
            .navigationTitle("Mit KI ändern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                        .disabled(isGenerating)
                }
            }
            .onChange(of: instruction) { copied = false }
            .onChange(of: includeCurrentPlan) { copied = false }
        }
    }

    private func generate() {
        guard let server else { return }
        serverError = nil
        isGenerating = true
        let prompt = prompt
        Task {
            defer { isGenerating = false }
            do {
                let result = try await server.complete(task: "floorplan", prompt: prompt, provider: provider)
                let plan = try FloorPlanImporter.parse(result.text)
                adopt(plan)
            } catch {
                serverError = error.localizedDescription
            }
        }
    }

    private func importAnswer() {
        do {
            adopt(try FloorPlanImporter.parse(answer))
        } catch {
            importError = error.localizedDescription
        }
    }

    private func adopt(_ plan: FloorPlanExchange) {
        let target: Variant
        if asNewVariant {
            target = Variant(name: PlanMapping.uniqueName("\(variant.name) (KI)", in: project))
            context.insert(target)
            target.project = project
        } else {
            target = variant
        }
        target.apply(plan, in: context)
        dismiss()
    }
}
