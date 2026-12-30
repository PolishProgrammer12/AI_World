extends Node3D

## Builds the 3D town environment with textured surfaces, distinct architecture, navigation, and day/night lighting.

const InhabitantScript = preload("res://characters/Inhabitant.gd")
const BackendClientScript = preload("res://scripts/BackendClient.gd")
const VehicleScript = preload("res://scripts/Vehicle.gd")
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
var _vehicles_root: Node3D

var _locations: Dictionary = {}  # id -> Dictionary
var _inhabitants: Dictionary = {}  # id -> Inhabitant node
var _vehicles: Array[VehicleScript] = []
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

	_vehicles_root = Node3D.new()
	_vehicles_root.name = "Vehicles"
	add_child(_vehicles_root)

	_init_shared_materials()
	_build_town_geometry()
	_build_vehicles()
	_bake_navigation()

	_backend.world_state_received.connect(_on_world_state_received)
	_backend.inhabitant_updated.connect(_on_inhabitant_updated)
	_backend.inhabitant_teleported.connect(_on_inhabitant_teleported)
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
	# 2000x2000 Ocean Base + 1250x1250 Organic Non-Square Main Island + Distant Islands
	_build_ocean_and_islands()

	# Realistic City Center Avenues (6m asphalt + 2.2m raised sidewalks = 10.4m total width)
	_create_visual_box_mat("SidewalkNS", Vector3(0, 0.011, 0), Vector3(10.4, 0.022, 56), _mat_stone)
	_create_visual_box_mat("SidewalkEW", Vector3(0, 0.011, 0), Vector3(64, 0.022, 10.4), _mat_stone)
	_create_visual_box_mat("RoadNorthSouth", Vector3(0, 0.016, 0), Vector3(6.0, 0.032, 52), _mat_asphalt)
	_create_visual_box_mat("RoadEastWest", Vector3(0, 0.016, 0), Vector3(60, 0.032, 6.0), _mat_asphalt)
	_create_visual_box_mat("TownSquarePlaza", Vector3(0, 0.02, 0), Vector3(14, 0.04, 14), _mat_stone)

	# Neighborhood & Service Loop Roads with wider sidewalks
	_create_visual_box_mat("WestSidewalk", Vector3(-28, 0.011, 4), Vector3(8.2, 0.022, 60), _mat_stone)
	_create_visual_box_mat("WestServiceRoad", Vector3(-28, 0.016, 4), Vector3(4.6, 0.032, 58), _mat_asphalt)
	_create_visual_box_mat("EastSidewalk", Vector3(28, 0.011, 4), Vector3(8.2, 0.022, 60), _mat_stone)
	_create_visual_box_mat("EastServiceRoad", Vector3(28, 0.016, 4), Vector3(4.6, 0.032, 58), _mat_asphalt)
	_create_visual_box_mat("SouthSidewalk", Vector3(-14, 0.011, 24), Vector3(34, 0.022, 8.2), _mat_stone)
	_create_visual_box_mat("SouthNeighborhoodRoad", Vector3(-14, 0.016, 24), Vector3(32, 0.032, 4.6), _mat_asphalt)
	_create_visual_box_mat("NorthSidewalk", Vector3(0, 0.011, -24), Vector3(62, 0.022, 8.2), _mat_stone)
	_create_visual_box_mat("NorthServiceConnector", Vector3(0, 0.016, -24), Vector3(60, 0.032, 4.6), _mat_asphalt)

	# Realistic white edge lines + yellow center lines on main avenues
	var edge_mat := Mats.make_flat_material(Color(0.90, 0.90, 0.90), 0.8)
	var yellow_mat := Mats.make_flat_material(Color(0.95, 0.78, 0.20), 0.8)
	for side in [-2.6, 2.6]:
		_create_visual_box_mat("EdgeNS_%s" % side, Vector3(side, 0.035, -16), Vector3(0.12, 0.01, 18), edge_mat)
		_create_visual_box_mat("EdgeNS2_%s" % side, Vector3(side, 0.035, 16), Vector3(0.12, 0.01, 18), edge_mat)
		_create_visual_box_mat("EdgeEW_%s" % side, Vector3(-18, 0.035, side), Vector3(20, 0.01, 0.12), edge_mat)
		_create_visual_box_mat("EdgeEW2_%s" % side, Vector3(18, 0.035, side), Vector3(20, 0.01, 0.12), edge_mat)
	_create_visual_box_mat("CenterNS_N", Vector3(0, 0.035, -16), Vector3(0.16, 0.01, 18), yellow_mat)
	_create_visual_box_mat("CenterNS_S", Vector3(0, 0.035, 16), Vector3(0.16, 0.01, 18), yellow_mat)
	_create_visual_box_mat("CenterEW_W", Vector3(-18, 0.035, 0), Vector3(20, 0.01, 0.16), yellow_mat)
	_create_visual_box_mat("CenterEW_E", Vector3(18, 0.035, 0), Vector3(20, 0.01, 0.16), yellow_mat)

	# Invisible road-lane nav blockers between crosswalks so NPCs walk on sidewalks & cross at zebra crossings
	_add_road_nav_blocker(Vector3(0, 0.3, -15.5), Vector3(3.4, 0.6, 13.0))
	_add_road_nav_blocker(Vector3(0, 0.3, 15.5), Vector3(3.4, 0.6, 13.0))
	_add_road_nav_blocker(Vector3(-17.5, 0.3, 0), Vector3(17.0, 0.6, 3.4))
	_add_road_nav_blocker(Vector3(17.5, 0.3, 0), Vector3(17.0, 0.6, 3.4))

	# 3 Separate Suburban Branch Roads (10 Suburban Houses total, not one big connected grid)
	# Suburban Branch 1 (West cul-de-sac): 4 suburban houses
	_build_smooth_road([
		Vector3(-28, 0, 14),
		Vector3(-54, 0, 14),
		Vector3(-82, 0, 14),
		Vector3(-106, 0, 14),
	], 4.4, true, false)

	# Suburban Branch 2 (South cul-de-sac): 3 suburban houses
	_build_smooth_road([
		Vector3(-18, 0, 24),
		Vector3(-18, 0, 48),
		Vector3(-18, 0, 74),
		Vector3(-18, 0, 96),
	], 4.4, true, false)

	# Suburban Branch 3 (Northeast cul-de-sac): 3 suburban houses
	_build_smooth_road([
		Vector3(56, 0, -42),
		Vector3(56, 0, -68),
		Vector3(56, 0, -88),
		Vector3(106, 0, -88),
	], 4.4, true, false)

	# Industrial Access Road (Southeast Industrial Zone)
	_build_smooth_road([
		Vector3(28, 0, 24),
		Vector3(54, 0, 40),
		Vector3(80, 0, 56),
		Vector3(114, 0, 56),
	], 5.0, true, true)

	# Extra Civic Boulevard connecting City Hall, Fire Station, Business Buildings & Public Library
	_build_smooth_road([
		Vector3(-56, 0, -42),
		Vector3(-28, 0, -42),
		Vector3(18, 0, -42),
		Vector3(56, 0, -42),
		Vector3(94, 0, -42),
	], 4.8, true, true)
	_build_smooth_road([
		Vector3(-28, 0, -24),
		Vector3(-28, 0, -42),
		Vector3(-28, 0, -72),
		Vector3(-28, 0, -110),
	], 4.8, true, true)

	# Northbound Highway Connector
	_build_smooth_road([
		Vector3(-12, 0, -24),
		Vector3(-12, 0, -68),
		Vector3(-12, 0, -110),
	], 5.2, true, true)

	# Mall Parkway & East Bypass up to Curved Highway
	_build_smooth_road([
		Vector3(28, 0, 0),
		Vector3(64, 0, 0),
		Vector3(94, 0, 0),
		Vector3(94, 0, -42),
		Vector3(94, 0, -110),
	], 5.4, true, true)

	# Zebra crosswalks around Town Square & Civic intersections
	_build_crosswalks()

	# Sweeping Curved 4-Lane Highway across the Island + Tunnels & Mountains
	_build_curved_highway()
	_build_terrain_hills_and_mountains()
	_build_tunnel(Vector3(-12, 0, -82), 0.0, 22.0)
	_build_tunnel(Vector3(-155, 0, -128), -1.32, 26.0)

	# City Center: Multi-tiered fountain + 3 Large Skyscraper Towers
	_build_town_square()
	_build_skyscraper("Apex Tower", Vector3(-11, 0, -11), 26.0, Color(0.24, 0.38, 0.56))
	_build_skyscraper("Horizon Tower", Vector3(12, 0, 12), 22.0, Color(0.32, 0.42, 0.52))
	_build_skyscraper("Civic Spire", Vector3(11, 0, -12), 19.0, Color(0.28, 0.34, 0.44))

	# Medium Residential & Business Ring around City Center
	_build_cottage("North Cottage", Vector3(-15, 0, -18), Color(0.86, 0.81, 0.72), Color(0.62, 0.26, 0.22), PI)
	_create_walkway(Vector3(-15, 0, -20.5), Vector3(-15, 0, -21.9))
	_build_cottage("East Residence", Vector3(18, 0, -18), Color(0.76, 0.82, 0.78), Color(0.26, 0.42, 0.56), PI)
	_create_walkway(Vector3(18, 0, -20.5), Vector3(18, 0, -21.9))
	_build_villa("South Villa", Vector3(-12, 0, 14.5))
	_create_walkway(Vector3(-12, 0, 11.2), Vector3(-12, 0, 3.0))

	_build_apartments(Vector3(16, 0, -56))
	_create_walkway(Vector3(16, 0, -48), Vector3(16, 0, -44.5))
	_build_apartments(Vector3(38, 0, -56))
	_create_walkway(Vector3(38, 0, -48), Vector3(38, 0, -44.5))
	_build_business_building("Metro Tech Hub", Vector3(-14, 0, -56), Color(0.26, 0.48, 0.64))
	_create_walkway(Vector3(-14, 0, -48), Vector3(-14, 0, -44.5))
	_build_business_building("Commerce Plaza", Vector3(68, 0, -56), Color(0.42, 0.36, 0.54))
	_create_walkway(Vector3(68, 0, -48), Vector3(68, 0, -44.5))

	# 10 Suburban Houses along the 3 Separate Suburban Branch Roads
	# Branch 1 (West, z=14): 4 houses
	_build_cottage("West Bungalow", Vector3(-39, 0, 6.5), Color(0.88, 0.78, 0.68), Color(0.32, 0.46, 0.34), 0.0)
	_create_walkway(Vector3(-39, 0, 9.2), Vector3(-39, 0, 11.8))
	_build_cottage("Maple House", Vector3(-62, 0, 21.5), Color(0.82, 0.84, 0.88), Color(0.45, 0.30, 0.24), PI)
	_create_walkway(Vector3(-62, 0, 18.8), Vector3(-62, 0, 16.2))
	_build_cottage("Pine Cottage", Vector3(-84, 0, 6.5), Color(0.84, 0.78, 0.68), Color(0.24, 0.42, 0.28), 0.0)
	_create_walkway(Vector3(-84, 0, 9.2), Vector3(-84, 0, 11.8))
	_build_cottage("Birch Cottage", Vector3(-102, 0, 21.5), Color(0.90, 0.84, 0.74), Color(0.52, 0.28, 0.22), PI)
	_create_walkway(Vector3(-102, 0, 18.8), Vector3(-102, 0, 16.2))

	# Branch 2 (South, x=-18): 3 houses
	_build_cottage("Oak Residence", Vector3(-26, 0, 42), Color(0.86, 0.82, 0.70), Color(0.34, 0.36, 0.48), PI * 0.5)
	_create_walkway(Vector3(-23.2, 0, 42), Vector3(-20.2, 0, 42))
	_build_cottage("Cedar House", Vector3(-10, 0, 64), Color(0.82, 0.86, 0.80), Color(0.28, 0.44, 0.38), -PI * 0.5)
	_create_walkway(Vector3(-12.8, 0, 64), Vector3(-15.8, 0, 64))
	_build_cottage("Willow House", Vector3(-26, 0, 86), Color(0.88, 0.80, 0.76), Color(0.48, 0.32, 0.28), PI * 0.5)
	_create_walkway(Vector3(-23.2, 0, 86), Vector3(-20.2, 0, 86))

	# Branch 3 (Northeast, z=-88): 3 houses
	_build_cottage("Meadow Home", Vector3(68, 0, -80), Color(0.85, 0.82, 0.72), Color(0.36, 0.46, 0.30), PI)
	_create_walkway(Vector3(68, 0, -82.8), Vector3(68, 0, -85.8))
	_build_cottage("Summit House", Vector3(88, 0, -96), Color(0.80, 0.84, 0.88), Color(0.26, 0.36, 0.52), 0.0)
	_create_walkway(Vector3(88, 0, -93.2), Vector3(88, 0, -90.2))
	_build_cottage("Ridge Villa", Vector3(104, 0, -80), Color(0.90, 0.84, 0.76), Color(0.56, 0.30, 0.24), PI)
	_create_walkway(Vector3(104, 0, -82.8), Vector3(104, 0, -85.8))

	# City Center Workplaces & Shop (all clear of roads, with connecting paths)
	_build_bakery(Vector3(-17, 0, -6.5))
	_create_walkway(Vector3(-17, 0, -3.5), Vector3(-17, 0, -2.6))
	_build_workshop(Vector3(17, 0, 7.5))
	_create_walkway(Vector3(17, 0, 4.2), Vector3(17, 0, 2.6))
	_build_general_store(Vector3(6.5, 0, -6.5))
	_create_walkway(Vector3(3.5, 0, -6.5), Vector3(2.6, 0, -6.5))

	# Town Services & Civic Buildings
	_build_police_station(Vector3(-37.5, 0, -6.5))
	_create_walkway(Vector3(-33.5, 0, -6.5), Vector3(-30.1, 0, -6.5))
	_build_hospital(Vector3(38.5, 0, -14))
	_create_walkway(Vector3(34.0, 0, -14), Vector3(30.1, 0, -14))
	_build_city_hall(Vector3(-44, 0, -55))
	_create_walkway(Vector3(-44, 0, -48), Vector3(-44, 0, -44.5))
	_build_fire_station(Vector3(-44, 0, -31))
	_create_walkway(Vector3(-44, 0, -36), Vector3(-44, 0, -39.5))
	_build_public_library(Vector3(54, 0, -55))
	_create_walkway(Vector3(54, 0, -48), Vector3(54, 0, -44.5))
	_build_school(Vector3(-48, 0, 38))
	_create_walkway(Vector3(-48, 0, 29), Vector3(-48, 0, 21))
	_build_gas_station(Vector3(24, 0, -94))
	_create_walkway(Vector3(24, 0, -100), Vector3(24, 0, -104))

	# Parks, Lake, Mall & Industrial Area
	_build_park(Vector3(15, 0, 21.5))
	_build_lake(Vector3(44, 0, 26))
	_build_shopping_mall(Vector3(64, 0, -18))
	_build_woodland_park(Vector3(12, 0, 54))
	_build_industrial_area(Vector3(96, 0, 68))

	# Streetlights along paths, road furniture (trash, bins, hydrants, fire extinguishers), and biomes
	_build_path_streetlights()
	_build_road_details()
	_build_biomes_and_foliage()


