extends Node3D

## Builds the 3D town environment with textured surfaces, distinct architecture, navigation, and day/night lighting.

const InhabitantScript = preload("res://characters/Inhabitant.gd")
const BackendClientScript = preload("res://scripts/BackendClient.gd")
const Mats = preload("res://scripts/ProceduralMaterials.gd")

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
var _lamp_lights: Array[OmniLight3D] = []
var _window_mats: Array[StandardMaterial3D] = []
var _selected_id: String = ""

var _day: int = 1
var _time_minutes: float = 480.0
var _paused: bool = false
var _speed_multiplier: float = 1.0
var _sync_timer: float = 0.0

# Shared procedural materials
var _mat_grass: StandardMaterial3D
var _mat_asphalt: StandardMaterial3D
var _mat_stone: StandardMaterial3D
var _mat_wood: StandardMaterial3D
var _mat_dark_wood: StandardMaterial3D
var _mat_iron: StandardMaterial3D
var _mat_window_warm: StandardMaterial3D
var _mat_glass: StandardMaterial3D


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

	_init_shared_materials()
	_build_town_geometry()
	_bake_navigation()

	_backend.world_state_received.connect(_on_world_state_received)
	_backend.inhabitant_updated.connect(_on_inhabitant_updated)
	_update_day_night_lighting()


func _process(delta: float) -> void:
	if not _paused:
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


func _init_shared_materials() -> void:
	_mat_grass = Mats.make_textured_material(Color(0.24, 0.42, 0.25), 0.95, 0.0, 0.08, 1.4, Vector3(0.4, 0.4, 0.4))
	_mat_asphalt = Mats.make_textured_material(Color(0.23, 0.24, 0.27), 0.90, 0.0, 0.14, 1.8, Vector3(0.6, 0.6, 0.6))
	_mat_stone = Mats.make_textured_material(Color(0.54, 0.53, 0.50), 0.88, 0.0, 0.10, 2.0, Vector3(0.8, 0.8, 0.8))
	_mat_wood = Mats.make_textured_material(Color(0.52, 0.34, 0.20), 0.82, 0.0, 0.12, 1.5, Vector3(1.0, 1.0, 1.0))
	_mat_dark_wood = Mats.make_textured_material(Color(0.30, 0.20, 0.13), 0.84, 0.0, 0.12, 1.5, Vector3(1.0, 1.0, 1.0))
	_mat_iron = Mats.make_textured_material(Color(0.25, 0.27, 0.30), 0.45, 0.75, 0.15, 1.0, Vector3(1.0, 1.0, 1.0))
	_mat_window_warm = Mats.make_flat_material(Color(1.0, 0.88, 0.60), 0.2, 0.0, 0.8)
	_window_mats.append(_mat_window_warm)
	_mat_glass = Mats.make_flat_material(Color(0.55, 0.76, 0.88), 0.15, 0.1, 0.25)


func _build_town_geometry() -> void:
	# Expanded 130x130 textured grass terrain
	_create_static_box_mat("Ground", Vector3(0, -0.25, 0), Vector3(130, 0.5, 130), _mat_grass)

	# City Center & Main Avenues
	_create_visual_box_mat("RoadNorthSouth", Vector3(0, 0.015, -2), Vector3(5.2, 0.03, 90), _mat_asphalt)
	_create_visual_box_mat("RoadEastWest", Vector3(0, 0.015, 0), Vector3(92, 0.03, 5.2), _mat_asphalt)
	_create_visual_box_mat("TownSquarePlaza", Vector3(0, 0.02, 0), Vector3(12, 0.04, 12), _mat_stone)

	# Neighborhood & Service Loop Roads
	_create_visual_box_mat("WestServiceRoad", Vector3(-28, 0.015, 4), Vector3(4.2, 0.03, 58), _mat_asphalt)
	_create_visual_box_mat("EastServiceRoad", Vector3(28, 0.015, 4), Vector3(4.2, 0.03, 58), _mat_asphalt)
	_create_visual_box_mat("SouthNeighborhoodRoad", Vector3(-14, 0.015, 24), Vector3(32, 0.03, 4.2), _mat_asphalt)
	_create_visual_box_mat("NorthServiceConnector", Vector3(0, 0.015, -24), Vector3(60, 0.03, 4.2), _mat_asphalt)

	var line_mat := Mats.make_flat_material(Color(0.85, 0.82, 0.65), 0.8)
	for i in range(-40, 42, 4):
		if abs(i) > 6:
			_create_visual_box_mat("LineNS_%d" % i, Vector3(0, 0.035, float(i)), Vector3(0.18, 0.01, 1.8), line_mat)
			_create_visual_box_mat("LineEW_%d" % i, Vector3(float(i), 0.035, 0), Vector3(1.8, 0.01, 0.18), line_mat)

	# Zebra crosswalks around Town Square
	_build_crosswalks()

	# 4-Lane Northern Highway (ready for future vehicles)
	_build_highway(Vector3(0, 0, -48))

	# City Center: Multi-tiered fountain, benches, planters, detailed lampposts
	_build_town_square()

	# Residential Neighborhood (well-spaced, clear of roads, with connecting walkways & bushes)
	_build_cottage("North Cottage", Vector3(-15, 0, -17), Color(0.86, 0.81, 0.72), Color(0.62, 0.26, 0.22), PI)
	_create_walkway(Vector3(-15, 0, -19.5), Vector3(-15, 0, -21.9))
	_create_mailbox(Vector3(-13.6, 0, -21.2))

	_build_cottage("East Residence", Vector3(17, 0, -16), Color(0.76, 0.82, 0.78), Color(0.26, 0.42, 0.56), PI)
	_create_walkway(Vector3(17, 0, -18.5), Vector3(17, 0, -21.9))
	_create_mailbox(Vector3(18.4, 0, -21.2))

	_build_villa("South Villa", Vector3(-15, 0, 14.5))
	_create_walkway(Vector3(-15, 0, 11.2), Vector3(-15, 0, 2.6))
	_create_mailbox(Vector3(-13.4, 0, 4.0))

	_build_cottage("West Bungalow", Vector3(-36.5, 0, 14), Color(0.88, 0.78, 0.68), Color(0.32, 0.46, 0.34), PI * 0.5)
	_create_walkway(Vector3(-33.8, 0, 14), Vector3(-30.1, 0, 14))
	_create_mailbox(Vector3(-30.8, 0, 15.4))

	_build_cottage("Maple House", Vector3(-36.5, 0, 29), Color(0.82, 0.84, 0.88), Color(0.45, 0.30, 0.24), PI * 0.5)
	_create_walkway(Vector3(-33.8, 0, 29), Vector3(-30.1, 0, 29))
	_create_mailbox(Vector3(-30.8, 0, 30.4))

	_build_cottage("Oak Residence", Vector3(-15, 0, 32), Color(0.86, 0.82, 0.70), Color(0.34, 0.36, 0.48), PI)
	_create_walkway(Vector3(-15, 0, 29.4), Vector3(-15, 0, 26.1))
	_create_mailbox(Vector3(-13.6, 0, 27.0))

	# City Center Workplaces & Shop (all clear of roads, with connecting paths)
	_build_bakery(Vector3(-17, 0, -6.5))
	_create_walkway(Vector3(-17, 0, -3.5), Vector3(-17, 0, -2.6))

	_build_workshop(Vector3(17, 0, 7.5))
	_create_walkway(Vector3(17, 0, 4.2), Vector3(17, 0, 2.6))

	_build_general_store(Vector3(8.5, 0, -11.5))
	_create_walkway(Vector3(5.5, 0, -11.5), Vector3(2.6, 0, -11.5))

	# Town Services: Police Station & Hospital
	_build_police_station(Vector3(-37.5, 0, -14))
	_create_walkway(Vector3(-33.5, 0, -14), Vector3(-30.1, 0, -14))

	_build_hospital(Vector3(38.5, 0, -14))
	_create_walkway(Vector3(34.0, 0, -14), Vector3(30.1, 0, -14))

	# Willow Park & Willow Lake
	_build_park(Vector3(15, 0, 21.5))
	_build_lake(Vector3(42, 0, 29))

	# Streetlights along paths (varied, non-repetitive placement), tree biomes, bushes, and grass
	_build_path_streetlights()
	_build_biomes_and_foliage()


