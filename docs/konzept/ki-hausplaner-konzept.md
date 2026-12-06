# KI-gestützter Hausplaner

**Produkt- und Architekturkonzept | Version 1.0**  
Stand: 6. Dezember 2026  
Status: Konzeptentwurf – Grundlage für die Umsetzung mit Claude Code und ChatGPT

## 1. Produktvision

Entwickelt werden soll eine interaktive Anwendung, mit der Bauherr*innen aus individuellen Anforderungen, Grundstücksdaten und persönlichen Vorlieben maßstabsgetreue, editierbare Hausgrundrisse erstellen, vergleichen und weiterentwickeln können.

Die Anwendung ist kein reiner Bildgenerator. Sie kombiniert Sprachmodelle, eine mathematische Planungs- und Geometrie-Engine sowie eine regelbasierte Qualitätskontrolle. Sie soll sich wie ein virtuelles Architekturbüro anfühlen: Anforderungen verstehen, Konzepte entwickeln, Varianten vergleichen und Änderungen nachvollziehbar umsetzen.

**Leitprinzip: Die KI plant, die Software konstruiert und prüft.**

Langfristig soll die Anwendung auch Grundstücksvorgaben, Baukosten, Möblierung, Sonnenverlauf, Gebäudetechnik und 3D-Visualisierung berücksichtigen. Sie unterstützt die Vorplanung, ersetzt aber keine genehmigungsfähige Planung, statische Prüfung oder professionelle Fachplanung.

## 2. Ziele und Nicht-Ziele

### Ziele

- Individuelle Grundrisse aus natürlichsprachlichen Anforderungen entwickeln.
- Unterschiedliche Architekturkonzepte statt bloßer Standardgrundrisse anbieten.
- Räume, Wände, Öffnungen und Flächen geometrisch konsistent abbilden.
- Entwürfe anhand nachvollziehbarer Kriterien vergleichen.
- Änderungen gezielt am bestehenden Entwurf vornehmen, ohne unbeteiligte Bereiche unnötig zu verändern.
- Anforderungen und Entscheidungen dauerhaft speichern und versionieren.
- Claude und OpenAI-Modelle modular und austauschbar einsetzen.

### Nicht-Ziele des MVP

- Automatisierte Erstellung genehmigungsfähiger Bauunterlagen.
- Verbindliche Aussagen über Baurecht, Statik, Brandschutz oder Baukosten.
- Vollständige BIM-Software oder Ersatz für CAD-Fachprogramme.
- Fotorealistische Visualisierung als Voraussetzung für einen funktionierenden Grundriss.

## 3. Aufgabenverteilung zwischen Claude und ChatGPT

Die folgende Zuordnung ist eine technische Ausgangshypothese, keine nachgewiesene Rangliste. Die tatsächliche Modellwahl erfolgt später anhand identischer Testfälle, Ergebnisqualität, Kosten und Laufzeit.

| Aufgabe | Ausgangsempfehlung | Begründung |
|---|---|---|
| Entwicklung und Wartung der Anwendung | Claude Code | Bestehender agentischer Entwicklungsworkflow; Arbeit an einer größeren Codebasis |
| Softwarearchitektur und API-Design | Claude und ChatGPT | Unabhängige Entwürfe und gegenseitige Reviews |
| Erfassung von Bauherrenwünschen | ChatGPT | Dialogorientierte Anforderungsanalyse und verständliche Rückfragen |
| Kreative Architekturkonzepte | ChatGPT | Variantenbildung, Wohnkonzepte und gestalterische Ideen |
| Strukturierte Raumplanung | Claude | Kandidat für die Transformation in ein formalisiertes Raumprogramm |
| Analyse von Grundstücksdokumenten | Beide | Extraktion mit Quellenbezug und unabhängige Prüfung |
| Räumliches und geometrisches Schlussfolgern | Beide testen | Kein Modell erhält ungeprüft die Verantwortung für die Geometrie |
| Geometrie und exakte Flächen | Klassischer Code | Reproduzierbare und überprüfbare Berechnungen |
| Mathematische Optimierung | Solver | Harte Nebenbedingungen und Optimierungsziele |
| Architekturkritik | Jeweils das andere Modell | Unabhängige Bewertung; keine Garantie für Fehlerfreiheit |
| Visualisierung | 2D-/3D-Engine, optional OpenAI-Bildgenerierung | Geometrietreue Darstellung und ergänzende atmosphärische Bilder |

