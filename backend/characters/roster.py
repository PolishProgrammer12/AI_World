"""Town locations and initial five test inhabitants for Milestone 2."""

from __future__ import annotations

from backend.models.world_models import InhabitantState, LocationInfo, Vec3


def create_default_locations() -> list[LocationInfo]:
    """Return the town's buildings, shops, and public spaces."""
    return [
        LocationInfo(
            id="town_square",
            name="Town Square",
            category="public",
            position=Vec3(x=0.0, y=0.0, z=0.0),
        ),
        LocationInfo(
            id="house_north",
            name="North Cottage",
            category="house",
            position=Vec3(x=-14.0, y=0.0, z=-14.0),
        ),
        LocationInfo(
            id="house_east",
            name="East Residence",
            category="house",
            position=Vec3(x=16.0, y=0.0, z=-12.0),
        ),
        LocationInfo(
            id="house_south",
            name="South Villa",
            category="house",
            position=Vec3(x=-14.0, y=0.0, z=14.0),
        ),
        LocationInfo(
            id="town_bakery",
            name="Town Bakery",
            category="workplace",
            position=Vec3(x=-14.0, y=0.0, z=0.0),
        ),
        LocationInfo(
            id="workshop",
            name="Craftsman Workshop",
            category="workplace",
            position=Vec3(x=16.0, y=0.0, z=2.0),
        ),
        LocationInfo(
            id="general_store",
            name="General Store",
            category="shop",
            position=Vec3(x=2.0, y=0.0, z=-15.0),
        ),
        LocationInfo(
            id="park",
            name="Willow Park",
            category="park",
            position=Vec3(x=14.0, y=0.0, z=15.0),
        ),
    ]


def create_test_inhabitants() -> list[InhabitantState]:
    """Return the five initial test inhabitants for Milestone 2."""
    return [
        InhabitantState(
            id="character_001",
            name="Elena",
            age=28,
            occupation="Baker",
            personality="Warm, industrious, early riser",
            home_location="house_north",
            work_location="town_bakery",
            current_location="town_square",
            current_activity="Walking to the bakery",
            target_location="town_bakery",
            position=Vec3(x=-3.0, y=0.0, z=-2.0),
            color_hex="#f4a261",
        ),
        InhabitantState(
            id="character_002",
            name="Marcus",
            age=35,
            occupation="Blacksmith",
            personality="Stoic, reliable, practical",
            home_location="house_east",
            work_location="workshop",
            current_location="house_east",
            current_activity="Heading to the workshop",
            target_location="workshop",
            position=Vec3(x=13.0, y=0.0, z=-9.0),
            color_hex="#e76f51",
        ),
        InhabitantState(
            id="character_003",
            name="Clara",
            age=31,
            occupation="Shopkeeper",
            personality="Sociable, organized, observant",
            home_location="house_south",
            work_location="general_store",
            current_location="house_south",
            current_activity="Walking to the general store",
            target_location="general_store",
            position=Vec3(x=-10.0, y=0.0, z=11.0),
            color_hex="#2a9d8f",
        ),
        InhabitantState(
            id="character_004",
            name="Leo",
            age=24,
            occupation="Gardener",
            personality="Gentle, curious, nature-loving",
            home_location="house_north",
            work_location="park",
            current_location="town_square",
            current_activity="Strolling toward Willow Park",
            target_location="park",
            position=Vec3(x=3.0, y=0.0, z=3.0),
            color_hex="#8ab17d",
        ),
        InhabitantState(
            id="character_005",
            name="Mira",
            age=29,
            occupation="Town Chronicler",
            personality="Thoughtful, analytical, friendly",
            home_location="house_east",
            work_location="town_square",
            current_location="general_store",
            current_activity="Visiting the town square",
            target_location="town_square",
            position=Vec3(x=2.0, y=0.0, z=-11.0),
            color_hex="#6c8cff",
        ),
    ]
