extends Node
class_name RTSEnemyCommander
## The Elephant — Long-Context Strategic Brain for Symmetric Human-Like AI.
## Drives either team (`TeamColors.ENEMY` or `TeamColors.PLAYER`), holding match-long memory
## (ResourceManager budget reserves, Casualty Heatmap from unit_killed, scouted foe
## composition, Age pacing, and .rtsmap personality doctrine) and delegating execution
## to 4 stateless Goldfish controllers (AIWorkerForeman, AIBasePlanner, AIQuartermaster, RTSEnemySquad).

const CONFIG_PATH := "res://data/enemy_ai.json"
const RTSAIMemory := preload("res://scripts/rts/ai/rts_ai_memory.gd")
const CORE_STYLES := ["balanced", "rush", "aggressive", "defensive", "turtle", "boom"]
const DEFAULT_BUILD_ORDER := ["LC", "MC", "FM", "MI", "BA", "WT", "SB", "AR", "MK", "SG", "TP", "AC", "TC"]

static var _rng_salt: int = 0

var game: RTSGame
var res_mgr: ResourceManager
var raids: RTSRaids
var team: int = TeamColors.ENEMY
var foe_team: int = TeamColors.PLAYER
var cfg: Dictionary = {}
var requested_style_id: String = "balanced"
var style_id: String = "balanced"
var difficulty_id: String = "normal"
var doctrine_id: String = "standard"
var doctrine_label: String = "Standard"
var style: Dictionary = {}
var diff: Dictionary = {}
var doctrine: Dictionary = {}
var generation_num: int = 0
var memory_explored: bool = false
var pivoted_from: String = ""
var _pivot_done: bool = false
var _memory_note: String = ""

# Per-match mutated strategic parameters (Tier A + Tier B)
var _rng := RandomNumberGenerator.new()
var _mem_offsets: Dictionary = {}
var _eff_base_mix: Dictionary = {}
var _eff_mix_delta: Dictionary = {}
var _eff_gather_bias: Dictionary = {"food": 0.0, "wood": 0.0, "stone": 0.0, "gold": 0.0}
var _eff_build_order: Array[String] = []
var _eff_plan_overrides: Dictionary = {}
var _eff_attack_cooldown: float = 75.0
var _eff_cooldown_mult: float = 1.0
var _eff_attack_min_offset: int = 0
var _eff_home_guard_ratio: float = 0.20
var _eff_home_guard_offset: float = 0.0
var _eff_split_flank_ratio: float = 0.25
var _eff_flank_offset: float = 0.0
var _eff_villager_offset: int = 0
var _eff_age_up_min_army: int = 5
var _peak_villagers: int = 0
var _last_age_up_time: float = -999.0
var _greedy_age_up_punished: bool = false
var _siege_hold_since: float = -1.0
var siege_muster_waiting: bool = false
var last_wave_archetype: String = ""

# Goldfish sub-controllers
var foreman: AIWorkerForeman
var planner: AIBasePlanner
var quartermaster: AIQuartermaster
var squads: Dictionary = {}  # mission -> RTSEnemySquad

# Strategic state exposed to Goldfish controllers
var target_gather_ratios: Dictionary = {"food": 0.45, "wood": 0.40, "stone": 0.08, "gold": 0.07}
var desired_army_weights: Dictionary = {"infantry": 0.35, "cavalry": 0.25, "ranged": 0.25, "siege": 0.10, "monk": 0.05}
var reserved_cost: Dictionary = {}
var priority_building: String = ""
var target_villagers: int = 12
var defeated: bool = false
var last_attack_at: float = -999.0

# Long-horizon Elephant memory
var _home_cell: Vector2i = Vector2i(-1, -1)
var _home_pos: Vector3 = Vector3.ZERO
var _casualty_heat: Dictionary = {}  # Vector2i(4m cell) -> float
var _observed_foe_units: Dictionary = {}
var _observed_fortified: float = 0.0
var _known_foe_buildings: Dictionary = {}  # instance_id -> RTSBuilding (seen at least once)
var _killer_memory: Dictionary = {}  # unit_type -> float

# Fair-play vision: the AI only knows what its own units and buildings can see (same
# sight radii as the player's fog), plus foe buildings it has seen before and the coarse
# map cells it has explored. No foe lookups bypass this.
const VISION_INTERVAL := 0.5
const EXPLORE_CELL := 8.0
const DEFAULT_BUILDING_SIGHT := 12.0
const SITE_SIGHT := 5.0
var _vision_t: float = 0.0
var _observers: Array[Vector4] = []  # (x, z, radius², unused)
var _vis_foe_units: Array[RTSUnit] = []
var _explored: Dictionary = {}  # Vector2i(EXPLORE_CELL) -> true
var _explore_goal: Vector2i = Vector2i(-1, -1)
var _last_foe_seen_pos: Vector3 = Vector3.INF
var _last_foe_mil_seen_at: float = -999.0
var _foe_strongholds_razed: int = 0
var _under_attack_cache: bool = false
var _home_attackers_cache: int = 0
var _wants_age_up: bool = false
var _blocked_buildings: Dictionary = {}  # bid -> retry_after_elapsed

# Timers
var _elephant_t: float = 0.0
var _foreman_t: float = 0.0
var _planner_t: float = 0.0
var _qm_t: float = 0.0
var _squad_t: float = 0.0


func my_units() -> Array[RTSUnit]:
	return game.units_for(team) if game != null else ([] as Array[RTSUnit])


## Foe units currently in sight of this team (refreshed every VISION_INTERVAL).
func foe_units() -> Array[RTSUnit]:
	return _vis_foe_units


func my_buildings() -> Array[RTSBuilding]:
	return game.get_buildings_for(team) if game != null else ([] as Array[RTSBuilding])


## Foe buildings this team has seen at least once and that still stand.
func foe_buildings() -> Array[RTSBuilding]:
	var out: Array[RTSBuilding] = []
	for id in _known_foe_buildings.keys():
		var b: Variant = _known_foe_buildings[id]
		if is_instance_valid(b) and not (b as RTSBuilding).demolishing:
			out.append(b as RTSBuilding)
		else:
			_known_foe_buildings.erase(id)
	return out


func rng() -> RandomNumberGenerator:
	return _rng


## True when any of this team's units or buildings can see `pos` right now.
func can_see(pos: Vector3, pad: float = 0.0) -> bool:
	for o in _observers:
		var dx := pos.x - o.x
		var dz := pos.z - o.y
		var r := sqrt(o.z) + pad
		if dx * dx + dz * dz <= r * r:
			return true
	return false


func _refresh_vision() -> void:
	_observers.clear()
	for mu in my_units():
		if is_instance_valid(mu) and not mu.dead and mu.garrisoned == null:
			var r := mu.sight()
			_observers.append(Vector4(mu.global_position.x, mu.global_position.z, r * r, 0.0))
	for mb in my_buildings():
		if is_instance_valid(mb) and not mb.demolishing and mb.data != null:
			var r := SITE_SIGHT if mb.constructing else float(GameData.building(mb.data.id).get("sight", DEFAULT_BUILDING_SIGHT))
			_observers.append(Vector4(mb.global_position.x, mb.global_position.z, r * r, 0.0))

	# Mark explored coarse cells
	for o in _observers:
		var r := sqrt(o.z)
		var c0 := Vector2i(floori((o.x - r) / EXPLORE_CELL), floori((o.y - r) / EXPLORE_CELL))
		var c1 := Vector2i(floori((o.x + r) / EXPLORE_CELL), floori((o.y + r) / EXPLORE_CELL))
		for cy in range(c0.y, c1.y + 1):
			for cx in range(c0.x, c1.x + 1):
				var cc := Vector2((float(cx) + 0.5) * EXPLORE_CELL - o.x, (float(cy) + 0.5) * EXPLORE_CELL - o.y)
				if cc.length_squared() <= o.z:
					_explored[Vector2i(cx, cy)] = true

	_vis_foe_units.clear()
	if game == null:
		return
	for fu in game.units_for(foe_team):
		if not is_instance_valid(fu) or fu.dead or fu.garrisoned != null:
			continue
		if can_see(fu.global_position):
			_vis_foe_units.append(fu)
			_last_foe_seen_pos = fu.global_position
			if fu.is_military():
				_last_foe_mil_seen_at = game.match_elapsed
	for fb in game.get_buildings_for(foe_team):
		if not is_instance_valid(fb) or fb.demolishing or fb.data == null:
			continue
		var id := fb.get_instance_id()
		if _known_foe_buildings.has(id):
			continue
		var half := float(maxi(fb.data.footprint.x, fb.data.footprint.y)) * 0.5 * game.map_data.tile_size
		if can_see(fb.global_position, half):
			_known_foe_buildings[id] = fb
			_last_foe_seen_pos = fb.global_position

	# Cached home-threat checks (visible foes only)
	_under_attack_cache = false
	var seen := {}
	for mb in my_buildings():
		if not is_instance_valid(mb) or mb.demolishing:
			continue
		for fu in _vis_foe_units:
			if is_instance_valid(fu) and not fu.dead and fu.is_military():
				var d := fu.global_position.distance_to(mb.global_position)
				if d <= 20.0:
					seen[fu] = true
					if d <= 18.0:
						_under_attack_cache = true
	_home_attackers_cache = seen.size()


func my_age_cap() -> int:
	if game == null:
		return 5
	if team == TeamColors.PLAYER:
		return mini(5, game.player_age_cap)
	return mini(5, game.map_data.enemy_age_cap if game.map_data != null else 5)