Claude Code entwickelt die Anwendung. Innerhalb der Anwendung werden Sprachmodelle über entsprechende APIs eingebunden. ChatGPT- bzw. Claude-Abonnements sind nicht automatisch mit API-Nutzung gleichzusetzen; API-Zugang und Abrechnung müssen separat geprüft werden.

## 4. Nutzererlebnis

1. Projekt erstellen und Grundstück, Hausgröße, Geschosse, Budget und Wünsche erfassen.
2. Die KI erkennt Widersprüche, fehlende Angaben und Prioritäten.
3. Ein strukturiertes Raumprogramm wird zur Freigabe angezeigt.
4. Die KI entwirft mehrere Konzepte, beispielsweise flächeneffizient, architektonisch besonders oder wohnkomfortorientiert.
5. Die Planungsengine erzeugt geometrisch konsistente Grundrissvarianten oder meldet, dass die Anforderungen nicht gemeinsam erfüllbar sind.
6. Die Anwendung prüft jede Variante und stellt sie mit Flächen, Bemaßungen und begründeten Bewertungen dar.
7. Nutzer*innen wählen eine Variante aus und formulieren Änderungen im Chat oder bearbeiten den Grundriss direkt.
8. Eine neue Version wird erzeugt, geprüft und mit der vorherigen verglichen. Die alte Version bleibt wiederherstellbar.

Beispiel für einen Änderungswunsch:

> Vergrößere das Wohnzimmer um fünf Quadratmeter, ohne die Gesamtwohnfläche zu erhöhen. Beide Büros müssen unverändert bleiben.

Die Anwendung ermittelt betroffene Anforderungen, fixiert die Büros, sucht zulässige Anpassungen und zeigt anschließend die Flächenänderungen sowie mögliche Zielkonflikte. Ist keine zulässige Lösung möglich, erklärt sie den Konflikt, statt unbemerkt Anforderungen zu verletzen.

## 5. Systemarchitektur

```mermaid
flowchart TD
    A[Nutzer: Chat und Grundrisseditor] --> B[Projekt-API und Orchestrator]
    B --> C[Anforderungsmanager]
    C --> D[Versioniertes Anforderungsmodell]
    D --> E[Architekturkonzepte]
    E --> F[Fachplaner: Raumprogramm und Beziehungen]
    F --> G[Constraint-Solver und Geometrie-Engine]
    G --> H[Deterministische Validierung]
    H -->|Fehler oder Konflikt| G
    H -->|Gültige Kandidaten| I[Unabhängige Architekturkritik]
    I --> J[Variantenvergleich und Freigabe]
    J --> K[2D-Editor und optionale 3D-Ansicht]
    K -->|Änderungswunsch| B
    B <--> L[(Projekt- und Versionsspeicher)]
```

Die Anwendung soll über einen zentralen Orchestrator verfügen. Agenten werden für klar abgegrenzte Aufgaben aufgerufen und liefern strukturierte Ergebnisse. Ein Agent schreibt nicht eigenmächtig in den freigegebenen Projektstand.

Für das MVP ist eine modulare Anwendung mit wenigen klaren Modellaufrufen ausreichend. Mehrere logische Agenten müssen nicht zwangsläufig als eigenständige Dienste oder dauerhaft laufende Prozesse implementiert werden.

### 5.1 Anforderungsmanager

- Erfasst Wünsche und übersetzt sie in strukturierte Anforderungen.
- Unterscheidet Pflichtanforderungen, Präferenzen und offene Fragen.
- Erkennt Konflikte, etwa eine zu kleine Gebäudehülle für die gewünschte Raumfläche.
- Speichert Anforderungen mit stabilen IDs, Prioritäten und Herkunft.
- Schlägt Änderungen vor, überschreibt bestätigte Anforderungen aber nicht stillschweigend.

### 5.2 Chefarchitekt

- Entwickelt unterschiedliche räumliche und gestalterische Konzepte.
- Berücksichtigt Orientierung, Tageslicht, Privatsphäre, Wege und Wohnkomfort.
- Definiert konzeptuelle Gebäudehüllen, Funktionszonen und Raumbeziehungen.
- Begründet Unterschiede und Zielkonflikte zwischen Varianten.

