import SwiftUI

/// „Eure Angaben“: die vier Schritte zum Ändern; Fachwerte nur hinter „Genauer einstellen“.
struct AnswersView: View {
    @Bindable var project: Project
    /// Das ganze Interview noch einmal von vorn starten.
    var onRestart: () -> Void

    @State private var openStep: FlowStep?
    @State private var sheetStep: GuideStep?

    var body: some View {
        List {
            Section {
                ForEach(FlowStep.allCases) { step in
                    Button { openStep = step } label: {
                        HStack(spacing: 12) {
                            Text("\(step.rawValue)")
                                .font(.subheadline.bold())
                                .foregroundStyle(Theme.onInk)
                                .frame(width: 26, height: 26)
                                .background(Theme.ink, in: Circle())
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(step.title).foregroundStyle(Color.primary)
                                Text(step.summary(project: project)).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .accessibilityLabel("\(step.title): \(step.summary(project: project))")
                    .accessibilityHint("Öffnet diesen Schritt zum Ändern")
                }
            } footer: {
                Text("Tippt einen Schritt an, um eure Angaben zu ändern.")
            }
            Section {
                NavigationLink {
                    WishesView(project: project)
                } label: {
                    let wishes = Interview.wishList(project: project)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Prüfbare Anforderungen")
                        Text("\(wishes.filter(\.must).count) Muss, \(wishes.filter { !$0.must }.count) wäre schön")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Jeder Entwurf wird daran geprüft. Hier legt ihr fest, was sein muss.")
            }
            Section {
                DisclosureGroup("Genauer einstellen") {
                    ForEach([GuideStep.size, .rooms, .sketch]) { step in
                        let status = project.status(of: step)
                        Button { sheetStep = step } label: {
                            HStack(spacing: 12) {
                                statusIcon(status)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(step.title).foregroundStyle(Color.primary)
                                    Text(status.text)
                                        .font(.subheadline)
                                        .foregroundStyle(isProblem(status) ? AnyShapeStyle(.orange) : AnyShapeStyle(Color.secondary))
                                }
                            }
                        }
                        .accessibilityLabel("\(step.title): \(statusWord(status)), \(status.text)")
                    }
                }
            }
            Section {
                Button(action: onRestart) {
                    Label("Alle vier Schritte durchgehen", systemImage: "arrow.counterclockwise")
                }
            }
        }
        .navigationTitle("Eure Angaben")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $openStep) { step in
            PlanFlowView(project: project, start: step, single: true) { _ in openStep = nil }
        }
        .sheet(item: $sheetStep) { StepSheet(step: $0, project: project) }
    }

    private func isProblem(_ status: StepStatus) -> Bool {
        if case .problem = status { return true }
        return false
    }

    private func statusWord(_ status: StepStatus) -> String {
        switch status {
        case .done: "erledigt"
        case .open: "noch offen"
        case .problem: "passt nicht"
        }
    }

    @ViewBuilder
    private func statusIcon(_ status: StepStatus) -> some View {
        switch status {
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .open: Image(systemName: "circle").foregroundStyle(.secondary)
        case .problem: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

/// Die Wünsche aus den Antworten: je Wunsch „muss“ oder „wäre schön“.
struct WishesView: View {
    @Bindable var project: Project

    var body: some View {
        let wishes = Interview.wishList(project: project)
        List {
            Section {
                ForEach(wishes) { wish in
                    Toggle(isOn: Binding(
                        get: { wish.must },
                        set: { Interview.setMust($0, wishID: wish.id, project: project) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(wish.label)
                            Text(wish.must ? "Muss" : "Wäre schön").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text(wishes.isEmpty
                     ? "Sobald ihr die vier Schritte durchgegangen seid, stehen hier die prüfbaren Anforderungen."
                     : "Eingeschaltet heißt „muss“: Entwürfe, die das nicht schaffen, zeigen wir nicht. Je mehr sein muss, desto weniger verschiedene Entwürfe sind möglich. Die Angaben selbst ändert ihr in den vier Schritten.")
            }
            Section {
                Label("Jeder Aufenthaltsraum hat ein Fenster nach draußen", systemImage: "checkmark.shield")
                Label("Die Treppe liegt an der Diele", systemImage: "checkmark.shield")
                Label("Eine Garage liegt am Hausrand vor der Einfahrt, ein Carport direkt dahinter", systemImage: "checkmark.shield")
            } header: {
                Text("Gilt immer")
            } footer: {
                Text("Diese Regeln eines Architekten prüft der Server bei jedem Entwurf.")
            }
        }
        .navigationTitle("Prüfbare Anforderungen")
        .navigationBarTitleDisplayMode(.inline)
    }
}
