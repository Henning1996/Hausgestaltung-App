"""CLI-Anbieter (Claude-Code- und Codex-Abo) gegen kleine Fake-Programme auf PATH.

Es wird nie ein echtes `claude` oder `codex` aufgerufen.
"""

import json
import os
import stat
import sys
import time
from pathlib import Path

import anyio
import pytest

from hausplaner.ai.cli_providers import ClaudeCliProvider, CodexCliProvider
from hausplaner.ai.providers import ProviderError, create_providers
from hausplaner.settings import Settings

REPO = Path(__file__).resolve().parents[2]
TRICKY = 'Sag "Hallo" & \'tschüss\'\n$(rm -rf /) `id` ; | > x\nZeile 3'


def make_fake(bin_dir: Path, name: str, body: str) -> None:
    """Schreibt ein Python-Fake-Programm `name`; `record` = Pfad für Aufzeichnungen."""
    path = bin_dir / name
    path.write_text(
        f"#!{sys.executable}\n"
        "import json, os, sys, time\n"
        f"record = {str(bin_dir / (name + '.record'))!r}\n"
        "def save():\n"
        "    data = {'argv': sys.argv, 'stdin': sys.stdin.read(), 'cwd': os.getcwd(), 'env': dict(os.environ)}\n"
        "    with open(record, 'w') as f:\n"
        "        json.dump(data, f)\n"
        "    return data\n" + body
    )
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)


def read_record(bin_dir: Path, name: str) -> dict:
    return json.loads((bin_dir / (name + ".record")).read_text())


@pytest.fixture
def fake_bin(tmp_path, monkeypatch):
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    monkeypatch.setenv("PATH", f"{bin_dir}{os.pathsep}{os.environ.get('PATH', '')}")
    # Geheimnisse in der Server-Umgebung dürfen nie beim Kindprozess ankommen.
    monkeypatch.setenv("APP_TOKEN", "geheim-app-token")
    monkeypatch.setenv("ANTHROPIC_API_KEY", "sk-ant-geheim")
    monkeypatch.setenv("OPENAI_API_KEY", "sk-openai-geheim")
    monkeypatch.setenv("CODEX_API_KEY", "sk-codex-geheim")
    monkeypatch.chdir(REPO)
    return bin_dir


CLAUDE_OK = """
data = save()
print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": "Antwort von Claude",
                  "usage": {"input_tokens": 12, "cache_creation_input_tokens": 100, "cache_read_input_tokens": 3,
                            "output_tokens": 9}}))
"""

CODEX_OK = """
data = save()
argv = sys.argv
out = argv[argv.index("--output-last-message") + 1]
with open(out, "w") as f:
    f.write("Antwort von Codex")
print(json.dumps({"type": "thread.started", "thread_id": "t"}))
print(json.dumps({"type": "turn.completed", "usage": {"input_tokens": 40, "cached_input_tokens": 10,
                                                     "output_tokens": 6}}))
"""


def claude(**kw) -> ClaudeCliProvider:
    return ClaudeCliProvider(**kw)


def codex(**kw) -> CodexCliProvider:
    return CodexCliProvider(**kw)


# --- normaler Ablauf ---------------------------------------------------------


def test_claude_normal_answer_reads_json_text_and_usage(fake_bin):
    make_fake(fake_bin, "claude", CLAUDE_OK)
    result = anyio.run(lambda: claude().complete("Systemtext", TRICKY, "Projektdaten"))
    assert result.text == "Antwort von Claude"
    assert (result.input_tokens, result.output_tokens) == (115, 9)
    assert result.model == "claude-cli"

    rec = read_record(fake_bin, "claude")
    # Prompt kommt unverändert über stdin an, Cache-Präfix davor.
    assert rec["stdin"] == "Projektdaten\n\n" + TRICKY
    assert TRICKY not in rec["argv"]
    argv = rec["argv"][1:]
    assert argv[0] == "-p"
    assert argv[argv.index("--system-prompt") + 1] == "Systemtext"
    assert argv[argv.index("--output-format") + 1] == "json"
    assert argv[argv.index("--tools") + 1] == ""
    assert "--no-session-persistence" in argv
    assert "--bare" not in argv
    assert "--safe-mode" in argv  # keine Hooks, CLAUDE.md, Plugins aus /home/app
    assert "--model" not in argv