func _build_ocean_and_islands() -> void:
	# 2000x2000 surrounding ocean
	var ocean_mat := Mats.make_flat_material(Color(0.08, 0.30, 0.56), 0.12, 0.25)
	_create_visual_box_mat("OceanBase", Vector3(0, -0.65, 0), Vector3(2000, 0.2, 2000), ocean_mat)

	# Walkable town ground collider (covers active town + outer districts)
	var ground_body := StaticBody3D.new()
	ground_body.name = "IslandWalkCollider"
	ground_body.position = Vector3(0, -0.25, 0)
	var gcol := CollisionShape3D.new()
	var gshape := BoxShape3D.new()
	gshape.size = Vector3(1200, 0.5, 1200)
	gcol.shape = gshape
	ground_body.add_child(gcol)
	_nav_region.add_child(ground_body)

	# 1250x1250 Organic Non-Square Main Island (overlapping rounded lobes + sandy beaches)
	var sand_mat := Mats.make_textured_material(Color(0.78, 0.72, 0.52), 0.94, 0.0, 0.14, 1.2)
	var island_lobes := [
		[Vector3(0, 0, 0), 420.0],
		[Vector3(-260, 0, -180), 270.0],
		[Vector3(290, 0, -140), 280.0],
		[Vector3(-240, 0, 260), 260.0],
		[Vector3(260, 0, 240), 270.0],
		[Vector3(20, 0, -340), 240.0],
		[Vector3(-40, 0, 350), 230.0],
	]
	for lobe in island_lobes:
		var pos: Vector3 = lobe[0]
		var rad: float = lobe[1]
		_create_cylinder_disc(pos + Vector3(0, -0.35, 0), rad + 26.0, 0.40, sand_mat, 18)
		_create_cylinder_disc(pos + Vector3(0, -0.15, 0), rad, 0.30, _mat_grass, 18)

	# 5 Distant Surrounding Islands visible across the ocean
	var distant_islands := [
		[Vector3(-760, 0, -540), 110.0],
		[Vector3(780, 0, -480), 130.0],
		[Vector3(-720, 0, 620), 95.0],
		[Vector3(740, 0, 600), 120.0],
		[Vector3(40, 0, 800), 105.0],
	]
	for di in distant_islands:
		var dpos: Vector3 = di[0]
		var drad: float = di[1]
		_create_cylinder_disc(dpos + Vector3(0, -0.35, 0), drad + 18.0, 0.40, sand_mat, 14)
		_create_cylinder_disc(dpos + Vector3(0, -0.15, 0), drad, 0.30, _mat_grass, 14)
		_create_spruce_tree(dpos + Vector3(-15, 0, -10), 1.6)
		_create_oak_tree(dpos + Vector3(18, 0, 14), 1.5)
		_create_birch_tree(dpos + Vector3(-8, 0, 22), 1.4)


