"""Grundstückskonzept: setzt Außenflächen (Terrasse, Pool, Beet …) maßgenau aufs Grundstück.

Die KI sagt nur, *was* wohin soll (Art, Größe, Himmelsrichtung, Bezug zu einem Raum). Dieses
Modul rechnet die Rechtecke im 0,5-m-Raster aus: ohne Überlappung, mit Abständen, deterministisch.
Was nicht passt, wird nicht erzwungen, sondern gemeldet.

Die Abstände sind vorsichtige Annahmen, keine Rechtsauskunft (bitte mit dem Bebauungsplan abgleichen).
"""

from enum import StrEnum

import numpy as np
from pydantic import Field

from hausplaner.engine.compass import Direction, EnvSide, envelope_side
from hausplaner.model.schema import ApiModel, Plot, Rect

GRID_MM = 500
# Annahme: Pools halten 3 m Abstand zur Grundstücksgrenze.
POOL_BOUNDARY_MM = 3000
MIN_TERRACE_CONTACT_MM = 2000
FRONT_GARDEN_PENALTY = 2000.0
# So weit nördlich des Hauses liegt ein Pool die meiste Zeit im Schatten.
SHADOW_MM = 6000
SHADOW_PENALTY = 4.0
WRONG_SIDE_PENALTY = 200.0


def shadow_zone(house: Rect, north_degrees: float) -> Rect:
    """Streifen direkt nördlich des Hauses (so breit wie das Haus), der meist im Schatten liegt."""
    side = envelope_side(Direction.N, north_degrees)
    if side == EnvSide.TOP:
        return Rect(x_mm=house.x_mm, y_mm=house.y_mm - SHADOW_MM, width_mm=house.width_mm, depth_mm=SHADOW_MM)
    if side == EnvSide.BOTTOM:
        return Rect(x_mm=house.x_mm, y_mm=house.bottom, width_mm=house.width_mm, depth_mm=SHADOW_MM)
    if side == EnvSide.LEFT:
        return Rect(x_mm=house.x_mm - SHADOW_MM, y_mm=house.y_mm, width_mm=SHADOW_MM, depth_mm=house.depth_mm)
    return Rect(x_mm=house.right, y_mm=house.y_mm, width_mm=SHADOW_MM, depth_mm=house.depth_mm)


class GardenKind(StrEnum):
    TERRACE = "terrace"
    POOL = "pool"
    BED = "bed"
    PLAY = "play"
    SHED = "shed"
    CARPORT = "carport"
    GARAGE = "garage"


class GardenSize(StrEnum):
    SMALL = "small"
    MEDIUM = "medium"
    LARGE = "large"


class HouseRoom(ApiModel):
    id: str
    name: str = ""
    type: str = "other"
    x_mm: int
    y_mm: int
    width_mm: int = Field(gt=0)
    depth_mm: int = Field(gt=0)


class GardenSite(ApiModel):
    plot: Plot
    street_side: EnvSide = EnvSide.BOTTOM
    house: list[HouseRoom] = Field(min_length=1, max_length=100)
    driveway: Rect | None = None
    # Feste Wege (z. B. von der Einfahrt zur Haustür): belegt und versiegelt.
    paths: list[Rect] = Field(default=[], max_length=10)
    max_sealed_share: float = Field(default=0.6, gt=0, le=1)
    pool_size: GardenSize = GardenSize.SMALL


class GardenElement(ApiModel):
    kind: GardenKind
    name: str = Field(default="", max_length=40)
    size: GardenSize = GardenSize.MEDIUM
    # Himmelsrichtung, in der die Fläche vom Haus aus liegen soll.
    side: Direction | None = None
    # Raum, an dem die Fläche liegen soll (für Terrassen).
    room_id: str | None = None


class Placed(ApiModel):
    kind: GardenKind
    name: str
    rect: Rect


class GardenMetrics(ApiModel):
    sealed_m2: float
    sealed_share: float
    green_m2: float
    max_sealed_share: float
    sealed_ok: bool


class GardenResult(ApiModel):
    placed: list[Placed]
    unplaced: list[str]
    # Hinweise in Alltagssprache, z. B. wenn etwas auf einer anderen Seite liegt als gewünscht.
    notes: list[str] = []
    metrics: GardenMetrics


