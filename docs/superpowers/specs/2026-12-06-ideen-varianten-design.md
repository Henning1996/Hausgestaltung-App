# Phase 2b: Ideen & Varianten – Entwurf

Stand: 2026-12-06 · Leitsatz des Projekts: **Die KI plant, die Software konstruiert und prüft.**

## Warum

Bisher liefert „Grundrisse berechnen“ drei Kandidaten, die sich meist nur wenig unterscheiden. Henning will
beim Planen **auf Ideen kommen**: grundsätzlich verschiedene Entwürfe sehen, vergleichen und den besten
Schritt für Schritt konkretisieren – ohne dass bei jeder Änderung das verloren geht, was schon gefällt.

## Ziele

1. **Ideen (breit):** Die KI schlägt auf Knopfdruck 3–5 Entwurfskonzepte für das Erdgeschoss vor. Sie
   unterscheiden sich in **Hausform** (Rechteck, L-Form, Vorsprung, Hof) **und Raumanordnung** (Zonen,
   Ausrichtung zu Himmelsrichtungen, welche Räume zusammenliegen). Jedes Konzept hat einen Titel und
   1–2 Sätze Idee in Alltagssprache.
2. **Konstruieren:** Die Engine baut jedes Konzept als echten Grundriss; die App zeigt ihn in der
   Architektur-Darstellung aus Phase 2a (Wände, Türen, Fenster, Möbel) mit Kennzahlen und Prüfergebnis.
3. **Verfeinern (Ansatz B, vom Nutzer gewählt):** Bei einer gewählten Idee markiert der Nutzer Räume als
   **festgehalten** (Lage und Größe bleiben). Optional gibt er einen Wunsch in Worten ein („Küche nach
   Osten, Büro größer“). Die KI übersetzt den Wunsch in Vorgaben, die Engine ordnet **nur die nicht
   festgehaltenen Räume** neu an. Das wiederholt sich, bis es passt.
4. **Übernehmen:** Ein Stand wird wie bisher als Variante übernommen; danach Feinschliff im Editor (gibt es).

## Nicht-Ziele (diese Phase)

- Obergeschoss und Treppe (eigene spätere Phase; Konzepte betreffen nur Geschoss 0).
- KI ändert das Raumprogramm (Flächen, Räume hinzufügen/weglassen) – das Raumprogramm bleibt Sache des Nutzers.
- KI zeichnet Koordinaten selbst. Die KI liefert nur Vorgaben; Lage und Maße bestimmt immer die Engine.
- Fassade, Dach, 3D.

## Anti-Ziele (wäre ein Fehlschlag, auch wenn es technisch läuft)

- Die „verschiedenen“ Ideen sehen praktisch gleich aus.
- Beim Verfeinern springen festgehaltene Räume oder der ganze Plan wild umher.
- Ein Konzept wird gezeigt, das die Prüfungen nicht besteht, ohne dass das deutlich dasteht.
- Ohne KI-Schlüssel stürzt etwas ab oder bleibt hängen, statt verständlich zu sagen, was fehlt.

## Heutiger Stand (was es schon gibt)

- Server (Python, FastAPI, OR-Tools CP-SAT, Strato Port 4020): `/v1/plan/solve` nimmt ein `RoomProgram`
  (Grundstück, rechteckige Hülle `envelope`, Räume mit Fläche/Toleranz/Mindestbreite/Priorität,
  Beziehungen `adjacent`/`open_connection`, required/preferred) und liefert Kandidaten mit
  `ValidationReport`. Raster 500 mm. Nur Geschoss 0.
- `/v1/ai/complete` (Aufgaben-Registry `ai/tasks.py`, Anbieter Claude/OpenAI per `.env`; derzeit **keine
  Schlüssel hinterlegt** → 503 mit deutscher Meldung).
- App (SwiftUI/SwiftData): Raumprogramm → Kandidaten → Variante übernehmen; Architektur-Renderer,
  Türen/Fenster app-seitig aus den Raumrechtecken (Phase 2a).

## Ansätze fürs Verfeinern (Entscheidung im Gespräch)

| Ansatz | Vorteil | Nachteil |
|---|---|---|
| A. Jedes Mal komplett neu rechnen | einfach | Plan springt, Gefallenes geht verloren |
| **B. Festhalten + Rest neu rechnen** | stabil, Prüfungen bleiben aktiv, nachvollziehbar | Engine braucht neue Vorgaben (fixe Räume) |
| C. Ab der Wahl nur von Hand | wenig Aufwand | keine Prüfung mehr, kein Ideengeber |

**Gewählt: B** (Henning, 2026-12-06).

