# Autonomous AI World

A fully visual, 3D autonomous AI town simulation game running locally on your computer using **Godot Engine 4.x**, **Python (FastAPI + Uvicorn + Pydantic)**, and **LM Studio**.

Inhabitants live in a persistent 3D town with their own personalities, interests, skills, goals, needs, and hybrid AI decision-making (combining conventional daily routines with local LLM reasoning).

---

## Architecture

- **Godot 4.x Client (`godot-game/`)**: Renders the 3D town, textured buildings, stylized characters, procedural walk/idle animations, `NavigationRegion3D` / `NavigationAgent3D` pathfinding, day/night lighting cycle, RTS-style camera controls, and the player HUD / Character Inspector / AI Status drawer.
- **Python Simulation Backend (`backend/`)**: Runs the authoritative world clock, needs decay/replenishment, hybrid `DecisionEngine`, WebSocket state synchronization, and `LLMClient` integration with LM Studio.
- **Local LLM Runtime (LM Studio)**: Provides reasoning for meaningful character decisions via its local OpenAI-compatible API (`http://127.0.0.1:1234/v1`) without hardcoding a specific model name.

---

## Project Structure

```text
autonomous-ai-world/
├── godot-game/
│   ├── project.godot
│   ├── scenes/Main.tscn
│   ├── scripts/
│   │   ├── BackendClient.gd          # Non-blocking HTTP + WebSocket client
│   │   ├── CameraController.gd       # Pan, orbit/rotate, zoom camera rig
│   │   └── ProceduralMaterials.gd    # Procedural FastNoiseLite albedo + normal maps
│   ├── environments/TownWorld.gd     # 3D town builder, navmesh bake, day/night cycle
│   ├── characters/Inhabitant.gd      # NavigationAgent3D rig, animations, role accessories
│   └── ui/WorldHUD.gd                # World clock, speed/pause, inspector, AI drawer
├── backend/
│   ├── main.py                       # FastAPI + Uvicorn entrypoint (127.0.0.1:8000)
│   ├── config.py                     # Environment variable settings
│   ├── api/routes.py                 # HTTP & WebSocket endpoints
│   ├── ai/
│   │   ├── llm_client.py             # Async LM Studio client & JSON decision validator
│   │   ├── decision_engine.py        # Hybrid priority routines + cooldown-gated LLM
│   │   └── prompts.py                # Character decision prompt builder
│   ├── characters/roster.py          # 8 town locations & 5 inhabitant profiles
│   ├── simulation/world_manager.py   # World clock, needs simulation, WS broadcasts
│   └── models/
│       ├── ai_models.py              # CharacterDecision, AIStatusResponse, AITest*
│       └── world_models.py           # CharacterNeeds, InhabitantState, WorldStateSnapshot
├── tests/
│   ├── test_llm_client.py
│   ├── test_world_api.py
│   └── test_decision_engine.py
├── requirements.txt
└── .env.example
```

---

## Running Locally

### 1. Start LM Studio & Load a Chat Model
```powershell
lms server start
lms load google/gemma-4-e4b
```

### 2. Start the Python Backend
```powershell
cd C:\Users\dania\.gemini\antigravity\scratch\autonomous-ai-world
.\.venv\Scripts\python.exe -m backend.main
```
The local API runs at `http://127.0.0.1:8000` (`GET /health`, `GET /ai/status`, `POST /ai/test`, `GET /world/state`, `POST /world/control`, `WebSocket /ws`).

### 3. Launch the Godot 4.x Client
Open `godot-game/project.godot` in Godot 4.3+ (tested on **Godot 4.8**) and press **F5**, or launch directly:
```powershell
& "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\GodotEngine.GodotEngine_Microsoft.Winget.Source_8wekyb3d8bbwe\Godot_v4.8-stable_win64.exe" --path "C:\Users\dania\.gemini\antigravity\scratch\autonomous-ai-world\godot-game"
```

### Camera & UI Controls
- **Pan**: `W A S D` or Arrow keys
- **Rotate / Orbit**: Right-click drag or `Q` / `E`
- **Zoom**: Mouse wheel
- **Inspect Inhabitant**: Left-click any character in 3D or select them from the left panel

### Running Tests
```powershell
.\.venv\Scripts\python.exe -m pytest -v
```

---

## Milestone Changelog