func setup(g: RTSGame, rm: ResourceManager, r: RTSRaids, p_team: int = TeamColors.ENEMY, style_override: String = "", diff_override: String = "") -> void:
	game = g
	res_mgr = rm
	raids = r
	team = p_team
	foe_team = TeamColors.PLAYER if team != TeamColors.PLAYER else TeamColors.ENEMY

	var f := FileAccess.open(CONFIG_PATH, FileAccess.READ)
	cfg = JSON.parse_string(f.get_as_text()) if f != null else {}

	var want_style := style_override
	if want_style.is_empty():
		if team == TeamColors.PLAYER:
			want_style = RTSGame.player_ai_style
		else:
			want_style = RTSGame.enemy_style_override if not RTSGame.enemy_style_override.is_empty() else game.map_data.enemy_style

	var want_diff := diff_override
	if want_diff.is_empty():
		if team == TeamColors.PLAYER:
			want_diff = RTSGame.player_ai_difficulty
		else:
			want_diff = RTSGame.enemy_difficulty_override if not RTSGame.enemy_difficulty_override.is_empty() else game.map_data.enemy_difficulty

	_rng_salt += 1
	if RTSGame.ai_seed >= 0:
		# Reproducible matches for AI tuning: same seed + team -> same decisions.
		_rng.seed = hash([RTSGame.ai_seed, team])
	else:
		_rng.seed = int(Time.get_ticks_usec()) ^ (team * 2654435761) ^ (_rng_salt * 104729) ^ int(get_instance_id())

	set_personality(want_style, want_diff)

	foreman = AIWorkerForeman.new()
	planner = AIBasePlanner.new()
	quartermaster = AIQuartermaster.new()

	var sq_cfg: Dictionary = cfg.get("squad_goldfish", {})
	for m in ["defend_base", "eco_harass", "siege_push", "flank_attack"]:
		squads[m] = RTSEnemySquad.new(m, m, sq_cfg)

	if not game.unit_killed.is_connected(_on_unit_killed):
		game.unit_killed.connect(_on_unit_killed)
	if not game.building_destroyed.is_connected(_on_building_destroyed):
		game.building_destroyed.connect(_on_building_destroyed)
	if res_mgr != null and not res_mgr.age_changed.is_connected(_on_my_age_changed):
		res_mgr.age_changed.connect(_on_my_age_changed)

	_spawn_starting_base()
	_refresh_vision()
	_refresh_strategy()
	foreman.tick(game, res_mgr, self, 1.0)
	if not RTSGame.is_campaign():
		_elephant_t = _rng.randf_range(0.0, 1.8)
		_qm_t = _rng.randf_range(0.0, 0.9)


func set_personality(p_style: String, p_diff: String = "") -> void:
	var cmd_cfg: Dictionary = cfg.get("commander", {})
	var personalities: Dictionary = cfg.get("personalities", {})
	var difficulties: Dictionary = cmd_cfg.get("difficulty", {})
	var doctrines_cfg: Dictionary = cfg.get("doctrines", {})

	if _rng.seed == 0:
		_rng_salt += 1
		_rng.seed = int(Time.get_ticks_usec()) ^ (team * 2654435761) ^ (_rng_salt * 104729) ^ int(get_instance_id())

	if not p_diff.is_empty():
		difficulty_id = p_diff if difficulties.has(p_diff) else "normal"
	elif not difficulties.has(difficulty_id):
		difficulty_id = "normal"
	diff = difficulties.get(difficulty_id, {})

	var req := p_style.strip_edges().to_lower()
	if not personalities.has(req) and req != "random" and req != "adaptive":
		req = "balanced"
	requested_style_id = req
	pivoted_from = ""
	_pivot_done = false
	generation_num = 0
	memory_explored = false
	_mem_offsets = {}
	_memory_note = ""

	var jitter_scale := 0.12
	if req == "adaptive":
		var is_selfplay := RTSGame.player_ai_enabled and (game == null or game.local_team_id() == TeamColors.PLAYER)
		var mem_slot := RTSAIMemory.slot_key_for_team(team, is_selfplay)
		_memory_note = str(RTSAIMemory.get_slot_summary(mem_slot).get("last_note", ""))
		var plan := RTSAIMemory.pick_adaptive_plan(mem_slot, CORE_STYLES, doctrines_cfg, _rng)
		var picked_s := str(plan.get("style_id", "balanced"))
		style_id = picked_s if personalities.has(picked_s) else "balanced"
		doctrine_id = str(plan.get("doctrine_id", "standard"))
		generation_num = int(plan.get("generation", 1))
		memory_explored = bool(plan.get("explored", false))
		_mem_offsets = (plan.get("offsets", {}) as Dictionary).duplicate(true)
		jitter_scale = 0.06
	elif req == "random":
		style_id = CORE_STYLES[_rng.randi_range(0, CORE_STYLES.size() - 1)]
		doctrine_id = _roll_compatible_doctrine(style_id, doctrines_cfg)
		jitter_scale = 0.18
	else:
		style_id = req
		if RTSGame.is_campaign():
			doctrine_id = "standard"
			jitter_scale = 0.0
		else:
			doctrine_id = _roll_compatible_doctrine(style_id, doctrines_cfg)
			jitter_scale = 0.12

	style = personalities.get(style_id, {})
	_apply_doctrine_and_jitter(jitter_scale)


func _roll_compatible_doctrine(p_style: String, doctrines_cfg: Dictionary) -> String:
	var pool: Array[String] = []
	for did in doctrines_cfg.keys():
		var dd: Variant = doctrines_cfg[did]
		if not (dd is Dictionary):
			continue
		var compat: Array = (dd as Dictionary).get("compatible_styles", [])
		if compat.is_empty() or compat.has(p_style):
			pool.append(str(did))
	if pool.is_empty():
		for did in doctrines_cfg.keys():
			pool.append(str(did))
	if pool.is_empty():
		return "standard"
	return pool[_rng.randi_range(0, pool.size() - 1)]


func _apply_doctrine_and_jitter(jitter_scale: float) -> void:
	var doctrines_cfg: Dictionary = cfg.get("doctrines", {})
	doctrine = doctrines_cfg.get(doctrine_id, {}) if doctrines_cfg.has(doctrine_id) else {}
	doctrine_label = str(doctrine.get("label", "Standard"))

	_eff_build_order.clear()
	var doc_order: Array = doctrine.get("build_order", DEFAULT_BUILD_ORDER)
	for x in doc_order:
		var sx := str(x)
		if not sx.is_empty() and not _eff_build_order.has(sx):
			_eff_build_order.append(sx)
	for x in DEFAULT_BUILD_ORDER:
		if not _eff_build_order.has(x):
			_eff_build_order.append(x)

	var po_raw: Variant = doctrine.get("plan_overrides", {})
	_eff_plan_overrides = (po_raw as Dictionary).duplicate(true) if po_raw is Dictionary else {}

	var raw_base: Dictionary = style.get("base_mix", {"infantry": 0.35, "cavalry": 0.25, "ranged": 0.25, "siege": 0.10, "monk": 0.05})
	var doc_mix: Dictionary = doctrine.get("mix_bias", {})
	var mem_mix: Dictionary = _mem_offsets.get("mix_bias", {})
	_eff_base_mix.clear()
	_eff_mix_delta.clear()
	var mix_sum := 0.0
	for k: String in ["infantry", "cavalry", "ranged", "siege", "monk"]:
		var bv := float(raw_base.get(k, 0.0))
		var v := maxf(0.0, bv + float(doc_mix.get(k, 0.0)) + float(mem_mix.get(k, 0.0)))
		if v > 0.0 and jitter_scale > 0.0:
			v *= 1.0 + _rng.randf_range(-jitter_scale, jitter_scale)
		v = maxf(0.0, v)
		_eff_base_mix[k] = v
		mix_sum += v
	if mix_sum <= 0.001:
		for k: String in ["infantry", "cavalry", "ranged", "siege", "monk"]:
			_eff_base_mix[k] = float(raw_base.get(k, 0.0))
			_eff_mix_delta[k] = 0.0
	else:
		for k: String in ["infantry", "cavalry", "ranged", "siege", "monk"]:
			_eff_base_mix[k] = float(_eff_base_mix[k]) / mix_sum
			_eff_mix_delta[k] = snappedf(float(_eff_base_mix[k]) - float(raw_base.get(k, 0.0)), 0.0001)

	var doc_gb: Dictionary = doctrine.get("gather_bias", {})
	var mem_gb: Dictionary = _mem_offsets.get("gather_bias", {})
	var gb_jit := 0.025 * (jitter_scale / 0.15) if jitter_scale > 0.0 else 0.0
	for rt: String in ["food", "wood", "stone", "gold"]:
		var gv := float(doc_gb.get(rt, 0.0)) + float(mem_gb.get(rt, 0.0))
		if gb_jit > 0.0:
			gv += _rng.randf_range(-gb_jit, gb_jit)
		_eff_gather_bias[rt] = clampf(gv, -0.12, 0.12)

	var raw_guard := float(style.get("home_guard_ratio", 0.20))
	var doc_guard := float(doctrine.get("guard_offset", 0.0))
	var mem_guard := float(_mem_offsets.get("home_guard_offset", 0.0))
	var jit_guard := _rng.randf_range(-0.04, 0.04) * (jitter_scale / 0.15) if jitter_scale > 0.0 else 0.0
	_eff_home_guard_offset = clampf(doc_guard + mem_guard + jit_guard, -0.10, 0.20)
	_eff_home_guard_ratio = clampf(raw_guard + _eff_home_guard_offset, 0.08, 0.48)

	var raw_flank := float(style.get("split_flank_ratio", 0.25))
	var doc_flank := float(doctrine.get("flank_offset", 0.0))
	var mem_flank := float(_mem_offsets.get("flank_offset", 0.0))
	var jit_flank := _rng.randf_range(-0.06, 0.06) * (jitter_scale / 0.15) if jitter_scale > 0.0 else 0.0
	_eff_flank_offset = clampf(doc_flank + mem_flank + jit_flank, -0.18, 0.22)
	if style_id == "turtle" and mem_flank <= 0.04:
		_eff_split_flank_ratio = 0.0
	else:
		_eff_split_flank_ratio = clampf(raw_flank + _eff_flank_offset, 0.0, 0.55)

	var raw_cd := float(style.get("attack_cooldown", 75.0))
	var mem_cd_mult := float(_mem_offsets.get("cooldown_mult", 1.0))
	var jit_cd_mult := (1.0 + _rng.randf_range(-jitter_scale * 0.9, jitter_scale * 0.9)) if jitter_scale > 0.0 else 1.0
	_eff_cooldown_mult = clampf(mem_cd_mult * jit_cd_mult, 0.70, 1.35)
	_eff_attack_cooldown = clampf(raw_cd * _eff_cooldown_mult, 30.0, 150.0)

	var mem_min_off := int(_mem_offsets.get("attack_min_offset", 0))
	var jit_min_off := _rng.randi_range(-1, 1) if jitter_scale >= 0.10 else 0
	_eff_attack_min_offset = clampi(mem_min_off + jit_min_off, -2, 3)

	var doc_vil_off := int(doctrine.get("villager_offset", 0))
	var mem_vil_off := int(_mem_offsets.get("villager_offset", 0))
	var jit_vil_off := _rng.randi_range(-2, 2) if jitter_scale >= 0.10 else 0
	_eff_villager_offset = clampi(doc_vil_off + mem_vil_off + jit_vil_off, -4, 6)

	_eff_age_up_min_army = clampi(int(_mem_offsets.get("age_up_min_army", 5)) + int(doctrine.get("age_up_min_army_offset", 0)), 3, 10)