func _create_cylinder_disc(pos: Vector3, radius: float, height: float, mat: Material, segs: int = 16) -> void:
	var inst := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius + 6.0
	cyl.height = height
	cyl.radial_segments = segs
	inst.mesh = cyl
	inst.set_surface_override_material(0, mat)
	inst.position = pos
	_nav_region.add_child(inst)


func _build_curved_highway() -> void:
	# Sweeping, unexpected curved 4-lane highway across the island
	var hw_points := [
		Vector3(-420, 0, -50),
		Vector3(-250, 0, -135),
		Vector3(-90, 0, -112),
		Vector3(-12, 0, -110),
		Vector3(94, 0, -110),
		Vector3(240, 0, -75),
		Vector3(410, 0, 50),
	]
	_build_smooth_road(hw_points, 11.5, false, true)
	# Yellow center median line along the curved highway
	var curve := Curve3D.new()
	curve.bake_interval = 2.5
	for i in range(hw_points.size()):
		var pt: Vector3 = hw_points[i]
		var prev_pt: Vector3 = hw_points[maxi(0, i - 1)]
		var next_pt: Vector3 = hw_points[mini(hw_points.size() - 1, i + 1)]
		var tangent := (next_pt - prev_pt) * 0.25
		curve.add_point(pt, -tangent, tangent)
	var hw_len := curve.get_baked_length()
	var yellow_mat := Mats.make_flat_material(Color(0.95, 0.78, 0.20), 0.8)
	var seg_count := int(hw_len / 5.0)
	for s in range(seg_count):
		var a := curve.sample_baked(float(s) * 5.0)
		var b := curve.sample_baked(minf(hw_len, float(s + 1) * 5.0))
		var mid := (a + b) * 0.5
		var diff := b - a
		var line := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.24, 0.015, diff.length() + 0.2)
		line.mesh = box
		line.set_surface_override_material(0, yellow_mat)
		line.position = Vector3(mid.x, 0.038, mid.z)
		line.rotation.y = atan2(diff.x, diff.z)
		_nav_region.add_child(line)
	_add_location_label("Island Highway", Vector3(20, 3.0, -112))


func _add_road_nav_blocker(pos: Vector3, size: Vector3) -> void:
	# Invisible collider on layer 4 (ignored by NPCs & cars, baked into NavigationMesh to keep NPCs on sidewalks & crosswalks)
	var body := StaticBody3D.new()
	body.position = pos
	body.collision_layer = 4
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	_nav_region.add_child(body)


func _build_vehicles() -> void:
	# 1. SUV following Civic Boulevard -> Mall East Bypass -> Curved Highway -> North Arterial (exact road lines!)
	var suv := VehicleScript.new()
	_vehicles_root.add_child(suv)
	suv.setup(VehicleScript.CarClass.SUV, [
		Vector3(92.8, 0, -42.0),
		Vector3(92.8, 0, -76.0),
		Vector3(92.8, 0, -107.2),
		Vector3(40.0, 0, -107.2),
		Vector3(-12.0, 0, -107.2),
		Vector3(-29.2, 0, -107.2),
		Vector3(-29.2, 0, -72.0),
		Vector3(-29.2, 0, -42.0),
		Vector3(0.0, 0, -40.8),
		Vector3(45.0, 0, -40.8),
		Vector3(92.8, 0, -40.8),
	], 0.0, 9.5, _vehicles, _inhabitants_root)
	suv.pedestrian_hit.connect(_on_vehicle_hit_pedestrian)
	_vehicles.append(suv)

	# 2. Rich Luxury Sports Car following East Service Road -> North Service -> Mall Parkway (exact road lines!)
	var lux := VehicleScript.new()
	_vehicles_root.add_child(lux)
	lux.setup(VehicleScript.CarClass.LUXURY, [
		Vector3(1.5, 0, -22.8),
		Vector3(26.8, 0, -22.8),
		Vector3(26.8, 0, -10.0),
		Vector3(26.8, 0, 1.4),
		Vector3(60.0, 0, 1.4),
		Vector3(92.8, 0, 1.4),
		Vector3(92.8, 0, -40.8),
		Vector3(45.0, 0, -40.8),
		Vector3(1.5, 0, -40.8),
		Vector3(1.5, 0, -22.8),
	], 22.0, 11.5, _vehicles, _inhabitants_root)
	lux.pedestrian_hit.connect(_on_vehicle_hit_pedestrian)
	_vehicles.append(lux)

	# 3. Poor / Beater Car following West Service Road -> South Neighborhood -> RoadNorthSouth -> RoadEastWest (exact road lines!)
	var poor := VehicleScript.new()
	_vehicles_root.add_child(poor)
	poor.setup(VehicleScript.CarClass.POOR, [
		Vector3(-26.8, 0, -22.8),
		Vector3(-26.8, 0, 0.0),
		Vector3(-26.8, 0, 22.8),
		Vector3(-14.0, 0, 22.8),
		Vector3(-1.5, 0, 22.8),
		Vector3(-1.5, 0, 10.0),
		Vector3(-1.5, 0, -10.0),
		Vector3(-1.5, 0, -22.8),
		Vector3(-14.0, 0, -22.8),
	], 10.0, 7.0, _vehicles, _inhabitants_root)
	poor.pedestrian_hit.connect(_on_vehicle_hit_pedestrian)
	_vehicles.append(poor)


