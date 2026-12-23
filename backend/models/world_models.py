"""Pydantic models for world state, locations, needs, and inhabitants."""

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


class CharacterNeeds(BaseModel):
    """Five core inhabitant needs bounded between 0 and 100."""

    hunger: float = Field(default=80.0, ge=0.0, le=100.0)
    energy: float = Field(default=85.0, ge=0.0, le=100.0)
    social: float = Field(default=70.0, ge=0.0, le=100.0)
    happiness: float = Field(default=75.0, ge=0.0, le=100.0)
    comfort: float = Field(default=80.0, ge=0.0, le=100.0)

    def clamp_all(self) -> None:
        """Keep every need within [0, 100]."""
        self.hunger = max(0.0, min(100.0, round(self.hunger, 1)))
        self.energy = max(0.0, min(100.0, round(self.energy, 1)))
        self.social = max(0.0, min(100.0, round(self.social, 1)))
        self.happiness = max(0.0, min(100.0, round(self.happiness, 1)))
        self.comfort = max(0.0, min(100.0, round(self.comfort, 1)))


class InhabitantState(BaseModel):
    """Live state and profile of a town inhabitant synchronized with Godot."""

    id: str
    name: str
    age: int
    occupation: str
    personality: str
    interests: list[str] = Field(default_factory=list)
    skills: dict[str, int] = Field(default_factory=dict)
    short_term_goals: list[str] = Field(default_factory=list)
    long_term_goals: list[str] = Field(default_factory=list)
    financial_status: float = 100.0
    needs: CharacterNeeds = Field(default_factory=CharacterNeeds)
    home_location: str
    work_location: str
    current_location: str
    current_action: str = "idle"
    current_activity: str
    decision_reason: str = "Starting the day"
    decision_source: str = "routine"  # routine | llm | player
    target_location: str
    position: Vec3
    color_hex: str = "#4fa3ff"
    busy_until_minute: float = 0.0
    last_llm_decision_ts: float = 0.0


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
