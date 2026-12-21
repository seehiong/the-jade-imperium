extends Node3D

## Wall kit test scene: a sample enclosure per Age built from every modular piece (full and
## half segments, posts, gate), plus a bottom bar to pick a piece and place it on the 2 m grid.
##   Left click   place the selected piece      R / wheel+Shift  rotate 90 degrees
##   Right click  remove the pieces on a tile   G                open / close all gates
##   WASD / arrows pan, wheel zoom, Q / E turn the view
## "Move troop" mode: click a tile and the troop walks there round the walls (grid path);
## gates open by themselves while the troop is near and it waits for a gate to open.

const TILE := 2.0
const MODELS := "res://assets/models/buildings/chinese/%s.glb"
const PIECES := [
	{"key": "wall", "label": "Wall (full)"},
	{"key": "wall_half", "label": "Wall (half)"},
	{"key": "wall_post", "label": "Post"},
	{"key": "wall_gate", "label": "Gate"},
	{"key": "troop", "label": "Move troop"},
]
const TROOP_SPEED := 3.2          # m/s
const GATE_NEAR := 5.0            # m from the gate centre that opens it
const GATE_SPEED := 2.5           # open fraction per second
const GRID_MIN := Vector2i(-20, -20)
const GRID_MAX := Vector2i(70, 25)
const NUMERALS := ["I", "II", "III", "IV", "V"]

var _camera: Camera3D
var _pivot := Node3D.new()      # camera orbits this point
var _placed := Node3D.new()     # everything placed by hand or by the sample
var _ghost: Node3D
var _age := 3
var _piece := "wall"
var _yaw := 0.0                 # degrees, multiples of 90
var _cells := {}                # Vector2i -> Array[Node3D] (pieces anchored on that tile)
var _gates: Array[Node3D] = []
var _gates_open := false
var _status: Label
var _piece_buttons := {}
var _age_buttons: Array[Button] = []
var _troop: Node3D
var _troop_anim: AnimationPlayer
var _path: Array[Vector2i] = []
var _troop_clip := ""


func _ready() -> void:
	add_child(_placed)
	_camera = $Camera3D
	add_child(_pivot)
	_camera.reparent(_pivot)
	_camera.position = Vector3(0, 26, 30)
	_camera.look_at(Vector3.ZERO)
	_pivot.position = Vector3(44, 0, 6)
	_draw_grid()
	_build_sample()
	_spawn_troop(Vector2i(23, 7))
	_build_ui()
	_refresh_ghost()


# ------------------------------------------------------------------ sample ----

func _build_sample() -> void:
	# One enclosure per Age, 7 x 5 tiles: gate in the south wall (facing the camera), a spur
	# from the north wall ending free, so it uses full segments, halves, posts (corners, T,
	# end) and a gate.
	for i in range(5):
		var age := i + 1
		var o := Vector2i(i * 10, 0)
		var walls := {}
		for x in range(7):
			walls[o + Vector2i(x, 0)] = true
			if x != 3:
				walls[o + Vector2i(x, 4)] = true
		for z in range(1, 4):
			walls[o + Vector2i(0, z)] = true
			walls[o + Vector2i(6, z)] = true
		walls[o + Vector2i(3, 1)] = true  # spur: T on the north wall, free end at (3, 2)
		walls[o + Vector2i(3, 2)] = true
		var gate_cells := {o + Vector2i(3, 4): true}
		var is_wall := func(c: Vector2i) -> bool: return walls.has(c) or gate_cells.has(c)
		for c: Vector2i in walls:
			for p in WallPieces.pieces_for(c, is_wall, age):
				_place(p["model"], c, p["yaw"])
		var g := WallPieces.gate_for(true, age)
		_place(g["model"], o + Vector2i(3, 4), g["yaw"])
		var lbl := Label3D.new()
		lbl.text = "Walls Age %s" % NUMERALS[i]
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lbl.pixel_size = 0.012
		lbl.position = _cell_pos(o + Vector2i(3, 2)) + Vector3(0, 7.0, 0)
		_placed.add_child(lbl)