### 5.3 Fachplaner

- Überführt Konzepte in formale Raumprogramme.
- Definiert Zielflächen, Mindestmaße, Geschosszuordnung und erforderliche Nachbarschaften.
- Berücksichtigt Zugänge, Treppen, Flure und Installationszonen als Anforderungen.
- Übergibt maschinenlesbare Constraints an die Planungsengine.
- Trifft keine ungeprüften Aussagen zur baurechtlichen oder statischen Zulässigkeit.

### 5.4 Grundstücksanalyst (Ausbaustufe)

- Extrahiert Grundstücksgrenzen, Baugrenzen, Orientierung und weitere Vorgaben aus Eingabedaten und Dokumenten.
- Speichert Quellen, Seitenangaben, Unsicherheiten und Bestätigungsstatus.
- Unterscheidet verbindliche Regeln von Annahmen.
- Übernimmt keine unbestätigten Dokumentinterpretationen als verbindliche Rechtsprüfung.

### 5.5 Planungs- und Geometrie-Engine

Die Engine ist das Herzstück der Anwendung und die maßgebliche Quelle für Grundrissgeometrie.

- Erzeugt Räume und Gebäudehüllen anhand formaler Nebenbedingungen.
- Verhindert Überschneidungen von Raumflächen.
- Stellt erforderliche räumliche Nachbarschaften und Zugänge her.
- Berechnet Wandgeometrien, Raumflächen und Öffnungen.
- Optimiert weiche Ziele wie kurze Verkehrswege oder geringe Flächenabweichungen.
- Liefert mehrere hinreichend unterschiedliche Kandidaten.
- Meldet fehlende oder unzulässige Lösungen nachvollziehbar zurück.

Für einen ersten Prototyp werden rechteckige Räume und rechtwinklige Gebäudehüllen auf einem diskreten Raster empfohlen. Freiformen, komplexe Polygone und anspruchsvolle Geschossversätze können später ergänzt werden.

OR-Tools CP-SAT ist ein möglicher Solver für diskrete Raumplatzierung. Flächenprodukte, variable Raumabmessungen, gemeinsame Wandlängen und Türpositionen müssen explizit modelliert werden; der Solver ist kein fertiger Grundrissgenerator. Shapely kann ergänzend Polygonoperationen und geometrische Prüfungen übernehmen.

### 5.6 Technischer Validator

Deterministische Prüfungen haben Vorrang vor KI-Bewertungen.

| Prüfbereich | Beispiel |
|---|---|
| Raumgeometrie | Positive Abmessungen, gültige Polygone, keine unbeabsichtigten Überlappungen |
| Gebäudehülle | Räume liegen innerhalb der vorgesehenen Geschossfläche |
| Flächen | Zielflächen, Mindestflächen und Gesamtflächen innerhalb definierter Toleranzen |
| Erschließung | Jeder benötigte Raum ist über zulässige Öffnungen erreichbar |
| Türen und Fenster | Öffnungen liegen auf passenden Wandsegmenten und kollidieren nicht unzulässig |
| Geschossbezug | Treppenöffnungen und vertikale Verbindungen passen zusammen |
| Anforderungen | Alle bestätigten Pflichtanforderungen werden geprüft |
| Änderungen | Gesperrte Räume und Anforderungen bleiben unverändert |

Prüfstatus: `PASS`, `FAIL`, `WARNING`, `NOT_CHECKED`. Eine Variante darf nur dann als technisch gültig im Umfang des implementierten Regelwerks bezeichnet werden, wenn alle harten Prüfungen bestanden sind. Nicht implementierte Prüfungen müssen sichtbar bleiben.

### 5.7 Architekturkritiker

- Bewertet gültige Entwürfe aus Sicht von Wohnqualität, Alltagstauglichkeit und gestalterischer Qualität.
- Erkennt mögliche Schwächen, beispielsweise lange Wege oder ungünstige Raumbeziehungen.
- Begründet Empfehlungen anhand konkreter Entwurfsdaten.
- Liefert Verbesserungsvorschläge, ändert aber nicht selbstständig die Geometrie.
- Kennzeichnet subjektive Urteile und unsichere Aussagen.

