# Grundriss in 3D

## Wozu

Henning möchte die Grundrisse nicht nur als Zeichnung, sondern als 3D-Modell sehen – im Stil eines aufgeschnittenen „Puppenhauses“ (zwei Beispielbilder im Chat vom 12.12.2026): weiße Wände mit dunkler Oberkante, Holz- und Fliesenböden, Möbel, Blick schräg von oben oder senkrecht. Umschalten zwischen 2D und 3D, drehen und hineinzoomen.

## Ziele

- Umschalter „2D | 3D“ direkt im Entwurfs-Editor, für das gewählte Geschoss.
- Drehen (ein Finger), verschieben (zwei Finger), zoomen (Spreizen, +/−).
- Optik nah an den Beispielen: keine Decke, Wandkanten dunkel, Böden je Raumart, Möbel als Körper, Fenster, offene Türen, Treppe, Garten.
- Das Modell folgt immer dem aktuellen Stand; nichts wird zusätzlich gespeichert.

## Nicht-Ziele

- Bearbeiten in 3D (bleibt in 2D).
- Fotorealismus, eigene Möbelauswahl, Materialwahl.
- 3D in den Vorschaukarten der Vorschläge.

## Wege, die zur Wahl standen

1. **SceneKit, eigenes Modell je Geschoss (gewählt):** in iOS enthalten, die App nutzt es schon für die Hausansicht; Wände, Öffnungen und Möbel kommen aus denselben Daten wie die 2D-Zeichnung.
2. Bestehende Hausansicht erweitern (Dach aus): Dort fehlen Möbel, Bodenbeläge und der Schnitt; die Ansicht hat schon viele Schalter (Sonne, Dach, Durchgehen).
3. RealityKit oder fertige 3D-Möbel: schöner, aber neue Abhängigkeiten und Modelle nötig.

Der Weg ist meine Entscheidung (Henning hat ohne Rückfragen losgeschickt).

## Aufbau

- `Logic/Model3D/FloorPlan3D.swift` (reines Swift, getestet): baut aus Räumen, Öffnungen und Außenflächen Körper (`Solid3D`) in vier Gruppen – Böden, Wände, Möbel, Gelände. `FurnitureSolids` macht aus den 2D-Möbelsymbolen einfache Körper. Wandhöhe wählbar (2,55 m oder 1,20 m).
- `Views/FloorPlan3DView.swift`: SceneKit-Szene mit Sonne, weichem Schatten und gezeichneten Bodenmustern; Kamera passt sich Hoch- und Querformat an.
- `VariantEditorView`: Umschalter in der Titelleiste; die 3D-Ansicht liegt über der Zeichnung, damit Ausschnitt und Zoom der Zeichnung erhalten bleiben.

## Bekannte Grenzen

- Im Obergeschoss ist die Treppe nur als dunkles Loch zu sehen.
- Maße in der Höhe (Brüstung, Türhöhe) sind Annahmen wie in der Hausansicht.
