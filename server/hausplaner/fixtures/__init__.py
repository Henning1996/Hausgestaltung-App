"""Eingebaute Test-Raumprogramme (`<id>.json` mit `name` und `program`)."""

import json
from pathlib import Path

from hausplaner.model.schema import RoomProgram

_DIR = Path(__file__).parent

FIXTURE_IDS: list[str] = sorted(p.stem for p in _DIR.glob("*.json"))


def load_fixture(fixture_id: str) -> tuple[str, RoomProgram]:
    """Liefert (Name, Programm); `KeyError`, wenn es die ID nicht gibt."""
    if fixture_id not in FIXTURE_IDS:
        raise KeyError(fixture_id)
    data = json.loads((_DIR / f"{fixture_id}.json").read_text(encoding="utf-8"))
    return data["name"], RoomProgram.model_validate(data["program"])
