extends Node3D

## Controllable 3D RTS-style camera rig (WASD/Arrows pan, Right-drag or Q/E rotate, Wheel zoom).

@export var pan_speed: float = 75.0
@export var rotate_speed: float = 1.8
@export var zoom_step: float = 12.0
@export var min_zoom: float = 8.0
@export var max_zoom: float = 300.0
@export var max_camera_radius: float = 640.0

var _target_zoom: float = 22.0
var _rotating: bool = false

@onready var _camera: Camera3D = $Camera3D


func _ready() -> void:
	_apply_zoom()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			_rotating = event.pressed
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_target_zoom = clampf(_target_zoom - zoom_step, min_zoom, max_zoom)
			_apply_zoom()
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_target_zoom = clampf(_target_zoom + zoom_step, min_zoom, max_zoom)
			_apply_zoom()
	elif event is InputEventMouseMotion and _rotating:
		rotation.y -= event.relative.x * 0.006


func _process(delta: float) -> void:
	# Do not steal WASD when typing in UI text fields
	if get_viewport().gui_get_focus_owner() is TextEdit or get_viewport().gui_get_focus_owner() is LineEdit:
		return

	var move_input := Vector2.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		move_input.y -= 1.0
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		move_input.y += 1.0
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		move_input.x -= 1.0
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		move_input.x += 1.0

	if move_input.length_squared() > 0.0:
		move_input = move_input.normalized()
		var forward := Vector3(sin(rotation.y), 0.0, cos(rotation.y))
		var right := Vector3(cos(rotation.y), 0.0, -sin(rotation.y))
		var offset := (forward * move_input.y + right * move_input.x) * pan_speed * delta
		global_position.x += offset.x
		global_position.z += offset.z
		var radial := Vector2(global_position.x, global_position.z)
		if radial.length() > max_camera_radius:
			radial = radial.normalized() * max_camera_radius
			global_position.x = radial.x
			global_position.z = radial.y

	if Input.is_key_pressed(KEY_Q):
		rotation.y += rotate_speed * delta
	if Input.is_key_pressed(KEY_E):
		rotation.y -= rotate_speed * delta


func _apply_zoom() -> void:
	if _camera == null:
		return
	_camera.position = Vector3(0.0, _target_zoom * 0.72, _target_zoom * 0.78)
	_camera.look_at(global_position, Vector3.UP)
