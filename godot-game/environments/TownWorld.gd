extends Node3D

## Builds the 3D town environment, bakes navigation, manages inhabitants, and runs day/night lighting.

const InhabitantScript = preload("res://characters/Inhabitant.gd")
const BackendClientScript = preload("res://scripts/BackendClient.gd")

signal inhabitant_selected(inhabitant_data: Dictionary)
signal world_clock_updated(day: int, time_minutes: float, paused: bool, speed: float)
signal roster_updated(inhabitants: Array, locations: Array)

@export var backend_client_path: NodePath
@export var sun_light_path: NodePath
@export var world_env_path: NodePath

var _backend: BackendClientScript
var _sun_light: DirectionalLight3D
var _world_env: WorldEnvironment
var _nav_region: NavigationRegion3D
var _inhabitants_root: Node3D

var _locations: Dictionary = {}  # id -> Dictionary
var _inhabitants: Dictionary = {}  # id -> Inhabitant node
var _selected_id: String = ""

var _day: int = 1
var _time_minutes: float = 480.0
var _paused: bool = false
var _speed_multiplier: float = 1.0
var _sync_timer: float = 0.0


func _ready() -> void:
	_backend = get_node(backend_client_path) as BackendClientScript
	_sun_light = get_node(sun_light_path) as DirectionalLight3D
	_world_env = get_node(world_env_path) as WorldEnvironment

	_nav_region = NavigationRegion3D.new()
	_nav_region.name = "TownNavigation"
	add_child(_nav_region)

	_inhabitants_root = Node3D.new()
	_inhabitants_root.name = "Inhabitants"
	add_child(_inhabitants_root)

	_build_town_geometry()
	_bake_navigation()

	_backend.world_state_received.connect(_on_world_state_received)
	_backend.inhabitant_updated.connect(_on_inhabitant_updated)
	_update_day_night_lighting()


func _process(delta: float) -> void:
	if not _paused:
		# Match backend clock rate (2 in-game minutes per real second at 1x)
		_time_minutes += 2.0 * delta * _speed_multiplier
		if _time_minutes >= 1440.0:
			_time_minutes -= 1440.0
			_day += 1
		_update_day_night_lighting()
		world_clock_updated.emit(_day, _time_minutes, _paused, _speed_multiplier)

	_sync_timer += delta
	if _sync_timer >= 1.5:
		_sync_timer = 0.0
		for char_id in _inhabitants:
			var node: InhabitantScript = _inhabitants[char_id]
			_backend.send_inhabitant_sync(char_id, node.global_position, node.is_at_destination())


func select_inhabitant(character_id: String) -> void:
	_selected_id = character_id
	for cid in _inhabitants:
		var node: InhabitantScript = _inhabitants[cid]
		node.set_selected(cid == character_id)
	if _inhabitants.has(character_id):
		inhabitant_selected.emit(_inhabitants[character_id].get_profile_dict())


