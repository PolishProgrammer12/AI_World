"""FastAPI application entrypoint for the Autonomous AI World backend."""

from __future__ import annotations

from contextlib import asynccontextmanager
from typing import AsyncIterator

import uvicorn
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from backend.ai.llm_client import LLMClient
from backend.api.routes import router
from backend.config import settings
from backend.simulation.world_manager import WorldManager


@asynccontextmanager
async def lifespan(app: FastAPI) -> AsyncIterator[None]:
    """Manage startup and shutdown of shared backend services."""
    llm_client = LLMClient(settings)
    world_manager = WorldManager()
    await llm_client.start()
    world_manager.start()
    app.state.llm_client = llm_client
    app.state.world_manager = world_manager
    try:
        yield
    finally:
        await world_manager.stop()
        await llm_client.close()


app = FastAPI(
    title="Autonomous AI World Backend",
    version="0.2.0",
    description="Local simulation and LM Studio orchestration backend for Godot 4.",
    lifespan=lifespan,
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=[
        "http://127.0.0.1",
        "http://localhost",
        f"http://127.0.0.1:{settings.backend_port}",
        f"http://localhost:{settings.backend_port}",
    ],
    allow_methods=["GET", "POST"],
    allow_headers=["Content-Type"],
)

app.include_router(router)


if __name__ == "__main__":
    uvicorn.run(
        "backend.main:app",
        host=settings.backend_host,
        port=settings.backend_port,
        reload=False,
    )
