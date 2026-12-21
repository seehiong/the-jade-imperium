extends Node3D
class_name RTSCamera
## RTS camera rig (AoE-style). The rig sits on the ground at the point the camera looks at;
## the Camera3D child stands back from it at `_zoom_dist`, pitched by zoom plus the player's tilt.
##
## Controls (CONTROLS_TEXT is the player-facing copy):
##   Arrow keys / screen edges        pan (speed scales with zoom; edge scroll can be turned off)
##   Middle-drag                      drag the map; a middle click without dragging resets the view
##   Two-finger trackpad drag / pinch pan / zoom
##   Wheel                            zoom toward the point under the cursor
##   Right-drag, Alt + middle-drag    orbit: sideways turns, up/down tilts (a right click
##                                    that barely moves stays a command)
##   Alt + wheel, Page Up / Page Down rotate (Page keys step by rotate_step_deg)
##   Backspace                        reset rotation and tilt
##   follow(node) / Shift+Space       keep a unit centred (RTSGameHUD toggles it)
## WASD and Q/E do not move the view: they are command hotkeys in the HUD.
## Player options (edge scroll, pan speed, invert drag, rotate step) persist in CFG_PATH.

const CFG_PATH := "user://camera.cfg"
const CONTROLS_TEXT := "Camera:  Arrows / screen edge — pan   ·   Middle-drag — drag map   ·   Wheel — zoom\nRight-drag — turn and tilt   ·   Page Up / Down — rotate   ·   Backspace or middle-click — reset view   ·   Settings → Camera… for options   ·   F2 — all hotkeys"

@export var pan_speed: float = 18.0
@export var rotate_speed: float = 0.006
@export var tilt_speed: float = 0.25
@export var zoom_step: float = 4.0
@export var min_zoom: float = 18.0
@export var max_zoom: float = 80.0
## Pitch limits (degrees down from the horizon) for zoom-pitch plus the player's tilt.
@export var min_pitch: float = 38.0
@export var max_pitch: float = 65.0
## Narrow lens: RTS views stand back with a long lens, so edges do not stretch (Godot's 75
## degree default bent buildings at the screen edges).
@export var fov_deg: float = 34.0
## Edge scrolling: pixels from the window edge that start a pan.
@export var edge_scroll: bool = true
@export var edge_margin: int = 6
## Player options (saved): pan speed multiplier, inverted middle-drag, Page Up/Down step.
var pan_speed_mult: float = 1.0
var invert_drag: bool = false
var rotate_step_deg: float = 45.0
## Where the camera may look (world x/z); RTSGame sets it to the map's extent.
var bounds := Rect2(-19, -19, 38, 38)

@onready var camera: Camera3D = $Camera3D

var _zoom_dist: float = 47.0
var _target_zoom: float = 47.0
var _default_yaw: float = 0.0
## Eased yaw target (Page Up/Down and reset glide; drag-orbit sets both at once).
var _target_yaw: float = 0.0
## The player's tilt on top of the zoom-coupled pitch, degrees (+ steeper).
var _tilt: float = 0.0
var _panning: bool = false
## Right button held: past RIGHT_DRAG_PX of travel it becomes an orbit.
const RIGHT_DRAG_PX := 6.0
var _right_down: bool = false
var _right_travel: float = 0.0
var _pan_dragged: float = 0.0
var _rotating: bool = false
var _ground_y: float = 0.0
var _follow: Node3D = null
## Pan velocity (world units/s along the rig's right/forward), eased toward the input so
## panning accelerates and glides to a stop instead of snapping.
var _pan_vel: Vector2 = Vector2.ZERO
## Edge scrolling stays off until the player moves the mouse (a cursor left at a window edge
## when the match opens would otherwise slide the map on its own).
var _edge_armed: bool = false
var _edge_hold: float = 0.0
## Snap to the ground height on the first frame and after a jump instead of easing up from 0.
var _snap_ground: bool = true
## True until the player has seen the controls hint once (RTSGameHUD shows it, then marks it).
var hint_pending: bool = true


func _ready() -> void:
	_default_yaw = rotation.y
	_target_yaw = rotation.y
	_target_zoom = _zoom_dist
	load_settings()
	if camera != null:
		camera.fov = fov_deg
		camera.far = 500.0
	_apply_zoom()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_MOUSE_EXIT or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_edge_armed = false
		_edge_hold = 0.0


func load_settings() -> void:
	if OS.has_feature("web"):
		edge_scroll = false
	var cfg := ConfigFile.new()
	if cfg.load(CFG_PATH) != OK:
		return
	edge_scroll = bool(cfg.get_value("camera", "edge_scroll", edge_scroll))
	pan_speed_mult = clampf(float(cfg.get_value("camera", "pan_speed", pan_speed_mult)), 0.25, 3.0)
	invert_drag = bool(cfg.get_value("camera", "invert_drag", invert_drag))
	rotate_step_deg = clampf(float(cfg.get_value("camera", "rotate_step", rotate_step_deg)), 5.0, 90.0)
	hint_pending = not bool(cfg.get_value("camera", "hint_seen", false))


