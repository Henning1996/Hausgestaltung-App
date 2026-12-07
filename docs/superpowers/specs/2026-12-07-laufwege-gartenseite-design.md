# Laufwege und Gartenseite – Regeln für die Engine

Stand: 2026-12-07 · Mit Henning im Gespräch abgestimmt. Erster von drei Schritten; danach folgen
„Puzzeln vor dem Generieren“ und „Oberfläche entschlacken“ mit eigenen Entwürfen.

## Worum es geht

Die Vorschläge wirken verwinkelt: Von der Diele kommt man teils nur durch das Arbeitszimmer in andere
Räume, und der Weg von der Haustür in den Wohn-Ess-Bereich ist umständlich. Steht das Haus weit hinten
auf dem Grundstück, gilt der schmale Abstandsstreifen zur Grenze trotzdem als „Garten“, und Küche oder
Wohnen schauen auf die Rückseite statt in den Garten.

**Ursache:** Der Solver verlangt nur, dass alle Räume über gemeinsame Wände irgendwie an der Diele hängen
(`_connect_rooms` in `server/hausplaner/engine/solver.py`); eine Kette Diele → Arbeiten → Wohnen ist
erlaubt. Der Wunsch „in den Garten schauen“ zählt jede Seite, die nicht zur Straße zeigt
(`WishKind.GARDEN_VIEW` in `server/hausplaner/site/wishes.py`).

**Ziel:** Jeder Vorschlag hat Laufwege wie ein normales Einfamilienhaus, und „Garten“ ist nur, wo
wirklich Garten liegt.

## Ziele, Nicht-Ziele

- Ziel: Die Regeln gelten als feste Regeln im Solver und stehen im Prüfbericht.
- Nicht-Ziel: Änderungen an der App. Der Türplaner (`OpeningPlanner.swift`) bevorzugt schon Türen zur
  Diele und führt keine Wege durch Endräume; er braucht nur Grundrisse, die das zulassen.
- Nicht-Ziel: Puzzeln, Entschlacken, Türpositionen im Solver, Flurlängen oder Möblierbarkeit.
- Darf nicht passieren: Ein Programm, das bisher lösbar war, wird stillschweigend unlösbar oder die
  Regel wird stillschweigend gebrochen. Geht es nicht, sagt der Bericht, welche Regel nicht passt.

## Wege, die erwogen wurden

1. **Feste Regeln im Solver plus Prüfbericht** – gewählt. Nur so entstehen die Grundrisse von vornherein
   richtig, und selbst geänderte Entwürfe werden gleich geprüft.
2. **Prompt schärfen** – verworfen. Die Regel steht schon im Prompt (`ai/tasks.py`, `ai/prompts.py`);
   die KI liefert keine Koordinaten, die Lage entscheidet der Solver.
3. **Türen in der App anders setzen** – verworfen. Liegt der Wohnbereich nur am Arbeitszimmer, gibt es
   keine Wand für eine bessere Tür.

## Die Regeln

Begriffe: *Verteiler* sind Diele/Flur (`hallway`) und der Wohnbereich (`living`, `dining`, `kitchen`).
*Türbreite Wand* ist die gemeinsame Wandlänge, die der Solver heute schon für Nachbarschaft verlangt.

1. **Jeder Raum hängt an einem Verteiler** (je Geschoss, mit türbreiter Wand):
   - Schlafen, Kind, Bad: direkt an Diele oder Flur.
   - Arbeiten, WC, Treppe, Hauswirtschaft: an Diele/Flur oder am Wohnbereich. Die Diele wird
     bevorzugt (Kosten im Solver), ist aber nicht Pflicht.
   - Abstellraum, Technik, Garage: an Diele/Flur oder an der Hauswirtschaft.
   - Wohnen, Essen, Küche: an Diele/Flur oder an einem anderen Raum des Wohnbereichs, der selbst an
     der Diele hängt oder über den Wohnbereich dorthin führt.
   - Im Obergeschoss ist die Treppe (mit Podest) der Ankunftsraum und zählt wie ein Flur.
   Arbeiten, Schlafen, Kind, Bad und WC sind damit nie Durchgang.

   *Geändert am 2026-12-07 (Henning, Variante A):* Die erste Fassung verlangte Arbeiten, WC und Treppe
   fest an der Diele. Das machte L-Formen, das Obergeschoss über dem Carport und nachträglich
   hinzugefügte Räume unlösbar oder sehr langsam. Ein Arbeitszimmer darf deshalb auch nur vom
   Wohnbereich aus erreichbar sein.
2. **Kurzer Weg ins Wohnen:** Im Erdgeschoss grenzt Wohnen oder Essen mit türbreiter Wand direkt an die
   Diele mit der Haustür.
3. **Gartenseite nach echtem Platz:** Eine Hausseite ist Gartenseite, wenn zwischen Haus und
   Grundstücksgrenze mindestens 5 m frei sind und dort weder Einfahrt noch Carport liegen. Die
   Straßenseite zählt nur, wenn keine andere Seite die 5 m hat. Der Wunsch „in den Garten schauen“ und
   die Ausrichtung von Wohnen, Essen, Küche und Terrasse richten sich nach diesen Seiten. Seiten mit
   weniger Platz sind für Nebenräume (Hauswirtschaft, Technik, WC, Abstellraum) gedacht.
4. **Prüfbericht:** Neue Regeln `circulation.reachable` und `circulation.living` in
   `engine/validate.py`, jeweils mit den betroffenen Räumen und einem Satz in Alltagssprache
   („Ins Wohnzimmer kommt man nur durch das Arbeitszimmer“). Verstöße sind `FAIL`. Das gilt auch für
   Entwürfe, die in der App von Hand geändert wurden.

Ohne Diele im Programm (kleine Fixtures) übernimmt der Raum mit der Haustür die Rolle der Diele; die
Regeln 1 und 2 gelten dann sinngemäß.

## Dem Bauenden überlassen

- Wie die Regeln im CP-SAT-Modell ausgedrückt werden (die Nachbarschafts-Variablen aus
  `_connect_rooms` sind schon da; der Baum zur Wurzel lässt sich auf erlaubte Eltern einschränken).
- Ob die Diele mehr Fläche oder Toleranz braucht, damit genug Wand für alle Türen da ist. Wenn ja:
  Toleranz der Diele nach oben öffnen, nicht die Regel lockern.
- Gartenseite bei freier Hauslage: Bei fester Hauslage steht sie vor dem Lösen fest. Bei freier Lage
  wird nach `best_shift` geprüft; reicht das nicht für gute Ergebnisse, die Seiten aus dem Baufenster
  schätzen.
- Die Schwelle von 5 m als benannte Konstante.

## Fertig, wenn

- Tests in `server/tests` zeigen für `referenz-eg`, `klein` und ein Programm mit Arbeitszimmer und
  Obergeschoss: kein Kandidat verletzt Regel 1 oder 2; ein von Hand gebautes Layout mit
  Durchgangszimmer fällt im Prüfbericht durch.
- Ein Test mit Haus 3 m vor der hinteren Grenze: Die Rückseite zählt nicht als Garten, der
  Garten-Wunsch wird an der Seite mit Platz erfüllt oder als offen gemeldet.
- Alle bisherigen Server-Tests laufen weiter (`cd server && uv run pytest`); wo ein alter Test ein
  Durchgangszimmer erwartet, wird er angepasst und im Bericht genannt.
- Lösezeit für `referenz-eg` wird vorher und nachher gemessen und genannt.
