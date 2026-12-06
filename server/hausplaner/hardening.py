"""Schutz der Server-Geheimnisse vor den KI-Programmen (Claude Code, Codex).

Die Programme laufen als derselbe Benutzer wie der Server. Ohne Schutz könnte ein
von der KI gesteuerter Befehl `/proc/<server>/environ` lesen und so APP_TOKEN und
API-Schlüssel sehen. Ein nicht-„dumpable“ Prozess ist für andere Prozesse desselben
Benutzers dort nicht lesbar. Kindprozesse sind nicht betroffen (der Wert wird beim
`exec` zurückgesetzt).
"""

import ctypes
import logging
import sys

PR_SET_DUMPABLE = 4
PR_GET_DUMPABLE = 3

log = logging.getLogger("hausplaner")


def make_process_non_dumpable(platform: str | None = None, libc=None) -> bool:
    """Setzt PR_SET_DUMPABLE=0 unter Linux; anderswo (macOS-Entwicklung) nichts. True bei Erfolg."""
    if not (platform or sys.platform).startswith("linux"):
        return False
    try:
        libc = libc or ctypes.CDLL(None, use_errno=True)
        ok = libc.prctl(PR_SET_DUMPABLE, 0, 0, 0, 0) == 0
    except (OSError, AttributeError):
        ok = False
    if not ok:
        log.warning("Server-Prozess konnte nicht gegen Auslesen geschützt werden (prctl).")
    return ok
