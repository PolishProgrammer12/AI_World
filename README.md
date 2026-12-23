# Autonomous AI World

A local, 3D autonomous AI world simulation built with **Godot Engine 4.x**, **Python (FastAPI + Uvicorn + Pydantic)**, and **LM Studio**.

## Current Status: Milestone 1 (Connection)

- Modular directory structure created.
- Python FastAPI backend (`127.0.0.1:8000`) with `backend/ai/llm_client.py` for async LM Studio integration.
- Health, AI status, model discovery, `/ai/test`, and `/ws` WebSocket endpoints.
- Godot 4.x project (`godot-game/`) with `BackendClient.gd` and `ConnectionPanel.gd` UI.

## Running Milestone 1

### 1. Start LM Studio & Load a Model
1. Start the local server:
   ```powershell
   lms server start
   ```
2. Load one of your local chat models (for example `google/gemma-4-e4b` or `qwen/qwen3.5-9b`):
   ```powershell
   lms load google/gemma-4-e4b
   ```

### 2. Start the Python Backend
```powershell
cd C:\Users\dania\.gemini\antigravity\scratch\autonomous-ai-world
.\.venv\Scripts\python.exe -m backend.main
```
The API runs locally at `http://127.0.0.1:8000`.

### 3. Open and Run the Godot Client
1. Install **Godot Engine 4.3+** (standard GDScript build) from https://godotengine.org/download/windows/ or via `winget install GodotEngine.GodotEngine`.
2. Open Godot and import `godot-game/project.godot`.
3. Press **F5** to run `scenes/Main.tscn` and click **Send Test Request to Local LLM**.
