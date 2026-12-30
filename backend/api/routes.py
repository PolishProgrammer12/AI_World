"""HTTP and WebSocket endpoints for Godot and monitoring."""

from __future__ import annotations

import json
from typing import Any

from fastapi import APIRouter, Depends, HTTPException, Request, WebSocket, WebSocketDisconnect

from backend.ai.llm_client import LLMClient, LLMClientError
from backend.models.ai_models import AIStatusResponse, AITestRequest, AITestResponse
from backend.models.world_models import (
    InhabitantState,
    MoveInhabitantRequest,
    Vec3,
    WorldControlRequest,
    WorldStateSnapshot,
)
from backend.simulation.world_manager import WorldManager

router = APIRouter()


def get_llm_client(request: Request) -> LLMClient:
    """Retrieve the shared LLMClient instance from FastAPI app state."""
    return request.app.state.llm_client


def get_world_manager(request: Request) -> WorldManager:
    """Retrieve the shared WorldManager instance from FastAPI app state."""
    return request.app.state.world_manager


@router.get("/health")
async def health_check(
    llm_client: LLMClient = Depends(get_llm_client),
    world_manager: WorldManager = Depends(get_world_manager),
) -> dict[str, Any]:
    """Quick health check for backend and LM Studio reachability."""
    status = await llm_client.get_status(
        active_inhabitants=len(world_manager.inhabitants)
    )
    return {
        "status": "ok",
        "backend": "online",
        "lm_studio_connected": status.lm_studio_connected,
        "model_loaded": status.model_loaded,
        "loaded_model": status.loaded_model,
        "active_inhabitants": len(world_manager.inhabitants),
    }


@router.get("/ai/status", response_model=AIStatusResponse)
async def ai_status(
    llm_client: LLMClient = Depends(get_llm_client),
    world_manager: WorldManager = Depends(get_world_manager),
) -> AIStatusResponse:
    """Return full AI system status for Godot's status panel."""
    return await llm_client.get_status(
        active_inhabitants=len(world_manager.inhabitants)
    )


@router.get("/ai/models")
async def list_ai_models(
    llm_client: LLMClient = Depends(get_llm_client),
) -> dict[str, Any]:
    """List models discovered on the local LM Studio server."""
    running, models = await llm_client.list_models()
    return {
        "lm_studio_connected": running,
        "models": [model.model_dump() for model in models],
    }


@router.post("/ai/test", response_model=AITestResponse)
async def test_ai_connection(
    payload: AITestRequest,
    llm_client: LLMClient = Depends(get_llm_client),
) -> AITestResponse:
    """Run an end-to-end test request from Godot -> Python -> LM Studio."""
    try:
        if payload.expect_decision_json:
            decision, raw, model_used, latency_ms = (
                await llm_client.request_character_decision(
                    prompt=payload.prompt,
                    model=payload.model,
                    temperature=payload.temperature,
                    max_tokens=payload.max_tokens,
                )
            )
            return AITestResponse(
                success=True,
                model_used=model_used,
                raw_response=raw,
                validated_decision=decision,
                latency_ms=latency_ms,
            )

        raw, model_used, latency_ms = await llm_client.chat_completion(
            messages=[{"role": "user", "content": payload.prompt}],
            model=payload.model,
            temperature=payload.temperature,
            max_tokens=payload.max_tokens,
        )
        return AITestResponse(
            success=True,
            model_used=model_used,
            raw_response=raw,
            validated_decision=None,
            latency_ms=latency_ms,
        )
    except LLMClientError as exc:
        return AITestResponse(success=False, error=str(exc))


@router.get("/world/state", response_model=WorldStateSnapshot)
async def get_world_state(
    world_manager: WorldManager = Depends(get_world_manager),
) -> WorldStateSnapshot:
    """Return the current world clock, locations, and inhabitant states."""
    return world_manager.get_snapshot()


@router.get("/world/events")
async def get_world_events(
    world_manager: WorldManager = Depends(get_world_manager),
) -> dict[str, Any]:
    """Return recent world events and conversations."""
    return {
        "events": [
            e.model_dump() for e in world_manager.memory_manager.get_recent_events(limit=20)
        ]
    }


