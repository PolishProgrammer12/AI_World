"""Asynchronous client for LM Studio's local OpenAI-compatible API."""

from __future__ import annotations

import json
import re
import time
from collections import deque
from typing import Any

import httpx
from pydantic import ValidationError

from backend.config import Settings, settings
from backend.models.ai_models import (
    AIStatusResponse,
    CharacterDecision,
    ModelInfo,
)

_JSON_FENCE_RE = re.compile(r"```(?:json)?\s*(\{.*?\})\s*```", re.DOTALL)
_THINK_BLOCK_RE = re.compile(r"<think>.*?</think>", re.DOTALL)


class LLMClientError(Exception):
    """Raised when an LM Studio request or response validation fails."""


class LLMClient:
    """Manages asynchronous communication with a local LM Studio server."""

    def __init__(self, config: Settings = settings) -> None:
        self.config = config
        self._base_v1_url = config.lm_studio_base_url.rstrip("/")
        self._server_root_url = (
            self._base_v1_url[:-3]
            if self._base_v1_url.endswith("/v1")
            else self._base_v1_url
        )
        self._request_count = 0
        self._recent_errors: deque[str] = deque(maxlen=10)
        self._client: httpx.AsyncClient | None = None

    async def start(self) -> None:
        """Initialize the shared async HTTP client."""
        if self._client is None:
            self._client = httpx.AsyncClient(
                timeout=httpx.Timeout(self.config.lm_studio_timeout_seconds)
            )

    async def close(self) -> None:
        """Close the shared async HTTP client."""
        if self._client is not None:
            await self._client.aclose()
            self._client = None

    def _get_client(self) -> httpx.AsyncClient:
        if self._client is None:
            self._client = httpx.AsyncClient(
                timeout=httpx.Timeout(self.config.lm_studio_timeout_seconds)
            )
        return self._client

    def _record_error(self, message: str) -> None:
        self._recent_errors.appendleft(message)

    @property
    def request_count(self) -> int:
        """Total number of chat completion requests attempted."""
        return self._request_count

    @property
    def recent_errors(self) -> list[str]:
        """Most recent LM Studio errors (newest first)."""
        return list(self._recent_errors)

    async def is_server_running(self) -> bool:
        """Return True if LM Studio's local API responds."""
        client = self._get_client()
        try:
            response = await client.get(f"{self._base_v1_url}/models", timeout=3.0)
            return response.status_code == 200
        except httpx.HTTPError:
            return False

    async def list_models(self) -> tuple[bool, list[ModelInfo]]:
        """Check server availability and retrieve available models with load state."""
        client = self._get_client()

        # Prefer LM Studio's /api/v0/models because it reports loaded vs not-loaded state.
        try:
            v0_resp = await client.get(
                f"{self._server_root_url}/api/v0/models", timeout=4.0
            )
            if v0_resp.status_code == 200:
                payload = v0_resp.json()
                models = [
                    ModelInfo(
                        id=item["id"],
                        type=item.get("type", "unknown"),
                        state=item.get("state", "unknown"),
                        arch=item.get("arch"),
                        quantization=item.get("quantization"),
                    )
                    for item in payload.get("data", [])
                    if isinstance(item, dict) and "id" in item
                ]
                return True, models
        except (httpx.HTTPError, ValueError):
            pass

        # Fallback to standard OpenAI-compatible /v1/models
        try:
            v1_resp = await client.get(f"{self._base_v1_url}/models", timeout=4.0)
            if v1_resp.status_code != 200:
                self._record_error(
                    f"LM Studio /v1/models returned HTTP {v1_resp.status_code}"
                )
                return False, []
            payload = v1_resp.json()
            models = [
                ModelInfo(
                    id=item["id"],
                    type="llm",
                    state="available",
                )
                for item in payload.get("data", [])
                if isinstance(item, dict) and "id" in item
            ]
            return True, models
        except httpx.HTTPError as exc:
            self._record_error(f"LM Studio connection error: {exc}")
            return False, []
        except ValueError as exc:
            self._record_error(f"Invalid JSON from LM Studio /v1/models: {exc}")
            return False, []

    async def get_loaded_model(self) -> str | None:
        """Return the active loaded chat model ID, or None if no model is loaded."""
        running, models = await self.list_models()
        if not running:
            return None

        chat_models = [m for m in models if m.type != "embeddings"]
        loaded = [m for m in chat_models if m.state == "loaded"]

        if self.config.lm_studio_model:
            for model in loaded:
                if model.id == self.config.lm_studio_model:
                    return model.id
            # If /v1/models fallback didn't report load state, honor configured model
            for model in chat_models:
                if (
                    model.id == self.config.lm_studio_model
                    and model.state == "available"
                ):
                    return model.id
            return None

        if loaded:
            return loaded[0].id

        # Only /v1/models fallback reports "available" without load state
        available = [m for m in chat_models if m.state == "available"]
        return available[0].id if available else None

    async def get_status(self, active_inhabitants: int = 0) -> AIStatusResponse:
        """Build a full diagnostic status snapshot for the UI and health checks."""
        running, models = await self.list_models()
        if not running:
            return AIStatusResponse(
                backend_status="online",
                lm_studio_connected=False,
                lm_studio_url=self._base_v1_url,
                model_loaded=False,
                loaded_model=None,
                available_models=[],
                active_inhabitants=active_inhabitants,
                ai_request_count=self._request_count,
                recent_errors=self.recent_errors,
                message=(
                    "LM Studio server is not reachable. Start LM Studio and enable "
                    "the local server on port 1234."
                ),
            )

        chat_models = [m for m in models if m.type != "embeddings"]
        loaded = [m for m in chat_models if m.state == "loaded"]

        selected_model: str | None = None
        if self.config.lm_studio_model:
            if any(m.id == self.config.lm_studio_model for m in loaded):
                selected_model = self.config.lm_studio_model
        elif loaded:
            selected_model = loaded[0].id

        if selected_model is None:
            return AIStatusResponse(
                backend_status="online",
                lm_studio_connected=True,
                lm_studio_url=self._base_v1_url,
                model_loaded=False,
                loaded_model=None,
                available_models=models,
                active_inhabitants=active_inhabitants,
                ai_request_count=self._request_count,
                recent_errors=self.recent_errors,
                message=(
                    "LM Studio is running, but no chat model is currently loaded. "
                    "Load a model in LM Studio or run: lms load <model>"
                ),
            )

        return AIStatusResponse(
            backend_status="online",
            lm_studio_connected=True,
            lm_studio_url=self._base_v1_url,
            model_loaded=True,
            loaded_model=selected_model,
            available_models=models,
            active_inhabitants=active_inhabitants,
            ai_request_count=self._request_count,
            recent_errors=self.recent_errors,
            message=f"Connected to LM Studio with model '{selected_model}'.",
        )

    async def chat_completion(
        self,
        messages: list[dict[str, str]],
        model: str | None = None,
        temperature: float | None = None,
        max_tokens: int | None = None,
    ) -> tuple[str, str, float]:
        """Send an async chat completion request and return (content, model_used, latency_ms)."""
        target_model = model or self.config.lm_studio_model or await self.get_loaded_model()
        if not target_model:
            err = "No model is loaded in LM Studio. Load a model before sending requests."
            self._record_error(err)
            raise LLMClientError(err)

        payload: dict[str, Any] = {
            "model": target_model,
            "messages": messages,
            "temperature": (
                self.config.lm_studio_temperature
                if temperature is None
                else temperature
            ),
            "max_tokens": (
                self.config.lm_studio_max_tokens if max_tokens is None else max_tokens
            ),
        }

        client = self._get_client()
        self._request_count += 1
        started = time.perf_counter()

        try:
            response = await client.post(
                f"{self._base_v1_url}/chat/completions",
                json=payload,
            )
        except httpx.TimeoutException as exc:
            err = f"LM Studio request timed out after {self.config.lm_studio_timeout_seconds}s: {exc}"
            self._record_error(err)
            raise LLMClientError(err) from exc
        except httpx.HTTPError as exc:
            err = f"LM Studio connection error: {exc}"
            self._record_error(err)
            raise LLMClientError(err) from exc

        latency_ms = round((time.perf_counter() - started) * 1000.0, 2)

        if response.status_code != 200:
            detail = response.text[:300]
            err = f"LM Studio returned HTTP {response.status_code}: {detail}"
            self._record_error(err)
            raise LLMClientError(err)

        try:
            data = response.json()
            choices = data.get("choices") or []
            if not choices:
                raise ValueError("Missing 'choices' in completion response.")
            content = choices[0]["message"]["content"]
            if not isinstance(content, str) or not content.strip():
                raise ValueError("Empty completion content.")
            model_used = str(data.get("model") or target_model)
            return content.strip(), model_used, latency_ms
        except (KeyError, IndexError, TypeError, ValueError) as exc:
            err = f"Invalid chat completion payload from LM Studio: {exc}"
            self._record_error(err)
            raise LLMClientError(err) from exc

    @staticmethod
    def extract_json_object(raw_text: str) -> dict[str, Any]:
        """Extract a JSON object from raw LLM output, stripping think tags or code fences."""
        cleaned = _THINK_BLOCK_RE.sub("", raw_text).strip()

        fence_match = _JSON_FENCE_RE.search(cleaned)
        if fence_match:
            cleaned = fence_match.group(1).strip()

        try:
            parsed = json.loads(cleaned)
        except json.JSONDecodeError:
            start = cleaned.find("{")
            end = cleaned.rfind("}")
            if start == -1 or end == -1 or end <= start:
                raise LLMClientError(
                    f"LLM response did not contain a valid JSON object: {raw_text[:200]}"
                )
            try:
                parsed = json.loads(cleaned[start : end + 1])
            except json.JSONDecodeError as exc:
                raise LLMClientError(f"Failed to parse LLM JSON: {exc}") from exc

        if not isinstance(parsed, dict):
            raise LLMClientError("Expected a JSON object from LLM response.")
        return parsed

    async def request_character_decision(
        self,
        prompt: str,
        model: str | None = None,
        temperature: float | None = None,
        max_tokens: int | None = None,
    ) -> tuple[CharacterDecision, str, str, float]:
        """Request and validate a structured CharacterDecision from the LLM."""
        system_prompt = (
            "You are the AI decision module for an autonomous 3D town simulation. "
            "Respond ONLY with a single valid JSON object (no markdown, no extra text) "
            "matching this exact schema:\n"
            '{"character_id": "string", "action": "travel|work|eat|sleep|socialize|relax|shop|idle", '
            '"target": "string", "reason": "string", "duration": integer_5_to_1440}'
        )
        raw, model_used, latency_ms = await self.chat_completion(
            messages=[
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": prompt},
            ],
            model=model,
            temperature=temperature,
            max_tokens=max_tokens,
        )

        try:
            parsed = self.extract_json_object(raw)
            decision = CharacterDecision.model_validate(parsed)
        except ValidationError as exc:
            err = f"LLM decision failed schema validation: {exc}"
            self._record_error(err)
            raise LLMClientError(err) from exc
        except LLMClientError as exc:
            self._record_error(str(exc))
            raise

        return decision, raw, model_used, latency_ms