def test_claude_model_setting_is_passed_and_reported(fake_bin):
    make_fake(fake_bin, "claude", CLAUDE_OK)
    provider = claude(model="opus")
    result = anyio.run(lambda: provider.complete("s", "p"))
    argv = read_record(fake_bin, "claude")["argv"]
    assert argv[argv.index("--model") + 1] == "opus"
    assert result.model == "opus" == provider.model


def test_child_runs_in_empty_temp_dir_with_minimal_env(fake_bin):
    make_fake(fake_bin, "claude", CLAUDE_OK)
    anyio.run(lambda: claude().complete("s", "p"))
    rec = read_record(fake_bin, "claude")
    cwd = Path(rec["cwd"]).resolve()
    assert cwd != REPO and REPO not in cwd.parents
    assert not cwd.exists()  # Temp-Verzeichnis wird wieder aufgeräumt
    env = rec["env"]
    for secret in ("APP_TOKEN", "ANTHROPIC_API_KEY", "OPENAI_API_KEY", "CODEX_API_KEY"):
        assert secret not in env
    assert not any("geheim" in value for value in env.values())
    assert "PATH" in env and "HOME" in env
    assert env["DISABLE_AUTOUPDATER"] == "1"


def test_child_env_keeps_user_name_for_macos_keychain(fake_bin, monkeypatch):
    # Auf dem Mac liegt der Abo-Login im Schlüsselbund; ohne USER meldet Claude „Not logged in“.
    monkeypatch.setenv("USER", "henning")
    monkeypatch.setenv("LOGNAME", "henning")
    make_fake(fake_bin, "claude", CLAUDE_OK)
    anyio.run(lambda: claude().complete("s", "p"))
    env = read_record(fake_bin, "claude")["env"]
    assert env["USER"] == "henning" and env["LOGNAME"] == "henning"


def test_codex_normal_answer_reads_last_message_file_and_usage(fake_bin):
    make_fake(fake_bin, "codex", CODEX_OK)
    result = anyio.run(lambda: codex(model="gpt-5-codex").complete("Systemtext", TRICKY, "Projektdaten"))
    assert result.text == "Antwort von Codex"
    assert (result.input_tokens, result.output_tokens) == (40, 6)
    assert result.model == "gpt-5-codex"

    rec = read_record(fake_bin, "codex")
    assert rec["stdin"] == "Systemtext\n\nProjektdaten\n\n" + TRICKY
    argv = rec["argv"][1:]
    # Codex' Shell-Werkzeug aus (offiziell: [features] shell_tool), globale Option vor `exec`.
    assert argv[:3] == ["-c", "features.shell_tool=false", "exec"]
    assert argv[argv.index("--sandbox") + 1] == "read-only"
    assert "--ephemeral" in argv and "--skip-git-repo-check" in argv and "--json" in argv
    assert argv[argv.index("--model") + 1] == "gpt-5-codex"
    assert argv[-1] == "-"
    out = Path(argv[argv.index("--output-last-message") + 1])
    assert Path(rec["cwd"]) not in out.parents  # Antwortdatei liegt nicht im Arbeitsordner
    for secret in ("APP_TOKEN", "OPENAI_API_KEY", "CODEX_API_KEY"):
        assert secret not in rec["env"]