@router.get("/characters/{character_id}/memories")
async def get_character_memories(
    character_id: str,
    world_manager: WorldManager = Depends(get_world_manager),
) -> dict[str, Any]:
    """Return persisted memories and relationships for an inhabitant."""
    if character_id not in world_manager.inhabitants:
        raise HTTPException(status_code=404, detail="Unknown character_id.")
    inhabitant = world_manager.inhabitants[character_id]
    world_manager.memory_manager.sync_character_state(inhabitant)
    return {
        "character_id": character_id,
        "memories": [m.model_dump() for m in inhabitant.memories],
        "relationships": [r.model_dump() for r in inhabitant.relationships],
    }


@router.post("/world/control", response_model=WorldStateSnapshot)
async def control_world(
    payload: WorldControlRequest,
    world_manager: WorldManager = Depends(get_world_manager),
) -> WorldStateSnapshot:
    """Pause/resume the simulation or update simulation speed."""
    return world_manager.set_control(
        paused=payload.paused,
        speed_multiplier=payload.speed_multiplier,
    )


@router.post("/world/inhabitants/{character_id}/move", response_model=InhabitantState)
async def move_inhabitant(
    character_id: str,
    payload: MoveInhabitantRequest,
    world_manager: WorldManager = Depends(get_world_manager),
) -> InhabitantState:
    """Assign a new destination to an inhabitant."""
    updated = world_manager.move_inhabitant(
        character_id=character_id,
        target_location=payload.target_location,
        activity=payload.activity,
    )
    if updated is None:
        raise HTTPException(
            status_code=404,
            detail="Unknown character_id or target_location.",
        )
    await world_manager._broadcast_json(
        {"type": "inhabitant_updated", "data": updated.model_dump()}
    )
    return updated


@router.post("/world/inhabitants/{character_id}/teleport", response_model=InhabitantState)
async def teleport_inhabitant(
    character_id: str,
    payload: MoveInhabitantRequest,
    world_manager: WorldManager = Depends(get_world_manager),
) -> InhabitantState:
    """Immediately teleport an inhabitant to a target location."""
    updated = world_manager.teleport_inhabitant(
        character_id=character_id,
        target_location=payload.target_location,
    )
    if updated is None:
        raise HTTPException(
            status_code=404,
            detail="Unknown character_id or target_location.",
        )
    await world_manager._broadcast_json(
        {"type": "inhabitant_teleported", "data": updated.model_dump()}
    )
    return updated


