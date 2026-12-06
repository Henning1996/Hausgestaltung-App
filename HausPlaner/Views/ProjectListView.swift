import SwiftData
import SwiftUI

struct ProjectListView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Project.createdAt) private var projects: [Project]

    var body: some View {
        NavigationStack {
            List {
                ForEach(projects) { project in
                    NavigationLink(value: project) {
                        VStack(alignment: .leading) {
                            Text(project.name).font(.headline)
                            Text("\(project.variants?.count ?? 0) Varianten")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    for index in offsets { context.delete(projects[index]) }
                }
            }
            .overlay {
                if projects.isEmpty {
                    ContentUnavailableView(
                        "Noch kein Projekt",
                        systemImage: "house",
                        description: Text("Lege euer Hausprojekt an, um mit Grundstück und Grundriss zu starten.")
                    )
                }
            }
            .safeAreaInset(edge: .bottom) {
                Text(versionLabel)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 4)
            }
            .navigationTitle("Hausprojekte")
            .navigationDestination(for: Project.self) { ProjectView(project: $0) }
            .toolbar {
                Button("Neues Projekt", systemImage: "plus", action: addProject)
            }
        }
    }

    private var versionLabel: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "HausPlaner \(version) (\(build)) · Testversion"
    }

    private func addProject() {
        let project = Project(name: "Unser Haus")
        context.insert(project)
        let variant = Variant(name: "Variante A")
        context.insert(variant)
        variant.project = project
    }
}
