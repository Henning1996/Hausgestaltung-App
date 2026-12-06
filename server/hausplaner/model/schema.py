"""Kanonisches Datenmodell der Planungs-Engine (ganzzahlige Millimeter)."""

from enum import StrEnum
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, model_validator
from pydantic.alias_generators import to_camel

MIN_SHARED_WALL_MM = 1000
MAX_ASPECT_RATIO = 2.5


class ApiModel(BaseModel):
    """Gemeinsame Basis: camelCase im JSON, snake_case im Code, keine Zusatzfelder."""

    model_config = ConfigDict(
        alias_generator=to_camel, populate_by_name=True, extra="forbid"
    )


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
    OTHER = "other"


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


class Plot(ApiModel):
    width_mm: int = Field(gt=0)
    depth_mm: int = Field(gt=0)
    north_degrees: float = 0


class RoomRequirement(ApiModel):
    id: str = Field(pattern=r"^[a-z0-9][a-z0-9-]*$")
    name: str
    type: RoomType
    storey: int = Field(default=0, ge=0, le=1)
    target_area_m2: float = Field(gt=0)
    area_tolerance_pct: float = 10
    min_width_mm: int = 2000
    priority: Priority = Priority.REQUIRED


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
