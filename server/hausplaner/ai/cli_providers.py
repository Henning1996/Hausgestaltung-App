"""KI über die Abos: Claude Code (`claude`) und Codex (`codex`) als Kommandozeilenprogramme.

Statt eines API-Schlüssels nutzt der Server den Login, der einmalig im Container gemacht wird
(siehe server/README.md). Sicherheit:
- Start ohne Shell (`create_subprocess_exec`) mit festem argv; der Prompt geht nur über stdin.
- Arbeitsordner ist ein frischer, leerer Temp-Ordner; Claude läuft ohne Werkzeuge im
  Safe-Mode, Codex ohne Shell-Werkzeug in der read-only-Sandbox.
- Der Kindprozess bekommt nur eine minimale Umgebung (PATH, HOME, Benutzername, Sprache); APP_TOKEN und
  API-Schlüssel werden nie weitergereicht (zusätzlich ist der Server-Prozess unter Linux
  nicht „dumpable“, siehe hausplaner/hardening.py).
- Harte Zeitgrenze, Abbruch tötet die ganze Prozessgruppe, Ausgabe auf 1 MB begrenzt,
  höchstens `max_parallel` Prozesse gleichzeitig.
- Fehlermeldungen und Logs enthalten nie Prompt oder Programmausgabe.
"""

import asyncio
import base64
import json
import logging
import math
import os
import signal
import tempfile
from dataclasses import dataclass
from pathlib import Path

from hausplaner.ai.providers import Completion, Image, ProviderError

log = logging.getLogger("hausplaner")

MAX_STDOUT_BYTES = 1_000_000
MAX_STDERR_BYTES = 64_000
_READ_CHUNK = 65_536

# Nur diese Variablen der Server-Umgebung erreichen das Programm.
_BASE_ENV_KEYS = ("PATH", "HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TZ")

LIMIT_MESSAGE = "Das Abo-Limit ist erreicht. Bitte später nochmal versuchen."
TIMEOUT_MESSAGE = "Die KI hat nicht rechtzeitig geantwortet. Bitte nochmal versuchen."

_LIMIT_MARKERS = ("usage limit", "rate limit", "limit reached", "hit your limit", "quota", "too many requests")
_AUTH_MARKERS = (
    "not logged in",
    "failed to authenticate",
    "auth login",
    "/login",
    "codex login",
    "please log in",
    "please login",
    "log in again",
    "invalid api key",
    "authentication",
    "unauthorized",
    "401",
    "token expired",
    "token has expired",
    "oauth",
    "credentials",
)


@dataclass(frozen=True)
class CliResult:
    returncode: int
    stdout: str
    stderr: str


def estimate_tokens(text: str) -> int:
    # Schätzung, wenn das Programm keine Zahlen liefert: grob 4 Zeichen je Token.
    return math.ceil(len(text) / 4)


def _child_env(extra_keys: tuple[str, ...], fixed: dict[str, str]) -> dict[str, str]:
    env = {key: os.environ[key] for key in (*_BASE_ENV_KEYS, *extra_keys) if os.environ.get(key)}
    env.update(fixed)
    env.setdefault("HOME", str(Path.home()))
    env["NO_COLOR"] = "1"
    env["TERM"] = "dumb"
    return env


async def _read_capped(stream: asyncio.StreamReader, cap: int, on_overflow=None) -> tuple[bytes, bool]:
    """Liest bis EOF, behält höchstens `cap` Bytes. Liest immer weiter, damit das Programm nicht
    an einer vollen Pipe hängt und das Prozessende erkannt wird."""
    buffer = bytearray()
    overflow = False
    while chunk := await stream.read(_READ_CHUNK):
        if overflow:
            continue
        if len(buffer) + len(chunk) > cap:
            overflow = True
            buffer += chunk[: cap - len(buffer)]
            if on_overflow:
                on_overflow()
            continue
        buffer += chunk
    return bytes(buffer), overflow


async def _write_stdin(stream: asyncio.StreamWriter, data: bytes) -> None:
    try:
        stream.write(data)
        await stream.drain()
    except (BrokenPipeError, ConnectionResetError):
        pass  # Programm hat sich früh beendet; der Exit-Code erzählt den Rest.
    finally:
        stream.close()


