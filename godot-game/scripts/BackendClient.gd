extends Node
class_name BackendClient

## Non-blocking HTTP + WebSocket client for communicating with the Python FastAPI backend.

signal status_received(status_data: Dictionary)
signal test_response_received(response_data: Dictionary)
signal world_state_received(world_data: Dictionary)
signal inhabitant_updated(inhabitant_data: Dictionary)
signal inhabitant_teleported(inhabitant_data: Dictionary)
signal world_event_received(event_data: Dictionary)
signal websocket_state_changed(connected: bool)
signal request_failed(error_message: String)

@export var backend_http_url: String = "http://127.0.0.1:8000"
@export var backend_ws_url: String = "ws://127.0.0.1:8000/ws"

var _status_http: HTTPRequest
var _test_http: HTTPRequest
var _world_http: HTTPRequest
var _action_http: HTTPRequest
var _ws := WebSocketPeer.new()
var _ws_connected: bool = false
var _ws_connecting: bool = false


func _ready() -> void:
	_status_http = HTTPRequest.new()
	_status_http.timeout = 5.0
	add_child(_status_http)
	_status_http.request_completed.connect(_on_status_request_completed)

	_test_http = HTTPRequest.new()
	_test_http.timeout = 45.0
	add_child(_test_http)
	_test_http.request_completed.connect(_on_test_request_completed)

	_world_http = HTTPRequest.new()
	_world_http.timeout = 5.0
	add_child(_world_http)
	_world_http.request_completed.connect(_on_world_request_completed)

	_action_http = HTTPRequest.new()
	_action_http.timeout = 5.0
	add_child(_action_http)

	connect_websocket()
	fetch_ai_status()
	fetch_world_state()


func _process(_delta: float) -> void:
	var state := _ws.get_ready_state()
	if state == WebSocketPeer.STATE_CONNECTING or state == WebSocketPeer.STATE_OPEN:
		_ws.poll()
		state = _ws.get_ready_state()

	if state == WebSocketPeer.STATE_OPEN:
		if not _ws_connected:
			_ws_connected = true
			_ws_connecting = false
			websocket_state_changed.emit(true)

		while _ws.get_available_packet_count() > 0:
			var raw := _ws.get_packet().get_string_from_utf8()
			var parsed: Variant = JSON.parse_string(raw)
			if parsed is Dictionary:
				_handle_ws_message(parsed)
	elif state == WebSocketPeer.STATE_CLOSED:
		if _ws_connected or _ws_connecting:
			_ws_connected = false
			_ws_connecting = false
			websocket_state_changed.emit(false)


func connect_websocket() -> void:
	var state := _ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN or state == WebSocketPeer.STATE_CONNECTING:
		return
	var err := _ws.connect_to_url(backend_ws_url)
	if err == OK:
		_ws_connecting = true
	else:
		_ws_connecting = false
		websocket_state_changed.emit(false)


func fetch_ai_status() -> void:
	if _status_http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	var err := _status_http.request(backend_http_url + "/ai/status")
	if err != OK:
		request_failed.emit("Failed to start /ai/status request (code %d)." % err)


func fetch_world_state() -> void:
	if _world_http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	var err := _world_http.request(backend_http_url + "/world/state")
	if err != OK:
		request_failed.emit("Failed to start /world/state request (code %d)." % err)


func send_ai_test(prompt: String, expect_decision_json: bool = true) -> void:
	if _test_http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		request_failed.emit("A test request is already in progress.")
		return

	var body := JSON.stringify({
		"prompt": prompt,
		"expect_decision_json": expect_decision_json,
	})
	var headers := PackedStringArray(["Content-Type: application/json"])
	var err := _test_http.request(
		backend_http_url + "/ai/test",
		headers,
		HTTPClient.METHOD_POST,
		body
	)
	if err != OK:
		request_failed.emit("Failed to start /ai/test request (code %d)." % err)


func send_ws_json(payload: Dictionary) -> void:
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(payload))


func send_world_control(paused: bool, speed_multiplier: float) -> void:
	send_ws_json({
		"type": "world_control",
		"paused": paused,
		"speed_multiplier": speed_multiplier,
	})


func send_move_inhabitant(character_id: String, target_location: String) -> void:
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		send_ws_json({
			"type": "move_inhabitant",
			"character_id": character_id,
			"target_location": target_location,
		})
	elif _action_http.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
		var body := JSON.stringify({"target_location": target_location})
		var headers := PackedStringArray(["Content-Type: application/json"])
		_action_http.request(
			backend_http_url + "/world/inhabitants/%s/move" % character_id,
			headers,
			HTTPClient.METHOD_POST,
			body
		)


func send_teleport_inhabitant(character_id: String, target_location: String) -> void:
	if _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		send_ws_json({
			"type": "teleport_inhabitant",
			"character_id": character_id,
			"target_location": target_location,
		})
	elif _action_http.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
		var body := JSON.stringify({"target_location": target_location})
		var headers := PackedStringArray(["Content-Type: application/json"])
		_action_http.request(
			backend_http_url + "/world/inhabitants/%s/teleport" % character_id,
			headers,
			HTTPClient.METHOD_POST,
			body
		)


func send_inhabitant_sync(character_id: String, pos: Vector3, arrived: bool) -> void:
	send_ws_json({
		"type": "inhabitant_sync",
		"character_id": character_id,
		"position": {"x": pos.x, "y": pos.y, "z": pos.z},
		"arrived": arrived,
	})


func send_pedestrian_injured(character_id: String, vehicle_label: String) -> void:
	send_ws_json({
		"type": "pedestrian_injured",
		"character_id": character_id,
		"vehicle": vehicle_label,
	})


func _handle_ws_message(msg: Dictionary) -> void:
	var msg_type: String = str(msg.get("type", ""))
	var data: Variant = msg.get("data", {})
	if not (data is Dictionary):
		return

	match msg_type:
		"welcome", "ai_status":
			status_received.emit(data)
		"world_state":
			world_state_received.emit(data)
		"inhabitant_updated":
			inhabitant_updated.emit(data)
		"inhabitant_teleported":
			inhabitant_teleported.emit(data)
		"world_event":
			world_event_received.emit(data)
		"ai_test_result":
			test_response_received.emit(data)


func _on_status_request_completed(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray
) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		request_failed.emit(
			"Backend unreachable or returned HTTP %d (result=%d)." % [response_code, result]
		)
		return

	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if parsed is Dictionary:
		status_received.emit(parsed)
	else:
		request_failed.emit("Invalid JSON received from /ai/status.")


func _on_world_request_completed(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray
) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		return
	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if parsed is Dictionary:
		world_state_received.emit(parsed)


func _on_test_request_completed(
	result: int,
	response_code: int,
	_headers: PackedStringArray,
	body: PackedByteArray
) -> void:
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		request_failed.emit(
			"AI test request failed with HTTP %d (result=%d)." % [response_code, result]
		)
		return

	var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
	if parsed is Dictionary:
		test_response_received.emit(parsed)
	else:
		request_failed.emit("Invalid JSON received from /ai/test.")
