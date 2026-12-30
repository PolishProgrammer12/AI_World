"""Tests for Milestone 2 world state, controls, and inhabitant roster endpoints."""

from __future__ import annotations

from fastapi.testclient import TestClient

from backend.main import app


def test_world_state_has_locations_and_five_inhabitants() -> None:
    with TestClient(app) as client:
        resp = client.get("/world/state")
        assert resp.status_code == 200
        data = resp.json()
        assert data["day"] >= 1
        assert len(data["locations"]) == 14
        assert len(data["inhabitants"]) == 25


def test_world_control_pause_and_speed() -> None:
    with TestClient(app) as client:
        resp = client.post(
            "/world/control",
            json={"paused": True, "speed_multiplier": 4.0},
        )
        assert resp.status_code == 200
        data = resp.json()
        assert data["paused"] is True
        assert data["speed_multiplier"] == 4.0


def test_move_inhabitant_valid_and_invalid() -> None:
    with TestClient(app) as client:
        ok_resp = client.post(
            "/world/inhabitants/character_001/move",
            json={"target_location": "park", "activity": "Strolling to park"},
        )
        assert ok_resp.status_code == 200
        assert ok_resp.json()["target_location"] == "park"

        bad_resp = client.post(
            "/world/inhabitants/unknown_char/move",
            json={"target_location": "park"},
        )
        assert bad_resp.status_code == 404


def test_teleport_inhabitant_updates_location_and_position() -> None:
    with TestClient(app) as client:
        resp = client.post(
            "/world/inhabitants/character_006/teleport",
            json={"target_location": "shopping_mall"},
        )
        assert resp.status_code == 200
        body = resp.json()
        assert body["current_location"] == "shopping_mall"
        assert body["target_location"] == "shopping_mall"
        assert body["position"]["x"] == 64.0
