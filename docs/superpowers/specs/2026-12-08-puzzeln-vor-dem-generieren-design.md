# Puzzeln vor dem Generieren – Entwurf

Stand: 8.12.2026 (L-Form für den Skizzen-Vorschlag ergänzt, von Henning so gewünscht; Lage über Richtungen statt Vorlage, nach Versuchen mit Teil-Skizzen) · Schritt 2 von 3 (nach „Laufwege + Gartenseite“, vor „Oberfläche entschlacken“)

## Warum

Die Vorschläge der App treffen oft nicht, was Henning sich vorstellt. Er hat ein grobes Bild im
Kopf („Diele hier, daneben Essen, dahinter Küche“), kann es der App aber nur über die Liste
„Was soll nebeneinander liegen?“ mitteilen. Die ist mühsam und sagt nichts über die Lage.

Er will vor dem Generieren seinen groben Grundriss **hinpuzzeln**: mit der Diele anfangen, Raum
für Raum andocken, nichts hin- und herziehen. Daraus entstehen 3 Vorschläge.

## Ziele

- In unter einer Minute eine grobe Aufteilung des Erdgeschosses vorgeben, nur durch Tippen.
- Ein Vorschlag arbeitet genau diese Skizze aus; zwei weitere dürfen freier sein, behalten aber
  die Nachbarschaften (Entscheidung „2C“).
- Der Schritt ersetzt die Liste „Was soll nebeneinander liegen?“.

## Nicht-Ziele

- Kein Ziehen, kein freies Zeichnen, keine Maße eingeben.
- Keine Türen, Fenster oder Wände in der Skizze – das macht weiter die Ausarbeitung.
- Kein Obergeschoss in der Skizze (erste Fassung: nur Erdgeschoss).
- Keine Lage **entlang** einer Seite wählen (oben/mittig/unten). Nur die Seite.

## Anti-Ziele

- Die Skizze darf kein Pflichtschritt werden. „Überspringen“ erzeugt Vorschläge wie bisher.
- Der Skizzen-Vorschlag darf die festen Regeln nicht umgehen (Laufwege, Gäste-WC an der Diele,
  Flächen, Baufenster). Geht die Skizze nicht auf, sagt die App warum, statt etwas Falsches zu bauen.
- Keine Geometrie-Logik im KI-Prompt. Die KI bekommt die Skizze nur als Daten.

## So sieht es aus

```
        ┌─────────┐
        │   [+]   │
┌───────┼─────────┼───────┐
│  [+]  │  Diele  │ Essen │ [+]
└───────┼─────────┼───────┘
        │   [+]   │  [+]
        └─────────┘
  Haustür ▲

Noch offen:  Wohnen · Küche · Büro · WC · HWR · Treppe
[ Überspringen ]                    [ Vorschläge erstellen ]
```

- Die Diele (der Eingangsraum) liegt schon da. Die Haustür-Seite kommt aus den Angaben; die
  Skizze ist so ausgerichtet wie der Grundriss später.
- An jeder freien Raumseite steht ein **[+]**. Tippen → Raum aus „Noch offen“ wählen → er dockt an.
- Mehrere Räume an derselben Seite sind erlaubt; sie reihen sich in der Reihenfolge des Andockens auf.
- Jeder Raum ist ein Kästchen in seiner ungefähren Größe (Zielfläche aus dem Raumprogramm).
- Raum antippen: **größer**, **kleiner**, **entfernen**. Drei Größenstufen: 80 %, 100 %, 125 %
  der Zielfläche. Die Stufe gilt für die Anfrage, das Raumprogramm selbst bleibt unverändert.
- Wer einen Raum entfernt, entfernt auch die Räume, die nur an ihm hängen (mit Rückfrage).
- Nicht platzierte Räume verteilt die Ausarbeitung selbst. Man kann nach drei Räumen aufhören.
- Passt ein Raum an einer Seite nicht mehr hin (er würde einen anderen überdecken), wird das
  [+] dort nicht angeboten.

## Ansätze

1. **Nur Nachbarschaften ableiten (App-seitig).** Die App macht aus der Skizze Beziehungen
   („nebeneinander“) und schickt die bisherige Anfrage. Kein Server-Umbau. Aber die Lage geht
   verloren – der Vorschlag „nah an der Skizze“ (2C) ist so nicht möglich.
2. **Skizze als eigenes Datenfeld an den Server (gewählt).** Die Anfrage bekommt ein Feld
   `sketch` mit den Kästchen. Der Server baut daraus (a) ohne KI einen Vorschlag „Eure Skizze“,
   der die Lage hält, und (b) gibt die Nachbarschaften an die freien KI-Ideen weiter.
   Passt zum Grundsatz „KI plant, Engine konstruiert“ und nutzt vorhandene Teile des Rechners.
3. **Skizze in der App zu einem Grundriss ausrechnen und über „Weiterentwickeln“ schicken.**
   Doppelt die Rechenlogik in der App und umgeht die Regeln des Servers. Verworfen.

Henning hat das Wie mir überlassen; gewählt ist Ansatz 2.

## Aufbau

### App