### Milestone 1: Connection
- Created modular `godot-game/`, `backend/`, `data/`, and `tests/` project structure.
- Implemented `backend/ai/llm_client.py` with async `httpx` requests, LM Studio server/model discovery (`/api/v0/models` with `/v1/models` fallback), configurable temperature/token limits, timeout/error tracking, and Pydantic `CharacterDecision` JSON validation.
- Added FastAPI endpoints (`/health`, `/ai/status`, `/ai/models`, `/ai/test`, `/ws`) and Godot `BackendClient.gd` + AI System Status UI.

### Milestone 2: Visual World
- Added `backend/models/world_models.py`, `backend/characters/roster.py`, and `backend/simulation/world_manager.py` with 8 named town locations and 5 inhabitants (`Elena`, `Marcus`, `Clara`, `Leo`, `Mira`).
- Built `TownWorld.gd` with `NavigationRegion3D` baking around building colliders, day/night directional & ambient lighting, and WebSocket position/state sync.
- Implemented `Inhabitant.gd` (`CharacterBody3D` + `NavigationAgent3D` + walk/idle animations + click selection) and `CameraController.gd`.
- Added `WorldHUD.gd` with World Clock, Pause/Resume, `1x`/`2x`/`4x` speed controls, Character Inspector, and collapsible AI System Status drawer.

### Milestone 3: Autonomous Characters
- Expanded character profiles with `interests`, `skills`, `short_term_goals`, `long_term_goals`, `financial_status`, and 0–100 `CharacterNeeds` (`hunger`, `energy`, `social`, `happiness`, `comfort`).
- Implemented `backend/ai/prompts.py` and `backend/ai/decision_engine.py`:
  - Priority routines handle urgent sleep, hunger, and scheduled work hours (`09:00`–`16:00`) without unnecessary LLM calls.
  - Free-time / meaningful choices use LM Studio asynchronously with a 45s per-character cooldown, `asyncio.Semaphore(1)` concurrency guard, and deterministic fallback if LM Studio is offline.
- Added continuous needs decay/replenishment, money updates, and periodic WebSocket `world_state` broadcasts in `WorldManager`.
- Updated `WorldHUD.gd` and `Main.tscn` with live `ProgressBar` meters for all 5 needs, goals, money, and decision reason/source (`[routine]` vs `[llm]`).

### Visual Enhancement: Textured 3D Buildings & Stylized Inhabitants
- Added `godot-game/scripts/ProceduralMaterials.gd` generating seamless `FastNoiseLite` albedo and normal-map textures for terrain, roads, stone, wood, stucco, brick, slate, and fabric.
- Upgraded all buildings in `TownWorld.gd` for instant visual recognition without labels:
  - **Town Bakery**: Brick oven chimney, red-and-white striped awning, display windows, and golden bread/croissant sign emblem.
  - **South Villa**: Two-story stucco villa with side wing, terracotta pitched roofs, balcony railing, and portico.
  - **North Cottage & East Residence**: Pitched gable roofs, chimneys, stone porches, fenced yards, and warm lit windows.
  - **Craftsman Workshop**: Stone walls, tall iron smokestack, wide double doors, outdoor anvil, and wooden crates.
  - **General Store**: False-front teal shopfront, awning, display windows, and goods crates outside.
  - **Town Square & Willow Park**: Multi-tiered fountain, dashed road markings, flowerbeds, layered trees, benches, and night-glowing streetlamps.
- Upgraded `Inhabitant.gd` with hair, eyes, belts, hands, shoes, and occupation accessories (baker hat/apron, blacksmith leather apron, gardener straw hat, shopkeeper vest, chronicler beret/satchel).

### Map Expansion, Scrollable Inspector & Fixes
- **Expanded 3D Map (`130 × 130`)** (`godot-game/environments/TownWorld.gd`, `backend/characters/roster.py`):
  - **City Center & Road Network**: Expanded main avenues, added neighborhood and service loop roads, and increased camera pan/zoom bounds (`-58..58`, max zoom `72`) in `CameraController.gd`.
  - **Northern 4-Lane Highway**: Dual carriageways, central median barrier, yellow/white lane markings, metal guardrails, and an avenue connection (ready for vehicles).
  - **Town Services**: Added **Police Station** (civic columns, blue roof light bar, patrol parking bay) and **Town Hospital** (multi-story white building, Red Cross facade/roof emblems, ambulance bay).
  - **Willow Lake**: Added sandy/stone shoreline, water basin with collision, and a wooden pier (`lake`).
  - **Expanded Neighborhood**: Added **West Bungalow**, **Maple House**, and **Oak Residence** along the neighborhood loop road (12 total locations).