@router.websocket("/ws")
async def simulation_websocket(websocket: WebSocket) -> None:
    """Real-time WebSocket channel between Godot and the Python backend."""
    await websocket.accept()
    llm_client: LLMClient = websocket.app.state.llm_client
    world_manager: WorldManager = websocket.app.state.world_manager
    world_manager.register_ws(websocket)

    try:
        status = await llm_client.get_status(
            active_inhabitants=len(world_manager.inhabitants)
        )
        await websocket.send_json({"type": "welcome", "data": status.model_dump()})
        await websocket.send_json(
            {"type": "world_state", "data": world_manager.get_snapshot().model_dump()}
        )

        while True:
            raw_message = await websocket.receive_text()
            try:
                msg = json.loads(raw_message)
            except json.JSONDecodeError:
                await websocket.send_json(
                    {"type": "error", "message": "Invalid JSON payload."}
                )
                continue

            msg_type = msg.get("type")
            if msg_type == "ping":
                await websocket.send_json({"type": "pong"})
            elif msg_type == "get_status":
                current_status = await llm_client.get_status(
                    active_inhabitants=len(world_manager.inhabitants)
                )
                await websocket.send_json(
                    {"type": "ai_status", "data": current_status.model_dump()}
                )
            elif msg_type == "get_world_state":
                await websocket.send_json(
                    {
                        "type": "world_state",
                        "data": world_manager.get_snapshot().model_dump(),
                    }
                )
            elif msg_type == "world_control":
                snapshot = world_manager.set_control(
                    paused=msg.get("paused"),
                    speed_multiplier=msg.get("speed_multiplier"),
                )
                await websocket.send_json(
                    {"type": "world_state", "data": snapshot.model_dump()}
                )
            elif msg_type == "move_inhabitant":
                updated = world_manager.move_inhabitant(
                    character_id=str(msg.get("character_id", "")),
                    target_location=str(msg.get("target_location", "")),
                    activity=msg.get("activity"),
                )
                if updated is not None:
                    await websocket.send_json(
                        {"type": "inhabitant_updated", "data": updated.model_dump()}
                    )
            elif msg_type == "teleport_inhabitant":
                updated = world_manager.teleport_inhabitant(
                    character_id=str(msg.get("character_id", "")),
                    target_location=str(msg.get("target_location", "")),
                )
                if updated is not None:
                    await websocket.send_json(
                        {"type": "inhabitant_teleported", "data": updated.model_dump()}
                    )
            elif msg_type == "pedestrian_injured":
                char_id = str(msg.get("character_id", ""))
                vehicle = str(msg.get("vehicle", "Vehicle"))
                inhabitant = world_manager.inhabitants.get(char_id)
                if inhabitant is not None:
                    inhabitant.needs.comfort = max(0.0, round(inhabitant.needs.comfort - 35.0, 1))
                    inhabitant.needs.happiness = max(0.0, round(inhabitant.needs.happiness - 25.0, 1))
                    inhabitant.current_action = "travel"
                    inhabitant.target_location = "hospital"
                    inhabitant.current_activity = "Limping to Town Hospital"
                    inhabitant.decision_reason = f"Injured by {vehicle}"
                    inhabitant.decision_source = "event"
                    inhabitant.busy_until_minute = world_manager.time_of_day_minutes + 30.0
                    world_manager.memory_manager.record_activity_memory(
                        character_id=char_id,
                        summary=f"Was hit by a {vehicle} and had to go to Town Hospital!",
                        day=world_manager.day,
                        time_minutes=world_manager.time_of_day_minutes,
                        location_id=inhabitant.current_location,
                        importance=9,
                    )
                    world_manager.memory_manager.sync_character_state(inhabitant)
                    event = world_manager.memory_manager.log_event(
                        day=world_manager.day,
                        time_minutes=world_manager.time_of_day_minutes,
                        event_type="accident",
                        description=f"DRAMA: {inhabitant.name} was hit by a {vehicle} and is heading to Town Hospital!",
                    )
                    await world_manager._broadcast_json({"type": "world_event", "data": event.model_dump()})
                    await world_manager._broadcast_json({"type": "inhabitant_updated", "data": inhabitant.model_dump()})
            elif msg_type == "inhabitant_sync":
                pos = msg.get("position") or {}
                updated = world_manager.update_inhabitant_position(
                    character_id=str(msg.get("character_id", "")),
                    position=Vec3(
                        x=float(pos.get("x", 0.0)),
                        y=float(pos.get("y", 0.0)),
                        z=float(pos.get("z", 0.0)),
                    ),
                    arrived=bool(msg.get("arrived", False)),
                )
                if updated is not None and msg.get("arrived", False):
                    await websocket.send_json(
                        {"type": "inhabitant_updated", "data": updated.model_dump()}
                    )
            elif msg_type == "test_ai":
                prompt = str(
                    msg.get(
                        "prompt",
                        "Decide what character_001 should do next when feeling hungry.",
                    )
                )
                try:
                    decision, raw, model_used, latency_ms = (
                        await llm_client.request_character_decision(prompt=prompt)
                    )
                    await websocket.send_json(
                        {
                            "type": "ai_test_result",
                            "data": AITestResponse(
                                success=True,
                                model_used=model_used,
                                raw_response=raw,
                                validated_decision=decision,
                                latency_ms=latency_ms,
                            ).model_dump(),
                        }
                    )
                except LLMClientError as exc:
                    await websocket.send_json(
                        {
                            "type": "ai_test_result",
                            "data": AITestResponse(
                                success=False, error=str(exc)
                            ).model_dump(),
                        }
                    )
            else:
                await websocket.send_json(
                    {"type": "error", "message": f"Unknown message type: {msg_type}"}
                )
    except WebSocketDisconnect:
        world_manager.unregister_ws(websocket)
        return
