extends Node
class_name RTSRaids
## Scripted raids (data/raids.json): the first opponent before a real AI.
##
## A Raider Camp (an enemy building, tinted red) appears at the reachable spot farthest
## from your Town Center camp_warning seconds before the first wave. Every wave spawns at
## the camp and goes for your Town Center (see _direct). The raiders' Age rises every
## waves_per_age waves, bringing rams, healers and better troops. Destroy the camp and the
## raids end.
##
##   raids = RTSRaids.new(); add_child(raids); raids.setup(game, res_mgr)
##   raids.spawn_wave_now()   # pause-menu test hook
##   signal announce(text)    # HUD shows these as toasts

signal announce(text: String)

var game: RTSGame
var res_mgr: ResourceManager
var cfg: Dictionary = {}
var camp: RTSBuilding
var camp_cell := Vector2i(-1, -1)
var wave := 0
var over := false
var human_mode := false
var schedule_active := false
var off_map_spawns: Array[Vector2i] = []
var wave_size_mult: float = 1.0
var wave_interval_mult: float = 1.0
var ignore_camp_destruction: bool = false
var _t := 0.0
var _next_wave := 0.0
var _hunt_t := 0.0


func setup(g: RTSGame, rm: ResourceManager) -> void:
	game = g
	res_mgr = rm
	var f := FileAccess.open("res://data/raids.json", FileAccess.READ)
	cfg = JSON.parse_string(f.get_as_text()) if f != null else {}
	if game.map_data != null and game.map_data.effective_enemy_ai() != "raids":
		return
	_next_wave = float(cfg.get("first_wave", 240))
	camp_cell = _pick_camp_cell()
	game.building_destroyed.connect(func(b: RTSBuilding) -> void:
		if b == camp and not ignore_camp_destruction:
			over = true
			announce.emit("The Raider Camp is destroyed: the raids are over."))


func setup_wave_schedule(sched: Dictionary, diff_mods: Dictionary) -> void:
	schedule_active = true
	over = false
	ignore_camp_destruction = bool(sched.get("ignore_camp_destruction", true))
	wave_size_mult = float(diff_mods.get("wave_size_mult", 1.0))
	wave_interval_mult = float(diff_mods.get("wave_interval_mult", 1.0))
	for k in ["first_wave", "interval", "base", "per_wave", "per_age", "max_wave", "waves_per_age"]:
		if sched.has(k):
			cfg[k] = sched[k]
	off_map_spawns.clear()
	for pt in sched.get("off_map_spawns", []):
		if pt is Array and (pt as Array).size() >= 2:
			off_map_spawns.append(Vector2i(int(pt[0]), int(pt[1])))
	_t = 0.0
	_next_wave = float(cfg.get("first_wave", 90)) * wave_interval_mult


func _process(delta: float) -> void:
	if game == null or (human_mode and not schedule_active):
		return
	_hunt_t -= delta
	if _hunt_t <= 0.0:
		_hunt_t = 2.0
		_hunt()  # raiders still on the map are directed even once the raids are over
	if over or (camp_cell.x < 0 and off_map_spawns.is_empty()):
		return
	_t += delta
	if not schedule_active and camp == null and _t >= _next_wave - float(cfg.get("camp_warning", 60)):
		_make_camp()
	if _t >= _next_wave:
		_spawn_wave()
		var jit := float(cfg.get("interval_jitter", 0.0))
		_next_wave += float(cfg.get("interval", 180)) * wave_interval_mult * randf_range(1.0 - jit, 1.0 + jit)


## Test hook: a wave now (making the camp first if needed).
func spawn_wave_now() -> void:
	if human_mode:
		if game != null and game.enemy_ai != null and game.enemy_ai.has_method("launch_attack_now"):
			game.enemy_ai.launch_attack_now()
		return
	if over or camp_cell.x < 0:
		announce.emit("No raids on this map." if camp_cell.x < 0 else "The raids are over.")
		return
	if camp == null:
		_make_camp()
	_spawn_wave()


func _home() -> Vector3:
	for b in game.get_buildings():
		if b.data.id == "TC":
			return b.global_position
	return Vector3(game.map_data.width, 0, game.map_data.height) * game.map_data.tile_size * 0.5