func _on_my_age_changed(_new_age: int) -> void:
	if game != null:
		_last_age_up_time = game.match_elapsed


func _process(delta: float) -> void:
	if game == null or defeated or res_mgr == null:
		return
	var tick_mult := float(diff.get("tick_mult", 1.0))

	# Decay spatial casualty heatmap exponentially
	var half_life := float(cfg.get("commander", {}).get("heatmap_half_life", 180.0))
	if half_life > 0.0 and not _casualty_heat.is_empty():
		var decay := pow(0.5, delta / half_life)
		for k in _casualty_heat.keys():
			var v := float(_casualty_heat[k]) * decay
			if v < 0.05:
				_casualty_heat.erase(k)
			else:
				_casualty_heat[k] = v

	_vision_t += delta
	if _vision_t >= VISION_INTERVAL:
		_vision_t = 0.0
		_refresh_vision()

	_squad_t += delta
	var sq_iv := float(cfg.get("squad_goldfish", {}).get("tick_interval", 0.5))
	if _squad_t >= sq_iv:
		var dt_sq := _squad_t
		_squad_t = 0.0
		for sq in squads.values():
			(sq as RTSEnemySquad).update(game, self, dt_sq)

	_foreman_t += delta
	if _foreman_t >= 1.0 * tick_mult:
		var dt_f := _foreman_t
		_foreman_t = 0.0
		foreman.tick(game, res_mgr, self, dt_f)

	_planner_t += delta
	if _planner_t >= 1.5 * tick_mult:
		_planner_t = 0.0
		planner.try_place_next(game, res_mgr, self)

	_qm_t += delta
	if _qm_t >= 1.0 * tick_mult:
		_qm_t = 0.0
		quartermaster.tick(game, res_mgr, self)

	_elephant_t += delta
	var el_iv := float(cfg.get("commander", {}).get("decision_interval", 3.5)) * tick_mult
	if _elephant_t >= el_iv:
		_elephant_t = 0.0
		_refresh_strategy()


func _spawn_starting_base() -> void:
	var md := game.map_data
	var ts := md.tile_size
	var existing_b := my_buildings()
	if not existing_b.is_empty():
		# Adopt existing base (Player base on skirmish maps, or campaign pre-placed fortress).
		var anchor: RTSBuilding = existing_b[0]
		for eb in existing_b:
			if eb.data != null and eb.data.id == "TC":
				anchor = eb
				break
		_home_pos = anchor.global_position
		_home_cell = Vector2i(roundi(_home_pos.x / ts), roundi(_home_pos.z / ts))
		if raids != null and team != TeamColors.PLAYER:
			raids.camp = anchor
			raids.camp_cell = _home_cell
		var cap := 0
		for eb in existing_b:
			if eb.data != null:
				cap += res_mgr.pop_of(eb.data)
		if md.start_pop_cap > 0:
			cap = maxi(cap, md.start_pop_cap)
		res_mgr.pop_cap = maxi(res_mgr.pop_cap, maxi(cap, 5))  # same floor as the player's start
		var has_vil := false
		var has_scout := false
		for mu in my_units():
			if is_instance_valid(mu) and not mu.dead:
				if mu.unit_type == "villager":
					has_vil = true
				elif mu.unit_type == "scout":
					has_scout = true
					if not mu.auto_scout and mu.is_idle():
						mu.set_auto_scout(true)
		if not has_vil:
			var ring: Array[Vector3] = [Vector3(-4.0, 0, 2.5), Vector3(0.0, 0, 4.2), Vector3(4.0, 0, 2.5)]
			for off: Vector3 in ring:
				var v := game.spawn_troop("villager", 1, _home_pos + off, team)
				if v != null:
					v.display_name = "Villager"
		if not has_scout and not RTSGame.is_campaign() and game.match_elapsed < 2.0:
			var sc := game.spawn_troop("scout", 1, _home_pos + Vector3(0.0, 0.0, -4.5), team)
			if sc != null:
				sc.display_name = "Scout"
				sc.set_auto_scout(true)
		game._update_pop_count_for(team)
		if raids != null and team != TeamColors.PLAYER:
			var label := str(style.get("label", style_id.capitalize()))
			raids.announce.emit("Enemy %s fortress sighted to the %s!" % [label, _compass(_home_pos)])
		return

	var cell := Vector2i(-1, -1)
	if team == TeamColors.ENEMY:
		var tc_s2 := game.spawn_side2_starting_base(true)
		if tc_s2 == null:
			return
		_home_pos = tc_s2.global_position
		_home_cell = Vector2i(roundi(_home_pos.x / ts), roundi(_home_pos.z / ts))
		if raids != null:
			raids.camp = tc_s2
			raids.camp_cell = _home_cell
			var label := str(style.get("label", style_id.capitalize()))
			raids.announce.emit("Enemy %s stronghold sighted to the %s!" % [label, _compass(_home_pos)])
		return

	cell = game.pick_side2_start_tc_cell(team)
	if cell.x < 0:
		push_warning("RTSEnemyCommander: no valid TC start cell found for team %d" % team)
		return
	_home_cell = cell
	game.clear_trees_around(cell, Vector2i(3, 3), 1)

	res_mgr.pop_cap = 0
	var tc := game.spawn_building_for("TC", cell, 0, false, 0, team)
	if tc == null:
		return
	if md.start_age > 1:
		var target_lv := GameData.first_level(md.start_age)
		if tc.level < target_lv:
			tc.apply_level(target_lv)
	if md.start_pop_cap > 0:
		res_mgr.pop_cap = maxi(res_mgr.pop_cap, md.start_pop_cap)
	res_mgr.pop_cap = maxi(res_mgr.pop_cap, 10)
	_home_pos = tc.global_position

	# Match starting villagers (3) + 1 fair Scout
	var ring: Array[Vector3] = [Vector3(-4.0, 0, 2.5), Vector3(0.0, 0, 4.2), Vector3(4.0, 0, 2.5)]
	for off: Vector3 in ring:
		var p: Vector3 = _home_pos + off
		var v := game.spawn_troop("villager", 1, p, team)
		if v != null:
			v.display_name = "Villager"
	var sc := game.spawn_troop("scout", 1, _home_pos + Vector3(0.0, 0.0, -4.5), team)
	if sc != null:
		sc.display_name = "Scout"
		sc.set_auto_scout(true)
	game._update_pop_count_for(team)


func _clear_trees_around(cell: Vector2i, fp: Vector2i, pad: int) -> void:
	game.clear_trees_around(cell, fp, pad)


func _pick_start_tc_cell() -> Vector2i:
	return game.pick_side2_start_tc_cell(team)


