"""Pydantic schemas for AI status, test prompts, and validated character decisions."""

from __future__ import annotations

from typing import Literal
from pydantic import BaseModel, Field


AllowedAction = Literal[
    "travel",
    "work",
    "eat",
    "sleep",
    "socialize",
    "relax",
    "shop",
    "idle",
]


class CharacterDecision(BaseModel):
    """Validated structured decision returned by the local LLM."""

    character_id: str = Field(..., min_length=1, max_length=64)
    action: AllowedAction
    target: str = Field(..., min_length=1, max_length=128)
    reason: str = Field(..., min_length=1, max_length=500)
    duration: int = Field(..., ge=5, le=1440)


class ModelInfo(BaseModel):
    """Metadata for a model discovered in LM Studio."""

    id: str
    type: str = "unknown"
    state: str = "unknown"
    arch: str | None = None
    quantization: str | None = None


class AIStatusResponse(BaseModel):
    """Health and diagnostic status for the backend and LM Studio."""

    backend_status: str = "online"
    lm_studio_connected: bool
    lm_studio_url: str
    model_loaded: bool
    loaded_model: str | None = None
    available_models: list[ModelInfo] = Field(default_factory=list)
    active_inhabitants: int = 0
    ai_request_count: int = 0
    recent_errors: list[str] = Field(default_factory=list)
    message: str


class AITestRequest(BaseModel):
    """Request payload for testing Godot -> Python -> LM Studio round-trip."""

    prompt: str = Field(
        default=(
            "Respond with a valid JSON character decision for character_001 "
            "who is hungry and near the town bakery."
        ),
        min_length=1,
        max_length=2000,
    )
    model: str | None = None
    temperature: float | None = Field(default=None, ge=0.0, le=2.0)
    max_tokens: int | None = Field(default=None, ge=16, le=4096)
    expect_decision_json: bool = True


class AITestResponse(BaseModel):
    """Response payload returned to Godot after querying LM Studio."""

    success: bool
    model_used: str | None = None
    raw_response: str | None = None
    validated_decision: CharacterDecision | None = None
    latency_ms: float | None = None
    error: str | None = None