# ------------------------------------------------------------- placement ----

func _cell_pos(c: Vector2i) -> Vector3:
	return Vector3(c.x * TILE, 0.0, c.y * TILE)


func _model_name(piece: String, age: int) -> String:
	return "%s_age%d" % [piece, age]


func _instance(model: String) -> Node3D:
	var scene := load(MODELS % model) as PackedScene
	if scene == null:
		push_warning("Missing wall piece: %s" % model)
		return null
	return scene.instantiate() as Node3D


func _place(model: String, c: Vector2i, yaw: float) -> void:
	var inst := _instance(model)
	if inst == null:
		return
	inst.position = _cell_pos(c)
	inst.rotation_degrees.y = yaw
	inst.set_meta("piece", model)
	_placed.add_child(inst)
	if not _cells.has(c):
		_cells[c] = []
	_cells[c].append(inst)
	if model.begins_with("wall_gate"):
		_gates.append(inst)
		inst.set_meta("open", 0.0)


func _remove(c: Vector2i) -> void:
	for inst: Node3D in _cells.get(c, []):
		_gates.erase(inst)
		inst.queue_free()
	_cells.erase(c)


func _refresh_ghost() -> void:
	if _ghost:
		_ghost.queue_free()
		_ghost = null
	if _piece == "troop":
		_update_status()
		return
	_ghost = _instance(_model_name(_piece, _age))
	if _ghost == null:
		return
	add_child(_ghost)
	_ghost.rotation_degrees.y = _yaw
	for g in _ghost.find_children("*", "GeometryInstance3D", true, false):
		(g as GeometryInstance3D).transparency = 0.45
		(g as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_update_status()


func _mouse_cell() -> Variant:
	var mp := get_viewport().get_mouse_position()
	var from := _camera.project_ray_origin(mp)
	var dir := _camera.project_ray_normal(mp)
	if absf(dir.y) < 1e-4:
		return null
	var t := -from.y / dir.y
	if t < 0.0:
		return null
	var hit := from + dir * t
	return Vector2i(roundi(hit.x / TILE), roundi(hit.z / TILE))


# -------------------------------------------------------------------- input ----

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if mb.shift_pressed:
				_rotate(90.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -90.0)
			else:
				var k := 0.9 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else 1.1
				_camera.position = (_camera.position * k).clamp(Vector3(-200, 6, -200), Vector3(200, 120, 200))
			return
		var c: Variant = _mouse_cell()
		if c == null:
			return
		if _piece == "troop" and mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			_move_troop(c)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			_place(_model_name(_piece, _age), c, _yaw)
		elif mb.button_index == MOUSE_BUTTON_RIGHT:
			_remove(c)
	elif event is InputEventKey and event.pressed and not event.echo:
		match (event as InputEventKey).keycode:
			KEY_R:
				_rotate(90.0)
			KEY_G:
				_gates_open = not _gates_open
			KEY_1, KEY_2, KEY_3, KEY_4, KEY_5:
				_set_age((event as InputEventKey).keycode - KEY_0)


func _rotate(deg: float) -> void:
	_yaw = fposmod(_yaw + deg, 360.0)
	if _ghost:
		_ghost.rotation_degrees.y = _yaw
	_update_status()


func _process(delta: float) -> void:
	var pan := Vector3.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		pan.z -= 1
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		pan.z += 1
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		pan.x -= 1
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		pan.x += 1
	if Input.is_key_pressed(KEY_Q):
		_pivot.rotate_y(delta * 1.5)
	if Input.is_key_pressed(KEY_E):
		_pivot.rotate_y(-delta * 1.5)
	_pivot.position += _pivot.basis * pan * delta * 24.0

	_update_gates(delta)
	_update_troop(delta)

	if _ghost:
		var c: Variant = _mouse_cell()
		_ghost.visible = c != null
		if c != null:
			_ghost.position = _cell_pos(c) + Vector3(0, 0.02, 0)


# ----------------------------------------------------------------------- UI ----

func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var panel := PanelContainer.new()
	panel.anchor_left = 0.0
	panel.anchor_right = 1.0
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.offset_top = -86
	layer.add_child(panel)
	var col := VBoxContainer.new()
	panel.add_child(col)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(row)
	var group := ButtonGroup.new()
	for p in PIECES:
		var b := Button.new()
		b.text = p["label"]
		b.toggle_mode = true
		b.button_group = group
		b.custom_minimum_size = Vector2(120, 34)
		b.button_pressed = p["key"] == _piece
		b.pressed.connect(func() -> void:
			_piece = p["key"]
			_refresh_ghost())
		row.add_child(b)
		_piece_buttons[p["key"]] = b
	row.add_child(VSeparator.new())
	var age_group := ButtonGroup.new()
	for i in range(5):
		var b := Button.new()
		b.text = "Age %s" % NUMERALS[i]
		b.toggle_mode = true
		b.button_group = age_group
		b.button_pressed = i + 1 == _age
		b.pressed.connect(_set_age.bind(i + 1))
		row.add_child(b)
		_age_buttons.append(b)
	row.add_child(VSeparator.new())
	var rot := Button.new()
	rot.text = "Rotate 90°"
	rot.pressed.connect(_rotate.bind(90.0))
	row.add_child(rot)
	var gate := Button.new()
	gate.text = "Open/close gates"
	gate.pressed.connect(func() -> void: _gates_open = not _gates_open)
	row.add_child(gate)
	var clear := Button.new()
	clear.text = "Clear"
	clear.pressed.connect(_clear)
	row.add_child(clear)
	var sample := Button.new()
	sample.text = "Sample"
	sample.pressed.connect(func() -> void:
		_clear()
		_build_sample())
	row.add_child(sample)

	_status = Label.new()
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_status)


