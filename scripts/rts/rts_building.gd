extends StaticBody3D
class_name RTSBuilding
## A placed building: HP and level (2 levels per Age, data/buildings.json "levels"), and a
## production queue of train / research / upgrade / repair jobs that run over time.

signal queue_changed(building: RTSBuilding)
signal job_finished(building: RTSBuilding, job: Dictionary)
signal construction_finished(building: RTSBuilding)

const REVEAL_SHADER := preload("res://scripts/fx/build_reveal.gdshader")
## Builders speed construction with diminishing returns: rate = builders^BUILDER_EXP / build_time.
const BUILDER_EXP := 0.75

const MAX_QUEUE := 5

var data: BuildingData
var hp: int = 1200
var max_hp: int = 1200
var level: int = 1
var rally_point: Variant = null  # Vector3 or null
## Jobs: {"type": "train"|"research"|"upgrade"|"repair", "id": String, "time": float,
##        "elapsed": float, "cost": Dictionary}
var queue: Array[Dictionary] = []
var is_selected: bool = false:
	set(value):
		var became := value and not is_selected
		is_selected = value
		if _ring != null:
			_ring.visible = value
			if became:
				_ring.pop_in()
		if _select_aura != null:
			_select_aura.visible = value
			if became:
				_select_aura.scale = Vector3(0.75, 1.0, 0.75)
				create_tween().tween_property(_select_aura, "scale", Vector3.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_update_bar()

## Team (TeamColors.PLAYER = yours; else an enemy building, tinted red).
var team: int = TeamColors.PLAYER
var net_id: int = 0
var _cached_game: RTSGame = null
var _sim_t: float = 0.0
var _bar: HealthBar

var _ring: SelectionRing
var _select_aura: MeshInstance3D

# Construction (villager-built): progress 0..1, HP rises from 10% with it.
var constructing: bool = false
var demolishing: bool = false
var build_progress: float = 0.0
var _hammer_t: float = 0.0  # time to the next construction hammer sound
var builders_now: int = 0  # villagers that worked this frame
var _work_count: int = 0
## Last time each builder hammered here. Work is physics-driven and the countdown is
## process-driven, so "working" means "worked in the last WORK_WINDOW seconds" (no flicker).
var _worked_at: Dictionary = {}
const WORK_WINDOW := 0.25
var _fx: ConstructionFX
var _reveal: Array[ShaderMaterial] = []
var _model_h: float = 3.0
var _countdown: Label3D
var farm: RTSFarm  # Farms only (set up by RTSGame)
var auto_repair: bool = false
## A moved building (RTSGame.move_site): the site rebuilds itself over this many seconds, no villagers
## needed; RTSGame then restores `move_restore` ({"level", "hp_frac"}). 0 = a normal site.
var self_build_time: float = 0.0
var move_restore: Dictionary = {}
var time_since_damaged: float = 999.0


func setup(p_data: BuildingData) -> void:
	data = p_data
	auto_repair = (p_data.id == "TC") or (p_data.category == "Defense")
	max_hp = GameData.max_hp(p_data.id, level)
	hp = max_hp
	_build_selection_ring()
	_update_level_marks()
	_start_ambient_anims(self)


## Called by RTSGame once the model is in place: team colours and the health bar.
func init_team(p_team: int) -> void:
	team = p_team
	TeamColors.apply(self, team)
	if TeamColors.is_enemy(team) and _ring != null:
		_ring.queue_free()
		_ring = SelectionRing.create(float(maxi(data.footprint.x, data.footprint.y)) * 1.05, TeamColors.ENEMY_UI, 16, 0.08)
		add_child(_ring)
	_bar = HealthBar.create(float(maxi(data.footprint.x, data.footprint.y)) * 1.1, _measure_model_height() + 0.6, TeamColors.is_enemy(team))
	add_child(_bar)
	_update_bar()
	_update_level_marks()


func _update_bar() -> void:
	if _bar == null:
		return
	_bar.set_value(hp, max_hp)
	_bar.visible = not demolishing and not constructing and (hp < max_hp or is_selected)


func refresh_bar() -> void:
	_update_bar()


func _game() -> RTSGame:
	if _cached_game == null or not is_instance_valid(_cached_game):
		_cached_game = get_tree().get_first_node_in_group("rts_game") as RTSGame
	return _cached_game


## Hit by a unit: lose HP (armour applied by RTSGame.deal_damage); at 0 it is destroyed.
func take_damage(amount: int, _attacker: Node3D) -> void:
	if demolishing:
		return
	if amount > 0:
		time_since_damaged = 0.0
		var g := get_tree().get_first_node_in_group("rts_game") as RTSGame
		if g != null:
			g.notify_attacked(team, global_position, _attacker)
	hp = maxi(0, hp - amount)
	_update_bar()
	if hp <= 0:
		var g := _game()
		if g != null:
			g.destroy_building(self)



## Footprint in tiles as placed: width and depth swap when the building is turned a quarter.
func footprint_now() -> Vector2i:
	var quarter := absf(fposmod(rotation.y, PI) - PI * 0.5) < 0.1
	return Vector2i(data.footprint.y, data.footprint.x) if quarter else data.footprint


func age() -> int:
	return GameData.age_of_level(level)


func current_job() -> Dictionary:
	return queue[0] if not queue.is_empty() else {}


func progress() -> float:
	if queue.is_empty():
		return 0.0
	var j := queue[0]
	return clampf(float(j["elapsed"]) / maxf(float(j["time"]), 0.01), 0.0, 1.0)


func enqueue(job: Dictionary) -> bool:
	if queue.size() >= MAX_QUEUE:
		return false
	job["elapsed"] = 0.0
	queue.append(job)
	queue_changed.emit(self)
	return true


## Removes job `index`; returns it so the caller can refund its cost.
func cancel(index: int) -> Dictionary:
	if index < 0 or index >= queue.size():
		return {}
	var j: Dictionary = queue[index]
	queue.remove_at(index)
	queue_changed.emit(self)
	return j


func has_queued(type: String, id: String = "") -> bool:
	for j in queue:
		if j["type"] == type and (id.is_empty() or j["id"] == id):
			return true
	return false


## A builder villager calls this every physics frame it is working on the site.
## Villagers who have worked on this site (the ones who finish it, e.g. a farm's first farmers).
var builders: Array[RTSUnit] = []


func register_work(unit: RTSUnit = null) -> void:
	_work_count += 1
	_worked_at[unit.get_instance_id() if unit != null else 0] = _sim_t
	if unit != null and not builders.has(unit):
		builders.append(unit)


func begin_construction() -> void:
	builders.clear()
	constructing = true
	build_progress = 0.0
	hp = maxi(1, int(max_hp * 0.1))
	var meshes := _model_meshes()
	var aabb := AABB()
	var first := true
	for mi in meshes:
		var box := mi.global_transform * mi.get_aabb()
		aabb = box if first else aabb.merge(box)
		first = false
	_model_h = maxf(aabb.end.y - global_position.y, 1.0) if not first else 3.0
	_apply_reveal()
	_fx = ConstructionFX.create(Vector2(data.footprint) * 2.0, _model_h)
	add_child(_fx)
	_set_clip(0.0)
	# Floating countdown above the scaffold, visible without selecting the site.
	_countdown = Label3D.new()
	_countdown.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_countdown.no_depth_test = true
	_countdown.pixel_size = 0.012
	_countdown.font_size = 44
	_countdown.outline_size = 12
	_countdown.modulate = Color(1.0, 0.88, 0.55)
	_countdown.outline_modulate = Color(0.08, 0.06, 0.04)
	_countdown.position = Vector3(0, _label_height(), 0)
	add_child(_countdown)
	_update_countdown()


## "0:08" while builders work (estimate at the current builder count), else a waiting hint.
func _update_countdown() -> void:
	if _countdown == null:
		return
	var pct := int(build_progress * 100.0)
	if self_build_time > 0.0:
		var left := int(ceil((1.0 - build_progress) * self_build_time))
		_countdown.text = "Moving  %d:%02d" % [left / 60, left % 60]
		_countdown.modulate = Color(1.0, 0.88, 0.55)
		return
	if builders_now <= 0:
		_countdown.text = "%d%%  ·  needs builders" % pct
		_countdown.modulate = Color(0.95, 0.6, 0.5)
		return
	var rate := pow(float(builders_now), BUILDER_EXP) / maxf(data.build_time, 1.0)
	var secs := int(ceil((1.0 - build_progress) / rate))
	_countdown.text = "%d:%02d" % [secs / 60, secs % 60]
	_countdown.modulate = Color(1.0, 0.88, 0.55)


func _apply_reveal() -> void:
	_reveal.clear()
	for mi in _model_meshes():
		for i in range(mi.get_surface_override_material_count()):
			var src := mi.get_active_material(i)
			var sm := ShaderMaterial.new()
			sm.shader = REVEAL_SHADER
			if src is BaseMaterial3D:
				var bm := src as BaseMaterial3D
				sm.set_shader_parameter("use_texture", bm.albedo_texture != null)
				sm.set_shader_parameter("albedo_tex", bm.albedo_texture)
				sm.set_shader_parameter("albedo_color", bm.albedo_color)
			sm.set_shader_parameter("base_y", global_position.y)
			mi.set_surface_override_material(i, sm)
			_reveal.append(sm)


func _clear_reveal() -> void:
	for mi in _model_meshes():
		for i in range(mi.get_surface_override_material_count()):
			mi.set_surface_override_material(i, null)
	_reveal.clear()
	# The enemy tint lives in the same surface overrides; put it back, or a finished (or
	# aged-up) enemy building loses it until a wall rebuild tints just some of its pieces.
	TeamColors.apply(self, team)


func _model_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	var stack: Array[Node] = []
	for c in get_children():
		if c == _ring or c is CollisionShape3D or c is RTSResourceNode or c is ConstructionFX or c is Label3D or c is RTSFarm or c is LevelBanners or c is HealthBar:
			continue
		stack.append(c)
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			out.append(n)
		for c in n.get_children():
			stack.append(c)
	return out


func _set_clip(t: float) -> void:
	for sm in _reveal:
		sm.set_shader_parameter("clip_y", t * _model_h * 1.04 + 0.02)


func _finish_construction() -> void:
	constructing = false
	build_progress = 1.0
	hp = max_hp
	_clear_reveal()
	if _countdown != null:
		_countdown.queue_free()
		_countdown = null
	if _fx != null:
		_fx.queue_free()
		_fx = null
	ConstructionFX.burst(get_parent() as Node3D, global_position + Vector3(0, 0.2, 0), float(maxi(data.footprint.x, data.footprint.y)) * 1.1)
	construction_finished.emit(self)


func _process(delta: float) -> void:
	if demolishing:
		return
	_update_work_smoke()
	_sim_t += delta
	var g_proc := _game()
	if g_proc != null and g_proc.is_multiplayer_client():
		if constructing:
			_set_clip(build_progress)
			if _fx != null:
				_fx.set_working(builders_now > 0)
			_update_countdown()
			return
		time_since_damaged = minf(time_since_damaged + delta, 999.0)
		if queue.is_empty():
			_end_works()
			return
		var j_cli := queue[0]
		j_cli["elapsed"] = minf(maxf(float(j_cli["time"]) - 0.05, 0.0), float(j_cli["elapsed"]) + delta)
		_update_works(j_cli)
		return
	if constructing:
		var now := _sim_t
		for k in _worked_at.keys():
			if now - float(_worked_at[k]) > WORK_WINDOW:
				_worked_at.erase(k)
		builders_now = _worked_at.size()
		_work_count = 0
		if builders_now > 0:
			_hammer_t -= delta
			if _hammer_t <= 0.0:
				_hammer_t = randf_range(0.8, 1.3)
				Sfx.at("construct", global_position, -5.0)
			build_progress = minf(1.0, build_progress + pow(float(builders_now), BUILDER_EXP) / maxf(data.build_time, 1.0) * delta * _build_mult())
			hp = maxi(hp, int(max_hp * (0.1 + 0.9 * build_progress)))
			_set_clip(build_progress)
		if self_build_time > 0.0:
			build_progress = minf(1.0, build_progress + delta / self_build_time)
			hp = maxi(hp, int(max_hp * (0.1 + 0.9 * build_progress)))
			_set_clip(build_progress)
		if _fx != null:
			_fx.set_working(builders_now > 0)
		_update_countdown()
		if build_progress >= 1.0:
			_finish_construction()
		return
	time_since_damaged = minf(time_since_damaged + delta, 999.0)
	if queue.is_empty():
		_end_works()
		return
	var j := queue[0]
	j["elapsed"] = float(j["elapsed"]) + delta
	_update_works(j)
	if float(j["elapsed"]) >= float(j["time"]):
		queue.pop_front()
		_end_works()  # before the job's effect (an Age upgrade swaps the model)
		job_finished.emit(self, j)
		queue_changed.emit(self)


func apply_client_construction_finished() -> void:
	if constructing:
		_finish_construction()


func set_sheltered_exact(n: int) -> void:
	var target := maxi(0, n)
	if target != sheltered:
		shelter_changed(target - sheltered)


## Works on the building itself (upgrade, repair): scaffolding with working dust and a
## floating "Upgrading to Lv 3 · 0:12" label, so they show without selecting the building.
var _works_fx: ConstructionFX
var _works_label: Label3D


func _update_works(j: Dictionary) -> void:
	var kind := str(j.get("type", ""))
	if kind != "upgrade" and kind != "repair":
		_end_works()
		return
	if _works_fx == null:
		var h := _measure_model_height()
		_works_fx = ConstructionFX.create(Vector2(data.footprint) * 2.0, h)
		add_child(_works_fx)
		_works_fx.set_working(true)
		_works_fx.scale = Vector3(1, 0.01, 1)
		create_tween().tween_property(_works_fx, "scale", Vector3.ONE, 0.5).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_works_label = Label3D.new()
		_works_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_works_label.no_depth_test = true
		_works_label.pixel_size = 0.012
		_works_label.font_size = 40
		_works_label.outline_size = 12
		_works_label.modulate = Color(0.75, 0.95, 0.80) if kind == "upgrade" else Color(1.0, 0.88, 0.55)
		_works_label.outline_modulate = Color(0.08, 0.06, 0.04)
		_works_label.position = Vector3(0, _label_height(), 0)
		add_child(_works_label)
	var secs := maxi(0, int(ceil(float(j["time"]) - float(j["elapsed"]))))
	var clock := "%d:%02d" % [secs / 60, secs % 60]
	_works_label.text = ("Upgrading to Lv %s  ·  %s" % [j.get("id", ""), clock]) if kind == "upgrade" else ("Repairing  ·  %s" % clock)


func _end_works() -> void:
	if _works_fx != null:
		_works_fx.queue_free()
		_works_fx = null
	if _works_label != null:
		_works_label.queue_free()
		_works_label = null


## Where a site's or upgrade's floating label goes: clear of the scaffold (which rises
## model height + 0.3 m) and never inside it, even for low buildings such as a farm.
func _label_height() -> float:
	return maxf(_model_h, 1.6) + 1.2


func _measure_model_height() -> float:
	var aabb := AABB()
	var first := true
	for mi in _model_meshes():
		var box := mi.global_transform * mi.get_aabb()
		aabb = box if first else aabb.merge(box)
		first = false
	return maxf(aabb.end.y - global_position.y, 1.0) if not first else 3.0


## Research multiplier on max HP (building_hp effects), kept across level changes.
var hp_mult: float = 1.0


func set_hp_mult(m: float) -> void:
	if is_equal_approx(m, hp_mult):
		return
	var frac := float(hp) / float(maxi(max_hp, 1))
	hp_mult = m
	max_hp = roundi(GameData.max_hp(data.id, level) * hp_mult)
	hp = maxi(1, roundi(max_hp * frac))
	_update_bar()


func apply_level(new_level: int) -> void:
	var old_age := age()
	var frac := float(hp) / float(maxi(max_hp, 1))
	level = new_level
	max_hp = roundi(GameData.max_hp(data.id, level) * hp_mult)
	hp = int(round(max_hp * frac))
	if age() != old_age:
		_swap_model(GameData.model_path(data.id, level, RTSGame.team_settlement(team)))
		_play_rise_in.call_deferred()
	_update_level_marks()
	_update_bar()


## Odd levels (Lv 1, 3, 5, 7, 9): 1 settlement sigil flag; even levels (Lv 2, 4, 6, 8, 10): 2 flags.
## Farms use compact fence-post corner pennants so the wheat field stays unobstructed.
var _level_marks: LevelBanners


func _update_level_marks() -> void:
	if data == null:
		return
	# Wall sections carry no level flags (a long wall would be a row of banners).
	if GameData.building(data.id).get("wall", false) or GameData.building(data.id).get("gate", false):
		return
	var want_count := 1  # one level per Age: one flag
	if _level_marks != null and _level_marks.flag_count == want_count and _level_marks.team_id == team:
		return
	if _level_marks != null:
		remove_child(_level_marks)
		_level_marks.queue_free()
		_level_marks = null
	var is_farm := data.id == "FM"
	_level_marks = LevelBanners.create(Vector2(data.footprint) * 2.0, want_count, team, is_farm)
	add_child(_level_marks)
	_level_marks.scale = Vector3(1, 0.01, 1)
	create_tween().tween_property(_level_marks, "scale", Vector3.ONE, 0.55).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## After an Age model swap: dust ring, then the new model rises from the ground in ~1.2 s.
func _play_rise_in() -> void:
	ConstructionFX.burst(get_parent() as Node3D, global_position + Vector3(0, 0.2, 0), float(maxi(data.footprint.x, data.footprint.y)) * 1.1)
	var aabb := AABB()
	var first := true
	for mi in _model_meshes():
		var box := mi.global_transform * mi.get_aabb()
		aabb = box if first else aabb.merge(box)
		first = false
	_model_h = maxf(aabb.end.y - global_position.y, 1.0) if not first else 3.0
	_apply_reveal()
	_set_clip(0.0)
	var tw := create_tween()
	tw.tween_method(_set_clip, 0.0, 1.0, 1.2).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	tw.tween_callback(_clear_reveal)


## Demolish: the building tilts and sinks into a dust cloud, leaves rubble, then frees itself.
## Collision is removed at once so the footprint is free immediately.
func collapse() -> void:
	demolishing = true
	Sfx.at("collapse", global_position)
	_end_works()
	collision_layer = 0
	is_selected = false
	queue.clear()
	if _fx != null:
		_fx.queue_free()
	if _countdown != null:
		_countdown.queue_free()
	var parent := get_parent() as Node3D
	var r := float(maxi(data.footprint.x, data.footprint.y))
	ConstructionFX.burst(parent, global_position + Vector3(0, 0.3, 0), r * 0.9)
	ConstructionFX.burst(parent, global_position + Vector3(0, 1.2, 0), r * 0.6)
	ConstructionFX.rubble(parent, global_position, Vector2(data.footprint) * 2.0)
	var tw := create_tween().set_parallel(true)
	var side := 1.0 if randf() < 0.5 else -1.0
	tw.tween_property(self, "rotation_degrees:z", side * 9.0, 1.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(self, "position:y", position.y - 6.0, 1.6).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(queue_free)


func _swap_model(path: String) -> void:
	var scene := load(path) as PackedScene
	if scene == null:
		return
	for c in get_children():
		if c is CollisionShape3D or c == _ring or c == _select_aura or c is RTSResourceNode or c is Label3D or c is RTSFarm or c == _level_marks or c == _bar or c.name == "WallPieces":
			continue
		c.queue_free()
	var model := RTSBuilding.instance_model(scene)
	add_child(model)
	TeamColors.apply(model, team)
	_start_ambient_anims(model)
	_smoke_nodes.clear()
	_smoke_state = -1
	if farm != null:
		farm.refresh_strips.call_deferred()


## ---- Facing convention (one place for every placement path) ----
## A building node's yaw is purely logical: `facing_yaw(turns)` puts its front toward the
## camera (south) at turns 0, and each turn is a further 90° (R / Shift+R). The model child is
## pre-turned by `instance_model` so its baked `Front` marker lines up with the node's front,
## whatever side the artist put it on. Always create building models through `instance_model`.

static var _front_fix_cache: Dictionary = {}


## Yaw of a building node at `turns` quarter turns (0 = front faces the camera).
static func facing_yaw(turns: int = 0) -> float:
	return RTSMapParser.DEFAULT_FACING_YAW - float(maxi(turns, 0)) * PI * 0.5


## Instantiates a building model turned so its `Front` marker sits on the node's -Z (the side
## `facing_yaw` aims at the camera). Models without a marker are left as authored (-Z front).
static func instance_model(scene: PackedScene) -> Node3D:
	var model := scene.instantiate() as Node3D
	if model == null:
		return null
	var key := scene.resource_path
	var fix: float
	if key != "" and _front_fix_cache.has(key):
		fix = _front_fix_cache[key]
	else:
		fix = _front_fix(model)
		if key != "":
			_front_fix_cache[key] = fix
	if fix != 0.0:
		model.rotation.y += fix
	return model


## Local yaw that brings the model's Front marker onto -Z, snapped to 90° so footprints stay
## on the grid. Works before the model is in the tree (walks parent transforms by hand).
static func _front_fix(model: Node3D) -> float:
	var front := model.find_child("Front", true, false) as Node3D
	if front == null:
		return 0.0
	var xf := Transform3D.IDENTITY
	var n: Node = front
	while n != null and n != model:
		if n is Node3D:
			xf = (n as Node3D).transform * xf
		n = n.get_parent()
	var p := xf.origin
	if Vector2(p.x, p.z).length() < 0.05:
		return 0.0
	# Angle of the marker from -Z, turning the model by its negative brings it back to -Z.
	var ang := atan2(-p.x, -p.z)
	var snapped := roundf(ang / (PI * 0.5)) * PI * 0.5
	return -snapped if absf(snapped) > 0.001 else 0.0


## A marker empty baked into the building GLB (seahill make_building_kit.py): "Front" (door
## side, every building), "Entry" (units come out / walk in), "Dropoff" (villagers unload).
## Returns the first of `names` found, in world space, or null (older models: callers fall back).
func marker_point(names: Array) -> Variant:
	for n in names:
		var m := find_child(str(n), true, false) as Node3D
		if m != null:
			return m.global_position
	return null


## Buildings whose chimney smokes only while they train a unit (military buildings, the Town
## Center for villagers and scouts, the Temple for monks); other buildings smoke always.
## Houses smoke while lived in (RTSGame._update_house_smoke sets lived_in); the Town Center
## also smokes while villagers shelter in it at the bell.
const WORK_SMOKE := ["BA", "SB", "AR", "SG", "TC", "TP", "HS"]
var lived_in := false
var _smoke_nodes: Array[Node3D] = []
var _smoke_players: Array[AnimationPlayer] = []
var _smoke_state := -1  # -1 unknown, 0 off, 1 on


func _update_work_smoke() -> void:
	if data == null or not WORK_SMOKE.has(data.id):
		return
	var busy := not queue.is_empty() and str(queue[0].get("type", "")) == "train"
	if data.id == "HS":
		busy = lived_in
	elif data.id == "TC" and sheltered > 0:
		busy = true
	var want := 1 if (not constructing and busy) else 0
	if want == _smoke_state:
		return
	if _smoke_nodes.is_empty():
		for n in find_children("smoke_*", "Node3D", true, false):
			_smoke_nodes.append(n as Node3D)
		_smoke_players.clear()
		for ap in find_children("*", "AnimationPlayer", true, false):
			if (ap as AnimationPlayer).has_animation("spin"):
				_smoke_players.append(ap as AnimationPlayer)
		if _smoke_nodes.is_empty():
			_smoke_state = want  # this model has no chimney
			return
	_smoke_state = want
	for n in _smoke_nodes:
		if is_instance_valid(n):
			n.visible = want == 1
	for ap in _smoke_players:
		if not is_instance_valid(ap):
			continue
		if want == 1:
			ap.play("spin")
		else:
			ap.stop()


## Ambient clips baked into a building GLB loop forever (the mill's `spin`: turning sails).
static func _start_ambient_anims(root: Node) -> void:
	for ap in root.find_children("*", "AnimationPlayer", true, false):
		var player := ap as AnimationPlayer
		if player.has_animation("spin"):
			player.get_animation("spin").loop_mode = Animation.LOOP_LINEAR
			player.play("spin")


func _build_selection_ring() -> void:
	var radius := float(maxi(data.footprint.x, data.footprint.y)) * 1.05
	_ring = SelectionRing.create(radius, SelectionRing.BUILDING, 16, 0.08)
	_ring.visible = is_selected
	add_child(_ring)

	# Glowing frosted-glass gradient aura pad under selected buildings
	_select_aura = MeshInstance3D.new()
	var pm := PlaneMesh.new()
	var span := float(maxi(data.footprint.x, data.footprint.y)) * 2.55
	pm.size = Vector2(span, span)
	_select_aura.mesh = pm
	_select_aura.position.y = 0.07
	var amat := ShaderMaterial.new()
	amat.shader = preload("res://scripts/fx/glass_aura.gdshader")
	amat.set_shader_parameter("core_color", Color(0.28, 0.94, 0.72, 1.0))
	amat.set_shader_parameter("rim_color", Color(0.98, 0.82, 0.42, 1.0))
	amat.set_shader_parameter("pulse_speed", 2.2)
	amat.set_shader_parameter("alpha_boost", 0.9)
	amat.render_priority = 105
	_select_aura.material_override = amat
	_select_aura.visible = is_selected
	add_child(_select_aura)


## Corvée Labor and the like (build_speed research), for the building's owning team.
func _build_mult() -> float:
	var g := _game()
	if g == null:
		return 1.0
	var rm := g.res_mgr_for(team)
	if rm == null:
		return 1.0
	return rm.build_mult("villager")


## Villagers sheltering inside (the bell): a floating "Sheltering N" over the building.
var sheltered: int = 0
var _shelter_label: Label3D


func shelter_changed(delta: int) -> void:
	sheltered = maxi(0, sheltered + delta)
	if sheltered == 0:
		if _shelter_label != null:
			_shelter_label.queue_free()
			_shelter_label = null
		return
	if _shelter_label == null:
		_shelter_label = Label3D.new()
		_shelter_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_shelter_label.no_depth_test = true
		_shelter_label.pixel_size = 0.012
		_shelter_label.font_size = 40
		_shelter_label.outline_size = 12
		_shelter_label.modulate = Color(1.0, 0.86, 0.45)
		_shelter_label.outline_modulate = Color(0.08, 0.06, 0.04)
		# Above an upgrade / repair label if one is showing.
		_shelter_label.position = Vector3(0, _label_height() + 2.2, 0)
		add_child(_shelter_label)
	_shelter_label.text = "Sheltering %d villager%s" % [sheltered, "" if sheltered == 1 else "s"]


var _garrison_cd: float = 0.0


func _physics_process(delta: float) -> void:
	var g_chk := _game()
	if g_chk != null and g_chk.is_multiplayer_client():
		return
	if demolishing or constructing or data == null or data.id != "TC" or sheltered <= 0:
		return
	_garrison_cd -= delta
	if _garrison_cd > 0.0:
		return
	var ga: Dictionary = GameData.building("TC").get("garrison_attack", {})
	_garrison_cd = float(ga.get("attack_time", 1.6))
	var g := g_chk
	if g == null:
		return
	# Sheltering villagers shoot out of the Town Center's windows (data/buildings.json
	# "garrison_attack"): up to max_arrows per volley within reach (default 10.5 m).
	var reach := float(ga.get("range", 10.5))
	var near: Array = []
	var foes: Array = g.enemy_units if team == TeamColors.PLAYER else g.units
	for e in foes:
		if is_instance_valid(e) and not e.dead and e.garrisoned == null:
			var d := global_position.distance_to(e.global_position)
			if d <= reach:
				near.append([d, e])
	if near.is_empty():
		return
	near.sort_custom(func(a, b): return a[0] < b[0])
	var max_arrows := int(ga.get("max_arrows", 5))
	var dmg_per_vil := float(ga.get("damage_per_villager", 4.0))
	var n := clampi(ceili(sheltered / 2.0), 1, max_arrows)
	var dmg := maxi(1, roundi(float(sheltered) * dmg_per_vil / float(n)))
	var half := float(data.footprint.x) * g.map_data.tile_size * 0.5
	for k in n:
		var target: RTSUnit = near[k % near.size()][1]
		var dir := target.global_position - global_position
		dir.y = 0.0
		dir = dir.normalized()
		var side := dir.cross(Vector3.UP)
		var from := global_position + dir * (half - 0.2) + side * randf_range(-half * 0.6, half * 0.6) + Vector3(0.0, randf_range(1.6, 2.6), 0.0)
		var tc := self
		var fire := func() -> void:
			if is_instance_valid(target) and not target.dead:
				if g.is_multiplayer_host():
					g.net_emit_fx({"k": "arrow", "from": from, "tid": target.net_id})
				g.defenses.arrow_fx(from, target, func() -> void:
					if is_instance_valid(target) and not target.dead:
						target.take_damage(dmg, tc if is_instance_valid(tc) else null))
		if k == 0:
			fire.call()
		else:
			get_tree().create_timer(0.1 * k).timeout.connect(fire)