- **Skizzen-Modell** (reine Logik, testbar): eine geordnete Liste von Andock-Schritten
  `(Raum, Elternraum, Seite, Größenstufe)`. Daraus berechnet eine reine Funktion die Kästchen
  auf einem Raster (Position, Breite, Tiefe) und die freien [+]-Stellen. Dieselbe Eingabe
  ergibt immer dasselbe Bild.
- **Speichern:** am Projekt, als ein optionales Datenfeld (kein neues Datenbank-Modell), damit
  alte Projekte unverändert laden.
- **Bildschirm „Skizze“:** neuer Schritt nach „Räume“ im Ablauf und einzeln von „Mein Haus“
  aus erreichbar. Vor dem ersten Erstellen von Vorschlägen wird er einmal angeboten.
- **Räume-Schritt:** der Abschnitt „Was soll nebeneinander liegen?“ entfällt in der Oberfläche.
  Bereits gespeicherte Beziehungen bleiben in den Daten und werden weiter mitgeschickt.
- **Anfrage:** `sketch` geht mit an `/v1/plan/concepts`, wenn mindestens ein Raum angedockt ist.
- Ändert sich das Raumprogramm (Raum gelöscht), fallen dessen Andock-Schritte still weg.

### Server

- `ConceptsRequest.sketch` (optional): Liste `{id, xMm, yMm, widthMm, depthMm}` in einem
  eigenen Koordinatenrahmen, gleich ausgerichtet wie die Hülle. Nur Erdgeschoss-Räume; unbekannte
  IDs sind ein Eingabefehler.
- **Nachbarschaften:** Zwei Kästchen mit gemeinsamer Kante sind Nachbarn. Diese Paare gehen als
  Wunsch-Beziehungen in das Programm aller Ideen und als Datenfeld in den Prompt.
- **Vorschlag „Eure Skizze“:** entsteht ohne KI und steht an erster Stelle. Die Lage wird über
  **Richtungen** gehalten: Was in der Skizze rechts an der Diele liegt, muss auch im Grundriss
  rechts an der Diele liegen (gemeinsame Wand, mindestens Türbreite). Das gilt für jedes Paar
  benachbarter Kästchen und funktioniert auch, wenn nur drei Räume gelegt sind.
  - **Fast vollständige Skizze** (die gelegten Räume machen mindestens 85 % der Erdgeschossfläche
    aus): Die Hausform folgt dem Umriss der Skizze – das umschließende Rechteck, freie Ecken
    werden zu Aussparungen (L-Form, versetzte Form; höchstens zwei, kleine Ecken unter 8 % zählen
    nicht). Lässt sich der Umriss so nicht abbilden, wird die nächstliegende erlaubte Form
    genommen und das im Vorschlag gesagt. Zusätzlich dient die skalierte Skizze als Vorlage.
  - **Teil-Skizze:** Die Hausform ist das Rechteck aus den Angaben zum Haus; die übrigen Räume
    verteilt der Rechner.
  - Gehen die Richtungen als Pflicht nicht auf, folgt ein zweiter Versuch, in dem sie nur Wunsch
    sind; der Vorschlag sagt dann, dass nicht alle zu halten waren. Scheitert auch der, erscheint
    der Vorschlag wie andere gescheiterte Ideen mit Grund.
- **Freie Ideen:** wie bisher von der KI, mindestens zwei. Sie dürfen spiegeln, drehen und die
  Hausform ändern; die Nachbarschaften sind für sie starke Wünsche.
- Die Größenstufen kommen als angepasste Zielflächen im Programm der Anfrage an.
- Garten, Obergeschoss, Prüfbericht und Kritiker-Durchlauf laufen für alle Vorschläge wie bisher.

## Dem Bauenden überlassen

- Rastermaß und genaue Kästchen-Proportionen in der Skizze (Vorschlag: Raster 0,5 m, Kästchen
  nahe quadratisch, höchstens 1 : 2).
- Wie genau „nah an der Vorlage bleiben“ gewichtet wird, solange Regeln vor Nähe gehen.
- Benennung und Platz des Schritts in „Mein Haus“.

## Meine Festlegungen (nicht mit Henning besprochen)

- Größenstufen 80 / 100 / 125 %.
- Gespeicherte alte Beziehungen bleiben wirksam, obwohl ihre Liste verschwindet.
- Mit Skizze: 1 Skizzen-Vorschlag + die freien Ideen der KI (wie bisher 3–4 angefragt, die
  gelungenen werden gezeigt) – es können also mehr als 3 Vorschläge sein.

## Risiken

- **Rechenzeit:** Ein zusätzlicher Vorschlag kostet bis zu 6 s Rechenzeit plus Obergeschoss.
  Er läuft parallel zur KI-Anfrage, sollte die Gesamtzeit also kaum verlängern.
- **Skizze geht nicht auf:** häufigster Fall dürfte ein Gäste-WC sein, das nicht an der Diele
  liegt. Die App soll das schon beim Puzzeln zeigen (Hinweis am Raum), nicht erst nach dem Rechnen.
- **Fenster:** Der Rechner kennt die Fensterregel nicht selbst. Ein in der Skizze eingeschlossener
  Aufenthaltsraum führt zu einem verworfenen Vorschlag. Auch das zeigt die App beim Puzzeln an.
