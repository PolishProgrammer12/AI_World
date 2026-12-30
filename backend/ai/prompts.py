"""Prompt builders for autonomous character decisions."""

from __future__ import annotations

from backend.models.world_models import InhabitantState, LocationInfo


def format_clock(time_of_day_minutes: float) -> str:
    """Format in-game minutes [0, 1440) as HH:MM."""
    total = int(time_of_day_minutes) % 1440
    return f"{total // 60:02d}:{total % 60:02d}"


def build_character_decision_prompt(
    inhabitant: InhabitantState,
    locations: dict[str, LocationInfo],
    day: int,
    time_of_day_minutes: float,
    nearby_names: list[str],
    memory_context: str = "",
) -> str:
    """Build a compact, structured prompt for an inhabitant's next meaningful decision."""
    loc_list = ", ".join(f"{loc.id} ({loc.name})" for loc in locations.values())
    needs = inhabitant.needs
    nearby_str = ", ".join(nearby_names) if nearby_names else "nobody nearby"
    goals_str = "; ".join(inhabitant.short_term_goals) or "enjoy the day"
    mem_block = f"{memory_context}\n" if memory_context else ""

    return (
        f"Day {day}, Time {format_clock(time_of_day_minutes)}.\n"
        f"Character: {inhabitant.id} | Name: {inhabitant.name}, Age {inhabitant.age}, "
        f"Occupation: {inhabitant.occupation}\n"
        f"Personality: {inhabitant.personality}\n"
        f"Interests: {', '.join(inhabitant.interests)}\n"
        f"Short-term goals: {goals_str}\n"
        f"Money: ${inhabitant.financial_status:.0f}\n"
        f"Needs (0-100): hunger={needs.hunger:.0f}, energy={needs.energy:.0f}, "
        f"social={needs.social:.0f}, happiness={needs.happiness:.0f}, comfort={needs.comfort:.0f}\n"
        f"Current location: {inhabitant.current_location} | Home: {inhabitant.home_location} | "
        f"Work: {inhabitant.work_location}\n"
        f"Nearby inhabitants: {nearby_str}\n"
        f"{mem_block}"
        f"Valid target locations: {loc_list}\n\n"
        f"Choose the most fitting next action for {inhabitant.name}. "
        f"Use one of the exact location IDs above as 'target', set 'character_id' to '{inhabitant.id}', "
        f"and set 'duration' in in-game minutes (15 to 180)."
    )