func _set_age(age: int) -> void:
	_age = age
	_age_buttons[age - 1].button_pressed = true
	_refresh_ghost()


func _clear() -> void:
	for c in _cells.keys():
		_remove(c)
	for n in _placed.get_children():
		n.queue_free()
	_gates.clear()
	_path.clear()


func _update_status() -> void:
	if _status:
		_status.text = "%s, Age %s, rotation %d°   |   LMB place (or move troop) · RMB remove · R / Shift+wheel rotate · G gates · 1-5 Age · WASD pan · Q/E turn · wheel zoom" % [
			_model_name(_piece, _age), NUMERALS[_age - 1], int(_yaw)]


func _draw_grid() -> void:
	var im := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1, 1, 1, 0.12)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	im.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	for i in range(-10, 61):  # tile edges sit half a tile off the tile centres
		var x := (i - 0.5) * TILE
		im.surface_add_vertex(Vector3(x, 0.01, -21.0))
		im.surface_add_vertex(Vector3(x, 0.01, 31.0))
	for j in range(-10, 16):
		var z := (j - 0.5) * TILE
		im.surface_add_vertex(Vector3(-21.0, 0.01, z))
		im.surface_add_vertex(Vector3(121.0, 0.01, z))
	im.surface_end()
	var mi := MeshInstance3D.new()
	mi.mesh = im
	add_child(mi)


# -------------------------------------------------------------- troop + gates ----

func _spawn_troop(c: Vector2i) -> void:
	var scene := load("res://assets/models/troops/chinese/infantry_T3.glb") as PackedScene
	if scene == null:
		push_warning("Missing infantry_T3.glb")
		return
	_troop = scene.instantiate() as Node3D
	_troop.position = _cell_pos(c)
	add_child(_troop)
	var aps := _troop.find_children("*", "AnimationPlayer", true, false)
	if aps:
		_troop_anim = aps[0]
		for clip in ["idle", "run"]:
			if _troop_anim.has_animation(clip):
				_troop_anim.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
	_play("idle")


