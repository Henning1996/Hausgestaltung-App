# Geführter Ablauf (Teil 1 von 3) – Entwurf

Stand: 2026-12-06 · Leitsatz: **Die App fragt in der Reihenfolge, in der man ein Haus denkt – und jeder versteht jede Frage.**

## Warum

Henning findet die App unübersichtlich und nicht selbsterklärend. Es beginnt schon beim Grundstück: wie es
erfasst wird, wo das Haus steht, Einfahrt, Wohnfläche, Hausform. Heute sind diese Angaben über vier
gleichwertige Menüpunkte verstreut, tragen Fachnamen (Gebäudehülle x/y, Raumprogramm, Engine-Kandidat) und
die wichtigste Aktion – einen Grundriss erstellen – steht am Ende einer langen Liste.

Es wird genau **ein Haus** geplant. Deshalb: ein einmaliger, geführter Ablauf statt Projektverwaltung.

## Die drei Teile

| Teil | Inhalt | Dieses Dokument |
|---|---|---|
| 1 | Geführter Ablauf, Eingabe von Hand, Bauregeln als Felder, Alltagssprache | **ja** |
| 2 | Lageplan fotografieren/hochladen → KI liest Maße, Norden, Straße aus → Nutzer bestätigt | später |
| 3 | Unterlagen (z. B. Baugebiets-Broschüre) hochladen → KI zieht Bauregeln heraus → Nutzer bestätigt | später |

Teil 2 und 3 füllen nur Felder vor, die Teil 1 anlegt. Teil 1 muss dafür keine Server-Änderung enthalten.

## Ziele

1. Wer die App zum ersten Mal öffnet, wird ohne Vorwissen bis zum ersten Grundriss-Vorschlag geführt.
2. Jeder Schritt stellt **eine** Frage, zeigt eine Zeichnung dazu und hat einen Knopf „Weiter“.
3. Kein Fachwort ohne Erklärung; keine Koordinaten-Eingabe im normalen Weg.
4. Nach dem Ablauf gibt es eine Startseite „Mein Haus“, die zeigt, was erledigt ist und was als Nächstes kommt.
5. Die Bauregeln des Grundstücks werden sichtbar geprüft (Abstand, bebaubare Fläche, Geschosse, Einfahrt).
6. Keine Funktion geht verloren; Seltenes liegt unter „Erweitert“.

## Nicht-Ziele (Teil 1)

- Bilder oder Dokumente auslesen (Teil 2 und 3).
- Schiefe oder L-förmige Grundstücke – das Grundstück bleibt ein Rechteck.
- Obergeschoss planen (bleibt wie heute: Räume fürs OG kann man anlegen, geplant wird das EG).
- Änderungen an Server oder Planungs-Engine.
- Neues Farb-/Markendesign. Es bleibt bei den iOS-Standardelementen.

## Anti-Ziele

- Der Ablauf ist nur eine Hülle: man landet doch wieder in den alten Listen mit x/y-Feldern.
- Vorhandene Daten (Räume, Varianten, Ideen, Budget) sind nach dem Update weg oder nicht mehr erreichbar.
- Eine Regel wird als „eingehalten“ gezeigt, obwohl ihr Wert gar nicht eingegeben wurde.
- Man kann den Ablauf nicht verlassen oder einen Schritt nicht später ändern.

## Ansätze

- **A – Alles auf einmal** (Ablauf + Lageplan auslesen + Unterlagen auslesen): lange nichts Sichtbares, Auslese-Fehler blockieren alles.
- **B – Erst der Ablauf von Hand, dann das Auslesen in zwei weiteren Teilen** – **gewählt** (Henning, 2026-12-06). Jeder Teil kommt einzeln aufs iPhone; das Auslesen füllt später vorhandene Felder.
- **C – Nur Auslesen in die alte Oberfläche:** löst das eigentliche Problem nicht.

## So sieht es aus

### Start

- Kein Projekt vorhanden → Begrüßung („Wir planen jetzt Schritt für Schritt euer Haus. Dauert etwa 5 Minuten, alles lässt sich später ändern.“) → Ablauf.
- Projekt vorhanden → direkt „Mein Haus“. Die Projektliste entfällt. Gibt es mehrere Projekte, wird das zuletzt angelegte geöffnet; die anderen bleiben unter „Erweitert → Andere Projekte“ erreichbar (kein Datenverlust).