def test_tokens_are_estimated_when_cli_reports_none(fake_bin):
    make_fake(fake_bin, "claude", 'save()\nprint(json.dumps({"is_error": False, "result": "x" * 9}))\n')
    result = anyio.run(lambda: claude().complete("", "a" * 10, None))
    assert (result.input_tokens, result.output_tokens) == (3, 3)  # ceil(10/4), ceil(9/4)

    make_fake(
        fake_bin,
        "codex",
        "data = save()\nout = sys.argv[sys.argv.index('--output-last-message') + 1]\n"
        "open(out, 'w').write('y' * 5)\n",
    )
    result = anyio.run(lambda: codex().complete("ss", "pp", None))
    assert (result.input_tokens, result.output_tokens) == (2, 2)  # ceil(len("ss\n\npp")/4), ceil(5/4)
    assert result.model == "codex-cli"


# --- Fehler -------------------------------------------------------------------


def run_error(provider, prompt="geheimer Prompt-Inhalt") -> ProviderError:
    with pytest.raises(ProviderError) as info:
        anyio.run(lambda: provider.complete("system", prompt))
    assert "geheimer Prompt-Inhalt" not in info.value.message
    return info.value


def test_missing_program_gives_503(fake_bin):
    error = run_error(ClaudeCliProvider(executable=str(fake_bin / "gibt-es-nicht")))
    assert error.status == 503
    assert error.message == "Claude Code ist auf dem Server nicht installiert."
    error = run_error(CodexCliProvider(executable=str(fake_bin / "gibt-es-nicht")))
    assert error.message == "Codex ist auf dem Server nicht installiert."


def test_not_logged_in_gives_login_hint(fake_bin):
    make_fake(fake_bin, "claude", "save()\nsys.stderr.write('Not logged in · Please run /login\\n')\nsys.exit(1)\n")
    error = run_error(claude())
    assert error.status == 503
    assert error.message == (
        "Der Claude-Login auf dem Server ist abgelaufen oder fehlt. Per SSH einloggen: "
        "docker compose exec -it hausplaner-server claude"
    )
    make_fake(fake_bin, "codex", "save()\nsys.stderr.write('Error: not logged in, run codex login\\n')\nsys.exit(1)\n")
    error = run_error(codex())
    assert error.status == 503
    assert error.message == (
        "Der Codex-Login auf dem Server ist abgelaufen oder fehlt. Per SSH einloggen: "
        "docker compose exec -it hausplaner-server codex login --device-auth"
    )


def test_claude_auth_error_inside_json(fake_bin):
    make_fake(
        fake_bin,
        "claude",
        'save()\nprint(json.dumps({"is_error": True, "result": "Invalid API key · Please run /login"}))\n'
        "sys.exit(1)\n",
    )
    assert "Claude-Login" in run_error(claude()).message


def test_usage_limit_gives_503(fake_bin):
    make_fake(
        fake_bin,
        "claude",
        'save()\nprint(json.dumps({"is_error": True, "result": "Claude AI usage limit reached|1760000000"}))\n',
    )
    error = run_error(claude())
    assert (error.status, error.message) == (503, "Das Abo-Limit ist erreicht. Bitte später nochmal versuchen.")
    make_fake(
        fake_bin,
        "codex",
        "save()\nprint(json.dumps({'type': 'error', 'message': \"You've hit your usage limit.\"}))\nsys.exit(1)\n",
    )
    error = run_error(codex())
    assert (error.status, error.message) == (503, "Das Abo-Limit ist erreicht. Bitte später nochmal versuchen.")


def test_timeout_kills_process_and_gives_504(fake_bin):
    pid_file = fake_bin / "pid"
    make_fake(
        fake_bin,
        "claude",
        f"open({str(pid_file)!r}, 'w').write(str(os.getpid()))\nsys.stdin.read()\ntime.sleep(30)\n",
    )
    started = time.monotonic()
    error = run_error(claude(timeout_s=0.5))
    assert time.monotonic() - started < 10
    assert (error.status, error.message) == (504, "Die KI hat nicht rechtzeitig geantwortet. Bitte nochmal versuchen.")
    pid = int(pid_file.read_text())
    with pytest.raises(ProcessLookupError):
        os.kill(pid, 0)


