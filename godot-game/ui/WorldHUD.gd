extends Control

## Main HUD: World Clock, simulation controls, Inhabitant Inspector, and toggleable AI Status panel.

const BackendClientScript = preload("res://scripts/BackendClient.gd")

@export var backend_client_path: NodePath
@export var town_world_path: NodePath

var _backend: BackendClientScript
var _town_world: Node

var _paused: bool = false
var _speed_multiplier: float = 1.0
var _selected_char_id: String = ""
var _location_ids: Array[String] = []

@onready var _clock_label: Label = %ClockLabel
@onready var _pause_button: Button = %PauseButton
@onready var _speed_1x_btn: Button = %Speed1xButton
@onready var _speed_2x_btn: Button = %Speed2xButton
@onready var _speed_4x_btn: Button = %Speed4xButton
@onready var _ai_toggle_btn: Button = %AIToggleButton

@onready var _roster_box: VBoxContainer = %RosterButtons
@onready var _insp_name: Label = %InspectorName
@onready var _insp_role: Label = %InspectorRole
@onready var _insp_personality: Label = %InspectorPersonality
@onready var _insp_interests: Label = %InspectorInterests
@onready var _insp_skills: Label = %InspectorSkills
@onready var _insp_goals: Label = %InspectorGoals
@onready var _insp_long_goals: Label = %InspectorLongGoals
@onready var _insp_location: Label = %InspectorLocation
@onready var _insp_target: Label = %InspectorTarget
@onready var _insp_activity: Label = %InspectorActivity
@onready var _insp_reason: Label = %InspectorReason
@onready var _insp_relationships: Label = %InspectorRelationships
@onready var _insp_memories: Label = %InspectorMemories
@onready var _events_log: TextEdit = %EventsLog
@onready var _need_hunger: ProgressBar = %HungerBar
@onready var _need_energy: ProgressBar = %EnergyBar
@onready var _need_social: ProgressBar = %SocialBar
@onready var _need_happiness: ProgressBar = %HappinessBar
@onready var _need_comfort: ProgressBar = %ComfortBar
@onready var _dest_option: OptionButton = %DestinationOption
@onready var _send_char_btn: Button = %SendCharacterButton
@onready var _teleport_char_btn: Button = %TeleportCharacterButton

@onready var _ai_drawer: PanelContainer = %AIDrawer
@onready var _backend_label: Label = %BackendStatusValue
@onready var _ws_label: Label = %WebSocketStatusValue
@onready var _lm_label: Label = %LMStudioStatusValue
@onready var _model_label: Label = %LoadedModelValue
@onready var _inhabitants_label: Label = %InhabitantsValue
@onready var _requests_label: Label = %RequestsValue
@onready var _errors_label: Label = %ErrorsValue
@onready var _prompt_input: TextEdit = %PromptInput
@onready var _response_output: TextEdit = %ResponseOutput
@onready var _send_test_btn: Button = %SendTestButton
@onready var _refresh_btn: Button = %RefreshButton


func _ready() -> void:
	_backend = get_node(backend_client_path) as BackendClientScript
	_town_world = get_node(town_world_path)

	_backend.status_received.connect(_on_status_received)
	_backend.test_response_received.connect(_on_test_response_received)
	_backend.world_state_received.connect(_on_world_state_events)
	_backend.world_event_received.connect(_on_world_event_received)
	_backend.websocket_state_changed.connect(_on_ws_state_changed)
	_backend.request_failed.connect(_on_request_failed)

	_town_world.world_clock_updated.connect(_on_world_clock_updated)
	_town_world.inhabitant_selected.connect(_on_inhabitant_selected)
	_town_world.roster_updated.connect(_on_roster_updated)

	_pause_button.pressed.connect(_on_pause_pressed)
	_speed_1x_btn.pressed.connect(func(): _set_speed(1.0))
	_speed_2x_btn.pressed.connect(func(): _set_speed(2.0))
	_speed_4x_btn.pressed.connect(func(): _set_speed(4.0))
	_ai_toggle_btn.pressed.connect(_on_ai_toggle_pressed)
	_send_char_btn.pressed.connect(_on_send_char_pressed)
	_teleport_char_btn.pressed.connect(_on_teleport_char_pressed)

	_refresh_btn.pressed.connect(_on_refresh_pressed)
	_send_test_btn.pressed.connect(_on_send_test_pressed)

	_ai_drawer.visible = false
	_prompt_input.text = (
		"Decide the next action for character_001 (Elena, baker), who has low hunger (25/100) " +
		"and is currently standing in the town square."
	)


