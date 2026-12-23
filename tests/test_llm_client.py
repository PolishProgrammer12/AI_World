"""Unit and API tests for llm_client.py and Milestone 1 FastAPI routes."""

from __future__ import annotations

import json
from pathlib import Path
from unittest.mock import AsyncMock

import httpx
import pytest
from fastapi.testclient import TestClient

from backend.ai.llm_client import LLMClient, LLMClientError
from backend.config import Settings
from backend.main import app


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


def test_extract_json_object_handles_fences_and_think_tags() -> None:
    raw = (
        "<think>Let me decide...</think>\n"
        "```json\n"
        '{"character_id": "character_001", "action": "eat", '
        '"target": "bakery", "reason": "Hungry", "duration": 30}\n'
        "```"
    )
    parsed = LLMClient.extract_json_object(raw)
    assert parsed["character_id"] == "character_001"
    assert parsed["action"] == "eat"
    assert parsed["duration"] == 30


def test_extract_json_object_raises_on_invalid_output() -> None:
    with pytest.raises(LLMClientError):
        LLMClient.extract_json_object("No JSON here at all.")


@pytest.mark.asyncio
async def test_request_character_decision_validates_schema() -> None:
    client = LLMClient(_test_settings())
    valid_json = json.dumps(
        {
            "character_id": "character_001",
            "action": "travel",
            "target": "workplace",
            "reason": "Needs to earn money",
            "duration": 120,
        }
    )
    client.chat_completion = AsyncMock(  # type: ignore[method-assign]
        return_value=(valid_json, "mock-model", 42.5)
    )

    decision, raw, model_used, latency = await client.request_character_decision(
        "Decide next action"
    )
    assert decision.character_id == "character_001"
    assert decision.action == "travel"
    assert decision.target == "workplace"
    assert decision.duration == 120
    assert model_used == "mock-model"
    assert latency == 42.5
    assert raw == valid_json


@pytest.mark.asyncio
async def test_request_character_decision_rejects_disallowed_action() -> None:
    client = LLMClient(_test_settings())
    bad_json = json.dumps(
        {
            "character_id": "character_001",
            "action": "drop_database",
            "target": "sqlite",
            "reason": "Invalid action",
            "duration": 60,
        }
    )
    client.chat_completion = AsyncMock(  # type: ignore[method-assign]
        return_value=(bad_json, "mock-model", 10.0)
    )

    with pytest.raises(LLMClientError):
        await client.request_character_decision("Decide next action")
    assert len(client.recent_errors) == 1


@pytest.mark.asyncio
async def test_offline_server_returns_disconnected_status() -> None:
    def _offline_handler(request: httpx.Request) -> httpx.Response:
        raise httpx.ConnectError("Connection refused", request=request)

    client = LLMClient(_test_settings())
    client._client = httpx.AsyncClient(transport=httpx.MockTransport(_offline_handler))

    status = await client.get_status()
    await client.close()

    assert status.backend_status == "online"
    assert status.lm_studio_connected is False
    assert status.model_loaded is False
    assert status.loaded_model is None


def test_fastapi_health_and_status_endpoints() -> None:
    with TestClient(app) as test_client:
        health_resp = test_client.get("/health")
        assert health_resp.status_code == 200
        assert health_resp.json()["backend"] == "online"

        status_resp = test_client.get("/ai/status")
        assert status_resp.status_code == 200
        body = status_resp.json()
        assert "lm_studio_connected" in body
        assert "model_loaded" in body
        assert "ai_request_count" in body