func save_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("camera", "edge_scroll", edge_scroll)
	cfg.set_value("camera", "pan_speed", pan_speed_mult)
	cfg.set_value("camera", "invert_drag", invert_drag)
	cfg.set_value("camera", "rotate_step", rotate_step_deg)
	cfg.set_value("camera", "hint_seen", not hint_pending)
	cfg.save(CFG_PATH)


## Back to the match's starting rotation and the zoom-coupled pitch.
func reset_view() -> void:
	_target_yaw = _default_yaw
	_tilt = 0.0


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_MIDDLE:
			if event.pressed:
				_follow = null
				_pan_dragged = 0.0
				_rotating = event.alt_pressed
				_panning = not event.alt_pressed
			else:
				if _panning and _pan_dragged < 4.0:
					reset_view()
				_panning = false
				_rotating = false
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			# Right-drag orbits. A right click (released within RIGHT_DRAG_PX) stays a command:
			# RTSGame issues it on release only when the mouse barely moved, so the press is not
			# consumed here.
			_right_down = event.pressed
			_right_travel = 0.0
			if not event.pressed:
				_rotating = false
		elif event.pressed and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			var dirn := -1.0 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0
			if event.alt_pressed:
				_target_yaw -= dirn * 0.12
				rotation.y = _target_yaw
			else:
				_zoom_toward(event.position, dirn)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_BACKSPACE:
				reset_view()
			KEY_PAGEUP:
				_target_yaw += deg_to_rad(rotate_step_deg)
			KEY_PAGEDOWN:
				_target_yaw -= deg_to_rad(rotate_step_deg)
	elif event is InputEventPanGesture:
		# Trackpad two-finger drag pans (the gesture's delta is in scroll units, not pixels).
		_follow = null
		var s := _zoom_dist * 0.02 * pan_speed_mult
		position += _right_xz() * (event.delta.x * s) + _fwd_xz() * (event.delta.y * s)
		_clamp_position()
	elif event is InputEventMagnifyGesture:
		_target_zoom = clampf(_target_zoom / maxf(event.factor, 0.01), min_zoom, max_zoom)
	elif event is InputEventMouseMotion:
		if event.relative.length() > 2.0:
			_edge_armed = true
		if _right_down and not _rotating:
			_right_travel += event.relative.length()
			if _right_travel >= RIGHT_DRAG_PX:
				_rotating = true
				_follow = null
		if _panning:
			_pan_dragged += event.relative.length()
			var s := _zoom_dist * 0.0016 * pan_speed_mult * (-1.0 if invert_drag else 1.0)
			position -= _right_xz() * (event.relative.x * s)
			position -= _fwd_xz() * (event.relative.y * s)
			_clamp_position()
		elif _rotating:
			if not (_right_down or Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE)):
				_rotating = false
				return
			_target_yaw -= event.relative.x * rotate_speed
			rotation.y = _target_yaw
			_tilt = clampf(_tilt + event.relative.y * tilt_speed, min_pitch - 55.0, max_pitch - 30.0)


## Wheel zoom toward the ground point under the cursor (zooming out keeps that point put too).
func _zoom_toward(mouse_pos: Vector2, dirn: float) -> void:
	var before: Variant = _ground_under(mouse_pos)
	# Steps scale with distance, so the long range still feels the same per notch.
	var step := zoom_step * clampf(_target_zoom / 40.0, 0.6, 1.6)
	_target_zoom = clampf(_target_zoom + dirn * step, min_zoom, max_zoom)
	if before == null or dirn > 0.0:
		return
	# Move the focus a share of the way toward the cursor point, as far as the zoom step goes.
	var k := step / maxf(_zoom_dist, 0.01)
	var p := before as Vector3
	position.x += (p.x - position.x) * k
	position.z += (p.z - position.z) * k
	_follow = null
	_clamp_position()


func _ground_under(mouse_pos: Vector2) -> Variant:
	if camera == null:
		return null
	var from := camera.project_ray_origin(mouse_pos)
	var dir := camera.project_ray_normal(mouse_pos)
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * 500.0, 1))
	return hit["position"] if not hit.is_empty() else null