func _build_highway(pos: Vector3) -> void:
	# 4-lane highway surface, median barrier, lane markings, and guardrails
	_create_visual_box_mat("HighwayDeck", pos + Vector3(0, 0.02, 0), Vector3(128, 0.04, 11.0), _mat_asphalt)
	_create_static_box_mat("HighwayMedian", pos + Vector3(0, 0.25, 0), Vector3(128, 0.5, 0.6), _mat_stone)

	var yellow_mat := Mats.make_flat_material(Color(0.95, 0.78, 0.20), 0.8)
	var white_mat := Mats.make_flat_material(Color(0.92, 0.92, 0.92), 0.8)
	_create_visual_box_mat("HighwayYellowN", pos + Vector3(0, 0.045, -0.5), Vector3(128, 0.01, 0.14), yellow_mat)
	_create_visual_box_mat("HighwayYellowS", pos + Vector3(0, 0.045, 0.5), Vector3(128, 0.01, 0.14), yellow_mat)

	for hx in range(-60, 62, 6):
		_create_visual_box_mat("HwDashN_%d" % hx, pos + Vector3(float(hx), 0.045, -2.75), Vector3(2.5, 0.01, 0.16), white_mat)
		_create_visual_box_mat("HwDashS_%d" % hx, pos + Vector3(float(hx), 0.045, 2.75), Vector3(2.5, 0.01, 0.16), white_mat)

	# Guardrails along north edge and south edge (with opening at x=0 for main avenue)
	_create_static_box_mat("HighwayRailNorth", pos + Vector3(0, 0.35, -5.6), Vector3(128, 0.55, 0.25), _mat_iron)
	_create_static_box_mat("HighwayRailSouthW", pos + Vector3(-34, 0.35, 5.6), Vector3(58, 0.55, 0.25), _mat_iron)
	_create_static_box_mat("HighwayRailSouthE", pos + Vector3(34, 0.35, 5.6), Vector3(58, 0.55, 0.25), _mat_iron)
	_add_location_label("Northern Highway", pos + Vector3(0, 2.4, 0))


func _build_police_station(pos: Vector3) -> void:
	var root := _make_building_root("PoliceStation", pos, PI * 0.5)
	var civic_mat := Mats.make_textured_material(Color(0.76, 0.80, 0.86), 0.82, 0.0, 0.09, 1.4)
	var police_blue := Mats.make_textured_material(Color(0.16, 0.30, 0.58), 0.72, 0.1, 0.10, 1.2)
	var beacon_blue := Mats.make_flat_material(Color(0.20, 0.55, 1.0), 0.2, 0.0, 1.6)

	_add_local_static_box(root, Vector3(0, 1.9, 0), Vector3(7.4, 3.8, 6.2), civic_mat)
	_add_local_visual_box(root, Vector3(0, 4.0, 0), Vector3(7.8, 0.5, 6.6), police_blue)
	_add_local_visual_box(root, Vector3(0, 4.5, 2.6), Vector3(2.4, 0.45, 0.45), beacon_blue)

	# Blue stripe band + front columns + glass doors
	_add_local_visual_box(root, Vector3(0, 2.6, 3.12), Vector3(7.45, 0.45, 0.08), police_blue)
	_add_local_visual_box(root, Vector3(-1.5, 1.6, 3.5), Vector3(0.4, 3.2, 0.4), _mat_stone)
	_add_local_visual_box(root, Vector3(1.5, 1.6, 3.5), Vector3(0.4, 3.2, 0.4), _mat_stone)
	_add_local_visual_box(root, Vector3(0, 1.2, 3.12), Vector3(1.6, 2.2, 0.1), _mat_glass)
	_add_window(root, Vector3(-2.5, 1.7, 3.12), Vector2(1.2, 1.0))
	_add_window(root, Vector3(2.5, 1.7, 3.12), Vector2(1.2, 1.0))

	# Patrol parking bay out front
	_add_local_visual_box(root, Vector3(0, 0.03, 5.2), Vector3(6.4, 0.04, 3.0), _mat_asphalt)
	_add_location_label("Police Station", pos + Vector3(0, 5.6, 0))


