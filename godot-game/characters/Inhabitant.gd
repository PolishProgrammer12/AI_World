extends CharacterBody3D

## 3D autonomous inhabitant with age-based physical features, role accessories, and anti-stuck navigation.

const Mats = preload("res://scripts/ProceduralMaterials.gd")

signal clicked(character_id: String)
signal arrived_at_target(character_id: String, pos: Vector3)

@export var move_speed: float = 3.6

var character_id: String = ""
var _profile: Dictionary = {}
var _paused: bool = false
var _speed_multiplier: float = 1.0
var _arrived_emitted: bool = false
var _anim_time: float = 0.0
var _stuck_timer: float = 0.0
var _last_progress_pos: Vector3 = Vector3.ZERO
var _injured_timer: float = 0.0
var _knockdown_timer: float = 0.0
var _drama_timer: float = 0.0
var _drama_text: String = ""

var _nav_agent: NavigationAgent3D
var _visual_root: Node3D
var _left_arm: MeshInstance3D
var _right_arm: MeshInstance3D
var _left_leg: MeshInstance3D
var _right_leg: MeshInstance3D
var _selection_ring: MeshInstance3D
var _injury_bandage: MeshInstance3D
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
	_last_progress_pos = global_position

	# Layer 2 for raycast picking; mask 1 so characters collide with world geometry, not each other
	collision_layer = 2
	collision_mask = 1
	input_ray_pickable = true

	var age := int(profile_data.get("age", 28))
	if age >= 65:
		move_speed = 2.8
	elif age < 13:
		move_speed = 3.3
	else:
		move_speed = 3.7

	_build_collision()
	_build_navigation_agent()
	_build_stylized_rig(
		Color(str(profile_data.get("color_hex", "#4fa3ff"))),
		str(profile_data.get("occupation", "")),
		age
	)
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
		_stuck_timer = 0.0
		_last_progress_pos = global_position
	_nav_agent.target_position = target_pos


func teleport_to(target_pos: Vector3) -> void:
	global_position = target_pos
	velocity = Vector3.ZERO
	_last_progress_pos = target_pos
	_stuck_timer = 0.0
	_arrived_emitted = true
	if _nav_agent != null:
		_nav_agent.target_position = target_pos


func _physics_process(delta: float) -> void:
	if _drama_timer > 0.0:
		_drama_timer -= delta
		if _drama_timer <= 0.0:
			_drama_text = ""
			_update_label()

	if _injured_timer > 0.0:
		_injured_timer -= delta
		if _injured_timer <= 0.0 and _injury_bandage != null:
			_injury_bandage.visible = false
			_update_label()

	if _knockdown_timer > 0.0:
		_knockdown_timer -= delta
		_visual_root.rotation.z = lerpf(_visual_root.rotation.z, 1.1, minf(1.0, delta * 8.0))
		if _knockdown_timer <= 0.0:
			_visual_root.rotation.z = 0.0
		return

	if _paused or _nav_agent == null:
		_animate_idle(delta)
		return

	if _nav_agent.is_navigation_finished():
		velocity = Vector3.ZERO
		_stuck_timer = 0.0
		_animate_idle(delta)
		if not _arrived_emitted:
			_arrived_emitted = true
			arrived_at_target.emit(character_id, global_position)
		return

	# Stuck detection & recovery: if no progress for 3.5s, trigger arrival/re-route
	if global_position.distance_to(_last_progress_pos) > 0.35:
		_last_progress_pos = global_position
		_stuck_timer = 0.0
	else:
		_stuck_timer += delta * _speed_multiplier
		if _stuck_timer >= 3.5:
			_stuck_timer = 0.0
			_arrived_emitted = true
			arrived_at_target.emit(character_id, global_position)
			return

	var next_pos := _nav_agent.get_next_path_position()
	var direction := next_pos - global_position
	direction.y = 0.0
	if direction.length() > 0.05:
		var dir_norm := direction.normalized()
		var injury_mult := 0.45 if _injured_timer > 0.0 else 1.0
		velocity = dir_norm * move_speed * _speed_multiplier * injury_mult
		move_and_slide()

		var target_yaw := atan2(dir_norm.x, dir_norm.z)
		_visual_root.rotation.y = lerp_angle(_visual_root.rotation.y, target_yaw, minf(1.0, delta * 10.0))
		if _injured_timer > 0.0:
			_visual_root.rotation.z = sin(_anim_time) * 0.14  # Visible limp!
		else:
			_visual_root.rotation.z = lerpf(_visual_root.rotation.z, 0.0, minf(1.0, delta * 8.0))
		_animate_walk(delta * _speed_multiplier * injury_mult)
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
	shape.radius = 0.32
	shape.height = 1.7
	col.shape = shape
	col.position = Vector3(0, 0.85, 0)
	add_child(col)