def test_cancel_kills_process(fake_bin):
    pid_file = fake_bin / "pid"
    make_fake(
        fake_bin,
        "claude",
        f"open({str(pid_file)!r}, 'w').write(str(os.getpid()))\nsys.stdin.read()\ntime.sleep(30)\n",
    )

    async def main():
        with anyio.move_on_after(1):
            await claude().complete("s", "p")

    anyio.run(main)
    pid = int(pid_file.read_text())
    with pytest.raises(ProcessLookupError):
        os.kill(pid, 0)


def test_huge_output_is_capped(fake_bin):
    make_fake(fake_bin, "claude", "sys.stdin.read()\nsys.stdout.write('x' * 3_000_000)\n")
    error = run_error(claude())
    assert error.status == 502
    assert "zu groß" in error.message


@pytest.mark.parametrize("body", ["save()\n", "save()\nprint('kein json {')\n", 'save()\nprint(json.dumps({"is_error": False, "result": "  "}))\n'])
def test_empty_or_garbled_claude_output_gives_502(fake_bin, body):
    make_fake(fake_bin, "claude", body)
    assert run_error(claude()).status == 502


def test_empty_codex_answer_gives_502(fake_bin):
    make_fake(fake_bin, "codex", "save()\n")
    assert run_error(codex()).status == 502


def test_semaphore_limits_parallel_processes(fake_bin):
    log = fake_bin / "log"
    make_fake(
        fake_bin,
        "claude",
        f"sys.stdin.read()\nopen({str(log)!r}, 'a').write('start\\n')\ntime.sleep(0.4)\n"
        f"open({str(log)!r}, 'a').write('end\\n')\n"
        'print(json.dumps({"is_error": False, "result": "ok"}))\n',
    )

    async def main():
        provider = claude(max_parallel=2)
        async with anyio.create_task_group() as tg:
            for _ in range(5):
                tg.start_soon(provider.complete, "s", "p")

    anyio.run(main)
    running = peak = 0
    for line in log.read_text().split():
        running += 1 if line == "start" else -1
        peak = max(peak, running)
    assert peak == 2


# --- Registrierung ----------------------------------------------------------------


def test_registration_needs_flag_and_program(fake_bin, monkeypatch):
    monkeypatch.setenv("PATH", str(fake_bin))  # ein echtes claude auf dem Rechner zählt nicht
    assert "claude-cli" not in create_providers(Settings.from_env({"ENABLE_CLI_PROVIDERS": "1"}))
    make_fake(fake_bin, "claude", CLAUDE_OK)
    make_fake(fake_bin, "codex", CODEX_OK)
    assert create_providers(Settings.from_env({})) == {}
    assert create_providers(Settings.from_env({"ENABLE_CLI_PROVIDERS": "0"})) == {}
    providers = create_providers(
        Settings.from_env({"ENABLE_CLI_PROVIDERS": "true", "CLAUDE_CLI_MODEL": "sonnet", "CLI_TIMEOUT_S": "12",
                           "CLI_MAX_PARALLEL": "3"})
    )
    assert set(providers) == {"claude-cli", "codex-cli"}
    assert (providers["claude-cli"].label, providers["claude-cli"].model) == ("Claude (Abo)", "sonnet")
    assert (providers["codex-cli"].label, providers["codex-cli"].model) == ("ChatGPT (Abo)", "codex-cli")
    assert providers["claude-cli"].timeout_s == 12


def test_registration_only_for_installed_program(fake_bin, monkeypatch):
    monkeypatch.setenv("PATH", str(fake_bin))
    make_fake(fake_bin, "codex", CODEX_OK)
    providers = create_providers(Settings.from_env({"ENABLE_CLI_PROVIDERS": "1"}))
    assert set(providers) == {"codex-cli"}