func _build_hospital(pos: Vector3) -> void:
	var root := _make_building_root("TownHospital", pos, -PI * 0.5)
	var white_mat := Mats.make_textured_material(Color(0.94, 0.95, 0.97), 0.78, 0.0, 0.08, 1.0)
	var trim_mat := Mats.make_textured_material(Color(0.32, 0.48, 0.62), 0.75, 0.0, 0.10, 1.0)
	var red_cross := Mats.make_flat_material(Color(0.88, 0.16, 0.18), 0.4, 0.0, 0.7)

	# Main hospital block + side wing + ambulance canopy
	_add_local_static_box(root, Vector3(0, 2.5, 0), Vector3(8.4, 5.0, 6.4), white_mat)
	_add_local_visual_box(root, Vector3(0, 5.2, 0), Vector3(8.8, 0.45, 6.8), trim_mat)
	_add_local_visual_box(root, Vector3(0, 2.3, 3.9), Vector3(3.6, 0.25, 1.8), trim_mat)
	_add_local_visual_box(root, Vector3(-1.5, 1.15, 4.6), Vector3(0.28, 2.3, 0.28), _mat_stone)
	_add_local_visual_box(root, Vector3(1.5, 1.15, 4.6), Vector3(0.28, 2.3, 0.28), _mat_stone)

	# Bold Red Cross emblem on facade & roof
	_add_local_visual_box(root, Vector3(0, 3.8, 3.25), Vector3(1.5, 0.42, 0.12), red_cross)
	_add_local_visual_box(root, Vector3(0, 3.8, 3.25), Vector3(0.42, 1.5, 0.12), red_cross)
	_add_local_visual_box(root, Vector3(0, 5.45, 0), Vector3(2.4, 0.08, 0.7), red_cross)
	_add_local_visual_box(root, Vector3(0, 5.45, 0), Vector3(0.7, 0.08, 2.4), red_cross)

	for wx in [-2.8, 2.8]:
		_add_window(root, Vector3(wx, 1.7, 3.22), Vector2(1.4, 1.0))
		_add_window(root, Vector3(wx, 3.5, 3.22), Vector2(1.4, 1.0))
	_add_local_visual_box(root, Vector3(0, 1.15, 3.22), Vector3(1.8, 2.2, 0.1), _mat_glass)
	_add_location_label("Town Hospital", pos + Vector3(0, 6.4, 0))


func _build_lake(pos: Vector3) -> void:
	# Sandy/stone shoreline, water body (static collider so characters stay on shore/pier), and wooden pier
	var sand_mat := Mats.make_textured_material(Color(0.76, 0.70, 0.52), 0.94, 0.0, 0.14, 1.4)
	var water_mat := Mats.make_flat_material(Color(0.16, 0.48, 0.78), 0.08, 0.2, 0.25)

	_create_visual_box_mat("LakeShore", pos + Vector3(0, 0.02, 0), Vector3(24, 0.04, 20), sand_mat)
	_create_static_box_mat("WillowLakeWater", pos + Vector3(0, 0.12, 0), Vector3(20, 0.24, 16), water_mat)

	# Wooden pier extending from the west shore at (30, 0, 26) onto the lake
	_create_visual_box_mat("LakePierDeck", Vector3(31.5, 0.28, 26.0), Vector3(5.5, 0.16, 2.4), _mat_wood)
	for px in [29.2, 31.5, 33.8]:
		_create_visual_box_mat("PierPostL_%s" % px, Vector3(px, 0.3, 24.9), Vector3(0.22, 0.75, 0.22), _mat_dark_wood)
		_create_visual_box_mat("PierPostR_%s" % px, Vector3(px, 0.3, 27.1), Vector3(0.22, 0.75, 0.22), _mat_dark_wood)

	_add_location_label("Willow Lake", pos + Vector3(0, 2.4, 0))


func _build_town_square() -> void:
	# Fountain base + water + pedestal
	_create_static_box_mat("FountainBase", Vector3(0, 0.25, 0), Vector3(3.2, 0.5, 3.2), _mat_stone)
	var water_mat := Mats.make_flat_material(Color(0.25, 0.65, 0.90), 0.1, 0.1, 0.35)
	_create_visual_box_mat("FountainWater", Vector3(0, 0.52, 0), Vector3(2.6, 0.12, 2.6), water_mat)
	_create_visual_box_mat("FountainPillar", Vector3(0, 1.0, 0), Vector3(0.7, 1.2, 0.7), _mat_stone)
	_create_visual_box_mat("FountainTop", Vector3(0, 1.65, 0), Vector3(1.3, 0.2, 1.3), _mat_stone)

	# Four corner lampposts, benches & planter boxes
	_create_lamppost(Vector3(-4.8, 0, -4.8), PI * 0.25)
	_create_lamppost(Vector3(4.8, 0, -4.8), -PI * 0.25)
	_create_lamppost(Vector3(-4.8, 0, 4.8), PI * 0.75)
	_create_lamppost(Vector3(4.8, 0, 4.8), -PI * 0.75)
	_create_bench(Vector3(0, 0, 3.6), 0.0)
	_create_bench(Vector3(0, 0, -3.6), PI)
	_create_bush(Vector3(-3.8, 0, 0), 0.7, Color(0.18, 0.45, 0.22))
	_create_bush(Vector3(3.8, 0, 0), 0.7, Color(0.18, 0.45, 0.22))
	_add_location_label("Town Square", Vector3(0, 2.8, 0))


