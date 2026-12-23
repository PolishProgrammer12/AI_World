extends Control

## Minimal Milestone 1 UI displaying backend + LM Studio status and testing LLM round-trips.

const BackendClientScript = preload("res://scripts/BackendClient.gd")

@export var backend_client_path: NodePath

var _backend: BackendClientScript

@onready var _backend_label: Label = %BackendStatusValue
@onready var _ws_label: Label = %WebSocketStatusValue
@onready var _lm_label: Label = %LMStudioStatusValue
@onready var _model_label: Label = %LoadedModelValue
@onready var _inhabitants_label: Label = %InhabitantsValue
@onready var _requests_label: Label = %RequestsValue
@onready var _errors_label: Label = %ErrorsValue
@onready var _prompt_input: TextEdit = %PromptInput
@onready var _response_output: TextEdit = %ResponseOutput
@onready var _send_button: Button = %SendTestButton
@onready var _refresh_button: Button = %RefreshButton


func _ready() -> void:
	_backend = get_node(backend_client_path) as BackendClientScript
	_backend.status_received.connect(_on_status_received)
	_backend.test_response_received.connect(_on_test_response_received)
	_backend.websocket_state_changed.connect(_on_ws_state_changed)
	_backend.request_failed.connect(_on_request_failed)

	_refresh_button.pressed.connect(_on_refresh_pressed)
	_send_button.pressed.connect(_on_send_pressed)

	_prompt_input.text = (
		"Decide the next action for character_001 (Elena, baker), who has low hunger (25/100) " +
		"and is currently standing in the town square."
	)


func _on_refresh_pressed() -> void:
	_backend.connect_websocket()
	_backend.fetch_ai_status()


func _on_send_pressed() -> void:
	var prompt := _prompt_input.text.strip_edges()
	if prompt.is_empty():
		_response_output.text = "Please enter a prompt first."
		return
	_send_button.disabled = true
	_response_output.text = "Sending request to Python backend -> LM Studio..."
	_backend.send_ai_test(prompt, true)


func _on_ws_state_changed(connected: bool) -> void:
	_ws_label.text = "Connected" if connected else "Disconnected"
	_ws_label.modulate = Color(0.45, 0.95, 0.55) if connected else Color(0.95, 0.45, 0.45)


func _on_status_received(data: Dictionary) -> void:
	var backend_ok: bool = str(data.get("backend_status", "")) == "online"
	_backend_label.text = "Online" if backend_ok else "Offline"
	_backend_label.modulate = Color(0.45, 0.95, 0.55) if backend_ok else Color(0.95, 0.45, 0.45)

	var lm_ok: bool = bool(data.get("lm_studio_connected", false))
	_lm_label.text = "Connected" if lm_ok else "Disconnected"
	_lm_label.modulate = Color(0.45, 0.95, 0.55) if lm_ok else Color(0.95, 0.45, 0.45)

	var model_loaded: bool = bool(data.get("model_loaded", false))
	var loaded_model: Variant = data.get("loaded_model", null)
	if model_loaded and loaded_model != null:
		_model_label.text = str(loaded_model)
		_model_label.modulate = Color(0.45, 0.95, 0.55)
	else:
		_model_label.text = "None loaded"
		_model_label.modulate = Color(0.95, 0.8, 0.35)

	_inhabitants_label.text = str(data.get("active_inhabitants", 0))
	_requests_label.text = str(data.get("ai_request_count", 0))

	var errors: Variant = data.get("recent_errors", [])
	if errors is Array and errors.size() > 0:
		_errors_label.text = str(errors[0])
		_errors_label.modulate = Color(0.95, 0.45, 0.45)
	else:
		_errors_label.text = "None"
		_errors_label.modulate = Color(0.75, 0.8, 0.85)


func _on_test_response_received(data: Dictionary) -> void:
	_send_button.disabled = false
	_backend.fetch_ai_status()

	if not bool(data.get("success", false)):
		_response_output.text = "ERROR:\n" + str(data.get("error", "Unknown error"))
		return

	var lines: PackedStringArray = [
		"SUCCESS",
		"Model: %s" % str(data.get("model_used", "unknown")),
		"Latency: %s ms" % str(data.get("latency_ms", "?")),
		"",
		"Validated Decision JSON:",
		JSON.stringify(data.get("validated_decision", {}), "  "),
		"",
		"Raw LLM Output:",
		str(data.get("raw_response", "")),
	]
	_response_output.text = "\n".join(lines)


func _on_request_failed(error_message: String) -> void:
	_send_button.disabled = false
	_backend_label.text = "Offline / Error"
	_backend_label.modulate = Color(0.95, 0.45, 0.45)
	_errors_label.text = error_message
	_errors_label.modulate = Color(0.95, 0.45, 0.45)
	_response_output.text = "Connection error:\n" + error_message