func _build_skyscraper(label_text: String, pos: Vector3, height: float, glass_col: Color) -> void:
	var root := _make_building_root(label_text, pos, 0.0)
	var frame_mat := Mats.make_textured_material(Color(0.24, 0.27, 0.32), 0.55, 0.45, 0.1, 1.0)
	var tower_glass := Mats.make_flat_material(glass_col, 0.15, 0.6, 0.25)
	# Podium base + main glass tower + spire crown
	_add_local_static_box(root, Vector3(0, 2.0, 0), Vector3(9.5, 4.0, 9.5), frame_mat)
	_add_local_static_box(root, Vector3(0, height * 0.5 + 2.0, 0), Vector3(7.6, height, 7.6), tower_glass)
	_add_local_visual_box(root, Vector3(0, height + 2.4, 0), Vector3(5.6, 1.2, 5.6), frame_mat)
	_add_local_visual_box(root, Vector3(0, height + 4.8, 0), Vector3(0.45, 4.0, 0.45), frame_mat)
	_add_location_label(label_text, pos + Vector3(0, height + 7.5, 0))


func _build_business_building(label_text: String, pos: Vector3, accent_col: Color) -> void:
	var root := _make_building_root(label_text, pos, 0.0)
	var wall_mat := Mats.make_textured_material(Color(0.84, 0.85, 0.88), 0.78, 0.1, 0.08, 1.0)
	var accent_mat := Mats.make_flat_material(accent_col, 0.4, 0.3)
	_add_local_static_box(root, Vector3(0, 3.2, 0), Vector3(11.0, 6.4, 7.4), wall_mat)
	_add_local_visual_box(root, Vector3(0, 6.6, 0), Vector3(11.4, 0.5, 7.8), accent_mat)
	for wy in [1.8, 4.4]:
		for wx in [-3.4, 0.0, 3.4]:
			_add_window(root, Vector3(wx, wy, 3.74), Vector2(1.8, 1.2))
	_add_location_label(label_text, pos + Vector3(0, 7.8, 0))


func _build_industrial_area(pos: Vector3) -> void:
	var steel_mat := Mats.make_textured_material(Color(0.44, 0.46, 0.48), 0.65, 0.4, 0.14, 1.6)
	var rust_roof := Mats.make_textured_material(Color(0.48, 0.28, 0.20), 0.85, 0.1, 0.16, 1.8)
	var concrete := Mats.make_textured_material(Color(0.56, 0.55, 0.52), 0.90, 0.0, 0.12, 1.8)

	# Concrete industrial yard pad
	_create_visual_box_mat("IndustrialPad", pos + Vector3(0, 0.02, 0), Vector3(42, 0.04, 34), concrete)

	# Steel Foundry with twin tall smokestacks
	var foundry := _make_building_root("SteelFoundry", pos + Vector3(-10, 0, -6), 0.0)
	_add_local_static_box(foundry, Vector3(0, 3.2, 0), Vector3(14, 6.4, 10), steel_mat)
	_add_gable_roof(foundry, Vector3(0, 7.4, 0), Vector3(14.6, 2.0, 10.6), rust_roof)
	_add_local_visual_box(foundry, Vector3(-4.0, 8.5, -2.5), Vector3(1.6, 7.0, 1.6), _mat_iron)
	_add_local_visual_box(foundry, Vector3(3.5, 8.5, -2.5), Vector3(1.6, 7.0, 1.6), _mat_iron)

	# Warehouses A & B
	_create_static_box_mat("WarehouseA", pos + Vector3(10, 2.6, -7), Vector3(13, 5.2, 9), steel_mat)
	_create_static_box_mat("WarehouseB", pos + Vector3(8, 2.4, 8), Vector3(14, 4.8, 8.5), rust_roof)

	# Shipping containers & crates
	var cont_colors := [Color(0.18, 0.42, 0.68), Color(0.78, 0.34, 0.18), Color(0.22, 0.54, 0.34)]
	for i in range(3):
		var c_mat := Mats.make_flat_material(cont_colors[i], 0.6, 0.3)
		_create_static_box_mat("Container_%d" % i, pos + Vector3(-12 + float(i) * 5.2, 1.3, 9), Vector3(4.2, 2.6, 2.6), c_mat)

	_add_location_label("Industrial District", pos + Vector3(0, 11.5, 0))


func _build_terrain_hills_and_mountains() -> void:
	# Elevated green hills (higher terrain) + rocky snow-capped mountain range
	var hill_mat := Mats.make_textured_material(Color(0.22, 0.40, 0.22), 0.94, 0.0, 0.08, 1.4)
	var rock_mat := Mats.make_textured_material(Color(0.42, 0.41, 0.40), 0.92, 0.0, 0.14, 2.2)
	var snow_mat := Mats.make_flat_material(Color(0.92, 0.94, 0.98), 0.75)

	# Elevated plateaus / hills (north, northwest, and east)
	var hills := [
		[Vector3(-12, 0, -82), 28.0, 7.5],
		[Vector3(-155, 0, -128), 34.0, 9.0],
		[Vector3(-210, 0, 60), 75.0, 6.0],
		[Vector3(210, 0, 120), 85.0, 7.0],
		[Vector3(180, 0, -190), 90.0, 10.0],
	]
	for h in hills:
		_create_cylinder_disc(h[0] + Vector3(0, h[2] * 0.5 - 0.5, 0), h[1], h[2], hill_mat, 14)

	# Mountains along northern & eastern island ridge
	var mountains := [
		[Vector3(-260, 0, -230), 65.0, 58.0],
		[Vector3(-120, 0, -240), 78.0, 72.0],
		[Vector3(40, 0, -250), 85.0, 82.0],
		[Vector3(210, 0, -220), 72.0, 66.0],
		[Vector3(290, 0, -40), 68.0, 60.0],
		[Vector3(280, 0, 170), 64.0, 52.0],
	]
	for m in mountains:
		var mpos: Vector3 = m[0]
		var mrad: float = m[1]
		var mh: float = m[2]
		var cone := MeshInstance3D.new()
		var mesh := CylinderMesh.new()
		mesh.top_radius = mrad * 0.14
		mesh.bottom_radius = mrad
		mesh.height = mh
		mesh.radial_segments = 10
		cone.mesh = mesh
		cone.set_surface_override_material(0, rock_mat)
		cone.position = mpos + Vector3(0, mh * 0.5 - 1.0, 0)
		_nav_region.add_child(cone)

		# Snow cap
		var cap := MeshInstance3D.new()
		var cmesh := CylinderMesh.new()
		cmesh.top_radius = 1.5
		cmesh.bottom_radius = mrad * 0.34
		cmesh.height = mh * 0.28
		cmesh.radial_segments = 10
		cap.mesh = cmesh
		cap.set_surface_override_material(0, snow_mat)
		cap.position = mpos + Vector3(0, mh * 0.85, 0)
		_nav_region.add_child(cap)


func _build_tunnel(pos: Vector3, rot_y: float, length: float) -> void:
	var root := _make_building_root("RoadTunnel", pos, rot_y)
	var tunnel_mat := Mats.make_textured_material(Color(0.32, 0.33, 0.36), 0.90, 0.0, 0.14, 1.8)
	var light_mat := Mats.make_flat_material(Color(1.0, 0.72, 0.28), 0.3, 0.0, 1.8)
	# Left/right concrete tunnel walls + roof slab (cars & roads pass cleanly through the center)
	_add_local_static_box(root, Vector3(-4.2, 2.5, 0), Vector3(1.4, 5.0, length), tunnel_mat)
	_add_local_static_box(root, Vector3(4.2, 2.5, 0), Vector3(1.4, 5.0, length), tunnel_mat)
	_add_local_static_box(root, Vector3(0, 5.3, 0), Vector3(9.8, 1.2, length), tunnel_mat)
	# Interior glowing orange tunnel lights
	for tz in [-length * 0.3, 0.0, length * 0.3]:
		_add_local_visual_box(root, Vector3(0, 4.55, tz), Vector3(1.2, 0.18, 0.6), light_mat)


