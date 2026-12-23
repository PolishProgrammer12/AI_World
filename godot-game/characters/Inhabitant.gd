extends CharacterBody3D

## 3D autonomous inhabitant with NavigationAgent3D movement, procedural walk animation, and click selection.

signal clicked(character_id: String)
signal arrived_at_target(character_id: String, pos: Vector3)

@export var move_speed: float = 3.6

var character_id: String = ""
var _profile: Dictionary = {}
var _paused: bool = false
var _speed_multiplier: float = 1.0
var _arrived_emitted: bool = false
var _anim_time: float = 0.0

var _nav_agent: NavigationAgent3D
var _visual_root: Node3D
var _left_arm: MeshInstance3D
var _right_arm: MeshInstance3D
var _left_leg: MeshInstance3D
var _right_leg: MeshInstance3D
var _selection_ring: MeshInstance3D
var _name_label: Label3D


func setup(profile_data: Dictionary) -> void:
	_profile = profile_data.duplicate(true)
	character_id = str(profile_data.get("id", "unknown"))
	name = character_id

	var pos_dict: Dictionary = profile_data.get("position", {})
	global_position = Vector3(
		float(pos_dict.get("x", 0.0)),
		0.0,
		float(pos_dict.get("z", 0.0))
	)

	input_ray_pickable = true
	_build_collision()
	_build_navigation_agent()
	_build_placeholder_rig(Color(str(profile_data.get("color_hex", "#4fa3ff"))))
	_update_label()


func apply_backend_state(profile_data: Dictionary) -> void:
	_profile = profile_data.duplicate(true)
	_update_label()


func get_profile_dict() -> Dictionary:
	var copy := _profile.duplicate(true)
	copy["position"] = {
		"x": snappedf(global_position.x, 0.01),
		"y": snappedf(global_position.y, 0.01),
		"z": snappedf(global_position.z, 0.01),
	}
	return copy


func set_simulation_paused(paused: bool, speed_mult: float) -> void:
	_paused = paused
	_speed_multiplier = speed_mult


func set_selected(selected: bool) -> void:
	if _selection_ring != null:
		_selection_ring.visible = selected


func is_at_destination() -> bool:
	return _nav_agent != null and _nav_agent.is_navigation_finished()


func set_navigation_target(target_pos: Vector3) -> void:
	if _nav_agent == null:
		return
	if _nav_agent.target_position.distance_to(target_pos) > 0.4:
		_arrived_emitted = false
	_nav_agent.target_position = target_pos


func _physics_process(delta: float) -> void:
	if _paused or _nav_agent == null:
		_animate_idle(delta)
		return

	if _nav_agent.is_navigation_finished():
		velocity = Vector3.ZERO
		_animate_idle(delta)
		if not _arrived_emitted:
			_arrived_emitted = true
			arrived_at_target.emit(character_id, global_position)
		return

	var next_pos := _nav_agent.get_next_path_position()
	var direction := next_pos - global_position
	direction.y = 0.0
	if direction.length() > 0.05:
		var dir_norm := direction.normalized()
		velocity = dir_norm * move_speed * _speed_multiplier
		move_and_slide()

		var target_yaw := atan2(dir_norm.x, dir_norm.z)
		_visual_root.rotation.y = lerp_angle(_visual_root.rotation.y, target_yaw, minf(1.0, delta * 10.0))
		_animate_walk(delta * _speed_multiplier)
	else:
		velocity = Vector3.ZERO
		_animate_idle(delta)


func _input_event(
	_camera: Camera3D,
	event: InputEvent,
	_event_position: Vector3,
	_normal: Vector3,
	_shape_idx: int
) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		clicked.emit(character_id)


func _build_collision() -> void:
	var col := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.38
	shape.height = 1.7
	col.shape = shape
	col.position = Vector3(0, 0.85, 0)
	add_child(col)


func _build_navigation_agent() -> void:
	_nav_agent = NavigationAgent3D.new()
	_nav_agent.path_desired_distance = 0.8
	_nav_agent.target_desired_distance = 1.8
	_nav_agent.radius = 0.45
	add_child(_nav_agent)


