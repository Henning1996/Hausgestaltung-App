# Grundstückskonzept (Garten & Außen) – Entwurf

Stand: 2026-12-06 · Wartet auf Hennings Freigabe. Noch nichts davon ist gebaut.

## Worum es geht

Heute plant die App nur das Haus. Henning möchte einen „Designer/Architekten“, der das **ganze
Grundstück** als stimmiges Konzept entwirft: Pool, Terrasse(n), viel Grün – einstellbar – und mit
Pflanzen, die ins Münsterland (Emsdetten) passen.

## Ziele

1. Wünsche fürs Grundstück per Antippen wählen (Mehrfachauswahl), z. B. Pool, 2 Terrassen, viel Grün,
   Gemüsebeet, Spielfläche, Sichtschutz, Carport/Garage, Gartenhaus, pflegeleicht.
2. Ein Knopf erzeugt 2–3 unterschiedliche Konzepte. Jedes zeigt: Zeichnung des Grundstücks mit Haus,
   Einfahrt und allen Flächen, ein paar Sätze „Warum so?“, eine Pflanzliste und die ungefähren Kosten.
3. Alles ist aufeinander abgestimmt: Terrasse am Wohn-/Essbereich und zur Sonne, Pool mit Abstand zur
   Grenze und nicht im Schatten des Hauses, Wege von Einfahrt zur Haustür, Sichtschutz zur Straße.
4. Die Bauregeln werden mitgeprüft (versiegelte Fläche inkl. Einfahrt, Terrasse, Pool) – wie bisher:
   warnen, nicht blockieren.
5. Ein Konzept lässt sich übernehmen; die Außenkosten fließen in die Kostenzeile ein (statt der
   heutigen 8-%-Pauschale).

## Nicht-Ziele (erste Fassung)

- Flächen von Hand verschieben oder umformen (kommt danach, wie beim Haus über „Anpassen“).
- Schiefe Flächen, Höhen/Gefälle, Bewässerung, Beleuchtungsplan.
- Verbindliche Pflanzplanung – die Liste ist eine Empfehlung für das Gespräch mit dem Gärtner.

## Anti-Ziele

- Flächen überlappen, liegen im Haus oder außerhalb des Grundstücks.
- Pflanzen, die im Münsterland nicht winterhart oder invasiv sind.
- Kosten sehen genauer aus, als sie sind.

## Ansätze

- **A – KI entwirft, Server zeichnet (empfohlen).** Die KI beschreibt wie ein Landschaftsarchitekt, *was
  wo* hin soll („große Terrasse im Südwesten am Wohnen, Pool westlich davon, Hecke zur Straße“). Der
  Server setzt daraus die Flächen maßgenau aufs Grundstück und prüft sie. Gleiche Arbeitsteilung wie
  beim Haus (KI plant, Engine konstruiert) – dadurch keine Überlappungen und keine erfundenen Maße.
- B – KI liefert fertige Koordinaten. Schnell gebaut, aber erfahrungsgemäß fehleranfällig
  (Überlappungen, Flächen im Haus).
- C – Feste Vorlagen ohne KI. Zuverlässig, aber kein „Designer“ und wenig Abstimmung aufs Haus.

## So sieht es aus

Neuer Schritt **„Garten & Außen“** unter „Eure Angaben“ (nach „Räume & Wünsche“):

```
Was wünscht ihr euch draußen?
[Terrasse] [2. Terrasse] [Pool] [Viel Grün] [Gemüsebeet] [Spielfläche]
[Sichtschutz] [Carport] [Garage] [Gartenhaus] [Pflegeleicht]
Stil:  ( Natürlich | Modern-klar | Familiengarten )
Sonst noch etwas?  [ Freitext ]
```

Auf „Mein Haus“ ein zweiter Knopf **„Grundstückskonzepte erstellen“** (braucht einen gewählten
Grundriss, damit die Terrasse am richtigen Raum liegt). Ergebnis als Karten zum Durchblättern:

```
Konzept 1 · „Sonnengarten mit Pool“
[Zeichnung: Grundstück, Haus, Einfahrt, Terrasse, Pool, Rasen, Beete, Hecke, Bäume]
Warum so: …
Pflanzen: Hainbuchenhecke · Felsenbirne · Lavendel · …   (Standort, Pflegeaufwand)
Außenanlagen ca. 45.000–60.000 €  ·  versiegelt 38 % (erlaubt 60 %)
[ Dieses Konzept nehmen ]
```

## Technik (kurz)

- **Server:** neuer Endpunkt `/v1/site/concepts`. Eingabe: Grundstück, Haus (Umriss + Lage der Räume
  mit Himmelsrichtung), Einfahrt, Bauregeln, Wünsche. Die KI liefert je Konzept Titel, Begründung und
  Elemente (Art, Wunschgröße, Lage relativ zum Haus/Grundstück, Bezug zu einem Raum). Eine
  Platzierungs-Engine (OR-Tools, wie beim Haus) setzt Rechtecke ohne Überlappung, mit Abständen
  (z. B. Pool ≥ 3 m zur Grenze – meine Annahme, bitte mit Bebauungsplan abgleichen) und prüft die
  Versiegelung.
- **Pflanzen:** feste, von mir zusammengestellte Liste für das Münsterland (Sandboden, winterhart,
  überwiegend heimisch; mit Standort, Wuchshöhe, Pflege) liegt auf dem Server. Die KI wählt nur aus
  dieser Liste – sie erfindet keine Pflanzen. Die Liste ist eine Empfehlung, keine Fachplanung.
- **App:** Wünsche am Projekt speichern; Konzepte anzeigen (vorhandene Grundstückszeichnung erweitert);
  Übernehmen legt die Flächen als vorhandene „Außenflächen“ an (die gibt es schon, inkl. Preisen je
  Art) – dadurch stimmen Kosten und Versiegelung automatisch.
- **Kosten:** Richtwerte je Fläche (Terrasse, Pflaster, Rasen, Beet, Hecke je Meter, Pool pauschal nach
  Größe). Die Werte sind grobe Annahmen und in der App änderbar.

## Reihenfolge beim Bauen

1. Wünsche-Schritt in der App + Speicherung.
2. Server: Platzierungs-Engine mit Tests (ohne KI).
3. Server: KI-Entwurf + Pflanzenliste.
4. App: Konzeptkarten, Zeichnung, Übernehmen, Kosten.

## Offene Fragen an Henning

1. Passt es, dass das Konzept erst **nach** einem gewählten Grundriss entsteht (damit Terrasse und
   Wohnzimmer zusammenpassen)?
2. Pool: eher klein (ca. 3 × 6 m) oder groß (4 × 8 m)? Oder in der App wählbar?
3. Fehlt bei den Wünschen etwas Wichtiges (z. B. Außenküche, Sauna, Teich, Hochbeete)?
