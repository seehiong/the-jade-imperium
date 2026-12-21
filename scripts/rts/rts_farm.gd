extends Node3D
class_name RTSFarm
## Farm field cycle (data/buildings.json FM "farm"): RIPE (harvested by up to max_farmers
## villagers, wheat strips vanish as it empties) -> FALLOW -> SEEDING (farmers work
## seed_time s; needs replant_cost) -> GROWING (grow_time s, wheat rises green -> gold) -> RIPE.

signal state_changed(farm: RTSFarm)

enum State { RIPE, FALLOW, SEEDING, GROWING }

var state: State = State.RIPE
var auto_replant: bool = true
var field: RTSResourceNode
var timer: float = 0.0
var capacity: int = 350

var _building: RTSBuilding
var _game_ref: RTSGame
var _res: ResourceManager
var _strips: Array[MeshInstance3D] = []
var _strip_mats: Array[StandardMaterial3D] = []  # one tintable copy per strip surface (sides, top)
var _label: Label3D
var _cfg: Dictionary


func setup(building: RTSBuilding, res: ResourceManager) -> void:
	_building = building
	_game_ref = _building.get_tree().get_first_node_in_group("rts_game") as RTSGame
	_res = res
	_cfg = GameData.building("FM").get("farm", {})
	capacity = _capacity()
	field = RTSResourceNode.new()
	field.resource_type = "food"
	field.display_name = "Farm Field"
	field.renewable = true
	field.max_gatherers = int(_cfg.get("max_farmers", 3))
	field.amount_remaining = capacity
	field.amount_max = capacity
	field.collision_layer = 4
	field.collision_mask = 0
	building.add_child(field)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(float(building.data.footprint.x) * 1.7, 0.8, float(building.data.footprint.y) * 1.7)
	col.shape = box
	col.position = Vector3(0, 0.4, 0)
	field.add_child(col)
	field.depleted.connect(func(_n: RTSResourceNode) -> void: _go_fallow())
	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.pixel_size = 0.01
	_label.font_size = 36
	_label.outline_size = 10
	_label.outline_modulate = Color(0.08, 0.06, 0.04)
	_label.position = Vector3(0, 1.6, 0)
	building.add_child(_label)
	refresh_strips()


func _capacity() -> int:
	return int(_cfg.get("yield", 350)) + int(_cfg.get("yield_per_level", 100)) * (_building.level - 1)


## The farm.glb wheat strip nodes (Wheat_00..), found after the model is (re)instanced.
func refresh_strips() -> void:
	_strips.clear()
	var stack: Array[Node] = [_building]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and str(n.name).begins_with("Wheat_"):
			_strips.append(n)
		for c in n.get_children():
			stack.append(c)
	_strips.sort_custom(func(a: Node, b: Node) -> bool: return str(a.name) < str(b.name))
	# Keep each surface's own material (stalk sides and top differ); tint shared copies.
	_strip_mats.clear()
	if not _strips.is_empty():
		var m0 := _strips[0].mesh
		for i in range(m0.get_surface_count()):
			var src := m0.surface_get_material(i)
			_strip_mats.append((src.duplicate() if src is StandardMaterial3D else StandardMaterial3D.new()) as StandardMaterial3D)
	for s in _strips:
		s.material_override = null
		for i in range(mini(s.mesh.get_surface_count(), _strip_mats.size())):
			s.set_surface_override_material(i, _strip_mats[i])
	_update_visuals()


func _process(delta: float) -> void:
	if _game_ref != null and _game_ref.is_multiplayer_client():
		_update_visuals()
		_update_label()
		return
	match state:
		State.RIPE:
			_update_visuals()
		State.FALLOW:
			if auto_replant and _res.can_afford(GameData.int_cost(_cfg.get("replant_cost", {}))):
				replant()
		State.SEEDING:
			# Farmers at the field do the seeding; more farmers seed faster (same
			# diminishing returns as construction: farmers^0.75).
			var n := field.gatherer_count()
			if n > 0:
				timer -= delta * pow(float(n), RTSBuilding.BUILDER_EXP)
			if timer <= 0.0:
				field.seeding = false
				state = State.GROWING
				timer = _grow_time()
				state_changed.emit(self)
		State.GROWING:
			timer -= delta
			_update_visuals()
			if timer <= 0.0:
				_ripen()
	_update_label()