def _kill(process: asyncio.subprocess.Process) -> None:
    """Tötet die ganze Prozessgruppe (start_new_session), auch nach dem Ende des Hauptprozesses:
    so bleiben keine Nachzügler zurück, die die Pipes offen halten."""
    try:
        os.killpg(process.pid, signal.SIGKILL)
    except (ProcessLookupError, PermissionError):
        if process.returncode is None:
            try:
                process.kill()
            except ProcessLookupError:
                pass


async def _reap(process: asyncio.subprocess.Process) -> None:
    """Nach dem Töten Pipes leeren und auf das Ende warten, damit nichts liegen bleibt."""
    _kill(process)

    async def drain(stream: asyncio.StreamReader | None) -> None:
        while stream and await stream.read(_READ_CHUNK):
            pass

    try:
        async with asyncio.timeout(5):
            await asyncio.gather(drain(process.stdout), drain(process.stderr), process.wait())
    except TimeoutError:
        pass


class _CliProvider:
    id: str
    label: str
    program_name: str  # für Meldungen: „Claude Code ist … nicht installiert.“
    login_name: str  # „Claude“ / „Codex“
    login_command: str
    executable_name: str
    env_keys: tuple[str, ...] = ()
    fixed_env: dict[str, str] = {}
    supports_images = True

    def __init__(
        self,
        model: str = "",
        timeout_s: float = 600,
        max_parallel: int = 2,
        semaphore: asyncio.Semaphore | None = None,
        executable: str | None = None,
    ):
        self.configured_model = model
        self.model = model or self.id
        self.timeout_s = timeout_s
        self.semaphore = semaphore or asyncio.Semaphore(max(1, max_parallel))
        self.executable = executable or self.executable_name

    async def _run(self, args: list[str], stdin_text: str, workdir: Path) -> CliResult:
        async with self.semaphore:
            try:
                process = await asyncio.create_subprocess_exec(
                    self.executable,
                    *args,
                    stdin=asyncio.subprocess.PIPE,
                    stdout=asyncio.subprocess.PIPE,
                    stderr=asyncio.subprocess.PIPE,
                    cwd=workdir,
                    env=_child_env(self.env_keys, self.fixed_env),
                    start_new_session=True,
                )
            except (FileNotFoundError, PermissionError) as error:
                raise ProviderError(f"{self.program_name} ist auf dem Server nicht installiert.", 503) from error

            async def communicate() -> tuple[bytes, bytes]:
                io = asyncio.gather(
                    _write_stdin(process.stdin, stdin_text.encode()),
                    # Zu viel Ausgabe: sofort beenden, Rest nur noch wegwerfen.
                    _read_capped(process.stdout, MAX_STDOUT_BYTES, on_overflow=lambda: _kill(process)),
                    _read_capped(process.stderr, MAX_STDERR_BYTES),
                )
                try:
                    # Ist der Hauptprozess fertig, die Pipes aber noch offen (Nachzügler in der
                    # Gruppe), die Gruppe beenden; Gepuffertes bleibt lesbar.
                    while not io.done():
                        if process.returncode is not None:
                            _kill(process)
                            break
                        await asyncio.wait({io}, timeout=0.05)
                    _, (out, too_large), (err, _) = await io
                finally:
                    io.cancel()
                await process.wait()
                _kill(process)  # Nachzügler nach normalem Ende
                if too_large:
                    raise ProviderError(f"Die Antwort von {self.label} war zu groß.", 502)
                return out, err

            try:
                stdout, stderr = await asyncio.wait_for(communicate(), timeout=self.timeout_s)
            except TimeoutError as error:
                await _reap(process)
                raise ProviderError(TIMEOUT_MESSAGE, 504) from error
            except BaseException:
                # Abbruch (z. B. Gesamtzeit des Endpunkts): Prozess töten und aufräumen. Das
                # Aufräumen dauert nach dem Töten nur Millisekunden (höchstens 5 s) und wird
                # gegen weitere Abbruch-Signale abgeschirmt; danach geht der Abbruch weiter.
                reap = asyncio.ensure_future(_reap(process))
                while not reap.done():
                    try:
                        await asyncio.shield(reap)
                    except asyncio.CancelledError:
                        pass
                raise
            return CliResult(
                process.returncode or 0,
                stdout.decode(errors="replace"),
                stderr.decode(errors="replace"),
            )

    def _log_failure(self, result: CliResult, sent: str, kind: str) -> None:
        """Diagnosezeile fürs Server-Log: Exit-Code und Anfang von stderr, ohne Zeilen,
        die im gesendeten Text vorkommen (kein Prompt im Log)."""
        lines = [line for line in result.stderr.splitlines() if line.strip() and line.strip() not in sent]
        log.warning(
            "%s fehlgeschlagen (%s): Exit %s, stderr %r",
            self.id, kind, result.returncode, " | ".join(lines)[:200],
        )

    def _failure(self, text: str, result: CliResult, sent: str) -> ProviderError:
        """Fehler aus Programmausgabe einordnen, ohne die Ausgabe selbst weiterzugeben."""
        self._log_failure(result, sent, "Fehler")
        lowered = text.lower()
        if any(marker in lowered for marker in _LIMIT_MARKERS):
            return ProviderError(LIMIT_MESSAGE, 503)
        if any(marker in lowered for marker in _AUTH_MARKERS):
            return ProviderError(
                f"Der {self.login_name}-Login auf dem Server ist abgelaufen oder fehlt. Per SSH einloggen: "
                f"docker compose exec -it hausplaner-server {self.login_command}",
                503,
            )
        return ProviderError(f"{self.label} hat einen Fehler gemeldet. Bitte nochmal versuchen.", 502)

    def _unreadable(self, result: CliResult, sent: str) -> ProviderError:
        self._log_failure(result, sent, "leere oder unlesbare Antwort")
        return ProviderError(f"Die Antwort von {self.label} war leer oder unlesbar.", 502)