func _on_pause_pressed() -> void:
	_paused = not _paused
	_backend.send_world_control(_paused, _speed_multiplier)


func _set_speed(speed: float) -> void:
	_speed_multiplier = speed
	_backend.send_world_control(_paused, _speed_multiplier)


func _on_ai_toggle_pressed() -> void:
	_ai_drawer.visible = not _ai_drawer.visible
	if _ai_drawer.visible:
		_backend.fetch_ai_status()


func _on_send_char_pressed() -> void:
	if _selected_char_id.is_empty() or _dest_option.selected < 0:
		return
	var target_id := _location_ids[_dest_option.selected]
	_backend.send_move_inhabitant(_selected_char_id, target_id)


func _on_teleport_char_pressed() -> void:
	if _selected_char_id.is_empty() or _dest_option.selected < 0:
		return
	var target_id := _location_ids[_dest_option.selected]
	_backend.send_teleport_inhabitant(_selected_char_id, target_id)


func _on_world_clock_updated(day: int, time_minutes: float, paused: bool, speed: float) -> void:
	_paused = paused
	_speed_multiplier = speed
	var total_mins := int(time_minutes) % 1440
	var hour := int(floor(float(total_mins) / 60.0))
	var minute := total_mins % 60
	var state_text := "PAUSED" if paused else ("%.0fx" % speed)
	_clock_label.text = "Day %d  —  %02d:%02d  (%s)" % [day, hour, minute, state_text]
	_pause_button.text = "Resume" if paused else "Pause"


func _on_roster_updated(inhabitants: Array, locations: Array) -> void:
	if _roster_box.get_child_count() != inhabitants.size():
		for child in _roster_box.get_children():
			child.queue_free()

		for char_data in inhabitants:
			if not (char_data is Dictionary):
				continue
			var cid := str(char_data.get("id", ""))
			var cname := str(char_data.get("name", cid))
			var age := int(char_data.get("age", 0))
			var occ := str(char_data.get("occupation", ""))
			var btn := Button.new()
			btn.text = "%s (%d, %s)" % [cname, age, occ]
			btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
			btn.pressed.connect(func(): _town_world.select_inhabitant(cid))
			_roster_box.add_child(btn)

	if _location_ids.size() != locations.size():
		_dest_option.clear()
		_location_ids.clear()
		for loc in locations:
			if not (loc is Dictionary):
				continue
			_location_ids.append(str(loc.get("id", "")))
			_dest_option.add_item(str(loc.get("name", "")))


