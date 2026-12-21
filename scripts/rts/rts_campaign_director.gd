extends Node
## Runtime Elephant Mission Director for Campaign Mode.
## Coordinates timed & signal-driven story dispatches, Timed Defense off-map wave
## schedules, and Chapter 3 Jade Chest Race periodic respawns + rival scout steering.

signal dispatch_requested(speaker: String, text: String, focus_pos: Variant)

var game: RTSGame
var chapter: Dictionary = {}
var difficulty: String = "normal"
var diff_mods: Dictionary = {}

var _fired: Dictionary = {}
var _jade_respawn_t: float = 0.0
var _respawn_cursor: int = 0
var _rival_steer_t: float = 0.0
var _rival_caravan_t: float = 0.0


func setup(g: RTSGame, chapter_data: Dictionary, diff_id: String, all_diff_mods: Dictionary) -> void:
	game = g
	chapter = chapter_data.duplicate(true)
	difficulty = diff_id
	diff_mods = all_diff_mods.get(diff_id, {}).duplicate(true)

	var sched: Dictionary = chapter.get("wave_schedule", {})
	if not sched.is_empty() and game.raids != null:
		game.raids.setup_wave_schedule(sched, diff_mods)

	var js: Dictionary = chapter.get("jade_setup", {})
	_jade_respawn_t = 0.0
	if str(chapter.get("archetype", "")) == "jade_race":
		var rate := maxf(0.25, float(diff_mods.get("rival_jade_rate_mult", 1.0)))
		_rival_caravan_t = float(js.get("rival_caravan_interval_sec", 48.0)) / rate

	if game.objectives != null:
		game.objectives.completed.connect(func(_id: String) -> void: _check_dispatches())
	var rm := game.resource_manager_ref()
	if rm != null:
		rm.age_changed.connect(func(_age: int) -> void: _check_dispatches())
	game.jade_chest_collected.connect(func(_amt: int, _pos: Vector3) -> void: _check_dispatches())
	game.enemy_jade_chest_collected.connect(func(_amt: int, _pos: Vector3) -> void: _check_dispatches())
	print("CAMPAIGN mission_start id=%s diff=%s archetype=%s" % [
		str(chapter.get("id", "")), difficulty, str(chapter.get("archetype", ""))
	])
	_check_dispatches()


func _process(delta: float) -> void:
	if game == null or game.objectives == null or game.objectives.won or game.objectives.lost:
		return
	_check_dispatches()

	if str(chapter.get("archetype", "")) == "jade_race":
		_tick_jade_race(delta)


func _tick_jade_race(delta: float) -> void:
	var js: Dictionary = chapter.get("jade_setup", {})
	var cells: Array = js.get("respawn_cells", [])
	if not cells.is_empty():
		var interval := float(js.get("respawn_interval_sec", 35.0))
		_jade_respawn_t += delta
		if _jade_respawn_t >= interval:
			_jade_respawn_t = 0.0
			if game.jade_chests.size() < 12:
				var picked := _pick_respawn_cell(cells)
				if picked.x >= 0:
					var elev := 0
					if game.map_data != null and game.map_data.layers.has("elevation"):
						elev = int(game.map_data.layers["elevation"][picked.y][picked.x])
					var wp := game.map_data.grid_to_world(picked, elev)
					var amt := int(js.get("respawn_amount", 50))
					game.spawn_jade_chest_at(wp, amt)
					dispatch_requested.emit("Spirit Cache", "A fresh %d-Jade cache has appeared in the contested valley." % amt, wp)

	# Steer the rival scout toward unclaimed chests periodically: not in the opening (the player
	# needs time to scout too) and never on difficulties that switch it off (Easy).
	var steer_from := float(js.get("rival_steer_delay_sec", 60.0)) * float(diff_mods.get("rival_steer_delay_mult", 1.0))
	if bool(diff_mods.get("rival_scout_steer", true)) and game.match_elapsed >= steer_from:
		_rival_steer_t += delta
		if _rival_steer_t >= 4.0:
			_rival_steer_t = 0.0
			_steer_enemy_to_chest()

	# Steady rival expedition Jade income scaled by difficulty so the race cannot stall.
	var rate := maxf(0.25, float(diff_mods.get("rival_jade_rate_mult", 1.0)))
	var base_caravan := float(js.get("rival_caravan_interval_sec", 48.0))
	if base_caravan > 0.0:
		_rival_caravan_t -= delta
		if _rival_caravan_t <= 0.0:
			_rival_caravan_t = base_caravan / rate
			var erm := game.enemy_resource_manager()
			if erm != null and game.enemy_ai != null and not bool(game.enemy_ai.defeated):
				var amt := int(js.get("rival_caravan_amount", 25))
				erm.add_resource("jade", amt)
				dispatch_requested.emit("Rival Expedition", "Enemy scouts secured %d Jade via supply caravan." % amt, null)


