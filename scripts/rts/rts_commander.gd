extends Node3D
class_name RTSCommander

signal selection_changed(selected_units: Array[RTSUnit])

## Cavalry: one GLB per tier holding horse and rider with combined clips (make_cavalry_tier.py).
const CAVALRY_TIER := "cavalry_T%d.glb"  # under troops/<settlement> (RTSGame.troop_file)
## Infantry: one GLB per tier (body, halberd, helm, texture and clips; make_troop_tier.py).
const INFANTRY_TIER := "infantry_T%d.glb"
## Ranged: one GLB per tier (body, arquebus, helm, skin and clips; make_troop_tier.py).
const RANGED_TIER := "ranged_T%d.glb"
@export var camera_rig_path: NodePath

var units: Array[RTSUnit] = []
var selected_units: Array[RTSUnit] = []
var is_box_selecting: bool = false
var box_start: Vector2 = Vector2.ZERO
var box_end: Vector2 = Vector2.ZERO

var _camera_rig: RTSCamera
var _move_marker: MeshInstance3D
var _marker_timer: float = 0.0
var _right_press_pos: Vector2 = Vector2.ZERO


func _ready() -> void:
	_camera_rig = get_node_or_null(camera_rig_path) as RTSCamera
	_spawn_army()
	_build_move_marker()


func _process(delta: float) -> void:
	if _move_marker != null and _move_marker.visible:
		_marker_timer -= delta
		if _marker_timer <= 0.0:
			_move_marker.visible = false


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_A and event.ctrl_pressed:
			select_all()
			return
		elif event.keycode == KEY_ESCAPE:
			clear_selection()
			return

	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed and event.double_click:
				is_box_selecting = false
				var hit_unit := _raycast_unit(event.position)
				if hit_unit != null:
					select_by_name(hit_unit.display_name, event.shift_pressed)
			elif event.pressed:
				is_box_selecting = true
				box_start = event.position
				box_end = event.position
			else:
				if is_box_selecting:
					is_box_selecting = false
					_finish_left_selection(event.shift_pressed)
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				_right_press_pos = event.position
			elif event.position.distance_to(_right_press_pos) < 6.0:
				_issue_move_at_mouse(event.position)
	elif event is InputEventMouseMotion and is_box_selecting:
		box_end = event.position


func select_all() -> void:
	selected_units.clear()
	for u in units:
		u.is_selected = true
		selected_units.append(u)
	selection_changed.emit(selected_units)


func select_by_type(p_type: String) -> void:
	selected_units.clear()
	for u in units:
		var match_type := (u.unit_type == p_type)
		u.is_selected = match_type
		if match_type:
			selected_units.append(u)
	selection_changed.emit(selected_units)


func select_by_name(p_name: String, additive: bool = false) -> void:
	if not additive:
		for u in units:
			u.is_selected = false
		selected_units.clear()
	for u in units:
		if u.display_name == p_name:
			u.is_selected = true
			if not selected_units.has(u):
				selected_units.append(u)
	selection_changed.emit(selected_units)


func stop_selected() -> void:
	for u in selected_units:
		u.stop_moving()


func clear_selection() -> void:
	for u in units:
		u.is_selected = false
	selected_units.clear()
	selection_changed.emit(selected_units)


func _finish_left_selection(additive: bool) -> void:
	var rect := Rect2(box_start, box_end - box_start).abs()
	if not additive:
		for u in units:
			u.is_selected = false
		selected_units.clear()

	if rect.size.length() < 8.0:
		var hit_unit := _raycast_unit(box_end)
		if hit_unit != null:
			hit_unit.is_selected = true
			if not selected_units.has(hit_unit):
				selected_units.append(hit_unit)
	else:
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			for u in units:
				if cam.is_position_behind(u.global_position):
					continue
				var sp := cam.unproject_position(u.global_position + Vector3(0.0, 0.8, 0.0))
				if rect.has_point(sp):
					u.is_selected = true
					if not selected_units.has(u):
						selected_units.append(u)

	selection_changed.emit(selected_units)


func _issue_move_at_mouse(mouse_pos: Vector2) -> void:
	if selected_units.is_empty():
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var origin := cam.project_ray_origin(mouse_pos)
	var dir := cam.project_ray_normal(mouse_pos)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * 200.0, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return

	var center: Vector3 = hit["position"]
	_show_move_marker(center)

	var count := selected_units.size()
	var cols := ceili(sqrt(float(count)))
	var rows := ceili(float(count) / float(cols))
	var spacing := 2.1

	for i in range(count):
		var col := i % cols
		var row := i / cols
		var ox := (float(col) - float(cols - 1) * 0.5) * spacing
		var oz := (float(row) - float(rows - 1) * 0.5) * spacing
		selected_units[i].move_to(center + Vector3(ox, 0.0, oz))


