"""Generates brief conversations between co-located inhabitants using LM Studio or fallback."""

from __future__ import annotations

import asyncio
from dataclasses import dataclass

from pydantic import BaseModel, Field

from backend.ai.llm_client import LLMClient, LLMClientError
from backend.models.world_models import InhabitantState


class _ConversationPayload(BaseModel):
    summary: str = Field(..., min_length=4, max_length=220)
    affinity_delta: float = Field(default=5.0, ge=-15.0, le=20.0)
    importance: int = Field(default=5, ge=1, le=10)


@dataclass
class ConversationResult:
    """Validated outcome of a conversation between two inhabitants."""

    summary: str
    affinity_delta: float
    importance: int
    source: str  # "llm" | "fallback"


class ConversationEngine:
    """Handles autonomous character-to-character interactions."""

    def __init__(self, llm_client: LLMClient) -> None:
        self.llm_client = llm_client
        self._lock = asyncio.Semaphore(1)

    async def generate_conversation(
        self,
        char_a: InhabitantState,
        char_b: InhabitantState,
        location_name: str,
        relationship_hint: str = "",
    ) -> ConversationResult:
        """Generate a concise interaction summary and affinity change."""
        if self._lock.locked():
            return self._fallback_conversation(char_a, char_b, location_name)

        async with self._lock:
            system_prompt = (
                "You simulate a brief conversation between two town inhabitants. "
                "Respond ONLY with a single JSON object matching:\n"
                '{"summary": "one concise sentence describing what they talked about", '
                '"affinity_delta": number_between_-10_and_15, '
                '"importance": integer_1_to_10}'
            )
            user_prompt = (
                f"Location: {location_name}\n"
                f"Person A: {char_a.name} ({char_a.occupation}, {char_a.personality}; "
                f"interests: {', '.join(char_a.interests)})\n"
                f"Person B: {char_b.name} ({char_b.occupation}, {char_b.personality}; "
                f"interests: {', '.join(char_b.interests)})\n"
                f"Past context: {relationship_hint or 'First recent chat today.'}"
            )
            try:
                raw, _model, _lat = await self.llm_client.chat_completion(
                    messages=[
                        {"role": "system", "content": system_prompt},
                        {"role": "user", "content": user_prompt},
                    ],
                    temperature=0.75,
                    max_tokens=140,
                )
                parsed = LLMClient.extract_json_object(raw)
                payload = _ConversationPayload.model_validate(parsed)
                return ConversationResult(
                    summary=payload.summary.strip(),
                    affinity_delta=payload.affinity_delta,
                    importance=payload.importance,
                    source="llm",
                )
            except (LLMClientError, Exception):
                return self._fallback_conversation(char_a, char_b, location_name)

    @staticmethod
    def _fallback_conversation(
        char_a: InhabitantState,
        char_b: InhabitantState,
        location_name: str,
    ) -> ConversationResult:
        shared = set(char_a.interests) & set(char_b.interests)
        if shared:
            topic = next(iter(shared))
            summary = f"Chatted warmly about {topic} at {location_name}."
            delta = 7.0
        else:
            summary = f"Exchanged friendly greetings and town news at {location_name}."
            delta = 4.0
        return ConversationResult(
            summary=summary,
            affinity_delta=delta,
            importance=5,
            source="fallback",
        )
