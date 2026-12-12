import SwiftUI

/// Schritt 3: Haus aufs Grundstück schieben, Einfahrt an der Straße setzen.
struct PlacementStepView: View {
    @Bindable var project: Project
    /// Im Interview fragt das Kapitel „Draußen“ nach dem Auto; dort entfällt die Frage hier.
    var showParking = true

    private var housePlacementViolated: Bool {
        findings.contains { finding in
            guard [.insidePlot, .boundaryDistance].contains(finding.id), case .violated = finding.state else { return false }
            return true
        }
    }

    private var findings: [RuleFinding] {
        SiteRules.check(project.siteInput).filter { [.insidePlot, .boundaryDistance, .drivewayWidth].contains($0.id) }
    }

    var body: some View {
        Form {
            StepHeader(question: "Wo soll das Haus stehen?",
                       explanation: "Schiebt das Haus mit dem Finger. Das Haus muss aus dem schraffierten Rand herausbleiben, die Einfahrt darf dort liegen. Die Einfahrt verschiebt ihr an der Straße; am runden Griff zieht ihr sie länger, zum Beispiel bis zu einem Haus weiter hinten.")
            Section {
                SiteSketch(project: project, showSetback: project.rulesConfirmed, interaction: .moveHouseAndDriveway, height: 360)
                    .listRowBackground(Color.clear)
                RuleFindingsList(findings: findings, okText: "Das Haus steht richtig.")
                if housePlacementViolated {
                    Button("Haus passend hinstellen", systemImage: "arrow.up.and.down.and.arrow.left.and.right") {
                        withAnimation { project.placeHouseSensibly() }
                    }
                }
            }
            Section {
                Toggle("Die App darf das Haus verschieben", isOn: $project.houseFreePlacement)
            } footer: {
                Text(project.houseFreePlacement
                     ? "Die Entwürfe dürfen das Haus verschieben: Es rückt möglichst nach Norden, damit der Garten im Süden und Westen groß und sonnig bleibt."
                     : "Das Haus bleibt in jedem Entwurf dort, wo ihr es hingeschoben habt. Ändert sich die Hausgröße, bleibt die Ecke stehen, die am nächsten an der Grundstücksgrenze liegt.")
            }
            Section {
                Picker("Haustür", selection: $project.entranceSide) {
                    ForEach(EntranceSide.allCases) { Text($0.label).tag($0) }
                }
            } header: {
                Text("Wo soll die Haustür sein?")
            } footer: {
                Text("Die Diele wird an diese Hausseite geplant. „Links“ und „rechts“ gelten, wenn ihr von der Straße aufs Haus schaut. Das ganze Haus drehen könnt ihr später bei einem Vorschlag unter „Anpassen“.")
            }
            if showParking {
                Section {
                    Picker("Stellplatz am Haus", selection: $project.parking) {
                        ForEach(ParkingChoice.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text("Garage oder Carport?")
                } footer: {
                    Text(project.parking == .carport
                         ? "Der Carport (etwa 3 × 6 m) steht direkt hinter der Einfahrt und darf im Grenzabstand stehen. Er gehört nicht zum Haus."
                         : "Eine Garage wird als Raum am Haus mitgeplant, auf der Seite der Einfahrt (etwa 3,5 × 6 m). Bei „Keiner“ ändert sich nichts.")
                }
            }
            Section {
                DisclosureGroup("Genau eingeben") {
                    LabeledNumberField(title: "Haus: Abstand von links (m)", value: $project.envelopeX)
                    LabeledNumberField(title: "Haus: Abstand von oben (m)", value: $project.envelopeY)
                    LabeledNumberField(title: "Einfahrt: Mitte (m)", value: $project.drivewayOffset)
                    LabeledNumberField(title: "Einfahrt: Breite (m)", value: $project.drivewayWidth)
                    LabeledNumberField(title: "Einfahrt: Länge (m)", value: $project.drivewayLength)
                }
            } footer: {
                Text("Die Einfahrt-Mitte zählt entlang der Straßenseite, von links bzw. von oben.")
            }
        }
    }
}
