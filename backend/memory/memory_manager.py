"""Memory and relationship manager backed by SQLite."""

from __future__ import annotations

from backend.database.db import WorldDatabase
from backend.models.world_models import (
    InhabitantState,
    MemoryEntry,
    RelationshipInfo,
    WorldEventInfo,
)


class MemoryManager:
    """Manages short-term, long-term, and relationship memories for all inhabitants."""

    def __init__(self, db: WorldDatabase | None = None) -> None:
        self.db = db or WorldDatabase()

    def record_activity_memory(
        self,
        character_id: str,
        summary: str,
        day: int,
        time_minutes: float,
        location_id: str | None = None,
        importance: int = 4,
    ) -> None:
        """Store a short-term memory (and long-term if importance >= 7)."""
        self.db.add_memory(
            character_id=character_id,
            category="short_term",
            summary=summary,
            day=day,
            time_minutes=time_minutes,
            location_id=location_id,
            importance=importance,
        )
        if importance >= 7:
            self.db.add_memory(
                character_id=character_id,
                category="long_term",
                summary=summary,
                day=day,
                time_minutes=time_minutes,
                location_id=location_id,
                importance=importance,
            )

    def record_interaction(
        self,
        char_a: InhabitantState,
        char_b: InhabitantState,
        location_id: str,
        summary: str,
        affinity_delta: float,
        importance: int,
        day: int,
        time_minutes: float,
    ) -> None:
        """Record mutual short-term, relationship, and optional long-term memories."""
        for speaker, listener in ((char_a, char_b), (char_b, char_a)):
            self.db.add_memory(
                character_id=speaker.id,
                category="short_term",
                summary=f"Met {listener.name} at {location_id}: {summary}",
                day=day,
                time_minutes=time_minutes,
                related_character_id=listener.id,
                location_id=location_id,
                importance=importance,
            )
            self.db.add_memory(
                character_id=speaker.id,
                category="relationship",
                summary=f"With {listener.name}: {summary}",
                day=day,
                time_minutes=time_minutes,
                related_character_id=listener.id,
                location_id=location_id,
                importance=importance,
            )
            if importance >= 7:
                self.db.add_memory(
                    character_id=speaker.id,
                    category="long_term",
                    summary=f"Memorable talk with {listener.name}: {summary}",
                    day=day,
                    time_minutes=time_minutes,
                    related_character_id=listener.id,
                    location_id=location_id,
                    importance=importance,
                )

            self.db.upsert_relationship(
                character_id=speaker.id,
                target_id=listener.id,
                target_name=listener.name,
                affinity_delta=affinity_delta,
                familiarity_delta=6.0,
                summary=summary,
                day=day,
            )

        self.sync_character_state(char_a)
        self.sync_character_state(char_b)

    def sync_character_state(self, inhabitant: InhabitantState) -> None:
        """Populate an InhabitantState with its latest persisted memories and relationships."""
        raw_memories = self.db.get_memories(inhabitant.id, limit=8)
        inhabitant.memories = [MemoryEntry(**m) for m in raw_memories]
        raw_rels = self.db.get_relationships(inhabitant.id)
        inhabitant.relationships = [RelationshipInfo(**r) for r in raw_rels]

    def get_prompt_context(
        self,
        inhabitant: InhabitantState,
        nearby_ids: list[str] | None = None,
    ) -> str:
        """Build a concise memory & relationship summary for LLM prompts."""
        lines: list[str] = []
        recent = self.db.get_memories(inhabitant.id, limit=4)
        if recent:
            mem_str = "; ".join(str(m["summary"]) for m in recent)
            lines.append(f"Recent memories: {mem_str}")

        rels = self.db.get_relationships(inhabitant.id)
        if rels:
            if nearby_ids:
                prioritized = [r for r in rels if r["target_id"] in nearby_ids] + [
                    r for r in rels if r["target_id"] not in nearby_ids
                ]
            else:
                prioritized = rels
            rel_str = "; ".join(
                f"{r['target_name']} (affinity {r['affinity']:.0f}, last: {r['summary']})"
                for r in prioritized[:3]
            )
            lines.append(f"Relationships: {rel_str}")

        return "\n".join(lines)

    def log_event(
        self,
        day: int,
        time_minutes: float,
        event_type: str,
        description: str,
    ) -> WorldEventInfo:
        """Persist and return a world event."""
        raw = self.db.add_world_event(day, time_minutes, event_type, description)
        return WorldEventInfo(**raw)

    def get_recent_events(self, limit: int = 12) -> list[WorldEventInfo]:
        """Return newest world events."""
        return [WorldEventInfo(**e) for e in self.db.get_recent_events(limit=limit)]