func _refresh_strategy() -> void:
	_refresh_observed_intel()

	var age := clampi(res_mgr.current_age, 1, 5)
	_maybe_tactical_pivot(age)

	if _last_age_up_time > 0.0 and game != null and game.match_elapsed - _last_age_up_time <= 180.0 and under_attack():
		var mil_now := 0
		for u in my_units():
			if is_instance_valid(u) and not u.dead and u.is_military():
				mil_now += 1
		if mil_now < maxi(4, _eff_age_up_min_army) and _count_home_attackers() >= mil_now + 2:
			_greedy_age_up_punished = true

	var age_k := str(age)
	var vils_table: Array = style.get("target_villagers_by_age", [10, 16, 22, 26, 28])
	var base_vils := int(vils_table[mini(age - 1, vils_table.size() - 1)])
	target_villagers = maxi(4, roundi(float(base_vils) * float(diff.get("villager_cap_mult", 1.0))) + _eff_villager_offset)

	var gr_table: Dictionary = style.get("gather_ratios_by_age", {})
	target_gather_ratios = gr_table.get(age_k, {"food": 0.40, "wood": 0.35, "stone": 0.10, "gold": 0.15}).duplicate()
	var g_sum := 0.0
	for rt: String in ["food", "wood", "stone", "gold"]:
		var gv := maxf(0.04, float(target_gather_ratios.get(rt, 0.1)) + float(_eff_gather_bias.get(rt, 0.0)))
		target_gather_ratios[rt] = gv
		g_sum += gv
	if g_sum > 0.001:
		for rt: String in ["food", "wood", "stone", "gold"]:
			target_gather_ratios[rt] = float(target_gather_ratios[rt]) / g_sum

	desired_army_weights = _compute_counter_weights()
	_plan_buildings_and_age_up(age)
	_tilt_gather_ratios_for_reserves()
	_assign_squads(age)


func _maybe_tactical_pivot(age: int) -> void:
	if _pivot_done or RTSGame.is_campaign() or game == null or game.match_elapsed < 720.0:
		return
	var vils := 0
	var mil := 0
	for u in my_units():
		if is_instance_valid(u) and not u.dead:
			if u.unit_type == "villager":
				vils += 1
			elif u.is_military():
				mil += 1
	var obs_foe_mil := 0
	for uk: String in ["infantry", "cavalry", "ranged", "siege", "monk"]:
		obs_foe_mil += int(_observed_foe_units.get(uk, 0))

	var target_style := ""
	if style_id == "rush" and game.match_elapsed >= 840.0 and age <= 2 and vils < 13 and not under_attack():
		target_style = "balanced"
	elif style_id in ["boom", "defensive", "turtle"] and game.match_elapsed >= 960.0 and mil >= 15 and mil >= maxi(8, obs_foe_mil * 2) and not under_attack():
		target_style = "aggressive"
	elif style_id in ["boom", "aggressive"] and game.match_elapsed >= 780.0 and vils <= 7 and mil <= 4 and under_attack():
		target_style = "defensive"

	if target_style.is_empty() or target_style == style_id:
		return
	var personalities: Dictionary = cfg.get("personalities", {})
	if not personalities.has(target_style):
		return
	pivoted_from = style_id
	style_id = target_style
	style = personalities.get(style_id, style)
	_pivot_done = true
	_apply_doctrine_and_jitter(0.05)
	if game.ai_logger != null and game.ai_logger.has_method("log_event"):
		game.ai_logger.log_event("tactical_pivot", team, {
			"from": pivoted_from,
			"to": style_id,
			"vils": vils,
			"mil": mil,
		})


func _refresh_observed_intel() -> void:
	_observed_foe_units.clear()
	_observed_fortified = 0.0
	for fu in foe_units():
		if is_instance_valid(fu) and not fu.dead:
			_observed_foe_units[fu.unit_type] = int(_observed_foe_units.get(fu.unit_type, 0)) + 1
	for fb in foe_buildings():
		if GameData.building(fb.data.id).has("tower") or game.defenses.is_wall(fb) or game.defenses.is_gate(fb):
			_observed_fortified += 1.0


func _compute_counter_weights() -> Dictionary:
	var base: Dictionary = _eff_base_mix if not _eff_base_mix.is_empty() else style.get("base_mix", {"infantry": 0.35, "cavalry": 0.25, "ranged": 0.25, "siege": 0.10, "monk": 0.05})
	var blend := float(diff.get("counter_blend", 0.5))
	var cmat: Dictionary = cfg.get("commander", {}).get("counter_matrix", {})
	var counter := {"infantry": 0.2, "cavalry": 0.2, "ranged": 0.2, "siege": 0.05, "monk": 0.02}

	var total_seen := 0
	for k in ["infantry", "cavalry", "ranged"]:
		var amt := float(_observed_foe_units.get(k, 0)) + float(_killer_memory.get(k, 0.0))
		total_seen += roundi(amt)
		var mods: Dictionary = cmat.get(k, {})
		for target_k in mods.keys():
			counter[target_k] = float(counter.get(target_k, 0.0)) + amt * float(mods[target_k])

	if _observed_fortified >= 2.0:
		var fmods: Dictionary = cmat.get("fortified", {})
		for tk in fmods.keys():
			counter[tk] = float(counter.get(tk, 0.0)) + minf(_observed_fortified, 6.0) * 0.6 * float(fmods[tk])

	# Normalize counter map, then blend with style base_mix
	var csum := 0.0
	for k in counter.keys():
		csum += float(counter[k])
	var out := {}
	var eff_blend := blend if (total_seen > 0 or _observed_fortified >= 2.0) else 0.0
	for k in base.keys():
		var bv := float(base.get(k, 0.0))
		var cv := float(counter.get(k, 0.0)) / maxf(csum, 0.001)
		out[k] = bv * (1.0 - eff_blend) + cv * eff_blend

	# Ensure Age III+ compositions always allocate meaningful Siege weight
	var cur_age := clampi(res_mgr.current_age, 1, 5) if res_mgr != null else 1
	if cur_age >= 3:
		var siege_floor := 0.14 if cur_age == 3 else (0.20 if cur_age == 4 else 0.24)
		if float(out.get("siege", 0.0)) < siege_floor:
			var other_sum := 0.0
			for ok in out.keys():
				if ok != "siege":
					other_sum += float(out[ok])
			if other_sum > 0.001:
				var scale_other := (1.0 - siege_floor) / other_sum
				for ok in out.keys():
					if ok != "siege":
						out[ok] = float(out[ok]) * scale_other
			out["siege"] = siege_floor
	return out


func _has_age_infrastructure(age: int, b_counts: Dictionary, plan: Dictionary) -> bool:
	if int(b_counts.get("LC", 0)) < 1:
		return false
	if int(b_counts.get("FM", 0)) < 2 and float(_blocked_buildings.get("FM", 0.0)) <= game.match_elapsed:
		return false
	if int(b_counts.get("BA", 0)) + int(b_counts.get("SB", 0)) + int(b_counts.get("AR", 0)) < 1:
		return false
	if age >= 2 and int(b_counts.get("BA", 0)) + int(b_counts.get("SB", 0)) + int(b_counts.get("AR", 0)) < 2:
		return false
	if age >= 3 and int(plan.get("SG", 0)) >= 1 and float(_blocked_buildings.get("SG", 0.0)) <= game.match_elapsed:
		if int(b_counts.get("SG", 0)) < 1:
			return false
	return true


