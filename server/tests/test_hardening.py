import ctypes
import subprocess
import sys
from pathlib import Path

import pytest

from hausplaner.hardening import PR_GET_DUMPABLE, PR_SET_DUMPABLE, make_process_non_dumpable


SERVER_DIR = Path(__file__).resolve().parents[1]


class FakeLibc:
    def __init__(self):
        self.calls = []

    def prctl(self, *args):
        self.calls.append(args)
        return 0


def test_linux_sets_process_non_dumpable():
    libc = FakeLibc()
    assert make_process_non_dumpable(platform="linux", libc=libc) is True
    assert libc.calls == [(PR_SET_DUMPABLE, 0, 0, 0, 0)]


def test_other_platforms_are_left_alone():
    libc = FakeLibc()
    assert make_process_non_dumpable(platform="darwin", libc=libc) is False
    assert libc.calls == []


def test_failed_prctl_is_reported():
    class Failing(FakeLibc):
        def prctl(self, *args):
            return -1

    assert make_process_non_dumpable(platform="linux", libc=Failing()) is False


def test_main_import_hardens_the_server():
    # Frischer Interpreter, damit `hausplaner.main` hier nicht neu geladen werden muss.
    code = (
        "import hausplaner.hardening as h\n"
        "calls = []\n"
        "h.make_process_non_dumpable = lambda **kw: calls.append(kw) or False\n"
        "import hausplaner.main\n"
        "assert calls == [{}], calls\n"
    )
    result = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True, cwd=SERVER_DIR)
    assert result.returncode == 0, result.stderr


@pytest.mark.skipif(not sys.platform.startswith("linux"), reason="prctl nur unter Linux")
def test_real_process_is_non_dumpable_on_linux():
    import hausplaner.main  # noqa: F401  (Import härtet den Prozess)

    libc = ctypes.CDLL(None, use_errno=True)
    assert libc.prctl(PR_GET_DUMPABLE, 0, 0, 0, 0) == 0


@pytest.mark.skipif(not sys.platform.startswith("linux"), reason="/proc nur unter Linux")
def test_child_cannot_read_server_environ_on_linux():
    import os

    import hausplaner.main  # noqa: F401

    code = f"open('/proc/{os.getpid()}/environ', 'rb').read()"
    result = subprocess.run([sys.executable, "-c", code], capture_output=True, text=True)
    assert result.returncode != 0 and "PermissionError" in result.stderr
