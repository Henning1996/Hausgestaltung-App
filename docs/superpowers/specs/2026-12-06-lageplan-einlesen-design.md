# Lageplan einlesen (Teil 2) – Entwurf

Stand: 2026-12-06 · Baut auf `2026-12-06-gefuehrter-ablauf-design.md` (Teil 1) auf.

## Worum es geht

Im Schritt „Grundstück“ tippt man heute Breite, Tiefe und Straßenseite von Hand ein. Wer nur einen
Plan vom Baugebiet hat (Beispiel: Foto des Parzellenplans Emsdetten, Grundstück Nr. 93, „ca. 476 qm“,
ohne Seitenlängen, Maßstab oder Nordpfeil), weiß diese Zahlen nicht. Die App soll sie aus dem Bild
vorschlagen; der Mensch bestätigt oder korrigiert.

## Ziele

1. Bild wählen, Grundstücksnummer nennen, ein Knopf – danach steht ein Vorschlag für Breite, Tiefe und
   Straßenseite da.
2. Der Vorschlag sagt ehrlich, was **abgelesen** (steht als Zahl auf dem Plan) und was **geschätzt** ist.
3. Nichts wird ohne „Übernehmen“ geändert. Von Hand eintippen bleibt jederzeit möglich.
4. Das Bild bleibt wie bisher als Hintergrund unter der Zeichnung nutzbar.

## Nicht-Ziele

- Schiefe oder mehreckige Grundstücke. Das Grundstück bleibt ein Rechteck (Teil 1).
- Baufenster, Baugrenzen oder Bauregeln aus dem Bild lesen (Bauregeln: Teil 3).
- Bild automatisch passgenau unter die Zeichnung legen.
- Foto direkt in der App aufnehmen (Fotos-Auswahl und Dateien reichen).

## Anti-Ziele

- Geschätzte Maße sehen aus wie amtliche Maße.
- Ein Lesefehler oder fehlender Server blockiert den Schritt.
- Übernehmen verschiebt das Haus still aus dem Grundstück oder überschreibt Werte ohne Rückfrage.
- Das Bild geht an eine KI, ohne dass es in der App steht.

## Ansätze

- **A – KI liest, Mensch bestätigt** – **gewählt** (Henning, 2026-12-06).
- B – Vier Ecken von Hand antippen, ohne KI: zuverlässig, aber Handarbeit; nicht das gewünschte Einlesen.
- C – Echte Grundstücksform übernehmen: großer Umbau, lohnt bei fast rechteckigem Grundstück nicht.

## So sieht es aus (Schritt „Grundstück“)

Neuer Abschnitt ganz oben, über den Zahlenfeldern:

```
Lageplan einlesen
[ Bild wählen: Fotos | Dateien (Bild oder PDF) ]      ← oder Vorschaubild, wenn schon eins da ist
Nummer eures Grundstücks auf dem Plan   [ 93 ]        (freiwillig)
[  Grundstück aus dem Bild lesen  ]
Das Bild wird dafür an euren KI-Server geschickt.
```

Während des Lesens: Fortschrittsanzeige „Der Plan wird gelesen …“ mit „Abbrechen“.

Ergebnis als Karte an derselben Stelle:

```
Vorschlag aus dem Bild
Fläche        ca. 476 m²   abgelesen
Breite        19 m         geschätzt
Tiefe         25 m         geschätzt
Straße        unten        erkannt
Norden        nicht auf dem Plan – bitte unten einstellen
„Grundstück 93, fast rechteckig, Zufahrt über die neue Straße im Süden.“
Geschätzte Maße können 1–2 m abweichen. Genaue Maße stehen im amtlichen Lageplan.
[ Übernehmen ]   [ Verwerfen ]
```

- **Übernehmen** setzt Breite, Tiefe, Straßenseite und (nur wenn erkannt) Norden. Das Haus bleibt, wo es
  ist, wird aber ins Grundstück zurückgeschoben, falls es sonst herausragt; die Einfahrt wird in den
  gültigen Bereich der neuen Straßenseite geholt. Danach verschwindet die Karte.
- **Nichts gefunden:** „Auf dem Bild war kein Grundstück … zu erkennen. Tragt die Maße unten von Hand ein
  oder versucht ein schärferes Bild.“
- **Kein Server / kein passender Anbieter / Fehler:** Meldung in Alltagssprache im Abschnitt; die
  Felder darunter bleiben benutzbar.
- Der bisherige Aufklapper „Lageplan als Bild unterlegen“ bleibt für Größe, Verschieben, Sichtbarkeit
  und Entfernen; die Bildauswahl wandert nach oben (ein Bild für beides).

## Technik

### Server

- Neuer Endpunkt `POST /v1/site/read` (Token wie alle anderen).
  Anfrage: `{ "imageBase64": str, "mediaType": "image/jpeg"|"image/png", "plotLabel": str?, "provider": str? }`.
  Antwort:
  ```json
  { "found": true,
    "areaM2": 476, "areaSource": "read",
    "widthM": 19.0, "depthM": 25.0, "sizeSource": "estimated",
    "streetSide": "bottom", "northDegrees": null,
    "note": "…", "provider": "anthropic", "model": "…", "usage": { … } }
  ```
  `areaSource`/`sizeSource`: `"read"` oder `"estimated"`; `streetSide`: `top|bottom|left|right|null`
  (Bildrichtung = Planrichtung der App); `northDegrees`: nur wenn ein Nordpfeil zu sehen ist.
