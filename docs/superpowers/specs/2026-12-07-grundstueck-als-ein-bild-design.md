# Das Grundstück als ein Bild – Neuausrichtung

Stand: 2026-12-07 · Mit Henning im Gespräch abgestimmt (13 Fragen). Baut auf
`2026-12-07-architekten-interview-design.md` auf und ersetzt dessen Editor- und Ablaufteile.

## Worum es geht

Die App tut technisch, was sie soll, ist aber weit von Hennings Vorstellung entfernt: Angaben werden
überschrieben oder nicht übernommen, der Grundriss-Editor reißt das Haus auseinander, der Garten fehlt
dort, und es ist unklar, was gerade „der Entwurf“ ist.

**Ziel:** Die App hilft, das ganze Grundstück als ein Bild zu entwerfen – Haus, Garten, Einfahrt, Garage,
Terrasse. Steht ein Entwurf in der engeren Auswahl, wird er in 3D gezeigt; danach folgt die
Innenarchitektur passend zum Gesamtkonzept. Anpassen ist in jedem Schritt einfach.

Die App soll so nah wie möglich an einen Architekten herankommen. Sie ersetzt ihn nicht für Statik und
Bauantrag.

## Entscheidungen

1. **Reihenfolge:** erst ein solides, anpassbares Grundstücksbild, dann 3D, dann Innen.
2. **Fest bleibt fest:** Was man selbst festlegt (Hauslage, Einfahrt, Straßenseite, Baufenster, Geschosse,
   später gesperrte Räume und Flächen), ändern KI und Server nicht. Abweichung nur per Schalter
   („Haus beliebig platzieren“, Standard aus). Passt etwas nicht, gibt es einen Hinweis statt einer
   stillen Änderung.
3. **Sonne:** Bei freier Platzierung rückt das Haus nach Norden, der Garten bleibt im Süden und Westen groß.
   Der Hausschatten zählt. Liegt dort die Straße, schützt eine Hecke.
4. **Ein Bild, ein Editor:** Das Haus ist ein zusammenhängender Körper; Räume teilen Wände, an einer Wand
   ziehen ändert beide Nachbarn, keine Lücken, Türen und Fenster wandern mit. Einrasten im 25-cm-Raster
   und an Kanten, Maße beim Ziehen. Garten, Einfahrt, Garage, Wege im selben Bild. Antippen öffnet eine
   Leiste (Name, Größe, Art, Löschen, Schloss). Räume tauschen durch Ziehen. Alles rückgängig zu machen.
   Herausgezoomt Grundstück, hineingezoomt Grundriss mit Türen, Fenstern, Möbeln.
5. **Wünsche werden geprüft:** Jede Antwort wird eine Anforderung, die der Server am fertigen Entwurf
   prüft. „Muss“ wird eingehalten oder der Entwurf nicht gezeigt; „wäre schön“ wird bewertet. Jeder
   Entwurf zeigt „Eure Wünsche: 10 von 12 erfüllt“ mit den offenen Punkten und Grund. Nichts wird
   abgeschnitten. Muss/Wäre-schön ist je Wunsch umschaltbar.
6. **Ablauf in drei Stufen:** Vorschläge → engere Auswahl (höchstens drei; anpassen, vergleichen, 3D) →
   euer Entwurf (Innenarchitektur, genaue Kosten). Es fallen weg: schnelle Vorschläge ohne KI, das
   getrennte Garten-Menü, der Stern. Verworfenes kommt ins Archiv. Die Startseite zeigt den nächsten Schritt.
7. **Haus und Garten immer als ein Konzept.** Ändert sich das Haus, zieht der Garten mit oder die App
   fragt. „Garten neu vorschlagen“ plant nur außen neu.
8. **Anpassen:** selbst im Bild ist der Normalfall (sofort, ohne KI). Die KI für größere Wünsche: ändert
   nur das Betroffene, zeigt Vorher-Nachher mit markierten Unterschieden; man kann etwas antippen und
   dazu etwas sagen. Die App bietet Korrekturen an, wenn eine Änderung einen Wunsch verletzt.