class ClaudeCliProvider(_CliProvider):
    id = "claude-cli"
    label = "Claude (Abo)"
    program_name = "Claude Code"
    login_name = "Claude"
    login_command = "claude"
    executable_name = "claude"
    env_keys = ("CLAUDE_CONFIG_DIR",)
    fixed_env = {"DISABLE_AUTOUPDATER": "1"}  # kein Selbst-Update im Container

    def _args(self, system: str, with_image: bool = False) -> list[str]:
        # Kein --bare: das ignoriert den Abo-Login (nur ANTHROPIC_API_KEY).
        args = ["-p"]
        if with_image:
            # Das Bild kommt als Nachricht über stdin, nicht als Datei: die Werkzeuge bleiben aus.
            # stream-json als Ausgabe verlangt --verbose.
            args += ["--input-format", "stream-json", "--output-format", "stream-json", "--verbose"]
        else:
            args += ["--output-format", "json"]
        args += [
            "--system-prompt", system,
            "--tools", "",  # keine Werkzeuge: kein Datei- oder Shell-Zugriff
            "--strict-mcp-config",  # keine MCP-Server
            "--disable-slash-commands",
            "--no-session-persistence",
            "--safe-mode",  # keine Hooks, CLAUDE.md, Plugins o. Ä. aus /home/app; Login bleibt
        ]
        if self.configured_model:
            args += ["--model", self.configured_model]
        return args

    async def complete(
        self, system: str, prompt: str, cache_prefix: str | None = None, image: Image | None = None
    ) -> Completion:
        text_in = f"{cache_prefix}\n\n{prompt}" if cache_prefix else prompt
        stdin_text = text_in
        if image:
            source = {"type": "base64", "media_type": image[0], "data": base64.b64encode(image[1]).decode()}
            content = [{"type": "image", "source": source}, {"type": "text", "text": text_in}]
            stdin_text = json.dumps({"type": "user", "message": {"role": "user", "content": content}}) + "\n"
        with tempfile.TemporaryDirectory(prefix="hausplaner-claude-") as workdir:
            result = await self._run(self._args(system, with_image=image is not None), stdin_text, Path(workdir))
        if image:
            # Ereignisse als JSON-Zeilen; das Ergebnis steht in der letzten `result`-Zeile.
            data = next((e for e in reversed(_json_lines(result.stdout)) if e.get("type") == "result"), None)
        else:
            try:
                data = json.loads(result.stdout)
            except ValueError:
                data = None
        if not isinstance(data, dict):
            if result.returncode != 0:
                raise self._failure(result.stderr + "\n" + result.stdout, result, text_in)
            raise self._unreadable(result, text_in)
        answer = data.get("result")
        if data.get("is_error") or result.returncode != 0:
            raise self._failure(f"{result.stderr}\n{answer if isinstance(answer, str) else ''}", result, text_in)
        if not isinstance(answer, str) or not answer.strip():
            raise self._unreadable(result, text_in)
        usage = data.get("usage") if isinstance(data.get("usage"), dict) else {}
        input_tokens = sum(
            int(usage.get(key) or 0)
            for key in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens")
        )
        output_tokens = int(usage.get("output_tokens") or 0)
        return Completion(
            text=answer,
            model=self.model,
            input_tokens=input_tokens or estimate_tokens(system + text_in),
            output_tokens=output_tokens or estimate_tokens(answer),
        )


