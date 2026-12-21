extends Node3D

@export var rotate_speed: float = 2.5
@export var zoom_speed: float = 0.35

var _turntable: Node3D
var _anim_players: Array[AnimationPlayer] = []
var _dragging: bool = false
var _camera: Camera3D


func _ready() -> void:
	_camera = get_node_or_null("Camera3D") as Camera3D
	_turntable = Node3D.new()
	add_child(_turntable)

	var tiers := [
		{
			"x": -2.3,
			"z": 1.4,
			"label": "Imperial\nVillager",
			"glb": "res://assets/models/troops/chinese/villager.glb",
		},
		{
			"x": -1.1,
			"z": 1.4,
			"label": "Infantry T4",
			"glb": "res://assets/models/troops/chinese/infantry_T4.glb",
		},
		{
			"x": 0.0,
			"z": 1.4,
			"label": "Infantry T5",
			"glb": "res://assets/models/troops/chinese/infantry_T5.glb",
		},
		{
			"x": 1.1,
			"z": 1.4,
			"label": "Infantry T6",
			"glb": "res://assets/models/troops/chinese/infantry_T6.glb",
		},
		{
			"x": -1.1,
			"z": 0.1,
			"label": "Ranged T4",
			"glb": "res://assets/models/troops/chinese/ranged_T4.glb",
		},
		{
			"x": 0.0,
			"z": 0.1,
			"label": "Ranged T5",
			"glb": "res://assets/models/troops/chinese/ranged_T5.glb",
		},
		{
			"x": 1.1,
			"z": 0.1,
			"label": "Ranged T6",
			"glb": "res://assets/models/troops/chinese/ranged_T6.glb",
		},
	]

	for tier in tiers:
		_spawn_tier(tier)

	# Cavalry: one GLB per tier, horse and rider together (make_cavalry_tier.py).
	for ct in [[4, -1.8, "Cavalry T4"], [5, 0.0, "Cavalry T5"], [6, 1.8, "Cavalry T6"]]:
		_spawn_cavalry_tier(ct[0], ct[1], ct[2])


func _spawn_tier(tier: Dictionary) -> void:
	if tier.has("glb"):
		# A per-tier GLB (infantry): body, gear, skin and clips already inside.
		var ts := load(tier["glb"]) as PackedScene
		if ts != null:
			var u := ts.instantiate() as Node3D
			u.position = Vector3(tier["x"], 0.0, tier.get("z", 0.0))
			_turntable.add_child(u)
			var ap := _find_animation_player(u)
			if ap != null and ap.has_animation("idle"):
				ap.play("idle")
				_anim_players.append(ap)
		var l := Label3D.new()
		l.text = tier["label"]
		l.position = Vector3(tier["x"], 2.15, tier.get("z", 0.0))
		l.pixel_size = 0.004
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_turntable.add_child(l)


func _spawn_cavalry_tier(tier: int, x: float, label: String) -> void:
	var scene := load("res://assets/models/troops/chinese/cavalry_T%d.glb" % tier) as PackedScene
	if scene == null:
		return
	var cav := scene.instantiate() as Node3D
	cav.position = Vector3(x, 0.0, -1.2)
	_turntable.add_child(cav)
	var anim := _find_animation_player(cav)
	if anim != null and anim.has_animation("idle"):
		anim.play("idle")
		_anim_players.append(anim)
	var lbl := Label3D.new()
	lbl.text = label
	lbl.position = Vector3(x, 3.0, -1.2)
	lbl.pixel_size = 0.004
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_turntable.add_child(lbl)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom(-zoom_speed)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom(zoom_speed)
	elif event is InputEventMouseMotion and _dragging and _turntable != null:
		_turntable.rotate_y(event.relative.x * 0.01)
	elif event is InputEventKey and event.pressed:
		var clip := ""
		match event.keycode:
			KEY_1: clip = "rts/rts_idle_2h"
			KEY_2: clip = "run"
			KEY_3: clip = "rts/rts_attack_2h"
			KEY_4: clip = "riding_idle"
		if clip != "":
			for ap in _anim_players:
				ap.play(clip)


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
		_zoom(-zoom_speed * 4.0 * delta)
	if Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S):
		_zoom(zoom_speed * 4.0 * delta)


func _zoom(amount: float) -> void:
	if _camera == null:
		return
	var z := clampf(_camera.position.z + amount, 1.2, 7.5)
	_camera.position.z = z
	_camera.position.y = 0.8 + z * 0.42


func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node
	for child in node.get_children():
		var found := _find_animation_player(child)
		if found != null:
			return found
	return null