- **Scrollable Character Inspector** (`godot-game/scenes/Main.tscn`, `godot-game/ui/WorldHUD.gd`):
  - Wrapped the left panel in a `ScrollContainer` for mouse-wheel scrolling and added **Interests**, **Skills**, **Short-term Goal**, and **Long-term Goal** fields.
- **Warning & Error Fixes**:
  - Fixed integer division warning in `WorldHUD.gd` and aligned `NavigationMesh` `cell_size`/`cell_height` (`0.25`) with `agent_radius`/`agent_height` in `TownWorld.gd` for 0-warning headless and editor runs.

### Milestone 4 (Part 1): Town Detail, Streetlights, Biomes & Walkways
- **Road-Clear Plots & Connecting Walkways** (`godot-game/environments/TownWorld.gd`, `backend/characters/roster.py`):
  - Repositioned **Town Bakery**, **Craftsman Workshop**, **General Store**, and residential plots so zero buildings overlap roads or paths.
  - Added stone walkways connecting every house, service, and shop directly to its adjacent street.
- **Detailed Streetlights**:
  - Upgraded `_create_lamppost()` with stepped stone bases, iron poles, cantilevered arms, lantern caps, glowing bulbs, and night-activated `OmniLight3D`s placed with varied, non-repetitive spacing along avenues, neighborhood streets, and lake paths.
- **Tree Biomes, Bushes & Grass**:
  - Added **Spruce / Pine** biome (3-tier stacked cones) in the northern outskirts, **Birch Grove** (white bark with dark bands) near Willow Lake and Willow Park, and **Oak** trees across the neighborhood.
  - Added flanking **bushes** around houses/services and 55+ **grass tufts** across open lawns.
- **Lively Town Props**:
  - Added Town Square zebra **crosswalks**, an **outdoor bakery cafe patio** (table + umbrella), and **mailboxes** beside house walkways.

### Milestone 4 (Part 2): 220×220 World, Branching Roads, Mall & Woodland Park
- **220×220 World & Irregular Branching Roads** (`godot-game/environments/TownWorld.gd`, `godot-game/scripts/CameraController.gd`):
  - Expanded terrain to `220 × 220` and camera bounds to `-100..100` (max zoom `110.0`, pan speed `32.0`).
  - Added branching district roads instead of a single hub: **North Highway Connector** (`x=-12`), **Mall Parkway & Mall East Bypass**, **West Suburban Branch & West Outskirt Lane**, and **South Woods Drive & Woodland Park Road**, with the 4-lane **Northern Highway** at `z=-80`.
- **Grandview Mall & Woodland Park** (`backend/characters/roster.py`, `godot-game/environments/TownWorld.gd`):
  - Added **Grandview Mall** (`shopping_mall`) with multi-wing atrium, skylight roof, colorful storefront signs, and paved parking lot with painted stalls.
  - Added **Woodland Park** (`woodland_park`) with irregular winding pathways, wooden gazebo, duck pond, flowerbeds, benches, and streetlights (14 total locations).
- **Dense, Organic Nature**:
  - Scattered 115+ biome-blended **Spruce/Pine, Birch, and Oak** trees, 65+ **bushes**, and 185+ **grass tufts** with road/building exclusion zones.

### Milestone 4 (Core): Memory, Relationships, Conversations & 30-Inhabitant Population
- **SQLite Memory & Relationship System** (`backend/database/db.py`, `backend/memory/memory_manager.py`, `backend/models/world_models.py`):
  - Added persistent SQLite storage (`data/worlds/world.db`) for `short_term`, `long_term` (importance ≥ 7), and `relationship` memories, directed `relationships` (affinity `-100..100`, familiarity `0..100`), and `world_events`, with deduplication.
  - Added `GET /world/events` and `GET /characters/{character_id}/memories` endpoints in `backend/api/routes.py`.