func _plan_buildings_and_age_up(age: int) -> void:
	reserved_cost = {}
	priority_building = ""
	_wants_age_up = false

	# Count existing (finished + constructing) own buildings
	var b_counts: Dictionary = {}
	var constructing_counts: Dictionary = {}
	var tc: RTSBuilding = null
	for b in my_buildings():
		if not is_instance_valid(b) or b.demolishing or b.data == null:
			continue
		b_counts[b.data.id] = int(b_counts.get(b.data.id, 0)) + 1
		if b.constructing:
			constructing_counts[b.data.id] = int(constructing_counts.get(b.data.id, 0)) + 1
		if b.data.id == "TC" and (tc == null or not b.constructing):
			tc = b

	var plan: Dictionary = style.get("buildings_by_age", {}).get(str(age), {}).duplicate()
	var doc_ov: Variant = _eff_plan_overrides.get(str(age), {})
	if doc_ov is Dictionary:
		for ov_k in (doc_ov as Dictionary).keys():
			var ks := str(ov_k)
			plan[ks] = maxi(int(plan.get(ks, 0)), int((doc_ov as Dictionary)[ov_k]))
	var vil_alive := 0
	var mil_alive := 0
	for u in my_units():
		if is_instance_valid(u) and not u.dead:
			if u.unit_type == "villager":
				vil_alive += 1
			elif u.is_military():
				mil_alive += 1
	_peak_villagers = maxi(_peak_villagers, vil_alive)

	# 1. Age-up readiness check first so Housing pressure never resets _wants_age_up
	# Safety guard prevents greedy Age III/IV clicks with nearly empty armies when not safe.
	var cap_age := my_age_cap()
	var min_times: Array = diff.get("age_up_min_time", [0, 150, 380, 660, 960])
	var age_cost: Dictionary = {}
	var enough_vils := vil_alive >= maxi(7, roundi(float(target_villagers) * 0.65))
	var safe_mil := maxi(2, _eff_age_up_min_army - 3) if age == 1 else _eff_age_up_min_army
	var obs_foe_total := 0
	for uk: String in ["infantry", "cavalry", "ranged", "siege", "monk"]:
		obs_foe_total += int(_observed_foe_units.get(uk, 0))
	var safe_surplus_override := (age >= 2 and obs_foe_total == 0 and game.match_elapsed > 1500.0 and res_mgr.food >= 1200 and res_mgr.stone >= 900)
	# Harassment alone must not freeze the Age: only hold while attackers outnumber the army.
	var overrun := _home_attackers_cache > maxi(2, mil_alive)
	var army_safe_for_age := (not overrun) and (mil_alive >= safe_mil or safe_surplus_override)
	_age_block = ""
	if not enough_vils:
		_age_block = "villagers %d < %d" % [vil_alive, maxi(7, roundi(float(target_villagers) * 0.65))]
	elif not army_safe_for_age:
		_age_block = "army %d < %d or overrun by %d" % [mil_alive, safe_mil, _home_attackers_cache]
	elif age >= cap_age:
		_age_block = "age cap %d" % cap_age
	elif tc == null or tc.constructing:
		_age_block = "no TC"
	elif not _has_age_infrastructure(age, b_counts, plan):
		_age_block = "infrastructure %s" % str(b_counts)
	elif game.match_elapsed < float(min_times[age]):
		_age_block = "min time %d" % int(min_times[age])
	if _age_block.is_empty():
		var target_lv := GameData.first_level(age + 1)
		var ub := game.upgrade_block(tc)
		if tc.level >= target_lv:
			_age_block = "TC level %d" % tc.level
		elif not ub.is_empty():
			_age_block = "upgrade_block: " + ub
		else:
			var cand_age_cost := GameData.upgrade_cost("TC", tc.level + 1)
			if res_mgr.jade >= int(cand_age_cost.get("jade", 0)):
				_wants_age_up = true
				age_cost = cand_age_cost
			else:
				_age_block = "jade"

	# 2. Immediate Housing priority before pop-blocking (preserving Age-up intent & reserves)
	var pop_used := my_units().size() + game.queued_pop(team)
	if pop_used >= res_mgr.pop_cap - 2 and int(b_counts.get("HS", 0)) < 14:
		priority_building = "HS"

	# 3. Check style + doctrine building targets (2-pass: essential core first so mass farms/towers never delay first barracks/workshop)
	if priority_building.is_empty():
		var order: Array = _eff_build_order if not _eff_build_order.is_empty() else DEFAULT_BUILD_ORDER
		for raw_bid in order:
			var bid := str(raw_bid)
			if float(_blocked_buildings.get(bid, 0.0)) > game.match_elapsed:
				continue
			if not (bid in ["LC", "MC", "FM", "MI", "WT", "BA", "SB", "AR", "SG", "TP"]):
				continue
			var core_cap := 3 if bid == "FM" else 1
			var want_core := mini(int(plan.get(bid, 0)), core_cap)
			if int(b_counts.get(bid, 0)) < want_core:
				priority_building = bid
				break

	# 3b. Early Age II+ perimeter bastion (Wall + Gate arc) for walling styles/doctrines once core exists
	if priority_building.is_empty() and _wants_front_wall(age) and not under_attack() and int(b_counts.get("WL", 0)) < 10 and res_mgr.stone >= 220 and res_mgr.wood >= 120 and float(_blocked_buildings.get("WL", 0.0)) <= game.match_elapsed:
		priority_building = "WL"

	if priority_building.is_empty():
		var order: Array = _eff_build_order if not _eff_build_order.is_empty() else DEFAULT_BUILD_ORDER
		for raw_bid in order:
			var bid := str(raw_bid)
			if float(_blocked_buildings.get(bid, 0.0)) > game.match_elapsed:
				continue
			var want_n := int(plan.get(bid, 0))
			if int(b_counts.get(bid, 0)) < want_n:
				priority_building = bid
				break

	# 4. Dynamic drop-off expansion when forest/mine front recedes > 11 tiles
	if priority_building.is_empty():
		if _needs_dropoff_expansion(["wood"], "LC", b_counts, constructing_counts):
			priority_building = "LC"
		elif _needs_dropoff_expansion(["stone", "gold"], "MC", b_counts, constructing_counts):
			priority_building = "MC"

	# 5. Market when needed (any Age): one resource floats while another is short for the
	# current goal (Age-up cost, or food for villagers). Merchant doctrines plan it outright.
	if priority_building.is_empty() and _wants_market(b_counts, age_cost, vil_alive):
		priority_building = "MK"

	# 6. Surplus military production scaling in Age III+ when floating heavy wood & stone
	if priority_building.is_empty() and not _wants_age_up and age >= 3 and res_mgr.wood >= 750 and res_mgr.stone >= 450:
		var best_mil := ""
		var best_w := -1.0
		for pair in [["BA", "infantry"], ["SB", "cavalry"], ["AR", "ranged"]]:
			var m_bid: String = pair[0]
			var u_k: String = pair[1]
			if float(_blocked_buildings.get(m_bid, 0.0)) > game.match_elapsed:
				continue
			if int(b_counts.get(m_bid, 0)) < 4 and float(desired_army_weights.get(u_k, 0.0)) > best_w:
				best_w = float(desired_army_weights.get(u_k, 0.0))
				best_mil = m_bid
		if not best_mil.is_empty():
			priority_building = best_mil

	# 7. Resolve budget reservation: protect Age-up funds, while never deferring HS or an unbuilt core building
	var b_cost: Dictionary = GameData.int_cost(GameData.building(priority_building).get("cost", {})) if not priority_building.is_empty() else {}
	if _wants_age_up:
		if priority_building.is_empty():
			reserved_cost = age_cost
		else:
			var essential_eco := (priority_building == "HS") or (age == 1 and priority_building in ["LC", "FM"] and int(b_counts.get(priority_building, 0)) <= 1) or (priority_building == "MK" and int(b_counts.get("MK", 0)) == 0)
			var core_unbuilt := (priority_building in ["LC", "MC", "FM", "MI", "BA", "SB", "AR", "SG", "TP"] and int(b_counts.get(priority_building, 0)) == 0)
			var defer_secondary := (priority_building in ["AC", "WT", "WL"])
			var combined := _merge_costs(age_cost, b_cost)
			if priority_building == "HS":
				reserved_cost = combined
			elif defer_secondary:
				if res_mgr.can_afford(combined):
					reserved_cost = combined
				else:
					priority_building = ""
					reserved_cost = age_cost
			elif core_unbuilt or essential_eco:
				reserved_cost = b_cost if not res_mgr.can_afford(combined) else combined
			elif res_mgr.can_afford(combined):
				reserved_cost = combined
			else:
				priority_building = ""
				reserved_cost = age_cost
	elif not priority_building.is_empty():
		reserved_cost = b_cost


func _wants_market(b_counts: Dictionary, age_cost: Dictionary, vil_alive: int) -> bool:
	if int(b_counts.get("MK", 0)) > 0 or under_attack():
		return false
	if float(_blocked_buildings.get("MK", 0.0)) > game.match_elapsed:
		return false
	var mcfg: Dictionary = cfg.get("commander", {}).get("market", {})
	var float_at := int(mcfg.get("float_at", 500))
	var floating := false
	var short := false
	for r in RTSMarket.RESOURCES:
		var amt := res_mgr.get_amount(r)
		var goal := int(age_cost.get(r, 0))
		if r == "food" and vil_alive < target_villagers:
			goal = maxi(goal, 150)
		if amt >= float_at and amt >= goal + float_at / 2:
			floating = true
		elif goal > 0 and amt < goal:
			short = true
	# Age-up intent is computed before this; when it's not set, judge against the next Age's cost.
	if age_cost.is_empty() and not short:
		var tc_lv := 0
		for b in my_buildings():
			if is_instance_valid(b) and b.data != null and b.data.id == "TC" and not b.constructing:
				tc_lv = maxi(tc_lv, b.level)
		if tc_lv > 0:
			var next_cost := GameData.upgrade_cost("TC", tc_lv + 1)
			for r in RTSMarket.RESOURCES:
				if res_mgr.get_amount(r) < int(next_cost.get(r, 0)):
					short = true
	return floating and short


func _needs_dropoff_expansion(res_types: Array, camp_id: String, b_counts: Dictionary, constructing_counts: Dictionary) -> bool:
	if game.map_data == null:
		return false
	if float(_blocked_buildings.get(camp_id, 0.0)) > game.match_elapsed:
		return false
	if int(constructing_counts.get(camp_id, 0)) > 0:
		return false
	if int(b_counts.get(camp_id, 0)) >= GameData.building_limit(camp_id):
		return false
	var drop_offs: Array[RTSBuilding] = []
	for b in my_buildings():
		if is_instance_valid(b) and not b.constructing and not b.demolishing and b.data != null:
			var accepts := false
			for rt in res_types:
				if b.data.drop_off.has(str(rt)):
					accepts = true
					break
			if accepts:
				drop_offs.append(b)
	if drop_offs.is_empty():
		return false

	var ts := game.map_data.tile_size
	var dist_sum := 0.0
	var active_n := 0
	var far_n := 0
	for u in my_units():
		if not is_instance_valid(u) or u.dead or u.unit_type != "villager":
			continue
		var rt := ""
		var pos := u.global_position
		if u._gather_target != null and is_instance_valid(u._gather_target) and res_types.has(str(u._gather_target.resource_type)):
			rt = str(u._gather_target.resource_type)
			pos = u._gather_target.global_position
		elif u._drop_target != null and res_types.has(u.carry_type):
			rt = u.carry_type
			pos = u._last_gather_pos
		if rt.is_empty():
			continue
		var best_d := INF
		for db in drop_offs:
			best_d = minf(best_d, pos.distance_to(db.global_position))
		if best_d < INF:
			active_n += 1
			dist_sum += best_d
			if best_d > 11.0 * ts:
				far_n += 1
	return active_n >= 2 and far_n >= 2 and (dist_sum / float(active_n)) > 11.0 * ts


func _merge_costs(a: Dictionary, b: Dictionary) -> Dictionary:
	var out := a.duplicate()
	for k in b.keys():
		out[k] = int(out.get(k, 0)) + int(b[k])
	return out


