"""Tests for Milestone 3 needs simulation and hybrid DecisionEngine."""

from __future__ import annotations

from pathlib import Path
from unittest.mock import AsyncMock

import pytest

from backend.ai.decision_engine import DecisionEngine
from backend.ai.llm_client import LLMClient, LLMClientError
from backend.characters.roster import create_default_locations, create_test_inhabitants
from backend.config import Settings
from backend.models.ai_models import CharacterDecision
from backend.simulation.world_manager import WorldManager


def _test_settings() -> Settings:
    return Settings(
        backend_host="127.0.0.1",
        backend_port=8000,
        lm_studio_base_url="http://127.0.0.1:1234/v1",
        lm_studio_model="",
        lm_studio_timeout_seconds=5.0,
        lm_studio_temperature=0.7,
        lm_studio_max_tokens=256,
        sqlite_db_path=Path("data/worlds/test.db"),
    )


def test_urgent_routine_sleep_and_hunger_priority() -> None:
    char = create_test_inhabitants()[0]
    char.needs.energy = 12.0
    outcome = DecisionEngine.evaluate_urgent_routine(char, time_of_day_minutes=700.0)
    assert outcome is not None
    assert outcome.action == "sleep"
    assert outcome.target_location == char.home_location

    char.needs.energy = 80.0
    char.needs.hunger = 18.0
    outcome_eat = DecisionEngine.evaluate_urgent_routine(char, time_of_day_minutes=700.0)
    assert outcome_eat is not None
    assert outcome_eat.action == "eat"
    assert outcome_eat.target_location == "town_bakery"


@pytest.mark.asyncio
async def test_decision_engine_uses_llm_and_enforces_cooldown() -> None:
    locations = {loc.id: loc for loc in create_default_locations()}
    char = create_test_inhabitants()[0]
    char.current_location = char.work_location
    char.needs.hunger = 75.0
    char.needs.energy = 85.0
    char.last_llm_decision_ts = -100.0  # Ready immediately

    llm = LLMClient(_test_settings())
    llm.request_character_decision = AsyncMock(  # type: ignore[method-assign]
        return_value=(
            CharacterDecision(
                character_id=char.id,
                action="relax",
                target="Willow Park",
                reason="Taking a break in the sun",
                duration=45,
            ),
            "{}",
            "mock-model",
            15.0,
        )
    )

    engine = DecisionEngine(llm_client=llm, llm_cooldown_seconds=60.0)
    outcome1 = await engine.decide_next_action(
        inhabitant=char,
        locations=locations,
        day=1,
        time_of_day_minutes=1020.0,  # 17:00 free time
        nearby_names=["Leo"],
    )
    assert outcome1.source == "llm"
    assert outcome1.target_location == "park"
    assert outcome1.action == "relax"

    # Immediate second call should hit cooldown and use routine fallback
    outcome2 = await engine.decide_next_action(
        inhabitant=char,
        locations=locations,
        day=1,
        time_of_day_minutes=1030.0,
        nearby_names=[],
    )
    assert outcome2.source == "routine"
    assert llm.request_character_decision.call_count == 1


@pytest.mark.asyncio
async def test_decision_engine_falls_back_when_llm_fails() -> None:
    locations = {loc.id: loc for loc in create_default_locations()}
    char = create_test_inhabitants()[1]
    char.last_llm_decision_ts = -100.0

    llm = LLMClient(_test_settings())
    llm.request_character_decision = AsyncMock(  # type: ignore[method-assign]
        side_effect=LLMClientError("LM Studio offline")
    )

    engine = DecisionEngine(llm_client=llm, llm_cooldown_seconds=30.0)
    outcome = await engine.decide_next_action(
        inhabitant=char,
        locations=locations,
        day=1,
        time_of_day_minutes=1050.0,
        nearby_names=[],
    )
    assert outcome.source == "routine"
    assert outcome.target_location in locations


def test_world_manager_updates_needs_and_money() -> None:
    wm = WorldManager()
    elena = wm.inhabitants["character_001"]
    elena.current_location = elena.work_location
    elena.target_location = elena.work_location
    elena.current_action = "work"
    start_money = elena.financial_status
    start_hunger = elena.needs.hunger

    wm._update_all_needs(delta_minutes=20.0)

    assert elena.financial_status > start_money
    assert elena.needs.hunger < start_hunger