func _play(clip: String) -> void:
	if _troop_anim and clip != _troop_clip and _troop_anim.has_animation(clip):
		_troop_anim.play(clip, 0.2)
		_troop_clip = clip


## Gate cells: the gate's centre tile is its passage, the two end tiles are wall.
func _gate_axis(g: Node3D) -> Vector2i:
	return Vector2i(1, 0) if posmod(roundi(g.rotation_degrees.y), 180) == 0 else Vector2i(0, 1)


func _gate_cell(g: Node3D) -> Vector2i:
	return Vector2i(roundi(g.position.x / TILE), roundi(g.position.z / TILE))


func _blocked() -> Dictionary:
	var out := {}
	for c: Vector2i in _cells:
		for inst: Node3D in _cells[c]:
			if not is_instance_valid(inst):
				continue
			if String(inst.get_meta("piece", "")).begins_with("wall_gate"):
				pass  # the gate tile is the passage
			else:
				out[c] = true
	for g in _gates:  # a gate's passage stays open even if a piece was dropped on its ends
		if is_instance_valid(g):
			out.erase(_gate_cell(g))
	return out


func _move_troop(target: Vector2i) -> void:
	if _troop == null:
		return
	var start := Vector2i(roundi(_troop.position.x / TILE), roundi(_troop.position.z / TILE))
	_path = _find_path(start, target, _blocked())
	if _path.is_empty():
		_status.text = "No way to tile %s" % target


## Breadth-first search over tiles, 8 directions, no cutting past a blocked corner.
func _find_path(start: Vector2i, goal: Vector2i, blocked: Dictionary) -> Array[Vector2i]:
	var none: Array[Vector2i] = []
	if blocked.has(goal):
		return none
	var came := {start: start}
	var queue: Array[Vector2i] = [start]
	var dirs := [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
		Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
	while not queue.is_empty():
		var cur: Vector2i = queue.pop_front()
		if cur == goal:
			break
		for d: Vector2i in dirs:
			var n := cur + d
			if came.has(n) or blocked.has(n):
				continue
			if n.x < GRID_MIN.x or n.y < GRID_MIN.y or n.x > GRID_MAX.x or n.y > GRID_MAX.y:
				continue
			if d.x != 0 and d.y != 0 and (blocked.has(Vector2i(cur.x + d.x, cur.y)) or blocked.has(Vector2i(cur.x, cur.y + d.y))):
				continue
			came[n] = cur
			queue.append(n)
	if not came.has(goal):
		return none
	var path: Array[Vector2i] = []
	var c := goal
	while c != start:
		path.push_front(c)
		c = came[c]
	return path


func _update_troop(delta: float) -> void:
	if _troop == null:
		return
	if _path.is_empty():
		_play("idle")
		return
	var next := _path[0]
	# Wait at a gate until it is (mostly) open.
	for g in _gates:
		if is_instance_valid(g) and _gate_cell(g) == next and float(g.get_meta("open", 0.0)) < 0.7:
			_play("idle")
			return
	var to := _cell_pos(next) - _troop.position
	to.y = 0.0
	var step := TROOP_SPEED * delta
	if to.length() <= step:
		_troop.position = _cell_pos(next)
		_path.pop_front()
	else:
		_troop.position += to.normalized() * step
		_troop.rotation.y = lerp_angle(_troop.rotation.y, atan2(to.x, to.z), minf(1.0, 10.0 * delta))
	_play("run")


## Each gate opens while the troop is within GATE_NEAR (or all are held open with G).
func _update_gates(delta: float) -> void:
	for g in _gates:
		if not is_instance_valid(g):
			continue
		var near := false
		if _troop:
			var d := g.position - _troop.position
			d.y = 0.0
			near = d.length() < GATE_NEAR
		var target := 1.0 if (_gates_open or near) else 0.0
		var amt := float(g.get_meta("open", 0.0))
		if not is_equal_approx(amt, target):
			amt = move_toward(amt, target, delta * GATE_SPEED)
			g.set_meta("open", amt)
			WallPieces.set_gate_open(g, amt)