func _on_vehicle_hit_pedestrian(char_node: Node, vehicle_label: String) -> void:
	if char_node.has_method("trigger_car_hit"):
		char_node.trigger_car_hit(vehicle_label)
	var cid := str(char_node.name)
	_backend.send_pedestrian_injured(cid, vehicle_label)

	# Nearby bystanders react dramatically!
	for other_id in _inhabitants:
		if other_id == cid:
			continue
		var bystander: InhabitantScript = _inhabitants[other_id]
		if bystander.global_position.distance_to(char_node.global_position) < 16.0:
			bystander.show_drama_reaction("OMG! Are you okay?!", 4.5)


func _build_city_hall(pos: Vector3) -> void:
	var root := _make_building_root("CityHall", pos, 0.0)
	var marble := Mats.make_textured_material(Color(0.90, 0.89, 0.86), 0.72, 0.05, 0.07, 1.0)
	var dome_mat := Mats.make_flat_material(Color(0.78, 0.66, 0.30), 0.35, 0.75)
	_add_local_static_box(root, Vector3(0, 2.6, 0), Vector3(12.0, 5.2, 8.0), marble)
	_add_local_visual_box(root, Vector3(0, 5.5, 0), Vector3(12.6, 0.6, 8.6), _mat_stone)
	_add_local_visual_box(root, Vector3(0, 6.4, 0), Vector3(4.4, 1.4, 4.4), marble)
	_add_local_visual_box(root, Vector3(0, 7.5, 0), Vector3(2.8, 1.0, 2.8), dome_mat)
	for cx in [-3.6, -1.2, 1.2, 3.6]:
		_add_local_visual_box(root, Vector3(cx, 2.2, 4.3), Vector3(0.45, 4.4, 0.45), marble)
	_add_local_visual_box(root, Vector3(0, 1.3, 4.05), Vector3(2.4, 2.5, 0.12), _mat_dark_wood)
	_add_location_label("City Hall", pos + Vector3(0, 9.0, 0))


func _build_fire_station(pos: Vector3) -> void:
	var root := _make_building_root("FireStation", pos, PI)
	var red_brick := Mats.make_textured_material(Color(0.68, 0.24, 0.20), 0.85, 0.0, 0.14, 1.8)
	_add_local_static_box(root, Vector3(0, 2.2, 0), Vector3(10.0, 4.4, 7.0), red_brick)
	_add_local_visual_box(root, Vector3(-2.4, 1.5, 3.55), Vector3(2.8, 2.8, 0.12), _mat_iron)
	_add_local_visual_box(root, Vector3(2.4, 1.5, 3.55), Vector3(2.8, 2.8, 0.12), _mat_iron)
	_add_local_visual_box(root, Vector3(3.6, 5.2, -1.5), Vector3(2.2, 2.2, 2.2), red_brick)
	var siren := Mats.make_flat_material(Color(1.0, 0.22, 0.18), 0.2, 0.0, 1.6)
	_add_local_visual_box(root, Vector3(0, 4.6, 3.2), Vector3(1.8, 0.4, 0.4), siren)
	_add_location_label("Fire Station", pos + Vector3(0, 7.0, 0))


func _build_public_library(pos: Vector3) -> void:
	var root := _make_building_root("PublicLibrary", pos, 0.0)
	var sandstone := Mats.make_textured_material(Color(0.84, 0.77, 0.64), 0.82, 0.0, 0.09, 1.4)
	_add_local_static_box(root, Vector3(0, 2.2, 0), Vector3(11.0, 4.4, 7.5), sandstone)
	_add_gable_roof(root, Vector3(0, 5.2, 0), Vector3(11.6, 1.6, 8.1), _mat_iron)
	_add_local_visual_box(root, Vector3(0, 1.8, 3.8), Vector3(5.2, 3.0, 0.12), _mat_glass)
	_add_location_label("Public Library", pos + Vector3(0, 6.8, 0))


func _build_apartments(pos: Vector3) -> void:
	var root := _make_building_root("SunsetApartments", pos, 0.0)
	var brick := Mats.make_textured_material(Color(0.72, 0.48, 0.36), 0.86, 0.0, 0.12, 1.6)
	_add_local_static_box(root, Vector3(0, 4.2, 0), Vector3(10.5, 8.4, 7.0), brick)
	_add_local_visual_box(root, Vector3(0, 8.5, 0), Vector3(11.0, 0.4, 7.5), _mat_stone)
	for fy in [1.8, 4.2, 6.6]:
		for fx in [-3.4, 0.0, 3.4]:
			_add_window(root, Vector3(fx, fy, 3.53), Vector2(1.4, 1.1))
	_add_location_label("Sunset Apartments", pos + Vector3(0, 9.6, 0))


func _build_school(pos: Vector3) -> void:
	var root := _make_building_root("TownSchool", pos, PI)
	var wall := Mats.make_textured_material(Color(0.86, 0.68, 0.48), 0.85, 0.0, 0.10, 1.5)
	_add_local_static_box(root, Vector3(0, 2.2, 0), Vector3(13.0, 4.4, 7.2), wall)
	_add_gable_roof(root, Vector3(0, 5.2, 0), Vector3(13.6, 1.6, 7.8), _mat_dark_wood)
	_add_local_visual_box(root, Vector3(0, 6.4, 0), Vector3(2.0, 1.8, 2.0), wall)
	for sx in [-4.2, -1.8, 1.8, 4.2]:
		_add_window(root, Vector3(sx, 2.3, 3.63), Vector2(1.3, 1.2))
	_add_location_label("Town School", pos + Vector3(0, 8.2, 0))


func _build_gas_station(pos: Vector3) -> void:
	var root := _make_building_root("HighwayGasStation", pos, PI)
	var shop_mat := Mats.make_textured_material(Color(0.92, 0.92, 0.94), 0.78, 0.0, 0.08, 1.0)
	var canopy_mat := Mats.make_flat_material(Color(0.18, 0.48, 0.78), 0.4, 0.2)
	var pump_mat := Mats.make_flat_material(Color(0.88, 0.24, 0.20), 0.5, 0.2)
	_add_local_static_box(root, Vector3(0, 1.6, -2.5), Vector3(7.5, 3.2, 4.5), shop_mat)
	_add_local_visual_box(root, Vector3(0, 3.6, 3.5), Vector3(10.0, 0.5, 5.0), canopy_mat)
	for px in [-3.2, 3.2]:
		_add_local_visual_box(root, Vector3(px, 1.8, 3.5), Vector3(0.4, 3.6, 0.4), _mat_stone)
		_add_local_visual_box(root, Vector3(px * 0.5, 0.85, 3.5), Vector3(0.8, 1.7, 0.6), pump_mat)
	_add_location_label("Highway Gas Station", pos + Vector3(0, 5.2, 0))