- **Autonomous Conversations & Memory-Influenced Decisions** (`backend/ai/conversation_engine.py`, `backend/ai/prompts.py`, `backend/simulation/world_manager.py`):
  - Co-located inhabitants hold autonomous conversations via LM Studio (with deterministic fallback), updating mutual memories, relationship affinity, and `social`/`happiness` needs, and broadcasting live `world_event` updates.
  - Injected recent memories and nearby relationship context into `DecisionEngine` prompts so past experiences influence future choices.
- **30 Inhabitants, Age Features & Anti-Stuck Fixes** (`backend/characters/roster.py`, `godot-game/characters/Inhabitant.gd`, `godot-game/ui/WorldHUD.gd`, `godot-game/scenes/Main.tscn`):
  - Expanded population from 5 to **30 diverse inhabitants** spanning children (9–12), teens (15–16), young/middle-aged adults (21–56), and seniors (64–76).
  - Added age-based physical features: height scaling (`0.68x`–`1.04x`), hair color progression (natural palette → salt-and-pepper graying at 45+ → silver/white at 60+), subtle senior stoop + walking cane (70+), and police/medical uniforms.
  - Fixed stuck navigation by moving all 14 location waypoints outside building colliders onto walkable entrances, separating character collision layers (`layer = 2`, `mask = 1`), increasing `NavigationAgent3D` arrival radius, and adding a `3.5s` stuck-recovery check.
  - Updated `Main.tscn` and `WorldHUD.gd` with **Relationships**, **Recent Memories**, and a live **Recent World Events** panel, plus optimized roster rendering for 30 characters.

### Milestone 4 (Polish): 25 Default Inhabitants, Working Teleport, Curved Roads & Street Details
- **Default 25-Inhabitant Roster with Kids** (`backend/characters/roster.py`):
  - Set default population to **25 inhabitants** (`character_001`–`character_025`), including **5 kids** (ages 6–11), teens (14–16), adults (21–52), and seniors (67–76).
- **Working Teleport & Reliable Go** (`backend/simulation/world_manager.py`, `backend/api/routes.py`, `godot-game/scripts/BackendClient.gd`, `godot-game/characters/Inhabitant.gd`, `godot-game/environments/TownWorld.gd`, `godot-game/ui/WorldHUD.gd`, `godot-game/scenes/Main.tscn`):
  - Added `POST /world/inhabitants/{id}/teleport`, WebSocket `teleport_inhabitant`, `Inhabitant.teleport_to()`, and a **Teleport** button next to **Go** in the Character Inspector.
  - Added HTTP fallback for **Go** and **Teleport** when WebSocket is disconnected.
- **Curved Wonky Roads & Street Details** (`godot-game/environments/TownWorld.gd`):
  - Added `_build_curved_road()` with raised stone sidewalks/curbs and dashed markings to replace rigid 90-degree district roads with curved, organic routes.
  - Added `_build_road_details()` placing **trash bins**, **trash bags & litter**, **fire hydrants**, **fire extinguishers**, **road signs**, and **storm drains** along the streets.

### Smooth `Curve3D` Roads, Aligned Plots & Dense Nature Swarm
- **Smooth Connected `Curve3D` Roads** (`godot-game/environments/TownWorld.gd`):
  - Replaced jagged road segments with `_build_smooth_road()` using Godot `Curve3D` spline interpolation and circular `CylinderMesh` joint caps on both asphalt and stone sidewalks for seamless, gap-free curves.
  - Connected all district loops end-to-end (**Northbound Highway Connector**, **Mall Parkway & East Bypass**, **West Suburban Loop**, and **South Woods & Woodland Park Loop**) with zero sudden dead-end openings.
- **Aligned Buildings & Waypoints** (`godot-game/environments/TownWorld.gd`, `backend/characters/roster.py`):
  - Aligned **West Bungalow**, **Maple House**, **Oak Residence**, and **Police Station** cleanly with adjacent roads and walkways, and updated `police_station` and `west_bungalow` entrance coordinates.
- **Expanded Nature Swarm**:
  - Increased foliage density to **170+ trees** (Spruce/Pine, Birch, Oak), **120+ bushes/shrubs**, and **250+ grass tufts** across the 220×220 world.

