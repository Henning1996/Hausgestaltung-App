"""Lageplan lesen: Beobachtungen der KI prüfen und daraus Grundstücksmaße rechnen.

Die KI liefert nur, was sie sieht (Fläche, Seitenverhältnis, Straßenseite …). Gerechnet und
begrenzt wird hier, damit ein Schätzfehler nie als unsinniges Maß in der App landet.
"""

import json
import math
import re
from dataclasses import dataclass

MIN_SIDE_M, MAX_SIDE_M = 5.0, 200.0
MIN_RATIO, MAX_RATIO = 0.2, 5.0
MIN_AREA_M2, MAX_AREA_M2 = 50.0, 20_000.0
MAX_NOTE_CHARS = 300
STREET_SIDES = ("top", "bottom", "left", "right")


class UnreadableAnswer(Exception):
    """Die Antwort der KI enthält kein JSON-Objekt."""


@dataclass(frozen=True)
class SiteReading:
    found: bool
    area_m2: float | None = None
    area_source: str | None = None  # "read" | "estimated"
    width_m: float | None = None
    depth_m: float | None = None
    size_source: str | None = None  # "read" | "estimated"
    street_side: str | None = None
    north_degrees: float | None = None
    note: str = ""

    def to_json(self) -> dict:
        return {
            "found": self.found,
            "areaM2": self.area_m2,
            "areaSource": self.area_source,
            "widthM": self.width_m,
            "depthM": self.depth_m,
            "sizeSource": self.size_source,
            "streetSide": self.street_side,
            "northDegrees": self.north_degrees,
            "note": self.note,
        }


def build_prompt(plot_label: str | None) -> str:
    target = (
        f"Gesucht ist das Grundstück mit der Nummer oder Beschriftung „{plot_label}“."
        if plot_label
        else "Gesucht ist das Grundstück, das auf dem Bild markiert ist (farbig hinterlegt, umrandet oder eingekreist)."
    )
    return (
        "Das Bild zeigt einen Lageplan, Parzellenplan oder Bebauungsplan, oft schräg abfotografiert. "
        f"{target}\n\n"
        "Antworte ausschließlich mit einem JSON-Objekt mit genau diesen Feldern:\n"
        '{"found": bool, "areaM2": Zahl|null, "widthM": Zahl|null, "depthM": Zahl|null, '
        '"widthToDepth": Zahl|null, "streetSide": "top"|"bottom"|"left"|"right"|null, '
        '"northDegrees": Zahl|null, "note": Text}\n\n'
        "- found: true nur, wenn du das gesuchte Grundstück sicher erkennst.\n"
        "- areaM2: die Fläche, wenn sie als Zahl am Grundstück steht (z. B. „ca. 476 qm“), sonst null.\n"
        "- widthM, depthM: Seitenlängen in Metern nur, wenn sie als Maßzahlen auf dem Plan stehen, sonst null. "
        "Breite = Ausdehnung von links nach rechts im Plan, Tiefe = von oben nach unten.\n"
        "- widthToDepth: Breite geteilt durch Tiefe des Grundstücks, so wie es im Plan gezeichnet ist. "
        "Gleiche die Verzerrung eines Schrägfotos aus.\n"
        "- streetSide: An welcher Seite des Grundstücks (in Planrichtung: top = oben) liegt die Straße oder der Weg, "
        "über den man es erreicht? null, wenn unklar.\n"
        "- northDegrees: nur wenn ein Nordpfeil zu sehen ist: seine Drehung im Uhrzeigersinn gegenüber „oben“ "
        "(0 = Norden ist oben, 90 = Norden ist rechts). Sonst null.\n"
        "- note: ein kurzer deutscher Satz in Alltagssprache, was du erkannt hast oder warum nicht."
    )


def _number(value: object) -> float | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        number = float(value)
    elif isinstance(value, str):
        match = re.search(r"-?\d+(?:[.,]\d+)?", value)
        if not match:
            return None
        number = float(match.group().replace(",", "."))
    else:
        return None
    return number if math.isfinite(number) else None


def _in(value: float | None, low: float, high: float) -> float | None:
    return value if value is not None and low <= value <= high else None


def _half(value: float) -> float:
    return round(value * 2) / 2


def parse_observation(text: str) -> SiteReading:
    start, end = text.find("{"), text.rfind("}")
    if start < 0 or end <= start:
        raise UnreadableAnswer
    try:
        data = json.loads(text[start : end + 1])
    except ValueError:
        raise UnreadableAnswer from None
    if not isinstance(data, dict):
        raise UnreadableAnswer

    note = data.get("note")
    note = " ".join(note.split())[:MAX_NOTE_CHARS] if isinstance(note, str) else ""
    missing = SiteReading(found=False, note=note)
    if data.get("found") is not True:
        return missing

    area = _in(_number(data.get("areaM2")), MIN_AREA_M2, MAX_AREA_M2)
    width = _number(data.get("widthM"))
    depth = _number(data.get("depthM"))
    ratio = _in(_number(data.get("widthToDepth")), MIN_RATIO, MAX_RATIO)

    if width is not None and depth is not None:
        width, depth, size_source = round(width, 1), round(depth, 1), "read"
    elif area is not None and ratio is not None:
        width = _half(math.sqrt(area * ratio))
        depth = _half(area / width) if width else 0.0
        size_source = "estimated"
    else:
        return missing
    if _in(width, MIN_SIDE_M, MAX_SIDE_M) is None or _in(depth, MIN_SIDE_M, MAX_SIDE_M) is None:
        return missing

    if area is not None:
        area_source = "read"
    else:
        area, area_source = round(width * depth, 1), "estimated"

    street = data.get("streetSide")
    north = _number(data.get("northDegrees"))
    return SiteReading(
        found=True,
        area_m2=area,
        area_source=area_source,
        width_m=width,
        depth_m=depth,
        size_source=size_source,
        street_side=street if street in STREET_SIDES else None,
        north_degrees=north % 360 if north is not None else None,
        note=note,
    )