- Neue Aufgabe `siteplan` in `TASKS`. Die KI antwortet nur mit JSON: gefunden?, Flächenangabe, abgelesene
  Seitenlängen (falls vorhanden), Seitenverhältnis Breite:Tiefe (Schrägfoto ausgleichen), Straßenseite,
  Nordpfeil, ein Satz Beschreibung.
- Der **Server** rechnet, nicht die KI: Seitenlängen abgelesen → übernehmen. Sonst aus Fläche und
  Seitenverhältnis (`Breite = √(Fläche × Verhältnis)`), auf 0,5 m gerundet. Ohne Fläche und ohne Maße →
  `found: false`. Grenzen: Seiten 5–200 m, Verhältnis 0,2–5, Fläche 50–20 000 m²; außerhalb → nicht gefunden.
  Unlesbare KI-Antwort → Fehlermeldung, kein Absturz.
- Anbieter bekommen ein optionales Bild: `complete(system, prompt, cache_prefix=None, image=None)` mit
  `image = (media_type, bytes)`; jeder Anbieter hat ein Merkmal `supports_images`.
  - **Claude (Abo)** – der Hauptweg (Henning, 2026-12-06: „sollte über Abo laufen“). Das Bild geht als
    Bildblock über die Standardeingabe (`--input-format stream-json`), die Werkzeuge bleiben aus
    (`--tools ""`): weiterhin kein Datei- oder Shell-Zugriff. Fällt dieser Weg beim Prüfen durch, ist
    der Ersatz: Bild in den leeren Wegwerf-Ordner legen und nur das Lese-Werkzeug erlauben.
  - **ChatGPT (Abo)**: Bild als Datei im Wegwerf-Ordner über `codex exec --image`.
  - **Claude-/ChatGPT-API**: Bildblock in der Anfrage.
  - Kann kein eingerichteter Anbieter Bilder lesen: „Auf dem Server kann gerade keine KI Bilder lesen.“
- Bildgrenzen: nur JPEG/PNG, höchstens 6 MB nach Dekodierung, sonst klare Meldung. Bild und Antwort
  werden nicht gespeichert und nicht geloggt (nur Dauer, Anbieter, Tokens).
- `/v1/config` meldet je Anbieter `supportsImages`, damit die App vorab weiß, ob Einlesen geht.

### App

- `SitePlanReading` (Logik, testbar): Antwort-Typ, `PlotSide`-Zuordnung, Texte der Karte,
  `apply(to: Project)` mit Zurückschieben von Haus und Einfahrt (vorhandene `SiteRules.clampHouse`,
  `drivewayRange`).
- Bild vor dem Senden verkleinern: längste Seite höchstens 2000 px, JPEG (Qualität 0,8).
- `AIServerClient.readSitePlan(image:plotLabel:)`.
- `PlotStepView`: neuer Abschnitt wie oben; Zustand „bereit / liest / Vorschlag / Hinweis“.
- `Project` bekommt `sitePlanLabel: String = ""` (die genannte Nummer bleibt erhalten).
- Version 0.7.0 (8).

## Fehlerfälle

| Fall | Verhalten |
|------|-----------|
| Kein Bild gewählt | Knopf „lesen“ ist ausgegraut, darunter „Zuerst ein Bild wählen“ |
| Server nicht eingerichtet | Hinweis mit Verweis auf „Erweitert“ |
| Kein Anbieter kann Bilder | Meldung vom Server (siehe oben) |
| Abo-Anmeldung abgelaufen | vorhandene Meldung „… neu anmelden“ |
| KI findet das Grundstück nicht | „nichts gefunden“-Text, Felder bleiben |
| Maße unplausibel | wie „nichts gefunden“ |
| Abbruch / Zeitüberschreitung | zurück zu „bereit“, keine Änderung |

## Tests

- Server: Umrechnung Fläche + Verhältnis → Maße (476 m², 0,76 → 19 × 25), abgelesene Maße haben Vorrang,
  Grenzen, kaputtes JSON, Anbieter ohne Bilder, Abo-Aufruf mit Bild (Argumente und Eingabe), zu großes Bild, falscher Bildtyp; Endpunkt mit
  Schein-Anbieter.
- App: Dekodieren der Antwort, Kartentexte (abgelesen/geschätzt), `apply` (Haus und Einfahrt bleiben
  gültig, Norden nur wenn erkannt), Bildverkleinerung.
- Von Hand: Hennings Parzellenplan-Foto im Simulator gegen den echten Server.

## Meine eigenen Entscheidungen (nicht mit Henning besprochen)

1. Beim Abo-Weg bleibt Claude ohne Werkzeuge; das Bild kommt über die Eingabe, nicht über Dateizugriff.
2. Der Server rechnet die Maße aus Fläche und Seitenverhältnis; die KI liefert nur Beobachtungen.
3. Norden wird nur übernommen, wenn ein Nordpfeil auf dem Plan ist; sonst bleibt die eigene Einstellung.
4. Ein Bild für beides: Einlesen und Hintergrund.
5. Die Grundstücksnummer ist freiwillig; ohne sie sucht die KI nach einer Markierung (z. B. gelb).
6. Bilder werden vor dem Senden auf höchstens 2000 px verkleinert.