func _build_town_geometry() -> void:
	# Ground plane with collision for navigation baking
	_create_static_box(
		"Ground",
		Vector3(0, -0.25, 0),
		Vector3(56, 0.5, 56),
		Color(0.22, 0.34, 0.24),
		false
	)

	# Roads (crossroads + town square plaza)
	_create_visual_box("RoadNorthSouth", Vector3(0, 0.015, 0), Vector3(4.5, 0.03, 46), Color(0.25, 0.26, 0.29))
	_create_visual_box("RoadEastWest", Vector3(0, 0.015, 0), Vector3(46, 0.03, 4.5), Color(0.25, 0.26, 0.29))
	_create_visual_box("TownSquarePlaza", Vector3(0, 0.02, 0), Vector3(11, 0.04, 11), Color(0.42, 0.41, 0.39))

	# Central fountain monument in Town Square
	_create_static_box("SquareFountain", Vector3(0, 0.5, 0), Vector3(2.2, 1.0, 2.2), Color(0.55, 0.62, 0.68), true)
	_add_location_label("Town Square", Vector3(0, 2.6, 0))

	# Houses
	_create_building("North Cottage", Vector3(-16, 0, -16), Vector3(5.5, 3.2, 5.5), Color(0.76, 0.72, 0.65), Color(0.58, 0.26, 0.22))
	_create_building("East Residence", Vector3(18, 0, -14), Vector3(5.5, 3.2, 5.5), Color(0.74, 0.76, 0.70), Color(0.28, 0.40, 0.52))
	_create_building("South Villa", Vector3(-16, 0, 16), Vector3(6.0, 3.4, 5.5), Color(0.79, 0.74, 0.66), Color(0.52, 0.36, 0.24))

	# Workplaces & Shop
	_create_building("Town Bakery", Vector3(-17, 0, 0), Vector3(6.0, 3.6, 6.0), Color(0.88, 0.72, 0.52), Color(0.70, 0.34, 0.18))
	_create_building("Craftsman Workshop", Vector3(19, 0, 2), Vector3(6.5, 3.8, 6.5), Color(0.55, 0.52, 0.50), Color(0.32, 0.24, 0.22))
	_create_building("General Store", Vector3(2, 0, -18), Vector3(6.5, 3.6, 5.5), Color(0.45, 0.68, 0.64), Color(0.22, 0.36, 0.38))

	# Willow Park (trees + bench)
	_create_visual_box("ParkLawn", Vector3(15, 0.02, 16), Vector3(12, 0.04, 12), Color(0.18, 0.44, 0.22))
	_add_location_label("Willow Park", Vector3(15, 3.2, 16))
	_create_tree(Vector3(11.5, 0, 13.0))
	_create_tree(Vector3(18.5, 0, 14.0))
	_create_tree(Vector3(13.0, 0, 19.5))
	_create_static_box("ParkBench", Vector3(15.5, 0.35, 16.0), Vector3(2.0, 0.7, 0.7), Color(0.45, 0.30, 0.18), true)


func _create_building(label_text: String, base_pos: Vector3, size: Vector3, wall_color: Color, roof_color: Color) -> void:
	_create_static_box(
		label_text.replace(" ", "") + "Walls",
		base_pos + Vector3(0, size.y * 0.5, 0),
		size,
		wall_color,
		true
	)
	_create_visual_box(
		label_text.replace(" ", "") + "Roof",
		base_pos + Vector3(0, size.y + 0.45, 0),
		Vector3(size.x + 0.6, 0.9, size.z + 0.6),
		roof_color
	)
	_add_location_label(label_text, base_pos + Vector3(0, size.y + 1.8, 0))


func _create_tree(pos: Vector3) -> void:
	_create_static_box("TreeTrunk", pos + Vector3(0, 1.0, 0), Vector3(0.5, 2.0, 0.5), Color(0.38, 0.25, 0.14), true)
	var foliage := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 1.4
	sphere.height = 2.6
	foliage.mesh = sphere
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.46, 0.20)
	foliage.set_surface_override_material(0, mat)
	foliage.position = pos + Vector3(0, 2.7, 0)
	_nav_region.add_child(foliage)


func _add_location_label(text: String, pos: Vector3) -> void:
	var label := Label3D.new()
	label.text = text
	label.position = pos
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 42
	label.outline_size = 8
	label.modulate = Color(0.95, 0.96, 1.0)
	_nav_region.add_child(label)


func _create_visual_box(node_name: String, pos: Vector3, size: Vector3, color: Color) -> void:
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = node_name
	var box := BoxMesh.new()
	box.size = size
	mesh_inst.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mesh_inst.set_surface_override_material(0, mat)
	mesh_inst.position = pos
	_nav_region.add_child(mesh_inst)


func _create_static_box(node_name: String, pos: Vector3, size: Vector3, color: Color, is_obstacle: bool) -> void:
	var body := StaticBody3D.new()
	body.name = node_name
	body.position = pos

	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)

	var mesh_inst := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh_inst.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mesh_inst.set_surface_override_material(0, mat)
	body.add_child(mesh_inst)

	if is_obstacle:
		body.set_meta("obstacle", true)
	_nav_region.add_child(body)


func _bake_navigation() -> void:
	var nav_mesh := NavigationMesh.new()
	nav_mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav_mesh.agent_radius = 0.55
	nav_mesh.agent_height = 1.8
	nav_mesh.agent_max_climb = 0.25
	_nav_region.navigation_mesh = nav_mesh
	_nav_region.bake_navigation_mesh(false)


