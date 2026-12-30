extends Node3D

## Realistic autonomous vehicle with speed limits, acceleration/braking, traffic congestion, CO2 exhaust, and pedestrian injury detection.

const Mats = preload("res://scripts/ProceduralMaterials.gd")

enum CarClass { SUV, LUXURY, POOR }

signal pedestrian_hit(character_node: Node, vehicle_label: String)

var _car_class: CarClass = CarClass.SUV
var _car_label: String = "Vehicle"
var _curve: Curve3D
var _distance: float = 0.0
var _speed_limit: float = 9.0
var _current_speed: float = 0.0
var _accel_rate: float = 4.5
var _brake_rate: float = 10.0
var _paused: bool = false
var _speed_multiplier: float = 1.0

var _all_vehicles: Array = []
var _inhabitants_root: Node3D
var _hit_cooldowns: Dictionary = {}  # character_id -> float timestamp

var _wheels: Array[MeshInstance3D] = []
var _headlights: Array[SpotLight3D] = []
var _headlight_mats: Array[StandardMaterial3D] = []
var _taillight_mat: StandardMaterial3D
var _exhaust_particles: CPUParticles3D


func setup(
	car_class: CarClass,
	waypoints: Array,
	start_offset: float = 0.0,
	speed_limit: float = 9.0,
	vehicles_ref: Array = [],
	inhabitants_root: Node3D = null
) -> void:
	_car_class = car_class
	_speed_limit = speed_limit
	_all_vehicles = vehicles_ref
	_inhabitants_root = inhabitants_root

	match car_class:
		CarClass.SUV:
			_car_label = "SUV"
			_accel_rate = 4.2
			_brake_rate = 9.5
		CarClass.LUXURY:
			_car_label = "Luxury Sports Car"
			_accel_rate = 6.0
			_brake_rate = 12.0
		CarClass.POOR:
			_car_label = "Old Beater Car"
			_accel_rate = 3.0
			_brake_rate = 7.5

	_curve = Curve3D.new()
	_curve.bake_interval = 1.5
	for i in range(waypoints.size()):
		var pt: Vector3 = waypoints[i]
		var prev_pt: Vector3 = waypoints[(i - 1 + waypoints.size()) % waypoints.size()]
		var next_pt: Vector3 = waypoints[(i + 1) % waypoints.size()]
		# Tight tangents (0.06) keep vehicles strictly on road lines without bowing into buildings
		var tangent := (next_pt - prev_pt) * 0.06
		_curve.add_point(pt, -tangent, tangent)
	if waypoints.size() > 1:
		var first: Vector3 = waypoints[0]
		var prev_pt: Vector3 = waypoints[waypoints.size() - 1]
		var next_pt: Vector3 = waypoints[1]
		var tangent := (next_pt - prev_pt) * 0.06
		_curve.add_point(first, -tangent, tangent)

	var total_len := _curve.get_baked_length()
	if total_len > 0.0:
		_distance = fmod(start_offset, total_len)

	_build_car_mesh()
	_build_co2_exhaust()
	_update_transform(0.0)


func set_simulation_paused(paused: bool, speed_mult: float) -> void:
	_paused = paused
	_speed_multiplier = speed_mult
	if _exhaust_particles != null:
		_exhaust_particles.emitting = not paused


func set_night_factor(night_factor: float) -> void:
	for hl in _headlights:
		hl.light_energy = night_factor * 2.2
	for hm in _headlight_mats:
		hm.emission_energy_multiplier = lerpf(0.3, 2.2, night_factor)


func get_current_speed() -> float:
	return _current_speed


func _process(delta: float) -> void:
	if _paused or _curve == null:
		return
	var total_len := _curve.get_baked_length()
	if total_len < 1.0:
		return

	var eff_delta := delta * _speed_multiplier
	var target_speed := _compute_target_speed()

	if _current_speed < target_speed:
		_current_speed = minf(target_speed, _current_speed + _accel_rate * eff_delta)
		_set_brake_lights(false)
	elif _current_speed > target_speed:
		_current_speed = maxf(target_speed, _current_speed - _brake_rate * eff_delta)
		_set_brake_lights(true)
	else:
		_set_brake_lights(_current_speed < 1.0)

	var move_dist := _current_speed * eff_delta
	_distance = fmod(_distance + move_dist, total_len)
	_update_transform(move_dist)
	_check_pedestrian_collisions()


func _compute_target_speed() -> float:
	var forward := Vector3(sin(rotation.y), 0.0, cos(rotation.y))
	var desired := _speed_limit

	# 1. Traffic congestion: slow down or stop for vehicles ahead in the same direction
	for other in _all_vehicles:
		if other == self or not is_instance_valid(other):
			continue
		var to_other: Vector3 = other.global_position - global_position
		to_other.y = 0.0
		var dist := to_other.length()
		if dist < 14.0 and dist > 0.1:
			var align := forward.dot(to_other.normalized())
			if align > 0.72:
				if dist < 6.5:
					return 0.0
				desired = minf(desired, other.get_current_speed() * 0.85)

	# 2. Static obstacle sensor (buildings, traffic poles, mountains) — never clip through!
	var space := get_world_3d().direct_space_state
	if space != null:
		var ray_from := global_position + Vector3(0, 0.85, 0)
		var ray_to := ray_from + forward * 4.2
		var query := PhysicsRayQueryParameters3D.create(ray_from, ray_to, 1)
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			return 0.0

	# 3. Brake for pedestrians directly in front of the bumper
	if _inhabitants_root != null:
		for child in _inhabitants_root.get_children():
			var to_ped: Vector3 = child.global_position - global_position
			to_ped.y = 0.0
			var dist := to_ped.length()
			if dist < 7.5 and dist > 0.1:
				if forward.dot(to_ped.normalized()) > 0.80:
					desired = minf(desired, 2.2)

	return desired


