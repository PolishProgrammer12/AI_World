"""Pydantic models for world state, locations, and inhabitants."""

from __future__ import annotations

from pydantic import BaseModel, Field


class Vec3(BaseModel):
    """3D coordinates matching Godot's world space."""

    x: float = 0.0
    y: float = 0.0
    z: float = 0.0


class LocationInfo(BaseModel):
    """Named building or public space in the 3D town."""

    id: str
    name: str
    category: str  # house, workplace, shop, public, park
    position: Vec3


class InhabitantState(BaseModel):
    """Live state of a town inhabitant synchronized with Godot."""

    id: str
    name: str
    age: int
    occupation: str
    personality: str
    home_location: str
    work_location: str
    current_location: str
    current_activity: str
    target_location: str
    position: Vec3
    color_hex: str = "#4fa3ff"


class WorldStateSnapshot(BaseModel):
    """Full world snapshot sent to Godot on connect and state updates."""

    day: int = 1
    time_of_day_minutes: float = 480.0  # 08:00 AM
    paused: bool = False
    speed_multiplier: float = 1.0
    locations: list[LocationInfo] = Field(default_factory=list)
    inhabitants: list[InhabitantState] = Field(default_factory=list)


class WorldControlRequest(BaseModel):
    """Player controls for pausing, resuming, or changing simulation speed."""

    paused: bool | None = None
    speed_multiplier: float | None = Field(default=None, ge=0.25, le=10.0)


class MoveInhabitantRequest(BaseModel):
    """Manual target assignment for testing character navigation."""

    target_location: str
    activity: str = "traveling"