func _build_navigation_agent() -> void:
	_nav_agent = NavigationAgent3D.new()
	_nav_agent.path_desired_distance = 1.0
	_nav_agent.target_desired_distance = 2.4
	_nav_agent.radius = 0.40
	add_child(_nav_agent)


func _age_height_scale(age: int) -> float:
	var seed_offset := float(abs(character_id.hash()) % 7) * 0.012
	if age < 13:
		return 0.68 + seed_offset
	if age < 18:
		return 0.86 + seed_offset
	if age >= 60:
		return 0.90 + seed_offset * 0.6
	return 0.97 + seed_offset


func _age_hair_color(age: int) -> Color:
	if age >= 60:
		return Color(0.86, 0.88, 0.91)  # Silver / white hair
	if age >= 45:
		return Color(0.44, 0.45, 0.48)  # Salt-and-pepper graying hair
	var palette := [
		Color(0.14, 0.11, 0.09),  # Black / dark brown
		Color(0.32, 0.20, 0.12),  # Chestnut
		Color(0.55, 0.26, 0.14),  # Auburn
		Color(0.76, 0.60, 0.32),  # Blonde
		Color(0.22, 0.16, 0.13),  # Espresso
	]
	return palette[abs(character_id.hash()) % palette.size()]


func _build_stylized_rig(body_color: Color, occupation: String, age: int) -> void:
	_visual_root = Node3D.new()
	var h_scale := _age_height_scale(age)
	_visual_root.scale = Vector3(h_scale, h_scale, h_scale)
	if age >= 68:
		_visual_root.rotation.x = 0.06  # Subtle elder stoop
	add_child(_visual_root)

	var body_mat := Mats.make_textured_material(body_color, 0.82, 0.0, 0.16, 1.0)
	var skin_mat := Mats.make_flat_material(Color(0.93, 0.79, 0.67), 0.7)
	var hair_mat := Mats.make_textured_material(_age_hair_color(age), 0.85, 0.0, 0.2, 0.8)
	var pants_mat := Mats.make_textured_material(Color(0.20, 0.23, 0.30), 0.88, 0.0, 0.15, 0.9)
	var shoe_mat := Mats.make_flat_material(Color(0.14, 0.11, 0.09), 0.6)
	var eye_mat := Mats.make_flat_material(Color(0.08, 0.08, 0.10), 0.2)

	# Torso + Belt
	var torso := _make_capsule(Vector3(0, 0.98, 0), 0.24, 0.72, body_mat)
	_visual_root.add_child(torso)
	var belt := _make_box(Vector3(0, 0.72, 0), Vector3(0.46, 0.08, 0.34), shoe_mat)
	_visual_root.add_child(belt)

	# Head + Age-appropriate Hair + Eyes
	var head := MeshInstance3D.new()
	var head_mesh := SphereMesh.new()
	head_mesh.radius = 0.21
	head_mesh.height = 0.42
	head.mesh = head_mesh
	head.set_surface_override_material(0, skin_mat)
	head.position = Vector3(0, 1.54, 0)
	_visual_root.add_child(head)

	var hair := MeshInstance3D.new()
	var hair_mesh := SphereMesh.new()
	hair_mesh.radius = 0.22
	hair_mesh.height = 0.26
	hair.mesh = hair_mesh
	hair.set_surface_override_material(0, hair_mat)
	hair.position = Vector3(0, 1.63, -0.02)
	_visual_root.add_child(hair)

	for ex in [-0.075, 0.075]:
		var eye := _make_box(Vector3(ex, 1.55, 0.19), Vector3(0.04, 0.05, 0.03), eye_mat)
		_visual_root.add_child(eye)

	# Arms + Hands
	_left_arm = _make_capsule(Vector3(-0.33, 1.02, 0), 0.075, 0.48, body_mat)
	_visual_root.add_child(_left_arm)
	_left_arm.add_child(_make_sphere(Vector3(0, -0.24, 0), 0.065, skin_mat))

	_right_arm = _make_capsule(Vector3(0.33, 1.02, 0), 0.075, 0.48, body_mat)
	_visual_root.add_child(_right_arm)
	_right_arm.add_child(_make_sphere(Vector3(0, -0.24, 0), 0.065, skin_mat))

	# Walking cane for seniors (70+)
	if age >= 70:
		var cane_mat := Mats.make_flat_material(Color(0.42, 0.26, 0.14), 0.7)
		_right_arm.add_child(_make_cylinder(Vector3(0, -0.58, 0.06), 0.025, 0.72, cane_mat))

	# Legs + Shoes
	_left_leg = _make_capsule(Vector3(-0.12, 0.44, 0), 0.09, 0.56, pants_mat)
	_visual_root.add_child(_left_leg)
	_left_leg.add_child(_make_box(Vector3(0, -0.28, 0.04), Vector3(0.14, 0.10, 0.22), shoe_mat))

	_right_leg = _make_capsule(Vector3(0.12, 0.44, 0), 0.09, 0.56, pants_mat)
	_visual_root.add_child(_right_leg)
	_right_leg.add_child(_make_box(Vector3(0, -0.28, 0.04), Vector3(0.14, 0.10, 0.22), shoe_mat))

	_add_occupation_accessories(occupation)

	# Visible red injury wrap (hidden until hit by a vehicle)
	var band_mat := Mats.make_flat_material(Color(0.92, 0.14, 0.14), 0.5, 0.0, 0.45)
	_injury_bandage = _make_box(Vector3(0, 0.98, 0), Vector3(0.52, 0.18, 0.42), band_mat)
	_injury_bandage.visible = false
	_visual_root.add_child(_injury_bandage)

	# Selection ring
	_selection_ring = MeshInstance3D.new()
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.45
	ring_mesh.outer_radius = 0.58
	_selection_ring.mesh = ring_mesh
	var ring_mat := Mats.make_flat_material(Color(0.35, 0.95, 0.65), 0.3, 0.0, 1.0)
	_selection_ring.set_surface_override_material(0, ring_mat)
	_selection_ring.position = Vector3(0, 0.04, 0)
	_selection_ring.visible = false
	add_child(_selection_ring)

	# Floating label scaled above head height
	_name_label = Label3D.new()
	_name_label.position = Vector3(0, 2.15 * h_scale + 0.15, 0)
	_name_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_name_label.font_size = 24
	_name_label.outline_size = 5
	_name_label.modulate = Color(1, 1, 1, 0.85)
	add_child(_name_label)