# Maße in Metern (Breite, Tiefe) je Größe; beide Ausrichtungen werden probiert.
SIZES_M: dict[GardenKind, dict[GardenSize, tuple[float, float]]] = {
    GardenKind.TERRACE: {GardenSize.SMALL: (4, 3), GardenSize.MEDIUM: (5, 4), GardenSize.LARGE: (7, 4)},
    GardenKind.POOL: {GardenSize.SMALL: (3, 6), GardenSize.MEDIUM: (3, 6), GardenSize.LARGE: (4, 8)},
    GardenKind.BED: {GardenSize.SMALL: (2, 3), GardenSize.MEDIUM: (2, 5), GardenSize.LARGE: (3, 6)},
    GardenKind.PLAY: {GardenSize.SMALL: (4, 5), GardenSize.MEDIUM: (5, 6), GardenSize.LARGE: (6, 8)},
    GardenKind.SHED: {GardenSize.SMALL: (2, 2.5), GardenSize.MEDIUM: (3, 3), GardenSize.LARGE: (3, 4)},
    GardenKind.CARPORT: {GardenSize.SMALL: (3, 6), GardenSize.MEDIUM: (3, 6), GardenSize.LARGE: (6, 6)},
    GardenKind.GARAGE: {GardenSize.SMALL: (3.5, 7), GardenSize.MEDIUM: (3.5, 7), GardenSize.LARGE: (6.5, 7)},
}
# Abstand zur Grundstücksgrenze, zum Haus und zu anderen Flächen in Rasterzellen (0,5 m).
BOUNDARY_CELLS = {
    GardenKind.TERRACE: 1, GardenKind.POOL: POOL_BOUNDARY_MM // GRID_MM, GardenKind.BED: 1,
    GardenKind.PLAY: 2, GardenKind.SHED: 1, GardenKind.CARPORT: 0, GardenKind.GARAGE: 0,
}
HOUSE_CELLS = {
    GardenKind.TERRACE: 0, GardenKind.POOL: 2, GardenKind.BED: 1,
    GardenKind.PLAY: 2, GardenKind.SHED: 2, GardenKind.CARPORT: 0, GardenKind.GARAGE: 0,
}
SEALED = {GardenKind.TERRACE, GardenKind.POOL, GardenKind.SHED, GardenKind.CARPORT, GardenKind.GARAGE}
ORDER = [GardenKind.CARPORT, GardenKind.GARAGE, GardenKind.TERRACE, GardenKind.POOL,
         GardenKind.PLAY, GardenKind.SHED, GardenKind.BED]
DEFAULT_NAMES = {
    GardenKind.TERRACE: "Terrasse", GardenKind.POOL: "Pool", GardenKind.BED: "Beet",
    GardenKind.PLAY: "Spielfläche", GardenKind.SHED: "Gartenhaus",
    GardenKind.CARPORT: "Carport", GardenKind.GARAGE: "Garage",
}


_SIDE_WORDS = {Direction.N: "im Norden", Direction.E: "im Osten",
               Direction.S: "im Süden", Direction.W: "im Westen"}


class _Grid:
    """Belegung im Raster mit schnellen Flächenabfragen (Summentabellen)."""

    def __init__(self, width: int, depth: int):
        self.w, self.d = width, depth
        self.masks: dict[str, np.ndarray] = {}
        self._sums: dict[str, np.ndarray] = {}

    def mask(self, name: str) -> np.ndarray:
        if name not in self.masks:
            self.masks[name] = np.zeros((self.d, self.w), dtype=np.int32)
        return self.masks[name]

    def fill(self, name: str, x0: int, y0: int, x1: int, y1: int) -> None:
        x0, y0, x1, y1 = max(0, x0), max(0, y0), min(self.w, x1), min(self.d, y1)
        if x0 < x1 and y0 < y1:
            self.mask(name)[y0:y1, x0:x1] = 1
            self._sums.pop(name, None)

    def count(self, name: str, x0: int, y0: int, x1: int, y1: int) -> int:
        """Belegte Zellen von `name` im Rechteck (außerhalb des Grundstücks zählt nichts)."""
        x0, y0, x1, y1 = max(0, x0), max(0, y0), min(self.w, x1), min(self.d, y1)
        if x0 >= x1 or y0 >= y1 or name not in self.masks:
            return 0
        if name not in self._sums:
            table = np.zeros((self.d + 1, self.w + 1), dtype=np.int64)
            table[1:, 1:] = self.masks[name].cumsum(0).cumsum(1)
            self._sums[name] = table
        t = self._sums[name]
        return int(t[y1, x1] - t[y0, x1] - t[y1, x0] + t[y0, x0])


def _cells(mm: int) -> int:
    return round(mm / GRID_MM)


def _side_penalty(side: EnvSide | None, cx: float, cy: float, hb: tuple[int, int, int, int]) -> float:
    """Wie weit liegt der Mittelpunkt noch nicht auf der gewünschten Seite des Hauses?"""
    x0, y0, x1, y1 = hb
    if side is None:
        return 0.0
    return {
        EnvSide.TOP: max(0.0, cy - y0), EnvSide.BOTTOM: max(0.0, y1 - cy),
        EnvSide.LEFT: max(0.0, cx - x0), EnvSide.RIGHT: max(0.0, x1 - cx),
    }[side] * 5