func _build_cottage(label_text: String, pos: Vector3, wall_col: Color, roof_col: Color, rot_y: float) -> void:
	var root := _make_building_root(label_text, pos, rot_y)
	var wall_mat := Mats.make_textured_material(wall_col, 0.88, 0.0, 0.09, 1.5)
	var roof_mat := Mats.make_textured_material(roof_col, 0.82, 0.0, 0.14, 1.8)

	# Main walls + gable roof + chimney
	_add_local_static_box(root, Vector3(0, 1.5, 0), Vector3(5.2, 3.0, 4.8), wall_mat)
	_add_gable_roof(root, Vector3(0, 3.9, 0), Vector3(5.8, 1.8, 5.4), roof_mat)
	_add_local_visual_box(root, Vector3(1.6, 4.2, -1.2), Vector3(0.7, 1.8, 0.7), _mat_stone)

	# Porch, front door, and glowing windows
	_add_local_visual_box(root, Vector3(0, 0.12, 2.7), Vector3(2.4, 0.24, 0.9), _mat_stone)
	_add_local_visual_box(root, Vector3(0, 1.1, 2.42), Vector3(1.0, 1.9, 0.1), _mat_dark_wood)
	_add_window(root, Vector3(-1.5, 1.6, 2.43), Vector2(0.9, 0.9))
	_add_window(root, Vector3(1.5, 1.6, 2.43), Vector2(0.9, 0.9))
	_add_window(root, Vector3(-2.63, 1.6, 0), Vector2(0.9, 0.9), PI * 0.5)
	_add_window(root, Vector3(2.63, 1.6, 0), Vector2(0.9, 0.9), PI * 0.5)

	# Small front fence & flanking bushes
	_add_local_visual_box(root, Vector3(-1.8, 0.4, 3.2), Vector3(1.6, 0.6, 0.12), _mat_wood)
	_add_local_visual_box(root, Vector3(1.8, 0.4, 3.2), Vector3(1.6, 0.6, 0.12), _mat_wood)
	_create_bush(pos + Vector3(-2.6, 0, 0).rotated(Vector3.UP, rot_y) + Vector3(0, 0, 3.0).rotated(Vector3.UP, rot_y), 0.65, Color(0.18, 0.46, 0.22))
	_create_bush(pos + Vector3(2.6, 0, 0).rotated(Vector3.UP, rot_y) + Vector3(0, 0, 3.0).rotated(Vector3.UP, rot_y), 0.65, Color(0.20, 0.50, 0.24))

	_add_location_label(label_text, pos + Vector3(0, 5.4, 0))


func _build_villa(label_text: String, pos: Vector3) -> void:
	var root := _make_building_root(label_text, pos, PI * 0.25)
	var stucco_mat := Mats.make_textured_material(Color(0.92, 0.85, 0.74), 0.85, 0.0, 0.08, 1.4)
	var terracotta_mat := Mats.make_textured_material(Color(0.72, 0.34, 0.22), 0.80, 0.0, 0.14, 1.8)

	# Two-story villa massing + side wing + balcony
	_add_local_static_box(root, Vector3(-0.6, 2.2, 0), Vector3(6.2, 4.4, 5.2), stucco_mat)
	_add_local_static_box(root, Vector3(3.2, 1.35, 0.6), Vector3(2.6, 2.7, 3.8), stucco_mat)
	_add_gable_roof(root, Vector3(-0.6, 5.2, 0), Vector3(6.8, 1.6, 5.8), terracotta_mat)
	_add_gable_roof(root, Vector3(3.2, 3.3, 0.6), Vector3(3.1, 1.2, 4.3), terracotta_mat)

	# Front arched-style portico & balcony railing
	_add_local_visual_box(root, Vector3(-0.6, 0.15, 2.9), Vector3(3.2, 0.3, 1.1), _mat_stone)
	_add_local_visual_box(root, Vector3(-0.6, 1.2, 2.63), Vector3(1.2, 2.1, 0.12), _mat_dark_wood)
	_add_local_visual_box(root, Vector3(-0.6, 2.55, 2.95), Vector3(3.2, 0.18, 1.1), _mat_wood)
	_add_local_visual_box(root, Vector3(-0.6, 2.95, 3.45), Vector3(3.2, 0.6, 0.1), _mat_dark_wood)

	# Upper and lower windows
	for wx in [-2.4, 1.2]:
		_add_window(root, Vector3(wx, 1.5, 2.63), Vector2(0.95, 1.0))
		_add_window(root, Vector3(wx, 3.4, 2.63), Vector2(0.95, 1.0))
	_add_window(root, Vector3(-0.6, 3.4, 2.63), Vector2(1.0, 1.0))

	_add_location_label(label_text, pos + Vector3(0, 6.6, 0))


func _build_bakery(pos: Vector3) -> void:
	var root := _make_building_root("TownBakery", pos, 0.0)
	var cream_mat := Mats.make_textured_material(Color(0.94, 0.84, 0.68), 0.85, 0.0, 0.09, 1.4)
	var brick_mat := Mats.make_textured_material(Color(0.68, 0.32, 0.22), 0.88, 0.0, 0.15, 2.0)

	# Bakery main body + brick oven chimney
	_add_local_static_box(root, Vector3(0, 1.7, 0), Vector3(6.2, 3.4, 5.6), cream_mat)
	_add_gable_roof(root, Vector3(0, 4.2, 0), Vector3(6.8, 1.6, 6.2), brick_mat)
	_add_local_visual_box(root, Vector3(-2.1, 4.2, -1.6), Vector3(1.1, 2.6, 1.1), brick_mat)

	# Striped red & white bakery awning
	var red_mat := Mats.make_flat_material(Color(0.82, 0.22, 0.20), 0.7)
	var white_mat := Mats.make_flat_material(Color(0.96, 0.95, 0.92), 0.7)
	for idx in range(5):
		var stripe_x := -2.0 + float(idx) * 1.0
		var s_mat := red_mat if idx % 2 == 0 else white_mat
		_add_local_visual_box(root, Vector3(stripe_x, 2.35, 3.3), Vector3(1.0, 0.22, 1.3), s_mat, Vector3(0.25, 0, 0))

	# Large bakery display windows + bread sign
	_add_window(root, Vector3(-1.5, 1.4, 2.83), Vector2(1.7, 1.3))
	_add_window(root, Vector3(1.5, 1.4, 2.83), Vector2(1.7, 1.3))
	_add_local_visual_box(root, Vector3(0, 1.1, 2.83), Vector3(1.1, 2.0, 0.1), _mat_dark_wood)

	# Golden croissant / bread emblem on signboard above awning
	var gold_mat := Mats.make_flat_material(Color(0.92, 0.68, 0.24), 0.5, 0.1)
	_add_local_visual_box(root, Vector3(0, 3.05, 2.95), Vector3(2.2, 0.65, 0.15), _mat_dark_wood)
	var loaf := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.14
	torus.outer_radius = 0.28
	loaf.mesh = torus
	loaf.set_surface_override_material(0, gold_mat)
	loaf.position = Vector3(0, 3.05, 3.08)
	loaf.rotation.x = PI * 0.5
	root.add_child(loaf)

	# Outdoor bakery cafe patio with table & umbrella
	_add_local_visual_box(root, Vector3(4.2, 0.03, 1.8), Vector3(2.8, 0.04, 2.8), _mat_stone)
	_add_local_visual_box(root, Vector3(4.2, 0.45, 1.8), Vector3(0.9, 0.9, 0.9), _mat_wood)
	var umbrella_mat := Mats.make_flat_material(Color(0.86, 0.28, 0.24), 0.7)
	var umb := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.05
	cone.bottom_radius = 1.1
	cone.height = 0.5
	umb.mesh = cone
	umb.set_surface_override_material(0, umbrella_mat)
	umb.position = Vector3(4.2, 2.1, 1.8)
	root.add_child(umb)
	_add_local_visual_box(root, Vector3(4.2, 1.3, 1.8), Vector3(0.08, 1.6, 0.08), _mat_iron)

	_add_location_label("Town Bakery", pos + Vector3(0, 5.6, 0))