## Das Konzept-Format (Schnittstelle KI → Engine)

Die KI antwortet ausschließlich mit JSON nach diesem Schema; der Server validiert streng und lehnt
Ungültiges mit verständlicher Meldung ab (kein Raten).

```
Concept
  title: str (≤ 40 Zeichen)
  idea: str (1–2 Sätze, ≤ 300 Zeichen)
  envelope: { width_mm, depth_mm }          # Hüllmaß, muss ins Grundstück passen
  cutouts: [ {x_mm, y_mm, width_mm, depth_mm} ]   # 0–2 Aussparungen relativ zur Hülle → L-/U-Form, Hof
  facade: [ { room_id, side: N|E|S|W, priority } ] # Raum soll an dieser Außenseite liegen
  relationships: [ {from, to, type, priority} ]    # zusätzlich zu denen im Raumprogramm
```

- Seiten N/E/S/W beziehen sich auf die echte Himmelsrichtung; der Server rechnet sie über
  `plot.north_degrees` auf die Hüllenseiten um (auf die nächstliegende Seite gerundet).
- Die Hüllenlage (x/y im Grundstück) wählt der Server: zentriert unter Einhaltung der Grenzabstände, die
  es heute schon gibt; die KI nennt nur Maße.
- Die Summe der Raumflächen muss in die Hülle minus Aussparungen passen (+ Verkehrs-/Wandzuschlag wie
  bei der heutigen Vorprüfung), sonst wird das Konzept als „nicht baubar“ markiert, nicht verworfen.

## Neue Engine-Vorgaben

1. **Aussparungen:** feste Rechtecke im `no_overlap_2d` (Räume dürfen dort nicht liegen).
2. **Fassadenwunsch:** Raum berührt die genannte Hüllenseite (bzw. die Kante einer Aussparung zählt
   **nicht** als diese Seite – Hof-Seiten sind keine Himmelsrichtungsfassade in dieser Phase).
   required = harte Bedingung, preferred = Strafkosten im Ziel.
3. **Festgehaltene Räume:** x, y, w, d fix (aus dem aktuellen Stand). Die übrigen Räume werden frei
   platziert.
4. Bestehendes bleibt: Flächen/Toleranz, Mindestbreite, Beziehungen, Vielfalt zwischen Kandidaten.

## Neue Server-Endpunkte

- `POST /v1/plan/concepts` – Eingabe: Raumprogramm, Anzahl 3–5 (Standard 4), optionaler Freitext
  „Was ist euch wichtig?“, optional Anbieter. Ablauf: **ein** KI-Aufruf liefert alle Konzepte → Validierung →
  Engine je Konzept (1 Kandidat, Zeitlimit je Konzept ~5 s, parallel bis zum Gesamtlimit) → Antwort:
  Liste `{concept, status, candidate?, message}`.
- `POST /v1/plan/refine` – Eingabe: Raumprogramm, aktuelles Konzept, aktueller Layout-Stand, Liste
  festgehaltener Raum-IDs, optionaler Wunsch-Text. Ablauf: mit Text → KI liefert ein **geändertes
  Konzept** (gleiches Schema; nur Vorgaben, keine Koordinaten); ohne Text → Konzept unverändert. Engine mit
  festgehaltenen Räumen → 2 Kandidaten. Antwort: neues Konzept + Kandidaten + kurze Erklärung der KI,
  was sie geändert hat.
- Beide nutzen den bestehenden Token-Schutz und die bestehende Fehlerbehandlung (deutsche Meldungen,
  503 ohne Schlüssel, Zeitüberschreitung verständlich).
- KI-Aufgaben `concepts` und `refine` in `ai/tasks.py` mit eigenem Systemprompt (Architekt, deutsche
  Regeln, Antwort nur JSON, Unterschiedlichkeit ausdrücklich verlangt: verschiedene Hausformen *und*
  Zonierungen).

## App

- **Raumprogramm-Bildschirm:** neben „Grundrisse berechnen“ ein Knopf **„Ideen entwickeln“** mit
  optionalem Textfeld „Was ist euch wichtig?“.
- **Ideen-Bildschirm:** Konzepte als blätterbare Karten: Titel, Idee-Text, Grundriss (Architektur-
  Darstellung), Kennzahlen, Prüfzusammenfassung; „nicht baubar“-Karten mit Grund. Knöpfe:
  **„Weiterentwickeln“**, **„Als Variante übernehmen“**, „Neue Ideen“.
