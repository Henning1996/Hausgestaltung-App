import SwiftUI

/// Projektbrief: das Gedächtnis des Projekts.
struct BriefView: View {
    @Bindable var project: Project

    var body: some View {
        Form {
            Section {
                TextEditor(text: $project.roomProgram)
                    .frame(minHeight: 120)
            } header: {
                Text("Raumprogramm")
            } footer: {
                Text("Welche Räume braucht ihr, und wie groß ungefähr? Zum Beispiel: Wohnen/Essen/Küche offen, ca. 45 m²; 3 Schlafzimmer; 2 Bäder; Hauswirtschaftsraum.")
            }

            Section {
                TextEditor(text: $project.wishes)
                    .frame(minHeight: 120)
            } header: {
                Text("Wünsche")
            } footer: {
                Text("Zum Beispiel: ebenerdig, Schlafzimmer Richtung Osten, Terrasse nach Süden, Carport mit Abstellraum.")
            }

            Section {
                TextEditor(text: $project.decisions)
                    .frame(minHeight: 120)
            } header: {
                Text("Bereits entschieden")
            } footer: {
                Text("Was die KI nicht mehr ändern soll. Zum Beispiel: Einfahrt von der Straße im Westen, Hauptgebäude maximal 12 m breit.")
            }
        }
        .navigationTitle("Projektbrief")
    }
}