func _build_workshop(pos: Vector3) -> void:
	var root := _make_building_root("CraftsmanWorkshop", pos, PI)
	var stone_wall := Mats.make_textured_material(Color(0.46, 0.44, 0.43), 0.90, 0.0, 0.12, 2.2)
	var slate_roof := Mats.make_textured_material(Color(0.24, 0.26, 0.30), 0.78, 0.15, 0.14, 1.8)

	# Main workshop + tall forge smokestack
	_add_local_static_box(root, Vector3(0, 1.85, 0), Vector3(6.8, 3.7, 6.2), stone_wall)
	_add_gable_roof(root, Vector3(0, 4.5, 0), Vector3(7.4, 1.6, 6.8), slate_roof)
	_add_local_visual_box(root, Vector3(2.2, 4.8, -1.8), Vector3(1.0, 3.4, 1.0), _mat_iron)

	# Wide double workshop doors + warm forge glow inside
	_add_local_visual_box(root, Vector3(0, 1.35, 3.13), Vector3(2.6, 2.5, 0.14), _mat_dark_wood)
	_add_window(root, Vector3(-2.1, 1.9, 3.13), Vector2(1.0, 0.9))
	_add_window(root, Vector3(2.1, 1.9, 3.13), Vector2(1.0, 0.9))

	# Outdoor anvil & wooden crates so it reads immediately as a workshop
	_add_local_visual_box(root, Vector3(-2.3, 0.35, 3.8), Vector3(0.9, 0.7, 0.6), _mat_iron)
	_add_local_visual_box(root, Vector3(2.2, 0.4, 3.7), Vector3(0.8, 0.8, 0.8), _mat_wood)
	_add_local_visual_box(root, Vector3(2.8, 0.3, 4.0), Vector3(0.6, 0.6, 0.6), _mat_wood)

	_add_location_label("Craftsman Workshop", pos + Vector3(0, 6.2, 0))


func _build_general_store(pos: Vector3) -> void:
	var root := _make_building_root("GeneralStore", pos, -PI * 0.5)
	var teal_mat := Mats.make_textured_material(Color(0.32, 0.58, 0.56), 0.85, 0.0, 0.10, 1.4)
	var roof_mat := Mats.make_textured_material(Color(0.22, 0.30, 0.34), 0.82, 0.0, 0.12, 1.6)

	# Flat-front false-facade shopfront + main store body
	_add_local_static_box(root, Vector3(0, 1.75, 0), Vector3(6.6, 3.5, 5.4), teal_mat)
	_add_local_visual_box(root, Vector3(0, 3.9, 2.5), Vector3(6.8, 0.9, 0.4), teal_mat)
	_add_gable_roof(root, Vector3(0, 4.2, -0.2), Vector3(7.0, 1.4, 5.6), roof_mat)

	# Store awning + large display windows + crates outside
	_add_local_visual_box(root, Vector3(0, 2.4, 3.2), Vector3(5.6, 0.2, 1.2), _mat_wood, Vector3(0.2, 0, 0))
	_add_window(root, Vector3(-1.7, 1.35, 2.73), Vector2(1.9, 1.4))
	_add_window(root, Vector3(1.7, 1.35, 2.73), Vector2(1.9, 1.4))
	_add_local_visual_box(root, Vector3(0, 1.1, 2.73), Vector3(1.1, 2.0, 0.1), _mat_dark_wood)

	# Goods crates & barrels out front
	_add_local_visual_box(root, Vector3(-2.4, 0.35, 3.4), Vector3(0.7, 0.7, 0.7), _mat_wood)
	_add_local_visual_box(root, Vector3(2.4, 0.35, 3.4), Vector3(0.7, 0.7, 0.7), _mat_wood)

	_add_location_label("General Store", pos + Vector3(0, 5.5, 0))


func _build_park(pos: Vector3) -> void:
	var lawn_mat := Mats.make_textured_material(Color(0.18, 0.46, 0.22), 0.95, 0.0, 0.10, 1.2)
	_create_visual_box_mat("ParkLawn", pos + Vector3(0, 0.02, 0), Vector3(13, 0.04, 13), lawn_mat)
	_create_visual_box_mat("ParkPath", pos + Vector3(0, 0.03, 0), Vector3(2.0, 0.03, 12.5), _mat_stone)

	for tree_offset in [
		Vector3(-4.2, 0, -4.0),
		Vector3(4.2, 0, -3.2),
		Vector3(-3.8, 0, 4.0),
		Vector3(4.0, 0, 4.2),
	]:
		_create_birch_tree(pos + tree_offset, 1.0)

	# Flowerbeds & park bushes
	for fb_offset in [Vector3(-2.0, 0, -1.5), Vector3(2.0, 0, 1.5)]:
		_create_flowerbed(pos + fb_offset)
	_create_bush(pos + Vector3(-5.0, 0, 0.5), 0.85, Color(0.18, 0.48, 0.22))
	_create_bush(pos + Vector3(5.0, 0, -1.0), 0.8, Color(0.22, 0.52, 0.24))

	_create_bench(pos + Vector3(1.8, 0, 0), -PI * 0.5)
	_create_lamppost(pos + Vector3(-1.8, 0, 0), PI * 0.5)
	_add_location_label("Willow Park", pos + Vector3(0, 3.8, 0))