func _grow_time() -> float:
	return float(_cfg.get("grow_time", 20)) / maxf(_res.gather_mult("food"), 1.0)


## Replant now: pay, then seeding. Returns "" or a reason.
func replant() -> String:
	if state != State.FALLOW:
		return "The field is not fallow"
	var cost := GameData.int_cost(_cfg.get("replant_cost", {}))
	if not _res.spend(cost):
		return "Not enough Wood to replant"
	state = State.SEEDING
	field.seeding = true
	timer = float(_cfg.get("seed_time", 3))
	state_changed.emit(self)
	return ""


func _go_fallow() -> void:
	state = State.FALLOW
	field.harvestable = false
	state_changed.emit(self)
	_update_visuals()


func _ripen() -> void:
	capacity = _capacity()
	field.amount_remaining = capacity
	field.amount_max = capacity
	field.harvestable = true
	state = State.RIPE
	state_changed.emit(self)
	_update_visuals()


func _update_visuals() -> void:
	if _strips.is_empty():
		return
	for s in _strips:
		if not is_instance_valid(s):
			_strips.clear()
			return
	var n := _strips.size()
	match state:
		State.RIPE:
			var left := int(ceil(float(field.amount_remaining) / float(maxi(capacity, 1)) * n))
			for i in range(n):
				_strips[i].visible = i < left
				_strips[i].scale = Vector3.ONE
			_tint(Color(1, 1, 1))
		State.FALLOW, State.SEEDING:
			for s in _strips:
				s.visible = false
		State.GROWING:
			var t := 1.0 - clampf(timer / maxf(_grow_time(), 0.01), 0.0, 1.0)
			for s in _strips:
				s.visible = true
				s.scale = Vector3(1, maxf(0.08, t), 1)
			# Green shoots ripen to gold.
			_tint(Color(0.45, 0.95, 0.35).lerp(Color(1, 1, 1), smoothstep(0.55, 1.0, t)))


func status_text() -> String:
	match state:
		State.RIPE: return "Food %d / %d" % [field.amount_remaining, capacity]
		State.FALLOW: return "Fallow — replant (%s)" % ("auto" if auto_replant else "manual")
		State.SEEDING: return "Seeding…  %ds" % int(ceil(timer)) if field.gatherer_count() > 0 else "Seeding — needs a farmer"
		State.GROWING: return "Growing…  %ds" % int(ceil(timer))
	return ""


func progress() -> float:
	match state:
		State.RIPE: return float(field.amount_remaining) / float(maxi(capacity, 1))
		State.SEEDING: return 1.0 - timer / maxf(float(_cfg.get("seed_time", 3)), 0.01)
		State.GROWING: return 1.0 - timer / maxf(_grow_time(), 0.01)
	return 0.0


func _update_label() -> void:
	_label.text = status_text()
	_label.modulate = Color(1.0, 0.88, 0.55) if state == State.RIPE else (Color(0.95, 0.6, 0.5) if state == State.FALLOW else Color(0.6, 0.95, 0.6))
	_label.visible = state != State.RIPE or field.amount_remaining < capacity


func _tint(c: Color) -> void:
	for m in _strip_mats:
		m.albedo_color = c


func apply_net_farm_state(st: int, rem: int, cap: int, tmr: float, harv: bool, seed_flag: bool) -> void:
	state = clampi(st, 0, 3) as State
	capacity = maxi(1, cap)
	timer = maxf(0.0, tmr)
	if field != null:
		field.amount_remaining = clampi(rem, 0, capacity)
		field.amount_max = capacity
		field.harvestable = harv
		field.seeding = seed_flag
	_update_visuals()
	_update_label()