def _front_cells(grid: _Grid, street: EnvSide, hb: tuple[int, int, int, int],
                 x0: int, y0: int, x1: int, y1: int) -> int:
    """Zellen des Rechtecks im Vorgarten (zwischen Haus und Straße)."""
    hx0, hy0, hx1, hy1 = hb
    if street == EnvSide.BOTTOM:
        return max(0, x1 - x0) * max(0, y1 - max(y0, hy1))
    if street == EnvSide.TOP:
        return max(0, x1 - x0) * max(0, min(y1, hy0) - y0)
    if street == EnvSide.LEFT:
        return max(0, min(x1, hx0) - x0) * max(0, y1 - y0)
    return max(0, x1 - max(x0, hx1)) * max(0, y1 - y0)


def _street_distance(street: EnvSide, grid: _Grid, x0: int, y0: int, x1: int, y1: int) -> int:
    return {EnvSide.BOTTOM: grid.d - y1, EnvSide.TOP: y0, EnvSide.LEFT: x0, EnvSide.RIGHT: grid.w - x1}[street]


# Wenn etwas keinen Platz findet: Pool vor der Terrasse setzen (er ist am schwersten unterzubringen).
POOL_FIRST = [GardenKind.CARPORT, GardenKind.GARAGE, GardenKind.POOL, GardenKind.TERRACE,
              GardenKind.PLAY, GardenKind.SHED, GardenKind.BED]


def place(site: GardenSite, elements: list[GardenElement]) -> GardenResult:
    """Setzt die Flächen; passt nicht alles, wird eine zweite Reihenfolge versucht."""
    result = _place(site, elements, ORDER)
    if result.unplaced:
        other = _place(site, elements, POOL_FIRST)
        if len(other.unplaced) < len(result.unplaced):
            return other
    return result