func _process(delta: float) -> void:
	if not is_equal_approx(_zoom_dist, _target_zoom):
		_zoom_dist = lerpf(_zoom_dist, _target_zoom, minf(1.0, delta * 12.0))
	if not is_equal_approx(rotation.y, _target_yaw):
		rotation.y = lerp_angle(rotation.y, _target_yaw, minf(1.0, delta * 10.0))
	var move := Vector2.ZERO
	if Input.is_key_pressed(KEY_LEFT):
		move.x -= 1.0
	if Input.is_key_pressed(KEY_RIGHT):
		move.x += 1.0
	if Input.is_key_pressed(KEY_UP):
		move.y -= 1.0
	if Input.is_key_pressed(KEY_DOWN):
		move.y += 1.0
	var edge := Vector2.ZERO
	if edge_scroll and _edge_armed and not _panning and not _rotating and DisplayServer.window_is_focused():
		var vp := get_viewport()
		var m := vp.get_mouse_position()
		var size := vp.get_visible_rect().size
		if m.x >= 0 and m.y >= 0 and m.x <= size.x and m.y <= size.y:
			if m.x <= edge_margin:
				edge.x = -1.0
			elif m.x >= size.x - edge_margin:
				edge.x = 1.0
			if m.y <= edge_margin:
				edge.y = -1.0
			elif m.y >= size.y - edge_margin:
				edge.y = 1.0
	# The cursor must rest at the edge briefly before it scrolls (brushing past does nothing).
	_edge_hold = _edge_hold + delta if edge != Vector2.ZERO else 0.0
	if _edge_hold >= 0.12:
		move += edge
	var target := Vector2.ZERO
	if move != Vector2.ZERO:
		_follow = null
		# Pan speed follows zoom: the same screen distance per second at any zoom.
		target = move.normalized() * pan_speed * pan_speed_mult * (_zoom_dist / 47.0)
	# Accelerate quickly, glide to a stop a little slower.
	var rate := 10.0 if target != Vector2.ZERO else 7.0
	_pan_vel = _pan_vel.lerp(target, minf(1.0, delta * rate))
	if _pan_vel.length() < 0.02 and target == Vector2.ZERO:
		_pan_vel = Vector2.ZERO
	if _pan_vel != Vector2.ZERO:
		position += (_right_xz() * _pan_vel.x + _fwd_xz() * _pan_vel.y) * delta
		_clamp_position()
	if _follow != null:
		if not is_instance_valid(_follow) or not _follow.is_inside_tree() or bool(_follow.get("dead")):
			_follow = null
		else:
			var tp := _follow.global_position
			position.x = lerpf(position.x, tp.x, minf(1.0, delta * 6.0))
			position.z = lerpf(position.z, tp.z, minf(1.0, delta * 6.0))
			_clamp_position()
	# Ride the terrain: ease the rig to the ground height under it, so hills do not rush the lens.
	var gh := _terrain_height()
	_ground_y = gh if _snap_ground else lerpf(_ground_y, gh, minf(1.0, delta * 4.0))
	_snap_ground = false
	position.y = _ground_y
	_apply_zoom()


func _terrain_height() -> float:
	var game := get_tree().get_first_node_in_group("rts_game")
	if game != null and game.has_method("ground_height"):
		# Average a few points so a single bump does not jolt the view.
		var h := 0.0
		for o: Vector3 in [Vector3.ZERO, Vector3(4, 0, 0), Vector3(-4, 0, 0), Vector3(0, 0, 4), Vector3(0, 0, -4)]:
			h += float(game.ground_height(Vector3(position.x, 0.0, position.z) + o))
		return h / 5.0
	return 0.0


func _right_xz() -> Vector3:
	return Vector3(transform.basis.x.x, 0.0, transform.basis.x.z).normalized()


func _fwd_xz() -> Vector3:
	return Vector3(transform.basis.z.x, 0.0, transform.basis.z.z).normalized()


func jump_to(world_xz: Vector2) -> void:
	_follow = null
	_pan_vel = Vector2.ZERO
	_snap_ground = true
	position.x = world_xz.x
	position.z = world_xz.y
	_clamp_position()


## Keep `node` centred until the player pans, jumps or the node dies; null stops following.
func follow(node: Node3D) -> void:
	_follow = node


func is_following() -> bool:
	return _follow != null


func _clamp_position() -> void:
	position.x = clampf(position.x, bounds.position.x, bounds.end.x)
	position.z = clampf(position.z, bounds.position.y, bounds.end.y)


func _apply_zoom() -> void:
	if camera == null:
		return
	# Zoom-coupled pitch: shallow (~36 deg) close in, steeper (~58 deg) zoomed out, plus the
	# player's tilt, kept within min_pitch..max_pitch.
	var t := clampf((_zoom_dist - min_zoom) / maxf(max_zoom - min_zoom, 0.01), 0.0, 1.0)
	var pitch_rad := deg_to_rad(clampf(lerpf(36.0, 58.0, t) + _tilt, min_pitch, max_pitch))
	camera.position = Vector3(0.0, sin(pitch_rad) * _zoom_dist, cos(pitch_rad) * _zoom_dist)
	camera.rotation = Vector3(-pitch_rad, 0.0, 0.0)
