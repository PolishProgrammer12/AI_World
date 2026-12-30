"""SQLite persistence for memories, relationships, and world events."""

from __future__ import annotations

import sqlite3
from pathlib import Path

from backend.config import settings


class WorldDatabase:
    """Lightweight synchronous SQLite wrapper for Milestone 4 memory & relationship persistence."""

    def __init__(self, db_path: Path | None = None) -> None:
        self.db_path = db_path or settings.sqlite_db_path
        self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._init_schema()

    def _connect(self) -> sqlite3.Connection:
        conn = sqlite3.connect(self.db_path)
        conn.row_factory = sqlite3.Row
        return conn

    def _init_schema(self) -> None:
        with self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS memories (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    character_id TEXT NOT NULL,
                    category TEXT NOT NULL,
                    summary TEXT NOT NULL,
                    related_character_id TEXT,
                    location_id TEXT,
                    importance INTEGER NOT NULL DEFAULT 5,
                    day INTEGER NOT NULL,
                    time_minutes REAL NOT NULL
                );

                CREATE INDEX IF NOT EXISTS idx_memories_char_cat
                ON memories (character_id, category, id DESC);

                CREATE TABLE IF NOT EXISTS relationships (
                    character_id TEXT NOT NULL,
                    target_id TEXT NOT NULL,
                    target_name TEXT NOT NULL,
                    affinity REAL NOT NULL DEFAULT 0.0,
                    familiarity REAL NOT NULL DEFAULT 0.0,
                    summary TEXT NOT NULL DEFAULT '',
                    last_day INTEGER NOT NULL DEFAULT 1,
                    PRIMARY KEY (character_id, target_id)
                );

                CREATE TABLE IF NOT EXISTS world_events (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    day INTEGER NOT NULL,
                    time_minutes REAL NOT NULL,
                    event_type TEXT NOT NULL,
                    description TEXT NOT NULL
                );
                """
            )

    def add_memory(
        self,
        character_id: str,
        category: str,
        summary: str,
        day: int,
        time_minutes: float,
        related_character_id: str | None = None,
        location_id: str | None = None,
        importance: int = 5,
    ) -> bool:
        """Insert a memory unless an identical recent summary already exists."""
        normalized = summary.strip()
        if not normalized:
            return False

        with self._connect() as conn:
            recent = conn.execute(
                """
                SELECT summary FROM memories
                WHERE character_id = ? AND category = ?
                ORDER BY id DESC LIMIT 5
                """,
                (character_id, category),
            ).fetchall()
            if any(row["summary"].strip().lower() == normalized.lower() for row in recent):
                return False

            conn.execute(
                """
                INSERT INTO memories
                (character_id, category, summary, related_character_id, location_id, importance, day, time_minutes)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    character_id,
                    category,
                    normalized,
                    related_character_id,
                    location_id,
                    max(1, min(10, importance)),
                    day,
                    time_minutes,
                ),
            )
            return True

    def get_memories(
        self,
        character_id: str,
        category: str | None = None,
        limit: int = 10,
    ) -> list[dict[str, object]]:
        """Retrieve recent memories for a character."""
        with self._connect() as conn:
            if category:
                rows = conn.execute(
                    """
                    SELECT category, summary, related_character_id, location_id, importance, day, time_minutes
                    FROM memories
                    WHERE character_id = ? AND category = ?
                    ORDER BY id DESC LIMIT ?
                    """,
                    (character_id, category, limit),
                ).fetchall()
            else:
                rows = conn.execute(
                    """
                    SELECT category, summary, related_character_id, location_id, importance, day, time_minutes
                    FROM memories
                    WHERE character_id = ?
                    ORDER BY id DESC LIMIT ?
                    """,
                    (character_id, limit),
                ).fetchall()
            return [dict(r) for r in rows]

    def upsert_relationship(
        self,
        character_id: str,
        target_id: str,
        target_name: str,
        affinity_delta: float,
        familiarity_delta: float,
        summary: str,
        day: int,
    ) -> dict[str, object]:
        """Create or update a directed relationship record."""
        with self._connect() as conn:
            row = conn.execute(
                """
                SELECT affinity, familiarity FROM relationships
                WHERE character_id = ? AND target_id = ?
                """,
                (character_id, target_id),
            ).fetchone()

            cur_aff = float(row["affinity"]) if row else 10.0
            cur_fam = float(row["familiarity"]) if row else 5.0
            new_aff = max(-100.0, min(100.0, round(cur_aff + affinity_delta, 1)))
            new_fam = max(0.0, min(100.0, round(cur_fam + familiarity_delta, 1)))

            conn.execute(
                """
                INSERT INTO relationships
                (character_id, target_id, target_name, affinity, familiarity, summary, last_day)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(character_id, target_id) DO UPDATE SET
                    target_name = excluded.target_name,
                    affinity = excluded.affinity,
                    familiarity = excluded.familiarity,
                    summary = excluded.summary,
                    last_day = excluded.last_day
                """,
                (character_id, target_id, target_name, new_aff, new_fam, summary, day),
            )
            return {
                "target_id": target_id,
                "target_name": target_name,
                "affinity": new_aff,
                "familiarity": new_fam,
                "summary": summary,
                "last_day": day,
            }

    def get_relationships(self, character_id: str) -> list[dict[str, object]]:
        """Return all relationships for a character sorted by familiarity."""
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT target_id, target_name, affinity, familiarity, summary, last_day
                FROM relationships
                WHERE character_id = ?
                ORDER BY familiarity DESC, affinity DESC
                """,
                (character_id,),
            ).fetchall()
            return [dict(r) for r in rows]

    def add_world_event(
        self,
        day: int,
        time_minutes: float,
        event_type: str,
        description: str,
    ) -> dict[str, object]:
        """Log a world event for the UI event feed."""
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO world_events (day, time_minutes, event_type, description)
                VALUES (?, ?, ?, ?)
                """,
                (day, time_minutes, event_type, description),
            )
        return {
            "day": day,
            "time_minutes": round(time_minutes, 1),
            "event_type": event_type,
            "description": description,
        }

    def get_recent_events(self, limit: int = 15) -> list[dict[str, object]]:
        """Return newest world events first."""
        with self._connect() as conn:
            rows = conn.execute(
                """
                SELECT day, time_minutes, event_type, description
                FROM world_events
                ORDER BY id DESC LIMIT ?
                """,
                (limit,),
            ).fetchall()
            return [dict(r) for r in rows]