### 5.8 Visualisierung

- Maßstabsgetreue 2D-Darstellung direkt aus dem kanonischen Geometriemodell.
- Darstellung von Wänden, Öffnungen, Raumbezeichnungen, Maßen und Flächen.
- Optional 3D-Modell aus derselben Geometrie.
- Generative Bilder ergänzen die architektonische Atmosphäre, sind aber keine maßhaltige Referenz und können vom Grundriss abweichen.

## 6. Gemeinsames Datenmodell

Alle Komponenten arbeiten auf einem gemeinsamen, versionierten Projektmodell. Die Chat-Historie allein ist keine zuverlässige Quelle des Projektzustands.

Beispiel eines vereinfachten Anforderungsmodells (kein fertiges API-Schema):

```json
{
  "schemaVersion": "1.0",
  "projectId": "courtyard-test",
  "plot": {
    "areaM2": 476,
    "streetDirection": "S",
    "boundary": null,
    "buildableArea": null
  },
  "building": {
    "storeys": 2,
    "targetLivingAreaM2": { "min": 140, "max": 160 },
    "roofType": "flat"
  },
  "rooms": [
    {
      "id": "office-01",
      "type": "office",
      "storey": "EG",
      "targetAreaM2": 12,
      "priority": "required"
    },
    {
      "id": "living-01",
      "type": "living_dining",
      "storey": "EG",
      "targetAreaM2": 35,
      "priority": "preferred"
    }
  ],
  "relationships": [
    {
      "from": "living-01",
      "to": "kitchen-01",
      "type": "open_connection",
      "priority": "required"
    }
  ],
  "locks": [],
  "assumptions": [],
  "openQuestions": ["Exact plot polygon and buildable envelope"]
}
```

Die Beispielraumgrößen sind illustrative Annahmen; die referenzierte Küche wäre im vollständigen Raumprogramm ebenfalls zu definieren. Fehlende Grundstückskoordinaten dürfen nicht aus der Grundstücksfläche erfunden werden.

### Zentrale Entitäten

| Entität | Inhalt |
|---|---|
| Project | Projektmetadaten und aktueller Versionsstand |
| Plot | Grundstückspolygon, Orientierung, Baugrenzen und bestätigte Vorgaben |
| Requirement | Anforderung, Priorität, Quelle und Status |
| Concept | Architekturidee, Funktionszonen und Zielsetzung |
| Floor | Geschoss, Höhenlage und Gebäudehülle |
| Room | Stabile ID, Typ, Polygon, Anforderungen und Geschoss |
| Wall | Geometrie, Dicke und angrenzende Bereiche |
| Opening | Tür, Fenster oder Durchgang mit Bezug auf ein Wandsegment |
| Variant | Entwurf mit Geometrie, Bewertungen und Modellprovenienz |
| ValidationResult | Regel-ID, Schweregrad, betroffene Elemente und Begründung |
| Revision | Version, Elternversion, Änderungsauftrag und Geometriedifferenz |

### Geometriekonventionen

- Intern eindeutige Maßeinheit, beispielsweise ganzzahlige Millimeter.
- Einheitliches Koordinatensystem über alle Geschosse.
- Klare Unterscheidung zwischen lichten Raummaßen, Wandachsen und Außenmaßen.
- Stabile IDs für Räume, Wände und Öffnungen.
- Definierte Flächenbegriffe: geometrische Nettofläche ist nicht automatisch Wohnfläche nach WoFlV.
- 2D, 3D, Export und Berechnungen basieren auf derselben Geometrie.

## 7. Variantenbewertung

Zuerst werden harte Anforderungen geprüft. Erst danach werden gültige Kandidaten anhand weicher Kriterien bewertet.

| Kriterium | Beispiele für Messung oder Bewertung |
|---|---|
| Flächeneffizienz | Verkehrsflächenanteil, Abweichung vom Raumprogramm |
| Wohnkomfort | Wege, Privatsphäre, Raumbeziehungen |
| Architektur | Gestalterische Qualität und Eigenständigkeit; subjektives KI-Urteil |
| Kosteneffizienz | Zunächst nur Proxys wie Außenwandlänge, Gebäudeform und Komplexität |
| Grundstücksnutzung | Orientierung und verfügbare Außenflächen bei bekannten Grenzen |

