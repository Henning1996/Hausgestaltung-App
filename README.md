# HausPlaner

Private iOS-App für die Planung unseres Hauses: Grundriss, Grundstück mit Einfahrt, Carport und Garten, später Innendesign und 3D. Jede Planungsentscheidung zeigt sofort ihre Kosten gegen das Budget.

Konzept: siehe Projekt-Dokument „Konzept: Hausdesign-App“.

## Stand (Grundgerüst, Stufe 1)

- **Projekte und Varianten:** mehrere Hausvarianten pro Projekt, duplizieren, Favorit markieren.
- **Projektbrief:** Raumprogramm, Wünsche, bereits getroffene Entscheidungen. Geht bei jeder KI-Anfrage mit, damit kein Kontext verloren geht.
- **Grundstück:** Maße, Nordrichtung, Lageplan als Bild oder PDF importieren und maßstäblich einpassen.
- **2D-Editor:** Räume (EG/OG) und Außenflächen (Einfahrt, Carport, Terrasse, Rasen …) als Rechtecke, verschieben im 10-cm-Raster, Maße per Eingabe, Zoom per Pinch.
- **Live-Kosten:** Raumfläche × Baukosten pro m², Außenflächen × Preis pro m², eigene Positionen; Ampel gegen Budget und Puffer; Budget-Kategorien frei wählbar.
- **KI-Entwurf per Kopieren und Einfügen:** Die App baut eine Anfrage mit Projektbrief, Grundstück und aktuellem Plan. In ChatGPT oder Claude einfügen, Antwort zurück einfügen, die App liest den JSON-Block und zeichnet den Grundriss (als neue Variante oder in die aktuelle).

Die Kostenwerte für Außenflächen und Baukosten sind **Platzhalter** und müssen durch eigene Recherche oder Angebote ersetzt werden.

## Starten (auf dem Mac)

Voraussetzungen: macOS mit aktuellem Xcode, [Homebrew](https://brew.sh).

```bash
brew install xcodegen
git clone https://github.com/Henning1996/Hausgestaltung-App.git
cd Hausgestaltung-App
xcodegen generate
open HausPlaner.xcodeproj
```

Das Xcode-Projekt wird aus `project.yml` erzeugt und nicht eingecheckt. Nach dem Ändern von `project.yml` oder dem Hinzufügen von Dateien einfach `xcodegen generate` erneut ausführen.

In Xcode:

1. Ziel „HausPlaner“ wählen, unter *Signing & Capabilities* das eigene Team (Apple-ID) eintragen.
2. iPhone per Kabel anschließen oder einen Simulator wählen, dann ▶︎ (⌘R).
3. Tests: ⌘U.

## Aufbau

```
HausPlaner/
  App/        App-Einstieg, SwiftData-Container
  Models/     SwiftData-Modelle (Project, Variant, Room, OutdoorArea, CostItem)
  Logic/      reines Swift ohne UI: KI-Austauschformat, Anfrage-Bau, Kostenrechnung
  Views/      SwiftUI-Oberfläche
HausPlanerTests/  Unit-Tests für Logic/
project.yml   XcodeGen-Projektdefinition
```

## KI-Austauschformat

Maße in Metern, (0, 0) = linke obere Ecke des Grundstücks, x nach rechts, y nach unten.

```json
{
  "rooms": [
    { "name": "Wohnen", "type": "living", "x": 6, "y": 8, "width": 6, "depth": 5, "floor": 0 }
  ],
  "outdoor": [
    { "name": "Einfahrt", "kind": "driveway", "x": 0, "y": 0, "width": 3, "depth": 8 }
  ],
  "notes": "Begründung"
}
```

Dasselbe Format kann später ein eigener Server (Claude Code oder `codex exec --output-schema`) liefern, dann entfällt das Kopieren.

## Nächste Schritte

- Gemeinsame Nutzung zu zweit (Projektdatei in iCloud Drive, später CloudKit-Freigabe)
- Türen, Fenster und Wände statt reiner Raumrechtecke
- Räume per Ziehen an den Ecken vergrößern
- KI-Recherche für Kostenwerte