## Farthest open 2x2 spot from the Town Center that can still walk to it.
## When `avoid_player` is true (at actual camp spawn time), avoids spots with player units
## nearby or currently in player sight so the camp never drops on top of standby troops.
func _pick_camp_cell(avoid_player: bool = false) -> Vector2i:
	var md := game.map_data
	var ts := md.tile_size
	var home := _home()
	var ter: Array = md.layers["terrain"]
	var clear_hidden: Array[Dictionary] = []
	var clear_any: Array[Dictionary] = []
	var fallback: Array[Dictionary] = []

	var step := 2 if avoid_player else 8
	for y in range(0, md.height - 1, step):
		for x in range(0, md.width - 1, step):
			var ok := true
			for dy in range(0, 2):
				for dx in range(0, 2):
					var c := Vector2i(x + dx, y + dy)
					if game.occupied_cells.has(c) or str(ter[c.y][c.x]) not in ["GR", "SA", "SN"]:
						ok = false
					elif not game.path_grid.is_free(game.path_grid.to_cell(Vector3(c.x * ts, 0, c.y * ts))):
						ok = false
			if not ok:
				continue
			var p := Vector3((x + 0.5) * ts, 0, (y + 0.5) * ts)
			var d := p.distance_to(home)
			var entry := {"cell": Vector2i(x, y), "d": d}
			fallback.append(entry)
			if not avoid_player:
				continue
			# Check clearance from player units and buildings.
			var unit_clear := true
			for u in game.units:
				if is_instance_valid(u) and not u.dead and u.garrisoned == null:
					if u.global_position.distance_to(p) < 10.0:
						unit_clear = false
						break
			if not unit_clear:
				continue
			for b in game.get_buildings():
				if is_instance_valid(b) and b.global_position.distance_to(p) < 10.0:
					unit_clear = false
					break
			if not unit_clear:
				continue
			clear_any.append(entry)
			var in_sight := game.fog != null and not game.fog.revealed and game.fog.is_visible_at(p)
			if not in_sight:
				clear_hidden.append(entry)

	var pool: Array[Dictionary] = clear_hidden if not clear_hidden.is_empty() else (clear_any if not clear_any.is_empty() else fallback)
	if pool.is_empty():
		return Vector2i(-1, -1)
	pool.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["d"]) > float(b["d"]))
	# Only verify A* reachability on the top farthest candidates (instead of thousands of tiles!).
	var reachable: Array[Dictionary] = []
	for cand in pool:
		var cp: Vector2i = cand["cell"]
		var wp := Vector3((cp.x + 0.5) * ts, 0, (cp.y + 0.5) * ts)
		if not game.find_path(wp, home).is_empty():
			reachable.append(cand)
			if reachable.size() >= (5 if avoid_player else 1):
				break
	if reachable.is_empty():
		return Vector2i(-1, -1)
	return reachable[randi() % reachable.size()]["cell"]


func _eject_units_from_building(b: RTSBuilding) -> void:
	if b == null or not is_instance_valid(b):
		return
	var ts := game.map_data.tile_size
	var half_x := float(b.data.footprint.x) * ts * 0.5 + 0.9
	var half_z := float(b.data.footprint.y) * ts * 0.5 + 0.9
	var bp := b.global_position
	for u: RTSUnit in game.all_units():
		if not is_instance_valid(u) or u.dead or u.garrisoned != null:
			continue
		var dx := u.global_position.x - bp.x
		var dz := u.global_position.z - bp.z
		if absf(dx) < half_x and absf(dz) < half_z:
			var push_dir := Vector2(dx, dz)
			if push_dir.length() < 0.05:
				push_dir = Vector2(1.0, 0.0).rotated(randf() * TAU)
			else:
				push_dir = push_dir.normalized()
			var r := maxf(half_x, half_z) + 0.8
			var dest := Vector3(bp.x + push_dir.x * r, 0.0, bp.z + push_dir.y * r)
			# Search around the perimeter ring for a walkable free spot.
			for step_i in range(12):
				var ang := float(step_i) * (TAU / 12.0)
				var try_dir := push_dir.rotated(ang if step_i % 2 == 0 else -ang)
				var cand := Vector3(bp.x + try_dir.x * r, 0.0, bp.z + try_dir.y * r)
				if game.path_grid.is_free(game.path_grid.to_cell(cand)):
					dest = cand
					break
			dest.y = game.ground_height(dest) if game.terrain != null else bp.y
			u.global_position = dest
			if not u._is_moving:
				u._target_pos = dest