def test_settings_defaults():
    settings = Settings.from_env({})
    assert settings.enable_cli_providers is False
    assert (settings.cli_timeout_s, settings.cli_max_parallel) == (600, 2)
    assert ClaudeCliProvider().timeout_s == 600
    assert (settings.claude_cli_model, settings.codex_cli_model) == ("", "")


# --- Nachbesserungen aus der Gesamtprüfung ---------------------------------------


def test_codex_nonfatal_error_event_with_answer_is_success(fake_bin):
    make_fake(
        fake_bin,
        "codex",
        "data = save()\nout = sys.argv[sys.argv.index('--output-last-message') + 1]\n"
        "print(json.dumps({'type': 'error', 'message': 'Reconnecting... 1/5 (rate limit, 401)'}))\n"
        "open(out, 'w').write('Antwort trotz Zwischenfehler')\n"
        "print(json.dumps({'type': 'turn.completed', 'usage': {'input_tokens': 3, 'output_tokens': 4}}))\n",
    )
    result = anyio.run(lambda: codex().complete("s", "p"))
    assert result.text == "Antwort trotz Zwischenfehler"
    assert (result.input_tokens, result.output_tokens) == (3, 4)


def test_codex_error_event_classifies_failure_without_answer(fake_bin):
    make_fake(fake_bin, "codex", "save()\nprint(json.dumps({'type': 'turn.failed', 'error': {'message': 'usage limit'}}))\n")
    error = run_error(codex())
    assert (error.status, error.message) == (503, "Das Abo-Limit ist erreicht. Bitte später nochmal versuchen.")


def test_leftover_child_is_killed_after_normal_exit(fake_bin):
    pid_file = fake_bin / "straggler"
    make_fake(
        fake_bin,
        "claude",
        "import subprocess\nsys.stdin.read()\n"
        # Enkelprozess erbt stdout und hält die Pipe offen.
        "p = subprocess.Popen([sys.executable, '-c', 'import time; time.sleep(30)'])\n"
        f"open({str(pid_file)!r}, 'w').write(str(p.pid))\n"
        'print(json.dumps({"is_error": False, "result": "fertig"}), flush=True)\n'
        "os._exit(0)\n",
    )
    started = time.monotonic()
    result = anyio.run(lambda: claude(timeout_s=20).complete("s", "p"))
    assert result.text == "fertig"
    assert time.monotonic() - started < 5
    pid = int(pid_file.read_text())
    for _ in range(50):
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            break
        time.sleep(0.05)
    else:
        pytest.fail("Enkelprozess läuft noch")


def test_failure_is_logged_without_prompt(fake_bin, caplog):
    make_fake(
        fake_bin,
        "claude",
        "data = save()\nsys.stderr.write('Fehler: Sandbox kaputt\\n' + data['stdin'] + '\\n')\nsys.exit(7)\n",
    )
    with caplog.at_level("WARNING", logger="hausplaner"):
        run_error(claude())
    text = caplog.text
    assert "claude-cli" in text and "7" in text and "Sandbox kaputt" in text
    assert "geheimer Prompt-Inhalt" not in text


# --- Bilder ------------------------------------------------------------------

IMAGE = ("image/jpeg", b"\xff\xd8bild")
IMAGE_B64 = "/9hiaWxk"

CLAUDE_STREAM_OK = """
data = save()
print(json.dumps({"type": "system", "subtype": "init"}))
print(json.dumps({"type": "assistant", "message": {"content": [{"type": "text", "text": "Zwischentext"}]}}))
print(json.dumps({"type": "result", "subtype": "success", "is_error": False, "result": "Bildantwort",
                  "usage": {"input_tokens": 20, "output_tokens": 4}}))
"""


