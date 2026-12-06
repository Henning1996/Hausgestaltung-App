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

### Was die Programme dürfen

- Sie bekommen den Auftrag nur über die Standardeingabe und laufen in einem
  leeren Temp-Ordner, nicht im Code-Ordner.
- Claude Code läuft ohne Werkzeuge (kein Datei- oder Shell-Zugriff), ohne
  MCP-Server und ohne gespeicherte Sitzung. Codex läuft in der read-only-Sandbox
  und ohne gespeicherte Sitzung.
- Sie sehen nur `PATH`, `HOME` und Spracheinstellungen, nie `APP_TOKEN` oder
  API-Schlüssel. Ihre eigenen Login-Daten unter `/home/app` können sie lesen.
- Jeder Aufruf hat eine Zeitgrenze (`CLI_TIMEOUT_S`, Standard 90 s), höchstens
  `CLI_MAX_PARALLEL` (Standard 2) laufen gleichzeitig.