func _check_pedestrian_collisions() -> void:
	if _inhabitants_root == null or _current_speed < 2.2:
		return
	var now := Time.get_ticks_msec() / 1000.0
	for child in _inhabitants_root.get_children():
		var dist := Vector2(
			child.global_position.x - global_position.x,
			child.global_position.z - global_position.z
		).length()
		if dist < 2.15:
			var cid := str(child.name)
			var last_hit := float(_hit_cooldowns.get(cid, -999.0))
			if (now - last_hit) > 10.0:
				_hit_cooldowns[cid] = now
				_current_speed = 0.5  # Emergency stop after impact
				pedestrian_hit.emit(child, _car_label)


func _set_brake_lights(braking: bool) -> void:
	if _taillight_mat != null:
		_taillight_mat.emission_energy_multiplier = 2.6 if braking else 0.75


func _update_transform(move_dist: float) -> void:
	var total_len := _curve.get_baked_length()
	var pos := _curve.sample_baked(_distance)
	var ahead_dist := fmod(_distance + 1.5, total_len)
	var ahead := _curve.sample_baked(ahead_dist)
	global_position = Vector3(pos.x, 0.0, pos.z)
	var dir := ahead - pos
	dir.y = 0.0
	if dir.length() > 0.01:
		rotation.y = atan2(dir.x, dir.z)

	for w in _wheels:
		w.rotation.x += move_dist * 1.8


func _build_co2_exhaust() -> void:
	_exhaust_particles = CPUParticles3D.new()
	_exhaust_particles.position = Vector3(0.45, 0.34, -2.25)
	_exhaust_particles.direction = Vector3(0, 0.35, -1.0)
	_exhaust_particles.spread = 22.0
	_exhaust_particles.gravity = Vector3(0, 0.45, 0)
	_exhaust_particles.initial_velocity_min = 0.8
	_exhaust_particles.initial_velocity_max = 1.6
	_exhaust_particles.lifetime = 1.4

	var puff := SphereMesh.new()
	puff.radius = 0.18 if _car_class == CarClass.POOR else (0.13 if _car_class == CarClass.SUV else 0.08)
	puff.height = puff.radius * 2.0
	var smoke_mat := StandardMaterial3D.new()
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if _car_class == CarClass.POOR:
		smoke_mat.albedo_color = Color(0.28, 0.27, 0.26, 0.55)  # Heavy dark CO2 smoke
		_exhaust_particles.amount = 18
	elif _car_class == CarClass.SUV:
		smoke_mat.albedo_color = Color(0.55, 0.56, 0.58, 0.38)
		_exhaust_particles.amount = 12
	else:
		smoke_mat.albedo_color = Color(0.82, 0.84, 0.88, 0.20)  # Clean light exhaust
		_exhaust_particles.amount = 6
	puff.material = smoke_mat
	_exhaust_particles.mesh = puff
	add_child(_exhaust_particles)


