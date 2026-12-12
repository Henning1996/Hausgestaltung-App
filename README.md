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
- **Raumprogramm (Version 0.3.0):** Pflicht- und Wunschräume mit Zielfläche, Toleranz und Mindestbreite, Raumbeziehungen und Gebäudehülle werden im Projekt gespeichert; Vorlagen kommen vom Server.
- **Grundriss-Engine:** „Grundriss erstellen“ lässt den Server mehrere maßstäbliche Kandidaten berechnen. Kandidaten lassen sich vergleichen und als Variante übernehmen; unlösbare Programme werden erklärt.
- **Prüfen:** Im Varianten-Editor prüft der Knopf „Prüfen“ die Variante gegen das Raumprogramm. Der Bericht trennt bestanden, Warnungen, nicht bestanden und nicht geprüft; durchgefallene Räume sind im Plan rot umrandet, bis die Variante geändert wird. Räume ohne Programmbezug werden als „nicht geprüft“ ausgewiesen.
- **Grundriss-Optik (Version 0.4.0):** Kandidaten-Vorschau und Editor zeichnen den Grundriss im Architektur-Stil: Außenwände 30 cm, Innenwände 11,5 cm, Türen mit Aufschlag, Haustür, Durchgänge, Fenster nach Himmelsrichtung und Raumtyp sowie Möbel je Raumtyp (Schalter „Möbel“, gilt überall). Türen und Fenster werden je Variante gespeichert und beim ersten Öffnen automatisch gesetzt. Im Editor-Modus „Öffnungen“ lassen sie sich antippen und ändern (Art, Breite, Aufschlag, Band, löschen), entlang der Wand verschieben und per Tippen auf eine Wand ergänzen (Außenwand → Fenster, Innenwand → Tür); „Türen & Fenster neu setzen“ plant alles neu. Hinweise nennen unerreichbare Räume, Räume ohne Fenster und Öffnungen, die nach dem Verschieben eines Raums nicht mehr auf einer Wand liegen.
- **Ideen und Weiterentwickeln (Version 0.5.0):** „Ideen“ lässt die KI mehrere Hausideen mit Titel und Kurzbeschreibung entwerfen; die Engine konstruiert und prüft jeden Grundriss. Ideen lassen sich blättern, vergleichen und als Variante übernehmen. „Weiterentwickeln“ hält gewählte Räume fest (antippen), nimmt optional einen Wunsch entgegen und berechnet zwei Vorschläge; frühere Schritte lassen sich wieder aufrufen. Der Verbrauch der KI wird angezeigt.
- **Skizze (Version 0.17.0):** Vor dem Erstellen von Vorschlägen lassen sich die Erdgeschoss-Räume grob „puzzeln“: Die Diele liegt schon da, an jeder Seite zeigt ein [+] die Räume, die dort andocken können. Räume lassen sich größer (125 %), kleiner (80 %) machen oder entfernen; Hinweise nennen ein Gäste-WC abseits der Diele und Räume ohne Fenster. Die Skizze ist freiwillig, wird einmal angeboten und ist auch unter „Eure Angaben“ → „Genauer einstellen“ erreichbar. Der Abschnitt „Was soll nebeneinander liegen?“ im Räume-Schritt entfällt; gespeicherte Beziehungen bleiben erhalten.
- **Verständlicher und zum Weitergeben (Version 0.18.0):** Ein Entwurf lässt sich „Als PDF teilen“: Grundriss mit Außenmaßen, Lage auf dem Grundstück, Raumliste (Erdgeschoss zuerst), Kosten und Wünsche, mit Hinweis, dass es ein Vorentwurf ist. Zahlen lassen sich deutsch eingeben („2,5“, „500.000“) und werden auf sinnvolle Werte begrenzt; das Feld nennt den möglichen Bereich. Schrumpft das Grundstück, rückt das Haus mit („Haus passend hinstellen“). Der Prüfbericht blendet Platzhalter aus, ein Carport außerhalb gilt nicht als fehlender Raum, und Fehlermeldungen des Servers sind übersetzt. Ändern sich die Angaben, weisen die Vorschläge darauf hin, dass sie nicht mehr passen. Dazu eine Legende für die Farben im Plan, klarere Texte im Interview, bei den Kosten („So setzt sich die Schätzung zusammen“) und beim Ändern mit KI.
- **Grundriss in 3D (Version 0.19.0):** Im Entwurf schaltet oben rechts „2D | 3D“ zwischen Zeichnung und 3D-Modell um. Das Modell zeigt das gewählte Geschoss aufgeschnitten ohne Decke: weiße Wände mit dunkler Oberkante, Fenster, offene Türen, Dielen- und Fliesenböden je Raumart, Möbel (Schalter „Möbel“ gilt auch hier), Treppe, Terrasse und Garten. Ein Finger dreht, zwei Finger verschieben, Spreizen zoomt; dazu „Schräg“, „Von oben“, +/− und „Wände niedrig“ für den freien Blick in die Räume. Geändert wird weiter in 2D, das Modell zeigt immer den aktuellen Stand. Die bisherige Ansicht des ganzen Hauses mit Dach, Sonne und Durchgehen bleibt unter „Mehr“.
- **Neues Design nach den Wireframes (Version 0.21.0):** Schlicht schwarz-weiß mit Blau für Kosten und Hauptaktion. Statt des Interviews führen vier Schritte zum Grundriss: **Grundstück** (Lageplan hochladen oder Breite und Tiefe eingeben), **Anforderungen** (Wohnfläche, Etagen, Zahl der Schlafzimmer, Bäder und Hauswirtschaftsräume, Technik mit HWR zusammen, Muss-Kriterien Garage, Keller, Homeoffice, Barrierefrei, Gäste-WC, Terrasse und eigene Anforderungen), **Raumverbindungen** (welche Räume offen oder mit Tür nebeneinanderliegen) und **Wünsche** (Wunschliste in sieben Bereichen zum Abhaken, dazu eigene Wünsche). Unten zeigt jeder Schritt die geschätzten Kosten, „Grundriss generieren“ startet die Vorschläge. Aus den Anforderungen entsteht die Raumliste passend zur Wohnfläche; Wünsche und Muss-Kriterien gehen an die KI. Startseite und Editor zeigen die Kostenleiste unten, die Kostenübersicht beginnt mit der Gesamtsumme samt Spanne. Unter „Eure Angaben“ lässt sich jeder Schritt einzeln ändern.
- **Startseite und Grundriss nach den Wireframes (Version 0.22.0):** Gibt es einen Entwurf, ist der Grundriss die Startseite: oben „Erdgeschoss ▾“ und „2D | 3D | Lage“, in der Mitte der Plan auf Raster (Räume antippen, Haustür blau), unten der gewählte Raum mit Maßen, offen verbundenem Nachbarraum und „Raum bearbeiten“ (öffnet den Editor) sowie die Kostenleiste. „Lage“ zeigt das Grundstück schwarz-weiß mit schraffierten Abstandsflächen, das Haus blau und Garage/Einfahrt grau; darunter wählt ihr, wohin die Haustür zeigt. „3D“ zeigt das Geschossmodell. Ohne Entwurf zeigt die Startseite die vier Schritte und „Grundriss generieren“. Alles Weitere (Angaben, Kosten, Vorschläge, engere Auswahl, Garten/KI/PDF, Skizze, Erweitert) liegt im Menü oben links.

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