func _build_placeholder_rig(body_color: Color) -> void:
	_visual_root = Node3D.new()
	add_child(_visual_root)

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = body_color

	var skin_mat := StandardMaterial3D.new()
	skin_mat.albedo_color = Color(0.92, 0.78, 0.66)

	var pants_mat := StandardMaterial3D.new()
	pants_mat.albedo_color = Color(0.22, 0.25, 0.32)

	# Torso
	var torso := MeshInstance3D.new()
	var torso_mesh := CapsuleMesh.new()
	torso_mesh.radius = 0.24
	torso_mesh.height = 0.72
	torso.mesh = torso_mesh
	torso.set_surface_override_material(0, body_mat)
	torso.position = Vector3(0, 0.95, 0)
	_visual_root.add_child(torso)

	# Head
	var head := MeshInstance3D.new()
	var head_mesh := SphereMesh.new()
	head_mesh.radius = 0.20
	head_mesh.height = 0.40
	head.mesh = head_mesh
	head.set_surface_override_material(0, skin_mat)
	head.position = Vector3(0, 1.52, 0)
	_visual_root.add_child(head)

	# Arms
	_left_arm = _make_limb(Vector3(-0.32, 1.05, 0), 0.08, 0.48, body_mat)
	_right_arm = _make_limb(Vector3(0.32, 1.05, 0), 0.08, 0.48, body_mat)

	# Legs
	_left_leg = _make_limb(Vector3(-0.12, 0.45, 0), 0.09, 0.56, pants_mat)
	_right_leg = _make_limb(Vector3(0.12, 0.45, 0), 0.09, 0.56, pants_mat)

	# Selection ring on the ground
	_selection_ring = MeshInstance3D.new()
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.45
	ring_mesh.outer_radius = 0.58
	_selection_ring.mesh = ring_mesh
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = Color(0.35, 0.95, 0.65)
	ring_mat.emission_enabled = true
	ring_mat.emission = Color(0.35, 0.95, 0.65)
	_selection_ring.set_surface_override_material(0, ring_mat)
	_selection_ring.position = Vector3(0, 0.04, 0)
	_selection_ring.visible = false
	add_child(_selection_ring)

	# Floating name & activity label
	_name_label = Label3D.new()
	_name_label.position = Vector3(0, 2.05, 0)
	_name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_name_label.font_size = 28
	_name_label.outline_size = 6
	add_child(_name_label)


func _make_limb(pos: Vector3, radius: float, height: float, mat: Material) -> MeshInstance3D:
	var limb := MeshInstance3D.new()
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = height
	limb.mesh = mesh
	limb.set_surface_override_material(0, mat)
	limb.position = pos
	_visual_root.add_child(limb)
	return limb


func _animate_walk(delta: float) -> void:
	_anim_time += delta * 8.0
	var swing := sin(_anim_time) * 0.55
	_left_leg.rotation.x = swing
	_right_leg.rotation.x = -swing
	_left_arm.rotation.x = -swing * 0.8
	_right_arm.rotation.x = swing * 0.8
	_visual_root.position.y = absf(sin(_anim_time)) * 0.05


func _animate_idle(delta: float) -> void:
	_left_leg.rotation.x = lerpf(_left_leg.rotation.x, 0.0, minf(1.0, delta * 8.0))
	_right_leg.rotation.x = lerpf(_right_leg.rotation.x, 0.0, minf(1.0, delta * 8.0))
	_left_arm.rotation.x = lerpf(_left_arm.rotation.x, 0.0, minf(1.0, delta * 8.0))
	_right_arm.rotation.x = lerpf(_right_arm.rotation.x, 0.0, minf(1.0, delta * 8.0))
	_visual_root.position.y = lerpf(_visual_root.position.y, 0.0, minf(1.0, delta * 8.0))


func _update_label() -> void:
	if _name_label == null:
		return
	var char_name := str(_profile.get("name", character_id))
	var activity := str(_profile.get("current_activity", ""))
	_name_label.text = "%s\n%s" % [char_name, activity]
