"""World state manager for clock, pause/speed controls, and inhabitant state."""

from __future__ import annotations

import asyncio
import random

from backend.characters.roster import create_default_locations, create_test_inhabitants
from backend.models.world_models import (
    InhabitantState,
    LocationInfo,
    Vec3,
    WorldStateSnapshot,
)


class WorldManager:
    """Maintains the authoritative world clock, locations, and inhabitant states."""

    def __init__(self) -> None:
        self.day: int = 1
        self.time_of_day_minutes: float = 480.0  # 08:00
        self.paused: bool = False
        self.speed_multiplier: float = 1.0
        self.locations: dict[str, LocationInfo] = {
            loc.id: loc for loc in create_default_locations()
        }
        self.inhabitants: dict[str, InhabitantState] = {
            char.id: char for char in create_test_inhabitants()
        }
        self._tick_task: asyncio.Task[None] | None = None
        self._running: bool = False

    def start(self) -> None:
        """Start the background world clock loop."""
        if self._tick_task is None:
            self._running = True
            self._tick_task = asyncio.create_task(self._clock_loop())

    async def stop(self) -> None:
        """Stop the background world clock loop."""
        self._running = False
        if self._tick_task is not None:
            self._tick_task.cancel()
            try:
                await self._tick_task
            except asyncio.CancelledError:
                pass
            self._tick_task = None

    async def _clock_loop(self) -> None:
        """Advance the in-game clock independently of rendering."""
        # 1 real second = 2 in-game minutes at 1x speed (12 min/day = 720s)
        minutes_per_second = 2.0
        while self._running:
            await asyncio.sleep(0.5)
            if self.paused:
                continue
            self.time_of_day_minutes += minutes_per_second * 0.5 * self.speed_multiplier
            if self.time_of_day_minutes >= 1440.0:
                self.time_of_day_minutes -= 1440.0
                self.day += 1

    def get_snapshot(self) -> WorldStateSnapshot:
        """Return a serializable snapshot of the current world state."""
        return WorldStateSnapshot(
            day=self.day,
            time_of_day_minutes=round(self.time_of_day_minutes, 2),
            paused=self.paused,
            speed_multiplier=self.speed_multiplier,
            locations=list(self.locations.values()),
            inhabitants=list(self.inhabitants.values()),
        )

    def set_control(
        self, paused: bool | None = None, speed_multiplier: float | None = None
    ) -> WorldStateSnapshot:
        """Update pause state or simulation speed."""
        if paused is not None:
            self.paused = paused
        if speed_multiplier is not None:
            self.speed_multiplier = speed_multiplier
        return self.get_snapshot()

    def move_inhabitant(
        self, character_id: str, target_location: str, activity: str | None = None
    ) -> InhabitantState | None:
        """Assign a new destination to an inhabitant if both IDs are valid."""
        inhabitant = self.inhabitants.get(character_id)
        location = self.locations.get(target_location)
        if inhabitant is None or location is None:
            return None
        inhabitant.target_location = location.id
        inhabitant.current_activity = activity or f"Walking to {location.name}"
        return inhabitant

    def update_inhabitant_position(
        self, character_id: str, position: Vec3, arrived: bool = False
    ) -> InhabitantState | None:
        """Update an inhabitant's world position and pick a new town destination on arrival."""
        inhabitant = self.inhabitants.get(character_id)
        if inhabitant is None:
            return None
        inhabitant.position = position

        if arrived:
            inhabitant.current_location = inhabitant.target_location
            candidates = [
                loc
                for loc_id, loc in self.locations.items()
                if loc_id != inhabitant.current_location
            ]
            if candidates:
                next_loc = random.choice(candidates)
                inhabitant.target_location = next_loc.id
                inhabitant.current_activity = f"Walking to {next_loc.name}"
        return inhabitant