func _make_camp() -> void:
	var fresh := _pick_camp_cell(true)
	if fresh.x >= 0:
		camp_cell = fresh
	camp = game.spawn_enemy_building(str(cfg.get("camp_building", "BA")), camp_cell, int(cfg.get("camp_hp", 1500)))
	if camp != null:
		camp.data = camp.data.duplicate()
		camp.data.display_name = "Raider Camp"
		_eject_units_from_building(camp)
		if game.fog != null:
			game.fog.announce_spot(camp.global_position, 6.0, 4.0)
		announce.emit("Raiders have made camp to the %s!" % _compass(camp.global_position))


func _spawn_wave() -> void:
	var use_off_map := schedule_active and not off_map_spawns.is_empty()
	if not use_off_map and (camp == null or not is_instance_valid(camp) or camp.demolishing):
		return
	wave += 1
	var age := raider_age()
	var raw_n := mini(int(cfg.get("max_wave", 14)), int(cfg.get("base", 3)) + int(cfg.get("per_wave", 1)) * (wave - 1) + int(cfg.get("per_age", 2)) * (age - 1))
	var n := maxi(2, roundi(float(raw_n) * wave_size_mult))
	var mix: Dictionary = cfg.get("age_mix", {}).get(str(age), {"infantry": 1.0})
	var home := _home()
	var spawn_origin := Vector3.ZERO
	var front := Vector3.ZERO
	if use_off_map:
		var ts := game.map_data.tile_size if game.map_data != null else 2.0
		var sp_cell: Vector2i = off_map_spawns[(wave - 1) % off_map_spawns.size()]
		spawn_origin = Vector3((float(sp_cell.x) + 0.5) * ts, 0.0, (float(sp_cell.y) + 0.5) * ts)
		var out_dir := (home - spawn_origin)
		out_dir.y = 0.0
		out_dir = out_dir.normalized() if out_dir.length() > 0.1 else Vector3.BACK
		front = spawn_origin + out_dir * 1.5
		var out := out_dir
		var kinds := _wave_kinds(mix, n)
		for i in kinds.size():
			var side := out.cross(Vector3.UP)
			var p := front + side * ((i % 4) - 1.5) * 1.3 + out * (i / 4) * 1.3
			var u := game.spawn_troop(kinds[i], _tier_for(kinds[i], age), p, TeamColors.ENEMY)
			if u != null:
				u.display_name = "Raider " + str(GameData.unit(kinds[i], RTSGame.team_settlement(TeamColors.ENEMY)).get("name", kinds[i]))
				u.raid_goal = _nearest_tc(p)
				if u.raid_goal != null:
					u.attack_move(u.raid_goal.global_position)
		_plan_t = 0.0
		announce.emit("Wave %d (%d attackers, Age %s) advancing from the %s!" % [wave, n, ["I", "II", "III", "IV", "V"][age - 1], _compass(spawn_origin)])
		return
	var out := (home - camp.global_position)
	out.y = 0.0
	out = out.normalized()
	front = camp.global_position + out * (float(camp.data.footprint.x) * 1.4 + 1.0)
	var kinds := _wave_kinds(mix, n)
	for i in kinds.size():
		var side := out.cross(Vector3.UP)
		var p := front + side * ((i % 4) - 1.5) * 1.3 + out * (i / 4) * 1.3
		var u := game.spawn_troop(kinds[i], _tier_for(kinds[i], age), p, TeamColors.ENEMY)
		if u != null:
			u.display_name = "Raider " + str(GameData.unit(kinds[i], RTSGame.team_settlement(TeamColors.ENEMY)).get("name", kinds[i]))
			u.raid_goal = _nearest_tc(p)
			if u.raid_goal != null:
				u.attack_move(u.raid_goal.global_position)
	_plan_t = 0.0  # plan the new wave's route at once
	announce.emit("Raid! %d raiders (Age %s) are coming from the %s." % [n, ["I", "II", "III", "IV", "V"][age - 1], _compass(camp.global_position)])