### Milestone 5 (Part 1): `1000×1000` Map, Realistic Roads, Crosswalk Routing & Vehicles
- **`1000×1000` World & Expanded Buildings** (`godot-game/environments/TownWorld.gd`, `godot-game/scripts/CameraController.gd`):
  - Expanded terrain to `1000 × 1000`, updated camera bounds (`-460..460`, max zoom `240.0`, pan speed `65.0`), and added `NavigationMesh.filter_baking_aabb` for fast baking.
  - Added **City Hall**, **Fire Station**, **Public Library**, **Sunset Apartments**, **Town School**, **Highway Gas Station**, **Pine Cottage**, and **Hillside Home** along a new **Civic Boulevard**, with zero road overlap.
  - Expanded countryside foliage to **320+ trees**, **165+ bushes**, and **300+ grass tufts**.
- **Realistic Roads, Bigger Walkways & Crosswalk-Enforced NPC Routing**:
  - Widened avenues (`6.0m` asphalt with white edge lines and yellow center lines), raised sidewalks (`2.2m` / `1.8m`), and connecting walkways (`2.4m`), plus extended the 4-lane **Northern Highway** to `960m` (`z = -110`).
  - Added `_add_road_nav_blocker()` between zebra crosswalks so `NavigationMesh` routes NPCs along sidewalks, walkways, and zebra crossings.
- **Three Economic-Class Vehicles** (`godot-game/scripts/Vehicle.gd`):
  - Added autonomous `Curve3D` vehicles with rotating wheels, simulation pause/speed sync, and night-activated headlights:
    - **SUV** (roof rack, bull bar, rear spare tire) on the Outer Arterial & Highway loop.
    - **Rich Luxury Sports Car** (metallic red, panoramic glass, rear spoiler, twin exhausts) on the City Center & Mall Parkway loop.
    - **Poor Beater Car** (faded paint, mismatched primer hood/door, rusty bumpers/rims) on the West Suburban & Neighborhood loop.

### Milestone 5 (Part 2): `2000×2000` Island World, Traffic Physics, Injury Drama, Districts, Mountains & Tunnels
- **`2000×2000` Ocean, `1250×1250` Main Island & Distant Islands** (`godot-game/environments/TownWorld.gd`, `godot-game/scripts/CameraController.gd`):
  - Replaced the square terrain with a `2000 × 2000` ocean base, a `1250 × 1250` organic multi-lobe main island with sandy beaches, and 5 distant islands visible across the water.
  - Added a circular camera boundary limit (`max_camera_radius = 640.0`, `max_zoom = 300.0`, `pan_speed = 75.0`).
- **Curved Highway, Tunnels, Hills & Mountains** (`godot-game/environments/TownWorld.gd`):
  - Replaced the straight highway with `_build_curved_highway()` winding across the island.
  - Added terraced green **hills/plateaus**, a snow-capped **mountain range** along the northern/eastern ridge, and **2 concrete road tunnels** with glowing orange interior lights.
- **Redesigned City Districts**:
  - **City Center**: Added 3 glass skyscrapers (**Apex Tower**, **Horizon Tower**, **Civic Spire**) around Town Square.
  - **Medium Residential & Business Ring**: Added **Sunset Apartments** (2 blocks), **Metro Tech Hub**, and **Commerce Plaza**.
  - **Three Separate Suburban Branch Roads (10 Houses)**: West cul-de-sac (4 houses), South cul-de-sac (3 houses), and Northeast cul-de-sac (3 houses).
  - **Industrial District**: Added **Steel Foundry** with twin smokestacks, **Warehouses A & B**, and shipping containers along an industrial access road.
- **Traffic Physics, CO₂ Exhaust, Obstacle Avoidance & Pedestrian Injury Drama** (`godot-game/scripts/Vehicle.gd`, `godot-game/characters/Inhabitant.gd`, `backend/api/routes.py`):
  - Upgraded `Vehicle.gd` with speed limits (`7.0`–`11.5`), acceleration/braking, brightening brake lights, **traffic congestion** queueing (`14m` sensor), `PhysicsRayQueryParameters3D` **static obstacle avoidance** (never clips buildings/poles), tight `0.06` curve tangents + dense road-line waypoints, and **CO₂ `CPUParticles3D` exhaust** scaled by vehicle class.
  - Added **pedestrian impact detection** (`pedestrian_injured`), visible **red injury wrap**, **45% limping speed**, dramatic floating reactions (`! INJURED !`, `"OMG! Are you okay?!"`), and backend hospital re-routing + **DRAMA** world events.