func _on_inhabitant_selected(data: Dictionary) -> void:
	_selected_char_id = str(data.get("id", ""))
	var money := float(data.get("financial_status", 0.0))
	_insp_name.text = "%s (Age %s)  —  $%.0f" % [
		str(data.get("name", "?")),
		str(data.get("age", "?")),
		money,
	]
	_insp_role.text = "Occupation: %s" % str(data.get("occupation", "Unknown"))
	_insp_personality.text = "Personality: %s" % str(data.get("personality", "Unknown"))

	var interests: Variant = data.get("interests", [])
	var interests_str := ", ".join(PackedStringArray(interests)) if (interests is Array and interests.size() > 0) else "-"
	_insp_interests.text = "Interests: %s" % interests_str

	var skills: Variant = data.get("skills", {})
	if skills is Dictionary and skills.size() > 0:
		var parts: PackedStringArray = []
		for k in skills:
			parts.append("%s (%s)" % [str(k), str(skills[k])])
		_insp_skills.text = "Skills: %s" % ", ".join(parts)
	else:
		_insp_skills.text = "Skills: -"

	var goals: Variant = data.get("short_term_goals", [])
	var goal_text := str(goals[0]) if (goals is Array and goals.size() > 0) else "-"
	_insp_goals.text = "Short-term Goal: %s" % goal_text

	var long_goals: Variant = data.get("long_term_goals", [])
	var long_text := str(long_goals[0]) if (long_goals is Array and long_goals.size() > 0) else "-"
	_insp_long_goals.text = "Long-term Goal: %s" % long_text

	_insp_location.text = "Location: %s" % str(data.get("current_location", "Unknown"))
	_insp_target.text = "Target: %s" % str(data.get("target_location", "None"))
	_insp_activity.text = "Activity: %s" % str(data.get("current_activity", "Idle"))
	_insp_reason.text = "Reason [%s]: %s" % [
		str(data.get("decision_source", "routine")),
		str(data.get("decision_reason", "-")),
	]

	var needs: Variant = data.get("needs", {})
	if needs is Dictionary:
		_need_hunger.value = float(needs.get("hunger", 0.0))
		_need_energy.value = float(needs.get("energy", 0.0))
		_need_social.value = float(needs.get("social", 0.0))
		_need_happiness.value = float(needs.get("happiness", 0.0))
		_need_comfort.value = float(needs.get("comfort", 0.0))

	var rels: Variant = data.get("relationships", [])
	if rels is Array and rels.size() > 0:
		var rel_lines: PackedStringArray = []
		for r in rels:
			if r is Dictionary:
				rel_lines.append("• %s (Affinity %d): %s" % [
					str(r.get("target_name", "?")),
					int(r.get("affinity", 0)),
					str(r.get("summary", "")),
				])
		_insp_relationships.text = "\n".join(rel_lines)
	else:
		_insp_relationships.text = "No relationships yet"

	var mems: Variant = data.get("memories", [])
	if mems is Array and mems.size() > 0:
		var mem_lines: PackedStringArray = []
		var count := mini(mems.size(), 6)
		for i in range(count):
			var m: Variant = mems[i]
			if m is Dictionary:
				mem_lines.append("• [%s] %s" % [
					str(m.get("category", "short_term")),
					str(m.get("summary", "")),
				])
		_insp_memories.text = "\n".join(mem_lines)
	else:
		_insp_memories.text = "No memories yet"


func _on_world_state_events(world_data: Dictionary) -> void:
	var events: Variant = world_data.get("recent_events", [])
	if not (events is Array):
		return
	var lines: PackedStringArray = []
	for ev in events:
		if ev is Dictionary:
			lines.append("[Day %s] %s" % [str(ev.get("day", 1)), str(ev.get("description", ""))])
	_events_log.text = "\n".join(lines)


func _on_world_event_received(ev: Dictionary) -> void:
	var line := "[Day %s] %s" % [str(ev.get("day", 1)), str(ev.get("description", ""))]
	if _events_log.text.is_empty():
		_events_log.text = line
	else:
		_events_log.text = line + "\n" + _events_log.text


func _on_refresh_pressed() -> void:
	_backend.connect_websocket()
	_backend.fetch_ai_status()


func _on_send_test_pressed() -> void:
	var prompt := _prompt_input.text.strip_edges()
	if prompt.is_empty():
		_response_output.text = "Please enter a prompt first."
		return
	_send_test_btn.disabled = true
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
	_send_test_btn.disabled = false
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
	]
	_response_output.text = "\n".join(lines)


func _on_request_failed(error_message: String) -> void:
	_send_test_btn.disabled = false
	_backend_label.text = "Offline / Error"
	_backend_label.modulate = Color(0.95, 0.45, 0.45)
	_errors_label.text = error_message
	_errors_label.modulate = Color(0.95, 0.45, 0.45)
	_response_output.text = "Connection error:\n" + error_message