## The raiders' Age: waves 1..k are Age I, the next k Age II, ... (k = waves_per_age).
func raider_age() -> int:
	return clampi(1 + (maxi(wave, 1) - 1) / maxi(1, int(cfg.get("waves_per_age", 3))), 1, 5)


## n unit kinds by weight: whole shares first, the remainder drawn at random by weight.
func _wave_kinds(mix: Dictionary, n: int) -> Array[String]:
	var kinds: Array[String] = []
	var total := 0.0
	for k in mix:
		total += float(mix[k])
	for k in mix:
		for i in floori(float(mix[k]) / total * n):
			kinds.append(str(k))
	while kinds.size() < n:
		var r := randf() * total
		for k in mix:
			r -= float(mix[k])
			if r <= 0.0:
				kinds.append(str(k))
				break
	kinds.shuffle()
	return kinds


## Troop tier for the raiders' Age (data tables), capped to the tiers the unit has.
func _tier_for(kind: String, age: int) -> int:
	var table: Dictionary = cfg.get("siege_tier_by_age" if kind == "siege" else "tier_by_age", {})
	var want := int(table.get(str(age), 1))
	var have: Array = GameData.unit(kind, RTSGame.team_settlement(TeamColors.ENEMY)).get("look", {}).get("tiers", {"1": {}}).keys()
	var best := 1
	for t in have:
		if int(t) <= want:
			best = maxi(best, int(t))
	return best


## Raid director (every 2 s): raiders go for the Town Center. A raider fighting a unit it can
## reach keeps at it; the rest follow the wave's plan, made from where the wave stands:
##   "rush"   the Town Center can be walked to: attack-move on it, then hit it.
##   "breach" it is walled in: the whole wave breaks one wall section or gate, chosen by
##            _pick_breach, then re-plans. Without a Town Center: hunt the nearest of yours.
var _plan: Dictionary = {}
var _plan_t := 0.0


func _hunt() -> void:
	_direct()


func _direct() -> void:
	var raiders: Array = []
	var centre := Vector3.ZERO
	for e in game.enemy_units:
		if is_instance_valid(e) and not e.dead and e.garrisoned == null and e.stance != "hold" and not e.has_meta("dev_rally"):
			raiders.append(e)
			centre += e.global_position
	if raiders.is_empty():
		return
	centre /= float(raiders.size())
	# Plan from a real raider's spot (the one nearest the wave's middle): the average position
	# can fall inside a wall or tower footprint, where no path starts.
	var origin: Vector3 = raiders[0].global_position
	for e in raiders:
		if e.global_position.distance_to(centre) < origin.distance_to(centre):
			origin = e.global_position
	_plan_t -= 2.0
	if _plan_t <= 0.0 or not _plan_valid():
		_plan = _make_plan(origin)
		_plan_t = 6.0
	for e: RTSUnit in raiders:
		if e.attack_target is RTSUnit and e._target_alive(e.attack_target) and not e._cut_off_from(e.attack_target):
			continue  # a fight it can reach
		match str(_plan.get("mode", "")):
			"rush":
				var tc: RTSBuilding = _plan["target"]
				e.raid_goal = tc
				if e.attack_target == tc:
					continue
				var near := float(tc.data.footprint.x) * game.map_data.tile_size * 0.5 + 4.0
				if e.global_position.distance_to(tc.global_position) < near:
					e.attack_target = tc
					e._auto_target = false
					e._breaching = false
				elif not e._is_moving or e.attack_target is RTSBuilding:
					e.attack_target = null
					e.attack_move(tc.global_position)
			"breach":
				var w: RTSBuilding = _plan["target"]
				e.raid_goal = _plan["goal"]
				if e.attack_target != w:
					e.attack_target = w
					e._auto_target = false
					e._breaching = true
					e._resume_attack = null
			_:
				e.raid_goal = null  # nothing of yours left standing: hunt units anywhere
				if e.attack_target == null and not e._is_moving:
					var best: Node3D = game.nearest_enemy(e, INF, true)
					if best != null:
						e.attack_move(best.global_position)