func _tilt_gather_ratios_for_reserves() -> void:
	if res_mgr == null:
		return
	var any_shortfall := false
	if not reserved_cost.is_empty():
		for rt in ["food", "wood", "stone", "gold"]:
			var need := int(reserved_cost.get(rt, 0))
			if need > res_mgr.get_amount(rt):
				var shortfall := need - res_mgr.get_amount(rt)
				var boost := clampf(float(shortfall) / 220.0, 0.05, 0.32)
				target_gather_ratios[rt] = float(target_gather_ratios.get(rt, 0.05)) + boost
				any_shortfall = true
	for rt in ["food", "wood", "stone", "gold"]:
		var amt := res_mgr.get_amount(rt)
		if amt > 950 and amt > int(reserved_cost.get(rt, 0)) + 400:
			target_gather_ratios[rt] = maxf(0.04, float(target_gather_ratios.get(rt, 0.1)) * 0.45)
			any_shortfall = true
		elif rt in ["wood", "food"] and amt < 160:
			target_gather_ratios[rt] = float(target_gather_ratios.get(rt, 0.05)) + 0.22
			any_shortfall = true
	if not any_shortfall:
		return
	var sum := 0.0
	for rt in ["food", "wood", "stone", "gold"]:
		sum += float(target_gather_ratios.get(rt, 0.0))
	if sum > 0.001:
		for rt in ["food", "wood", "stone", "gold"]:
			target_gather_ratios[rt] = float(target_gather_ratios.get(rt, 0.0)) / sum


func _assign_squads(age: int) -> void:
	# Ensure every living military unit of this team (non-scout, non-dev) belongs to a squad
	var assigned := {}
	for sq in squads.values():
		(sq as RTSEnemySquad).prune_dead()
		for u in (sq as RTSEnemySquad).units:
			assigned[u] = true

	var def_sq := squads["defend_base"] as RTSEnemySquad
	for u in my_units():
		if not is_instance_valid(u) or u.dead or u.has_meta("dev_enemy") or u.get_meta("garrison_hold", false):
			continue
		if u.unit_type == "scout":
			if not u.auto_scout:
				u.set_auto_scout(true)
			continue
		if not u.is_military():
			continue
		if not assigned.has(u):
			def_sq.add_unit(u)

	# Defense recall if enemy threatens home base
	if under_attack():
		siege_muster_waiting = false
		var want_def := _count_home_attackers() + 1
		if def_sq.size() < want_def:
			for m in ["eco_harass", "flank_attack"]:
				var sq := squads[m] as RTSEnemySquad
				for u in sq.units.duplicate():
					if def_sq.size() >= want_def:
						break
					sq.units.erase(u)
					def_sq.add_unit(u)
			if def_sq.size() < 3:
				var push := squads["siege_push"] as RTSEnemySquad
				for u in push.units.duplicate():
					if def_sq.size() >= want_def:
						break
					if u.unit_type == "siege":
						continue
					push.units.erase(u)
					def_sq.add_unit(u)
		return

	# Endgame mop-up & continuous reinforcement streaming — judged only from what this team
	# has witnessed: foe strongholds it saw razed and how long since it last saw foe troops.
	var quiet_for := game.match_elapsed - _last_foe_mil_seen_at
	var endgame_mopup := _foe_strongholds_razed >= 2 and quiet_for >= 90.0 and active_attacking_count() > 0
	if endgame_mopup:
		siege_muster_waiting = false
		if def_sq.size() >= 1:
			var push_sq := squads["siege_push"] as RTSEnemySquad
			for u in def_sq.units.duplicate():
				def_sq.units.erase(u)
				push_sq.add_unit(u)
			return

	# Stream excess defenders as reinforcements into active push instead of stranding units at home
	if active_attacking_count() > 0:
		siege_muster_waiting = false
		var guard_keep := maxi(1, roundi(_eff_home_guard_ratio * 8.0))
		if def_sq.size() > guard_keep + 2:
			var push_sq := squads["siege_push"] as RTSEnemySquad
			var kept := 0
			for u in def_sq.units.duplicate():
				if u.unit_type in ["infantry", "ranged"] and kept < guard_keep:
					kept += 1
					continue
				def_sq.units.erase(u)
				push_sq.add_unit(u)
			return

	# Check offensive launch threshold (+ Age III+ Siege Muster Hold)
	var min_arr: Array = style.get("attack_min_army_by_age", [6, 8, 10, 12, 14])
	var min_army := maxi(3, int(min_arr[mini(age - 1, min_arr.size() - 1)]) + _eff_attack_min_offset)
	var cd := _eff_attack_cooldown
	if def_sq.size() >= min_army and game.match_elapsed - last_attack_at >= cd:
		if _should_wait_for_siege(age, def_sq, min_army):
			siege_muster_waiting = true
			return
		siege_muster_waiting = false
		_siege_hold_since = -1.0
		_dispatch_offensive(def_sq, age)
	else:
		siege_muster_waiting = false
		_siege_hold_since = -1.0


func _wants_front_wall(age: int) -> bool:
	return age >= 2 and (bool(style.get("wall_front", false)) or bool(doctrine.get("wall_front", false)))


func _should_wait_for_siege(age: int, def_sq: RTSEnemySquad, min_army: int) -> bool:
	if age < 3 or game == null or res_mgr == null:
		return false
	if def_sq.size() >= min_army + 6:
		return false
	for u in def_sq.units:
		if is_instance_valid(u) and not u.dead and u.unit_type == "siege":
			return false
	var has_ready_sg := false
	var sg_training := false
	for b in my_buildings():
		if not is_instance_valid(b) or b.constructing or b.demolishing or b.data == null or b.data.id != "SG":
			continue
		has_ready_sg = true
		for j in b.queue:
			if str(j.get("type", "")) == "train" and str(j.get("id", "")) == "siege":
				sg_training = true
				break
	if not has_ready_sg:
		return false
	var want_hold := sg_training or ((bool(doctrine.get("siege_muster", false)) or float(desired_army_weights.get("siege", 0.0)) >= 0.14) and res_mgr.wood >= 150 and res_mgr.gold >= 80)
	if not want_hold:
		return false
	if _siege_hold_since < 0.0:
		_siege_hold_since = game.match_elapsed
	var max_hold := 28.0 if sg_training else 18.0
	return (game.match_elapsed - _siege_hold_since) < max_hold


func _pick_wave_archetype(avail: Array[RTSUnit]) -> String:
	var cav_n := 0
	var rng_n := 0
	var inf_n := 0
	var sge_n := 0
	var mnk_n := 0
	var ranged_sge_n := 0
	for u in avail:
		match u.unit_type:
			"cavalry": cav_n += 1
			"ranged": rng_n += 1
			"infantry": inf_n += 1
			"monk": mnk_n += 1
			"siege":
				sge_n += 1
				if u.can_attack_ground():
					ranged_sge_n += 1

	var pref_w := str(doctrine.get("preferred_wave", ""))
	var pool: Array[Array] = []
	if ranged_sge_n >= 1 and avail.size() >= 5:
		var w := 4.2 if (bool(doctrine.get("use_attack_ground", false)) or pref_w == "artillery_barrage") else 1.5
		pool.append(["artillery_barrage", w])
	if sge_n >= 1 and avail.size() >= 5:
		var w := 3.8 if pref_w == "siege_deathball" else 2.0
		pool.append(["siege_deathball", w])
	if mnk_n >= 1 and avail.size() >= 5:
		var w := 4.5 if pref_w == "monk_sustain_push" else 2.0
		pool.append(["monk_sustain_push", w])
	if cav_n >= 4 and sge_n == 0:
		var w := 3.5 if (style_id in ["rush", "aggressive"] or doctrine_id == "cavalry_raider") else 1.0
		pool.append(["cavalry_raid", w])
	if rng_n >= 5 and sge_n == 0:
		var w := 3.2 if (doctrine_id == "archer_skirmish" or style_id == "defensive") else 0.9
		pool.append(["ranged_volley", w])
	pool.append(["combined_arms", 1.8])

	var sum_w := 0.0
	for entry in pool:
		sum_w += float(entry[1])
	var roll := _rng.randf() * maxf(sum_w, 0.001)
	var acc := 0.0
	for entry in pool:
		acc += float(entry[1])
		if roll <= acc:
			return str(entry[0])
	return "combined_arms"