func _build_car_mesh() -> void:
	var glass_mat := Mats.make_flat_material(Color(0.16, 0.22, 0.28), 0.15, 0.2)
	var chrome_mat := Mats.make_flat_material(Color(0.82, 0.84, 0.88), 0.2, 0.9)
	var tire_mat := Mats.make_flat_material(Color(0.10, 0.10, 0.12), 0.9)
	_taillight_mat = Mats.make_flat_material(Color(0.92, 0.14, 0.14), 0.3, 0.0, 0.8)
	var hl_mat := Mats.make_flat_material(Color(1.0, 0.96, 0.82), 0.2, 0.0, 0.8)
	_headlight_mats.append(hl_mat)

	if _car_class == CarClass.SUV:
		var body_mat := Mats.make_textured_material(Color(0.18, 0.28, 0.38), 0.45, 0.35, 0.1, 0.5)
		_add_part(Vector3(0, 0.72, 0), Vector3(1.95, 0.75, 4.35), body_mat)
		_add_part(Vector3(0, 1.38, -0.35), Vector3(1.80, 0.62, 2.65), body_mat)
		_add_part(Vector3(0, 1.38, -0.35), Vector3(1.84, 0.42, 2.25), glass_mat)
		_add_part(Vector3(0, 1.73, -0.4), Vector3(1.55, 0.08, 2.1), chrome_mat)
		_add_part(Vector3(0, 0.62, 2.24), Vector3(1.75, 0.28, 0.12), chrome_mat)
		_add_wheel_mesh(Vector3(0, 0.92, -2.24), 0.34, 0.22, tire_mat, chrome_mat, Vector3(0, PI * 0.5, 0))
		_add_four_wheels(0.98, 1.35, 0.38, tire_mat, chrome_mat)
		_add_lights(0.72, 2.18, -2.18, 0.68, hl_mat, _taillight_mat)

	elif _car_class == CarClass.LUXURY:
		var lux_mat := Mats.make_flat_material(Color(0.78, 0.14, 0.18), 0.15, 0.85)
		_add_part(Vector3(0, 0.52, 0), Vector3(1.92, 0.52, 4.45), lux_mat)
		_add_part(Vector3(0, 0.95, -0.25), Vector3(1.64, 0.42, 2.15), glass_mat)
		_add_part(Vector3(0, 1.17, -0.25), Vector3(1.58, 0.06, 1.95), lux_mat)
		_add_part(Vector3(0, 0.92, -2.05), Vector3(1.80, 0.08, 0.32), chrome_mat)
		_add_part(Vector3(-0.55, 0.32, -2.25), Vector3(0.16, 0.10, 0.18), chrome_mat)
		_add_part(Vector3(0.55, 0.32, -2.25), Vector3(0.16, 0.10, 0.18), chrome_mat)
		_add_four_wheels(0.96, 1.40, 0.33, tire_mat, chrome_mat)
		_add_lights(0.55, 2.24, -2.24, 0.68, hl_mat, _taillight_mat)

	else:
		var faded_mat := Mats.make_textured_material(Color(0.62, 0.56, 0.42), 0.88, 0.05, 0.2, 1.2)
		var primer_mat := Mats.make_textured_material(Color(0.45, 0.47, 0.50), 0.92, 0.0, 0.22, 1.4)
		var rust_mat := Mats.make_textured_material(Color(0.42, 0.22, 0.12), 0.95, 0.0, 0.25, 1.8)
		_add_part(Vector3(0, 0.56, 0), Vector3(1.78, 0.58, 4.05), faded_mat)
		_add_part(Vector3(0, 0.86, 1.15), Vector3(1.66, 0.08, 1.35), primer_mat)
		_add_part(Vector3(-0.90, 0.56, 0.15), Vector3(0.06, 0.48, 1.05), primer_mat)
		_add_part(Vector3(0, 1.04, -0.22), Vector3(1.58, 0.46, 2.0), faded_mat)
		_add_part(Vector3(0, 1.04, -0.22), Vector3(1.62, 0.34, 1.65), glass_mat)
		_add_part(Vector3(0, 0.40, 2.05), Vector3(1.78, 0.16, 0.12), rust_mat)
		_add_part(Vector3(0, 0.40, -2.05), Vector3(1.78, 0.16, 0.12), rust_mat)
		_add_four_wheels(0.89, 1.22, 0.31, tire_mat, rust_mat)
		_add_lights(0.58, 2.04, -2.04, 0.58, hl_mat, _taillight_mat)


func _add_part(pos: Vector3, size: Vector3, mat: Material) -> void:
	var inst := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	inst.mesh = box
	inst.set_surface_override_material(0, mat)
	inst.position = pos
	add_child(inst)


func _add_four_wheels(half_w: float, half_l: float, radius: float, tire_mat: Material, rim_mat: Material) -> void:
	for wx in [-half_w, half_w]:
		for wz in [-half_l, half_l]:
			var wheel := _add_wheel_mesh(Vector3(wx, radius, wz), radius, 0.24, tire_mat, rim_mat, Vector3(0, 0, PI * 0.5))
			_wheels.append(wheel)


func _add_wheel_mesh(pos: Vector3, radius: float, width: float, tire_mat: Material, rim_mat: Material, rot_rad: Vector3) -> MeshInstance3D:
	var wheel := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = width
	wheel.mesh = cyl
	wheel.set_surface_override_material(0, tire_mat)
	wheel.position = pos
	wheel.rotation = rot_rad
	add_child(wheel)

	var rim := MeshInstance3D.new()
	var rcyl := CylinderMesh.new()
	rcyl.top_radius = radius * 0.56
	rcyl.bottom_radius = radius * 0.56
	rcyl.height = width + 0.02
	rim.mesh = rcyl
	rim.set_surface_override_material(0, rim_mat)
	wheel.add_child(rim)
	return wheel


func _add_lights(ly: float, front_z: float, rear_z: float, half_x: float, hl_mat: Material, tail_mat: Material) -> void:
	for lx in [-half_x, half_x]:
		_add_part(Vector3(lx, ly, front_z), Vector3(0.30, 0.16, 0.06), hl_mat)
		_add_part(Vector3(lx, ly, rear_z), Vector3(0.32, 0.14, 0.06), tail_mat)
	var spot := SpotLight3D.new()
	spot.position = Vector3(0, ly, front_z + 0.1)
	spot.rotation_degrees = Vector3(-8, 180, 0)
	spot.light_color = Color(1.0, 0.95, 0.80)
	spot.spot_range = 18.0
	spot.spot_angle = 35.0
	spot.light_energy = 0.0
	add_child(spot)
	_headlights.append(spot)