func _raycast_unit(mouse_pos: Vector2) -> RTSUnit:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return null
	var origin := cam.project_ray_origin(mouse_pos)
	var dir := cam.project_ray_normal(mouse_pos)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * 200.0, 2)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return null
	return hit["collider"] as RTSUnit


func _spawn_army() -> void:
	var tier_specs := [
		{"tier": 4, "inf_name": "Infantry",    "rng_name": "Ranged",    "cav_name": "Cavalry",    "z_off": -8.0, "met": 0.15, "rough": 0.85},
		{"tier": 5, "inf_name": "Infantry", "rng_name": "Ranged", "cav_name": "Cavalry", "z_off": -1.0, "met": 0.25, "rough": 0.72},
		{"tier": 6, "inf_name": "Infantry",    "rng_name": "Ranged",    "cav_name": "Cavalry",    "z_off": 6.0,  "met": 0.45, "rough": 0.55},
	]

	for spec in tier_specs:
		var t: int = spec["tier"]

		# 10x Infantry per tier in 2x5 rank formation (left column)
		for i in range(10):
			var col := i % 5
			var row := i / 5
			var pos := Vector3(-16.0 + float(col) * 1.5, 0.0, spec["z_off"] + float(row) * 1.6)
			_spawn_infantry(t, spec["inf_name"], pos)

		# 10x Ranged per tier in 2x5 rank formation (center column)
		for i in range(10):
			var col := i % 5
			var row := i / 5
			var pos := Vector3(-3.2 + float(col) * 1.5, 0.0, spec["z_off"] + float(row) * 1.6)
			_spawn_ranged(t, spec["rng_name"], pos)

		# 10x Cavalry per tier in 2x5 rank formation (right column)
		for i in range(10):
			var col := i % 5
			var row := i / 5
			var pos := Vector3(7.0 + float(col) * 2.1, 0.0, spec["z_off"] + float(row) * 2.4)
			_spawn_cavalry(t, spec["cav_name"], pos)

	# 30x T1-T3 Cavalry (10x per tier in 2x5 rank formation, far-right column)
	var early_cav_specs := [
		{"tier": 1, "cav_name": "Cavalry",    "z_off": -8.0, "met": 0.05, "rough": 0.90},
		{"tier": 2, "cav_name": "Cavalry", "z_off": -1.0, "met": 0.10, "rough": 0.85},
		{"tier": 3, "cav_name": "Cavalry", "z_off": 6.0,  "met": 0.15, "rough": 0.80},
	]
	for espec in early_cav_specs:
		var et: int = espec["tier"]
		for i in range(10):
			var col := i % 5
			var row := i / 5
			var pos := Vector3(18.5 + float(col) * 2.1, 0.0, espec["z_off"] + float(row) * 2.4)
			_spawn_cavalry(et, espec["cav_name"], pos)

	# 30x T1-T3 Infantry (10x per tier in 2x5 rank formation, far-left column)
	var early_inf_specs := [
		{"tier": 1, "inf_name": "Infantry",      "z_off": -8.0, "met": 0.05, "rough": 0.90},
		{"tier": 2, "inf_name": "Infantry",  "z_off": -1.0, "met": 0.10, "rough": 0.85},
		{"tier": 3, "inf_name": "Infantry",  "z_off": 6.0,  "met": 0.15, "rough": 0.80},
	]
	for ispec in early_inf_specs:
		var it: int = ispec["tier"]
		for i in range(10):
			var col := i % 5
			var row := i / 5
			var pos := Vector3(-25.5 + float(col) * 1.5, 0.0, ispec["z_off"] + float(row) * 1.6)
			_spawn_infantry(it, ispec["inf_name"], pos)

	# 30x T1-T3 Ranged (10x per tier in 2x5 rank formation, center-front column)
	var early_rng_specs := [
		{"tier": 1, "rng_name": "Ranged",         "z_off": 13.0, "met": 0.05, "rough": 0.90},
		{"tier": 2, "rng_name": "Ranged",  "z_off": 18.0, "met": 0.10, "rough": 0.85},
		{"tier": 3, "rng_name": "Ranged", "z_off": 23.0, "met": 0.15, "rough": 0.80},
	]
	for rspec in early_rng_specs:
		var rt: int = rspec["tier"]
		for i in range(10):
			var col := i % 5
			var row := i / 5
			var pos := Vector3(-3.2 + float(col) * 1.5, 0.0, rspec["z_off"] + float(row) * 1.6)
			_spawn_ranged(rt, rspec["rng_name"], pos)


	# Stress-test: fill up to 500 total units
	var needed := maxi(0, 500 - units.size())
	for i in range(needed):
		var col := i % 32
		var row := i / 32
		var pos := Vector3(-20.0 + float(col) * 1.25, 0.0, -32.0 - float(row) * 1.25)
		_spawn_infantry(1, "T1 Militia", pos)


