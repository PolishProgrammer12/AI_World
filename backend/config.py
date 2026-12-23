"""Application configuration loaded from environment variables."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv

PROJECT_ROOT = Path(__file__).resolve().parent.parent
load_dotenv(PROJECT_ROOT / ".env")


@dataclass(frozen=True)
class Settings:
    """Immutable runtime settings for the Autonomous AI World backend."""

    backend_host: str
    backend_port: int
    lm_studio_base_url: str
    lm_studio_model: str
    lm_studio_timeout_seconds: float
    lm_studio_temperature: float
    lm_studio_max_tokens: int
    sqlite_db_path: Path

    @classmethod
    def from_env(cls) -> "Settings":
        """Load settings from environment variables with safe local defaults."""
        raw_db_path = os.getenv("SQLITE_DB_PATH", "data/worlds/world.db")
        db_path = Path(raw_db_path)
        if not db_path.is_absolute():
            db_path = PROJECT_ROOT / db_path

        return cls(
            backend_host=os.getenv("BACKEND_HOST", "127.0.0.1"),
            backend_port=int(os.getenv("BACKEND_PORT", "8000")),
            lm_studio_base_url=os.getenv(
                "LM_STUDIO_BASE_URL", "http://127.0.0.1:1234/v1"
            ).rstrip("/"),
            lm_studio_model=os.getenv("LM_STUDIO_MODEL", "").strip(),
            lm_studio_timeout_seconds=float(
                os.getenv("LM_STUDIO_TIMEOUT_SECONDS", "30.0")
            ),
            lm_studio_temperature=float(os.getenv("LM_STUDIO_TEMPERATURE", "0.7")),
            lm_studio_max_tokens=int(os.getenv("LM_STUDIO_MAX_TOKENS", "512")),
            sqlite_db_path=db_path,
        )


settings = Settings.from_env()
