# Zonen-Grundriss: lückenlose Grundrisse nach Architekten-Standard

## Problem

Generierte Grundrisse wirken fehlerhaft: Der CP-SAT-Solver packt Räume frei ins 50-cm-Raster.
Klappt das lückenlose Füllen nicht, nimmt der Rückfallweg Lücken in Kauf (Schächte, leere
Streifen der Hülle). Die Treppe ist ein 2 × 2,5 m-Block, das Obergeschoss lässt Flächen frei, und
die Zeichnung hat keine Maßketten und keine Treppenstufen. Referenz sind übliche
Einfamilienhaus-Pläne (z. B. 8,60 × 11,60 m, zwei Geschosse, Treppe übereinander, Diele mit
WC/HTR zur Straße, Wohnen/Essen/Küche zum Garten).

## Lösung

### Engine (`server/hausplaner/engine/zoning.py`)

- Grundriss als **Schnittbaum** (Slicing Floorplan, Polish Expression): jeder Schnitt teilt ein
  Rechteck vollständig in zwei. Damit ist der Grundriss **per Konstruktion lückenlos**.
- Schnittlagen proportional zu den Zielflächen, auf 50 mm gerundet.
- **Feste Rechtecke** (Treppe im Obergeschoss, Aussparungen der L-/U-Form, Freiflächen über
  offenem Carport, festgehaltene Räume) und **feste Maße** (Treppe im Erdgeschoss, gerader Lauf
  1,25 × 4,00 m) werden über die Schnitte, die ihre Kanten bilden, exakt erzwungen.
- Suche per **Simulated Annealing** über die Polish Expressions (Wong–Liu-Züge), Bewertung nach
  architektonischen Regeln: Flächen und Mindestbreiten, Proportionen, Laufwege (jeder Raum an
  Diele/Flur, kein Durchgangszimmer), Tageslicht (Aufenthaltsräume an der Fassade), Diele an der
  Eingangsseite, Fassaden- und Nachbarschaftswünsche, Nähe zur Skizze bzw. zum Vorlayout.
- Ergebnis wird mit dem bestehenden Validator geprüft; nur gültige Kandidaten werden geliefert.
  Gelingt nichts Gültiges, bleibt der bisherige CP-SAT-Weg als Rückfall.
- Eingebunden in `solve_filled` (Ideen, Überarbeiten, Obergeschoss).

### Treppe

Gerader Lauf: Breite 1,00 – 1,40 m, Länge ≈ 4 m (5 m² = 1,25 × 4,00 m). Die Mindestbreite der
Treppe gilt höchstens mit 1,00 m (ältere Programme verlangen 2 m).

### Zeichnung (App)

- Maßketten außen: Gesamtmaß und Raumachsen je Seite.
- Treppe mit Stufen, Lauflinie und Pfeil.
- Raumflächen als lichte Fläche (abzüglich Wanddicken).

## Prüfung

- pytest: lückenlos (Flächensumme = Hülle), Treppe übereinander, alle Räume erreichbar,
  Aufenthaltsräume mit Fassade, Validator gültig – für Rechteck und L-Form, ein und zwei Geschosse.
- Swift-Tests für Maßketten und Treppenstufen; Sichtprüfung im Simulator.