func _build_shopping_mall(pos: Vector3) -> void:
	var root := _make_building_root("GrandviewMall", pos, 0.0)
	var facade_mat := Mats.make_textured_material(Color(0.84, 0.82, 0.78), 0.78, 0.05, 0.08, 1.2)
	var trim_mat := Mats.make_textured_material(Color(0.24, 0.28, 0.34), 0.65, 0.2, 0.10, 1.0)

	# Main mall hall + left & right wings + skylight roof
	_add_local_static_box(root, Vector3(0, 3.0, -2.0), Vector3(22.0, 6.0, 11.0), facade_mat)
	_add_local_static_box(root, Vector3(-13.5, 2.4, -0.5), Vector3(7.0, 4.8, 9.0), facade_mat)
	_add_local_static_box(root, Vector3(13.5, 2.4, -0.5), Vector3(7.0, 4.8, 9.0), facade_mat)
	_add_local_visual_box(root, Vector3(0, 6.2, -2.0), Vector3(14.0, 0.6, 5.5), _mat_glass)
	_add_local_visual_box(root, Vector3(0, 6.05, -2.0), Vector3(22.6, 0.35, 11.6), trim_mat)

	# Central double-height glass atrium entrance
	_add_local_visual_box(root, Vector3(0, 2.4, 3.6), Vector3(7.2, 4.6, 0.2), _mat_glass)
	_add_local_visual_box(root, Vector3(0, 4.9, 4.3), Vector3(9.0, 0.4, 2.0), trim_mat)

	# Colorful storefront signs along the mall front
	var sign_colors := [Color(0.92, 0.32, 0.28), Color(0.22, 0.64, 0.88), Color(0.94, 0.72, 0.20), Color(0.32, 0.74, 0.48)]
	var sign_x := [-13.5, -6.5, 6.5, 13.5]
	for i in range(4):
		var s_mat := Mats.make_flat_material(sign_colors[i], 0.4, 0.1, 0.45)
		_add_local_visual_box(root, Vector3(sign_x[i], 3.8, 4.1), Vector3(4.2, 0.75, 0.2), s_mat)

	# Large paved parking lot out front with painted stalls
	_add_local_visual_box(root, Vector3(0, 0.025, 10.5), Vector3(32.0, 0.04, 10.5), _mat_asphalt)
	var line_mat := Mats.make_flat_material(Color(0.90, 0.90, 0.86), 0.8)
	for sx in range(-12, 14, 3):
		_add_local_visual_box(root, Vector3(float(sx), 0.05, 11.8), Vector3(0.14, 0.01, 3.4), line_mat)
		_add_local_visual_box(root, Vector3(float(sx), 0.05, 7.6), Vector3(0.14, 0.01, 3.0), line_mat)

	_create_lamppost(pos + Vector3(-14, 0, 15.0), PI)
	_create_lamppost(pos + Vector3(14, 0, 15.0), PI)
	_create_bush(pos + Vector3(-6.0, 0, 4.8), 0.85, Color(0.18, 0.48, 0.22))
	_create_bush(pos + Vector3(6.0, 0, 4.8), 0.85, Color(0.18, 0.48, 0.22))
	_add_location_label("Grandview Mall", pos + Vector3(0, 7.4, 0))


func _build_woodland_park(pos: Vector3) -> void:
	var lawn_mat := Mats.make_textured_material(Color(0.19, 0.45, 0.22), 0.95, 0.0, 0.09, 1.3)
	_create_visual_box_mat("WoodlandLawn", pos + Vector3(0, 0.02, 0), Vector3(36, 0.04, 28), lawn_mat)

	# Irregular winding gravel/stone pathways (not a rigid grid!)
	var p0 := pos + Vector3(-17, 0, 12)
	var p1 := pos + Vector3(-7, 0, 5)
	var p2 := pos + Vector3(2, 0, 1)
	var p3 := pos + Vector3(11, 0, -6)
	var p4 := pos + Vector3(16, 0, -12)
	var p5 := pos + Vector3(-4, 0, -9)
	_create_walkway(p0, p1)
	_create_walkway(p1, p2)
	_create_walkway(p2, p3)
	_create_walkway(p3, p4)
	_create_walkway(p1, p5)

	# Wooden Gazebo at the heart of the park
	_create_visual_box_mat("GazeboDeck", p2 + Vector3(0, 0.14, 0), Vector3(4.2, 0.28, 4.2), _mat_wood)
	for gx in [-1.7, 1.7]:
		for gz in [-1.7, 1.7]:
			_create_static_box_mat("GazeboPost", p2 + Vector3(gx, 1.4, gz), Vector3(0.24, 2.5, 0.24), _mat_dark_wood)
	_add_gable_roof(_nav_region, p2 + Vector3(0, 3.3, 0), Vector3(4.8, 1.4, 4.8), _mat_dark_wood)

	# Small duck pond
	var pond_water := Mats.make_flat_material(Color(0.20, 0.54, 0.78), 0.1, 0.1, 0.2)
	_create_visual_box_mat("ParkPondShore", pos + Vector3(-9, 0.025, -6), Vector3(7.4, 0.04, 5.6), _mat_stone)
	_create_static_box_mat("ParkPondWater", pos + Vector3(-9, 0.10, -6), Vector3(6.0, 0.20, 4.2), pond_water)

	_create_bench(p1 + Vector3(1.5, 0, -1.6), 0.4)
	_create_bench(p3 + Vector3(-1.4, 0, 1.8), -0.5)
	_create_lamppost(p1 + Vector3(-1.6, 0, 1.4), 0.6)
	_create_lamppost(p3 + Vector3(1.6, 0, -1.4), -2.2)

	# Irregular clusters of birch, oak, and bushes inside the park
	_create_birch_tree(pos + Vector3(-13, 0, -10), 1.1)
	_create_birch_tree(pos + Vector3(-11, 0, -1), 0.95)
	_create_oak_tree(pos + Vector3(8, 0, 9), 1.2)
	_create_oak_tree(pos + Vector3(14, 0, 4), 1.05)
	_create_spruce_tree(pos + Vector3(-14, 0, 8), 1.1)
	_create_spruce_tree(pos + Vector3(13, 0, -9), 1.25)
	_create_flowerbed(p2 + Vector3(3.4, 0, 2.2))
	_create_flowerbed(p5 + Vector3(2.2, 0, -1.8))
	_add_location_label("Woodland Park", pos + Vector3(0, 4.8, 0))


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


func _build_smooth_road(control_points: Array, width: float, add_sidewalks: bool = true, add_dashes: bool = true) -> void:
	if control_points.size() < 2:
		return

	var curve := Curve3D.new()
	curve.bake_interval = 1.5
	for i in range(control_points.size()):
		var pt: Vector3 = control_points[i]
		var prev_pt: Vector3 = control_points[maxi(0, i - 1)]
		var next_pt: Vector3 = control_points[mini(control_points.size() - 1, i + 1)]
		var tangent := (next_pt - prev_pt) * 0.25
		curve.add_point(pt, -tangent, tangent)

	var total_len := curve.get_baked_length()
	if total_len < 0.5:
		return

	var step := 2.4
	var count := maxi(2, int(ceil(total_len / step)))
	var samples: Array[Vector3] = []
	for s in range(count + 1):
		var d := minf(total_len, float(s) * (total_len / float(count)))
		samples.append(curve.sample_baked(d))

	var line_mat := Mats.make_flat_material(Color(0.86, 0.82, 0.64), 0.8)
	var curb_width := width + 3.6  # Bigger 1.8m sidewalks on each side

	for i in range(samples.size()):
		var p := samples[i]
		# Seamless circular road & sidewalk joint cap at every sample point
		var cap := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = width * 0.5
		cyl.bottom_radius = width * 0.5
		cyl.height = 0.032
		cyl.radial_segments = 12
		cap.mesh = cyl
		cap.set_surface_override_material(0, _mat_asphalt)
		cap.position = Vector3(p.x, 0.016, p.z)
		_nav_region.add_child(cap)

		if add_sidewalks:
			var curb_cap := MeshInstance3D.new()
			var ccyl := CylinderMesh.new()
			ccyl.top_radius = curb_width * 0.5
			ccyl.bottom_radius = curb_width * 0.5
			ccyl.height = 0.022
			ccyl.radial_segments = 12
			curb_cap.mesh = ccyl
			curb_cap.set_surface_override_material(0, _mat_stone)
			curb_cap.position = Vector3(p.x, 0.011, p.z)
			_nav_region.add_child(curb_cap)

		if i == samples.size() - 1:
			continue

		var a := samples[i]
		var b := samples[i + 1]
		var diff := b - a
		var seg_len := Vector2(diff.x, diff.z).length()
		if seg_len < 0.05:
			continue
		var mid := (a + b) * 0.5
		var angle := atan2(diff.x, diff.z)

		if add_sidewalks:
			var curb := MeshInstance3D.new()
			var cbox := BoxMesh.new()
			cbox.size = Vector3(curb_width, 0.022, seg_len + 0.1)
			curb.mesh = cbox
			curb.set_surface_override_material(0, _mat_stone)
			curb.position = Vector3(mid.x, 0.011, mid.z)
			curb.rotation.y = angle
			_nav_region.add_child(curb)

		var road := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(width, 0.032, seg_len + 0.1)
		road.mesh = box
		road.set_surface_override_material(0, _mat_asphalt)
		road.position = Vector3(mid.x, 0.016, mid.z)
		road.rotation.y = angle
		_nav_region.add_child(road)

		if add_dashes and i % 2 == 0:
			var dash := MeshInstance3D.new()
			var dbox := BoxMesh.new()
			dbox.size = Vector3(0.16, 0.01, minf(1.5, seg_len * 0.7))
			dash.mesh = dbox
			dash.set_surface_override_material(0, line_mat)
			dash.position = Vector3(mid.x, 0.036, mid.z)
			dash.rotation.y = angle
			_nav_region.add_child(dash)