Gewichtungen sollen projektbezogen anpassbar sein. Messwerte und subjektive Einschätzungen werden getrennt angezeigt. Ein Gesamtwert darf niemals eine verletzte Pflichtanforderung verdecken. Kosteneffizienz-Proxys sind keine belastbare Baukostenschätzung.

## 8. Benutzeroberfläche

### Projektübersicht

- Aktive Entwurfsvariante und Versionsnummer.
- Fortschritt der Anforderungserfassung und offene Entscheidungen.
- Zusammenfassung von Fläche, Geschossen und Prüfstatus.

### Planungsarbeitsplatz

- Grundrisseditor mit Geschossumschaltung, Zoom und Maßanzeige.
- Raumliste mit Soll-/Ist-Flächen.
- Chat für Änderungsaufträge.
- Möglichkeit, Räume oder Anforderungen zu sperren.
- Änderungsansicht mit hervorgehobenen betroffenen Räumen.
- Rückgängig-Funktion und Versionshistorie.

### Variantenvergleich

- Grundrisse nebeneinander oder per Umschaltung.
- Messbare Kennzahlen und begründete qualitative Bewertungen.
- Sichtbare Warnungen, Annahmen und nicht geprüfte Anforderungen.

## 9. Vorgeschlagener Technologie-Stack

| Schicht | Technologie |
|---|---|
| Entwicklungsagent | Claude Code |
| Frontend | React, TypeScript |
| Backend | Python, FastAPI |
| Datenvalidierung | Pydantic / JSON Schema |
| Modellintegration | Anthropic API, OpenAI API |
| Optimierung | Google OR-Tools CP-SAT |
| Geometrie | Shapely und eigene Geometriefunktionen |
| 2D-Darstellung | SVG |
| 3D-Darstellung (später) | Three.js |
| Datenbank | PostgreSQL, optional SQLite für lokalen Prototyp |
| Export (später) | SVG, PDF, DXF, IFC / IfcOpenShell |
| Tests | pytest, Frontend- und End-to-End-Tests |

Die Auswahl ist ein Umsetzungsvorschlag. Bibliotheksversionen, Lizenzbedingungen, Modellverfügbarkeit und API-Preise sind vor der Implementierung zu verifizieren.

### Modelladapter und Orchestrierung

- Einheitliche Schnittstelle für strukturierte Modellaufrufe.
- Konfiguration von Modell, Anbieter, Timeout und Kostenlimit pro Aufgabe.
- Schema-Validierung aller Modellausgaben.
- Begrenzte Wiederholungen und kontrollierte Fehlerbehandlung.
- Speicherung von Modellversion, Promptversion, Laufzeit und Kosten pro Entwurf.
- Keine zwingende Abhängigkeit von beiden Anbietern für jeden Planungsschritt.

## 10. Entwicklungsroadmap

### Phase 1 – Technischer Kern / MVP

- Raumprogramm mit Pflichtanforderungen und Präferenzen als JSON erfassen.
- Rechteckige, eingeschossige Gebäudehülle und Räume abbilden.
- Erste Raumplatzierung mit Solver erstellen.
- Flächen, Überschneidungen, Wände, grundlegende Türverbindungen und Erreichbarkeit prüfen.
- SVG-Grundriss rendern und mehrere Kandidaten vergleichen.
- Testfälle für zulässige und unlösbare Raumprogramme erstellen.

### Phase 2 – KI-gestützte Planung

- Natürlichsprachliche Anforderungserfassung integrieren.
- Architektur- und Fachplanerrollen mit strukturierten Ergebnissen anbinden.
- Unabhängige KI-Kritik und nachvollziehbare Variantenbewertung ergänzen.
- Modelle gegeneinander testen und pro Rolle konfigurieren.

### Phase 3 – Interaktive Hausplanung

- Mehrgeschossige Häuser inklusive Treppen und vertikaler Verbindungen unterstützen.
- Versionshistorie, Raum-Locks und gezielte Änderungsaufträge umsetzen.
- Grundrisseditor und Variantenvergleich ausbauen.
- Eigenes Hausprojekt als vollständigen End-to-End-Test abbilden.

### Phase 4 – Ausbau zum Hausplaner