func _add_occupation_accessories(occupation: String) -> void:
	var occ := occupation.to_lower()
	if occ == "baker":
		var white := Mats.make_flat_material(Color(0.96, 0.96, 0.94), 0.75)
		_visual_root.add_child(_make_box(Vector3(0, 1.78, 0), Vector3(0.32, 0.14, 0.32), white))
		_visual_root.add_child(_make_sphere(Vector3(0, 1.92, 0), 0.19, white))
		_visual_root.add_child(_make_box(Vector3(0, 0.88, 0.21), Vector3(0.34, 0.44, 0.06), white))
	elif occ == "blacksmith":
		var leather := Mats.make_textured_material(Color(0.28, 0.18, 0.12), 0.8, 0.0, 0.18, 1.2)
		_visual_root.add_child(_make_box(Vector3(0, 0.86, 0.21), Vector3(0.36, 0.50, 0.06), leather))
	elif occ == "gardener":
		var straw := Mats.make_textured_material(Color(0.84, 0.74, 0.42), 0.88, 0.0, 0.22, 1.0)
		_visual_root.add_child(_make_cylinder(Vector3(0, 1.73, 0), 0.34, 0.04, straw))
		_visual_root.add_child(_make_cylinder(Vector3(0, 1.81, 0), 0.19, 0.14, straw))
	elif occ == "shopkeeper":
		var vest := Mats.make_flat_material(Color(0.16, 0.44, 0.40), 0.7)
		_visual_root.add_child(_make_box(Vector3(0, 1.02, 0.21), Vector3(0.36, 0.38, 0.05), vest))
	elif occ == "town chronicler":
		var beret := Mats.make_flat_material(Color(0.28, 0.34, 0.65), 0.8)
		var satchel := Mats.make_flat_material(Color(0.45, 0.28, 0.16), 0.8)
		_visual_root.add_child(_make_cylinder(Vector3(0.03, 1.75, -0.02), 0.23, 0.09, beret))
		_visual_root.add_child(_make_box(Vector3(-0.24, 0.74, 0.02), Vector3(0.10, 0.24, 0.24), satchel))
	elif occ == "police officer" or occ == "police chief":
		var cap := Mats.make_flat_material(Color(0.12, 0.22, 0.46), 0.7)
		_visual_root.add_child(_make_cylinder(Vector3(0, 1.76, 0), 0.23, 0.11, cap))
	elif occ == "doctor" or occ == "nurse" or occ == "paramedic":
		var coat := Mats.make_flat_material(Color(0.95, 0.96, 0.98), 0.75)
		_visual_root.add_child(_make_box(Vector3(0, 0.90, 0.20), Vector3(0.34, 0.46, 0.05), coat))