### Der Ablauf (6 Schritte)

Oben eine Fortschrittsanzeige „Schritt 2 von 6“, unten „Zurück“ und „Weiter“. „Weiter“ ist nie gesperrt; fehlende Angaben werden als offener Punkt auf „Mein Haus“ gezeigt. Oben rechts „Später“ beendet den Ablauf jederzeit.

```
1 Grundstück      Wie groß ist euer Grundstück?
                  [ Breite 20 m ] [ Tiefe 30 m ]      ← Zeichnung passt sich an
                  Wo ist Norden?   (Kompassrose zum Drehen)
                  An welcher Seite liegt die Straße? (Seite der Zeichnung antippen)
                  optional: Lageplan als Bild unterlegen

2 Bauregeln       Was ist auf dem Grundstück erlaubt?
                  „Steht im Bebauungsplan. Wenn ihr es nicht wisst: Standardwerte lassen.“
                  Abstand zur Grenze [3 m] · Bebaubar höchstens [40 %] ·
                  Versiegelt höchstens [60 %] · Vollgeschosse höchstens [2] ·
                  Dach [frei | flach]

3 Haus & Einfahrt Wo soll das Haus stehen?
                  Zeichnung: Grundstück, Straße, schraffierter Rand = hier darf nicht gebaut werden.
                  Haus mit dem Finger verschieben. Einfahrt an der Straßenseite antippen/verschieben.

4 Größe           Wie groß soll das Haus werden?
                  Wohnfläche [140 m²] · Geschosse [1 | 2]
                  Regler „eher breit ↔ eher tief“ (Fläche bleibt gleich), Zeichnung folgt.
                  Anzeige: „Bebaut 84 von 240 m² erlaubt ✓“

5 Räume & Wünsche Welche Räume braucht ihr?
                  Knopf „Vorschlag übernehmen“ (fertige Raumliste passend zur Wohnfläche)
                  Liste: Symbol · Name · Größe (−/+) · löschen; „Raum hinzufügen“
                  Anzeige: „Räume im Erdgeschoss zusammen 78 von 84 m²“
                  Textfeld: „Was ist euch sonst wichtig?“

6 Budget          Wie viel darf alles zusammen kosten?   [ 500.000 € ]
                  → großer Knopf „Grundriss-Vorschläge erstellen“
```

### „Mein Haus“ (Startseite nach dem Ablauf)

```
Mein Haus
[ kleine Zeichnung: Grundstück mit Haus, Einfahrt, Nordpfeil ]

▶ Grundriss-Vorschläge erstellen            ← ein großer Knopf, immer sichtbar

Eure Angaben
 ✓ Grundstück        20 × 30 m, Straße im Süden
 ✓ Bauregeln         3 m Abstand, 40 % bebaubar
 ! Haus & Einfahrt   Haus steht zu nah an der Grenze
 ✓ Größe             140 m², 2 Geschosse
 ○ Räume & Wünsche   noch keine Räume
 ✓ Budget            500.000 €

Meine Grundrisse
 ★ L-Form mit Hof · 142 m² · 398.000 €
 + Eigenen Grundriss zeichnen

Erweitert
```

- ✓ = ausgefüllt und in Ordnung, ! = widerspricht einer Regel (Text sagt welcher), ○ = noch offen.
- Ein Tipp auf eine Zeile öffnet genau diesen Schritt einzeln (gleicher Bildschirm wie im Ablauf, mit „Fertig“).
- Der große Knopf erklärt, was fehlt, wenn noch keine Räume da sind („Zuerst Räume anlegen“ führt zu Schritt 5).

### Grundriss-Vorschläge

Ein Einstieg statt drei. „Grundriss-Vorschläge erstellen“ öffnet die bisherige Ideen-Ansicht (KI entwirft, Engine konstruiert). Dort ändert sich nur die Sprache. Die beiden anderen Wege wandern nach „Erweitert“:

- „Schnelle Vorschläge ohne KI“ (bisher „Grundrisse berechnen“ / Kandidaten)
- „Mit eigener KI erstellen (Kopieren/Einfügen)“ (bisher „KI-Entwurf“ im Editor)

### Editor