9. **Geräte:** iPhone, iPad und Mac; Abgleich über iCloud.
10. **3D:** entsteht auf dem Gerät aus dem Entwurf und bleibt synchron. Von außen drehen, Dach und
    Obergeschoss ausblenden, innen durchgehen, Sonnenstand nach Tages- und Jahreszeit, Dachform wählbar.
    Geändert wird im 2D-Bild. Nicht in der ersten Fassung: Fotorealismus, Kamera-Ansicht (AR).
11. **Innen:** ein Stil für innen und außen (Farben, Böden, Materialien, Fassade), Möbel mit echten Maßen
    je Raum, Küche und Bad als eigene Bausteine, Rückmeldung an den Grundriss, Lichtplanung, grobe Kosten.
    Später: Elektroplan, echte Produkte, fotorealistische Raumbilder.
12. **Qualität der Entwürfe:** Die KI plant in der Rolle eines Senior-Architekten (15+ Jahre,
    Einfamilienhäuser) mit fester Arbeitsweise: Grundstück lesen → Zonen → Räume → Garten.
    Architekten-Regeln liegen fest im Server. Ein Kritiker-Durchgang prüft und lässt einmal nachbessern.
    Der Server rechnet mehr Entwürfe, als er zeigt. Wartezeit zwei bis drei Minuten ist in Ordnung.
13. **Grundstück:** ebenes Rechteck (19 × 25 m, Straße im Süden), keine Nachbarn. Schräge Grenzen,
    Gefälle und Nachbarkörper später.

## Architekten-Regeln (Server)

- Garage/Carport liegt am Hausrand an der Einfahrt, nie mitten im Haus.
- Jeder Raum ist über Diele oder Flur erreichbar; Durchgang nur durch Wohnen/Essen.
- Aufenthaltsräume haben eine Außenwand.
- Treppe an der Diele, Bäder übereinander.
- Ruhige Außenform ohne unnötige Zacken.
- Haustür von der Straße aus zu finden.

## Bauschritte

Nach jedem Schritt ist die App benutzbar und kann aufs iPhone.

1. **Verlass (gebaut, 0.12.0):** Fest bleibt fest (Hauslage), Sonnen-Bewertung richtig, Garage an die Einfahrt, Wünsche als
   geprüfte Liste am Entwurf, Architekten-Rolle und Arbeitsweise im Prompt, Regeln im Server.
2. **Das eine Bild (gebaut, 0.13.0; iCloud-Abgleich und Mitziehen des Gartens noch offen):** neuer Editor für iPhone, iPad, Mac. Dazu: Garage oder Carport darf an der
   Grundstücksgrenze stehen (im Grenzabstand, am Ende der Einfahrt), nicht nur als Raum im Haus.
3. **Der Ablauf:** drei Stufen, Vergleich, gezielte KI-Änderung mit Vorher-Nachher, Kritiker-Durchgang.
   *(gebaut, 0.14.0–0.16.0: drei Stufen, Vergleich, Archiv, „Mit KI ändern“ mit Vorher-Nachher,
   Kritiker-Durchgang im Server, gezielte Änderung (nicht betroffene Räume bleiben),
   „Korrigieren lassen“, wenn eine Änderung einen Wunsch verletzt.)*
4. **3D.** *(gebaut: Haus und Grundstück in 3D aus dem Entwurf, von außen drehen, Dach und
   Obergeschoss ausblenden, Dachform wählbar (je Entwurf gespeichert), Sonnenstand nach Monat und Uhrzeit
   mit Schatten, innen durchgehen (umsehen, gehen, in einen Raum springen). Vereinfacht: feste Höhen,
   keine Möbel und keine Treppe in 3D, Dach bei L-Form als eine Fläche.)*
5. **Innen** mit Lichtplanung.
6. **Später:** Elektroplan, fotorealistische Bilder, AR, Bauunterlagen hochladen, Nachbarn, Gefälle.

Bestehende Daten: Angaben aus dem Interview bleiben; alte Entwürfe und Vorschläge kommen ins Archiv
(nur ansehen).

## Offen

- Welche Angaben Henning konkret vermisst hat.
- Vergleich Claude gegen Codex, sobald der Claude-Login auf dem Server erneuert ist (trägt Henning ein).