def _place(site: GardenSite, elements: list[GardenElement], order: list[GardenKind]) -> GardenResult:
    """Setzt die Elemente nacheinander an die jeweils beste freie Stelle."""
    grid = _Grid(site.plot.width_mm // GRID_MM, site.plot.depth_mm // GRID_MM)
    for room in site.house:
        x0, y0 = _cells(room.x_mm), _cells(room.y_mm)
        x1, y1 = _cells(room.x_mm + room.width_mm), _cells(room.y_mm + room.depth_mm)
        grid.fill("house", x0, y0, x1, y1)
        grid.fill(f"room:{room.id}", x0, y0, x1, y1)
    hb = (
        min(_cells(r.x_mm) for r in site.house), min(_cells(r.y_mm) for r in site.house),
        max(_cells(r.x_mm + r.width_mm) for r in site.house),
        max(_cells(r.y_mm + r.depth_mm) for r in site.house),
    )
    if site.driveway is not None:
        d = site.driveway
        grid.fill("driveway", _cells(d.x_mm), _cells(d.y_mm), _cells(d.right), _cells(d.bottom))
    grid.mask("placed")
    grid.mask("driveway")
    shade = shadow_zone(
        Rect(x_mm=hb[0] * GRID_MM, y_mm=hb[1] * GRID_MM, width_mm=(hb[2] - hb[0]) * GRID_MM,
             depth_mm=(hb[3] - hb[1]) * GRID_MM), site.plot.north_degrees)
    grid.fill("shade", _cells(shade.x_mm), _cells(shade.y_mm), _cells(shade.right), _cells(shade.bottom))
    for path in site.paths:
        cells = (_cells(path.x_mm), _cells(path.y_mm), _cells(path.right), _cells(path.bottom))
        grid.fill("placed", *cells)
        grid.fill("sealed", *cells)
    room_ids = {r.id for r in site.house}
    terraces: list[tuple[int, int, int, int]] = []
    placed: list[tuple[int, Placed]] = []
    unplaced: list[tuple[int, str]] = []
    notes: list[str] = []

    indexed = sorted(enumerate(elements), key=lambda item: (order.index(item[1].kind), item[0]))
    for index, element in indexed:
        kind = element.kind
        name = element.name.strip() or DEFAULT_NAMES[kind]
        size = site.pool_size if kind == GardenKind.POOL else element.size
        wm, dm = SIZES_M[kind][size]
        shapes = sorted({(_cells(int(wm * 1000)), _cells(int(dm * 1000))),
                         (_cells(int(dm * 1000)), _cells(int(wm * 1000)))})
        side = envelope_side(element.side, site.plot.north_degrees) if element.side else None
        room = f"room:{element.room_id}" if element.room_id in room_ids else None
        margin, house_gap = BOUNDARY_CELLS[kind], HOUSE_CELLS[kind]
        on_driveway = kind in (GardenKind.CARPORT, GardenKind.GARAGE)
        best: tuple | None = None
        for w, d in shapes:
            for y0 in range(margin, grid.d - margin - d + 1):
                for x0 in range(margin, grid.w - margin - w + 1):
                    x1, y1 = x0 + w, y0 + d
                    if grid.count("house", x0 - house_gap, y0 - house_gap, x1 + house_gap, y1 + house_gap):
                        continue
                    if grid.count("placed", x0 - 1, y0 - 1, x1 + 1, y1 + 1):
                        continue
                    drive = grid.count("driveway", x0, y0, x1, y1)
                    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
                    cost = 0.0
                    if on_driveway:
                        if site.driveway is None or drive * 2 < w * d:
                            continue
                        cost = -10.0 * drive - _street_distance(site.street_side, grid, x0, y0, x1, y1)
                    else:
                        if drive:
                            continue
                        cost += _side_penalty(side, cx, cy, hb)
                        # Vorgarten meiden – außer die Fläche soll ausdrücklich zur Straßenseite.
                        if side != site.street_side and _front_cells(
                            grid, site.street_side, hb, x0, y0, x1, y1
                        ):
                            cost += FRONT_GARDEN_PENALTY
                    if kind == GardenKind.TERRACE:
                        # Kontakt zum Haus je Terrassenseite: Die Terrasse liegt auf der Gegenseite.
                        contacts = {
                            EnvSide.TOP: ("house", x0, y1, x1, y1 + 1), EnvSide.BOTTOM: ("house", x0, y0 - 1, x1, y0),
                            EnvSide.LEFT: ("house", x1, y0, x1 + 1, y1), EnvSide.RIGHT: ("house", x0 - 1, y0, x0, y1),
                        }
                        lengths = {s: grid.count(*args) for s, args in contacts.items()}
                        at = max(lengths, key=lambda s: (lengths[s], s.value))
                        if lengths[at] < MIN_TERRACE_CONTACT_MM // GRID_MM:
                            continue
                        cost = FRONT_GARDEN_PENALTY if cost >= FRONT_GARDEN_PENALTY else 0.0
                        wrong = side is not None and at != side
                        if wrong:
                            cost += WRONG_SIDE_PENALTY
                        cost -= lengths[at]
                        if room is not None:
                            _, rx0, ry0, rx1, ry1 = contacts[at]
                            touching = grid.count(room, rx0, ry0, rx1, ry1)
                            cost += 50.0 if touching == 0 else -10.0 * touching
                    if kind == GardenKind.POOL:
                        cost += SHADOW_PENALTY * grid.count("shade", x0, y0, x1, y1)
                    if kind in (GardenKind.POOL, GardenKind.PLAY) and terraces:
                        cost += min(abs(cx - (t[0] + t[2]) / 2) + abs(cy - (t[1] + t[3]) / 2) for t in terraces)
                    elif kind in (GardenKind.SHED, GardenKind.BED):
                        cost += min(x0, grid.w - x1) + min(y0, grid.d - y1)
                    if kind != GardenKind.TERRACE:
                        wrong = not on_driveway and _side_penalty(side, cx, cy, hb) > 0
                    key = (cost, y0, x0, w)
                    if best is None or key < best[0]:
                        best = (key, x0, y0, x1, y1, wrong)
        if best is None:
            unplaced.append((index, name))
            continue
        _, x0, y0, x1, y1, wrong = best
        if wrong and element.side is not None:
            notes.append(
                f"„{name}“ liegt nicht {_SIDE_WORDS[element.side]} wie gedacht – dort ist zu wenig Platz."
            )
        gap = 1 if kind == GardenKind.POOL else 0
        grid.fill("placed", x0 - gap, y0 - gap, x1 + gap, y1 + gap)
        if kind in SEALED:
            grid.fill("sealed", x0, y0, x1, y1)
        if kind == GardenKind.TERRACE:
            terraces.append((x0, y0, x1, y1))
        placed.append((index, Placed(kind=kind, name=name, rect=Rect(
            x_mm=x0 * GRID_MM, y_mm=y0 * GRID_MM, width_mm=(x1 - x0) * GRID_MM, depth_mm=(y1 - y0) * GRID_MM,
        ))))

    sealed = (grid.mask("house") | grid.mask("driveway") | grid.mask("sealed")).sum() * (GRID_MM / 1000) ** 2
    plot_m2 = site.plot.width_mm * site.plot.depth_mm / 1e6
    share = float(sealed) / plot_m2 if plot_m2 > 0 else 0.0
    return GardenResult(
        placed=[p for _, p in sorted(placed, key=lambda item: item[0])],
        unplaced=[n for _, n in sorted(unplaced)],
        notes=notes,
        metrics=GardenMetrics(
            sealed_m2=round(float(sealed), 2), sealed_share=share,
            green_m2=round(plot_m2 - float(sealed), 2),
            max_sealed_share=site.max_sealed_share, sealed_ok=share <= site.max_sealed_share,
        ),
    )