func _build_crosswalks() -> void:
	var cw_mat := Mats.make_flat_material(Color(0.90, 0.90, 0.88), 0.8)
	for offset in [-1.6, -0.8, 0.0, 0.8, 1.6]:
		_create_visual_box_mat("CW_N_%s" % offset, Vector3(offset, 0.042, -6.5), Vector3(0.38, 0.01, 1.4), cw_mat)
		_create_visual_box_mat("CW_S_%s" % offset, Vector3(offset, 0.042, 6.5), Vector3(0.38, 0.01, 1.4), cw_mat)
		_create_visual_box_mat("CW_W_%s" % offset, Vector3(-6.5, 0.042, offset), Vector3(1.4, 0.01, 0.38), cw_mat)
		_create_visual_box_mat("CW_E_%s" % offset, Vector3(6.5, 0.042, offset), Vector3(1.4, 0.01, 0.38), cw_mat)


func _create_walkway(from_pos: Vector3, to_pos: Vector3) -> void:
	var diff := to_pos - from_pos
	var length := Vector2(diff.x, diff.z).length()
	if length < 0.2:
		return
	var mid := (from_pos + to_pos) * 0.5
	var angle := atan2(diff.x, diff.z)
	var path := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(1.5, 0.03, length + 0.4)
	path.mesh = box
	path.set_surface_override_material(0, _mat_stone)
	path.position = Vector3(mid.x, 0.018, mid.z)
	path.rotation.y = angle
	_nav_region.add_child(path)


func _create_mailbox(pos: Vector3) -> void:
	_create_static_box_mat("MailboxPost", pos + Vector3(0, 0.45, 0), Vector3(0.14, 0.9, 0.14), _mat_dark_wood)
	var box_mat := Mats.make_flat_material(Color(0.20, 0.36, 0.62), 0.5, 0.2)
	_create_visual_box_mat("MailboxBox", pos + Vector3(0, 0.95, 0), Vector3(0.28, 0.24, 0.42), box_mat)


func _build_path_streetlights() -> void:
	# Varied, non-repetitive streetlight placement along avenues, neighborhood, and lake
	var lamps := [
		[Vector3(3.1, 0, -14.0), -PI * 0.5],
		[Vector3(-3.1, 0, -29.0), PI * 0.5],
		[Vector3(3.1, 0, -39.0), -PI * 0.5],
		[Vector3(-3.1, 0, 11.5), PI * 0.5],
		[Vector3(3.1, 0, 22.0), -PI * 0.5],
		[Vector3(-12.5, 0, -3.1), 0.0],
		[Vector3(-23.5, 0, 3.1), PI],
		[Vector3(12.5, 0, 3.1), PI],
		[Vector3(23.5, 0, -3.1), 0.0],
		[Vector3(-25.4, 0, -12.0), -PI * 0.5],
		[Vector3(-25.4, 0, 16.0), -PI * 0.5],
		[Vector3(-25.4, 0, 29.0), -PI * 0.5],
		[Vector3(25.4, 0, -11.0), PI * 0.5],
		[Vector3(29.5, 0, 23.0), -PI * 0.5],
		[Vector3(-10.0, 0, 21.4), 0.0],
	]
	for item in lamps:
		_create_lamppost(item[0], item[1])


func _build_biomes_and_foliage() -> void:
	# 1. Northern / Northeastern Spruce & Pine Biome
	var spruce_spots := [
		Vector3(-48, 0, -34), Vector3(-42, 0, -38), Vector3(-34, 0, -35), Vector3(-24, 0, -37),
		Vector3(-12, 0, -36), Vector3(11, 0, -36), Vector3(22, 0, -38), Vector3(32, 0, -34),
		Vector3(44, 0, -36), Vector3(52, 0, -32), Vector3(50, 0, -22), Vector3(53, 0, -10),
		Vector3(-50, 0, -22), Vector3(-52, 0, -8),
	]
	for i in range(spruce_spots.size()):
		var scale_f := 0.9 + float(i % 3) * 0.22
		_create_spruce_tree(spruce_spots[i], scale_f)

	# 2. Southeastern Birch Grove (near Willow Lake & Willow Park)
	var birch_spots := [
		Vector3(26, 0, 34), Vector3(34, 0, 41), Vector3(44, 0, 42), Vector3(54, 0, 36),
		Vector3(55, 0, 22), Vector3(52, 0, 12), Vector3(35, 0, 12), Vector3(22, 0, 31),
	]
	for i in range(birch_spots.size()):
		_create_birch_tree(birch_spots[i], 0.95 + float(i % 2) * 0.2)

	# 3. Neighborhood & Western Oak Trees
	var oak_spots := [
		Vector3(-22, 0, -16), Vector3(-46, 0, 4), Vector3(-47, 0, 22), Vector3(-45, 0, 36),
		Vector3(-24, 0, 36), Vector3(-6, 0, 36), Vector3(8, 0, 35), Vector3(-8, 0, 16),
		Vector3(14, 0, -6), Vector3(24, 0, -16),
	]
	for i in range(oak_spots.size()):
		_create_oak_tree(oak_spots[i], 0.95 + float(i % 3) * 0.15)

	# 4. Bushes around services, lake shore, and neighborhood corners
	var bush_spots := [
		Vector3(-33.5, 0, -18.0), Vector3(-33.5, 0, -10.0), Vector3(34.5, 0, -18.5),
		Vector3(34.5, 0, -9.5), Vector3(29.5, 0, 31.5), Vector3(31.5, 0, 19.5),
		Vector3(-19.5, 0, 13.0), Vector3(-11.0, 0, 13.0), Vector3(-21.5, 0, -6.5),
		Vector3(21.5, 0, 7.5), Vector3(12.5, 0, -11.5),
	]
	for i in range(bush_spots.size()):
		var col := Color(0.16, 0.45, 0.20) if i % 2 == 0 else Color(0.22, 0.50, 0.24)
		_create_bush(bush_spots[i], 0.75 + float(i % 2) * 0.2, col)

	# 5. Grass tufts scattered across open lawns
	var rng := RandomNumberGenerator.new()
	rng.seed = 42024
	for _g in range(55):
		var gx := rng.randf_range(-52.0, 52.0)
		var gz := rng.randf_range(-40.0, 42.0)
		if absf(gx) < 5.0 or absf(gz) < 5.0 or (gx > 28.0 and gz > 16.0):
			continue
		if absf(gx + 28.0) < 4.5 or absf(gx - 28.0) < 4.5 or absf(gz + 24.0) < 4.5 or absf(gz - 24.0) < 4.5:
			continue
		_create_grass_tuft(Vector3(gx, 0, gz))