func _dispatch_offensive(from_sq: RTSEnemySquad, age: int) -> void:
	from_sq.prune_dead()
	if from_sq.units.is_empty():
		return
	last_attack_at = game.match_elapsed
	var split_ratio := _eff_split_flank_ratio
	var harass_sq := squads["eco_harass"] as RTSEnemySquad
	var flank_sq := squads["flank_attack"] as RTSEnemySquad
	var push_sq := squads["siege_push"] as RTSEnemySquad

	var total := from_sq.units.size()
	var guard_ratio := _eff_home_guard_ratio
	var guard_keep := clampi(roundi(float(total) * guard_ratio), 1 if total >= 6 else 0, maxi(0, total - 3))

	# Reserve non-siege, non-monk defenders at home so counter-raids do not walk into an empty base
	var guards: Dictionary = {}
	if guard_keep > 0:
		for prefer_type in [["infantry", "ranged"], ["cavalry"]]:
			for u in from_sq.units:
				if guards.size() >= guard_keep:
					break
				if not guards.has(u) and prefer_type.has(u.unit_type):
					guards[u] = true

	var avail: Array[RTSUnit] = []
	for u in from_sq.units.duplicate():
		if guards.has(u):
			continue
		from_sq.units.erase(u)
		avail.append(u)

	var arch := _pick_wave_archetype(avail)
	last_wave_archetype = arch
	var sent_total := 0
	var sge_sent := 0
	var mnk_sent := 0

	match arch:
		"cavalry_raid":
			var cavs: Array[RTSUnit] = []
			for u in avail:
				if u.unit_type == "cavalry":
					cavs.append(u)
				else:
					from_sq.add_unit(u)
			var half_c := maxi(1, cavs.size() / 2)
			for ci in cavs.size():
				if ci < half_c or cavs.size() < 4:
					harass_sq.add_unit(cavs[ci])
				else:
					flank_sq.add_unit(cavs[ci])
				sent_total += 1
			last_attack_at = game.match_elapsed - _eff_attack_cooldown * 0.45
		"ranged_volley":
			var inf_taken := 0
			var mnk_taken := 0
			for u in avail:
				if u.unit_type == "ranged":
					flank_sq.add_unit(u)
					sent_total += 1
				elif u.unit_type == "infantry" and inf_taken < 2:
					inf_taken += 1
					flank_sq.add_unit(u)
					sent_total += 1
				elif u.unit_type == "monk" and mnk_taken < 1:
					mnk_taken += 1
					mnk_sent += 1
					flank_sq.add_unit(u)
					sent_total += 1
				else:
					from_sq.add_unit(u)
			last_attack_at = game.match_elapsed - _eff_attack_cooldown * 0.50
		"monk_sustain_push":
			push_sq.use_attack_ground = false
			var har_cap := 2 if avail.size() >= 11 else 0
			var har_n := 0
			for u in avail:
				if har_n < har_cap and u.unit_type == "cavalry":
					har_n += 1
					harass_sq.add_unit(u)
				else:
					if u.unit_type == "siege":
						sge_sent += 1
					elif u.unit_type == "monk":
						mnk_sent += 1
					push_sq.add_unit(u)
				sent_total += 1
		"artillery_barrage", "siege_deathball":
			push_sq.use_attack_ground = (arch == "artillery_barrage") or bool(doctrine.get("use_attack_ground", false))
			var flk_cap := 2 if (avail.size() >= 12 and split_ratio > 0.0) else 0
			var flk_n := 0
			for u in avail:
				if flk_n < flk_cap and u.unit_type in ["cavalry", "ranged"]:
					flk_n += 1
					flank_sq.add_unit(u)
				else:
					if u.unit_type == "siege":
						sge_sent += 1
					elif u.unit_type == "monk":
						mnk_sent += 1
					push_sq.add_unit(u)
				sent_total += 1
		_:
			push_sq.use_attack_ground = bool(doctrine.get("use_attack_ground", false))
			var off_total := avail.size()
			var want_harass := 0
			var want_flank := 0
			if off_total >= 7 and split_ratio > 0.0:
				want_harass = clampi(roundi(float(off_total) * split_ratio * 0.55), 1, maxi(1, off_total - 3))
				want_flank = clampi(roundi(float(off_total) * split_ratio * 0.45), 1, maxi(1, off_total - want_harass - 2))
			elif off_total >= 5 and split_ratio > 0.0:
				want_harass = clampi(roundi(float(off_total) * split_ratio), 1, maxi(1, off_total - 2))

			var har_moved := 0
			for u in avail.duplicate():
				if har_moved >= want_harass:
					break
				if u.unit_type == "cavalry":
					avail.erase(u)
					harass_sq.add_unit(u)
					har_moved += 1
					sent_total += 1
			for u in avail.duplicate():
				if har_moved >= want_harass:
					break
				if u.unit_type != "siege" and u.unit_type != "monk":
					avail.erase(u)
					harass_sq.add_unit(u)
					har_moved += 1
					sent_total += 1

			var flk_moved := 0
			for u in avail.duplicate():
				if flk_moved >= want_flank:
					break
				if u.unit_type in ["cavalry", "infantry", "ranged"]:
					avail.erase(u)
					flank_sq.add_unit(u)
					flk_moved += 1
					sent_total += 1

			for u in avail:
				if u.unit_type == "siege":
					sge_sent += 1
				elif u.unit_type == "monk":
					mnk_sent += 1
				push_sq.add_unit(u)
				sent_total += 1

	if game != null and game.ai_logger != null and game.ai_logger.has_method("log_event"):
		game.ai_logger.log_event("wave_launched", team, {
			"archetype": arch,
			"sent": sent_total,
			"siege": sge_sent,
			"monks": mnk_sent,
		})

	if raids != null and team != TeamColors.PLAYER and sent_total > 0:
		raids.wave += 1
		var arch_lbl := arch.replace("_", " ").capitalize()
		raids.announce.emit("Enemy %s force (%d troops · %s · Age %s) is advancing!" % [
			str(style.get("label", style_id.capitalize())), sent_total, arch_lbl, ["I", "II", "III", "IV", "V"][age - 1]])


func launch_attack_now() -> void:
	if defeated:
		return
	var def_sq := squads["defend_base"] as RTSEnemySquad
	def_sq.prune_dead()
	if def_sq.units.is_empty():
		return  # no free troops: only an army it has actually trained can be sent
	_dispatch_offensive(def_sq, clampi(res_mgr.current_age, 1, 5))


func wants_age_up() -> bool:
	return _wants_age_up


var _age_block: String = ""


## Why the commander is not advancing the Age right now ("" = it wants to). Diagnostics.
func age_up_blocker() -> String:
	return _age_block


func _count_home_attackers() -> int:
	return _home_attackers_cache


func under_attack() -> bool:
	return _under_attack_cache


func should_ring_bell() -> bool:
	if not bool(diff.get("use_bell", true)):
		return false
	var tcs: Array[RTSBuilding] = []
	for mb in my_buildings():
		if is_instance_valid(mb) and not mb.constructing and not mb.demolishing and mb.data.id == "TC":
			tcs.append(mb)
	if tcs.is_empty():
		return false
	for tc in tcs:
		var attackers := 0
		var defenders := 0
		for fu in foe_units():
			if is_instance_valid(fu) and not fu.dead and fu.is_military() and fu.global_position.distance_to(tc.global_position) <= 14.0:
				attackers += 1
		for mu in my_units():
			if is_instance_valid(mu) and not mu.dead and mu.is_military() and mu.global_position.distance_to(tc.global_position) <= 16.0:
				defenders += 1
		if attackers >= 2 and attackers > defenders + 1:
			return true
	return false


func nearest_home_threat(from: Vector3) -> Node3D:
	var best: Node3D = null
	var best_d := INF
	for mb in my_buildings():
		if not is_instance_valid(mb) or mb.demolishing:
			continue
		for fu in foe_units():
			if not is_instance_valid(fu) or fu.dead or fu.garrisoned != null:
				continue
			if fu.global_position.distance_to(mb.global_position) <= 22.0:
				var d := from.distance_to(fu.global_position)
				if d < best_d:
					best_d = d
					best = fu
	return best


func home_pos() -> Vector3:
	for mb in my_buildings():
		if is_instance_valid(mb) and not mb.demolishing and mb.data.id == "TC":
			_home_pos = mb.global_position
			return _home_pos
	return _home_pos


func home_rally_pos() -> Vector3:
	var hp := home_pos()
	var dir := foe_focus_pos() - hp
	dir.y = 0.0
	dir = dir.normalized() if dir.length() > 0.1 else Vector3.BACK
	return hp + dir * 7.0


func player_focus_pos() -> Vector3:
	return foe_focus_pos()


## Where this team believes the foe is: nearest known Town Center, else nearest known
## building, else the last foe sighting, else the next unexplored area to scout.
func foe_focus_pos() -> Vector3:
	var hp := _home_pos
	var best_tc: RTSBuilding = null
	var best_any: RTSBuilding = null
	var d_tc := INF
	var d_any := INF
	for b in foe_buildings():
		var d := b.global_position.distance_squared_to(hp)
		if b.data.id == "TC" and d < d_tc:
			d_tc = d
			best_tc = b
		if d < d_any:
			d_any = d
			best_any = b
	if best_tc != null:
		return best_tc.global_position
	if best_any != null:
		return best_any.global_position
	if _last_foe_seen_pos != Vector3.INF:
		return _last_foe_seen_pos
	return _explore_target()


## Unexplored coarse cell to search, preferring the map-mirror of our home (where a
## symmetric map would put the foe), then whatever is nearest that guess.
func _explore_target() -> Vector3:
	if game == null or game.map_data == null:
		return _home_pos
	var md := game.map_data
	var ts := md.tile_size
	if _explore_goal.x >= 0 and not _explored.has(_explore_goal):
		return Vector3((float(_explore_goal.x) + 0.5) * EXPLORE_CELL, 0.0, (float(_explore_goal.y) + 0.5) * EXPLORE_CELL)
	var center := Vector3(md.width * ts * 0.5, 0.0, md.height * ts * 0.5)
	var guess := center * 2.0 - _home_pos
	var nx := ceili(md.width * ts / EXPLORE_CELL)
	var ny := ceili(md.height * ts / EXPLORE_CELL)
	var best := Vector2i(-1, -1)
	var best_d := INF
	for cy in ny:
		for cx in nx:
			var c := Vector2i(cx, cy)
			if _explored.has(c):
				continue
			var wp := Vector3((float(cx) + 0.5) * EXPLORE_CELL, 0.0, (float(cy) + 0.5) * EXPLORE_CELL)
			var d := wp.distance_squared_to(guess)
			if d < best_d:
				best_d = d
				best = c
	_explore_goal = best
	if best.x < 0:
		return guess
	return Vector3((float(best.x) + 0.5) * EXPLORE_CELL, 0.0, (float(best.y) + 0.5) * EXPLORE_CELL)