class CodexCliProvider(_CliProvider):
    id = "codex-cli"
    label = "ChatGPT (Abo)"
    program_name = "Codex"
    login_name = "Codex"
    login_command = "codex login --device-auth"
    executable_name = "codex"
    env_keys = ("CODEX_HOME",)

    def _args(self, output_file: Path, image_file: Path | None = None) -> list[str]:
        args = [
            # Shell-Werkzeug aus (offizielle Feature-Flag `shell_tool`, „Enable command execution
            # tools“): die KI soll nur Text liefern und keine Befehle ausführen.
            "-c", "features.shell_tool=false",
            "exec",
        ]
        if image_file:
            # Direkt vor einem weiteren Schalter, damit die Bildliste dort endet.
            args += ["--image", str(image_file)]
        args += [
            "--sandbox", "read-only",
            "--ephemeral",  # keine Sitzung speichern
            "--skip-git-repo-check",
            "--json",  # Ereignisse als JSON-Zeilen, darin die Token-Zahlen
            "--output-last-message", str(output_file),
        ]
        if self.configured_model:
            args += ["--model", self.configured_model]
        return args + ["-"]  # Prompt von stdin

    async def complete(
        self, system: str, prompt: str, cache_prefix: str | None = None, image: Image | None = None
    ) -> Completion:
        # Codex hat keinen eigenen Schalter für den Systemtext: er steht vor dem Prompt.
        parts = [system, cache_prefix, prompt]
        text_in = "\n\n".join(part for part in parts if part)
        with tempfile.TemporaryDirectory(prefix="hausplaner-codex-") as root:
            workdir = Path(root) / "work"
            workdir.mkdir()
            output_file = Path(root) / "last-message.txt"
            image_file = None
            if image:
                # Einzige Datei im Wegwerf-Ordner; Codex hängt sie an die Anfrage an.
                image_file = workdir / ("bild.png" if image[0] == "image/png" else "bild.jpg")
                image_file.write_bytes(image[1])
            result = await self._run(self._args(output_file, image_file), text_in, workdir)
            try:
                answer = output_file.read_text(errors="replace")
            except OSError:
                answer = ""
        events = _json_lines(result.stdout)
        error_text = " ".join(
            str(event.get("message") or event.get("error") or "")
            for event in events
            if event.get("type") in ("error", "turn.failed")
        )
        # Erfolg = Exit 0 und eine Antwort. `error`-Ereignisse können auch harmlose
        # Zwischenmeldungen sein (z. B. Wiederverbinden); sie ordnen nur echte Fehler ein.
        if result.returncode != 0 or (error_text and not answer.strip()):
            raise self._failure(f"{result.stderr}\n{error_text}", result, text_in)
        if not answer.strip():
            raise self._unreadable(result, text_in)
        input_tokens = output_tokens = 0
        for event in events:
            usage = event.get("usage") if event.get("type") == "turn.completed" else None
            if isinstance(usage, dict):
                input_tokens += int(usage.get("input_tokens") or 0)
                output_tokens += int(usage.get("output_tokens") or 0)
        return Completion(
            text=answer.strip(),
            model=self.model,
            input_tokens=input_tokens or estimate_tokens(text_in),
            output_tokens=output_tokens or estimate_tokens(answer.strip()),
        )


def _json_lines(text: str) -> list[dict]:
    events = []
    for line in text.splitlines():
        try:
            event = json.loads(line)
        except ValueError:
            continue
        if isinstance(event, dict):
            events.append(event)
    return events
