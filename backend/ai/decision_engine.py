"""Hybrid priority-based decision engine combining routines with local LLM reasoning."""

from __future__ import annotations

import asyncio
import time
from dataclasses import dataclass

from backend.ai.llm_client import LLMClient, LLMClientError
from backend.ai.prompts import build_character_decision_prompt
from backend.models.ai_models import CharacterDecision
from backend.models.world_models import InhabitantState, LocationInfo


@dataclass
class DecisionOutcome:
    """Result of evaluating what an inhabitant should do next."""

    action: str
    target_location: str
    activity: str
    reason: str
    duration_minutes: int
    source: str  # "routine" | "llm"


class DecisionEngine:
    """Decides character actions using conventional rules first and LLM for meaningful choices."""

    def __init__(
        self,
        llm_client: LLMClient,
        llm_cooldown_seconds: float = 45.0,
    ) -> None:
        self.llm_client = llm_client
        self.llm_cooldown_seconds = llm_cooldown_seconds
        self._llm_semaphore = asyncio.Semaphore(1)

    @staticmethod
    def resolve_location_id(
        raw_target: str,
        locations: dict[str, LocationInfo],
        fallback_id: str,
    ) -> str:
        """Map an LLM target string to a valid LocationInfo ID."""
        cleaned = raw_target.strip().lower()
        if cleaned in locations:
            return cleaned
        for loc_id, loc in locations.items():
            if loc.name.lower() == cleaned or loc_id.replace("_", " ") == cleaned:
                return loc_id
        for loc_id, loc in locations.items():
            if cleaned in loc.name.lower() or loc_id in cleaned:
                return loc_id
        return fallback_id

    @staticmethod
    def evaluate_urgent_routine(
        inhabitant: InhabitantState,
        time_of_day_minutes: float,
    ) -> DecisionOutcome | None:
        """Handle survival needs and scheduled work/sleep without calling the LLM."""
        needs = inhabitant.needs
        is_night = time_of_day_minutes >= 1320.0 or time_of_day_minutes < 330.0
        is_work_hours = 540.0 <= time_of_day_minutes < 960.0

        if needs.energy < 20.0 or (is_night and needs.energy < 85.0):
            return DecisionOutcome(
                action="sleep",
                target_location=inhabitant.home_location,
                activity="Going home to sleep",
                reason="Low energy / nighttime rest",
                duration_minutes=120,
                source="routine",
            )

        if needs.hunger < 25.0:
            target = (
                "town_bakery"
                if inhabitant.financial_status >= 10.0 and not is_night
                else inhabitant.home_location
            )
            return DecisionOutcome(
                action="eat",
                target_location=target,
                activity="Getting something to eat",
                reason="Hunger is critically low",
                duration_minutes=45,
                source="routine",
            )

        if is_work_hours and needs.hunger >= 40.0 and needs.energy >= 35.0:
            if inhabitant.current_location != inhabitant.work_location:
                return DecisionOutcome(
                    action="work",
                    target_location=inhabitant.work_location,
                    activity=f"Going to work ({inhabitant.occupation})",
                    reason="Scheduled work hours",
                    duration_minutes=120,
                    source="routine",
                )

        return None

    @staticmethod
    def evaluate_fallback_choice(
        inhabitant: InhabitantState,
        locations: dict[str, LocationInfo],
    ) -> DecisionOutcome:
        """Deterministic fallback when LM Studio is offline or on cooldown."""
        needs = inhabitant.needs
        if needs.social < 55.0 and "town_square" in locations:
            return DecisionOutcome(
                action="socialize",
                target_location="town_square",
                activity="Visiting Town Square to socialize",
                reason="Wants company and conversation",
                duration_minutes=60,
                source="routine",
            )
        if needs.happiness < 65.0 and "park" in locations:
            return DecisionOutcome(
                action="relax",
                target_location="park",
                activity="Relaxing in Willow Park",
                reason="Unwinding outdoors to boost mood",
                duration_minutes=60,
                source="routine",
            )
        if inhabitant.financial_status >= 25.0 and "general_store" in locations and inhabitant.current_location != "general_store":
            return DecisionOutcome(
                action="shop",
                target_location="general_store",
                activity="Browsing General Store",
                reason="Checking supplies in town",
                duration_minutes=45,
                source="routine",
            )
        return DecisionOutcome(
            action="relax",
            target_location=inhabitant.home_location,
            activity="Resting at home",
            reason="Taking a quiet break",
            duration_minutes=60,
            source="routine",
        )

    async def decide_next_action(
        self,
        inhabitant: InhabitantState,
        locations: dict[str, LocationInfo],
        day: int,
        time_of_day_minutes: float,
        nearby_names: list[str],
        memory_context: str = "",
    ) -> DecisionOutcome:
        """Choose the next action using urgent rules first, then LLM (with cooldown & fallback)."""
        urgent = self.evaluate_urgent_routine(inhabitant, time_of_day_minutes)
        if urgent is not None:
            return urgent

        now = time.monotonic()
        cooldown_ready = (now - inhabitant.last_llm_decision_ts) >= self.llm_cooldown_seconds
        if not cooldown_ready:
            return self.evaluate_fallback_choice(inhabitant, locations)

        # Avoid queueing multiple LLM calls concurrently
        if self._llm_semaphore.locked():
            return self.evaluate_fallback_choice(inhabitant, locations)

        async with self._llm_semaphore:
            inhabitant.last_llm_decision_ts = time.monotonic()
            prompt = build_character_decision_prompt(
                inhabitant=inhabitant,
                locations=locations,
                day=day,
                time_of_day_minutes=time_of_day_minutes,
                nearby_names=nearby_names,
                memory_context=memory_context,
            )
            try:
                decision, _raw, _model_used, _latency = (
                    await self.llm_client.request_character_decision(
                        prompt=prompt,
                        temperature=0.7,
                        max_tokens=220,
                    )
                )
                return self._outcome_from_llm(decision, inhabitant, locations)
            except LLMClientError:
                return self.evaluate_fallback_choice(inhabitant, locations)

    def _outcome_from_llm(
        self,
        decision: CharacterDecision,
        inhabitant: InhabitantState,
        locations: dict[str, LocationInfo],
    ) -> DecisionOutcome:
        target_id = self.resolve_location_id(
            decision.target,
            locations,
            fallback_id=inhabitant.home_location,
        )
        loc_name = locations[target_id].name if target_id in locations else target_id
        activity_verb = {
            "travel": "Traveling to",
            "work": "Working at",
            "eat": "Eating at",
            "sleep": "Sleeping at",
            "socialize": "Socializing at",
            "relax": "Relaxing at",
            "shop": "Shopping at",
            "idle": "Spending time at",
        }.get(decision.action, "Heading to")

        return DecisionOutcome(
            action=decision.action,
            target_location=target_id,
            activity=f"{activity_verb} {loc_name}",
            reason=decision.reason,
            duration_minutes=max(15, min(240, decision.duration)),
            source="llm",
        )
