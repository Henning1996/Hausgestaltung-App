import SwiftUI

/// „Eure Angaben“: alle Kapitel des Interviews zum Ändern; Fachwerte nur hinter „Genauer einstellen“.
struct AnswersView: View {
    @Bindable var project: Project
    /// Das ganze Interview noch einmal von vorn starten.
    var onRestart: () -> Void

    @State private var openChapter: InterviewChapter?
    @State private var sheetStep: GuideStep?

    var body: some View {
        List {
            Section {
                ForEach(InterviewChapter.allCases) { chapter in
                    let done = Interview.isAnswered(chapter, project: project)
                    let line = Interview.summaryLine(of: chapter, project: project)
                    Button { openChapter = chapter } label: {
                        HStack(spacing: 12) {
                            Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(done ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(chapter.title).foregroundStyle(Color.primary)
                                Text(line).font(.subheadline).foregroundStyle(Color.secondary).lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .accessibilityLabel("\(chapter.title): \(done ? "erledigt" : "noch offen"), \(line)")
                    .accessibilityHint("Öffnet dieses Kapitel zum Ändern")
                }
            } footer: {
                Text("Tippt ein Kapitel an, um eure Antworten zu ändern.")
            }
            Section {
                DisclosureGroup("Genauer einstellen") {
                    ForEach([GuideStep.size, .rooms]) { step in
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
                    Label("Interview von vorn durchgehen", systemImage: "arrow.counterclockwise")
                }
            }
        }
        .navigationTitle("Eure Angaben")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $openChapter) { chapter in
            InterviewView(project: project, only: chapter) { _ in openChapter = nil }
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