func _build_road_details() -> void:
	# Trash bins + litter bags, fire hydrants, fire extinguishers, road signs, and storm drains
	var bin_spots := [
		Vector3(-5.8, 0, -4.8), Vector3(5.8, 0, 4.8), Vector3(-16.5, 0, -3.2),
		Vector3(3.2, 0, -11.5), Vector3(16.5, 0, 3.2), Vector3(48.0, 0, -2.8),
		Vector3(64.0, 0, -3.2), Vector3(-25.4, 0, 14.0), Vector3(14.0, 0, 18.0),
		Vector3(8.0, 0, 65.5), Vector3(-31.0, 0, -11.5), Vector3(31.0, 0, -11.5),
	]
	for i in range(bin_spots.size()):
		_create_trash_bin(bin_spots[i], i % 3 == 0)

	var hydrant_spots := [
		Vector3(3.2, 0, -8.0), Vector3(-3.2, 0, 8.5), Vector3(-25.2, 0, -8.0),
		Vector3(25.2, 0, -6.0), Vector3(42.0, 0, 2.8), Vector3(-40.0, 0, 18.8),
		Vector3(-11.2, 0, 38.0),
	]
	for hp in hydrant_spots:
		_create_fire_hydrant(hp)

	# Fire extinguishers mounted near public buildings & shops
	var ext_spots := [
		Vector3(-14.2, 0, -3.6), Vector3(14.2, 0, 4.4), Vector3(5.6, 0, -9.0),
		Vector3(58.0, 0, -13.0), Vector3(-34.0, 0, -11.5), Vector3(35.0, 0, -11.5),
	]
	for ep in ext_spots:
		_create_fire_extinguisher(ep)

	# Stop / street signs at key intersections
	for sp in [
		[Vector3(3.2, 0, -21.2), 0.0],
		[Vector3(-25.2, 0, -21.2), PI * 0.5],
		[Vector3(30.8, 0, -2.8), -PI * 0.5],
		[Vector3(-5.2, 0, 26.8), PI],
	]:
		_create_road_sign(sp[0], sp[1])

	# Storm drains / manholes along roadways
	var drain_mat := Mats.make_flat_material(Color(0.14, 0.15, 0.17), 0.5, 0.7)
	for dp in [
		Vector3(1.8, 0.032, -16.0), Vector3(-1.8, 0.032, 16.0),
		Vector3(38.0, 0.032, 1.5), Vector3(-12.5, 0.032, -45.0),
	]:
		_create_visual_box_mat("StormDrain", dp, Vector3(0.75, 0.01, 0.75), drain_mat)


func _create_trash_bin(pos: Vector3, with_litter: bool) -> void:
	var bin_mat := Mats.make_textured_material(Color(0.18, 0.36, 0.24), 0.75, 0.1, 0.15, 0.8)
	var lid_mat := Mats.make_flat_material(Color(0.15, 0.16, 0.18), 0.6, 0.2)
	_create_static_box_mat("TrashBin", pos + Vector3(0, 0.45, 0), Vector3(0.55, 0.9, 0.55), bin_mat)
	_create_visual_box_mat("TrashLid", pos + Vector3(0, 0.94, 0), Vector3(0.60, 0.08, 0.60), lid_mat)
	if with_litter:
		var bag_mat := Mats.make_flat_material(Color(0.12, 0.13, 0.15), 0.5)
		_create_visual_box_mat("TrashBag", pos + Vector3(0.52, 0.22, 0.15), Vector3(0.42, 0.42, 0.38), bag_mat)
		var paper_mat := Mats.make_flat_material(Color(0.88, 0.86, 0.80), 0.9)
		_create_visual_box_mat("Litter", pos + Vector3(-0.45, 0.03, 0.38), Vector3(0.22, 0.02, 0.16), paper_mat)


func _create_fire_hydrant(pos: Vector3) -> void:
	var red_mat := Mats.make_flat_material(Color(0.85, 0.16, 0.16), 0.4, 0.2)
	var cap_mat := Mats.make_flat_material(Color(0.75, 0.78, 0.82), 0.3, 0.7)
	var body := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.16
	cyl.bottom_radius = 0.19
	cyl.height = 0.72
	body.mesh = cyl
	body.set_surface_override_material(0, red_mat)
	body.position = pos + Vector3(0, 0.36, 0)
	_nav_region.add_child(body)
	_create_visual_box_mat("HydrantNozzles", pos + Vector3(0, 0.48, 0), Vector3(0.48, 0.12, 0.12), cap_mat)
	_create_visual_box_mat("HydrantCap", pos + Vector3(0, 0.76, 0), Vector3(0.20, 0.10, 0.20), cap_mat)


func _create_fire_extinguisher(pos: Vector3) -> void:
	var red_mat := Mats.make_flat_material(Color(0.86, 0.14, 0.14), 0.35, 0.3)
	var post_mat := Mats.make_flat_material(Color(0.25, 0.27, 0.30), 0.5, 0.5)
	_create_visual_box_mat("ExtStand", pos + Vector3(0, 0.55, 0), Vector3(0.14, 1.1, 0.14), post_mat)
	var cyl_inst := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.10
	cyl.bottom_radius = 0.10
	cyl.height = 0.52
	cyl_inst.mesh = cyl
	cyl_inst.set_surface_override_material(0, red_mat)
	cyl_inst.position = pos + Vector3(0, 0.72, 0.12)
	_nav_region.add_child(cyl_inst)


func _create_road_sign(pos: Vector3, rot_y: float) -> void:
	var root := _make_building_root("RoadSign", pos, rot_y)
	_add_local_visual_box(root, Vector3(0, 1.25, 0), Vector3(0.10, 2.5, 0.10), _mat_iron)
	var sign_mat := Mats.make_flat_material(Color(0.82, 0.16, 0.16), 0.5)
	_add_local_visual_box(root, Vector3(0, 2.35, 0.06), Vector3(0.55, 0.55, 0.06), sign_mat)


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
	box.size = Vector3(2.4, 0.03, length + 0.6)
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
		[Vector3(-14.8, 0, -42.0), PI * 0.5],
		[Vector3(-9.2, 0, -64.0), -PI * 0.5],
		[Vector3(38.0, 0, -2.8), 0.0],
		[Vector3(-42.0, 0, 15.5), 0.0],
		[Vector3(-61.5, 0, 4.0), -PI * 0.5],
		[Vector3(-5.5, 0, 44.0), -PI * 0.5],
		[Vector3(18.0, 0, 65.5), 0.0],
	]
	for item in lamps:
		_create_lamppost(item[0], item[1])