func _make_capsule(pos: Vector3, radius: float, height: float, mat: Material) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	var mesh := CapsuleMesh.new()
	mesh.radius = radius
	mesh.height = height
	inst.mesh = mesh
	inst.set_surface_override_material(0, mat)
	inst.position = pos
	return inst


func _make_sphere(pos: Vector3, radius: float, mat: Material) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	inst.mesh = mesh
	inst.set_surface_override_material(0, mat)
	inst.position = pos
	return inst


func _make_box(pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	inst.mesh = mesh
	inst.set_surface_override_material(0, mat)
	inst.position = pos
	return inst


func _make_cylinder(pos: Vector3, radius: float, height: float, mat: Material) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	inst.mesh = mesh
	inst.set_surface_override_material(0, mat)
	inst.position = pos
	return inst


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


func trigger_car_hit(vehicle_label: String) -> void:
	_injured_timer = 15.0
	_knockdown_timer = 1.6
	_drama_timer = 7.0
	_drama_text = "! INJURED (Hit by %s) !" % vehicle_label
	if _injury_bandage != null:
		_injury_bandage.visible = true
	_update_label()


func show_drama_reaction(reaction: String, duration: float = 4.5) -> void:
	_drama_text = reaction
	_drama_timer = duration
	_update_label()


func _update_label() -> void:
	if _name_label == null:
		return
	var char_name := str(_profile.get("name", character_id))
	var activity := str(_profile.get("current_activity", ""))
	if not _drama_text.is_empty():
		_name_label.modulate = Color(1.0, 0.25, 0.25, 1.0)
		_name_label.text = "%s\n%s" % [char_name, _drama_text]
	elif _injured_timer > 0.0:
		_name_label.modulate = Color(1.0, 0.45, 0.35, 1.0)
		_name_label.text = "%s [INJURED]\n%s" % [char_name, activity]
	else:
		_name_label.modulate = Color(1, 1, 1, 0.85)
		_name_label.text = "%s\n%s" % [char_name, activity]