- **Weiterentwickeln-Bildschirm:** Grundriss; Tippen auf einen Raum schaltet **festhalten** (Schloss-
  Symbol, Raum farbig markiert). Textfeld für den Wunsch. Knopf „Neu berechnen“. Ergebnis: 2 Vorschläge
  zum Durchblättern, mit dem KI-Satz „Das habe ich geändert: …“. **Schrittliste** zum Zurückgehen
  (jeder Rechenschritt ist ein Stand). „Als Variante übernehmen“ jederzeit.
- **Speichern:** Ideen und Schritte werden je Projekt gespeichert (neues SwiftData-Modell, rein additiv),
  damit nichts verloren geht, wenn die App geschlossen wird. Die übernommene Variante merkt sich den
  Konzepttitel und die Idee als Notiz.

## Ohne KI-Schlüssel

Die Knöpfe sind sichtbar; ein Tipp zeigt die Server-Meldung („Auf dem Server ist noch kein
KI-API-Schlüssel hinterlegt.“) mit kurzem Hinweis, wo man ihn einträgt. „Neu berechnen“ **ohne**
Wunsch-Text funktioniert auch ohne Schlüssel (nur Engine).

## Tests

- Engine: Aussparung wird respektiert; Fassadenwunsch required/preferred; festgehaltene Räume bleiben
  exakt; Himmelsrichtungs-Umrechnung bei 0°, 90°, 180°, 270°, 30°.
- Server: Konzept-Validierung (ungültiges JSON, unbekannte Raum-ID, Hülle zu groß, zu viele Aussparungen);
  `/concepts` und `/refine` mit **Fake-KI-Anbieter** (feste Antwort), kein echter KI-Aufruf in Tests.
- App: Mapping Konzept/Antwort ⇄ Modelle, Speichern/Laden der Schritte, Festhalten-Logik.

## Entscheidungen im Detail (Claudes Festlegungen nach der Bauenden-Prüfung, vom Nutzer korrigierbar)

1. **Nicht-rechteckige Hülle:** Die Hülle bleibt im Solver ein Rechteck und eine harte Grenze; Aussparungen
   sind feste Sperrrechtecke im `no_overlap_2d`. Mehr braucht die App nicht: Wände, Außenwände und Fenster
   leitet sie schon heute nur aus den Raumrechtecken ab (eine Raumkante ohne Nachbarn ist Außenwand). L-Form
   und Hof funktionieren damit ohne Umbau von Renderer und Türen-/Fenster-Logik. Die gestrichelte Hülle
   wird bei Konzepten nicht gezeichnet. Ein in einem Zipfel abgeschnittener Raum ist kein Sonderfall: Die
   bestehende Erreichbarkeitsprüfung („nicht erreichbar“) meldet ihn.
2. **Antwortgeometrie:** Kandidaten liefern wie bisher Raumrechtecke (absolute Grundstückskoordinaten);
   zusätzlich gibt die Antwort die Hülle (mit Lage) und die Aussparungen in absoluten Koordinaten zurück,
   damit die App sie beim Weiterentwickeln mitschicken kann.
3. **Festhalten und Hülle:** Festgehaltene Räume sind in **absoluten Grundstückskoordinaten** fix. Sobald
   etwas festgehalten ist, bleibt die Hüllenlage fix (keine Neuzentrierung); die KI darf die Hülle nur so
   ändern, dass alle festgehaltenen Räume darin und außerhalb der Aussparungen bleiben. Verletzt ein
   KI-Vorschlag das, verwirft der Server diese Hüllenänderung, rechnet mit der alten Hülle weiter und sagt
   es dem Nutzer („Die Hausform habe ich gelassen, weil festgehaltene Räume sonst außerhalb lägen.“).
   Findet die Engine keine Lösung, sieht der Nutzer: „Mit diesen festgehaltenen Räumen passt der Rest
   nicht – lös eine Festhaltung oder ändere den Wunsch.“ Der vorherige Stand bleibt unverändert.
4. **Neuplatzierung beim Weiterentwickeln:** Vorschlag 1 bleibt möglichst nah am bisherigen Stand
   (Strafkosten für Verschiebung nicht festgehaltener Räume); Vorschlag 2 muss sich in mindestens 2 Räumen
   von Vorschlag 1 unterscheiden (bestehender Vielfalts-Mechanismus).
5. **Status je Konzept:** `ok` (Kandidat, Prüfbericht), `infeasible` (Vorprüfung oder Solver findet
   nichts, kein Kandidat, Grund im Text), `timeout` (kein Kandidat in der Zeit). Karten ohne Kandidat
   zeigen Titel, Idee und Grund statt eines Grundrisses. KI-Fehler/fehlender Schlüssel betreffen den ganzen
   Aufruf (bestehende Fehlerantworten). Sind weniger Konzepte gültig als verlangt, zeigt die App die
   vorhandenen; bei 0 gültigen eine Meldung mit „Nochmal versuchen“.
