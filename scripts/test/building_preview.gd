extends Node3D

@export var rotate_speed: float = 1.8
@export var zoom_speed: float = 1.4

var _turntable: Node3D
var _dragging: bool = false
var _camera: Camera3D


func _ready() -> void:
	_camera = get_node_or_null("Camera3D") as Camera3D
	_turntable = Node3D.new()
	add_child(_turntable)

	# Back row: Town Center Age I..V with baked UV maps
	var tc_ages := [
		{"x": -14.0, "label": "TC Age I\nDiscovery (kit)", "glb": "res://assets/models/buildings/chinese/town_center_age1.glb", "uv": ""},
		{"x": -7.0,  "label": "TC Age II\nColonial (kit)",  "glb": "res://assets/models/buildings/chinese/town_center_age2.glb", "uv": ""},
		# Town Center GLBs carry their own embedded textures (make_building_kit.py / make_building_from_ortho.py).
		{"x": 0.0,   "label": "TC Age III\nFortress (kit)", "glb": "res://assets/models/buildings/chinese/town_center_age3.glb", "uv": ""},
		{"x": 7.0,   "label": "TC Age IV\nIndustrial (kit)","glb": "res://assets/models/buildings/chinese/town_center_age4.glb", "uv": ""},
		{"x": 14.0,  "label": "TC Age V\nImperial (kit)",   "glb": "res://assets/models/buildings/chinese/town_center_age5.glb", "uv": ""},
	]
	for entry in tc_ages:
		_spawn_building(entry["glb"], entry["uv"], Vector3(entry["x"], 0.0, -5.0), entry["label"], 8.6)

	# One row per building with Ages I..V (kit-built GLBs carry their own textures).
	var age_names := ["Discovery", "Colonial", "Fortress", "Industrial", "Imperial"]
	var numerals := ["I", "II", "III", "IV", "V"]
	var age_rows := [
		{"z": 1.0,  "name": "House",    "glb": "house"},
		{"z": 6.5,  "name": "Barracks", "glb": "barracks"},
		{"z": 12.0, "name": "Stable",   "glb": "stable"},
	]
	for row in age_rows:
		for i in range(5):
			var glb := "res://assets/models/buildings/chinese/%s_age%d.glb" % [row["glb"], i + 1]
			var label := "%s Age %s\n%s" % [row["name"], numerals[i], age_names[i]]
			_spawn_building(glb, "", Vector3(-12.0 + i * 6.0, 0.0, row["z"]), label, 6.0)

	# Front row: single-model Phase 1 buildings
	var phase1 := [
		{"x": -6.0, "label": "Farm (FM)\n2x2",           "glb": "res://assets/models/buildings/chinese/farm_age1.glb",             "uv": ""},
		{"x": 0.0,  "label": "Lumber Camp (LC)\n2x2",    "glb": "res://assets/models/buildings/chinese/lumber_camp_age1.glb",      "uv": ""},
		{"x": 6.0,  "label": "Mining Camp (MC)\nStone + Gold", "glb": "res://assets/models/buildings/chinese/mining_camp_age1.glb", "uv": ""},
	]
	for b in phase1:
		_spawn_building(b["glb"], b["uv"], Vector3(b["x"], 0.0, 17.5), b["label"], 4.8)

	# Scale reference troops next to Stable & House
	_spawn_scale_refs()


func _spawn_building(glb_path: String, uv_path: String, pos: Vector3, label_text: String, label_y: float) -> void:
	var scene := load(glb_path) as PackedScene
	if scene == null:
		push_warning("Missing building GLB: %s" % glb_path)
		return
	var inst := scene.instantiate() as Node3D
	inst.position = pos
	_turntable.add_child(inst)

	if not uv_path.is_empty():
		var mat := _load_uv_material(uv_path)
		if mat != null:
			_apply_material(inst, mat)

	var lbl := Label3D.new()
	lbl.text = label_text
	lbl.position = Vector3(pos.x, label_y, pos.z)
	lbl.pixel_size = 0.008
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_turntable.add_child(lbl)


func _spawn_scale_refs() -> void:
	var troop := load("res://assets/models/troops/chinese/infantry_T5.glb") as PackedScene
	if troop != null:
		var inf := troop.instantiate() as Node3D
		inf.position = Vector3(-10.3, 0.0, 15.2)
		_turntable.add_child(inf)
	var cav := load("res://assets/models/troops/chinese/cavalry_T5.glb") as PackedScene
	if cav != null:
		var h := cav.instantiate() as Node3D
		h.position = Vector3(15.6, 0.0, 12.0)
		_turntable.add_child(h)
		var ap := _find_anim(h)
		if ap != null and ap.has_animation("idle"):
			ap.play("idle")


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom(-zoom_speed)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom(zoom_speed)
	elif event is InputEventMouseMotion and _dragging and _turntable != null:
		_turntable.rotate_y(event.relative.x * 0.008)


func _process(delta: float) -> void:
	if _turntable == null:
		return
	var dir := 0.0
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_A):
		dir -= 1.0
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D):
		dir += 1.0
	if dir != 0.0:
		_turntable.rotate_y(dir * rotate_speed * delta)
	if Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_W):
		_zoom(-zoom_speed * 6.0 * delta)
	if Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S):
		_zoom(zoom_speed * 6.0 * delta)


func _zoom(amount: float) -> void:
	if _camera == null:
		return
	var z := clampf(_camera.position.z + amount, 8.0, 52.0)
	_camera.position.z = z
	_camera.position.y = 4.0 + z * 0.42


func _load_uv_material(path: String) -> StandardMaterial3D:
	var tex: Texture2D = load(path) as Texture2D
	if tex == null:
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img != null:
			tex = ImageTexture.create_from_image(img)
	if tex == null:
		return null
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mat.roughness = 0.80
	return mat


func _apply_material(node: Node, mat: Material) -> void:
	if node is MeshInstance3D:
		node.material_override = mat
	for c in node.get_children():
		_apply_material(c, mat)


func _find_anim(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node
	for c in node.get_children():
		var f := _find_anim(c)
		if f != null:
			return f
	return null