func _create_flowerbed(pos: Vector3) -> void:
	_create_visual_box_mat("FlowerBedBox", pos + Vector3(0, 0.15, 0), Vector3(1.8, 0.3, 1.0), _mat_dark_wood)
	var flower_colors := [Color(0.95, 0.35, 0.45), Color(0.98, 0.82, 0.25), Color(0.68, 0.45, 0.95)]
	for i in range(3):
		var f_mat := Mats.make_flat_material(flower_colors[i], 0.7)
		_create_visual_box_mat("Flower_%d" % i, pos + Vector3(-0.5 + i * 0.5, 0.35, 0), Vector3(0.32, 0.18, 0.32), f_mat)


func _create_oak_tree(pos: Vector3, scale_f: float = 1.0) -> void:
	var root := _make_prop_root(pos, scale_f)
	_add_local_static_box(root, Vector3(0, 1.15, 0), Vector3(0.52, 2.3, 0.52), _mat_dark_wood)
	var leaf_mat := Mats.make_textured_material(Color(0.16, 0.46, 0.20), 0.9, 0.0, 0.14, 1.2)
	for offset in [Vector3(0, 2.9, 0), Vector3(-0.65, 2.45, 0.45), Vector3(0.65, 2.55, -0.35)]:
		var foliage := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 1.2
		sphere.height = 2.1
		foliage.mesh = sphere
		foliage.set_surface_override_material(0, leaf_mat)
		foliage.position = offset
		root.add_child(foliage)


func _create_birch_tree(pos: Vector3, scale_f: float = 1.0) -> void:
	var root := _make_prop_root(pos, scale_f)
	var birch_bark := Mats.make_textured_material(Color(0.88, 0.87, 0.84), 0.86, 0.0, 0.22, 1.0)
	_add_local_static_box(root, Vector3(0, 1.35, 0), Vector3(0.34, 2.7, 0.34), birch_bark)
	for band_y in [0.7, 1.4, 2.0]:
		_add_local_visual_box(root, Vector3(0, band_y, 0), Vector3(0.36, 0.10, 0.36), _mat_dark_wood)
	var birch_leaf := Mats.make_textured_material(Color(0.34, 0.62, 0.24), 0.88, 0.0, 0.16, 1.0)
	for offset in [Vector3(0, 3.1, 0), Vector3(-0.5, 2.7, -0.35), Vector3(0.55, 2.8, 0.35)]:
		var foliage := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.95
		sphere.height = 1.9
		foliage.mesh = sphere
		foliage.set_surface_override_material(0, birch_leaf)
		foliage.position = offset
		root.add_child(foliage)


func _create_spruce_tree(pos: Vector3, scale_f: float = 1.0) -> void:
	var root := _make_prop_root(pos, scale_f)
	_add_local_static_box(root, Vector3(0, 0.9, 0), Vector3(0.42, 1.8, 0.42), _mat_dark_wood)
	var pine_mat := Mats.make_textured_material(Color(0.11, 0.33, 0.19), 0.92, 0.0, 0.16, 1.2)
	var tiers := [
		[Vector3(0, 2.0, 0), 1.45, 1.5],
		[Vector3(0, 2.9, 0), 1.10, 1.4],
		[Vector3(0, 3.7, 0), 0.72, 1.3],
	]
	for t in tiers:
		var cone := MeshInstance3D.new()
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.02
		mesh.bottom_radius = t[1]
		mesh.height = t[2]
		cone.mesh = mesh
		cone.set_surface_override_material(0, pine_mat)
		cone.position = t[0]
		root.add_child(cone)


func _create_bush(pos: Vector3, scale_f: float, color: Color) -> void:
	var root := _make_prop_root(pos, scale_f)
	var bush_mat := Mats.make_textured_material(color, 0.92, 0.0, 0.18, 1.0)
	for offset in [Vector3(0, 0.35, 0), Vector3(-0.3, 0.28, 0.18), Vector3(0.28, 0.26, -0.15)]:
		var bush := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = 0.42
		sphere.height = 0.72
		bush.mesh = sphere
		bush.set_surface_override_material(0, bush_mat)
		bush.position = offset
		root.add_child(bush)


func _create_grass_tuft(pos: Vector3) -> void:
	var grass_mat := Mats.make_flat_material(Color(0.26, 0.54, 0.24), 0.9)
	for rot_y in [0.2, 1.2, 2.3]:
		var blade := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.08, 0.32, 0.04)
		blade.mesh = box
		blade.set_surface_override_material(0, grass_mat)
		blade.position = pos + Vector3(sin(rot_y) * 0.1, 0.15, cos(rot_y) * 0.1)
		blade.rotation = Vector3(0.2, rot_y, 0.12)
		_nav_region.add_child(blade)


func _make_prop_root(pos: Vector3, scale_f: float) -> Node3D:
	var root := Node3D.new()
	root.position = pos
	root.scale = Vector3(scale_f, scale_f, scale_f)
	_nav_region.add_child(root)
	return root