func _plan_valid() -> bool:
	var t: Variant = _plan.get("target")
	return t != null and is_instance_valid(t) and not (t as RTSBuilding).demolishing


func _nearest_tc(from: Vector3) -> RTSBuilding:
	var best: RTSBuilding = null
	for b in game.get_buildings():
		if b.data.id == "TC" and not b.demolishing and (best == null or b.global_position.distance_to(from) < best.global_position.distance_to(from)):
			best = b
	return best


func _make_plan(from: Vector3) -> Dictionary:
	# The Town Center; with none left, the nearest of your other buildings.
	var tc := _nearest_tc(from)
	if tc == null:
		for b in game.get_buildings():
			if not b.demolishing and not game.defenses.is_wall(b) and not game.defenses.is_gate(b) \
					and (tc == null or b.global_position.distance_to(from) < tc.global_position.distance_to(from)):
				tc = b
	if tc == null:
		return {}
	var path := game.find_path(from, tc.global_position, TeamColors.ENEMY)
	var reach := float(tc.data.footprint.x) * game.map_data.tile_size * 0.5 + 2.5
	if not path.is_empty() and Vector2(path[path.size() - 1].x - tc.global_position.x, path[path.size() - 1].z - tc.global_position.z).length() <= reach:
		return {"mode": "rush", "target": tc}
	var w := _pick_breach(from, tc)
	if w == null:
		return {"mode": "rush", "target": tc}
	return {"mode": "breach", "target": w, "goal": tc}


## A wall section in a straight run (walls on two opposite sides): breaking it opens a
## passage across the wall. Corners, junctions and ends do not (units cannot squeeze
## diagonally between the two sections either side).
func _straight_section(b: RTSBuilding) -> bool:
	var c := game.defenses._cell_of(b)
	var ex := game.defenses._joiner_at(c + Vector2i(1, 0), b.team) != null
	var wx := game.defenses._joiner_at(c - Vector2i(1, 0), b.team) != null
	var nz := game.defenses._joiner_at(c - Vector2i(0, 1), b.team) != null
	var sz := game.defenses._joiner_at(c + Vector2i(0, 1), b.team) != null
	return (ex and wx and not nz and not sz) or (nz and sz and not ex and not wx)


## The wall section or gate to break: the shortest detour from the wave to the Town Center,
## weakened sections and gates first, away from the towers covering it.
func _pick_breach(from: Vector3, tc: RTSBuilding) -> RTSBuilding:
	var towers: Array = []
	for b in game.get_buildings():
		if not b.constructing and GameData.building(b.data.id).has("tower"):
			towers.append(b)
	var bw: Dictionary = cfg.get("breach", {})
	var best: RTSBuilding = null
	var best_s := INF
	for require_straight in [true, false]:
		for b in game.get_buildings():
			if b.demolishing or not (game.defenses.is_wall(b) or game.defenses.is_gate(b)):
				continue
			if require_straight and not _straight_section(b):
				continue  # a broken corner or junction leaves no gap unless no straight wall exists
			var p := b.global_position
			var s := from.distance_to(p) + p.distance_to(tc.global_position)
			s += float(bw.get("damage_weight", 6.0)) * float(b.hp) / float(maxi(b.max_hp, 1))
			if game.defenses.is_gate(b):
				s -= float(bw.get("gate_bonus", 4.0))
			for t in towers:
				var tr := float(GameData.building(t.data.id)["tower"].get("range", 10.0)) + float(t.data.footprint.x)
				if t.global_position.distance_to(p) < tr:
					s += float(bw.get("tower_penalty", 20.0))
			if s < best_s:
				best_s = s
				best = b
		if best != null:
			break
	return best


func _compass(p: Vector3) -> String:
	var d := p - _home()
	var a := fposmod(rad_to_deg(atan2(d.x, -d.z)), 360.0)  # 0 = north (-z), clockwise
	return ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"][int(round(a / 45.0)) % 8]