## KI-Server (`server/`)

Python-Dienst (FastAPI) mit zwei Aufgaben: die KI direkt anfragen (Claude und/oder ChatGPT) und die Planungs-Engine (Konzept: `docs/konzept/ki-hausplaner-konzept.md`). Die Engine erzeugt aus einem strukturierten Raumprogramm mit OR-Tools CP-SAT mehrere Grundriss-Kandidaten und prüft jeden deterministisch (`PASS`/`FAIL`/`WARNING`/`NOT_CHECKED`); unlösbare Programme werden mit Begründung abgelehnt. Läuft im Docker auf dem Strato-Server unter `/opt/hausplaner`, Port 4020 (vorerst ohne Domain und HTTPS).

- `GET /health` – Lebenszeichen
- `GET /v1/config` – welche KI eingerichtet ist und welche je Aufgabe Standard ist
- `POST /v1/ai/complete` – `{ "task": "floorplan", "prompt": "…", "provider": "anthropic" | "openai" (optional) }`
- `POST /v1/plan/solve` – `{ "program": {…}, "candidates": 1–5, "timeLimitS": 1–30 }` → Status `OK`/`INFEASIBLE`/`TIMEOUT`, Kandidaten mit Prüfbericht
- `POST /v1/plan/validate` – `{ "program": {…}, "layout": {…}, "previousLayout"?, "lockedIds"? }` → Prüfbericht
- `GET /v1/plan/fixtures`, `GET /v1/plan/fixtures/{id}` – Test-Raumprogramme (`klein`, `referenz-eg`, `zu-gross`, `zu-schmal`)
- `POST /v1/plan/concepts` nimmt optional `sketch` (`{ "rooms": [{ "id", "xMm", "yMm", "widthMm", "depthMm" }] }`, eine grobe Skizze des Erdgeschosses) an: Daraus entsteht ohne KI der Vorschlag „Eure Skizze“ als erstes Ergebnis, und die Nachbarschaften der Skizze gelten als Wunsch für alle Ideen der KI.

Datenmodell (`server/hausplaner/model/schema.py`): ganzzahlige Millimeter, feste Raum-IDs, Pflicht/Wunsch, Raumbeziehungen. Phase 1 platziert nur das Erdgeschoss; Wände, Türen, Treppen und Baugrenzen sind noch nicht geprüft und stehen im Bericht als `NOT_CHECKED`. Laufwege werden geprüft (`circulation.reachable`, `circulation.living`) und vom Solver eingehalten: Kein Weg führt durch Schlaf-, Kinder- oder Badezimmer, und Wohnen oder Essen liegt direkt an der Diele. Als Gartenseite zählt eine Hausseite erst ab 5 m freier Tiefe, ohne Carport und Einfahrt.

Alle `/v1`-Aufrufe brauchen `Authorization: Bearer <APP_TOKEN>`. Einstellungen in `/opt/hausplaner/.env` (Vorlage: `server/.env.example`), danach `docker compose up -d` im Ordner. Tests: `cd server && uv run pytest`.

Die App liest Server-Adresse und App-Schlüssel beim Bauen aus `Config/Secrets.xcconfig` (nicht eingecheckt, Vorlage: `Config/Secrets.example.xcconfig`). Ohne diese Datei baut die App trotzdem; der Knopf „Grundriss erstellen“ ist dann gesperrt.

Deploy: `rsync -a --delete --exclude .venv --exclude __pycache__ --exclude .pytest_cache --exclude .env server/ strato:/opt/hausplaner/ && ssh strato 'cd /opt/hausplaner && docker compose up -d --build'`