Die fünf unbeschrifteten Symbole oben werden zu einer beschrifteten Leiste unten: **Prüfen · Hinzufügen · Möbel · Mehr**. Oben bleiben nur der Geschoss-Umschalter und der Favoriten-Stern. „Mehr“ enthält „Türen & Fenster neu setzen“ und „Mit KI ändern“. Der Umschalter „Räume | Öffnungen“ heißt „Räume | Türen & Fenster“; darunter eine Hilfezeile („Raum antippen zum Ändern, ziehen zum Verschieben“ bzw. „Wand antippen für neue Tür oder neues Fenster“).

### Wörterbuch (überall anzuwenden)

| Bisher | Neu |
|---|---|
| Projekt / Hausprojekte | Mein Haus |
| Projektbrief, Wünsche, Bereits entschieden | „Was ist euch sonst wichtig?“ (ein Feld) |
| Raumprogramm | Räume |
| Gebäudehülle / Hülle | Haus (Größe und Lage), „Grundfläche“ für die m² |
| Variante | Grundriss |
| Kandidat, Engine-Kandidat | Vorschlag |
| Idee entwickeln / Weiterentwickeln | Vorschläge erstellen / Anpassen |
| Als Variante übernehmen | „Diesen Grundriss nehmen“ |
| Engine rechnet … | „Grundriss wird berechnet …“ |
| Pflicht / Wunsch (Raum) | „Muss rein“ / „Wäre schön“ |
| Beziehung, benachbart, offen verbunden | „Was soll nebeneinander liegen?“, „nebeneinander“, „offen ineinander“ |
| Zielfläche, Toleranz, Mindestbreite | „Größe“; Toleranz und Mindestbreite nur unter „Erweitert“ |
| Flächenabweichung, Hüllenfläche | entfällt in der Karte; im Prüfbericht „Abweichung von der Wunschgröße“ |
| Prüfbericht: ✓ ✕ ! ○ mit Zahlen | „Alles in Ordnung“ / „3 Punkte passen nicht“ + Liste |
| „Prüfung bestanden (im implementierten Umfang)“ | „Geprüft: passt. (Nicht alles wird schon geprüft.)“ |
| Token-/Kostenangabe der KI | nur unter „Erweitert“ sichtbar |

## Daten

Neue Felder an `Project` (alle mit Standardwert, damit bestehende Daten ohne Migrationscode weiterlaufen):

- `streetSideRaw` – Seite des Grundstücks an der Straße: `top`/`right`/`bottom`/`left` der Zeichnung, Standard `bottom`.
- `drivewayOffset` (m entlang der Straßenseite, Mitte der Einfahrt), `drivewayWidth` (Standard 3 m).
- `targetLivingArea` (Standard 140), `storeyCount` (1 oder 2, Standard 1).
- Bauregeln: `ruleBoundaryDistance` (3), `ruleMaxBuiltShare` (0,4), `ruleMaxSealedShare` (0,6), `ruleMaxStoreys` (2), `ruleFlatRoofRequired` (false), `ruleMaxDrivewayWidth` (5), `rulesConfirmed` (false – erst nach Schritt 2 gelten die Regeln als „eingegeben“).
- `guideFinished` (false) – Ablauf einmal beendet oder übersprungen.

Vorhandene Felder werden weiterverwendet: `plotWidth/Depth`, `northDegrees`, `sitePlan…`, `envelopeX/Y/Width/Depth` (= Lage und Größe des Hauses), `programRooms`, `programRelations`, `wishes`, `budgetTotal`.

Für bestehende Projekte gilt `guideFinished = true`, wenn schon Räume oder Varianten vorhanden sind (kein erzwungener Ablauf für Henning).

`wishes`, `decisions` und der Freitext `roomProgram` werden nicht zusammengelegt: das neue Feld schreibt in `wishes`; `decisions` und `roomProgram` sind, falls nicht leer, unter „Erweitert → Notizen für die KI“ sichtbar und gehen wie bisher an die KI.

Straße, Einfahrt, Geschosse und Dachregel werden als Sätze an den KI-Kontext angehängt (im vorhandenen `brief`-Text), damit die Ideen sie berücksichtigen. Das Server-Format bleibt unverändert.

## Logik (reines Swift, mit Tests)

Neue Datei `Logic/SiteRules.swift`:

- `buildableRect(plot, boundaryDistance)` – Bereich, in dem das Haus stehen darf.
- `clampHouse(rect, into:)` – beim Ziehen bleibt das Haus im Grundstück; außerhalb des erlaubten Bereichs wird es rot, nicht blockiert.
- `footprint(livingArea, storeys)` – vorgeschlagene Grundfläche: Wohnfläche ÷ Geschosse × 1,2 (Wände und Flure; Faktor als Konstante).
- `houseSize(area, proportion)` – Breite/Tiefe aus Fläche und Regler, auf 0,5 m gerastet.
- `check(project-Werte) -> [RuleFinding]` – je Regel: `ok`, `violated(text)`, `unknown` (Regeln nicht bestätigt). Geprüft werden: Abstand zur Grenze, Anteil bebaut, Anteil versiegelt (Haus + versiegelte Außenflächen des Favoriten-Grundrisses, sonst nur Haus), Geschosszahl, Einfahrtsbreite, Haus im Grundstück.
- `stepStatus(step, project) -> done/open/problem(text)` für „Mein Haus“.
- `starterRooms(livingArea, storeys)` – Raumliste für „Vorschlag übernehmen“ (drei Größenstufen: bis 110, bis 160, darüber), lokal, ohne Server. Die bisherige Server-Vorlage „Referenz-Erdgeschoss“ bleibt unter „Erweitert“.

## Bildschirme und Dateien

Neu: `HomeView` (Mein Haus), `GuideView` (Rahmen mit Fortschritt), je Schritt ein View (`PlotStepView`, `RulesStepView`, `PlacementStepView`, `SizeStepView`, `RoomsStepView`, `BudgetStepView`), `SiteSketch` (Zeichnung Grundstück/Haus/Straße/Einfahrt/Nordpfeil, in Schritt 1, 3, 4 und auf „Mein Haus“ verwendet), `AdvancedView` (Erweitert).

Umgebaut: `HausPlanerApp` (Start), `ProjectView`/`ProjectListView` (gehen in `HomeView`/`AdvancedView` auf), `ProgramView` (Inhalte verteilen sich auf Schritt 5 und Erweitert), `PlotView`, `BriefView`, `BudgetView` (Budget-Schritt zeigt nur die eine Zahl; die bisherige Budget-Seite heißt „Kosten im Detail“ und ist von „Mein Haus“ aus erreichbar), `VariantEditorView` (Leiste), `IdeasView`, `IdeaCard`, `RefineView`, `CandidatesView`, `ReportView`, `AIExchangeView` (nur Texte bzw. Einstieg).

Jeder Schritt-View funktioniert in zwei Rahmen: im Ablauf (Weiter/Zurück) und einzeln von „Mein Haus“ aus (Fertig).

## Dem Umsetzer überlassen

- Genaue Gestaltung der Zeichnung (Farben, Schraffur) und der Gesten, solange Ziehen mit einem Finger funktioniert und die Zeichnung auf einem iPhone ohne Scrollen passt.
- Inhalt der drei Start-Raumlisten.
- Aufteilung in Dateien innerhalb `Views/`.
- Bedienungshilfen: jedes Element der Zeichnung braucht eine Alternative per Feld unter „Genau eingeben“ (Abstand von links / von der Straße in Metern), auch als VoiceOver-Weg.

## Fertig, wenn

- Frische Installation: Begrüßung → 6 Schritte → Vorschläge, ohne dass ein Wort aus der linken Spalte des Wörterbuchs erscheint.
- Hennings bestehende Daten erscheinen unverändert unter „Mein Haus“.
- Tests für `SiteRules` laufen; die vorhandenen Tests laufen weiter.
- Im Simulator geprüft: iPhone, heller und dunkler Modus, große Schrift.

## Meine Festlegungen (nicht von Henning entschieden, bitte gegenlesen)

1. Standard-Einstieg für Vorschläge ist der KI-Weg („Ideen“); der schnelle Weg ohne KI liegt unter „Erweitert“.
2. „Variante“ heißt künftig „Grundriss“, „Kandidat“ heißt „Vorschlag“.
3. Regelverstöße warnen nur, sie sperren nichts.
4. Die Hausform wird nicht abgefragt: die Vorschläge bringen verschiedene Formen mit. Wer eine bestimmte will, schreibt es ins Wunschfeld.
5. Standardwerte der Bauregeln stammen aus der Broschüre „Silberweg West“ (3 m, 40 %, 60 %, Einfahrt 5 m).
6. Grundfläche = Wohnfläche ÷ Geschosse × 1,2.
7. Bei mehreren vorhandenen Projekten öffnet die App das zuletzt angelegte.
