extends Node3D

## Autonomous 3D vehicle cruising along a closed Curve3D road loop with rotating wheels and night headlights.

const Mats = preload("res://scripts/ProceduralMaterials.gd")

enum CarClass { SUV, LUXURY, POOR }

var _car_class: CarClass = CarClass.SUV
var _curve: Curve3D
var _distance: float = 0.0
var _speed: float = 10.0
var _paused: bool = false
var _speed_multiplier: float = 1.0

var _wheels: Array[MeshInstance3D] = []
var _headlights: Array[SpotLight3D] = []
var _headlight_mats: Array[StandardMaterial3D] = []


func setup(car_class: CarClass, waypoints: Array, start_offset: float = 0.0, cruise_speed: float = 11.0) -> void:
	_car_class = car_class
	_speed = cruise_speed

	_curve = Curve3D.new()
	_curve.bake_interval = 2.0
	for i in range(waypoints.size()):
		var pt: Vector3 = waypoints[i]
		var prev_pt: Vector3 = waypoints[(i - 1 + waypoints.size()) % waypoints.size()]
		var next_pt: Vector3 = waypoints[(i + 1) % waypoints.size()]
		var tangent := (next_pt - prev_pt) * 0.2
		_curve.add_point(pt, -tangent, tangent)
	# Close the loop cleanly
	if waypoints.size() > 1:
		var first: Vector3 = waypoints[0]
		var prev_pt: Vector3 = waypoints[waypoints.size() - 1]
		var next_pt: Vector3 = waypoints[1]
		var tangent := (next_pt - prev_pt) * 0.2
		_curve.add_point(first, -tangent, tangent)

	var total_len := _curve.get_baked_length()
	if total_len > 0.0:
		_distance = fmod(start_offset, total_len)

	_build_car_mesh()
	_update_transform(0.0)


func set_simulation_paused(paused: bool, speed_mult: float) -> void:
	_paused = paused
	_speed_multiplier = speed_mult


func set_night_factor(night_factor: float) -> void:
	for hl in _headlights:
		hl.light_energy = night_factor * 2.2
	for hm in _headlight_mats:
		hm.emission_energy_multiplier = lerpf(0.3, 2.2, night_factor)


func _process(delta: float) -> void:
	if _paused or _curve == null:
		return
	var total_len := _curve.get_baked_length()
	if total_len < 1.0:
		return

	var move_dist := _speed * delta * _speed_multiplier
	_distance = fmod(_distance + move_dist, total_len)
	_update_transform(move_dist)


func _update_transform(move_dist: float) -> void:
	var total_len := _curve.get_baked_length()
	var pos := _curve.sample_baked(_distance)
	var ahead_dist := fmod(_distance + 1.5, total_len)
	var ahead := _curve.sample_baked(ahead_dist)
	global_position = Vector3(pos.x, 0.0, pos.z)
	var dir := ahead - pos
	dir.y = 0.0
	if dir.length() > 0.01:
		var yaw := atan2(dir.x, dir.z)
		rotation.y = yaw

	for w in _wheels:
		w.rotation.x += move_dist * 1.8