def test_claude_cli_image_uses_stream_json(fake_bin):
    make_fake(fake_bin, "claude", CLAUDE_STREAM_OK)
    result = anyio.run(lambda: claude().complete("Systemtext", TRICKY, image=IMAGE))
    assert result.text == "Bildantwort"
    assert (result.input_tokens, result.output_tokens) == (20, 4)
    rec = read_record(fake_bin, "claude")
    argv = rec["argv"][1:]
    assert argv[argv.index("--input-format") + 1] == "stream-json"
    assert argv[argv.index("--output-format") + 1] == "stream-json"
    assert "--verbose" in argv
    assert argv[argv.index("--tools") + 1] == ""  # weiterhin kein Datei- oder Shell-Zugriff
    assert "--safe-mode" in argv
    lines = rec["stdin"].splitlines()
    assert len(lines) == 1
    assert json.loads(lines[0]) == {
        "type": "user",
        "message": {
            "role": "user",
            "content": [
                {"type": "image", "source": {"type": "base64", "media_type": "image/jpeg", "data": IMAGE_B64}},
                {"type": "text", "text": TRICKY},
            ],
        },
    }
    assert IMAGE_B64 not in " ".join(argv)


def test_claude_cli_image_login_expired(fake_bin):
    make_fake(
        fake_bin,
        "claude",
        'save()\nprint(json.dumps({"type": "result", "is_error": True, "result": "Failed to authenticate: this login '
        'reached its time limit and cannot be renewed. Run `claude auth login` to sign in again"}))\n',
    )
    error = None
    try:
        anyio.run(lambda: claude().complete("s", "p", image=IMAGE))
    except ProviderError as caught:
        error = caught
    assert error is not None and "Claude-Login" in error.message and error.status == 503


def test_claude_cli_image_without_result_line_gives_502(fake_bin):
    make_fake(fake_bin, "claude", 'save()\nprint(json.dumps({"type": "system"}))\n')
    with pytest.raises(ProviderError) as info:
        anyio.run(lambda: claude().complete("s", "p", image=IMAGE))
    assert info.value.status == 502


def test_claude_cli_without_image_unchanged(fake_bin):
    make_fake(fake_bin, "claude", CLAUDE_OK)
    anyio.run(lambda: claude().complete("s", "p"))
    argv = read_record(fake_bin, "claude")["argv"]
    assert argv[argv.index("--output-format") + 1] == "json"
    assert "--input-format" not in argv and "--verbose" not in argv


CODEX_IMAGE_OK = """
argv = sys.argv
image = argv[argv.index("--image") + 1]
with open(image, "rb") as f:
    content = f.read()
with open(record + ".image", "wb") as f:
    f.write(content)
""" + CODEX_OK


def test_codex_cli_image_file(fake_bin):
    make_fake(fake_bin, "codex", CODEX_IMAGE_OK)
    result = anyio.run(lambda: codex().complete("s", "p", image=IMAGE))
    assert result.text == "Antwort von Codex"
    rec = read_record(fake_bin, "codex")
    argv = rec["argv"]
    image = Path(argv[argv.index("--image") + 1])
    assert image.suffix == ".jpg"
    assert Path(rec["cwd"]).resolve() in image.resolve().parents or image.parent.resolve() == Path(rec["cwd"]).resolve()
    assert (fake_bin / "codex.record.image").read_bytes() == IMAGE[1]
    assert not image.exists()  # mit dem Wegwerf-Ordner gelöscht
    assert argv[-1] == "-"
    assert argv[argv.index("--image") + 2].startswith("-")  # Bildliste endet vor dem Prompt-Zeichen


def test_codex_cli_without_image_unchanged(fake_bin):
    make_fake(fake_bin, "codex", CODEX_OK)
    anyio.run(lambda: codex().complete("s", "p"))
    assert "--image" not in read_record(fake_bin, "codex")["argv"]


def test_cli_providers_support_images():
    assert ClaudeCliProvider.supports_images and CodexCliProvider.supports_images