6. **Fassadenseite:** Ein Raum liegt „an Seite S“, wenn eine seiner Kanten auf der entsprechenden
   Hüllenseite liegt, mit mindestens 1,0 m Überdeckung (wie gemeinsame Wand). Kanten an Aussparungen zählen
   nicht. Die Himmelsrichtung wird auf die nächstliegende Hüllenseite gerundet; bei genau 45° gewinnt die
   im Uhrzeigersinn folgende Seite (deterministisch).
7. **Zeit:** Gesamtlimit `/concepts` 60 s (KI-Aufruf max. 30 s, Engine max. 6 s je Konzept, höchstens 2
   gleichzeitig), `/refine` 40 s. Antwort als ein Block; die App zeigt währenddessen „KI entwirft Ideen …“
   bzw. „Rechne …“ mit Abbrechen-Knopf.
8. **KI-Beziehungen:** immer `preferred` (ein `required` der KI wird auf `preferred` herabgestuft); die
   Beziehungen des Raumprogramms gelten unverändert und gehen vor. Widerspruchsfälle („nicht neben“) gibt es
   im Bestand nicht.
9. **Schritte:** Jeder Rechenschritt wird gespeichert mit Konzept, Wunsch-Text, festgehaltenen Räumen,
   beiden Vorschlägen und dem gewählten. Der Verlauf ist eine einfache Liste in zeitlicher Reihenfolge; wer
   zu einem älteren Schritt zurückgeht und neu rechnet, hängt einen neuen Schritt an (nichts wird gelöscht).
10. **Übernehmen:** schreibt die Räume des gewählten Vorschlags in eine neue Variante (wie heute);
    Aussparungen werden nicht gespeichert, weil die Wände ohnehin aus den Räumen folgen. Titel und Idee
    landen in den Notizen der Variante.
11. **Was an die KI geht:** Grundstücks- und Hüllenmaße, Himmelsrichtung, Raumnamen/-typen/-flächen,
    Beziehungen, beim Weiterentwickeln der aktuelle Stand und der Wunsch-Text, sowie der Projektbrief wie bei
    den bisherigen KI-Anfragen. Keine weiteren persönlichen Daten. Missbrauchsschutz: bestehender Token.
12. **Unterschiedlichkeit:** wird im Prompt verlangt; der Server prüft zusätzlich einfach: Konzepte mit
    gleicher Hülle, gleichen Aussparungen und gleichen Fassadenwünschen gelten als Dublette und werden
    weggelassen (keine Wiederholungsschleife).

## Sparsamer KI-Einsatz (Wunsch des Nutzers, 2026-12-06)

Vorhandene Daten werden nie von der KI neu erarbeitet, und Tokenverbrauch zählt.

- Die KI liefert nur Vorgaben (kleines JSON); alles Rechnen (Geometrie, Flächen, Prüfungen, Türen/Fenster)
  macht die Engine bzw. die App.
- Raumprogramm, Grundstück und Projektbrief gehen als **kompakte Daten** mit (kein Fließtext-Aufblähen;
  Projektbrief gekürzt auf höchstens 1 500 Zeichen).
- **Ein** KI-Aufruf für alle Konzepte, nicht einer je Konzept.
- Weiterentwickeln **ohne** Wunsch-Text: **kein** KI-Aufruf.
- Weiterentwickeln **mit** Wunsch-Text: nur aktuelles Konzept, festgehaltene Raum-IDs, Wunsch und je Raum
  die Himmelsrichtungen seiner Außenkanten – keine Koordinaten, kein Verlauf, keine anderen Ideen.
- Gespeicherte Ideen/Schritte werden beim erneuten Öffnen nicht neu angefragt; neue Ideen nur auf
  ausdrücklichen Tipp „Neue Ideen“.
- Beim Claude-Anbieter wird der gleichbleibende Anfang (Systemprompt + Raumprogramm) mit Prompt-Caching
  markiert; beim OpenAI-Anbieter greift dessen automatisches Caching.
- **Verbrauch sichtbar:** Die Anbieter-Schicht gibt Ein-/Ausgabe-Tokens zurück; der Server loggt sie je
  Aufruf und liefert sie in der Antwort (`usage: {input_tokens, output_tokens, provider, model}`); die App
  zeigt nach jedem KI-Schritt klein „Verbrauch: … Tokens“.

## Dem Bauenden überlassen

Prompt-Wortlaut, genaue Kartenoptik, Parallelisierung im Server, Strafgewichte, wie viele Kandidaten je
Konzept intern versucht werden.
