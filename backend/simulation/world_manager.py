"""World state manager for clock, needs simulation, and hybrid AI decisions."""

from __future__ import annotations

import asyncio
from typing import Any

from fastapi import WebSocket

from backend.ai.decision_engine import DecisionEngine
from backend.characters.roster import create_default_locations, create_test_inhabitants
from backend.models.world_models import (
    InhabitantState,
    LocationInfo,
    Vec3,
    WorldStateSnapshot,
)


class WorldManager:
    """Maintains the authoritative world clock, needs, locations, and inhabitant decisions."""

    def __init__(self, decision_engine: DecisionEngine | None = None) -> None:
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
        self.decision_engine = decision_engine
        self._tick_task: asyncio.Task[None] | None = None
        self._running: bool = False
        self._pending_decisions: set[str] = set()
        self._ws_clients: set[WebSocket] = set()
        self._broadcast_counter: int = 0

    def register_ws(self, websocket: WebSocket) -> None:
        """Track an active WebSocket client for periodic world broadcasts."""
        self._ws_clients.add(websocket)

    def unregister_ws(self, websocket: WebSocket) -> None:
        """Remove a disconnected WebSocket client."""
        self._ws_clients.discard(websocket)

    def start(self) -> None:
        """Start the background world simulation loop."""
        if self._tick_task is None:
            self._running = True
            self._tick_task = asyncio.create_task(self._clock_loop())

    async def stop(self) -> None:
        """Stop the background world simulation loop."""
        self._running = False
        if self._tick_task is not None:
            self._tick_task.cancel()
            try:
                await self._tick_task
            except asyncio.CancelledError:
                pass
            self._tick_task = None

    async def _clock_loop(self) -> None:
        """Advance clock and needs independently of rendering."""
        minutes_per_second = 2.0
        tick_seconds = 0.5
        while self._running:
            await asyncio.sleep(tick_seconds)
            if self.paused:
                continue

            delta_minutes = minutes_per_second * tick_seconds * self.speed_multiplier
            self.time_of_day_minutes += delta_minutes
            if self.time_of_day_minutes >= 1440.0:
                self.time_of_day_minutes -= 1440.0
                self.day += 1
                for char in self.inhabitants.values():
                    if char.busy_until_minute >= 1440.0:
                        char.busy_until_minute -= 1440.0
                    else:
                        char.busy_until_minute = 0.0

            self._update_all_needs(delta_minutes)

            self._broadcast_counter += 1
            if self._broadcast_counter >= 3:
                self._broadcast_counter = 0
                await self._broadcast_json(
                    {"type": "world_state", "data": self.get_snapshot().model_dump()}
                )

    def _update_all_needs(self, delta_minutes: float) -> None:
        """Decay and replenish needs based on each inhabitant's current state."""
        nearby_by_loc: dict[str, int] = {}
        for char in self.inhabitants.values():
            nearby_by_loc[char.current_location] = (
                nearby_by_loc.get(char.current_location, 0) + 1
            )

        for char in self.inhabitants.values():
            n = char.needs
            # Base decay per in-game minute
            n.hunger -= 0.08 * delta_minutes
            n.energy -= 0.06 * delta_minutes
            n.social -= 0.05 * delta_minutes
            n.comfort -= 0.03 * delta_minutes

            at_target = char.current_location == char.target_location
            if at_target:
                if char.current_action == "eat":
                    n.hunger += 0.9 * delta_minutes
                    n.happiness += 0.15 * delta_minutes
                elif char.current_action == "sleep":
                    n.energy += 0.85 * delta_minutes
                    n.comfort += 0.45 * delta_minutes
                elif char.current_action == "work":
                    n.energy -= 0.05 * delta_minutes
                    char.financial_status = round(
                        char.financial_status + 0.12 * delta_minutes, 2
                    )
                elif char.current_action in ("socialize", "relax"):
                    n.happiness += 0.35 * delta_minutes
                    n.comfort += 0.25 * delta_minutes
                    if nearby_by_loc.get(char.current_location, 1) > 1:
                        n.social += 0.55 * delta_minutes
                elif char.current_action == "shop":
                    n.happiness += 0.25 * delta_minutes
                    char.financial_status = max(
                        0.0, round(char.financial_status - 0.05 * delta_minutes, 2)
                    )

            # Happiness drifts toward average of core needs
            avg_core = (n.hunger + n.energy + n.social + n.comfort) / 4.0
            n.happiness += (avg_core - n.happiness) * 0.01 * delta_minutes
            n.clamp_all()

    async def _broadcast_json(self, payload: dict[str, Any]) -> None:
        """Send a JSON message to all connected WebSocket clients."""
        if not self._ws_clients:
            return
        stale: list[WebSocket] = []
        for ws in list(self._ws_clients):
            try:
                await ws.send_json(payload)
            except Exception:
                stale.append(ws)
        for ws in stale:
            self._ws_clients.discard(ws)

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
        """Assign a new destination to an inhabitant manually."""
        inhabitant = self.inhabitants.get(character_id)
        location = self.locations.get(target_location)
        if inhabitant is None or location is None:
            return None
        inhabitant.current_action = "travel"
        inhabitant.target_location = location.id
        inhabitant.current_activity = activity or f"Walking to {location.name}"
        inhabitant.decision_reason = "Directed by player"
        inhabitant.decision_source = "player"
        return inhabitant

    def update_inhabitant_position(
        self, character_id: str, position: Vec3, arrived: bool = False
    ) -> InhabitantState | None:
        """Update position and trigger a hybrid decision when ready for the next action."""
        inhabitant = self.inhabitants.get(character_id)
        if inhabitant is None:
            return None
        inhabitant.position = position

        if arrived:
            inhabitant.current_location = inhabitant.target_location
            if (
                self.decision_engine is not None
                and character_id not in self._pending_decisions
                and self.time_of_day_minutes >= inhabitant.busy_until_minute
            ):
                self._pending_decisions.add(character_id)
                asyncio.create_task(self._run_decision_for(character_id))
        return inhabitant

    async def _run_decision_for(self, character_id: str) -> None:
        """Asynchronously decide an inhabitant's next action and broadcast the update."""
        try:
            inhabitant = self.inhabitants.get(character_id)
            if inhabitant is None or self.decision_engine is None:
                return

            nearby_names = [
                other.name
                for other in self.inhabitants.values()
                if other.id != character_id
                and other.current_location == inhabitant.current_location
            ]

            outcome = await self.decision_engine.decide_next_action(
                inhabitant=inhabitant,
                locations=self.locations,
                day=self.day,
                time_of_day_minutes=self.time_of_day_minutes,
                nearby_names=nearby_names,
            )

            inhabitant.current_action = outcome.action
            inhabitant.target_location = outcome.target_location
            inhabitant.current_activity = outcome.activity
            inhabitant.decision_reason = outcome.reason
            inhabitant.decision_source = outcome.source
            inhabitant.busy_until_minute = (
                self.time_of_day_minutes + outcome.duration_minutes
            )

            await self._broadcast_json(
                {"type": "inhabitant_updated", "data": inhabitant.model_dump()}
            )
        finally:
            self._pending_decisions.discard(character_id)