## Setup / narration only (start placement, compass announcements) — never for decisions.
func _foe_tc_pos() -> Vector3:
	var all_foe := game.get_buildings_for(foe_team)
	for b in all_foe:
		if is_instance_valid(b) and not b.demolishing and b.data.id == "TC":
			return b.global_position
	for b in all_foe:
		if is_instance_valid(b) and not b.demolishing:
			return b.global_position
	return Vector3(game.map_data.width, 0.0, game.map_data.height) * game.map_data.tile_size * 0.5


func is_player_building_known(b: RTSBuilding) -> bool:
	return is_foe_building_known(b)


func is_foe_building_known(b: RTSBuilding) -> bool:
	if b == null or not is_instance_valid(b):
		return false
	return _known_foe_buildings.has(b.get_instance_id())


func heatmap_danger_at(pos: Vector3) -> float:
	var cs := float(cfg.get("commander", {}).get("heatmap_cell_size", 4.0))
	var c := Vector2i(floori(pos.x / cs), floori(pos.z / cs))
	var sum := 0.0
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			sum += float(_casualty_heat.get(c + Vector2i(dx, dy), 0.0))
	return sum


func on_building_site_placed() -> void:
	if game == null or res_mgr == null:
		priority_building = ""
		reserved_cost = {}
		return
	var age := clampi(res_mgr.current_age, 1, 5)
	_plan_buildings_and_age_up(age)
	_tilt_gather_ratios_for_reserves()


func clear_stalled_build_reserve(bid: String) -> void:
	if game != null:
		_blocked_buildings[bid] = game.match_elapsed + 45.0
	if priority_building == bid:
		priority_building = ""
		reserved_cost = {}


func pick_smart_breach(from: Vector3, goal: Vector3) -> RTSBuilding:
	var towers: Array[RTSBuilding] = []
	for b in foe_buildings():
		if is_instance_valid(b) and not b.constructing and not b.demolishing and GameData.building(b.data.id).has("tower"):
			towers.append(b)
	var avoid_w := float(cfg.get("commander", {}).get("heatmap_avoid_weight", 18.0))
	var best: RTSBuilding = null
	var best_s := INF
	for require_straight in [true, false]:
		for b in foe_buildings():
			if not is_instance_valid(b) or b.demolishing or not (game.defenses.is_wall(b) or game.defenses.is_gate(b)):
				continue
			if require_straight and raids != null and not raids._straight_section(b):
				continue
			var p := b.global_position
			var s := from.distance_to(p) + p.distance_to(goal)
			s += 6.0 * float(b.hp) / float(maxi(b.max_hp, 1))
			if game.defenses.is_gate(b):
				s -= 4.0
			for t in towers:
				var tr := float(GameData.building(t.data.id)["tower"].get("range", 10.0)) + float(t.data.footprint.x)
				if t.global_position.distance_to(p) < tr:
					s += 20.0
			s += heatmap_danger_at(p) * avoid_w
			if s < best_s:
				best_s = s
				best = b
		if best != null:
			break
	return best


func active_attacking_count() -> int:
	var n := 0
	for m in ["eco_harass", "siege_push", "flank_attack"]:
		var sq := squads.get(m) as RTSEnemySquad
		if sq != null:
			n += sq.size()
	return n


func active_attack_pos() -> Variant:
	for m in ["siege_push", "eco_harass", "flank_attack"]:
		var sq := squads.get(m) as RTSEnemySquad
		if sq != null and sq.size() > 0:
			return sq.units[0].global_position
	return null


func remaining_stronghold_buildings() -> int:
	var n := 0
	for b in my_buildings():
		if is_instance_valid(b) and not b.demolishing and b.data != null and b.data.id in ["TC", "BA", "SB", "AR", "SG"]:
			n += 1
	return n


func on_unit_promoted(old_u: RTSUnit, new_u: RTSUnit) -> void:
	for sq in squads.values():
		(sq as RTSEnemySquad).replace_unit(old_u, new_u)


func debug_summary() -> Dictionary:
	var vils := 0
	var mil := 0
	for u in my_units():
		if is_instance_valid(u) and not u.dead:
			if u.unit_type == "villager":
				vils += 1
			elif u.is_military():
				mil += 1
	var sq_info := {}
	for m in ["defend_base", "eco_harass", "siege_push", "flank_attack"]:
		var sq := squads.get(m) as RTSEnemySquad
		if sq != null:
			var t_txt := "Idle"
			if sq.retreating:
				t_txt = "Retreat"
			elif sq.breach_target != null and is_instance_valid(sq.breach_target):
				t_txt = "Breach %s" % sq.breach_target.data.id
			elif sq.target_node != null and is_instance_valid(sq.target_node):
				if sq.target_node is RTSBuilding:
					t_txt = (sq.target_node as RTSBuilding).data.id
				elif sq.target_node is RTSUnit:
					t_txt = (sq.target_node as RTSUnit).unit_type.capitalize()
			elif sq.target_pos != Vector3.ZERO:
				t_txt = "Advance"
			sq_info[m] = {"size": sq.size(), "retreating": sq.retreating, "target": t_txt}
	return {
		"team": team,
		"requested_style_id": requested_style_id,
		"style_id": style_id,
		"style_label": str(style.get("label", style_id.capitalize())),
		"difficulty_id": difficulty_id,
		"doctrine_id": doctrine_id,
		"doctrine_label": doctrine_label,
		"generation": generation_num,
		"pivoted_from": pivoted_from,
		"age_up_min_army": _eff_age_up_min_army,
		"siege_muster_waiting": siege_muster_waiting,
		"last_wave_archetype": last_wave_archetype,
		"memory_note": _memory_note,
		"age": res_mgr.current_age if res_mgr != null else 1,
		"villagers": vils,
		"target_villagers": target_villagers,
		"military": mil,
		"pop_used": my_units().size() + (game.queued_pop(team) if game != null else 0),
		"buildings": _building_counts_text(),
		"gather_ratios": target_gather_ratios.duplicate(),
		"priority_building": priority_building,
		"wants_age_up": _wants_age_up,
		"reserved_cost": reserved_cost.duplicate(),
		"desired_army_weights": desired_army_weights.duplicate(),
		"under_attack": under_attack(),
		"defeated": defeated,
		"squads": sq_info,
	}


func _building_counts_text() -> String:
	var c := {}
	for b in my_buildings():
		if is_instance_valid(b) and b.data != null and not b.demolishing:
			c[b.data.id] = int(c.get(b.data.id, 0)) + 1
	return str(c)


func build_memory_report() -> Dictionary:
	var mil_alive := 0
	var vil_alive := 0
	for u in my_units():
		if is_instance_valid(u) and not u.dead:
			if u.unit_type == "villager":
				vil_alive += 1
			elif u.is_military():
				mil_alive += 1
	return {
		"team": team,
		"requested_style": requested_style_id,
		"style_id": style_id,
		"doctrine_id": doctrine_id,
		"doctrine_label": doctrine_label,
		"pivoted_from": pivoted_from,
		"age": res_mgr.current_age if res_mgr != null else 1,
		"peak_vils": maxi(_peak_villagers, vil_alive),
		"mil_alive": mil_alive,
		"greedy_age_up_punished": _greedy_age_up_punished,
		"observed_fortified": _observed_fortified,
		"eff_mix_delta": _eff_mix_delta.duplicate(),
		"eff_home_guard_offset": _eff_home_guard_offset,
		"eff_flank_offset": _eff_flank_offset,
		"eff_cooldown_mult": _eff_cooldown_mult,
	}


func _on_unit_killed(u: RTSUnit) -> void:
	if u.team != team:
		return
	var cs := float(cfg.get("commander", {}).get("heatmap_cell_size", 4.0))
	var c := Vector2i(floori(u.global_position.x / cs), floori(u.global_position.z / cs))
	var w := 2.0 if u.unit_type == "siege" else (1.4 if u.unit_type == "cavalry" else 1.0)
	_casualty_heat[c] = minf(12.0, float(_casualty_heat.get(c, 0.0)) + w)
	if u.last_attacker != null and is_instance_valid(u.last_attacker) and u.last_attacker is RTSUnit:
		var atk := u.last_attacker as RTSUnit
		if atk.team == foe_team:
			_killer_memory[atk.unit_type] = float(_killer_memory.get(atk.unit_type, 0.0)) + 0.5


func _on_building_destroyed(b: RTSBuilding) -> void:
	if defeated or b == null:
		return
	if b.team == foe_team:
		# Only counts if this team knew of the building and can see the ruin.
		var id := b.get_instance_id()
		if _known_foe_buildings.has(id) and b.data != null and b.data.id in ["TC", "BA", "SB", "AR", "SG"] and can_see(b.global_position, 3.0):
			_foe_strongholds_razed += 1
		_known_foe_buildings.erase(id)
		return
	if b.team != team:
		return
	if team != TeamColors.PLAYER and raids != null and b == raids.camp:
		raids.camp = null
		for eb in my_buildings():
			if is_instance_valid(eb) and eb != b and not eb.demolishing and eb.data != null and eb.data.id in ["TC", "BA", "SB", "AR", "SG"]:
				raids.camp = eb
				break
	if remaining_stronghold_buildings() == 0:
		defeated = true
		if team != TeamColors.PLAYER and raids != null:
			raids.over = true
			raids.announce.emit("The Enemy Stronghold has been destroyed!")


func _compass(p: Vector3) -> String:
	var d := p - _foe_tc_pos()
	var a := fposmod(rad_to_deg(atan2(d.x, -d.z)), 360.0)
	return ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"][int(round(a / 45.0)) % 8]
