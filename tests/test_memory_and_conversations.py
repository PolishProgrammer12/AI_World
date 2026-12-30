"""Tests for Milestone 4 SQLite memory, relationships, and conversations."""

from __future__ import annotations

from pathlib import Path
from unittest.mock import AsyncMock

import pytest
from fastapi.testclient import TestClient

from backend.ai.conversation_engine import ConversationEngine
from backend.ai.llm_client import LLMClient, LLMClientError
from backend.config import Settings
from backend.database.db import WorldDatabase
from backend.main import app
from backend.memory.memory_manager import MemoryManager
from backend.simulation.world_manager import WorldManager


def _test_settings(tmp_path: Path) -> Settings:
    return Settings(
        backend_host="127.0.0.1",
        backend_port=8000,
        lm_studio_base_url="http://127.0.0.1:1234/v1",
        lm_studio_model="",
        lm_studio_timeout_seconds=5.0,
        lm_studio_temperature=0.7,
        lm_studio_max_tokens=256,
        sqlite_db_path=tmp_path / "test_world.db",
    )


def test_memory_deduplication_and_categories(tmp_path: Path) -> None:
    db = WorldDatabase(tmp_path / "mem.db")
    mm = MemoryManager(db)

    mm.record_activity_memory("character_001", "Baked fresh sourdough", day=1, time_minutes=500.0, importance=8)
    mm.record_activity_memory("character_001", "Baked fresh sourdough", day=1, time_minutes=505.0, importance=8)

    short = db.get_memories("character_001", category="short_term")
    long = db.get_memories("character_001", category="long_term")
    assert len(short) == 1
    assert len(long) == 1


@pytest.mark.asyncio
async def test_conversation_engine_and_fallback(tmp_path: Path) -> None:
    llm = LLMClient(_test_settings(tmp_path))
    llm.chat_completion = AsyncMock(  # type: ignore[method-assign]
        return_value=(
            '{"summary": "Discussed bread recipes and town plans.", "affinity_delta": 8, "importance": 7}',
            "mock-model",
            12.0,
        )
    )
    conv_engine = ConversationEngine(llm)
    wm = WorldManager(
        memory_manager=MemoryManager(WorldDatabase(tmp_path / "conv.db")),
        conversation_engine=conv_engine,
    )
    elena = wm.inhabitants["character_001"]
    mira = wm.inhabitants["character_005"]

    res = await conv_engine.generate_conversation(elena, mira, "Town Square")
    assert res.source == "llm"
    assert res.affinity_delta == 8.0
    assert res.importance == 7

    # Offline fallback
    llm.chat_completion = AsyncMock(side_effect=LLMClientError("offline"))  # type: ignore[method-assign]
    fallback = await conv_engine.generate_conversation(elena, mira, "Town Square")
    assert fallback.source == "fallback"
    assert len(fallback.summary) > 5


@pytest.mark.asyncio
async def test_world_manager_conversation_updates_memories_and_needs(tmp_path: Path) -> None:
    llm = LLMClient(_test_settings(tmp_path))
    llm.chat_completion = AsyncMock(side_effect=LLMClientError("offline"))  # type: ignore[method-assign]
    mm = MemoryManager(WorldDatabase(tmp_path / "wm_conv.db"))
    wm = WorldManager(
        memory_manager=mm,
        conversation_engine=ConversationEngine(llm),
    )
    elena = wm.inhabitants["character_001"]
    marcus = wm.inhabitants["character_002"]
    elena.needs.social = 40.0
    marcus.needs.social = 40.0

    await wm._run_conversation("character_001", "character_002", "town_square", ("character_001", "character_002"))

    assert elena.needs.social > 40.0
    assert marcus.needs.social > 40.0
    assert len(elena.relationships) == 1
    assert elena.relationships[0].target_id == "character_002"
    assert len(mm.get_recent_events()) == 1


def test_memory_and_events_api_endpoints() -> None:
    with TestClient(app) as client:
        ev_resp = client.get("/world/events")
        assert ev_resp.status_code == 200
        assert "events" in ev_resp.json()

        mem_resp = client.get("/characters/character_001/memories")
        assert mem_resp.status_code == 200
        body = mem_resp.json()
        assert body["character_id"] == "character_001"
        assert "memories" in body
        assert "relationships" in body
