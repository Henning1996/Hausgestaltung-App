# HausPlaner – Hinweise für Claude

Private iOS-App (SwiftUI, SwiftData) zum Planen unseres Hauses, dazu ein Python-Server (FastAPI) mit Planungs-Engine und KI-Anbindung. Überblick und Funktionsstand: `README.md`.

## Grundprinzip

**Die KI plant, die Engine konstruiert und prüft.** Die KI liefert Raumprogramm, Wünsche und Ideen. Geometrie (Grundrisse, Maße, Lage) erzeugt und prüft die deterministische Python-Engine (OR-Tools CP-SAT) in `server/hausplaner/engine`.

- Keine neue Geometrie-Logik in KI-Prompts stecken. Neue Planungslogik gehört in die Python-Engine.
- Die App bleibt eine native iPhone-App (kein Web-Frontend).
- Prüfergebnisse kennen vier Zustände: bestanden, Warnung, nicht bestanden, nicht geprüft.

## Wo was liegt

```
HausPlaner/Logic/   reines Swift ohne UI (testbar)
HausPlaner/Views/   SwiftUI
HausPlaner/Models/  SwiftData-Modelle
HausPlanerTests/    Unit-Tests für Logic/
server/hausplaner/  engine/, ai/, site/, model/, main.py (FastAPI)
server/tests/       pytest
docs/superpowers/   specs/ (Design), plans/ (Umsetzungspläne), reviews/
project.yml         XcodeGen-Definition, Version der App
```

## Bauen und testen

**Immer aus `~/Developer/Hausgestaltung-App` bauen.** Xcode zerlegt Pfade mit „ – “ (z. B. „Schreibtisch – MacBook Air …“) und findet die Swift-Dateien nicht. Symlinks helfen nicht.

Das Xcode-Projekt wird aus `project.yml` erzeugt und ist nicht eingecheckt. Nach neuen Dateien oder Änderungen an `project.yml`: `xcodegen generate`.

```sh
# iOS: bauen bzw. testen (Simulator)
xcodegen generate
xcodebuild -scheme HausPlaner -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath <dd> build
xcodebuild -scheme HausPlaner -destination 'platform=iOS Simulator,name=iPhone 17 Pro' -derivedDataPath <dd> test

# Server
cd server && uv run pytest -q
```

`<dd>` ist ein Ordner im Scratchpad, nicht im Repo. Die Ausgabe in eine Log-Datei umleiten und nach `error:`, `BUILD SUCCEEDED/FAILED`, `TEST SUCCEEDED/FAILED` greppen.

Eine Aufgabe ist erst fertig, wenn die betroffenen Tests (Swift und/oder Python) grün sind. Neue Logik bekommt Tests: in `HausPlaner/Logic` → `HausPlanerTests`, in der Engine → `server/tests`.

## Aufs iPhone (über WLAN)

Am einfachsten mit `/deploy-iphone` (`.claude/commands/deploy-iphone.md`). Von Hand:

```sh
xcodegen generate
xcodebuild -scheme HausPlaner -destination 'platform=iOS,name=iPhone von Henning' \
  -allowProvisioningUpdates DEVELOPMENT_TEAM=3BTXJM84NR CODE_SIGN_STYLE=Automatic \
  -derivedDataPath <dd> build
xcrun devicectl device install app --device "iPhone von Henning" <dd>/Build/Products/Debug-iphoneos/HausPlaner.app
xcrun devicectl device process launch --device "iPhone von Henning" --terminate-existing de.henning.hausplaner
```

Das iPhone muss entsperrt und im selben WLAN sein.

## Server

- Läuft als Docker-Container `hausplaner-server` auf dem Strato-Server (`ssh strato`), Ordner `/opt/hausplaner`, Port 4020. Dort gibt es kein git.
- Update nur nach ausdrücklicher Freigabe durch Henning. Ablauf: Backup (`tar czf /opt/hausplaner-backup-<zeit>.tgz --exclude=.env hausplaner`), dann `rsync -az --delete --exclude .env --exclude .venv --exclude .ruff_cache --exclude __pycache__ --exclude .pytest_cache server/ strato:/opt/hausplaner/`, dann `docker compose up -d --build`.
- Auf Strato ist ghcr.io nicht erreichbar, uv deshalb per pip installieren.

## Geheimnisse

- API-Schlüssel und App-Token trägt nur Henning selbst ein: Server in `/opt/hausplaner/.env`, App in `Config/Secrets.xcconfig` (gitignored). Nie selbst eintragen, nie committen.
- Die Abo-Logins (Claude Code, Codex) auf dem Server erneuert nur Henning per SSH.

## Versionen

Bei jeder sichtbaren Änderung `MARKETING_VERSION` und `CURRENT_PROJECT_VERSION` in `project.yml` erhöhen und den Abschnitt „Stand“ im `README.md` mit der neuen Version ergänzen.

## Arbeitsweise

- Größere Features: erst Spec in `docs/superpowers/specs/`, dann Plan in `docs/superpowers/plans/`, dann umsetzen.
- Kleine, abgeschlossene Commits.
- Wenn sich Befehle, Pfade, Abläufe oder Projektregeln ändern, diese CLAUDE.md im selben Commit mit anpassen. Gibt Henning eine Korrektur, die auch für spätere Sessions gilt, als Regel hier aufnehmen.
- Commit-Nachrichten auf Deutsch: `Bereich: was sich ändert` (z. B. „Skizze: Hinweise auf der Karte“), darunter bei Bedarf ein kurzer Absatz, was sich für die Nutzer ändert.
- Texte in der App: Deutsch, schlicht und alltagsnah, keine Fachbegriffe ohne Erklärung.

## Hooks (`.claude/settings.json`)

- `protect-secrets.sh` sperrt Änderungen an `Config/Secrets.xcconfig` und `.env`-Dateien (`.env.example` bleibt frei).
- `version-reminder.sh` erinnert am Ende einer Antwort einmal daran, die Version zu erhöhen, wenn App-Code geändert wurde.