func _build_car_mesh() -> void:
	var glass_mat := Mats.make_flat_material(Color(0.16, 0.22, 0.28), 0.15, 0.2)
	var chrome_mat := Mats.make_flat_material(Color(0.82, 0.84, 0.88), 0.2, 0.9)
	var tire_mat := Mats.make_flat_material(Color(0.10, 0.10, 0.12), 0.9)
	var tail_mat := Mats.make_flat_material(Color(0.90, 0.15, 0.15), 0.3, 0.0, 0.9)
	var hl_mat := Mats.make_flat_material(Color(1.0, 0.96, 0.82), 0.2, 0.0, 0.8)
	_headlight_mats.append(hl_mat)

	if _car_class == CarClass.SUV:
		# Tall, rugged SUV with roof rack, bull bar, and rear spare tire
		var body_mat := Mats.make_textured_material(Color(0.18, 0.28, 0.38), 0.45, 0.35, 0.1, 0.5)
		_add_part(Vector3(0, 0.72, 0), Vector3(1.95, 0.75, 4.35), body_mat)
		_add_part(Vector3(0, 1.38, -0.35), Vector3(1.80, 0.62, 2.65), body_mat)
		_add_part(Vector3(0, 1.38, -0.35), Vector3(1.84, 0.42, 2.25), glass_mat)
		# Roof rack & bull bar
		_add_part(Vector3(0, 1.73, -0.4), Vector3(1.55, 0.08, 2.1), chrome_mat)
		_add_part(Vector3(0, 0.62, 2.24), Vector3(1.75, 0.28, 0.12), chrome_mat)
		# Rear spare tire
		_add_wheel_mesh(Vector3(0, 0.92, -2.24), 0.34, 0.22, tire_mat, chrome_mat, Vector3(0, PI * 0.5, 0))
		_add_four_wheels(0.98, 1.35, 0.38, tire_mat, chrome_mat)
		_add_lights(0.72, 2.18, -2.18, 0.68, hl_mat, tail_mat)

	elif _car_class == CarClass.LUXURY:
		# Sleek low-slung luxury sports car with metallic paint, spoiler, and panoramic glass
		var lux_mat := Mats.make_flat_material(Color(0.78, 0.14, 0.18), 0.15, 0.85)
		_add_part(Vector3(0, 0.52, 0), Vector3(1.92, 0.52, 4.45), lux_mat)
		_add_part(Vector3(0, 0.95, -0.25), Vector3(1.64, 0.42, 2.15), glass_mat)
		_add_part(Vector3(0, 1.17, -0.25), Vector3(1.58, 0.06, 1.95), lux_mat)
		# Rear spoiler & twin exhausts
		_add_part(Vector3(0, 0.92, -2.05), Vector3(1.80, 0.08, 0.32), chrome_mat)
		_add_part(Vector3(-0.55, 0.32, -2.25), Vector3(0.16, 0.10, 0.18), chrome_mat)
		_add_part(Vector3(0.55, 0.32, -2.25), Vector3(0.16, 0.10, 0.18), chrome_mat)
		_add_four_wheels(0.96, 1.40, 0.33, tire_mat, chrome_mat)
		_add_lights(0.55, 2.24, -2.24, 0.68, hl_mat, tail_mat)

	else:
		# Poor / beater car: faded paint, mismatched primer hood & door, rusty bumper
		var faded_mat := Mats.make_textured_material(Color(0.62, 0.56, 0.42), 0.88, 0.05, 0.2, 1.2)
		var primer_mat := Mats.make_textured_material(Color(0.45, 0.47, 0.50), 0.92, 0.0, 0.22, 1.4)
		var rust_mat := Mats.make_textured_material(Color(0.42, 0.22, 0.12), 0.95, 0.0, 0.25, 1.8)
		_add_part(Vector3(0, 0.56, 0), Vector3(1.78, 0.58, 4.05), faded_mat)
		_add_part(Vector3(0, 0.86, 1.15), Vector3(1.66, 0.08, 1.35), primer_mat)  # Mismatched hood
		_add_part(Vector3(-0.90, 0.56, 0.15), Vector3(0.06, 0.48, 1.05), primer_mat)  # Mismatched door
		_add_part(Vector3(0, 1.04, -0.22), Vector3(1.58, 0.46, 2.0), faded_mat)
		_add_part(Vector3(0, 1.04, -0.22), Vector3(1.62, 0.34, 1.65), glass_mat)
		_add_part(Vector3(0, 0.40, 2.05), Vector3(1.78, 0.16, 0.12), rust_mat)
		_add_part(Vector3(0, 0.40, -2.05), Vector3(1.78, 0.16, 0.12), rust_mat)
		_add_four_wheels(0.89, 1.22, 0.31, tire_mat, rust_mat)
		_add_lights(0.58, 2.04, -2.04, 0.58, hl_mat, tail_mat)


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