func _spawn_infantry(tier: int, p_name: String, pos: Vector3) -> void:
	var scene := load(RTSGame.troop_file(INFANTRY_TIER % tier)) as PackedScene
	if scene == null:
		push_error("Missing " + INFANTRY_TIER % tier)
		return
	var unit := RTSUnit.new()
	unit.collision_layer = 2
	unit.collision_mask = 0
	unit.position = pos
	add_child(unit)

	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.42
	cap.height = 1.75
	col.shape = cap
	col.position = Vector3(0.0, 0.9, 0.0)
	unit.add_child(col)

	var model := scene.instantiate() as Node3D
	unit.add_child(model)
	unit.setup("infantry", p_name, 3.4, _find_animation_player(model), null, "idle")
	units.append(unit)


func _spawn_ranged(tier: int, p_name: String, pos: Vector3) -> void:
	var scene := load(RTSGame.troop_file(RANGED_TIER % tier)) as PackedScene
	if scene == null:
		push_error("Missing " + RANGED_TIER % tier)
		return
	var unit := RTSUnit.new()
	unit.collision_layer = 2
	unit.collision_mask = 0
	unit.position = pos
	add_child(unit)

	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.42
	cap.height = 1.75
	col.shape = cap
	col.position = Vector3(0.0, 0.9, 0.0)
	unit.add_child(col)

	var model := scene.instantiate() as Node3D
	unit.add_child(model)
	unit.setup("ranged", p_name, 3.3, _find_animation_player(model), null, "idle")
	units.append(unit)


func _spawn_cavalry(tier: int, p_name: String, pos: Vector3) -> void:
	var scene := load(RTSGame.troop_file(CAVALRY_TIER % tier)) as PackedScene
	if scene == null:
		push_error("Missing " + CAVALRY_TIER % tier)
		return
	var unit := RTSUnit.new()
	unit.collision_layer = 2
	unit.collision_mask = 0
	unit.position = pos
	add_child(unit)

	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.65
	cap.height = 2.4
	col.shape = cap
	col.position = Vector3(0.0, 1.2, 0.0)
	unit.add_child(col)

	var body := scene.instantiate() as Node3D
	unit.add_child(body)
	unit.setup("cavalry", p_name, 5.6, _find_animation_player(body), null, "idle", "run")
	units.append(unit)


func _build_move_marker() -> void:
	_move_marker = MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.42
	torus.outer_radius = 0.55
	_move_marker.mesh = torus
	_move_marker.scale = Vector3(1.0, 0.2, 1.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.95, 0.80, 0.32, 0.95)
	mat.emission_enabled = true
	mat.emission = Color(0.95, 0.75, 0.25)
	mat.emission_energy_multiplier = 1.6
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_move_marker.material_override = mat
	_move_marker.visible = false
	add_child(_move_marker)


func _show_move_marker(pos: Vector3) -> void:
	if _move_marker != null:
		_move_marker.global_position = Vector3(pos.x, 0.05, pos.z)
		_move_marker.visible = true
		_marker_timer = 0.45


func _make_material(path: String, metallic: float, roughness: float) -> StandardMaterial3D:
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		tex = load(path) as Texture2D
	if tex == null:
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img != null:
			tex = ImageTexture.create_from_image(img)
	if tex == null:
		return null
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.metallic = metallic
	mat.roughness = roughness
	return mat


func _attach_socket(skel: Skeleton3D, bone: String, path: String, rot_deg: Vector3, scl: Vector3, pos: Vector3 = Vector3.ZERO) -> Node3D:
	var scene := load(path) as PackedScene
	if scene == null:
		return null
	var attach := BoneAttachment3D.new()
	attach.bone_name = bone
	skel.add_child(attach)
	var inst := scene.instantiate() as Node3D
	inst.position = pos
	inst.rotation_degrees = rot_deg
	inst.scale = scl
	attach.add_child(inst)
	return inst


func _apply_material(node: Node, mat: Material) -> void:
	if node is MeshInstance3D:
		node.material_override = mat
	for child in node.get_children():
		_apply_material(child, mat)


func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node
	for child in node.get_children():
		var found := _find_skeleton(child)
		if found != null:
			return found
	return null


func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node
	for child in node.get_children():
		var found := _find_animation_player(child)
		if found != null:
			return found
	return null