- Grundstücksdokumente und bestätigte baurechtliche Vorgaben integrieren.
- Garage, Terrasse, Pool, Zufahrt und Außenflächen berücksichtigen.
- Möblierung, 3D-Modell und ergänzende Visualisierungen.
- Baukostenindikationen mit transparenten Annahmen und Quellen.
- Fachplaner- und CAD/BIM-Export.

## 11. Referenzprojekt: Eigenes Einfamilienhaus

Das eigene Hausbauprojekt eignet sich als realitätsnaher Testfall für die Ausbaustufen. Ausgangspunkt sind folgende Wünsche aus der bisherigen Planung, keine verbindlich freigegebene CAD-Geometrie:

- Grundstück Nr. 93, 476 m²; Straße im Süden, Haus möglichst im Norden.
- Wohnfläche ungefähr 140–160 m², zwei Geschosse, Flachdach.
- Zwei getrennte Arbeitszimmer.
- Offener Wohn-, Ess- und Küchenbereich mit Speisekammer.
- Hauswirtschafts- und Abstellflächen.
- Garage mit Hauszugang sowie separater Haupteingang.
- Terrasse, Pool, Zufahrt und Tor.
- Individuelle moderne Architektur; keine bloße Standardhauslösung.

Die konkrete Grundstücksform, Baugrenzen, verbindlichen Raummaße und der freigegebene Planstand müssen als separate Eingangsdaten vorliegen. Dieses Konzept enthält bewusst keinen rekonstruierten COURTYARD-V18-Grundriss.

### Beispielhafte Abnahmeszenarien

| Szenario | Erwartung |
|---|---|
| Zwei Büros als Pflichtanforderung | Beide sind vorhanden und separat erschlossen |
| Wohnzimmer um 5 m² vergrößern | Zielfläche steigt innerhalb der definierten Toleranz, Gesamtflächenziel bleibt erhalten oder Konflikt wird gemeldet |
| Büros sperren | Geometrie der gesperrten Büros bleibt unverändert |
| Unrealistisch großes Raumprogramm | Unlösbarkeit wird erklärt, kein ungültiger Entwurf als Erfolg ausgegeben |
| Variante wechseln | Vorheriger Entwurf bleibt unverändert und wiederherstellbar |
| Mehrgeschossiger Entwurf | Treppen und zugehörige Öffnungen sind geometrisch konsistent |

## 12. Qualitätsstrategie und Definition of Done

Ein MVP gilt als abnahmefähig, wenn:

- Mindestens ein definiertes, zulässiges Test-Raumprogramm automatisch in einen maßstabsgetreuen Grundriss überführt werden kann.
- Mehrere Kandidaten für geeignete Testfälle erzeugt und nachvollziehbar verglichen werden können.
- Alle implementierten harten Geometrie- und Erschließungsregeln bestanden sind.
- Unlösbare Eingaben eindeutig als solche behandelt werden.
- Flächen und Maße aus der Geometrie berechnet werden, nicht aus KI-Texten.
- Eingaben, Ergebnisse und Prüfberichte reproduzierbar gespeichert werden.
- Automatisierte Tests die wichtigsten Erfolgs- und Fehlerfälle abdecken.
- Die UI klar zwischen geprüften, nicht geprüften und fehlgeschlagenen Bedingungen unterscheidet.

Für spätere Phasen werden zusätzliche Abnahmekriterien für Modellintegration, Versionsänderungen, Raum-Locks, Mehrgeschossigkeit und Grundstücksregeln definiert.

### Vergleich Claude vs. OpenAI

Beide Anbieter erhalten dieselben Aufgaben, denselben Eingabestand, dasselbe Ausgabeschema und vergleichbare Ressourcenlimits. Modellqualität wird auf mehreren Testfällen und Wiederholungen gemessen.

Relevante Kennzahlen:

- Anteil erfüllter Pflichtanforderungen.
- Gültigkeit strukturierter Ausgaben.
- Anzahl geometrischer Fehler nach der Solver-Verarbeitung.
- Anzahl notwendiger Korrekturen und menschlicher Eingriffe.
- Qualität der Architekturkonzepte anhand einer festen Bewertungsrubrik.
- Kosten und Laufzeit je erfolgreich akzeptiertem Entwurf.

