"""Kanonisches Datenmodell der Planungs-Engine (ganzzahlige Millimeter)."""

from enum import StrEnum
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator, model_validator
from pydantic.alias_generators import to_camel

from hausplaner.engine.compass import EnvSide

MIN_SHARED_WALL_MM = 1000
MAX_ASPECT_RATIO = 2.5
HALL_EXTRA_AREA_PCT = 60  # die Diele darf bis so viel Prozent über dem Ziel liegen
HALL_MAX_ASPECT_RATIO = 4.0
MAX_COORD_MM = 200_000
MAX_PROGRAM_ROOMS = 50
MAX_RELATIONSHIPS = 200
MAX_LAYOUT_ROOMS = 100


def _cap(value, limit: int, message: str):
    if isinstance(value, list) and len(value) > limit:
        raise ValueError(message)
    return value


class ApiModel(BaseModel):
    """Gemeinsame Basis: camelCase im JSON, snake_case im Code, keine Zusatzfelder."""

    model_config = ConfigDict(
        alias_generator=to_camel, populate_by_name=True, extra="forbid", allow_inf_nan=False
    )


class Usage(ApiModel):
    """KI-Verbrauch eines Aufrufs."""

    input_tokens: int
    output_tokens: int
    provider: str
    model: str


class RoomType(StrEnum):
    LIVING = "living"
    KITCHEN = "kitchen"
    DINING = "dining"
    BEDROOM = "bedroom"
    CHILD = "child"
    BATH = "bath"
    WC = "wc"
    OFFICE = "office"
    UTILITY = "utility"
    STORAGE = "storage"
    HALLWAY = "hallway"
    TECHNICAL = "technical"
    GARAGE = "garage"
    STAIRS = "stairs"
    OTHER = "other"


class HouseShape(StrEnum):
    """Grundform des Hauses von oben."""

    RECTANGLE = "rectangle"
    L = "l"
    U = "u"


class Priority(StrEnum):
    REQUIRED = "required"
    PREFERRED = "preferred"


class RelationType(StrEnum):
    ADJACENT = "adjacent"
    OPEN_CONNECTION = "open_connection"


class Rect(ApiModel):
    x_mm: int
    y_mm: int
    width_mm: int = Field(gt=0)
    depth_mm: int = Field(gt=0)

    @property
    def right(self) -> int:
        return self.x_mm + self.width_mm

    @property
    def bottom(self) -> int:
        return self.y_mm + self.depth_mm

    @property
    def area_m2(self) -> float:
        return self.width_mm * self.depth_mm / 1e6

    @model_validator(mode="after")
    def _check_limits(self) -> "Rect":
        if abs(self.x_mm) > MAX_COORD_MM or abs(self.y_mm) > MAX_COORD_MM:
            raise ValueError(
                f"Positionen dürfen höchstens ±{MAX_COORD_MM} mm betragen."
            )
        if self.width_mm > MAX_COORD_MM or self.depth_mm > MAX_COORD_MM:
            raise ValueError(f"Maße dürfen höchstens {MAX_COORD_MM} mm betragen.")
        return self


class Plot(ApiModel):
    width_mm: int = Field(gt=0)
    depth_mm: int = Field(gt=0)
    north_degrees: float = 0

    @model_validator(mode="after")
    def _check_limits(self) -> "Plot":
        if self.width_mm > MAX_COORD_MM or self.depth_mm > MAX_COORD_MM:
            raise ValueError(f"Maße dürfen höchstens {MAX_COORD_MM} mm betragen.")
        return self


class RoomRequirement(ApiModel):
    id: str = Field(pattern=r"^[a-z0-9][a-z0-9-]*$")
    name: str
    type: RoomType
    storey: int = Field(default=0, ge=0, le=1)
    target_area_m2: float = Field(gt=0)
    area_tolerance_pct: float = Field(default=10, ge=0)
    min_width_mm: int = Field(default=2000, ge=0)
    priority: Priority = Priority.REQUIRED