func _is_clear_for_foliage(px: float, pz: float) -> bool:
	# Keep clear of roads, highway, Town Square, Mall, Hospital, Police, Lake, and house plots
	if pz < -72.0:
		return false
	if absf(px) < 4.5 and absf(pz) < 28.0:
		return false
	if absf(pz) < 4.5 and px > -30.0 and px < 85.0:
		return false
	if absf(px + 28.0) < 4.0 and pz > -26.0 and pz < 34.0:
		return false
	if absf(px - 28.0) < 4.0 and pz > -26.0 and pz < 34.0:
		return false
	if absf(pz + 24.0) < 4.0 and px > -31.0 and px < 31.0:
		return false
	if absf(pz - 24.0) < 4.0 and px > -31.0 and px < 4.0:
		return false
	if absf(px + 12.0) < 4.2 and pz < -22.0 and pz > -78.0:
		return false
	if absf(px - 82.0) < 4.2 and pz < 4.0 and pz > -78.0:
		return false
	if absf(pz - 18.0) < 3.8 and px > -67.0 and px < -26.0:
		return false
	if absf(px + 64.0) < 3.8 and pz > -14.0 and pz < 42.0:
		return false
	if absf(px + 8.0) < 3.8 and pz > 22.0 and pz < 70.0:
		return false
	if absf(pz - 68.0) < 3.8 and px > -10.0 and px < 40.0:
		return false
	# Keep clear of central buildings, Mall, Hospital, Police, Lake, and Woodland Park
	if px > -23.0 and px < 24.0 and pz > -22.0 and pz < 36.0:
		return false
	if px > 42.0 and px < 86.0 and pz > -28.0 and pz < 2.0:
		return false
	if px > 29.0 and px < 56.0 and pz > 15.0 and pz < 42.0:
		return false
	if px > -44.0 and px < -30.0 and pz > -21.0 and pz < 35.0:
		return false
	if px > 31.0 and px < 46.0 and pz > -21.0 and pz < -7.0:
		return false
	if px > -9.0 and px < 29.0 and pz > 37.0 and pz < 67.0:
		return false
	return true


func _build_biomes_and_foliage() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 202612

	# 1. Irregular dense tree biomes across the 1250x1250 Main Island (340+ trees)
	var placed_trees := 0
	var attempts := 0
	while placed_trees < 340 and attempts < 2400:
		attempts += 1
		var tx := rng.randf_range(-380.0, 380.0)
		var tz := rng.randf_range(-340.0, 360.0)
		if Vector2(tx, tz).length() > 410.0:
			continue
		if absf(tz + 110.0) < 18.0:
			continue
		if absf(tx) < 110.0 and absf(tz) < 100.0 and not _is_clear_for_foliage(tx, tz):
			continue
		var scale_f := rng.randf_range(0.85, 1.55)
		if tz < -30.0:
			if rng.randf() < 0.8:
				_create_spruce_tree(Vector3(tx, 0, tz), scale_f)
			else:
				_create_oak_tree(Vector3(tx, 0, tz), scale_f)
		elif tx > 18.0 and tz > 8.0:
			if rng.randf() < 0.72:
				_create_birch_tree(Vector3(tx, 0, tz), scale_f)
			else:
				_create_oak_tree(Vector3(tx, 0, tz), scale_f)
		else:
			var roll := rng.randf()
			if roll < 0.65:
				_create_oak_tree(Vector3(tx, 0, tz), scale_f)
			elif roll < 0.85:
				_create_birch_tree(Vector3(tx, 0, tz), scale_f)
			else:
				_create_spruce_tree(Vector3(tx, 0, tz), scale_f)
		placed_trees += 1

	# 2. Bushes & flowering shrubs around buildings, roadsides, and countryside (165+ bushes)
	var fixed_bushes := [
		Vector3(-33.5, 0, -10.5), Vector3(-33.5, 0, -2.5), Vector3(34.5, 0, -18.5),
		Vector3(34.5, 0, -9.5), Vector3(29.5, 0, 31.5), Vector3(31.5, 0, 19.5),
		Vector3(-19.5, 0, 13.0), Vector3(-11.0, 0, 13.0), Vector3(-21.5, 0, -6.5),
		Vector3(21.5, 0, 7.5), Vector3(12.5, 0, -11.5),
	]
	for i in range(fixed_bushes.size()):
		var col := Color(0.16, 0.45, 0.20) if i % 2 == 0 else Color(0.22, 0.50, 0.24)
		_create_bush(fixed_bushes[i], 0.75 + float(i % 2) * 0.2, col)

	var placed_bushes := 0
	var b_attempts := 0
	while placed_bushes < 160 and b_attempts < 1000:
		b_attempts += 1
		var bx := rng.randf_range(-240.0, 240.0)
		var bz := rng.randf_range(-220.0, 240.0)
		if absf(bz + 110.0) < 14.0:
			continue
		if absf(bx) < 110.0 and absf(bz) < 100.0 and not _is_clear_for_foliage(bx, bz):
			continue
		var col := Color(0.15, 0.43, 0.20) if placed_bushes % 2 == 0 else Color(0.22, 0.52, 0.24)
		_create_bush(Vector3(bx, 0, bz), rng.randf_range(0.62, 1.18), col)
		placed_bushes += 1

	# 3. Grass tufts scattered across open fields (300+ tufts)
	var placed_grass := 0
	var g_attempts := 0
	while placed_grass < 300 and g_attempts < 1500:
		g_attempts += 1
		var gx := rng.randf_range(-100.0, 100.0)
		var gz := rng.randf_range(-70.0, 98.0)
		if not _is_clear_for_foliage(gx, gz):
			continue
		_create_grass_tuft(Vector3(gx, 0, gz))
		placed_grass += 1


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
	nav_mesh.filter_baking_aabb = AABB(Vector3(-120, -2, -130), Vector3(240, 20, 240))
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
	for v in _vehicles:
		v.set_simulation_paused(_paused, _speed_multiplier)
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


func _on_inhabitant_teleported(char_data: Dictionary) -> void:
	var cid := str(char_data.get("id", ""))
	if not _inhabitants.has(cid):
		return
	var node: InhabitantScript = _inhabitants[cid]
	node.apply_backend_state(char_data)
	var pos_dict: Dictionary = char_data.get("position", {})
	var target_pos := Vector3(
		float(pos_dict.get("x", 0.0)),
		0.0,
		float(pos_dict.get("z", 0.0))
	)
	node.teleport_to(target_pos)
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

	# Streetlamps, vehicle headlights & warm windows glow brighter at dusk and night
	var night_factor := 1.0 - daylight
	for lamp in _lamp_lights:
		lamp.light_energy = night_factor * 1.6
	for v in _vehicles:
		v.set_night_factor(night_factor)
	for w_mat in _window_mats:
		w_mat.emission_energy_multiplier = lerpf(0.25, 1.35, night_factor)

	if _world_env and _world_env.environment:
		_world_env.environment.background_color = Color(0.05, 0.07, 0.14).lerp(Color(0.45, 0.65, 0.88), daylight)
		_world_env.environment.ambient_light_color = Color(0.22, 0.28, 0.45).lerp(Color(0.75, 0.80, 0.90), daylight)
		_world_env.environment.ambient_light_energy = lerpf(0.38, 0.85, daylight)