Ein Modell wird nur dann bevorzugt, wenn es bei der konkreten Rolle einen nachvollziehbaren Vorteil zeigt. Der Solver und das Regelwerk bleiben unabhängig von der Modellwahl.

## 13. Risiken und Gegenmaßnahmen

| Risiko | Gegenmaßnahme |
|---|---|
| Optisch überzeugende, aber falsche KI-Grundrisse | Deterministische Geometrie und Pflichtvalidierung |
| Zu viele Agenten und unnötige Komplexität | Wenige logische Rollen, modularer Monolith als Start |
| Kontextverlust bei langen Projekten | Versioniertes, kanonisches Projektmodell |
| Ungewollte Änderungen | Stabile IDs, Locks, Differenzansicht und Freigabe |
| Endlose Optimierungsschleifen | Solver-Zeitlimit, begrenzte Retries, explizite Fehlerzustände |
| Unklare Bauvorschriften | Quellenbezug, Bestätigung und professionelle Prüfung |
| Anbieterabhängigkeit | Austauschbare Modelladapter und Regressionstests |
| Hohe API-Kosten | Kostenbudgets, Caching geeigneter Ergebnisse und bedarfsgerechte Modellwahl |
| Sensible Grundstücks- oder Bauherrendaten | Datenminimierung, Zugriffskontrolle, sichere Schlüsselverwaltung und Prüfung der Anbieter-Datenverarbeitung |

## 14. Langfristiges Geschäftspotenzial

Der eigentliche Wettbewerbsvorteil ist nicht der Zugang zu leistungsfähigen Sprachmodellen, sondern die Kombination aus:

- einer eigenen geometrischen Planungsengine,
- einem wachsenden architektonischen Regelwerk,
- einer hochwertigen Änderungs- und Versionslogik,
- validierten Planungsprozessen und einem aussagekräftigen Testbestand,
- einer verständlichen Nutzeroberfläche für Bauherr*innen und gegebenenfalls Fachplaner*innen.

Mögliche spätere Geschäftsmodelle sind projektbezogene Bezahlung, ein Planungsabonnement, eine B2B-Lösung für Hausanbieter und Architekturbüros oder eine API für Grundrissvarianten. Diese Optionen sind Hypothesen und bedürfen einer Markt- und Wirtschaftlichkeitsprüfung.

## 15. Startauftrag für Claude Code

> Nutze dieses Dokument als Produktkonzept und technische Leitlinie. Prüfe zunächst eine gegebenenfalls vorhandene Codebasis und dokumentiere die Ist-Architektur. Erstelle anschließend einen priorisierten Implementierungsplan für Phase 1 mit kleinen, unabhängig testbaren Arbeitspaketen, konkreten Akzeptanzkriterien und klarer Definition of Done. Beginne mit einem reproduzierbaren geometrischen Kern und Test-Raumprogrammen, nicht mit einer umfangreichen Agenteninfrastruktur oder einer fotorealistischen UI. Trenne harte Anforderungen von weichen Optimierungszielen. Verwende ein kanonisches Datenmodell, eine deterministische Validierung und nachvollziehbare Fehlermeldungen. Dokumentiere Annahmen und offene technische Entscheidungen. Implementiere keine späteren Ausbaustufen vorzeitig und melde Zielkonflikte, statt sie durch unbemerkte Anforderungsänderungen zu umgehen.

## 16. Offene Entscheidungen vor der Umsetzung

- Soll der erste Prototyp lokal oder als Webanwendung betrieben werden?
- Welche Anforderungen und Toleranzen gelten im ersten unterstützten Raumprogramm?
- Welche Rasterauflösung, Wandstärken und Flächenbegriffe werden verwendet?
- Welche konkreten Modellversionen liefern pro Rolle die beste Qualität bei vertretbaren Kosten?
- Welche Nutzergruppe soll nach dem Eigenbedarf zuerst adressiert werden?

**Empfohlener erster Meilenstein:** Ein kleiner, vollständig überprüfbarer Grundrissgenerator, der aus einem strukturierten Raumprogramm mehrere geometrisch gültige 2D-Varianten erzeugt. Erst wenn dieser Kern zuverlässig funktioniert, wird die dialogorientierte KI-Planung darauf aufgebaut.