func _create_bench(pos: Vector3, rot_y: float) -> void:
	var bench := StaticBody3D.new()
	bench.position = pos
	bench.rotation.y = rot_y
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(2.0, 0.8, 0.8)
	col.shape = shape
	col.position = Vector3(0, 0.4, 0)
	bench.add_child(col)
	_add_local_visual_box(bench, Vector3(0, 0.35, 0), Vector3(2.0, 0.14, 0.7), _mat_wood)
	_add_local_visual_box(bench, Vector3(0, 0.72, -0.28), Vector3(2.0, 0.5, 0.12), _mat_wood)
	_nav_region.add_child(bench)


func _create_lamppost(pos: Vector3, rot_y: float = 0.0) -> void:
	var root := _make_building_root("StreetLamp", pos, rot_y)
	# Stepped base + tapered pole + cantilevered arm + lantern housing + glowing bulb
	_add_local_static_box(root, Vector3(0, 0.18, 0), Vector3(0.42, 0.36, 0.42), _mat_stone)
	_add_local_visual_box(root, Vector3(0, 1.9, 0), Vector3(0.16, 3.3, 0.16), _mat_iron)
	_add_local_visual_box(root, Vector3(0, 3.55, 0.32), Vector3(0.12, 0.12, 0.75), _mat_iron)
	_add_local_visual_box(root, Vector3(0, 3.52, 0.65), Vector3(0.42, 0.10, 0.42), _mat_iron)

	var bulb_mat := Mats.make_flat_material(Color(1.0, 0.90, 0.62), 0.2, 0.0, 1.3)
	_add_local_visual_box(root, Vector3(0, 3.34, 0.65), Vector3(0.28, 0.28, 0.28), bulb_mat)

	var light := OmniLight3D.new()
	light.position = Vector3(0, 3.2, 0.65)
	light.light_color = Color(1.0, 0.86, 0.58)
	light.omni_range = 10.5
	light.light_energy = 0.0
	root.add_child(light)
	_lamp_lights.append(light)


func _make_building_root(node_name: String, pos: Vector3, rot_y: float) -> Node3D:
	var root := Node3D.new()
	root.name = node_name.replace(" ", "")
	root.position = pos
	root.rotation.y = rot_y
	_nav_region.add_child(root)
	return root


func _add_gable_roof(parent: Node3D, local_pos: Vector3, size: Vector3, mat: Material) -> void:
	var roof := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.left_to_right = 0.5
	prism.size = size
	roof.mesh = prism
	roof.set_surface_override_material(0, mat)
	roof.position = local_pos
	parent.add_child(roof)


func _add_window(parent: Node3D, local_pos: Vector3, win_size: Vector2, rot_y: float = 0.0) -> void:
	_add_local_visual_box(
		parent,
		local_pos,
		Vector3(win_size.x + 0.14, win_size.y + 0.14, 0.08),
		_mat_dark_wood,
		Vector3(0, rot_y, 0)
	)
	_add_local_visual_box(
		parent,
		local_pos + Vector3(0, 0, 0.02).rotated(Vector3.UP, rot_y),
		Vector3(win_size.x, win_size.y, 0.08),
		_mat_window_warm,
		Vector3(0, rot_y, 0)
	)


func _add_local_visual_box(
	parent: Node3D,
	local_pos: Vector3,
	size: Vector3,
	mat: Material,
	rot_rad: Vector3 = Vector3.ZERO
) -> void:
	var mesh_inst := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh_inst.mesh = box
	mesh_inst.set_surface_override_material(0, mat)
	mesh_inst.position = local_pos
	mesh_inst.rotation = rot_rad
	parent.add_child(mesh_inst)


func _add_local_static_box(parent: Node3D, local_pos: Vector3, size: Vector3, mat: Material) -> void:
	var body := StaticBody3D.new()
	body.position = local_pos
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	_add_local_visual_box(body, Vector3.ZERO, size, mat)
	parent.add_child(body)


func _add_location_label(text: String, pos: Vector3) -> void:
	var label := Label3D.new()
	label.text = text
	label.position = pos
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.font_size = 34
	label.outline_size = 6
	label.modulate = Color(0.95, 0.96, 1.0, 0.85)
	_nav_region.add_child(label)


func _create_visual_box_mat(node_name: String, pos: Vector3, size: Vector3, mat: Material) -> void:
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = node_name
	var box := BoxMesh.new()
	box.size = size
	mesh_inst.mesh = box
	mesh_inst.set_surface_override_material(0, mat)
	mesh_inst.position = pos
	_nav_region.add_child(mesh_inst)


func _create_static_box_mat(node_name: String, pos: Vector3, size: Vector3, mat: Material) -> void:
	var body := StaticBody3D.new()
	body.name = node_name
	body.position = pos
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	_add_local_visual_box(body, Vector3.ZERO, size, mat)
	_nav_region.add_child(body)


func _bake_navigation() -> void:
	var nav_mesh := NavigationMesh.new()
	nav_mesh.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav_mesh.cell_size = 0.25
	nav_mesh.cell_height = 0.25
	nav_mesh.agent_radius = 0.50
	nav_mesh.agent_height = 1.75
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
	var normalized := _time_minutes / 1440.0
	var sun_pitch := (normalized * 360.0) - 90.0
	_sun_light.rotation_degrees = Vector3(-sun_pitch, -35.0, 0.0)

	var daylight := clampf(sin((_time_minutes - 360.0) / 720.0 * PI), 0.0, 1.0)
	_sun_light.light_energy = lerpf(0.14, 1.15, daylight)
	_sun_light.light_color = Color(0.35, 0.45, 0.75).lerp(Color(1.0, 0.95, 0.86), daylight)

	# Streetlamps & warm windows glow brighter at dusk and night
	var night_factor := 1.0 - daylight
	for lamp in _lamp_lights:
		lamp.light_energy = night_factor * 1.6
	for w_mat in _window_mats:
		w_mat.emission_energy_multiplier = lerpf(0.25, 1.35, night_factor)

	if _world_env and _world_env.environment:
		_world_env.environment.background_color = Color(0.05, 0.07, 0.14).lerp(Color(0.45, 0.65, 0.88), daylight)
		_world_env.environment.ambient_light_color = Color(0.22, 0.28, 0.45).lerp(Color(0.75, 0.80, 0.90), daylight)
		_world_env.environment.ambient_light_energy = lerpf(0.38, 0.85, daylight)