func _pick_respawn_cell(cells: Array) -> Vector2i:
	if cells.is_empty() or game.map_data == null:
		return Vector2i(-1, -1)
	var ts := game.map_data.tile_size
	for step in cells.size():
		var idx := (_respawn_cursor + step) % cells.size()
		var item: Variant = cells[idx]
		if not (item is Array) or (item as Array).size() < 2:
			continue
		var c := Vector2i(int(item[0]), int(item[1]))
		var wp := Vector3(float(c.x) * ts, 0.0, float(c.y) * ts)
		var busy := false
		for ch in game.jade_chests:
			if is_instance_valid(ch) and not ch.collected and Vector2(ch.global_position.x - wp.x, ch.global_position.z - wp.z).length() < 4.0:
				busy = true
				break
		if not busy:
			_respawn_cursor = (idx + 1) % cells.size()
			return c
	return Vector2i(-1, -1)


## Sends one rival unit that can open chests (scouts cannot): a soldier if it has one, else a
## villager.
func _steer_enemy_to_chest() -> void:
	if game.jade_chests.is_empty():
		return
	var scout: RTSUnit = null
	for want_villager in [false, true]:
		for eu in game.enemy_units:
			if not is_instance_valid(eu) or eu.dead or eu.unit_type == "scout":
				continue
			if (eu.unit_type == "villager") == want_villager:
				scout = eu
				break
		if scout != null:
			break
	if scout == null:
		return
	var best: RTSJadeChest = null
	var best_d := INF
	for ch in game.jade_chests:
		if is_instance_valid(ch) and not ch.collected:
			var d := scout.global_position.distance_squared_to(ch.global_position)
			if d < best_d:
				best_d = d
				best = ch
	if best != null:
		if scout.has_method("set_auto_scout"):
			scout.set_auto_scout(false)
		scout.move_to(best.global_position)


func _check_dispatches() -> void:
	var list: Array = chapter.get("dispatches", [])
	for i in list.size():
		if _fired.has(i):
			continue
		var d: Variant = list[i]
		if not (d is Dictionary):
			continue
		var dd := d as Dictionary
		var fire := false
		match str(dd.get("trigger", "at_time")):
			"at_time":
				fire = game.match_elapsed >= float(dd.get("sec", 0.0))
			"on_age":
				var rm := game.resource_manager_ref()
				fire = rm != null and rm.current_age >= int(dd.get("age", 2))
			"on_objective":
				fire = game.objectives != null and game.objectives.is_done(str(dd.get("objective_id", "")))
			"on_enemy_jade":
				var erm := game.enemy_resource_manager()
				fire = erm != null and int(erm.gathered_total.get("jade", 0)) >= int(dd.get("amount", 100))
		if fire:
			_fired[i] = true
			var focus: Variant = _resolve_focus(str(dd.get("focus_tag", "")))
			var spk := str(dd.get("speaker", "Dispatch"))
			var txt := str(dd.get("text", ""))
			print("CAMPAIGN dispatch_fired id=%s idx=%d speaker=%s" % [str(chapter.get("id", "")), i, spk])
			dispatch_requested.emit(spk, txt, focus)


func _resolve_focus(tag: String) -> Variant:
	if tag.is_empty() or game == null:
		return null
	if tag == "player_tc":
		for b in game.get_buildings():
			if b.data != null and b.data.id == "TC":
				return b.global_position
	elif tag == "enemy_tc":
		for eb in game.get_enemy_buildings():
			if eb.data != null and eb.data.id == "TC":
				return eb.global_position
	for eb in game.get_enemy_buildings():
		if str(eb.get_meta("mission_tag", "")) == tag:
			return eb.global_position
	for b in game.get_buildings():
		if str(b.get_meta("mission_tag", "")) == tag:
			return b.global_position
	return null