func _on_world_state_received(data: Dictionary) -> void:
	_day = int(data.get("day", _day))
	_time_minutes = float(data.get("time_of_day_minutes", _time_minutes))
	_paused = bool(data.get("paused", _paused))
	_speed_multiplier = float(data.get("speed_multiplier", _speed_multiplier))
	_update_day_night_lighting()
	world_clock_updated.emit(_day, _time_minutes, _paused, _speed_multiplier)

	var loc_list: Array = data.get("locations", [])
	_locations.clear()
	for loc in loc_list:
		if loc is Dictionary and loc.has("id"):
			_locations[str(loc["id"])] = loc

	var char_list: Array = data.get("inhabitants", [])
	for char_data in char_list:
		if not (char_data is Dictionary and char_data.has("id")):
			continue
		var cid := str(char_data["id"])
		if not _inhabitants.has(cid):
			var node := InhabitantScript.new()
			_inhabitants_root.add_child(node)
			node.setup(char_data)
			node.clicked.connect(_on_inhabitant_clicked)
			node.arrived_at_target.connect(_on_inhabitant_arrived)
			_inhabitants[cid] = node
		else:
			_inhabitants[cid].apply_backend_state(char_data)

		_apply_target_to_inhabitant(_inhabitants[cid], str(char_data.get("target_location", "")))
		_inhabitants[cid].set_simulation_paused(_paused, _speed_multiplier)

	roster_updated.emit(char_list, loc_list)
	if _selected_id.is_empty() and char_list.size() > 0:
		select_inhabitant(str(char_list[0]["id"]))
	elif not _selected_id.is_empty() and _inhabitants.has(_selected_id):
		inhabitant_selected.emit(_inhabitants[_selected_id].get_profile_dict())


func _on_inhabitant_updated(char_data: Dictionary) -> void:
	var cid := str(char_data.get("id", ""))
	if not _inhabitants.has(cid):
		return
	var node: InhabitantScript = _inhabitants[cid]
	node.apply_backend_state(char_data)
	_apply_target_to_inhabitant(node, str(char_data.get("target_location", "")))
	if cid == _selected_id:
		inhabitant_selected.emit(node.get_profile_dict())


func _apply_target_to_inhabitant(node: InhabitantScript, target_location_id: String) -> void:
	if not _locations.has(target_location_id):
		return
	var pos_dict: Dictionary = _locations[target_location_id].get("position", {})
	var target_pos := Vector3(
		float(pos_dict.get("x", 0.0)),
		0.0,
		float(pos_dict.get("z", 0.0))
	)
	node.set_navigation_target(target_pos)


func _on_inhabitant_clicked(character_id: String) -> void:
	select_inhabitant(character_id)


func _on_inhabitant_arrived(character_id: String, pos: Vector3) -> void:
	_backend.send_inhabitant_sync(character_id, pos, true)


func _update_day_night_lighting() -> void:
	if _sun_light == null:
		return
	# Map 0..1440 minutes to sun angle (6:00 = sunrise, 12:00 = zenith, 18:00 = sunset)
	var normalized := _time_minutes / 1440.0
	var sun_pitch := (normalized * 360.0) - 90.0
	_sun_light.rotation_degrees = Vector3(-sun_pitch, -35.0, 0.0)

	var daylight := clampf(sin((_time_minutes - 360.0) / 720.0 * PI), 0.0, 1.0)
	_sun_light.light_energy = lerpf(0.12, 1.15, daylight)
	_sun_light.light_color = Color(0.35, 0.45, 0.75).lerp(Color(1.0, 0.95, 0.86), daylight)

	if _world_env and _world_env.environment:
		_world_env.environment.background_color = Color(0.05, 0.07, 0.14).lerp(Color(0.45, 0.65, 0.88), daylight)
		_world_env.environment.ambient_light_color = Color(0.22, 0.28, 0.45).lerp(Color(0.75, 0.80, 0.90), daylight)
		_world_env.environment.ambient_light_energy = lerpf(0.35, 0.85, daylight)