def area_bounds_m2(req: RoomRequirement) -> tuple[float, float]:
    """Erlaubte Fläche (untere, obere Grenze). Die Diele darf stärker wachsen als andere Räume."""
    tolerance = req.target_area_m2 * req.area_tolerance_pct / 100
    upper_pct = req.area_tolerance_pct
    if req.type == RoomType.HALLWAY:
        upper_pct = max(upper_pct, HALL_EXTRA_AREA_PCT)
    return (
        req.target_area_m2 - tolerance,
        req.target_area_m2 * (1 + upper_pct / 100),
    )


def max_aspect_ratio(req: RoomRequirement) -> float:
    """Größtes erlaubtes Seitenverhältnis; die Diele darf länger sein als andere Räume."""
    return HALL_MAX_ASPECT_RATIO if req.type == RoomType.HALLWAY else MAX_ASPECT_RATIO


class Relationship(ApiModel):
    from_id: str = Field(alias="from")
    to_id: str = Field(alias="to")
    type: RelationType
    priority: Priority


class RoomProgram(ApiModel):
    schema_version: Literal["1.0"]
    plot: Plot
    envelope: Rect
    rooms: list[RoomRequirement] = Field(min_length=1)
    relationships: list[Relationship] = []
    # Gesamtbudget des Projekts in Euro; bestimmt, wie viele Ecken sich das Haus leisten kann.
    budget_eur: float | None = Field(default=None, gt=0, le=1e9)
    # Von den Bauherren gewünschte Hausformen (leer = die KI wählt passend zum Budget).
    shapes: list[HouseShape] = Field(default=[], max_length=3)
    # Hausseite (auf dem Plan) mit der Haustür: Die Diele wird dorthin gelegt.
    entrance_side: EnvSide | None = None
    # Hausseite (auf dem Plan), an der Garage bzw. Carport liegen sollen (zur Einfahrt hin).
    garage_side: EnvSide | None = None

    @field_validator("rooms", mode="before")
    @classmethod
    def _cap_rooms(cls, v):
        return _cap(v, MAX_PROGRAM_ROOMS,
                    f"Das Raumprogramm darf höchstens {MAX_PROGRAM_ROOMS} Räume enthalten.")

    @field_validator("relationships", mode="before")
    @classmethod
    def _cap_relationships(cls, v):
        return _cap(v, MAX_RELATIONSHIPS,
                    f"Das Raumprogramm darf höchstens {MAX_RELATIONSHIPS} Beziehungen enthalten.")

    @model_validator(mode="after")
    def _check_consistency(self) -> "RoomProgram":
        seen: set[str] = set()
        for room in self.rooms:
            if room.id in seen:
                raise ValueError(f"Raum-ID '{room.id}' kommt mehrfach vor.")
            seen.add(room.id)
        for rel in self.relationships:
            for rid in (rel.from_id, rel.to_id):
                if rid not in seen:
                    raise ValueError(
                        f"Beziehung verweist auf unbekannten Raum '{rid}'."
                    )
            if rel.from_id == rel.to_id:
                raise ValueError(
                    f"Beziehung von Raum '{rel.from_id}' auf sich selbst ist nicht erlaubt."
                )
        env = self.envelope
        if (
            env.x_mm < 0
            or env.y_mm < 0
            or env.right > self.plot.width_mm
            or env.bottom > self.plot.depth_mm
        ):
            raise ValueError("Die Gebäudehülle liegt nicht vollständig im Grundstück.")
        return self


class PlacedRoom(Rect):
    id: str
    storey: int = 0


class Layout(ApiModel):
    rooms: list[PlacedRoom]

    @field_validator("rooms", mode="before")
    @classmethod
    def _cap_rooms(cls, v):
        return _cap(v, MAX_LAYOUT_ROOMS,
                    f"Ein Layout darf höchstens {MAX_LAYOUT_ROOMS} Räume enthalten.")
