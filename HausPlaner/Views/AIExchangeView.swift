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
    @State private var failure: AIFailure?
    @State private var triedProviders: Set<AIProviderChoice> = []

    /// Vorschläge zum Antippen: Viele wissen nicht, was sie der KI schreiben können.
    private static let examples = ["Günstiger machen", "Küche größer", "Fenster ins Bad", "Wohnen zur Terrasse", "Ein Zimmer mehr"]

    /// Die nächste KI, die noch nicht versucht wurde.
    private var nextProvider: AIProviderChoice? {
        AIProviderChoice.allCases.first { $0 != .standard && $0 != provider && !triedProviders.contains($0) }
    }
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
                    TextField("z. B. Küche 2 m breiter, oder: Bad mit Fenster",
                              text: $instruction, axis: .vertical)
                        .lineLimit(2...6)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.examples, id: \.self) { example in
                                Button(example) {
                                    instruction = instruction.isBlank ? example : "\(instruction), \(example.lowercased())"
                                }
                                .buttonStyle(.bordered)
                                .buttonBorderShape(.capsule)
                                .controlSize(.small)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 0))
                    Toggle("Vom jetzigen Grundriss ausgehen", isOn: $includeCurrentPlan)
                } header: {
                    Text("Was soll sich ändern?")
                } footer: {
                    Text("Schreibt es so, wie ihr es einem Architekten sagen würdet. Eure Wünsche, das Grundstück und das Budget gehen automatisch mit.")
                }

                Section {
                    Toggle("Als neuen Grundriss speichern", isOn: $asNewVariant)
                    Picker("KI", selection: $provider) {
                        ForEach(AIProviderChoice.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.menu)
                    Button(action: generate) {
                        HStack {
                            Label(isGenerating ? "KI plant … (ein bis drei Minuten)" : "Änderung erstellen", systemImage: "sparkles")
                                .font(.headline)
                            if isGenerating {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isGenerating || server == nil || instruction.isBlank)
                    if let failure {
                        VStack(alignment: .leading, spacing: 8) {
                            Label(failure.text, systemImage: "exclamationmark.triangle.fill")
                                .font(.subheadline).foregroundStyle(.red)
                            if failure.otherProviderHelps, let next = nextProvider {
                                Button("Mit \(next.label) versuchen") {
                                    provider = next
                                    generate()
                                }
                                .buttonStyle(.borderedProminent)
                            }
                            if let detail = failure.detail {
                                DisclosureGroup("Technische Details") {
                                    Text(detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                                }
                                .font(.caption)
                            }
                        }
                    }
                } header: {
                    Text("Erstellen")
                } footer: {
                    if server == nil {
                        Text(AIServerError.notConfigured.localizedDescription)
                    } else if instruction.isBlank {
                        Text("Schreibt oben zuerst, was sich ändern soll.")
                    } else if asNewVariant {
                        Text("Euer jetziger Grundriss bleibt erhalten; das Ergebnis kommt als weiterer Grundriss dazu. Die App bitte so lange geöffnet lassen.")
                    } else {
                        Text("Das Ergebnis ersetzt den jetzigen Grundriss. Die App bitte so lange geöffnet lassen.")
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
        failure = nil
        triedProviders.insert(provider)
        isGenerating = true
        let prompt = prompt
        Task {
            defer { isGenerating = false }
            do {
                let result = try await server.complete(task: "floorplan", prompt: prompt, provider: provider)
                let plan = try FloorPlanImporter.parse(result.text)
                adopt(plan)
            } catch {
                failure = AIFailure(error)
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
