# HausPlaner-Server

Python-Server (FastAPI) für die Planungs-Engine und die KI-Aufgaben der App.
Einstellungen stehen in `.env` (Vorlage: `.env.example`).

## Tests

```sh
uv run pytest -q
```

## KI über die Abos (Claude Code und Codex)

Statt API-Schlüsseln kann der Server die Abos nutzen: Claude (über das Programm
Claude Code) und ChatGPT (über das Programm Codex). Beide Programme sind im
Docker-Image installiert. In der App erscheinen sie als „Claude (Abo)“ und
„ChatGPT (Abo)“.

### Einschalten

In `.env`:

```sh
ENABLE_CLI_PROVIDERS=1
# optional als Standard für Aufgaben:
TASK_CONCEPTS_PROVIDER=claude-cli   # oder codex-cli
```

Danach neu bauen und starten: `docker compose up -d --build`.

### Einmalig einloggen

Die Logins macht man selbst per SSH auf dem Server, im Ordner mit der
`docker-compose.yml`. Sie liegen im Volume `cli-auth` (`/home/app`) und
bleiben beim Neubauen erhalten.

ChatGPT-Abo (Codex), Anmeldung mit Code im Browser:

```sh
docker compose exec -it hausplaner-server codex login --device-auth
```

Claude-Abo (Claude Code): Programm starten, `/login` eingeben, dem Link folgen,
danach mit `/exit` beenden:

```sh
docker compose exec -it hausplaner-server claude
```

Läuft ein Login ab, meldet die App: „Der …-Login auf dem Server ist abgelaufen
oder fehlt.“ Dann den passenden Befehl oben erneut ausführen.

### Was die Programme dürfen und was nicht

- Sie bekommen den Auftrag nur über die Standardeingabe und laufen in einem
  leeren Temp-Ordner, nicht im Code-Ordner.
- Claude Code läuft ohne Werkzeuge (kein Datei- oder Shell-Zugriff), ohne
  MCP-Server, im Safe-Mode (keine Hooks, `CLAUDE.md` oder Plugins aus
  `/home/app`) und ohne gespeicherte Sitzung.
- Codex läuft mit abgeschaltetem Shell-Werkzeug (`features.shell_tool=false`),
  in der read-only-Sandbox und ohne gespeicherte Sitzung.
- `APP_TOKEN` und API-Schlüssel sind doppelt geschützt: Sie stehen nicht in der
  Umgebung der Programme (dort nur `PATH`, `HOME`, Sprache und
  `DISABLE_AUTOUPDATER`), und der Server-Prozess macht sich beim Start unter
  Linux „nicht dumpable“, sodass `/proc/<server>/environ` für Prozesse desselben
  Benutzers nicht lesbar ist.
- Was trotzdem lesbar bleibt, falls ein Programm doch Befehle ausführen oder
  Dateien lesen kann (Restrisiko, v. a. Codex, falls die Abschaltung des
  Shell-Werkzeugs in einer künftigen Version nicht greift): die eigenen
  Login-Dateien unter `/home/app` (z. B. `~/.claude/.credentials.json`,
  `~/.codex/auth.json`), der eigene Temp-Ordner und alle für jeden lesbaren
  Dateien des Images (z. B. der Server-Code unter `/app`, ohne `.env`). Die
  Prompts enthalten nur eigene Eingaben aus der App, keine fremden Texte.
- Jeder Aufruf hat eine Zeitgrenze (`CLI_TIMEOUT_S`, Standard 600 s; Ideen und
  Verfeinern haben eigene, kürzere Grenzen), höchstens `CLI_MAX_PARALLEL`
  (Standard 2) laufen gleichzeitig. Fehler stehen mit Exit-Code im Server-Log.

## Lageplan lesen

`POST /v1/site/read` liest aus einem Planbild (JPEG/PNG, höchstens 6 MB) einen Vorschlag für
Grundstücksmaße und Straßenseite. Das Bild geht an die KI aus `TASK_SITEPLAN_PROVIDER` (sonst an die
erste, die Bilder lesen kann). Über das Claude-Abo kommt das Bild als Nachricht über die Eingabe; die
Werkzeuge bleiben aus. Bild und KI-Antwort werden weder gespeichert noch geloggt.
