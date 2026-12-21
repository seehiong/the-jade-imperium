extends Node3D
class_name RTSGame

signal selection_changed(selected_units: Array[RTSUnit], selected_building: RTSBuilding)
signal map_loaded(map_data: RTSMapParser.MapData)
signal attack_move_armed_changed(armed: bool)
signal attack_ground_armed_changed(armed: bool)
signal jade_chest_collected(amount: int, pos: Vector3)
signal enemy_jade_chest_collected(amount: int, pos: Vector3)
signal auto_repair_changed(enabled: bool)

const MAP_PATH := "res://maps/short_skirmish.rtsmap"
## The map the next RTSGame loads (the main menu's map select sets it).
static var map_path: String = MAP_PATH
## Match customization set by the Skirmish lobby (settlement, sigil, team color).
static var player_settlement: String = "chinese"
static var enemy_settlement: String = "chinese"
static var player_sigil: String = "sigil_cn_qin"
static var enemy_sigil: String = "sigil_cn_tiger"
static var player_color: Color = Color(0.14, 0.28, 0.56)
static var enemy_color: Color = Color(0.72, 0.14, 0.12)
static var enemy_style_override: String = ""
static var enemy_difficulty_override: String = ""
static var player_ai_enabled: bool = false
static var player_ai_style: String = "balanced"
static var player_ai_difficulty: String = "normal"
## Fixed seed for AI commanders (>= 0) so AI-vs-AI tuning runs can be replayed; -1 = random.
static var ai_seed: int = -1
static var local_team: int = TeamColors.PLAYER
static var side2_is_human: bool = false
static var multiplayer_mode: bool = false
static var match_seed: int = 0
## Isolated per-match launch payload (used by Campaign Mode; cleared on Skirmish/MainMenu).
static var launch_config: Dictionary = {}
## Main-menu backdrop: the map plays itself (no fog, raids, objectives or player input);
## the menu removes the HUD and drives the camera. Set before instancing, reset after.
static var showcase: bool = false
var is_showcase: bool = false


static func net() -> Node:
	var ml := Engine.get_main_loop()
	if ml is SceneTree:
		return (ml as SceneTree).root.get_node_or_null("RTSNetwork")
	return null


static func reset_launch_config() -> void:
	launch_config = {}
	enemy_settlement = player_settlement
	enemy_sigil = "sigil_cn_tiger"
	enemy_style_override = ""
	enemy_difficulty_override = ""
	player_ai_enabled = false
	player_ai_style = "balanced"
	player_ai_difficulty = "normal"
	local_team = TeamColors.PLAYER
	side2_is_human = false
	multiplayer_mode = false
	match_seed = 0
	TeamColors.local_team = TeamColors.PLAYER


static func is_campaign() -> bool:
	return str(launch_config.get("mode", "")) == "campaign"


static func team_settlement(team: int) -> String:
	return player_settlement if team == TeamColors.PLAYER else enemy_settlement


static func team_sigil(team: int) -> String:
	return player_sigil if team == TeamColors.PLAYER else enemy_sigil


static func team_color(team: int) -> Color:
	return player_color if team == TeamColors.PLAYER else enemy_color

const TERRAIN_COLORS := {
	"GR": Color(0.28, 0.40, 0.21),
	"FO": Color(0.18, 0.30, 0.16),
	"RD": Color(0.54, 0.46, 0.32),
	"WA": Color(0.14, 0.36, 0.52),
	"RO": Color(0.36, 0.36, 0.38),
	"SA": Color(0.72, 0.64, 0.44),
	"SN": Color(0.86, 0.90, 0.94),
	"CL": Color(0.28, 0.25, 0.24),
}


const MODELS_DIR := "res://assets/models/"
const RTSCampaignDirector := preload("res://scripts/rts/rts_campaign_director.gd")
const RTSAIMatchLogger := preload("res://scripts/rts/ai/rts_ai_logger.gd")
const RTSAIMemory := preload("res://scripts/rts/ai/rts_ai_memory.gd")

@export var camera_rig_path: NodePath
@export var resource_mgr_path: NodePath
@export var placement_path: NodePath

var map_data: RTSMapParser.MapData
var units: Array[RTSUnit] = []
var resource_nodes: Array[RTSResourceNode] = []
var jade_chests: Array[RTSJadeChest] = []
var _chest_tick: float = 0.0
## Enemy (non-player) units and buildings: kept apart from `units` / get_buildings(), so
## they never count toward your population, drop-offs, idle villagers or objectives.
var enemy_units: Array[RTSUnit] = []
var units_created: Dictionary = {}  # unit_type -> total player units created
var units_lost: Dictionary = {}     # unit_type -> total player units lost in combat
var enemies_killed: int = 0
var buildings_lost: int = 0
var enemy_buildings_razed: int = 0
var age_timestamps: Dictionary = {1: 0.0}  # age -> match_elapsed seconds
var enemy_units_created: Dictionary = {}
var enemy_units_lost: Dictionary = {}
var enemy_age_timestamps: Dictionary = {1: 0.0}
var match_elapsed: float = 0.0
var timeline_history: Array[Dictionary] = []
var _sample_tick: float = 0.0
var attack_move_armed: bool = false:
	set(value):
		if attack_move_armed != value:
			attack_move_armed = value
			if value:
				attack_ground_armed = false
			attack_move_armed_changed.emit(value)
var attack_ground_armed: bool = false:
	set(value):
		if attack_ground_armed != value:
			attack_ground_armed = value
			if value:
				attack_move_armed = false
			attack_ground_armed_changed.emit(value)
var upgrade_mode: String = "manual"  # "manual" or "auto_age"
var upgrade_troop: String = "manual"  # "manual" or "auto"
const AUTO_REPAIR_COMBAT_DELAY := 4.0  # seconds out of combat before auto-repair queues
const AUTO_REPAIR_INTERVAL := 1.0      # seconds between auto-repair scans
var auto_repair_enabled: bool = true   # empire-wide toggle (default ON like auto_replant & auto_heal)
var _auto_repair_tick: float = 0.0
var start_age: int = 1
var player_age_cap: int = 5
var campaign_director: Node
var _enemy_root: Node3D
## A clicked tree / mine / deposit (the HUD shows what is left and who works it).
var selected_resource: RTSResourceNode:
	set(value):
		if selected_resource != null and is_instance_valid(selected_resource):
			selected_resource.is_selected = false
		selected_resource = value
		if value != null:
			value.is_selected = true
var selected_units: Array[RTSUnit] = []
var selected_building: RTSBuilding = null
var occupied_cells: Dictionary = {}
var _active_local_team: int = TeamColors.PLAYER
var is_multiplayer: bool = false
var _units_by_net_id: Dictionary = {}
var _buildings_by_net_id: Dictionary = {}
var _resources_by_net_id: Dictionary = {}
var _next_bld_net_id: Dictionary = {TeamColors.PLAYER: 10000, TeamColors.ENEMY: 20000}
var _next_unit_net_id: Dictionary = {TeamColors.PLAYER: 30000, TeamColors.ENEMY: 40000}
var _next_res_net_id: int = 100000
var minimap_resource_nodes: Array[RTSResourceNode] = []
var _net_ready_for_events: bool = false
var _unit_snap_t: float = 0.0
var _world_snap_t: float = 0.0
var _unit_snap_seq: int = 0
var _last_unit_snap_seq: int = 0
var _dirty_res_ids: Dictionary = {}
var is_box_selecting: bool = false
var box_start: Vector2 = Vector2.ZERO
var box_end: Vector2 = Vector2.ZERO

var _camera_rig: RTSCamera
var _resource_mgr: ResourceManager
var _enemy_res_mgr: ResourceManager
var _placement: PlacementController
var _world_root: Node3D
var _buildings_root: Node3D
var _catalog_by_id: Dictionary = {}
var _enemy_catalog_by_id: Dictionary = {}
const UNIT_GRID_CELL := 4.0
var _unit_grid: Dictionary = {}
var _rally_flag: RallyFlag  # shared by all buildings; shown for the selected one  # look key -> StandardMaterial3D, shared by units
var _right_press_pos: Vector2 = Vector2.ZERO
var _move_marker: OrderMarker


func _ready() -> void:
	add_to_group("rts_game")
	_camera_rig = get_node_or_null(camera_rig_path) as RTSCamera
	_resource_mgr = get_node_or_null(resource_mgr_path) as ResourceManager
	_placement = get_node_or_null(placement_path) as PlacementController
	is_showcase = showcase
	var net_node := net()
	is_multiplayer = multiplayer_mode and not is_showcase and net_node != null and bool(net_node.call("is_multiplayer"))

	if is_campaign() and not is_showcase:
		_apply_campaign_launch_statics()

	if is_multiplayer:
		_active_local_team = int(net_node.call("local_team"))
		local_team = _active_local_team
		player_ai_enabled = false
		side2_is_human = true
	else:
		_active_local_team = TeamColors.PLAYER if (is_showcase or is_campaign()) else local_team
	TeamColors.local_team = _active_local_team
	if not is_showcase:
		Sfx.play_music("%s_%s" % [team_settlement(_active_local_team), "campaign" if is_campaign() else "skirmish"])

	for bdef in BuildingData.get_phase1_catalog(player_settlement):
		_catalog_by_id[bdef.id] = bdef
	for bdef in BuildingData.get_phase1_catalog(enemy_settlement):
		_enemy_catalog_by_id[bdef.id] = bdef
	# Per-tier troop GLBs: load them now (cached by ResourceLoader), so a unit of a new tier
	# never stalls the frame it is first trained.
	var settlements_to_load := [player_settlement]
	if enemy_settlement != player_settlement:
		settlements_to_load.append(enemy_settlement)
	for st_id in settlements_to_load:
		for kind in GameData.units().keys():
			var lk: Dictionary = GameData.unit(kind, st_id).get("look", {})
			if lk.get("tier_models", false):
				for t in lk.get("tiers", {}).keys():
					if int(t) <= GameData.build_age_cap():  # Web ships tiers 1-3 only
						load(troop_model_path(kind, lk, str(t), st_id))

	_world_root = Node3D.new()
	_world_root.name = "WorldView"
	add_child(_world_root)

	_buildings_root = Node3D.new()
	_buildings_root.name = "Buildings"
	_world_root.add_child(_buildings_root)

	_enemy_root = Node3D.new()
	_enemy_root.name = "EnemyBuildings"
	_world_root.add_child(_enemy_root)

	map_data = RTSMapParser.parse_file(map_path)
	if not map_data.is_valid():
		for err in map_data.errors:
			push_error(err)
		return
	if is_campaign() and not is_showcase:
		_apply_campaign_map_overrides()
	elif not is_showcase:
		# Skirmish / multiplayer match options: a later starting Age for both sides.
		var opt_age := int(launch_config.get("start_age", 0))
		if opt_age > map_data.start_age:
			map_data.start_age = clampi(opt_age, 1, map_data.player_age_cap if map_data.player_age_cap > 0 else 5)
	var age_cap := GameData.build_age_cap()  # 3 on Web: later models are not shipped there
	map_data.player_age_cap = mini(map_data.player_age_cap, age_cap)
	map_data.enemy_age_cap = mini(map_data.enemy_age_cap, age_cap)
	map_data.start_age = mini(map_data.start_age, age_cap)
	map_data.start_unit_tier = mini(map_data.start_unit_tier, age_cap)
	start_age = map_data.start_age
	player_age_cap = map_data.player_age_cap
	upgrade_mode = map_data.upgrade_mode
	upgrade_troop = map_data.upgrade_troop

	_build_terrain()
	path_grid = RTSPathGrid.new()
	path_grid.build(map_data)
	defenses = RTSDefenses.new()
	defenses.name = "Defenses"
	defenses.game = self
	add_child(defenses)
	_populate_map_objects()

	_enemy_res_mgr = ResourceManager.new()
	_enemy_res_mgr.name = "EnemyResourceManager"
	_enemy_res_mgr.pop_cap = 0
	add_child(_enemy_res_mgr)
	var e_start_age := int(launch_config.get("enemy_start_age", map_data.start_age)) if (is_campaign() and not is_showcase) else map_data.start_age
	if e_start_age > 1:
		_enemy_res_mgr.set_age(e_start_age)
	if map_data.start_resources >= 0:
		var en := mini(map_data.start_resources, ResourceManager.MAX_RESOURCE)
		_enemy_res_mgr.food = en
		_enemy_res_mgr.wood = en
		_enemy_res_mgr.stone = en
		_enemy_res_mgr.gold = en
		_enemy_res_mgr.jade = en
	if is_campaign() and not is_showcase:
		var e_stock: Dictionary = launch_config.get("enemy_start_resources", {})
		if not e_stock.is_empty():
			_apply_resource_stock(_enemy_res_mgr, e_stock)
	elif not is_showcase:
		_apply_resource_stock(_enemy_res_mgr, start_stock_preset(str(launch_config.get("start_resources", ""))))
	if not _enemy_res_mgr.age_changed.is_connected(_on_enemy_age_changed):
		_enemy_res_mgr.age_changed.connect(_on_enemy_age_changed)
	enemy_age_timestamps[_enemy_res_mgr.current_age] = 0.0
	if is_campaign() and not is_showcase:
		_spawn_campaign_preplaced_enemy()
		_spawn_campaign_preplaced_player()

	# Population cap comes from the buildings on the map (Town Center, Houses: data/buildings.json).
	if _resource_mgr != null:
		var p_start_age := int(launch_config.get("player_start_age", start_age)) if (is_campaign() and not is_showcase) else start_age
		if p_start_age > 1:
			_resource_mgr.set_age(p_start_age)
			_promote_starting_player_age(p_start_age)
		var cap := 0
		for b in get_buildings():
			cap += _resource_mgr.pop_of(b.data)
		_resource_mgr.pop_cap = maxi(cap, 5)
		if map_data.start_pop_cap > 0:
			_resource_mgr.pop_cap = maxi(_resource_mgr.pop_cap, map_data.start_pop_cap)
		if map_data.start_resources >= 0:
			var n := mini(map_data.start_resources, ResourceManager.MAX_RESOURCE)
			_resource_mgr.food = n
			_resource_mgr.wood = n
			_resource_mgr.stone = n
			_resource_mgr.gold = n
			_resource_mgr.jade = n
			_resource_mgr.resources_changed.emit()
		if not is_campaign() and not is_showcase:
			_apply_resource_stock(_resource_mgr, start_stock_preset(str(launch_config.get("start_resources", ""))))
			_resource_mgr.resources_changed.emit()
		if is_campaign() and not is_showcase:
			var p_stock: Dictionary = launch_config.get("player_start_resources", {})
			if not p_stock.is_empty():
				_apply_resource_stock(_resource_mgr, p_stock)
			var diff_bonus: Dictionary = launch_config.get("difficulty_modifiers", {}).get(str(launch_config.get("difficulty", "normal")), {}).get("player_res_bonus", {})
			for k in diff_bonus.keys():
				_add_stock_bonus(_resource_mgr, str(k), int(diff_bonus[k]))
		if not _resource_mgr.age_changed.is_connected(_on_age_changed):
			_resource_mgr.age_changed.connect(_on_age_changed)
		if not jade_chest_collected.is_connected(_on_player_jade):
			jade_chest_collected.connect(_on_player_jade)
			enemy_jade_chest_collected.connect(_on_enemy_jade)
		age_timestamps[_resource_mgr.current_age] = 0.0

	var ai_mode := map_data.effective_enemy_ai()
	raids = RTSRaids.new()
	raids.name = "Raids"
	add_child(raids)
	raids.setup(self, _resource_mgr)
	if is_multiplayer:
		raids.human_mode = true
		raids.over = true
		enemy_ai = null
		player_ai = null
		spawn_side2_starting_base(false)
	elif is_side2_human():
		raids.human_mode = true
		spawn_side2_starting_base(false)
	elif ai_mode == "off":
		raids.over = true  # sandbox map: no Raider Camp, no waves
	elif ai_mode == "human":
		raids.human_mode = true
		if not is_showcase:
			var cmd := RTSEnemyCommander.new()
			cmd.name = "EnemyCommander"
			add_child(cmd)
			enemy_ai = cmd

	if not is_multiplayer and enemy_ai != null:
		enemy_ai.setup(self, _enemy_res_mgr, raids)
	if not is_multiplayer and not is_showcase and not is_campaign() and player_ai_enabled:
		set_player_ai(true, player_ai_style, player_ai_difficulty)

	_spawn_jade_chests()
	fog = RTSFog.new()
	fog.name = "Fog"
	_world_root.add_child(fog)
	fog.setup(self)

	if map_data.dev_tools and not is_showcase:
		var dev := RTSDevTools.new()
		dev.name = "DevTools"
		add_child(dev)
		dev.setup.call_deferred(self)  # after the HUD has hooked the raids' announce toasts
	objectives = RTSObjectives.new()
	if not is_showcase:
		objectives.victory.connect(func() -> void: _end_sound(true))
		objectives.defeat.connect(func() -> void: _end_sound(false))
	objectives.name = "Objectives"
	add_child(objectives)
	if is_multiplayer:
		objectives.setup(self, [{"id": "pvp_tc", "text": "Destroy Opponent's Town Center", "type": "opponent_tc_destroyed", "goal": 1, "required": true, "jade": 0}])
		if is_multiplayer_host():
			objectives.victory.connect(func() -> void: net_emit_event({"ev": "match_over", "winner": TeamColors.PLAYER}))
			objectives.defeat.connect(func() -> void: net_emit_event({"ev": "match_over", "winner": TeamColors.ENEMY}))
	elif is_campaign() and not is_showcase:
		objectives.setup(self, launch_config.get("objectives", []), launch_config.get("defeat_conditions", []))
	else:
		objectives.setup(self)
	_build_move_marker()
	if is_showcase:
		fog.revealed = true
		raids.set_process(false)
		if enemy_ai != null:
			enemy_ai.set_process(false)
		objectives.set_process(false)
		set_process_unhandled_input(false)
		if _camera_rig != null:
			_camera_rig.set_process(false)
			_camera_rig.set_process_unhandled_input(false)
	elif not is_multiplayer and not is_campaign() and player_ai_enabled and _active_local_team == TeamColors.PLAYER:
		if fog != null:
			fog.revealed = true

	if _placement != null:
		_placement.setup(map_data, occupied_cells, local_resource_manager(), local_buildings_root(), _active_local_team)
		_placement.building_placed.connect(_on_building_placed)

	if _camera_rig != null:
		var ts := map_data.tile_size
		_camera_rig.bounds = Rect2(-ts * 0.5, -ts * 0.5, map_data.width * ts, map_data.height * ts)
		_camera_rig.jump_to(start_view())

	if not is_multiplayer and not is_showcase and not is_campaign() and objectives != null:
		if not objectives.victory.is_connected(_on_skirmish_victory_record_memory):
			objectives.victory.connect(_on_skirmish_victory_record_memory)
		if not objectives.defeat.is_connected(_on_skirmish_defeat_record_memory):
			objectives.defeat.connect(_on_skirmish_defeat_record_memory)
	if not is_multiplayer and not is_showcase and (enemy_ai != null or player_ai != null):
		_ensure_ai_logger()
	if is_campaign() and not is_showcase:
		campaign_director = RTSCampaignDirector.new()
		campaign_director.name = "CampaignDirector"
		add_child(campaign_director)
		campaign_director.setup(
			self,
			launch_config.get("mission_data", {}),
			str(launch_config.get("difficulty", "normal")),
			launch_config.get("difficulty_modifiers", {})
		)
	_rally_flag = RallyFlag.new()
	_world_root.add_child(_rally_flag)
	selection_changed.connect(func(_u: Array[RTSUnit], b: RTSBuilding) -> void:
		if b != null and is_instance_valid(b) and b.rally_point != null:
			_rally_flag.place(b.rally_point, false)
		else:
			_rally_flag.visible = false)
	_update_pop_count()
	_rebuild_unit_spatial_grid()
	if fog != null:
		fog._refresh()
	_record_timeline_sample()
	map_loaded.emit(map_data)
	if is_multiplayer and net_node != null:
		if is_multiplayer_host() and not net_node.is_connected("all_peers_ready", _on_host_all_peers_ready):
			net_node.connect("all_peers_ready", _on_host_all_peers_ready)
		net_node.call("bind_game", self)
		net_node.call("notify_game_scene_ready")
		_net_ready_for_events = true


func _exit_tree() -> void:
	_net_ready_for_events = false
	if is_multiplayer:
		var net_node := net()
		if net_node != null:
			if net_node.is_connected("all_peers_ready", _on_host_all_peers_ready):
				net_node.disconnect("all_peers_ready", _on_host_all_peers_ready)
			net_node.call("unbind_game", self)


func _on_host_all_peers_ready() -> void:
	if is_multiplayer_host():
		_send_unit_snapshot()
		_send_world_snapshot()


func _physics_process(_delta: float) -> void:
	if not is_multiplayer_client():
		_rebuild_unit_spatial_grid()


func _rebuild_unit_spatial_grid() -> void:
	_unit_grid.clear()
	for u in units:
		if is_instance_valid(u) and not u.dead and u.garrisoned == null:
			var k := Vector2i(floori(u.global_position.x / UNIT_GRID_CELL), floori(u.global_position.z / UNIT_GRID_CELL))
			var arr: Array = _unit_grid.get(k, [])
			arr.append(u)
			_unit_grid[k] = arr
	for eu in enemy_units:
		if is_instance_valid(eu) and not eu.dead and eu.garrisoned == null:
			var ek := Vector2i(floori(eu.global_position.x / UNIT_GRID_CELL), floori(eu.global_position.z / UNIT_GRID_CELL))
			var earr: Array = _unit_grid.get(ek, [])
			earr.append(eu)
			_unit_grid[ek] = earr


func nearby_units(pos: Vector3, radius: float) -> Array[RTSUnit]:
	var out: Array[RTSUnit] = []
	if _unit_grid.is_empty():
		_rebuild_unit_spatial_grid()
	var span := ceili(radius / UNIT_GRID_CELL)
	var cx := floori(pos.x / UNIT_GRID_CELL)
	var cz := floori(pos.z / UNIT_GRID_CELL)
	for dz in range(-span, span + 1):
		for dx in range(-span, span + 1):
			var bucket: Variant = _unit_grid.get(Vector2i(cx + dx, cz + dz), null)
			if bucket is Array:
				for u in (bucket as Array):
					out.append(u as RTSUnit)
	return out


func _apply_campaign_launch_statics() -> void:
	if launch_config.has("map_path"):
		map_path = str(launch_config["map_path"])
	if launch_config.has("player_settlement"):
		player_settlement = str(launch_config["player_settlement"])
	if launch_config.has("enemy_settlement"):
		enemy_settlement = str(launch_config["enemy_settlement"])
	if launch_config.has("player_sigil"):
		player_sigil = str(launch_config["player_sigil"])
	if launch_config.has("enemy_sigil"):
		enemy_sigil = str(launch_config["enemy_sigil"])
	if launch_config.has("player_color") and launch_config["player_color"] is Color:
		player_color = launch_config["player_color"]
	if launch_config.has("enemy_color") and launch_config["enemy_color"] is Color:
		enemy_color = launch_config["enemy_color"]
	if launch_config.has("enemy_style"):
		enemy_style_override = str(launch_config["enemy_style"])
	if launch_config.has("difficulty"):
		enemy_difficulty_override = str(launch_config["difficulty"])


func _apply_campaign_map_overrides() -> void:
	if map_data == null:
		return
	if launch_config.has("player_start_age"):
		map_data.start_age = clampi(int(launch_config["player_start_age"]), 1, 5)
	if launch_config.has("player_age_cap"):
		map_data.player_age_cap = clampi(int(launch_config["player_age_cap"]), 1, 5)
	if launch_config.has("enemy_age_cap"):
		map_data.enemy_age_cap = clampi(int(launch_config["enemy_age_cap"]), 1, 5)
	if launch_config.has("enemy_ai_mode") and not str(launch_config["enemy_ai_mode"]).is_empty():
		map_data.enemy_ai = str(launch_config["enemy_ai_mode"])
	if launch_config.has("enemy_style") and not str(launch_config["enemy_style"]).is_empty():
		map_data.enemy_style = str(launch_config["enemy_style"])
	if launch_config.has("difficulty") and not str(launch_config["difficulty"]).is_empty():
		map_data.enemy_difficulty = str(launch_config["difficulty"])


## Starting Resources match option (Skirmish and multiplayer; both sides get the same).
## "" or "standard" keeps the map's own stock.
const START_STOCK_PRESETS := {
	"high": {"food": 1000, "wood": 1000, "stone": 600, "gold": 600},
	"very_high": {"food": 3000, "wood": 3000, "stone": 2000, "gold": 2000, "jade": 200},
}


static func start_stock_preset(id: String) -> Dictionary:
	return START_STOCK_PRESETS.get(id, {})


func _apply_resource_stock(rm: ResourceManager, stock: Dictionary) -> void:
	if rm == null:
		return
	if stock.has("food"):
		rm.food = clampi(int(stock["food"]), 0, ResourceManager.MAX_RESOURCE)
	if stock.has("wood"):
		rm.wood = clampi(int(stock["wood"]), 0, ResourceManager.MAX_RESOURCE)
	if stock.has("stone"):
		rm.stone = clampi(int(stock["stone"]), 0, ResourceManager.MAX_RESOURCE)
	if stock.has("gold"):
		rm.gold = clampi(int(stock["gold"]), 0, ResourceManager.MAX_RESOURCE)
	if stock.has("jade"):
		rm.jade = clampi(int(stock["jade"]), 0, ResourceManager.MAX_RESOURCE)
	rm.resources_changed.emit()


func _add_stock_bonus(rm: ResourceManager, res_type: String, delta: int) -> void:
	if rm == null or delta == 0:
		return
	match res_type:
		"food": rm.food = clampi(rm.food + delta, 0, ResourceManager.MAX_RESOURCE)
		"wood": rm.wood = clampi(rm.wood + delta, 0, ResourceManager.MAX_RESOURCE)
		"stone": rm.stone = clampi(rm.stone + delta, 0, ResourceManager.MAX_RESOURCE)
		"gold": rm.gold = clampi(rm.gold + delta, 0, ResourceManager.MAX_RESOURCE)
		"jade": rm.jade = clampi(rm.jade + delta, 0, ResourceManager.MAX_RESOURCE)
	rm.resources_changed.emit()


## On auto_age maps every building matches its team's Town Center level: the highest finished
## TC of that team (falling back to the first level of the current Age if it has none).
func team_tc_level(team: int, rm = null) -> int:
	var best := 0
	for b in get_buildings():
		if is_instance_valid(b) and b.team == team and b.data.id == "TC" and not b.constructing:
			best = maxi(best, b.level)
	if best == 0 and rm != null:
		best = GameData.first_level(rm.current_age)
	return clampi(maxi(best, 1), 1, GameData.max_level())


func _promote_starting_player_age(p_age: int) -> void:
	var target_lv := GameData.first_level(p_age)
	for b in get_buildings():
		if is_instance_valid(b) and b.level < target_lv:
			b.apply_level(target_lv)
			if defenses != null and (defenses.is_wall(b) or defenses.is_gate(b) or b.data.id == "WT"):
				defenses.refresh_around(b)
	if upgrade_troop == "auto" and map_data.start_unit_tier <= 0:
		var promoted: Array[RTSUnit] = []
		for u in units:
			if is_instance_valid(u) and not u.dead and u.is_military() and u.tier < target_lv:
				promoted.append(u)
		for u in promoted:
			var pos := u.global_position
			var kind := u.unit_type
			units.erase(u)
			u.queue_free()
			spawn_troop(kind, target_lv, pos, TeamColors.PLAYER)


## Mission-authored extra player units (`player.preplaced_units`: [{kind, cell, tier?}]).
func _spawn_campaign_preplaced_player() -> void:
	for item in launch_config.get("player_preplaced_units", []):
		if not (item is Dictionary):
			continue
		var ud := item as Dictionary
		var cell_arr: Array = ud.get("cell", [])
		if cell_arr.size() < 2:
			continue
		var cell := Vector2i(int(cell_arr[0]), int(cell_arr[1]))
		if cell.x < 0 or cell.y < 0 or cell.x >= map_data.width or cell.y >= map_data.height:
			continue
		var elev := int(map_data.layers["elevation"][cell.y][cell.x]) if map_data.layers.has("elevation") else 0
		spawn_troop(str(ud.get("kind", "scout")), int(ud.get("tier", 1)), map_data.grid_to_world(cell, elev), TeamColors.PLAYER)


func _spawn_campaign_preplaced_enemy() -> void:
	var e_blds: Array = launch_config.get("enemy_preplaced_buildings", [])
	var e_age := int(launch_config.get("enemy_start_age", start_age))
	var target_lv := GameData.first_level(e_age)
	for item in e_blds:
		if not (item is Dictionary):
			continue
		var bd := item as Dictionary
		var bid := str(bd.get("id", ""))
		var cell_arr: Array = bd.get("cell", [])
		if bid.is_empty() or cell_arr.size() < 2:
			continue
		var cell := Vector2i(int(cell_arr[0]), int(cell_arr[1]))
		var turns := int(bd.get("turns", 0))
		var hp_ov := int(bd.get("hp", 0))
		var b := spawn_enemy_building(bid, cell, hp_ov, false, turns)
		if b != null:
			if target_lv > 1 and b.level < target_lv:
				b.apply_level(target_lv)
				if defenses != null and (defenses.is_wall(b) or defenses.is_gate(b) or b.data.id == "WT"):
					defenses.refresh_around(b)
			var tag := str(bd.get("tag", ""))
			if not tag.is_empty():
				b.set_meta("mission_tag", tag)
	var e_units: Array = launch_config.get("enemy_preplaced_units", [])
	for item in e_units:
		if not (item is Dictionary):
			continue
		var ud := item as Dictionary
		var kind := str(ud.get("kind", "infantry"))
		var cell_arr: Array = ud.get("cell", [])
		if cell_arr.size() < 2:
			continue
		var cell := Vector2i(int(cell_arr[0]), int(cell_arr[1]))
		var elev := 0
		if map_data.layers.has("elevation") and cell.y >= 0 and cell.y < map_data.height and cell.x >= 0 and cell.x < map_data.width:
			elev = int(map_data.layers["elevation"][cell.y][cell.x])
		var pos := map_data.grid_to_world(cell, elev)
		var tier := int(ud.get("tier", target_lv))
		var u := spawn_troop(kind, tier, pos, TeamColors.ENEMY)
		if u != null:
			if bool(ud.get("hold", false)):
				u.stance = "hold"
				u.set_meta("garrison_hold", true)


func _process(delta: float) -> void:
	_house_smoke_t -= delta
	if _house_smoke_t <= 0.0:
		_house_smoke_t = 1.0
		_update_house_smoke()
	var match_over := objectives != null and (objectives.won or objectives.lost)
	if is_multiplayer_client():
		if not match_over:
			match_elapsed += delta
		return
	for mk in _markets.values():
		(mk as RTSMarket).tick(delta)
	_jade_income_tick(delta)
	if not match_over:
		match_elapsed += delta
		_sample_tick += delta
		if _sample_tick >= 15.0:
			_sample_tick -= 15.0
			_record_timeline_sample()
	if not is_showcase and not jade_chests.is_empty():
		_chest_tick += delta
		if _chest_tick >= 0.2:
			_chest_tick = 0.0
			_check_jade_chests()
	if not is_showcase and auto_repair_enabled:
		_auto_repair_tick += delta
		if _auto_repair_tick >= AUTO_REPAIR_INTERVAL:
			_auto_repair_tick = 0.0
			_tick_auto_repair()
	if is_multiplayer_host():
		var n := net()
		if n != null and bool(n.get("both_ready")) and not bool(n.get("reconnect_active")):
			_unit_snap_t += delta
			if _unit_snap_t >= 0.05:
				_unit_snap_t = 0.0
				_send_unit_snapshot()
			_world_snap_t += delta
			if _world_snap_t >= 0.25:
				_world_snap_t = 0.0
				_send_world_snapshot()


## Match over (local view): music fades out, then a fanfare or lament and a soldier's line.
func _end_sound(won: bool) -> void:
	Sfx.stop_music()
	Sfx.ui("victory" if won else "defeat")
	get_tree().create_timer(1.2, true).timeout.connect(func() -> void:
		Sfx.team_voice(_active_local_team, "soldier", "victory" if won else "defeat"))


func _on_player_jade(_amt: int, pos: Vector3) -> void:
	_on_local_jade(pos, TeamColors.PLAYER)


func _on_enemy_jade(_amt: int, pos: Vector3) -> void:
	_on_local_jade(pos, TeamColors.ENEMY)


func _on_age_changed(age: int) -> void:
	if _active_local_team == TeamColors.PLAYER and age > 1:
		Sfx.ui("age_up")
	if not age_timestamps.has(age):
		age_timestamps[age] = match_elapsed


func _on_enemy_age_changed(age: int) -> void:
	if _active_local_team == TeamColors.ENEMY and age > 1:
		Sfx.ui("age_up")
	if not enemy_age_timestamps.has(age):
		enemy_age_timestamps[age] = match_elapsed


func _record_timeline_sample() -> void:
	var vils := 0
	var mil := 0
	for u in units:
		if is_instance_valid(u) and not u.dead:
			if u.unit_type == "villager":
				vils += 1
			else:
				mil += 1
	var total_res := 0
	if _resource_mgr != null:
		for k in ["food", "wood", "stone", "gold"]:
			total_res += int(_resource_mgr.gathered_total.get(k, 0))
	var e_vils := 0
	var e_mil := 0
	for eu in enemy_units:
		if is_instance_valid(eu) and not eu.dead:
			if eu.unit_type == "villager":
				e_vils += 1
			else:
				e_mil += 1
	var e_total_res := 0
	if _enemy_res_mgr != null:
		for k in ["food", "wood", "stone", "gold"]:
			e_total_res += int(_enemy_res_mgr.gathered_total.get(k, 0))
	timeline_history.append({
		"t": match_elapsed,
		"villagers": vils,
		"military": mil,
		"resources": total_res,
		"e_villagers": e_vils,
		"e_military": e_mil,
		"e_resources": e_total_res,
	})


## A map ping was placed (by this player or the other one): the HUD adds the minimap blip,
## the chat line and the sound.
signal ping_placed(pos: Vector3, kind: int, is_local: bool)
const PING_COOLDOWN_MS := 700
var _last_ping_ms := -100000


func _unhandled_input(event: InputEvent) -> void:
	if _placement != null and _placement.is_placing:
		return
	# Alt+click: ping the map (Shift: attack here, Ctrl: defend here) for the other player.
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and event.alt_pressed:
		var hit: Variant = _raycast_ground(event.position)
		if hit != null and Time.get_ticks_msec() - _last_ping_ms >= PING_COOLDOWN_MS:
			_last_ping_ms = Time.get_ticks_msec()
			var kind := PingMarker.Kind.ATTACK if event.shift_pressed else PingMarker.Kind.DEFEND if event.ctrl_pressed else PingMarker.Kind.LOOK
			place_ping(hit, kind, true)
			var n := RTSGame.net()
			if n != null:
				n.send_map_ping(hit, kind)
		get_viewport().set_input_as_handled()
		return

	if attack_move_armed:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			attack_move_armed = false
			get_viewport().set_input_as_handled()
			return
		elif event is InputEventMouseButton and event.pressed:
			if event.button_index == MOUSE_BUTTON_LEFT:
				var mine := selected_units.filter(func(u: RTSUnit) -> bool: return is_instance_valid(u) and not u.dead and u.team == _active_local_team)
				var foe: Node3D = _raycast_layer(event.position, 2) as RTSUnit
				if foe != null and (foe as RTSUnit).team == _active_local_team:
					foe = null
				if foe == null:
					var fb := _raycast_layer(event.position, 8) as RTSBuilding
					if fb != null and fb.team != _active_local_team:
						foe = fb
				if foe != null and not mine.is_empty():
					attack_move_armed = false
					cmd_attack(mine, foe)
					_show_move_marker(foe.global_position, OrderMarker.Kind.ATTACK, 2.6 if foe is RTSUnit else 3.0)
				else:
					var gp: Variant = _raycast_ground(event.position)
					if gp != null:
						issue_attack_move_to(gp)
					else:
						attack_move_armed = false
				get_viewport().set_input_as_handled()
				return
			elif event.button_index == MOUSE_BUTTON_RIGHT:
				attack_move_armed = false
				get_viewport().set_input_as_handled()
				return

	if attack_ground_armed:
		if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
			attack_ground_armed = false
			get_viewport().set_input_as_handled()
			return
		elif event is InputEventMouseButton and event.pressed:
			if event.button_index == MOUSE_BUTTON_LEFT:
				var gp_g: Variant = _raycast_ground(event.position)
				if gp_g != null:
					issue_attack_ground_to(gp_g)
				else:
					attack_ground_armed = false
				get_viewport().set_input_as_handled()
				return
			elif event.button_index == MOUSE_BUTTON_RIGHT:
				attack_ground_armed = false
				get_viewport().set_input_as_handled()
				return

	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_A and event.ctrl_pressed:
			select_all()
			return
		elif event.keycode == KEY_ESCAPE:
			clear_selection()
			return
		elif event.keycode == KEY_X:
			stop_selected_units()
			return
		elif event.keycode == KEY_V:
			cycle_stance()
			return
		elif event.keycode == KEY_DELETE and not selected_units.is_empty():
			var own_sel := selected_units.filter(func(u: RTSUnit) -> bool: return is_instance_valid(u) and not u.dead and u.team == _active_local_team)
			if not own_sel.is_empty():
				cmd_kill_units(own_sel)
			return

	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed and event.double_click:
				is_box_selecting = false
				var hit_u := _raycast_layer(event.position, 2) as RTSUnit
				if hit_u != null and hit_u.team == _active_local_team:
					select_by_name(hit_u.display_name, event.shift_pressed)
			elif event.pressed:
				is_box_selecting = true
				box_start = event.position
				box_end = event.position
			elif is_box_selecting:
				is_box_selecting = false
				_finish_left_selection(event.shift_pressed)
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				_right_press_pos = event.position
			elif event.position.distance_to(_right_press_pos) < 6.0:
				_issue_right_action(event.position)
	elif event is InputEventMouseMotion and is_box_selecting:
		box_end = event.position


func select_all() -> void:
	_clear_building_selection()
	for su in selected_units:
		if is_instance_valid(su):
			su.is_selected = false
	selected_units.clear()
	for u in local_units():
		if u.unit_type == "villager":
			u.is_selected = false
			continue
		u.is_selected = true
		selected_units.append(u)
	selection_changed.emit(selected_units, selected_building)


func select_by_name(p_name: String, additive: bool = false) -> void:
	_clear_building_selection()
	if not additive:
		for su in selected_units:
			if is_instance_valid(su):
				su.is_selected = false
		for u in local_units():
			u.is_selected = false
		selected_units.clear()
	for u in local_units():
		if u.display_name == p_name:
			u.is_selected = true
			if not selected_units.has(u):
				selected_units.append(u)
	selection_changed.emit(selected_units, selected_building)


func clear_selection() -> void:
	attack_move_armed = false
	attack_ground_armed = false
	for su in selected_units:
		if is_instance_valid(su):
			su.is_selected = false
	for u in local_units():
		u.is_selected = false
	selected_units.clear()
	_clear_building_selection()
	selection_changed.emit(selected_units, selected_building)


func select_units(list: Array[RTSUnit]) -> void:
	attack_move_armed = false
	attack_ground_armed = false
	_clear_building_selection()
	for su in selected_units:
		if is_instance_valid(su):
			su.is_selected = false
	for u in local_units():
		u.is_selected = false
	selected_units.clear()
	for u in list:
		if is_instance_valid(u):
			u.is_selected = true
			selected_units.append(u)
	if not selected_units.is_empty() and selected_units[0].team == _active_local_team:
		Sfx.unit_voice(selected_units[0], "select")
	selection_changed.emit(selected_units, selected_building)


func select_building(b: RTSBuilding) -> void:
	attack_move_armed = false
	attack_ground_armed = false
	for su in selected_units:
		if is_instance_valid(su):
			su.is_selected = false
	for u in local_units():
		u.is_selected = false
	selected_units.clear()
	_clear_building_selection()
	if b != null:
		selected_building = b
		b.is_selected = true
	selection_changed.emit(selected_units, selected_building)


func get_buildings() -> Array[RTSBuilding]:
	var out: Array[RTSBuilding] = []
	if _buildings_root == null:
		return out
	for c in _buildings_root.get_children():
		if c is RTSBuilding and (c as RTSBuilding).data != null and not (c as RTSBuilding).demolishing:
			out.append(c)
	return out


var _markets: Dictionary = {}  # team -> RTSMarket (per-team prices)


func market_for(team: int) -> RTSMarket:
	if not _markets.has(team):
		var mk := RTSMarket.new()
		mk.owner_rm = res_mgr_for(team)
		_markets[team] = mk
	return _markets[team]


var _jade_t: float = 0.0
var _jade_frac: Dictionary = {}  # team -> fractional Jade not yet paid


## jade_income research (Market): Jade per minute while the team has a finished Market.
func _jade_income_tick(delta: float) -> void:
	_jade_t += delta
	if _jade_t < 1.0:
		return
	var dt := _jade_t
	_jade_t = 0.0
	for team in [TeamColors.PLAYER, TeamColors.ENEMY]:
		var rm := res_mgr_for(team)
		if rm == null:
			continue
		var per_min := rm.effect_add("jade_income", "per_min")
		if per_min <= 0.0 or not has_finished_market(team):
			continue
		var acc := float(_jade_frac.get(team, 0.0)) + per_min * dt / 60.0
		var whole := floori(acc)
		_jade_frac[team] = acc - whole
		if whole > 0:
			rm.jade = mini(ResourceManager.MAX_RESOURCE, rm.jade + whole)
			rm.resources_changed.emit()


func has_finished_market(team: int) -> bool:
	for b in get_buildings_for(team):
		if is_instance_valid(b) and b.data != null and b.data.id == "MK" and not b.constructing and not b.demolishing:
			return true
	return false


## One Market trade for `team`: op is "buy", "sell" or "exchange" (res -> res2).
## Returns "" on success, otherwise why not. Same rules for players and the AI.
func market_trade(team: int, op: String, res: String, res2: String = "") -> String:
	if not has_finished_market(team):
		return "Needs a finished Market"
	var rm := res_mgr_for(team)
	if rm == null:
		return "No economy"
	var mk := market_for(team)
	match op:
		"buy": return mk.buy(rm, res)
		"sell": return mk.sell(rm, res)
		"exchange": return mk.exchange(rm, res, res2)
	return "Unknown trade"


func res_mgr_for(team: int) -> ResourceManager:
	return _resource_mgr if team == TeamColors.PLAYER else _enemy_res_mgr


func enemy_resource_manager() -> ResourceManager:
	return _enemy_res_mgr


func get_buildings_for(team: int) -> Array[RTSBuilding]:
	return get_buildings() if team == TeamColors.PLAYER else get_enemy_buildings()


func units_for(team: int) -> Array[RTSUnit]:
	return units if team == TeamColors.PLAYER else enemy_units


func local_team_id() -> int:
	return _active_local_team


func is_multiplayer_match() -> bool:
	var n := net()
	return is_multiplayer and n != null and bool(n.call("is_multiplayer"))


func is_multiplayer_host() -> bool:
	var n := net()
	return is_multiplayer and n != null and bool(n.call("is_multiplayer")) and bool(n.call("is_host"))


func is_multiplayer_client() -> bool:
	var n := net()
	return is_multiplayer and n != null and bool(n.call("is_multiplayer")) and bool(n.call("is_client"))


func net_emit_event(ev: Dictionary) -> void:
	if _net_ready_for_events and is_multiplayer_host():
		var n := net()
		if n != null:
			n.call("send_state_event", ev)


func net_emit_fx(fx: Dictionary) -> void:
	if _net_ready_for_events and is_multiplayer_host():
		var n := net()
		if n != null:
			n.call("send_fx_event", fx)


func mark_resource_dirty(r: RTSResourceNode) -> void:
	if r != null and r.net_id > 0:
		_dirty_res_ids[r.net_id] = true


func _register_resource(r: RTSResourceNode, forced_id: int = 0) -> void:
	if r == null:
		return
	var nid := forced_id
	if nid <= 0:
		_next_res_net_id += 1
		nid = _next_res_net_id
	else:
		_next_res_net_id = maxi(_next_res_net_id, nid)
	r.net_id = nid
	_resources_by_net_id[nid] = r


func _register_building(b: RTSBuilding, forced_id: int = 0) -> void:
	if b == null:
		return
	var nid := forced_id
	if nid <= 0:
		var t := b.team if (b.team == TeamColors.PLAYER or b.team == TeamColors.ENEMY) else TeamColors.PLAYER
		var cur := int(_next_bld_net_id.get(t, 10000)) + 1
		_next_bld_net_id[t] = cur
		nid = cur
	else:
		var t2 := b.team if (b.team == TeamColors.PLAYER or b.team == TeamColors.ENEMY) else TeamColors.PLAYER
		_next_bld_net_id[t2] = maxi(int(_next_bld_net_id.get(t2, 10000)), nid)
	b.net_id = nid
	_buildings_by_net_id[nid] = b


func _register_unit(u: RTSUnit, forced_id: int = 0) -> void:
	if u == null:
		return
	var nid := forced_id
	if nid <= 0:
		var t := u.team if (u.team == TeamColors.PLAYER or u.team == TeamColors.ENEMY) else TeamColors.PLAYER
		var cur := int(_next_unit_net_id.get(t, 30000)) + 1
		_next_unit_net_id[t] = cur
		nid = cur
	else:
		var t2 := u.team if (u.team == TeamColors.PLAYER or u.team == TeamColors.ENEMY) else TeamColors.PLAYER
		_next_unit_net_id[t2] = maxi(int(_next_unit_net_id.get(t2, 30000)), nid)
	u.net_id = nid
	_units_by_net_id[nid] = u


func unit_by_net_id(nid: int) -> RTSUnit:
	var u: Variant = _units_by_net_id.get(nid, null)
	return u as RTSUnit if (u is RTSUnit and is_instance_valid(u)) else null


func building_by_net_id(nid: int) -> RTSBuilding:
	var b: Variant = _buildings_by_net_id.get(nid, null)
	return b as RTSBuilding if (b is RTSBuilding and is_instance_valid(b)) else null


func resource_by_net_id(nid: int) -> RTSResourceNode:
	var r: Variant = _resources_by_net_id.get(nid, null)
	return r as RTSResourceNode if (r is RTSResourceNode and is_instance_valid(r)) else null


func _unit_ids(list: Array) -> Array[int]:
	var ids: Array[int] = []
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead and u.net_id > 0:
			ids.append(u.net_id)
	return ids


func foe_team_of(team: int) -> int:
	return TeamColors.foe_of(team)


func remote_team_id() -> int:
	return TeamColors.foe_of(_active_local_team)


func local_resource_manager() -> ResourceManager:
	return res_mgr_for(_active_local_team)


func local_units() -> Array[RTSUnit]:
	return units_for(_active_local_team)


func local_buildings() -> Array[RTSBuilding]:
	return get_buildings_for(_active_local_team)


func foe_units_for_local() -> Array[RTSUnit]:
	return units_for(remote_team_id())


func foe_buildings_for_local() -> Array[RTSBuilding]:
	return get_buildings_for(remote_team_id())


func local_buildings_root() -> Node3D:
	return _buildings_root if _active_local_team == TeamColors.PLAYER else _enemy_root


func local_settlement() -> String:
	return team_settlement(_active_local_team)


func local_sigil() -> String:
	return team_sigil(_active_local_team)


func local_color() -> Color:
	return team_color(_active_local_team)


func is_side2_human() -> bool:
	return not is_showcase and not is_campaign() and (_active_local_team == TeamColors.ENEMY or side2_is_human)


func commander_for(team: int) -> Node:
	return player_ai if team == TeamColors.PLAYER else enemy_ai


func units_created_for(team: int) -> Dictionary:
	return units_created if team == TeamColors.PLAYER else enemy_units_created


func units_lost_for(team: int) -> Dictionary:
	return units_lost if team == TeamColors.PLAYER else enemy_units_lost


func age_timestamps_for(team: int) -> Dictionary:
	return age_timestamps if team == TeamColors.PLAYER else enemy_age_timestamps


func remaining_stronghold_buildings_for(team: int) -> int:
	var n := 0
	for b in get_buildings_for(team):
		if is_instance_valid(b) and not b.demolishing and b.data != null and b.data.id in ["TC", "BA", "SB", "AR", "SG"]:
			n += 1
	return n


func clear_trees_around(cell: Vector2i, fp: Vector2i, pad: int) -> void:
	if map_data == null:
		return
	var ts := map_data.tile_size
	var r := Rect2(Vector2(cell - Vector2i(pad, pad)) * ts - Vector2.ONE * 0.6, Vector2(fp + Vector2i(pad * 2, pad * 2)) * ts + Vector2.ONE * 1.2)
	for n in resource_nodes.duplicate():
		if is_instance_valid(n) and n.resource_type == "wood":
			if r.has_point(Vector2(n.global_position.x, n.global_position.z)):
				if n.batch != null and n.batch_index >= 0:
					n.batch.hide_instance(n.batch_index)
				if n.net_id != 0 and _resources_by_net_id.get(n.net_id) == n:
					_resources_by_net_id.erase(n.net_id)
				resource_nodes.erase(n)
				minimap_resource_nodes.erase(n)
				n.queue_free()


func pick_side2_start_tc_cell(team: int = TeamColors.ENEMY) -> Vector2i:
	if map_data == null:
		return Vector2i(-1, -1)
	var md := map_data
	var ts := md.tile_size
	var map_center := Vector3(md.width * ts * 0.5, 0.0, md.height * ts * 0.5)
	var p_home := map_center
	var opp := foe_team_of(team)
	var opp_blds := get_buildings_for(opp)
	var found_tc := false
	for b in opp_blds:
		if is_instance_valid(b) and not b.demolishing and b.data != null and b.data.id == "TC":
			p_home = b.global_position
			found_tc = true
			break
	if not found_tc and not opp_blds.is_empty() and is_instance_valid(opp_blds[0]):
		p_home = opp_blds[0].global_position

	var mirror := map_center * 2.0 - p_home
	var cands: Array[Dictionary] = []
	for y in range(2, md.height - 5, 2):
		for x in range(2, md.width - 5, 2):
			var c := Vector2i(x, y)
			if not can_place_building_for("TC", c, Vector2i(3, 3), team):
				continue
			var wp := Vector3((float(x) + 1.0) * ts, 0.0, (float(y) + 1.0) * ts)
			var dist_p := wp.distance_to(p_home)
			if dist_p < minf(float(md.width), float(md.height)) * ts * 0.35:
				continue
			var near_wood := 0
			var near_mine := 0
			for n in resource_nodes:
				if not is_instance_valid(n) or n.amount_remaining <= 0:
					continue
				var dn := n.global_position.distance_to(wp)
				if dn <= 14.0 * ts:
					if n.resource_type == "wood":
						near_wood += 1
					elif n.resource_type in ["stone", "gold"]:
						near_mine += 1
			var score := wp.distance_to(mirror) * 0.8 - dist_p * 0.45 - float(mini(near_wood, 8)) * 4.0 - float(mini(near_mine, 4)) * 6.0
			cands.append({"cell": c, "wp": wp, "score": score})

	cands.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) < float(b["score"]))
	for cand in cands:
		if not find_path(cand["wp"], p_home, team).is_empty():
			return cand["cell"]
	return cands[0]["cell"] if not cands.is_empty() else Vector2i(-1, -1)


func spawn_side2_starting_base(auto_scout_starter: bool = false) -> RTSBuilding:
	if map_data == null or _enemy_res_mgr == null:
		return null
	var existing_b := get_buildings_for(TeamColors.ENEMY)
	if not existing_b.is_empty():
		var anchor: RTSBuilding = existing_b[0]
		for eb in existing_b:
			if eb.data != null and eb.data.id == "TC":
				anchor = eb
				break
		return anchor
	var cell := map_data.enemy_start
	if cell.x < 0 or not can_place_building_for("TC", cell, Vector2i(3, 3), TeamColors.ENEMY):
		cell = pick_side2_start_tc_cell(TeamColors.ENEMY)
	if cell.x < 0:
		push_warning("RTSGame: no valid Side 2 TC start cell found")
		return null
	clear_trees_around(cell, Vector2i(3, 3), 1)
	_enemy_res_mgr.pop_cap = 0
	var tc := spawn_building_for("TC", cell, 0, false, 0, TeamColors.ENEMY)
	if tc == null:
		return null
	if map_data.start_age > 1:
		var target_lv := GameData.first_level(map_data.start_age)
		if tc.level < target_lv:
			tc.apply_level(target_lv)
	if map_data.start_pop_cap > 0:
		_enemy_res_mgr.pop_cap = maxi(_enemy_res_mgr.pop_cap, map_data.start_pop_cap)
	_enemy_res_mgr.pop_cap = maxi(_enemy_res_mgr.pop_cap, 10)
	var home_pos := tc.global_position
	if is_multiplayer:
		var ring_slots: Array[Vector3] = [
			Vector3(-4.0, 0, 2.5), Vector3(0.0, 0, 4.2), Vector3(4.0, 0, 2.5),
			Vector3(-4.0, 0, -2.5), Vector3(0.0, 0, -4.5), Vector3(4.0, 0, -2.5),
			Vector3(-5.5, 0, 0.0), Vector3(5.5, 0, 0.0),
		]
		var kinds_to_spawn: Array[String] = []
		var tiers_to_spawn: Array[int] = []
		for u1 in units:
			if is_instance_valid(u1) and not u1.dead:
				kinds_to_spawn.append(u1.unit_type)
				tiers_to_spawn.append(u1.tier)
		if kinds_to_spawn.is_empty():
			kinds_to_spawn = ["villager", "villager", "villager"]
			tiers_to_spawn = [1, 1, 1]
		for idx in range(kinds_to_spawn.size()):
			var k := kinds_to_spawn[idx]
			var off: Vector3 = ring_slots[idx % ring_slots.size()]
			if idx >= ring_slots.size():
				off += Vector3(float(idx / ring_slots.size()) * 1.4, 0.0, 0.0)
			spawn_troop(k, tiers_to_spawn[idx], home_pos + off, TeamColors.ENEMY)
	else:
		var ring: Array[Vector3] = [Vector3(-4.0, 0, 2.5), Vector3(0.0, 0, 4.2), Vector3(4.0, 0, 2.5)]
		for off: Vector3 in ring:
			var v := spawn_troop("villager", 1, home_pos + off, TeamColors.ENEMY)
			if v != null:
				v.display_name = "Villager"
		var sc := spawn_troop("scout", 1, home_pos + Vector3(0.0, 0.0, -4.5), TeamColors.ENEMY)
		if sc != null:
			sc.display_name = "Scout"
			if auto_scout_starter:
				sc.set_auto_scout(true)
	_update_pop_count_for(TeamColors.ENEMY)
	return tc


# ------------------------------------------------------- building commands ----
# The selection panel calls these; each returns "" on success or a reason for the toast.



func queued_pop(team: int = TeamColors.PLAYER) -> int:
	var n := 0
	for b in get_buildings_for(team):
		for j in b.queue:
			if j["type"] == "train":
				n += int(GameData.unit(str(j["id"])).get("pop", 1))
	return n


func queue_train(b: RTSBuilding, kind: String) -> String:
	if b.constructing:
		return "Under construction"
	var rm := res_mgr_for(b.team)
	var u := GameData.unit(kind)
	var cost := GameData.int_cost(u.get("cost", {}))
	if b.queue.size() >= RTSBuilding.MAX_QUEUE:
		return "Queue is full"
	if pop_count(b.team) + queued_pop(b.team) + int(u.get("pop", 1)) > rm.pop_cap:
		return "Population limit reached — build Houses"
	if not rm.spend(cost):
		return "Not enough resources"
	var t_train := float(u.get("train_time", 10)) / maxf(rm.training_mult(b.data.id), 0.1)
	b.enqueue({"type": "train", "id": kind, "time": t_train, "cost": cost})
	return ""


func queue_research(b: RTSBuilding, tech_id: String) -> String:
	if b.constructing:
		return "Under construction"
	var rm := res_mgr_for(b.team)
	var t := GameData.tech(tech_id)
	if rm.researched.has(tech_id):
		return "Already researched"
	var elsewhere := research_queued_at(tech_id, b.team)
	if elsewhere != null:
		return "In progress" if elsewhere == b else "In progress at %s" % elsewhere.data.display_name
	var why := research_block(b, tech_id)
	if not why.is_empty():
		return why
	if b.queue.size() >= RTSBuilding.MAX_QUEUE:
		return "Queue is full"
	var cost := GameData.int_cost(t.get("cost", {}))
	if not rm.spend(cost):
		return "Not enough resources"
	b.enqueue({"type": "research", "id": tech_id, "time": float(t.get("time", 30)), "cost": cost})
	return ""


## The building currently researching this item (one item at a time, empire-wide), or null.
func research_queued_at(tech_id: String, team: int = TeamColors.PLAYER) -> RTSBuilding:
	for b in get_buildings_for(team):
		if b.has_queued("research", tech_id):
			return b
	return null


## Why a research item cannot start yet (Age, building level, prerequisite research), or "".
func research_block(b: RTSBuilding, tech_id: String) -> String:
	var rm := res_mgr_for(b.team)
	var t := GameData.tech(tech_id)
	if rm.current_age < int(t.get("age", 1)):
		return "Requires Age %s" % ["I", "II", "III", "IV", "V"][int(t.get("age", 1)) - 1]
	var lv := int(t.get("requires", {}).get("levels", {}).get(b.data.id, 1))
	if b.level < lv:
		return "Requires %s Level %d" % [b.data.display_name, lv]
	for r in t.get("requires", {}).get("research", []):
		if not rm.researched.has(str(r)):
			return "Requires %s" % str(GameData.tech(str(r)).get("name", r))
	return ""


## Why the building cannot be upgraded right now, or "".
func upgrade_block(b: RTSBuilding) -> String:
	var rm := res_mgr_for(b.team)
	var to := b.level + 1
	if b.constructing:
		return "Under construction"
	if b.has_queued("upgrade"):
		return "Already upgrading"
	if to > GameData.max_level():
		return "Maximum level"
	if b.data.id == "TC":
		var cap_age := player_age_cap if b.team == TeamColors.PLAYER else (map_data.enemy_age_cap if map_data != null else 5)
		if GameData.age_of_level(to) > cap_age:
			return "Maximum Age (%s) reached for this mission" % ["I", "II", "III", "IV", "V"][clampi(cap_age - 1, 0, 4)]
	if upgrade_mode == "auto_age" and b.data.id != "TC":
		return "Upgrades automatically with the Town Center"
	if b.data.id != "TC" and to > GameData.first_level(rm.current_age + 1) - 1:
		return "Advance the Age at the Town Center first"
	return ""


func queue_upgrade(b: RTSBuilding) -> String:
	var rm := res_mgr_for(b.team)
	var why := upgrade_block(b)
	if not why.is_empty():
		return why
	if b.queue.size() >= RTSBuilding.MAX_QUEUE:
		return "Queue is full"
	var to := b.level + 1
	var cost := GameData.upgrade_cost(b.data.id, to)
	if not rm.spend(cost):
		return "Not enough resources"
	b.enqueue({"type": "upgrade", "id": str(to), "time": GameData.upgrade_time(b.data.id, to), "cost": cost})
	return ""


func repair_cost(b: RTSBuilding) -> Dictionary:
	var missing := 1.0 - float(b.hp) / float(maxi(b.max_hp, 1))
	var out := {}
	for k in b.data.cost.keys():
		out[k] = int(ceil(float(b.data.cost[k]) * 0.2 * missing))
	return out


func queue_repair(b: RTSBuilding) -> String:
	if b.demolishing:
		return "Building is being demolished"
	if b.constructing:
		return "Under construction"
	if b.hp >= b.max_hp:
		return "Already at full health"
	if b.has_queued("repair"):
		return "Already repairing"
	if b.queue.size() >= RTSBuilding.MAX_QUEUE:
		return "Queue is full"
	var cost := repair_cost(b)
	if not res_mgr_for(b.team).spend(cost):
		return "Not enough resources"
	b.enqueue({"type": "repair", "id": "", "time": 10.0, "cost": cost})
	return ""


func set_auto_repair(enabled: bool) -> void:
	auto_repair_enabled = enabled
	if enabled:
		_auto_repair_tick = AUTO_REPAIR_INTERVAL
	auto_repair_changed.emit(auto_repair_enabled)


func toggle_auto_repair() -> bool:
	set_auto_repair(not auto_repair_enabled)
	return auto_repair_enabled


func damaged_player_buildings_count() -> int:
	var n := 0
	for b in local_buildings():
		if is_instance_valid(b) and not b.constructing and not b.demolishing and b.hp < b.max_hp and not b.has_queued("repair"):
			n += 1
	return n


func _tick_auto_repair() -> void:
	if is_multiplayer_match():
		var n := net()
		if n != null and not bool(n.get("both_ready")):
			return
	var lt := local_team_id()
	if (lt == TeamColors.PLAYER and RTSGame.player_ai_enabled) or (lt == TeamColors.ENEMY and enemy_ai != null):
		return
	var rm := res_mgr_for(lt)
	if rm == null:
		return
	var candidates: Array[RTSBuilding] = []
	for b in get_buildings_for(lt):
		if not is_instance_valid(b) or b.constructing or b.demolishing or not b.auto_repair:
			continue
		if b.hp >= b.max_hp or not b.queue.is_empty():
			continue
		if b.time_since_damaged < AUTO_REPAIR_COMBAT_DELAY:
			continue
		candidates.append(b)
	if candidates.is_empty():
		return
	candidates.sort_custom(func(a: RTSBuilding, b: RTSBuilding) -> bool:
		var pa := 0 if a.data.id == "TC" else (1 if a.data.category == "Defense" else 2)
		var pb := 0 if b.data.id == "TC" else (1 if b.data.category == "Defense" else 2)
		if pa != pb:
			return pa < pb
		return float(a.hp) / float(maxi(a.max_hp, 1)) < float(b.hp) / float(maxi(b.max_hp, 1)))
	for b in candidates:
		if rm.can_afford(repair_cost(b)):
			cmd_queue_repair(b)


func cancel_job(b: RTSBuilding, index: int) -> void:
	var j := b.cancel(index)
	if not j.is_empty():
		res_mgr_for(b.team).refund(j.get("cost", {}))


## The building definition a team builds for `id` (its settlement's models).
func catalog_def(id: String, team: int) -> BuildingData:
	return _catalog_by_id.get(id) if team == TeamColors.PLAYER else _enemy_catalog_by_id.get(id, _catalog_by_id.get(id))


## Takes a standing building off the map (units out, pop cap, footprint, network id) and
## returns what it was: {"id", "level", "hp_frac", "auto_repair"}.
func _lift_building(b: RTSBuilding) -> Dictionary:
	eject_units(b)
	var rec := {"id": b.data.id, "level": b.level, "hp_frac": float(b.hp) / float(maxi(b.max_hp, 1)), "auto_repair": b.auto_repair}
	var rm := res_mgr_for(b.team)
	if rm != null and rm.pop_of(b.data) > 0:
		rm.add_pop_cap(-rm.pop_of(b.data))
	var was_sel := selected_building == b
	var bid := b.net_id
	if bid != 0 and _buildings_by_net_id.get(bid) == b:
		_buildings_by_net_id.erase(bid)
	if b.farm != null:
		_release_farmers(b)
	_free_footprint(b)
	_release_footprint_path(b)
	if was_sel:
		selected_building = null
	b.demolishing = true
	b.collision_layer = 0
	b.queue_free()
	defenses.refresh_around(b)
	if bid > 0:
		net_emit_event({"ev": "bld_destroy", "bid": bid, "instant": true})
	return rec


## A standing building re-sited: lifted, then put down at `cell` as a site that rebuilds itself
## over MOVE_TIME and comes back at its old level and HP share.
func _relocate_building(b: RTSBuilding, cell: Vector2i, turns: int, forced_net_id: int) -> RTSBuilding:
	var id := b.data.id
	var team := b.team
	var was_sel := selected_building == b
	var rec := _lift_building(b)
	var site := spawn_building_for(id, cell, 0, true, turns, team, forced_net_id)
	if site == null:
		push_error("move: %s could not be put down again" % id)
		return null
	site.self_build_time = MOVE_TIME
	site.move_restore = rec
	_update_pop_count()
	if was_sel and team == _active_local_team:
		selected_building = site
		site.is_selected = true
		selection_changed.emit(selected_units, selected_building)
	return site


## Construction progress up to which a site can still be moved (no work done yet).
const MOVE_SITE_MAX_PROGRESS := 0.001


## Any building but a wall or gate can be moved, in every settlement: a foundation nobody has
## worked on yet is simply put down elsewhere (full refund, pay again); a standing building is
## taken down and rebuilds itself at the new spot over MOVE_TIME, keeping its level and HP share.
func can_move_site(b: RTSBuilding) -> bool:
	if b == null or not is_instance_valid(b) or b.data == null or b.demolishing or b.self_build_time > 0.0:
		return false
	var bd := GameData.building(b.data.id)
	if bd.get("wall", false) or bd.get("gate", false):
		return false
	return not b.constructing or b.build_progress <= MOVE_SITE_MAX_PROGRESS


## Seconds a moved standing building takes to rebuild itself at its new spot.
const MOVE_TIME := 10.0


## Moves an unstarted foundation to `cell` / `turns`: the old site is removed with a full refund,
## the new one paid for and placed, and the villagers that were on their way follow it. Nothing
## changes (returns null) when the new spot is not valid; the old footprint counts as free.
func move_site(b: RTSBuilding, cell: Vector2i, turns: int, forced_net_id: int = 0) -> RTSBuilding:
	if not can_move_site(b):
		return null
	var id := b.data.id
	var team := b.team
	var rm := res_mgr_for(team)
	if rm == null:
		return null
	var fp := Vector2i(b.data.footprint.y, b.data.footprint.x) if turns % 2 == 1 else b.data.footprint
	# Check the new spot with the old site out of the way (its tiles, its cap slot, its spacing).
	b.demolishing = true
	var ok := can_place_building_for(id, cell, fp, team, b)
	b.demolishing = false
	if not ok:
		return null
	if not b.constructing:
		return _relocate_building(b, cell, turns, forced_net_id)
	var builders: Array[RTSUnit] = []
	for u in units_for(team):
		if is_instance_valid(u) and not u.dead and u._build_target == b:
			builders.append(u)
	var was_sel := selected_building == b
	_remove_unbuilt_site(b)
	var placed := place_building_for(id, cell, turns, team, forced_net_id)
	if placed == null:
		return null
	for u in builders:
		if is_instance_valid(u) and not u.dead:
			u.build(placed)
	if was_sel:
		selected_building = placed
		placed.is_selected = true
		selection_changed.emit(selected_units, selected_building)
	return placed


## Takes an unstarted site off the map at once: refunds what was not built, no collapse and no
## building_destroyed notice (it is being moved, not lost).
func _remove_unbuilt_site(b: RTSBuilding) -> void:
	var rm := res_mgr_for(b.team)
	if rm != null:
		var refund := {}
		for k in b.data.cost.keys():
			refund[k] = int(float(b.data.cost[k]) * (1.0 - b.build_progress))
		rm.refund(refund)
	var bid := b.net_id
	if bid != 0 and _buildings_by_net_id.get(bid) == b:
		_buildings_by_net_id.erase(bid)
	_free_footprint(b)
	_release_footprint_path(b)
	if selected_building == b:
		selected_building = null
	b.demolishing = true
	b.collision_layer = 0
	b.queue_free()
	defenses.refresh_around(b)
	if bid > 0:
		net_emit_event({"ev": "bld_destroy", "bid": bid, "instant": true})


func demolish(b: RTSBuilding) -> void:
	eject_units(b)
	for i in range(b.queue.size() - 1, -1, -1):
		cancel_job(b, i)
	var rm := res_mgr_for(b.team)
	if b.constructing:
		# Cancelling a site refunds the share of the cost not yet built.
		var refund := {}
		for k in b.data.cost.keys():
			refund[k] = int(float(b.data.cost[k]) * (1.0 - b.build_progress))
		if rm != null:
			rm.refund(refund)
	else:
		# Finished buildings return a share of their build cost (data/buildings.json "demolish_refund").
		var share := float(GameData.buildings_file().get("demolish_refund", 0.2))
		var back := {}
		for k in b.data.cost.keys():
			back[k] = int(float(b.data.cost[k]) * share)
		if rm != null:
			rm.refund(back)
	if b.net_id != 0 and _buildings_by_net_id.get(b.net_id) == b:
		_buildings_by_net_id.erase(b.net_id)
	var dem_bid := b.net_id
	if b.farm != null and b.farm.field != null and b.farm.field.net_id != 0 and _resources_by_net_id.get(b.farm.field.net_id) == b.farm.field:
		_resources_by_net_id.erase(b.farm.field.net_id)
	_free_footprint(b)
	_release_farmers(b)
	if rm != null and rm.pop_of(b.data) > 0 and not b.constructing:
		rm.add_pop_cap(-rm.pop_of(b.data))
	var was_sel := (selected_building == b)
	if was_sel:
		selected_building = null
	_release_footprint_path(b)  # passable at once, not after the collapse animation
	b.collapse()
	defenses.refresh_around(b)
	if dem_bid > 0:
		net_emit_event({"ev": "bld_destroy", "bid": dem_bid, "instant": false})
	# Same notice as a building destroyed in battle: objectives (losing the last Town
	# Center is defeat, demolished or not), raids, HUD.
	building_destroyed.emit(b)
	if was_sel or b.team == _active_local_team:
		selection_changed.emit(selected_units, selected_building)


func _serialize_queue(b: RTSBuilding) -> Array:
	var out: Array = []
	for j in b.queue:
		out.append({
			"type": str(j.get("type", "")),
			"id": str(j.get("id", "")),
			"time": float(j.get("time", 1.0)),
			"elapsed": float(j.get("elapsed", 0.0)),
			"cost": (j.get("cost", {}) as Dictionary).duplicate(),
		})
	return out


func _wire_building(b: RTSBuilding) -> void:
	b.init_team(b.team)
	# Buildings block their footprint (farms are walked on); freed when the building goes.
	if path_grid != null and b.data.id != "FM":
		# Buildings leave a 0.5 m margin on each side so side-by-side buildings form a 1.0 m (2-cell)
		# walkable alley; walls and gates block their whole tiles, so a wall line has no gaps.
		var joins := defenses.is_wall(b) or defenses.is_gate(b)
		var full_sz := Vector2(b.footprint_now()) * map_data.tile_size
		var sz := full_sz if joins else (full_sz - Vector2(1.0, 1.0)).max(Vector2(0.5, 0.5))
		_block_footprint_path(b, b.global_position, sz)
		if defenses.is_gate(b):
			# The middle tile is the passage: blocked in the grid, opened only while a unit of
			# the gate's own side searches a path (find_path), so enemies must break the gate.
			var along_x := absf(fposmod(b.rotation.y, PI) - PI * 0.5) > 0.1  # the wall runs along x
			var pw := 1.8  # the 1.7 m gateway
			var deep := map_data.tile_size + 0.4  # through the wall
			b.set_meta("passage", Vector2(pw, deep) if along_x else Vector2(deep, pw))
	if defenses.is_wall(b) or defenses.is_gate(b):
		defenses.refresh_around(b)
	if b.data.id == "FM" and b.farm == null:
		b.farm = RTSFarm.new()
		b.add_child(b.farm)
		b.farm.setup(b, res_mgr_for(b.team))
		if b.farm.field != null:
			_register_resource(b.farm.field, 500000 + b.net_id)
		if b.constructing:
			b.farm.field.harvestable = false
			b.construction_finished.connect(func(_x: RTSBuilding) -> void: b.farm.field.harvestable = true)
	b.job_finished.connect(_on_job_finished)
	b.construction_finished.connect(_on_construction_finished)
	b.queue_changed.connect(func(qb: RTSBuilding) -> void:
		if _net_ready_for_events and is_multiplayer_host() and qb.net_id > 0:
			net_emit_event({"ev": "bld_queue", "bid": qb.net_id, "q": _serialize_queue(qb)}))


func _on_job_finished(b: RTSBuilding, j: Dictionary) -> void:
	if b.team == _active_local_team and str(j.get("type", "")) == "train":
		# On screen: heard at the building like any world sound. Off screen: a quiet chime only,
		# so a far-away Town Center does not shout over what the player is looking at.
		if is_on_screen(b.global_position):
			Sfx.at("train_done", b.global_position, -2.0)
		else:
			Sfx.ui("train_done", -14.0)
	var rm := res_mgr_for(b.team)
	var team_units := units_for(b.team)
	var team_buildings := get_buildings_for(b.team)
	match str(j["type"]):
		"train":
			var kind := str(j["id"])
			# Units come out at the model's Entry marker (or its local front, -Z, where the main door
			# is), then walk to the rally point.
			var spawn_pos: Vector3
			var entry: Variant = b.marker_point(["Entry"])
			var jit_x := (float(posmod(hash(b.net_id * 31 + team_units.size()), 161)) - 80.0) * 0.01 if is_multiplayer_match() else randf_range(-0.8, 0.8)
			if entry != null:
				spawn_pos = (entry as Vector3) + b.global_transform.basis * Vector3(jit_x, 0.0, -0.7)
			else:
				var front := float(b.data.footprint.y) * map_data.tile_size * 0.5 + 1.2
				spawn_pos = b.global_position + (b.global_transform.basis * Vector3(jit_x, 0.0, -front))
			spawn_pos.y = 0.0
			var tier := 1 if (kind == "villager" or kind == "scout") else maxi(b.level, 1)
			var spawned_u := spawn_troop(kind, tier, spawn_pos, b.team)
			if spawned_u == null:
				# Could not be created: give the cost back rather than lose it silently.
				rm.refund(j.get("cost", {}))
				push_error("train %s failed: no unit was created" % kind)
				return
			if b.rally_point != null:
				var sent_auto := false
				if kind == "villager":
					var best_res: RTSResourceNode = null
					var best_d := 4.0
					var sq := PhysicsShapeQueryParameters3D.new()
					var sph := SphereShape3D.new()
					sph.radius = 3.5
					sq.shape = sph
					sq.transform = Transform3D(Basis(), b.rally_point)
					sq.collision_mask = 4
					for hit in get_world_3d().direct_space_state.intersect_shape(sq, 16):
						var r: Object = hit.get("collider")
						if r is RTSResourceNode and (r as RTSResourceNode).amount_remaining > 0:
							var d := (r as RTSResourceNode).global_position.distance_to(b.rally_point)
							if d < best_d:
								best_d = d
								best_res = r as RTSResourceNode
					if best_res != null:
						spawned_u.gather_from(best_res, rm)
						sent_auto = true
				if not sent_auto:
					spawned_u.move_to(b.rally_point)
			_update_pop_count_for(b.team)
		"research":
			var tid := str(j["id"])
			rm.mark_researched(tid)
			# pop_cap research: every finished building of that kind gains the room now.
			for e in GameData.tech(tid).get("effects", []):
				if e.get("type") == "pop_cap":
					for o in team_buildings:
						if o.data.id == str(e.get("building", "")) and not o.constructing:
							rm.add_pop_cap(int(e.get("add", 0)))
			for u in team_units:
				u.apply_research(rm)
			for o in team_buildings:
				if is_instance_valid(o) and not o.constructing:
					o.set_hp_mult(rm.building_hp_mult(o.data.id))
			net_emit_event({"ev": "tech_done", "team": b.team, "tech_id": tid})
		"upgrade":
			var new_lv := int(j["id"])
			b.apply_level(new_lv)
			if defenses.is_wall(b):
				defenses.refresh_around(b)
			net_emit_event({"ev": "bld_level", "bid": b.net_id, "lv": b.level, "hp": b.hp, "max_hp": b.max_hp})
			if upgrade_mode == "auto_age" and b.data.id == "TC":  # every building matches every TC level
				for ob in team_buildings:
					if ob != b and not ob.constructing and ob.level < new_lv:
						ob.apply_level(new_lv)
						if defenses.is_wall(ob) or ob.data.id == "WT":
							defenses.refresh_around(ob)
						elif defenses.is_gate(ob):
							defenses.refresh_gate(ob) if defenses.has_method("refresh_gate") else defenses.refresh_around(ob)
						net_emit_event({"ev": "bld_level", "bid": ob.net_id, "lv": ob.level, "hp": ob.hp, "max_hp": ob.max_hp})
			if upgrade_troop == "auto" and b.data.id == "TC":  # troops follow every TC level too
				var to_promote: Array[RTSUnit] = []
				for u in team_units:
					if u.is_military() and not u.dead and u.tier < new_lv:
						to_promote.append(u)
				for u in to_promote:
					var old_uid := u.net_id
					var was_sel := u.is_selected
					var was_auto_scout := u.auto_scout
					var pos := u.global_position
					var kind := u.unit_type
					team_units.erase(u)
					if u.net_id != 0 and _units_by_net_id.get(u.net_id) == u:
						_units_by_net_id.erase(u.net_id)
					if b.team == _active_local_team:
						selected_units.erase(u)
					u.queue_free()
					# Age II/III/IV/V -> tier 3/5/7/9 (looks beyond the last skin reuse the nearest one).
					var nu := spawn_troop(kind, new_lv, pos, b.team, 0, false)
					if nu != null:
						if b.team == _active_local_team and was_sel:
							nu.is_selected = true
							selected_units.append(nu)
						if was_auto_scout:
							nu.set_auto_scout(true)
						net_emit_event({"ev": "unit_promote", "old_uid": old_uid, "new_uid": nu.net_id, "kind": kind, "tier": nu.tier, "team": b.team, "pos": pos})
						for other in all_units():
							if is_instance_valid(other):
								if other.attack_target == u:
									other.attack_target = nu
								if other._resume_attack == u:
									other._resume_attack = nu
								if other.last_attacker == u:
									other.last_attacker = nu
						if b.team == TeamColors.PLAYER and player_ai != null and player_ai.has_method("on_unit_promoted"):
							player_ai.on_unit_promoted(u, nu)
						elif b.team != TeamColors.PLAYER and enemy_ai != null and enemy_ai.has_method("on_unit_promoted"):
							enemy_ai.on_unit_promoted(u, nu)
			if b.data.id == "TC" and b.age() > rm.current_age:
				rm.set_age(b.age())
				if b.team == _active_local_team or (fog != null and fog.is_visible_at(b.global_position)):
					ConstructionFX.jade_pillar(_world_root, b.global_position)
				net_emit_fx({"k": "jade_pillar", "pos": b.global_position})
		"repair":
			b.hp = b.max_hp
			b.refresh_bar()
			net_emit_event({"ev": "bld_level", "bid": b.net_id, "lv": b.level, "hp": b.hp, "max_hp": b.max_hp})
	if b.team == _active_local_team:
		selection_changed.emit(selected_units, selected_building)


## Dismiss / kill units: removed from play at once (population freed), then they topple and sink.
func kill_units(list: Array) -> void:
	for u in list:
		var unit := u as RTSUnit
		if unit == null or not is_instance_valid(unit) or unit.dead:
			continue
		var kill_uid := unit.net_id
		if unit.net_id != 0 and _units_by_net_id.get(unit.net_id) == unit:
			_units_by_net_id.erase(unit.net_id)
		units_for(unit.team).erase(unit)
		selected_units.erase(unit)
		unit.die()
		if kill_uid > 0:
			net_emit_event({"ev": "unit_kill", "uid": kill_uid})
	_update_pop_count()
	selection_changed.emit(selected_units, selected_building)


## Kept for the battle sandbox / tests: queue a unit at the selected building.
func train_unit_from_selected(unit_kind: String) -> bool:
	if selected_building == null:
		return false
	return cmd_queue_train(selected_building, unit_kind).is_empty()


func _finish_left_selection(additive: bool) -> void:
	var rect := Rect2(box_start, box_end - box_start).abs()
	if not additive:
		for su in selected_units:
			if is_instance_valid(su):
				su.is_selected = false
		for u in local_units():
			u.is_selected = false
		selected_units.clear()
		_clear_building_selection()

	if rect.size.length() < 8.0:
		var hit_u := _raycast_layer(box_end, 2) as RTSUnit
		if hit_u != null:
			hit_u.is_selected = true
			if not selected_units.has(hit_u):
				selected_units.append(hit_u)
		else:
			var hit_b := _raycast_layer(box_end, 8) as RTSBuilding
			if hit_b != null:
				selected_building = hit_b
				hit_b.is_selected = true
			elif not additive:
				var hit_r := _raycast_resource(box_end)
				if hit_r != null:
					selected_resource = hit_r
	else:
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			for u in local_units():
				if u.garrisoned != null or cam.is_position_behind(u.global_position):
					continue
				var sp := cam.unproject_position(u.global_position + Vector3(0.0, 0.8, 0.0))
				if rect.has_point(sp):
					u.is_selected = true
					if not selected_units.has(u):
						selected_units.append(u)

	selection_changed.emit(selected_units, selected_building)


func _issue_right_action(mouse_pos: Vector2) -> void:
	# A selected building takes a right-click on the ground as its rally point, at once;
	# buildings that train units (TC, Barracks, Stable) and garrison buildings (Watch Tower) have one.
	if selected_building != null and selected_units.is_empty():
		var can_rally := not GameData.trainables(selected_building.data.id).is_empty() or selected_building.data.id == "WT"
		if selected_building.team != _active_local_team or not can_rally:
			return
		var rp: Variant = _raycast_ground(mouse_pos)
		if rp != null:
			cmd_set_rally(selected_building, rp as Vector3)
			_rally_flag.place(rp, true)
		return
	var mine: Array[RTSUnit] = []
	for su in selected_units:
		if is_instance_valid(su) and not su.dead and su.team == _active_local_team:
			mine.append(su)
	if mine.is_empty():
		return  # nothing selected, or only enemies (shown for information)

	# Right-click an enemy unit or building: everyone selected attacks it.
	var foe: Node3D = _raycast_layer(mouse_pos, 2) as RTSUnit
	if foe != null and (foe as RTSUnit).team == _active_local_team:
		foe = null
	if foe == null:
		var fb := _raycast_layer(mouse_pos, 8) as RTSBuilding
		if fb != null and fb.team != _active_local_team:
			foe = fb
	if foe != null:
		cmd_attack(mine, foe)
		_show_move_marker(foe.global_position, OrderMarker.Kind.ATTACK, 2.6 if foe is RTSUnit else 3.0 + float(maxi((foe as RTSBuilding).data.footprint.x, (foe as RTSBuilding).data.footprint.y)) * 0.4)
		return

	# Ctrl + right-click on the ground: attack-move (fight anything met on the way).
	if Input.is_key_pressed(KEY_CTRL):
		var ap: Variant = _raycast_ground(mouse_pos)
		if ap != null:
			cmd_attack_move(mine, ap as Vector3)
			_show_move_marker(ap, OrderMarker.Kind.ATTACK_MOVE, 0.0)
		return

	# Right-click a garrisonable building (Watch Tower): eligible units go inside.
	var hit_b := _raycast_layer(mouse_pos, 8) as RTSBuilding
	if hit_b != null and hit_b.team == _active_local_team and not hit_b.constructing and not garrison_spec(hit_b).is_empty():
		var gs := garrison_spec(hit_b)
		var room := garrison_capacity(hit_b) - garrison_claimed(hit_b)
		var garrisoners: Array[RTSUnit] = []
		for u in mine:
			if room <= 0:
				break
			if u.garrisoned == null and gs.get("units", []).has(u.unit_type):
				garrisoners.append(u)
				room -= 1
		if not garrisoners.is_empty():
			cmd_garrison(garrisoners, hit_b)
			_show_move_marker(hit_b.global_position, OrderMarker.Kind.MOVE, 2.6)
			return
	# Villagers right-clicking a building site go and build it.
	if hit_b != null and hit_b.team == _active_local_team and hit_b.constructing:
		var builders: Array[RTSUnit] = []
		for u in mine:
			if u.unit_type == "villager":
				builders.append(u)
		if not builders.is_empty():
			cmd_build(builders, hit_b)
			_show_move_marker(hit_b.global_position, OrderMarker.Kind.BUILD, 3.0 + float(maxi(hit_b.data.footprint.x, hit_b.data.footprint.y)) * 0.4)
			return

	# Check resource node gather first for villagers
	var hit_res := _raycast_resource(mouse_pos)
	if hit_res != null:
		var assigned := 0
		if hit_res.max_gatherers > 0:
			for v in local_units():
				if v.unit_type == "villager" and not v.dead and v._gather_target == hit_res:
					assigned += 1
		var gatherers: Array[RTSUnit] = []
		var blocked_full := false
		for u in mine:
			if u.unit_type == "villager":
				if hit_res.max_gatherers > 0 and u._gather_target != hit_res and assigned >= hit_res.max_gatherers:
					blocked_full = true
					continue
				if u._gather_target != hit_res:
					assigned += 1
				gatherers.append(u)
		if not gatherers.is_empty():
			cmd_gather(gatherers, hit_res)
			_show_move_marker(hit_res.global_position, OrderMarker.Kind.GATHER, 2.4)
			return
		if blocked_full:
			var hud := get_parent().find_child("*HUD*", true, false) if get_parent() != null else null
			if hud != null and hud.has_method("_show_toast"):
				hud._show_toast("Farm is full (%d/%d villagers)" % [hit_res.max_gatherers, hit_res.max_gatherers])
			else:
				push_warning("Farm is full (%d/%d villagers)" % [hit_res.max_gatherers, hit_res.max_gatherers])
			return

	var center_v: Variant = _raycast_ground(mouse_pos)
	if center_v == null:
		return

	var center: Vector3 = center_v
	_show_move_marker(center)
	cmd_move(mine, center)


func place_ping(pos: Vector3, kind: int, is_local: bool) -> void:
	var m := PingMarker.new()
	add_child(m)
	m.show_at(pos, kind as PingMarker.Kind, "You" if is_local else "Opponent")
	ping_placed.emit(pos, kind, is_local)


func _raycast_ground(mouse_pos: Vector2) -> Variant:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return null
	var origin := cam.project_ray_origin(mouse_pos)
	var dir := cam.project_ray_normal(mouse_pos)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * 500.0, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		return hit["position"]
	return Plane(Vector3.UP, 0.0).intersects_ray(origin, dir)


func _raycast_layer(mouse_pos: Vector2, mask: int) -> Object:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return null
	var origin := cam.project_ray_origin(mouse_pos)
	var dir := cam.project_ray_normal(mouse_pos)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * 240.0, mask)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return null if hit.is_empty() else hit["collider"]


## The resource under the cursor. A felled tree (the trunk villagers are chopping, lying on
## the ground) wins over standing trees in front of it along the ray, so it can be selected
## and gathered from even inside a forest.
func _raycast_resource(mouse_pos: Vector2) -> RTSResourceNode:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return null
	var origin := cam.project_ray_origin(mouse_pos)
	var dir := cam.project_ray_normal(mouse_pos)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * 240.0, 4)
	var first: RTSResourceNode = null
	var exclude: Array[RID] = []
	for i in 6:
		query.exclude = exclude
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		if hit.is_empty():
			break
		var r := hit["collider"] as RTSResourceNode
		if r == null:
			break
		if first == null:
			first = r
		if r.felled:
			return r
		exclude.append(r.get_rid())
	return first


var terrain: RTSTerrain
var path_grid: RTSPathGrid
var fog: RTSFog
var raids: RTSRaids
var enemy_ai: Node
var player_ai: Node
var ai_logger: Node
var objectives: RTSObjectives
var defenses: RTSDefenses
var _ai_memory_recorded: bool = false
var last_ai_adaptation_summary: Dictionary = {}


func _on_skirmish_victory_record_memory() -> void:
	record_ai_match_result(true)


func _on_skirmish_defeat_record_memory() -> void:
	record_ai_match_result(false)


func record_ai_match_result(local_won: bool) -> Dictionary:
	if _ai_memory_recorded or is_showcase or is_campaign():
		return {}
	_ai_memory_recorded = true

	var side1_won := local_won if _active_local_team == TeamColors.PLAYER else (not local_won)
	var p_peak := 0
	var e_peak := 0
	for s in timeline_history:
		p_peak = maxi(p_peak, int(s.get("villagers", 0)))
		e_peak = maxi(e_peak, int(s.get("e_villagers", 0)))
	for u in units:
		if is_instance_valid(u) and not u.dead and u.unit_type == "villager":
			p_peak = maxi(p_peak, 1)
	for eu in enemy_units:
		if is_instance_valid(eu) and not eu.dead and eu.unit_type == "villager":
			e_peak = maxi(e_peak, 1)
	if player_ai is RTSEnemyCommander:
		p_peak = maxi(p_peak, int((player_ai as RTSEnemyCommander)._peak_villagers))
	if enemy_ai is RTSEnemyCommander:
		e_peak = maxi(e_peak, int((enemy_ai as RTSEnemyCommander)._peak_villagers))

	var sides: Array[Dictionary] = []
	if player_ai_enabled and player_ai is RTSEnemyCommander:
		var pd: Dictionary = (player_ai as RTSEnemyCommander).build_memory_report()
		pd["won"] = side1_won
		pd["foe_units_created"] = enemy_units_created.duplicate()
		pd["foe_peak_vils"] = e_peak
		sides.append(pd)
	if enemy_ai is RTSEnemyCommander:
		var ed: Dictionary = (enemy_ai as RTSEnemyCommander).build_memory_report()
		ed["won"] = not side1_won
		ed["foe_units_created"] = units_created.duplicate()
		ed["foe_peak_vils"] = p_peak
		sides.append(ed)

	if sides.is_empty():
		return {}
	last_ai_adaptation_summary = RTSAIMemory.record_match_outcome({
		"map": map_data.name if map_data != null else "Unknown",
		"duration": match_elapsed,
		"winner": "Player" if side1_won else "Enemy",
		"player_human": (not player_ai_enabled) or is_side2_human(),
		"sides": sides,
	})
	return last_ai_adaptation_summary


func _ensure_ai_logger() -> void:
	if ai_logger == null and not is_showcase:
		var lg := RTSAIMatchLogger.new()
		lg.name = "AIMatchLogger"
		add_child(lg)
		ai_logger = lg
		lg.setup(self)


func set_player_ai(enabled: bool, p_style: String = "", p_diff: String = "") -> void:
	RTSGame.player_ai_enabled = enabled
	if not p_style.is_empty():
		RTSGame.player_ai_style = p_style
	if not p_diff.is_empty():
		RTSGame.player_ai_difficulty = p_diff
	if enabled:
		if player_ai == null:
			var cmd := RTSEnemyCommander.new()
			cmd.name = "PlayerCommander"
			add_child(cmd)
			player_ai = cmd
			cmd.setup(self, _resource_mgr, null, TeamColors.PLAYER, RTSGame.player_ai_style, RTSGame.player_ai_difficulty)
		else:
			player_ai.set_process(true)
			if (not p_style.is_empty() or not p_diff.is_empty()) and player_ai.has_method("set_personality"):
				player_ai.set_personality(RTSGame.player_ai_style, RTSGame.player_ai_difficulty)
		_ensure_ai_logger()
	else:
		if player_ai != null:
			player_ai.set_process(false)


func resource_manager_ref() -> ResourceManager:
	return _resource_mgr


## Walkable waypoints from one point to another (see RTSPathGrid.find_path).
## `big`: a siege engine (paths on the clearance grid, so its whole body stays clear of walls).
func find_path(from: Vector3, to: Vector3, team: int = -1, big: bool = false) -> PackedVector3Array:
	if path_grid == null:
		return PackedVector3Array([to])
	# Our own gates let us through: open their passages for this search only.
	var opened: Array = []
	if team >= 0:
		for b in (get_buildings() if team == TeamColors.PLAYER else get_enemy_buildings()):
			if b.has_meta("passage") and not b.constructing and not b.demolishing:
				path_grid.unblock_rect(b.global_position, b.get_meta("passage"))
				opened.append(b)
	var p := path_grid.find_path(from, to, big)
	for b in opened:
		path_grid.block_rect(b.global_position, b.get_meta("passage"))
	return p


# ------------------------------------------------------------------ combat ----

## Damage from attacker to target (data/units.json "combat"): attack x class bonus
## (x vs_building against buildings) minus the target's melee armour, at least 1.
func deal_damage(attacker: RTSUnit, target: Node3D) -> void:
	var c := attacker.combat
	var dmg := float(c.get("attack", 1))
	var armour := 0.0
	var kind := str(c.get("damage", "melee"))  # which armour the hit meets
	if target is RTSUnit:
		var t := target as RTSUnit
		var role := str(GameData.unit(t.unit_type).get("role", "")).to_lower()
		dmg *= float(c.get("bonus", {}).get(role, 1.0))
		armour = float(t.combat.get("armor", {}).get("melee" if kind == "siege" else kind, 0))
	elif target is RTSBuilding:
		dmg *= float(c.get("vs_building", 0.5))
		armour = float(GameData.buildings_file().get("building_armor", {}).get("melee" if kind == "siege" else kind, 0))
	if kind == "siege" and defenses != null:
		defenses.siege_fx(attacker, target)  # rams (melee reach) lunge; the rest fire
		if is_multiplayer_host():
			net_emit_fx({"k": "siege", "aid": attacker.net_id, "tk": ("unit" if target is RTSUnit else "bld"), "tid": (int(target.get("net_id")) if target != null else 0)})
	if kind == "pierce" and defenses != null:
		# Muzzle: ahead of the shoulder, along the line to the target (the gun is aimed there).
		var to := target.global_position + Vector3(0, 1.0, 0)
		var eye := attacker.global_position + Vector3(0, 2.1 if attacker.is_mounted() else 1.35, 0)
		var muzzle := eye + (to - eye).normalized() * 0.85
		if _shoots_bolts(attacker):
			# Visual only: the damage below lands now. Buildings take arrows too.
			defenses.arrow_fx(muzzle, target, func() -> void: pass)
			if is_multiplayer_host() and target is RTSUnit:
				net_emit_fx({"k": "arrow", "from": muzzle, "tid": (target as RTSUnit).net_id})
		else:
			defenses.musket_fx(muzzle, to)
			if is_multiplayer_host():
				net_emit_fx({"k": "musket", "from": muzzle, "to": to})
	var hit_pos := target.global_position
	var final := maxi(1, roundi(dmg - armour))
	target.call("take_damage", final, attacker)
	if kind == "siege" and float(c.get("splash_radius", 0.0)) > 0.0:
		_apply_siege_splash(attacker, hit_pos, target)


var _bolt_cache: Dictionary = {}


## True when the unit's tier carries a crossbow (its mainhand socket model), so its shots fly
## as bolts instead of a musket flash and smoke.
func _shoots_bolts(u: RTSUnit) -> bool:
	var settlement := RTSGame.team_settlement(u.team)
	var key := "%s/%s/%d" % [settlement, u.unit_type, u.tier]
	if not _bolt_cache.has(key):
		var bolts := false
		var tiers: Dictionary = GameData.unit(u.unit_type, settlement).get("look", {}).get("tiers", {})
		for s in tiers.get(str(u.tier), {}).get("sockets", []):
			# Any bow (crossbow, Steppe bow...) looses an arrow; guns get the musket flash and smoke.
			if str(s.get("bone", "")) == "mainhand" and str(s.get("model", "")).get_file().contains("bow"):
				bolts = true
		_bolt_cache[key] = bolts
	return _bolt_cache[key]


func deal_ground_damage(attacker: RTSUnit, impact_pos: Vector3) -> void:
	if attacker == null or not is_instance_valid(attacker) or attacker.dead:
		return
	if defenses != null:
		defenses.siege_fx_at(attacker, impact_pos + Vector3(0.0, 0.4, 0.0))
		net_emit_fx({"k": "siege_at", "aid": attacker.net_id, "to": impact_pos + Vector3(0.0, 0.4, 0.0)})
	_apply_siege_splash(attacker, impact_pos, null)


func _apply_siege_splash(attacker: RTSUnit, impact_pos: Vector3, primary_target: Node3D = null) -> void:
	if attacker == null or not is_instance_valid(attacker):
		return
	var c := attacker.combat
	var splash_r := float(c.get("splash_radius", 0.0))
	if splash_r <= 0.0:
		return
	var falloff := float(c.get("splash_falloff", 0.55))
	if defenses != null:
		defenses.siege_splash_fx(impact_pos, splash_r)
		net_emit_fx({"k": "siege_splash", "pos": impact_pos, "r": splash_r})

	var base_atk := float(c.get("attack", 1))
	var bonus_map: Dictionary = c.get("bonus", {})
	var u_mult := 0.75 if primary_target != null else 1.0
	var hit_units: Array[RTSUnit] = []
	for u in nearby_units(impact_pos, splash_r + 1.2):
		if not is_instance_valid(u) or u.dead or u.garrisoned != null or u.team == attacker.team or u == primary_target:
			continue
		var d := Vector2(u.global_position.x - impact_pos.x, u.global_position.z - impact_pos.z).length()
		if d <= splash_r:
			hit_units.append(u)
	for u in hit_units:
		if not is_instance_valid(u) or u.dead:
			continue
		var d := Vector2(u.global_position.x - impact_pos.x, u.global_position.z - impact_pos.z).length()
		var scale := lerpf(1.0, falloff, clampf(d / splash_r, 0.0, 1.0))
		var role := str(GameData.unit(u.unit_type).get("role", "")).to_lower()
		var bonus := float(bonus_map.get(role, 1.0))
		var armour := float(u.combat.get("armor", {}).get("melee", 0))
		var s_dmg := maxi(1, roundi(base_atk * bonus * scale * u_mult - armour))
		u.take_damage(s_dmg, attacker)

	var foe_team := TeamColors.ENEMY if attacker.team == TeamColors.PLAYER else TeamColors.PLAYER
	var vs_b := float(c.get("vs_building", 0.5))
	var b_armour := float(GameData.buildings_file().get("building_armor", {}).get("melee", 0))
	var b_mult := 0.55 if primary_target != null else 0.85
	var hit_blds: Array[RTSBuilding] = []
	for b in get_buildings_for(foe_team):
		if not is_instance_valid(b) or b.demolishing or b.data == null or b == primary_target:
			continue
		var br := float(maxi(b.data.footprint.x, b.data.footprint.y)) * 0.65
		var bd := Vector2(b.global_position.x - impact_pos.x, b.global_position.z - impact_pos.z).length()
		if bd <= splash_r + br:
			hit_blds.append(b)
	for b in hit_blds:
		if not is_instance_valid(b) or b.demolishing:
			continue
		var bd := Vector2(b.global_position.x - impact_pos.x, b.global_position.z - impact_pos.z).length()
		var scale := lerpf(1.0, falloff, clampf(bd / maxf(splash_r + 1.0, 0.1), 0.0, 1.0))
		var b_dmg := maxi(1, roundi(base_atk * vs_b * scale * b_mult - b_armour))
		b.take_damage(b_dmg, attacker)


func all_units() -> Array[RTSUnit]:
	var out: Array[RTSUnit] = units.duplicate()
	out.append_array(enemy_units)
	return out


func get_enemy_buildings() -> Array[RTSBuilding]:
	var out: Array[RTSBuilding] = []
	if _enemy_root == null:
		return out
	for c in _enemy_root.get_children():
		if c is RTSBuilding and not (c as RTSBuilding).demolishing:
			out.append(c)
	return out


## Nearest living opponent of `u` within radius (units first; buildings too if asked).
func nearest_enemy(u: RTSUnit, radius: float, include_buildings: bool) -> Node3D:
	var foes: Array = (nearby_units(u.global_position, radius) if radius <= 24.0 else (enemy_units if u.team == TeamColors.PLAYER else units))
	var best: Node3D = null
	var best_d := radius
	for f: RTSUnit in foes:
		if is_instance_valid(f) and not f.dead and f.garrisoned == null and f.team != u.team:
			var d := f.global_position.distance_to(u.global_position)
			if d < best_d:
				best_d = d
				best = f
	if best == null and include_buildings:
		var blds: Array = get_enemy_buildings() if u.team == TeamColors.PLAYER else get_buildings()
		var best_score := INF
		for b: RTSBuilding in blds:
			var d := b.global_position.distance_to(u.global_position) - float(maxi(b.data.footprint.x, b.data.footprint.y))
			if d > radius:
				continue
			var bid: String = b.data.id if b.data != null else ""
			var w := 0.0
			if bid == "TC":
				w = 0.0  # Town Center / HC (top strategic priority)
			elif bid in ["WT", "GT"]:
				w = 4.0   # Defenses
			elif bid in ["BA", "SB", "AR", "SG"]:
				w = 8.0   # Military recruitment production
			elif bid == "WL":
				w = 16.0  # Walls
			else:
				w = 150.0  # Non-essential buildings (LC, MC, FM, MI, HS, TP)
			var score := d + w
			if score < best_score:
				best_score = score
				best = b
		if best != null and best_score >= 100.0 and best_d < radius:
			pass
	return best


func on_unit_killed(u: RTSUnit) -> void:
	if u.dead:
		return
	if u.team != TeamColors.PLAYER:
		enemy_units_lost[u.unit_type] = int(enemy_units_lost.get(u.unit_type, 0)) + 1
	else:
		units_lost[u.unit_type] = int(units_lost.get(u.unit_type, 0)) + 1
	if u.team != _active_local_team:
		enemies_killed += 1
	var was_selected := selected_units.has(u)
	var kill_uid := u.net_id
	units.erase(u)
	enemy_units.erase(u)
	selected_units.erase(u)
	u.die()
	_update_pop_count()
	unit_killed.emit(u)
	if was_selected:
		selection_changed.emit(selected_units, selected_building)
	if u.net_id != 0 and _units_by_net_id.get(u.net_id) == u:
		_units_by_net_id.erase(u.net_id)
	if kill_uid > 0:
		net_emit_event({"ev": "unit_kill", "uid": kill_uid})


signal unit_killed(u: RTSUnit)
signal building_destroyed(b: RTSBuilding)


## Farmers on a farm that is going away stop working it straight away (the building's
## collapse animation would otherwise leave its field workable for a while).
func _release_farmers(b: RTSBuilding) -> void:
	if b.farm == null or b.farm.field == null:
		return
	for u in units_for(b.team):
		if u._gather_target == b.farm.field:
			u.abandon_gather()


## A building brought to 0 HP: collapses with no refund (yours lose their population room).
func destroy_building(b: RTSBuilding) -> void:
	if b.demolishing:
		return
	if b.team != _active_local_team:
		enemy_buildings_razed += 1
	else:
		buildings_lost += 1
	eject_units(b)
	var dead_bid := b.net_id
	if b.net_id != 0 and _buildings_by_net_id.get(b.net_id) == b:
		_buildings_by_net_id.erase(b.net_id)
	if b.farm != null and b.farm.field != null and b.farm.field.net_id != 0 and _resources_by_net_id.get(b.farm.field.net_id) == b.farm.field:
		_resources_by_net_id.erase(b.farm.field.net_id)
	_free_footprint(b)
	_release_farmers(b)
	var rm := res_mgr_for(b.team)
	if rm != null and rm.pop_of(b.data) > 0 and not b.constructing:
		rm.add_pop_cap(-rm.pop_of(b.data))
	var was_sel := (selected_building == b)
	if was_sel:
		selected_building = null
	b.queue.clear()
	_release_footprint_path(b)  # passable at once, not after the 1.6 s collapse animation
	b.collapse()
	defenses.refresh_around(b)
	if dead_bid > 0:
		net_emit_event({"ev": "bld_destroy", "bid": dead_bid, "instant": false})
	building_destroyed.emit(b)
	if was_sel or b.team == _active_local_team:
		selection_changed.emit(selected_units, selected_building)


## Blocks a building's footprint in the path grid; it opens again (once) when the building
## is destroyed (_release_footprint_path) or, at the latest, when it leaves the tree.
func _block_footprint_path(b: RTSBuilding, at: Vector3, sz: Vector2) -> void:
	path_grid.block_rect(at, sz)
	var release := func() -> void:
		if b.has_meta("path_blocked"):
			b.remove_meta("path_blocked")
			path_grid.unblock_rect(at, sz)
	b.set_meta("path_blocked", true)
	b.set_meta("path_release", release)
	b.tree_exiting.connect(release)


func _release_footprint_path(b: RTSBuilding) -> void:
	if b.has_meta("path_release"):
		(b.get_meta("path_release") as Callable).call()


func _cell_in_building(cell: Vector2i, b: RTSBuilding) -> bool:
	var ts := map_data.tile_size
	var half := Vector2(b.footprint_now()) * ts * 0.5
	return absf(float(cell.x) * ts - b.position.x) < half.x and absf(float(cell.y) * ts - b.position.z) < half.y


func _free_footprint(b: RTSBuilding) -> void:
	var ts := map_data.tile_size
	for k in occupied_cells.keys():
		var cell: Vector2i = k
		var c := Vector3(float(cell.x) * ts, 0.0, float(cell.y) * ts)
		var half := Vector2(b.footprint_now()) * ts * 0.5
		if absf(c.x - b.position.x) < half.x and absf(c.z - b.position.z) < half.y:
			occupied_cells.erase(k)


## An enemy building at a cell (raider camps or human-AI structures); tinted red, blocks paths and placement.
func spawn_enemy_building(id: String, cell: Vector2i, hp_override: int = 0, as_site: bool = false, turns: int = -1) -> RTSBuilding:
	return spawn_building_for(id, cell, hp_override, as_site, turns, TeamColors.ENEMY)


## Spawns a building for any team (`TeamColors.PLAYER` or `TeamColors.ENEMY`) using shared terrain/pathing wiring.
func spawn_building_for(id: String, cell: Vector2i, hp_override: int = 0, as_site: bool = false, turns: int = -1, team: int = TeamColors.ENEMY, forced_net_id: int = 0) -> RTSBuilding:
	var bdef: BuildingData = _catalog_by_id.get(id) if team == TeamColors.PLAYER else _enemy_catalog_by_id.get(id, _catalog_by_id.get(id))
	if bdef == null:
		return null
	var root: Node3D = _buildings_root if team == TeamColors.PLAYER else _enemy_root
	if team != TeamColors.PLAYER and _enemy_root == null:
		_enemy_root = Node3D.new()
		_enemy_root.name = "EnemyBuildings"
		_world_root.add_child(_enemy_root)
		root = _enemy_root
	if root == null:
		return null
	var ts := map_data.tile_size
	var b := RTSBuilding.new()
	b.collision_layer = 8
	b.collision_mask = 0
	var yaw := RTSBuilding.facing_yaw(turns)
	var quarter := turns >= 0 and turns % 2 == 1
	var fp := Vector2i(bdef.footprint.y, bdef.footprint.x) if quarter else bdef.footprint
	var cx := (float(cell.x) + float(fp.x - 1) * 0.5) * ts
	var cz := (float(cell.y) + float(fp.y - 1) * 0.5) * ts
	var is_wl: bool = GameData.building(bdef.id).get("wall", false)
	var by := ground_height(Vector3(cx, 0, cz))
	if terrain != null:
		by = terrain.wall_height(Vector3(cx, 0, cz), fp) if is_wl else terrain.pad_height(Vector3(cx, 0, cz), fp)
	b.position = Vector3(cx, by, cz)
	b.rotation.y = yaw
	root.add_child(b)
	if terrain != null:
		terrain.flatten_footprint(b.position, fp, b.position.y, not is_wl)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(float(bdef.footprint.x) * ts * 0.9, 2.2, float(bdef.footprint.y) * ts * 0.9)
	col.shape = box
	col.position = Vector3(0.0, 1.1, 0.0)
	b.add_child(col)
	var scene := load(bdef.model_path) as PackedScene
	if scene != null:
		b.add_child(RTSBuilding.instance_model(scene))
	b.setup(bdef)
	if hp_override > 0:
		b.max_hp = hp_override
		b.hp = hp_override
	b.team = team
	b.set_meta("grid_cell", cell)
	b.set_meta("grid_turns", maxi(turns, 0))
	_register_building(b, forced_net_id)
	_wire_building(b)
	var occ_prefix := "" if team == TeamColors.PLAYER else "ENEMY:"
	for dy in fp.y:
		for dx in fp.x:
			occupied_cells[Vector2i(cell.x + dx, cell.y + dy)] = occ_prefix + bdef.id
	b.tree_exiting.connect(func() -> void: _free_footprint(b))
	var rm := res_mgr_for(team)
	if as_site:
		_eject_units_from_footprint(b)
		b.begin_construction()
	elif rm != null:
		if upgrade_mode == "auto_age" and b.data.id != "TC":
			var target_lv := team_tc_level(team, rm)
			if b.level < target_lv:
				b.apply_level(target_lv)
		if rm.pop_of(b.data) > 0:
			rm.add_pop_cap(rm.pop_of(b.data))
	if b.net_id > 0:
		net_emit_event({"ev": "bld_place", "bid": b.net_id, "id": id, "cell": cell, "turns": turns, "team": team, "as_site": as_site, "lv": b.level, "hp": b.hp, "max_hp": b.max_hp})
	return b


## True when `world_center` violates the building's JSON `min_spacing` against an existing
## same-team building of the same id (including construction sites, excluding demolishing).
func too_close_to_same_building(id: String, world_center: Vector3, team: int = TeamColors.PLAYER) -> bool:
	var min_tiles := GameData.building_min_spacing(id)
	if min_tiles <= 0.0 or map_data == null:
		return false
	var min_dist := min_tiles * map_data.tile_size - 0.05
	for b in get_buildings_for(team):
		if is_instance_valid(b) and not b.demolishing and b.data != null and b.data.id == id:
			var d := Vector2(world_center.x - b.global_position.x, world_center.z - b.global_position.z).length()
			if d < min_dist:
				return true
	return false


## Shared geometry + cap check for programmatic (AI) and player building placement.
## `ignore`: a building whose own tiles count as free (an unstarted site being moved).
func can_place_building_for(id: String, cell: Vector2i, fp: Vector2i, team: int = TeamColors.PLAYER, ignore: RTSBuilding = null) -> bool:
	var bdef: BuildingData = _catalog_by_id.get(id) if team == TeamColors.PLAYER else _enemy_catalog_by_id.get(id, _catalog_by_id.get(id))
	if bdef == null or map_data == null:
		return false
	var cap := GameData.building_limit(id)
	if cap > 0:
		var cnt := 0
		for b in get_buildings_for(team):
			if b.data != null and b.data.id == id and not b.demolishing:
				cnt += 1
		if cnt >= cap:
			return false
	if cell.x < 0 or cell.y < 0 or cell.x + fp.x > map_data.width or cell.y + fp.y > map_data.height:
		return false
	var ts := map_data.tile_size
	var world_center := Vector3((float(cell.x) + float(fp.x - 1) * 0.5) * ts, 0.0, (float(cell.y) + float(fp.y - 1) * 0.5) * ts)
	if too_close_to_same_building(id, world_center, team):
		return false
	var ter: Array = map_data.layers["terrain"]
	var is_wl: bool = GameData.building(id).get("wall", false)
	var is_gt: bool = GameData.building(id).get("gate", false)
	var wl_tok := "WL" if team == TeamColors.PLAYER else "ENEMY:WL"
	for dy in range(fp.y):
		for dx in range(fp.x):
			var key := Vector2i(cell.x + dx, cell.y + dy)
			if is_wl or is_gt:
				# A moved wall/gate site may overlap its own old tiles; only a new gate goes over walls.
				var own_wl := ignore != null and _cell_in_building(key, ignore)
				if occupied_cells.has(key) and not own_wl and not (is_gt and ignore == null and str(occupied_cells[key]) == wl_tok):
					return false
				var wtok: String = str(ter[key.y][key.x])
				if not RTSMapParser.TERRAIN_WALKABLE.get(wtok, false):
					return false
				continue
			var own := ignore != null and _cell_in_building(key, ignore)
			if occupied_cells.has(key) and not own:
				return false
			var tok: String = str(ter[key.y][key.x])
			if not RTSMapParser.TERRAIN_WALKABLE.get(tok, false):
				return false
			if path_grid != null and not own:
				var c := Vector3(key.x * ts, 0, key.y * ts)
				for o in [Vector3(-0.45, 0, -0.45), Vector3(0.45, 0, -0.45), Vector3(-0.45, 0, 0.45), Vector3(0.45, 0, 0.45), Vector3.ZERO]:
					if not path_grid.is_free(path_grid.to_cell(c + o * ts)):
						return false
	return true


## Spends team resources and places a construction site at `cell` for `team`.
func place_building_for(id: String, cell: Vector2i, turns: int = 0, team: int = TeamColors.ENEMY, forced_net_id: int = 0) -> RTSBuilding:
	var bdef: BuildingData = _catalog_by_id.get(id) if team == TeamColors.PLAYER else _enemy_catalog_by_id.get(id, _catalog_by_id.get(id))
	var rm := res_mgr_for(team)
	if bdef == null or rm == null:
		return null
	var fp := Vector2i(bdef.footprint.y, bdef.footprint.x) if turns % 2 == 1 else bdef.footprint
	if not can_place_building_for(id, cell, fp, team):
		return null
	if not rm.spend(bdef.cost):
		return null
	if GameData.building(id).get("gate", false):
		var wl_tok := "WL" if team == TeamColors.PLAYER else "ENEMY:WL"
		for dy in range(fp.y):
			for dx in range(fp.x):
				var key := Vector2i(cell.x + dx, cell.y + dy)
				if str(occupied_cells.get(key, "")) != wl_tok:
					continue
				for b in get_buildings_for(team):
					if b.data.id == "WL" and Vector2i(roundi(b.position.x / map_data.tile_size), roundi(b.position.z / map_data.tile_size)) == key:
						rm.refund(b.data.cost)
						occupied_cells.erase(key)
						var rep_bid := b.net_id
						if b.net_id != 0 and _buildings_by_net_id.get(b.net_id) == b:
							_buildings_by_net_id.erase(b.net_id)
						b.collision_layer = 0
						b.demolishing = true
						b.queue_free()
						if rep_bid > 0:
							net_emit_event({"ev": "bld_destroy", "bid": rep_bid, "instant": true})
						break
	return spawn_building_for(id, cell, 0, true, turns, team, forced_net_id)


## Spends enemy resources and places an enemy construction site at `cell`.
func place_enemy_building(id: String, cell: Vector2i, turns: int = 0) -> RTSBuilding:
	return place_building_for(id, cell, turns, TeamColors.ENEMY)


## Where the camera opens: your Town Center, else your first unit, else the map centre.
func start_view() -> Vector2:
	for b in local_buildings():
		if b.data.id == "TC":
			return Vector2(b.global_position.x, b.global_position.z)
	var lu := local_units()
	if not lu.is_empty():
		return Vector2(lu[0].global_position.x, lu[0].global_position.z)
	return Vector2(map_data.width, map_data.height) * map_data.tile_size * 0.5


## Ground height at a world position (Terrain3D when present, else the tile's elevation).
## Where a unit stands: the highest ground under its feet (centre and four points 0.3 m
## around it), so on slopes and rolling ground no foot sinks below the surface.
const FOOT_RING := [Vector3(0.3, 0, 0), Vector3(-0.3, 0, 0), Vector3(0, 0, 0.3), Vector3(0, 0, -0.3)]


func unit_ground_height(p: Vector3) -> float:
	var h := ground_height(p)
	if terrain == null:
		return h
	for off: Vector3 in FOOT_RING:
		h = maxf(h, ground_height(p + off))
	return h


func ground_height(p: Vector3) -> float:
	if terrain != null:
		return terrain.height_at(p)
	return p.y


func _build_terrain() -> void:
	terrain = RTSTerrain.new()
	terrain.name = "Terrain"
	_world_root.add_child(terrain)
	terrain.build(map_data)


func _populate_map_objects() -> void:
	var elevation: Array = map_data.layers["elevation"]
	var resources: Array = map_data.layers["resources"]
	var buildings: Array = map_data.layers["buildings"]
	var decorations: Array = map_data.layers["decorations"]
	var units_grid: Array = map_data.layers["units"]

	for y in range(map_data.height):
		for x in range(map_data.width):
			var elev := int(elevation[y][x])
			var pos := map_data.grid_to_world(Vector2i(x, y), elev)

			var r_tok: String = resources[y][x]
			if r_tok != "..":
				_spawn_resource(r_tok, pos)

			var d_tok: String = decorations[y][x]
			if d_tok != "..":
				_spawn_decoration(d_tok, pos)

			var b_tok: String = buildings[y][x]
			if b_tok != ".." and _catalog_by_id.has(b_tok):
				_spawn_building(_catalog_by_id[b_tok], Vector2i(x, y), elev)

			var u_tok: String = units_grid[y][x]
			if u_tok != "..":
				_spawn_unit(u_tok, pos)


const JADE_CHEST_REWARDS := [25, 35, 50, 50, 75]


func _spawn_jade_chests() -> void:
	jade_chests.clear()
	if map_data == null or path_grid == null:
		return
	var js: Dictionary = launch_config.get("jade_setup", {}) if is_campaign() else {}
	if str(js.get("mode", "")) == "fixed_and_periodic":
		var elev_layer: Array = map_data.layers["elevation"]
		for item in js.get("fixed_chests", []):
			if not (item is Dictionary):
				continue
			var cell_arr: Array = (item as Dictionary).get("cell", [])
			if cell_arr.size() < 2:
				continue
			var cell := Vector2i(int(cell_arr[0]), int(cell_arr[1]))
			if cell.x < 0 or cell.y < 0 or cell.x >= map_data.width or cell.y >= map_data.height:
				continue
			var elev := int(elev_layer[cell.y][cell.x])
			var wp := map_data.grid_to_world(cell, elev)
			spawn_jade_chest_at(wp, int((item as Dictionary).get("amount", 50)))
		return
	var terrain: Array = map_data.layers["terrain"]
	var elevation: Array = map_data.layers["elevation"]
	var resources: Array = map_data.layers["resources"]
	var buildings_layer: Array = map_data.layers["buildings"]

	var candidates: Array[Vector3] = []
	var margin := 2
	for y in range(margin, map_data.height - margin):
		for x in range(margin, map_data.width - margin):
			var ter: String = str(terrain[y][x])
			if RTSPathGrid.BLOCKING_TERRAIN.has(ter):
				continue
			if str(resources[y][x]) != ".." or str(buildings_layer[y][x]) != "..":
				continue
			var cell := Vector2i(x, y)
			if occupied_cells.has(cell):
				continue
			var elev := int(elevation[y][x])
			var pos := map_data.grid_to_world(cell, elev)
			if not path_grid.is_free(path_grid.to_cell(pos)):
				continue
			# Keep chests outside starting bases' initial sight so players explore to find them.
			var too_close := false
			for b in get_buildings() + get_enemy_buildings():
				if is_instance_valid(b) and b.global_position.distance_to(pos) < 16.0:
					too_close = true
					break
			if too_close:
				continue
			for u in units + enemy_units:
				if is_instance_valid(u) and u.global_position.distance_to(pos) < 12.0:
					too_close = true
					break
			if not too_close:
				candidates.append(pos)

	if candidates.is_empty():
		return

	var rng := RandomNumberGenerator.new()
	if match_seed > 0:
		rng.seed = match_seed
	else:
		rng.randomize()
	var target_count := clampi(roundi(float(map_data.width * map_data.height) / 360.0), 4, 12)
	var placed: Array[Vector3] = []
	var attempts := 0
	while placed.size() < target_count and attempts < candidates.size() * 2:
		attempts += 1
		var p: Vector3 = candidates[rng.randi_range(0, candidates.size() - 1)]
		var spaced := true
		for prev in placed:
			if prev.distance_to(p) < 12.0:
				spaced = false
				break
		if not spaced:
			continue
		placed.append(p)
		var reward: int = JADE_CHEST_REWARDS[rng.randi_range(0, JADE_CHEST_REWARDS.size() - 1)]
		spawn_jade_chest_at(p, reward, rng.randf() * TAU)


func spawn_jade_chest_at(pos: Vector3, reward: int, yaw: float = 0.0) -> RTSJadeChest:
	var chest := RTSJadeChest.new()
	chest.setup(reward, yaw)
	var p := pos
	if terrain != null:
		p.y = ground_height(p)
	chest.position = p
	_world_root.add_child(chest)
	jade_chests.append(chest)
	return chest


## A chest goes to the side whose unit reaches it (contact), not the first to see it: seeing
## one from 12-16 m let a scout sweep a Jade Race in seconds. Scouts find chests but cannot
## open them: villagers or troops must walk there (so a Jade race needs workers and escorts).
const JADE_CLAIM_RADIUS := 2.0


func _touches_chest(u: RTSUnit, chest: Node3D) -> bool:
	if u.unit_type == "scout":
		return false
	var d := u.global_position - chest.global_position
	return Vector2(d.x, d.z).length() <= JADE_CLAIM_RADIUS


func _check_jade_chests() -> void:
	for i in range(jade_chests.size() - 1, -1, -1):
		var chest: RTSJadeChest = jade_chests[i]
		if not is_instance_valid(chest) or chest.collected:
			jade_chests.remove_at(i)
			continue
		var player_seen := false
		for u in units:
			if not is_instance_valid(u) or u.dead:
				continue
			if _touches_chest(u, chest):
				player_seen = true
				break
		if player_seen:
			jade_chests.remove_at(i)
			var amt: int = chest.jade_amount
			var pos: Vector3 = chest.global_position
			if _resource_mgr != null:
				_resource_mgr.add_resource("jade", amt)
			chest.play_collect_fx()
			jade_chest_collected.emit(amt, pos)
			net_emit_event({"ev": "chest_claim", "pos": pos, "team": TeamColors.PLAYER, "amt": amt})
			continue
		var enemy_seen := false
		for eu in enemy_units:
			if not is_instance_valid(eu) or eu.dead:
				continue
			if _touches_chest(eu, chest):
				enemy_seen = true
				break
		if enemy_seen:
			jade_chests.remove_at(i)
			var amt_e: int = chest.jade_amount
			var e_pos: Vector3 = chest.global_position
			if _enemy_res_mgr != null:
				_enemy_res_mgr.add_resource("jade", amt_e)
			chest.play_collect_fx()
			enemy_jade_chest_collected.emit(amt_e, e_pos)
			net_emit_event({"ev": "chest_claim", "pos": e_pos, "team": TeamColors.ENEMY, "amt": amt_e})


## Resource tokens: [type, name, amount per tile, model(s), scale, nodes per tile].
## A forest tile ("TR") is a cluster of separate trees (each its own node with an equal
## share of the tile's wood) jittered inside the tile, with varied size and heading, so
## woods read as dense stands rather than one tree per 2 m square.
const RESOURCE_SPECS := {
	"TR": ["wood", "Tree", 400, ["tree_pine_a", "tree_pine_b"], 0.5, 4],
	"ST": ["stone", "Stone Quarry", 800, ["quarry_mine_a", "quarry_mine_b", "quarry_mine_c", "quarry_mine_d"], 0.55, 1],
	"AU": ["gold", "Gold Mine", 1200, ["gold_mine_a", "gold_mine_b", "gold_mine_c", "gold_mine_d"], 0.55, 1],
}


func _spawn_resource(tok: String, pos: Vector3) -> void:
	if not RESOURCE_SPECS.has(tok):
		return
	var spec: Array = RESOURCE_SPECS[tok]
	var ts := map_data.tile_size
	var cell := Vector2i(roundi(pos.x / ts), roundi(pos.z / ts))
	var count: int = spec[5]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(cell) ^ hash(tok)
	for k in count:
		var p := pos
		var size := 1.0
		if count > 1:
			# One tree per quadrant, jittered, so a tile never stacks two trunks together.
			var q := Vector2((k % 2) - 0.5, (k / 2) - 0.5) * ts * 0.5
			q += Vector2(rng.randf_range(-0.28, 0.28), rng.randf_range(-0.28, 0.28)) * ts
			p += Vector3(q.x, 0.0, q.y)
			size = rng.randf_range(0.75, 1.25)
		var variant := rng.randi() if count > 1 else absi(cell.x * 7 + cell.y * 13)
		_spawn_resource_node(spec, p, int(spec[2]) / count, size, variant, count > 1, rng.randf() * TAU)


func _spawn_resource_node(spec: Array, pos: Vector3, amount: int, size: float, variant: int, small: bool, yaw: float) -> void:
	var node := RTSResourceNode.new()
	node.collision_layer = 4
	node.collision_mask = 0
	node.resource_type = spec[0]
	node.display_name = spec[1]
	node.amount_remaining = amount
	node.amount_max = amount
	var gy := ground_height(pos)
	for off in [Vector3(0.8, 0, 0), Vector3(-0.8, 0, 0), Vector3(0, 0, 0.8), Vector3(0, 0, -0.8)]:
		gy = maxf(gy, ground_height(pos + off))
	pos.y = gy
	node.position = pos
	_world_root.add_child(node)
	resource_nodes.append(node)
	if str(spec[0]) != "wood":
		minimap_resource_nodes.append(node)
	_register_resource(node)
	node.depleted.connect(_on_resource_depleted)

	var col := CollisionShape3D.new()
	var cap := CylinderShape3D.new()
	cap.radius = 0.4 if small else 0.85
	node.spot_radius = 0.75 if small else 1.4
	if path_grid != null:
		var r := 0.3 if small else 1.0  # trunk / outcrop
		var at := pos
		path_grid.block_circle(at, r)
		node.tree_exiting.connect(func() -> void: path_grid.unblock_circle(at, r))
		node.spot_ok = func(p: Vector3) -> bool: return path_grid.is_free(path_grid.to_cell(p))
	cap.height = 2.0
	if small:
		# A tree's click target covers trunk and canopy (the models stand 4-5 m tall at
		# scale 1): a 2 m stump-high cylinder missed most clicks from the RTS camera.
		var ts_: float = float(spec[4]) * size
		cap.radius = 0.7 * ts_
		cap.height = 4.5 * ts_
	col.shape = cap
	col.position = Vector3(0.0, cap.height * 0.5, 0.0)
	node.add_child(col)

	var model_path: String
	if spec[3] is Array:
		var variants: Array = spec[3]
		model_path = "res://assets/models/resources/%s.glb" % variants[absi(variant) % variants.size()]
	else:
		model_path = spec[3]
	var scene := load(model_path) as PackedScene
	if scene == null:
		return
	var s: float = spec[4] * size
	if small:
		# Trees: drawn by a shared MultiMesh batch per model (thousands on large maps); the
		# node keeps the transform so a real instance can replace it when it is felled.
		var xf := Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s)), pos)
		node.batch = _batch_for(model_path, scene, pos)
		node.batch_index = node.batch.add(xf)
		node.model_transform = Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3(s, s, s)), Vector3.ZERO)
		return
	var inst := scene.instantiate() as Node3D
	inst.scale = Vector3(s, s, s)
	node.add_child(inst)


var _batches: Dictionary = {}


## One batch per tree model per 16 m chunk, so off-screen chunks are culled (a single
## map-wide MultiMesh would be drawn, with shadows, every frame).
const BATCH_CHUNK := 16.0


func _batch_for(path: String, scene: PackedScene, pos: Vector3) -> RTSModelBatch:
	var chunk := Vector2i(floori(pos.x / BATCH_CHUNK), floori(pos.z / BATCH_CHUNK))
	var key := "%s|%d|%d" % [path, chunk.x, chunk.y]
	if not _batches.has(key):
		var tiles := int(BATCH_CHUNK / map_data.tile_size) + 1
		var b := RTSModelBatch.create(scene, tiles * tiles * 4)
		b.name = "Batch_%s_%d_%d" % [path.get_file().get_basename(), chunk.x, chunk.y]
		_world_root.add_child(b)
		_batches[key] = b
	return _batches[key]


func _on_resource_depleted(n: RTSResourceNode) -> void:
	resource_nodes.erase(n)
	minimap_resource_nodes.erase(n)
	var dep_rid := n.net_id
	_dirty_res_ids.erase(dep_rid)
	if n.net_id != 0 and _resources_by_net_id.get(n.net_id) == n:
		_resources_by_net_id.erase(n.net_id)
	if dep_rid > 0:
		net_emit_event({"ev": "res_deplete", "rid": dep_rid})
	if n.resource_type == "wood":
		# A felled, emptied tree leaves its stump behind (decoration only, no collision).
		var scene := load("res://assets/models/nature/tree_stump_pine.glb") as PackedScene
		if scene != null:
			var stump := scene.instantiate() as Node3D
			stump.position = n.global_position
			stump.rotation.y = float(posmod(n.net_id * 41, 360)) * TAU / 360.0 if is_multiplayer_match() else randf() * TAU
			stump.scale = Vector3.ONE * 0.55
			_world_root.add_child(stump)


## Half-extents of a building's rectangular footprint in world metres.
func drop_off_half_extents(b: RTSBuilding) -> Vector2:
	if b == null or b.data == null or map_data == null:
		return Vector2.ONE
	return Vector2(b.data.footprint) * map_data.tile_size * 0.5


## Shortest horizontal distance from `from` to the outer edge of building `b`'s footprint.
func drop_off_edge_dist(b: RTSBuilding, from: Vector3) -> float:
	if b == null or not is_instance_valid(b):
		return INF
	var half := drop_off_half_extents(b)
	var off := from - b.global_position
	return Vector2(maxf(absf(off.x) - half.x, 0.0), maxf(absf(off.z) - half.y, 0.0)).length()


## Closest standable point on the perimeter of building `b` (expanded by `margin` metres).
func drop_off_edge_point(b: RTSBuilding, from: Vector3, margin: float = 0.45) -> Vector3:
	if b == null or not is_instance_valid(b):
		return from
	var half := drop_off_half_extents(b) + Vector2(margin, margin)
	var off := Vector2(from.x - b.global_position.x, from.z - b.global_position.z)
	if absf(off.x) <= half.x and absf(off.y) <= half.y:
		var dx := half.x - absf(off.x)
		var dz := half.y - absf(off.y)
		if dx < dz:
			off.x = half.x if off.x >= 0.0 else -half.x
		else:
			off.y = half.y if off.y >= 0.0 else -half.y
	else:
		off.x = clampf(off.x, -half.x, half.x)
		off.y = clampf(off.y, -half.y, half.y)
	return Vector3(b.global_position.x + off.x, 0.0, b.global_position.z + off.y)


## Nearest finished building that accepts res_type (data/buildings.json "drop_off").
func nearest_drop_off(res_type: String, from: Vector3, team: int = TeamColors.PLAYER) -> RTSBuilding:
	var best: RTSBuilding = null
	var best_d := INF
	for b in get_buildings_for(team):
		if b.constructing or b.demolishing or b.data == null or not b.data.drop_off.has(res_type):
			continue
		# Distance to the footprint's edge, not its centre: a big Town Center slightly
		# farther away can still be the shorter walk than a small camp.
		var d := drop_off_edge_dist(b, from)
		if d < best_d:
			best_d = d
			best = b
	return best


## Nearest non-empty resource of res_type within max_dist (for villagers moving on).
func nearest_resource(res_type: String, from: Vector3, max_dist: float) -> RTSResourceNode:
	var best: RTSResourceNode = null
	var best_d := max_dist * max_dist
	for n in resource_nodes:
		if not is_instance_valid(n) or n.renewable or n.resource_type != res_type or n.amount_remaining <= 0:
			continue
		var d := n.global_position.distance_squared_to(from)
		if d < best_d:
			best_d = d
			best = n
	return best


func _spawn_decoration(tok: String, pos: Vector3) -> void:
	var paths := {
		"BS": "res://assets/models/nature/shrub_a.glb",
		"FL": "res://assets/models/nature/flora_flower_meadow.glb",
	}
	if not paths.has(tok):
		return
	if not RTSTerrain.scenery_path_ok(paths[tok]):
		return
	var scene := load(paths[tok]) as PackedScene
	if scene != null:
		var inst := scene.instantiate() as Node3D
		inst.position = pos
		inst.scale = Vector3(0.5, 0.5, 0.5)
		_world_root.add_child(inst)


func _spawn_building(bdef: BuildingData, cell: Vector2i, elev: int) -> void:
	var facing_tok := ".."
	if map_data.layers.has("facing"):
		facing_tok = str(map_data.layers["facing"][cell.y][cell.x])
	var ts := map_data.tile_size
	var cx := (float(cell.x) + float(bdef.footprint.x - 1) * 0.5) * ts
	var cz := (float(cell.y) + float(bdef.footprint.y - 1) * 0.5) * ts
	var b := RTSBuilding.new()
	b.collision_layer = 8
	b.collision_mask = 0
	var is_wl: bool = GameData.building(bdef.id).get("wall", false)
	var by := terrain.wall_height(Vector3(cx, 0, cz), bdef.footprint) if (is_wl and terrain != null) else float(elev) * map_data.elevation_step
	b.position = Vector3(cx, by, cz)
	b.rotation.y = RTSMapParser.facing_yaw(facing_tok)
	_buildings_root.add_child(b)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(float(bdef.footprint.x) * ts * 0.9, 2.2, float(bdef.footprint.y) * ts * 0.9)
	col.shape = box
	col.position = Vector3(0.0, 1.1, 0.0)
	b.add_child(col)

	var scene := load(bdef.model_path) as PackedScene
	if scene != null:
		b.add_child(RTSBuilding.instance_model(scene))
	b.setup(bdef)
	_register_building(b)
	_wire_building(b)

	for dy in range(bdef.footprint.y):
		for dx in range(bdef.footprint.x):
			occupied_cells[Vector2i(cell.x + dx, cell.y + dy)] = bdef.id


## Spawns the unit whose map token is `tok` ("VL", "SW", "HR") at its default tier.
func _spawn_unit(tok: String, pos: Vector3) -> void:
	for kind in GameData.units().keys():
		if str(GameData.unit(kind).get("map_token", "")) == tok:
			var civil: bool = kind in ["villager", "scout"]
			spawn_troop(str(kind), map_data.start_unit_tier if (map_data.start_unit_tier > 0 and not civil) else -1, pos)
			return


## Assembles a unit from data/units.json "look": the shared rig, the tier's material (one
## cached material per look, shared by every unit of that tier), socketed gear and, for
## cavalry, the mount. tier < 0 uses the unit's default tier.
func spawn_troop(kind: String, tier: int, pos: Vector3, team: int = TeamColors.PLAYER, forced_net_id: int = 0, emit_net: bool = true) -> RTSUnit:
	var eff_settlement := team_settlement(team)
	var u := GameData.unit(kind, eff_settlement)
	var look: Dictionary = u.get("look", {})
	if look.is_empty():
		push_error("units.json: %s has no look" % kind)
		return null
	var col: Array = look.get("collider", [0.42, 1.75])
	var unit := RTSUnit.new()
	unit.collision_layer = 2
	unit.collision_mask = 0
	unit.position = Vector3(pos.x, unit_ground_height(pos), pos.z)
	_world_root.add_child(unit)
	tier = mini(tier, GameData.build_age_cap())  # Web ships troop models up to tier 3 only
	var parts := build_troop_look(kind, tier, unit, eff_settlement)
	if parts.is_empty():
		unit.queue_free()
		return null
	_add_unit_collider(unit, float(col[0]), float(col[1]))
	unit.hand_socket = parts.get("hand_socket")
	unit.setup(kind, str(u.get("display_name", u.get("name", kind))), float(u.get("speed", 3.0)),
		parts["body_anim"], parts["mount_anim"], str(look.get("idle_clip", "idle")), str(look.get("move_clip", "run")))
	unit.tasks = look.get("tasks", {})
	# Keep the requested tier even when its look falls back to a lower skin (tier 7 shows tier 6).
	unit.tier = maxi(tier, int(parts["tier"]))
	unit.init_combat(team)
	unit.apply_tier_combat(unit.tier)
	unit.apply_research(res_mgr_for(team))
	TeamColors.apply(unit, team)
	_register_unit(unit, forced_net_id)
	if team != TeamColors.PLAYER:
		enemy_units.append(unit)
		enemy_units_created[kind] = int(enemy_units_created.get(kind, 0)) + 1
	else:
		units.append(unit)
		units_created[kind] = int(units_created.get(kind, 0)) + 1
	if emit_net and unit.net_id > 0:
		net_emit_event({"ev": "unit_spawn", "uid": unit.net_id, "kind": kind, "tier": unit.tier, "team": team, "pos": unit.global_position})
	return unit


## A troop's GLB: <kind>_T<tier>.glb, or plain <kind>.glb for a look with a single tier
## (scout, monk, villager; make_troop_tier.py names them the same way).
static func troop_model_path(kind: String, look: Dictionary, tier: String, settlement: String = "") -> String:
	var file := "%s.glb" % kind if look.get("tiers", {}).size() == 1 else "%s_T%s.glb" % [kind, tier]
	return troop_file(file, settlement)


## A troop GLB for a settlement (default: the player's): troops/<settlement>/<file>. No fallback to
## another settlement's model: a missing file is an error, so a gap in a settlement's set shows up at once.
static func troop_file(file: String, settlement: String = "") -> String:
	var eff := settlement if not settlement.is_empty() else player_settlement
	var own := MODELS_DIR + "troops/%s/%s" % [eff, file]
	if not ResourceLoader.exists(own):
		push_error("missing troop model for the %s settlement: %s" % [eff, own])
	return own


## The troop's look from data/units.json (base rig, tier material, socketed helm / weapons /
## tools, horse for mounted kinds) built under `parent`. Shared by spawn_troop and the HUD's
## unit portraits, so a portrait always matches the unit on the field.
## Returns {"body", "body_anim", "mount_anim", "hand_socket", "tier"} ({} if no look).
func build_troop_look(kind: String, tier: int, parent: Node3D, settlement: String = "") -> Dictionary:
	var eff := settlement if not settlement.is_empty() else player_settlement
	var look: Dictionary = GameData.unit(kind, eff).get("look", {})
	if look.is_empty():
		return {}
	var t := str(tier if tier > 0 else int(look.get("default_tier", 1)))
	var defined: Dictionary = look.get("tiers", {})
	if not defined.has(t) and defined.size() == 1:
		t = str(defined.keys()[0])  # single-look units (monk, scout, villager) keep it at every level
	elif not defined.has(t) and not defined.is_empty():
		# No look for this tier: an error (every settlement defines T1-T5), but still show the
		# nearest defined tier of the same settlement rather than a unit without a body.
		var keys: Array = defined.keys()
		keys.sort_custom(func(a, b): return int(a) < int(b))
		var pick: String = keys[0]
		for k in keys:
			if int(k) <= int(t):
				pick = k
		push_error("units.json: %s has no tier %s look for the %s settlement; using %s" % [kind, t, eff, pick])
		t = pick
	if look.get("vehicle", false):
		# Siege engines: one rigid model per tier (seahill make_siege_3d.py), no rig or clips.
		var vpath := troop_file((MODELS_DIR + str(look["model"]) % int(t)).get_file(), eff)
		var vs := load(vpath) as PackedScene
		if vs == null:
			return {}
		var vb := vs.instantiate() as Node3D
		parent.add_child(vb)
		return {"body": vb, "body_anim": null, "mount_anim": null, "hand_socket": null, "tier": int(t)}
	if look.get("tier_models", false):
		# One GLB per tier (seahill make_troop_tier.py): body, gear and clips already in it.
		var tier_scene := load(troop_model_path(kind, look, t, eff)) as PackedScene
		if tier_scene != null:
			var tb := tier_scene.instantiate() as Node3D
			var t_mount: AnimationPlayer = null
			# Cavalry: the tier GLB already holds horse and rider (make_cavalry_tier.py).
			parent.add_child(tb)
			# The imported bone attachment on the hand holds the weapon / tool (villagers swap it).
			var t_hand: BoneAttachment3D = null
			for ba in tb.find_children("*", "BoneAttachment3D", true, false):
				if (ba as BoneAttachment3D).bone_name == "mainhand":
					t_hand = ba
			return {"body": tb, "body_anim": _find_animation_player(tb), "mount_anim": t_mount, "hand_socket": t_hand, "tier": int(t)}
		push_error("missing troop model " + troop_model_path(kind, look, t))
	return {}


signal building_completed(building: RTSBuilding)
## The local player's units or buildings were hit somewhere new (HUD feed + Home key).
signal local_under_attack(pos: Vector3)

## Under-attack alarm: once per area per ALARM_COOLDOWN seconds, drums + a soldier's shout.
const ALARM_COOLDOWN := 25.0
const ALARM_RADIUS := 18.0
var _alarms: Array = []  # [pos: Vector3, msec: int]


func notify_attacked(victim_team: int, pos: Vector3, attacker: Node) -> void:
	if victim_team != _active_local_team or is_showcase:
		return
	if attacker == null or not is_instance_valid(attacker) or int(attacker.get("team")) == victim_team:
		return
	var now := Time.get_ticks_msec()
	for a in _alarms:
		if now - int(a[1]) < int(ALARM_COOLDOWN * 1000.0) and (a[0] as Vector3).distance_to(pos) < ALARM_RADIUS:
			return
	_alarms = _alarms.filter(func(a: Array) -> bool: return now - int(a[1]) < int(ALARM_COOLDOWN * 1000.0))
	_alarms.append([pos, now])
	Sfx.ui("alert", -2.0)
	Sfx.team_voice(victim_team, "soldier", "alarm")
	local_under_attack.emit(pos)


## The local player found jade (minimap ping + event feed).
signal local_jade_found(pos: Vector3)


## True when a world point is inside the current camera view.
func is_on_screen(pos: Vector3) -> bool:
	var cam := get_viewport().get_camera_3d()
	if cam == null or cam.is_position_behind(pos):
		return false
	var sp := cam.unproject_position(pos)
	return get_viewport().get_visible_rect().grow(-8.0).has_point(sp)


func _on_local_jade(pos: Vector3, team: int) -> void:
	if team != _active_local_team:
		return
	local_jade_found.emit(pos)
	Sfx.ui("treasure")
	Sfx.team_voice(team, "villager", "found")


## Spoken acknowledgement from the first living unit of a local order.
func _order_voice(list: Array, kind: String) -> void:
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead and u.team == _active_local_team:
			if kind == "attack" and u.unit_type == "villager":
				kind = "ack"
			elif kind == "build" and u.unit_type != "villager":
				kind = "ack"
			Sfx.unit_voice(u, kind)
			return


func _eject_units_from_footprint(b: RTSBuilding) -> void:
	if b == null or not is_instance_valid(b) or path_grid == null:
		return
	var ts := map_data.tile_size
	var half_x := float(b.footprint_now().x) * ts * 0.5 + 0.6
	var half_z := float(b.footprint_now().y) * ts * 0.5 + 0.6
	var bp := b.global_position
	for u in all_units():
		if not is_instance_valid(u) or u.dead or u.garrisoned != null:
			continue
		var dx := u.global_position.x - bp.x
		var dz := u.global_position.z - bp.z
		if absf(dx) < half_x and absf(dz) < half_z:
			var push_dir := Vector2(dx, dz)
			var fallback_angle := float(posmod(u.net_id * 73 + b.net_id * 37, 360)) * TAU / 360.0 if is_multiplayer_match() else randf() * TAU
			push_dir = Vector2(1.0, 0.0).rotated(fallback_angle) if push_dir.length() < 0.05 else push_dir.normalized()
			var r := maxf(half_x, half_z) + 0.5
			var dest := Vector3(bp.x + push_dir.x * r, 0.0, bp.z + push_dir.y * r)
			for step_i in range(12):
				var ang := float(step_i) * (TAU / 12.0)
				var try_dir := push_dir.rotated(ang if step_i % 2 == 0 else -ang)
				var cand := Vector3(bp.x + try_dir.x * r, 0.0, bp.z + try_dir.y * r)
				if path_grid.is_free(path_grid.to_cell(cand)):
					dest = cand
					break
			dest.y = ground_height(dest) if terrain != null else bp.y
			u.global_position = dest
			if not u._is_moving:
				u._target_pos = dest


func _on_building_placed(b: RTSBuilding) -> void:
	if terrain != null:
		var flatten := defenses == null or not defenses.is_wall(b)
		terrain.flatten_footprint(b.position, b.footprint_now(), b.position.y, flatten)
	_register_building(b)
	_wire_building(b)
	_eject_units_from_footprint(b)
	b.begin_construction()
	# The villagers that were selected when it was placed go and build it.
	for u in selected_units:
		if is_instance_valid(u) and not u.dead and u.unit_type == "villager" and u.team == b.team:
			u.build(b)


func _on_construction_finished(b: RTSBuilding) -> void:
	if b.team == _active_local_team:
		Sfx.at("construct_done", b.global_position)
	var rm := res_mgr_for(b.team)
	if not b.move_restore.is_empty():
		# A moved building: back to the level and HP share it had.
		var rec := b.move_restore
		b.move_restore = {}
		b.self_build_time = 0.0
		var lv := int(rec.get("level", 1))
		if lv > b.level:
			b.apply_level(lv)
		b.hp = clampi(int(round(float(b.max_hp) * float(rec.get("hp_frac", 1.0)))), 1, b.max_hp)
		b.auto_repair = bool(rec.get("auto_repair", b.auto_repair))
		b.refresh_bar()
	if upgrade_mode == "auto_age" and b.data.id != "TC" and rm != null:
		var target_lv := team_tc_level(b.team, rm)
		if b.level < target_lv:
			b.apply_level(target_lv)
			if defenses.is_wall(b) or b.data.id == "WT":
				defenses.refresh_around(b)
	if rm != null:
		b.set_hp_mult(rm.building_hp_mult(b.data.id))
	if rm != null and rm.pop_of(b.data) > 0:
		rm.add_pop_cap(rm.pop_of(b.data))
	if b.data.id == "FM" and b.farm != null and b.farm.field != null:
		b.farm.field.harvestable = true
		# Only the villagers who built the farm start farming it; idle villagers nearby stay put.
		for u in b.builders:
			if is_instance_valid(u) and not u.dead and u.unit_type == "villager":
				u.gather_from(b.farm.field, rm)
	elif b.data.id != "TC" and not b.data.drop_off.is_empty():
		_builders_gather_near(b, rm)
	if b.net_id > 0:
		net_emit_event({"ev": "bld_done", "bid": b.net_id, "lv": b.level, "hp": b.hp, "max_hp": b.max_hp})
	building_completed.emit(b)
	if b.team == _active_local_team:
		selection_changed.emit(selected_units, selected_building)


## A finished drop-off (Lumber Camp, Mining Camp, Mill) puts the villagers who built it to
## work on what it takes, like a new farm does: each goes to the best nearby resource of an
## accepted type (a felled trunk first, then the nearest), spreading out by each resource's
## gatherer limit. Nothing in reach: they stay idle where they are.
const AUTO_GATHER_TILES := 12.0

func _builders_gather_near(b: RTSBuilding, rm: ResourceManager) -> void:
	if rm == null or map_data == null:
		return
	var types: Array = b.data.drop_off
	var reach := AUTO_GATHER_TILES * map_data.tile_size
	var claimed: Dictionary = {}  # node -> villagers sent this round
	# Its recent builders plus any still walking over to help (assigned, not yet hammering).
	var crew: Array = b.builders.duplicate()
	for u in units_for(b.team):
		if is_instance_valid(u) and u._build_target == b and not crew.has(u):
			crew.append(u)
	# Map resources plus this side's finished farm fields (fields live on their farm, not in
	# resource_nodes) - a new Mill puts its builders on the farms around it.
	var pool: Array = resource_nodes.duplicate()
	if types.has("food"):
		for fb in get_buildings_for(b.team):
			if is_instance_valid(fb) and fb.farm != null and fb.farm.field != null and not fb.constructing and not fb.demolishing:
				pool.append(fb.farm.field)
	for u in crew:
		if not is_instance_valid(u) or u.dead or u.unit_type != "villager" or u.team != b.team:
			continue
		var best: RTSResourceNode = null
		var best_score := INF
		for n: RTSResourceNode in pool:
			if not is_instance_valid(n) or not types.has(n.resource_type) or n.amount_remaining <= 0 or not n.harvestable:
				continue
			var d := n.global_position.distance_to(b.global_position)
			if d > reach:
				continue
			var busy := n.gatherer_count() + int(claimed.get(n, 0))
			if n.max_gatherers > 0 and busy >= n.max_gatherers:
				continue
			if fog != null and b.team == _active_local_team and not fog.is_explored(n.global_position):
				continue
			var score := d * (0.5 if n.felled else 1.0)
			if score < best_score:
				best_score = score
				best = n
		if best != null:
			claimed[best] = int(claimed.get(best, 0)) + 1
			u.gather_from(best, rm)


const STANCES := ["aggressive", "defensive", "hold"]


## V: next stance for the selected soldiers (aggressive → defensive → hold).
func cycle_stance() -> String:
	var mil := selected_units.filter(func(u: RTSUnit) -> bool: return is_instance_valid(u) and not u.dead and u.team == _active_local_team and u.is_military())
	if mil.is_empty():
		return ""
	var next: String = STANCES[(STANCES.find((mil[0] as RTSUnit).stance) + 1) % STANCES.size()]
	set_selected_stance(next)
	return next


func set_selected_stance(new_stance: String) -> void:
	var own: Array[RTSUnit] = []
	for u in selected_units:
		if is_instance_valid(u) and not u.dead and u.team == _active_local_team and u.is_military():
			own.append(u)
	if not own.is_empty():
		cmd_stance(own, new_stance)


func stop_selected_units() -> void:
	attack_move_armed = false
	attack_ground_armed = false
	var own: Array[RTSUnit] = []
	for u in selected_units:
		if is_instance_valid(u) and not u.dead and u.team == _active_local_team:
			own.append(u)
	if not own.is_empty():
		cmd_stop(own)
	selection_changed.emit(selected_units, selected_building)


func toggle_selected_auto_scout() -> Variant:
	var scouts: Array[RTSUnit] = []
	for u in selected_units:
		if is_instance_valid(u) and not u.dead and u.team == _active_local_team and u.unit_type == "scout":
			scouts.append(u)
	if scouts.is_empty():
		return null
	var any_off := false
	for sc in scouts:
		if not sc.auto_scout:
			any_off = true
			break
	cmd_auto_scout(scouts, any_off)
	selection_changed.emit(selected_units, selected_building)
	return any_off


## True if an enemy unit or known enemy building is close ahead of an auto-scouting unit.
func is_scout_threat_ahead(scout: RTSUnit) -> bool:
	var sp := scout.global_position
	var to_goal := scout._target_pos - sp
	to_goal.y = 0.0
	var moving_dir := to_goal.normalized() if to_goal.length() > 0.5 else Vector3.ZERO
	var foes: Array[RTSUnit] = enemy_units if scout.team == TeamColors.PLAYER else units
	var foe_blds: Array[RTSBuilding] = get_enemy_buildings() if scout.team == TeamColors.PLAYER else get_buildings()
	for e: RTSUnit in foes:
		if not is_instance_valid(e) or e.dead:
			continue
		var d: Vector3 = e.global_position - sp
		d.y = 0.0
		if d.length() < 10.5 and (moving_dir == Vector3.ZERO or d.normalized().dot(moving_dir) > 0.1):
			return true
	for eb: RTSBuilding in foe_blds:
		if not is_instance_valid(eb):
			continue
		var d: Vector3 = eb.global_position - sp
		d.y = 0.0
		if d.length() < 11.5 and (moving_dir == Vector3.ZERO or d.normalized().dot(moving_dir) > 0.1):
			return true
	return false


## Frontier-seeking Auto-Scout waypoint (AoE2/AoE4 style):
## 1) Nearest safe unexplored walkable frontier tile (avoiding enemies & other scouts' goals).
## 2) Once the whole map is explored, patrols fogged-out areas to watch for raids.
func pick_scout_waypoint(scout: RTSUnit) -> Variant:
	if map_data == null or path_grid == null:
		return null
	var terrain_layer: Array = map_data.layers["terrain"]
	var elevation: Array = map_data.layers["elevation"]
	var sp := scout.global_position
	var is_local := scout.team == _active_local_team
	var use_tile_memory := (not is_local) or fog == null or fog.revealed

	# Scouts without fog-of-war (AI or revealed map) track their own visited coarse tiles (8 m cells) to sweep the map.
	var visited: Dictionary = {}
	if use_tile_memory:
		visited = scout.get_meta("visited_tiles", {})
		var cur_c := Vector2i(floori(sp.x / 8.0), floori(sp.z / 8.0))
		for dy in range(-1, 2):
			for dx in range(-1, 2):
				visited[cur_c + Vector2i(dx, dy)] = true
		scout.set_meta("visited_tiles", visited)

	# Collect other active auto-scouts' destinations so multiple scouts split up cleanly.
	var other_goals: Array[Vector3] = []
	for u in units_for(scout.team):
		if is_instance_valid(u) and not u.dead and u != scout and u.auto_scout:
			other_goals.append(u._target_pos)

	var foe_t := foe_team_of(scout.team)
	var foes: Array[RTSUnit] = units_for(foe_t)
	var foe_blds: Array[RTSBuilding] = get_buildings_for(foe_t)

	var unexplored: Array[Dictionary] = []
	var fogged: Array[Dictionary] = []
	var step := 2
	for y in range(2, map_data.height - 2, step):
		for x in range(2, map_data.width - 2, step):
			if RTSPathGrid.BLOCKING_TERRAIN.has(str(terrain_layer[y][x])):
				continue
			var cell := Vector2i(x, y)
			if occupied_cells.has(cell):
				continue
			var pos := map_data.grid_to_world(cell, int(elevation[y][x]))
			if not path_grid.is_free(path_grid.to_cell(pos)):
				continue
			var dist := sp.distance_to(pos)
			if dist < 6.0:
				continue
			var score := dist
			# Steer clear of threatening enemy units & enemy buildings.
			for e in foes:
				if is_instance_valid(e) and not e.dead and (not is_local or e.visible):
					if e.global_position.distance_to(pos) < 14.0:
						score += 45.0
						break
			for eb in foe_blds:
				if is_instance_valid(eb) and (not is_local or eb.visible):
					if eb.global_position.distance_to(pos) < 15.0:
						score += 45.0
						break
			# Deconflict with other auto-scouts.
			for og in other_goals:
				if og.distance_to(pos) < 18.0:
					score += 30.0
			var is_exp := false
			if not use_tile_memory:
				is_exp = fog != null and fog.is_explored(pos)
			else:
				is_exp = visited.has(Vector2i(floori(pos.x / 8.0), floori(pos.z / 8.0)))
			if not is_exp:
				unexplored.append({"pos": pos, "score": score})
			elif dist >= 16.0 and (not is_local or fog == null or not fog.is_visible_at(pos)):
				fogged.append({"pos": pos, "score": score})

	var pool: Array[Dictionary] = unexplored if not unexplored.is_empty() else fogged
	if pool.is_empty():
		return null
	pool.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) < float(b["score"]))
	var top_n := mini(pool.size(), 3 if not unexplored.is_empty() else 12)
	var pick_idx := randi() % top_n
	if use_tile_memory and unexplored.is_empty():
		visited.clear()  # full sweep complete: start a fresh patrol sweep
	return pool[pick_idx]["pos"]


func hold_selected_units() -> void:
	attack_move_armed = false
	attack_ground_armed = false
	var own: Array[RTSUnit] = []
	for u in selected_units:
		if is_instance_valid(u) and not u.dead and u.team == _active_local_team:
			own.append(u)
	if not own.is_empty():
		cmd_hold(own)
	selection_changed.emit(selected_units, selected_building)


func issue_attack_ground_to(world_pos: Vector3) -> void:
	attack_ground_armed = false
	var mine: Array[RTSUnit] = []
	for u in selected_units:
		if is_instance_valid(u) and not u.dead and u.team == _active_local_team and u.can_attack_ground():
			mine.append(u)
	if not mine.is_empty():
		cmd_attack_ground(mine, world_pos)
		_show_move_marker(world_pos, OrderMarker.Kind.ATTACK, 2.8)


func issue_attack_move_to(world_pos: Vector3) -> void:
	attack_move_armed = false
	attack_ground_armed = false
	var mine: Array[RTSUnit] = []
	for u in selected_units:
		if is_instance_valid(u) and not u.dead and u.team == _active_local_team:
			mine.append(u)
	if mine.is_empty():
		return
	cmd_attack_move(mine, world_pos)
	_show_move_marker(world_pos, OrderMarker.Kind.ATTACK_MOVE, 0.0)


func arrange_selected_formation(spread: float = 1.35, cols_override: int = 0) -> void:
	var mine: Array[RTSUnit] = []
	var sum := Vector3.ZERO
	for u in selected_units:
		if is_instance_valid(u) and not u.dead and u.team == _active_local_team:
			mine.append(u)
			sum += u.global_position
	if mine.size() < 2:
		return
	var centroid := sum / float(mine.size())
	centroid.y = 0.0
	cmd_formation(mine, spread, cols_override)
	_show_move_marker(centroid)


## Active villager counts per resource + idle villager and idle military tallies.
func worker_breakdown(p_team: int = -1) -> Dictionary:
	if p_team < 0:
		p_team = _active_local_team
	var out := {
		"food": 0,
		"wood": 0,
		"stone": 0,
		"gold": 0,
		"build": 0,
		"idle": 0,
		"idle_military": 0,
	}
	var cli := is_multiplayer_client()
	for u in units_for(p_team):
		if not is_instance_valid(u) or u.dead or u.team != p_team:
			continue
		if cli:
			if u.unit_type == "villager":
				if u._net_garrisoned:
					continue
				match u._net_activity:
					RTSUnit.NET_ACT_BUILD:
						out["build"] += 1
					RTSUnit.NET_ACT_GATHER_FOOD, RTSUnit.NET_ACT_CARRY_FOOD:
						out["food"] += 1
					RTSUnit.NET_ACT_GATHER_WOOD, RTSUnit.NET_ACT_CARRY_WOOD:
						out["wood"] += 1
					RTSUnit.NET_ACT_GATHER_STONE, RTSUnit.NET_ACT_CARRY_STONE:
						out["stone"] += 1
					RTSUnit.NET_ACT_GATHER_GOLD, RTSUnit.NET_ACT_CARRY_GOLD:
						out["gold"] += 1
					RTSUnit.NET_ACT_IDLE:
						out["idle"] += 1
					_:
						pass
			elif u.is_military():
				if not u._net_garrisoned and u._net_activity == RTSUnit.NET_ACT_IDLE:
					out["idle_military"] += 1
			continue
		if u.unit_type == "villager":
			if u.is_hiding():
				continue
			if u.is_idle():
				out["idle"] += 1
			elif u._build_target != null and is_instance_valid(u._build_target) and u._build_target.constructing:
				out["build"] += 1
			elif u._gather_target != null and is_instance_valid(u._gather_target):
				var rt := str(u._gather_target.resource_type)
				if out.has(rt):
					out[rt] += 1
			elif u._drop_target != null and out.has(u.carry_type):
				out[u.carry_type] += 1
			elif u.is_idle():
				out["idle"] += 1
		elif u.is_military():
			if u.garrisoned == null and u.attack_target == null and not u._is_moving:
				out["idle_military"] += 1
	return out


func idle_military_units() -> Array[RTSUnit]:
	var out: Array[RTSUnit] = []
	var cli := is_multiplayer_client()
	for u in local_units():
		if is_instance_valid(u) and not u.dead and u.team == _active_local_team and u.is_military():
			if cli:
				if not u._net_garrisoned and u._net_activity == RTSUnit.NET_ACT_IDLE:
					out.append(u)
			elif u.garrisoned == null and u.attack_target == null and not u._is_moving:
				out.append(u)
	return out


func _update_pop_count() -> void:
	_update_pop_count_for(TeamColors.PLAYER)
	_update_pop_count_for(TeamColors.ENEMY)


func _update_pop_count_for(team: int) -> void:
	var rm := res_mgr_for(team)
	if rm != null:
		rm.set_population(pop_count(team), rm.pop_cap)


## Population in use: every unit.
func pop_count(team: int) -> int:
	return units_for(team).size()


func _clear_building_selection() -> void:
	if selected_building != null:
		selected_building.is_selected = false
		selected_building = null
	selected_resource = null


## ------------------------------------------------------------- bell ----

## Half the side of a building's footprint, in metres.
func garrison_half(b: RTSBuilding) -> float:
	return float(maxi(b.data.footprint.x, b.data.footprint.y)) * map_data.tile_size * 0.5


## A point just outside a building's footprint, at this angle from its centre.
func garrison_point(b: RTSBuilding, angle: float) -> Vector3:
	var entry: Variant = b.marker_point(["Entry"])
	if entry != null:  # walk up to the door
		var jit := (float(posmod(hash(b.net_id * 19 + roundi(angle * 100.0)), 121)) - 60.0) * 0.01 if is_multiplayer_match() else randf_range(-0.6, 0.6)
		var e := (entry as Vector3) + b.global_transform.basis * Vector3(jit, 0.0, 0.0)
		return Vector3(e.x, 0.0, e.z)
	var r := garrison_half(b) + 1.5
	return Vector3(b.global_position.x + cos(angle) * r, 0.0, b.global_position.z + sin(angle) * r)


## Lived-in houses: one House smokes per HOUSEHOLD villagers out working, the ones nearest
## the Town Center first (so smoke does not hop between houses). No villagers out (all
## gone, or all sheltering at the bell) means cold chimneys. Runs on host and guest alike,
## from what each sees, once a second.
const HOUSEHOLD := 5
var _house_smoke_t := 0.0


func _update_house_smoke() -> void:
	for team in [TeamColors.PLAYER, TeamColors.ENEMY]:
		var out := 0
		for u in units_for(team):
			if is_instance_valid(u) and not u.dead and u.unit_type == "villager" and u.garrisoned == null and not u._net_garrisoned:
				out += 1
		var houses: Array[RTSBuilding] = []
		var tc_pos := Vector3.INF
		for b in get_buildings_for(team):
			if not is_instance_valid(b) or b.demolishing or b.data == null:
				continue
			if b.data.id == "HS":
				houses.append(b)
			elif b.data.id == "TC" and tc_pos == Vector3.INF:
				tc_pos = b.global_position
		if houses.is_empty():
			continue
		if tc_pos != Vector3.INF:
			houses.sort_custom(func(a: RTSBuilding, c: RTSBuilding) -> bool:
				return a.global_position.distance_squared_to(tc_pos) < c.global_position.distance_squared_to(tc_pos))
		var lit := ceili(float(out) / float(HOUSEHOLD))
		for i in houses.size():
			houses[i].lived_in = i < lit


func bell_active(team: int = -1) -> bool:
	if team < 0:
		team = _active_local_team
	if is_multiplayer_client():
		for b in get_buildings_for(team):
			if is_instance_valid(b) and not b.demolishing and b.data != null and b.data.id == "TC" and b.sheltered > 0:
				return true
		for u in units_for(team):
			if is_instance_valid(u) and not u.dead and u._net_garrisoned:
				return true
		return false
	for u in units_for(team):
		if _in_town_center(u):
			return true
	return false


## Hiding in (or heading for) a Town Center: the bell's shelter, not a tower garrison.
func _in_town_center(u: RTSUnit) -> bool:
	var b: RTSBuilding = u.garrisoned if u.garrisoned != null else u._garrison_to
	return b != null and is_instance_valid(b) and b.data.id == "TC"


## The bell (B). Ring it: every villager walks to the nearest finished Town Center and hides
## inside. Ring it again (Return to work): each comes out where it stood and resumes its gathering. Returns a message for the HUD ("" = nothing to say).
func ring_bell(team: int = -1) -> String:
	if team < 0:
		team = _active_local_team
	var team_units := units_for(team)
	if bell_active(team):
		for u in team_units:
			if not _in_town_center(u):
				continue
			if u.garrisoned != null:
				u.leave_home()
			else:
				u.abort_hide()
		return "Villagers return to work"
	var tcs: Array[RTSBuilding] = []
	for b in get_buildings_for(team):
		if b.data.id == "TC" and not b.constructing and not b.demolishing:
			tcs.append(b)
	if tcs.is_empty():
		return "No Town Center to take shelter in"
	var sent := 0
	for u in team_units.duplicate():
		if u.unit_type != "villager" or u.dead or u.garrisoned != null:
			continue
		var best: RTSBuilding = tcs[0]
		for tc in tcs:
			if tc.global_position.distance_squared_to(u.global_position) < best.global_position.distance_squared_to(u.global_position):
				best = tc
		if team == _active_local_team:
			selected_units.erase(u)
			u.is_selected = false
		u.start_hide(best)
		sent += 1
	if team == _active_local_team:
		selection_changed.emit(selected_units, selected_building)
	return "Villagers take shelter in the Town Center" if sent > 0 else "No Villagers to shelter"


## --------------------------------------------------------------- garrison ----
## Buildings with a "garrison" block (data/buildings.json; the Watch Tower) take units in.

func garrison_spec(b: RTSBuilding) -> Dictionary:
	return GameData.building(b.data.id).get("garrison", {})


func garrison_capacity(b: RTSBuilding) -> int:
	var gs := garrison_spec(b)
	if gs.is_empty():
		return 0
	return int(gs.get("capacity_age3", gs["capacity"])) if b.age() >= 3 else int(gs["capacity"])


## Units inside plus those on their way in.
func garrison_claimed(b: RTSBuilding) -> int:
	var n := 0
	for u in units_for(b.team):
		if u.garrisoned == b or u._garrison_to == b:
			n += 1
	return n


## Right-click a finished garrisonable building: the selected units that may go in walk to it
## and enter, up to its free room. Returns how many were sent.
func order_garrison(b: RTSBuilding) -> int:
	var gs := garrison_spec(b)
	if gs.is_empty() or b.constructing or b.demolishing or b.team != _active_local_team:
		return 0
	var room := garrison_capacity(b) - garrison_claimed(b)
	var sent := 0
	for u in selected_units.duplicate():
		if room <= 0:
			break
		if not is_instance_valid(u) or u.dead or u.team != _active_local_team or u.garrisoned != null or not gs.get("units", []).has(u.unit_type):
			continue
		u.start_hide(b)
		room -= 1
		sent += 1
	return sent


## Ungarrison: everyone inside comes out in front of the building.
func ungarrison(b: RTSBuilding) -> int:
	var n := 0
	for u in units_for(b.team).duplicate():
		if u.garrisoned == b:
			var a := b.rotation.y + PI * 0.5 + (n - 2) * 0.5
			u.leave(garrison_point(b, a))
			if b.rally_point != null:
				u.move_to(b.rally_point)
			n += 1
	return n


## Anyone inside (or walking to) a building that is about to go: put them back outside.
func eject_units(b: RTSBuilding) -> void:
	for u in units_for(b.team):
		if u.garrisoned == b:
			u.leave_home()
		elif u._garrison_to == b:
			u.cancel_hide()


## Villagers assigned to a node: all of them (working, walking to it or carrying a load
## to the drop-off) and how many are working on it right now.
func gatherers_on(node: RTSResourceNode) -> Dictionary:
	var assigned := 0
	var carrying := 0
	for u in local_units():
		if is_instance_valid(u) and not u.dead and u._gather_target == node:
			assigned += 1
			if u._drop_target != null:
				carrying += 1
	return {"assigned": assigned, "working": node.gatherer_count(), "carrying": carrying}


func _add_unit_collider(unit: RTSUnit, radius: float, height: float) -> void:
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = radius
	cap.height = height
	col.shape = cap
	col.position = Vector3(0.0, height * 0.5, 0.0)
	unit.add_child(col)


func _build_move_marker() -> void:
	_move_marker = OrderMarker.new()
	_move_marker.name = "OrderMarker"
	add_child(_move_marker)


## Destination effect for an order: OrderMarker.Kind MOVE, ATTACK_MOVE, ATTACK, GATHER or BUILD.
func _show_move_marker(pos: Vector3, kind: OrderMarker.Kind = OrderMarker.Kind.MOVE, height: float = 0.0) -> void:
	if _move_marker != null:
		_move_marker.show_at(pos, kind, height)
	# Light the spot for the marker's life, so the effect reads even in unexplored ground.
	if fog != null:
		fog.reveal_for(pos, 3.0, OrderMarker.LIFE)








func _find_animation_player(node: Node) -> AnimationPlayer:
	if node is AnimationPlayer:
		return node
	for c in node.get_children():
		var f := _find_animation_player(c)
		if f != null:
			return f
	return null


func resource_manager() -> ResourceManager:
	return _resource_mgr


# ---------------------------------------------- multiplayer command layer ----

func _resolve_own_units(uids: Variant, team: int) -> Array[RTSUnit]:
	var out: Array[RTSUnit] = []
	if not (uids is Array):
		return out
	for raw in uids:
		var u := unit_by_net_id(int(raw))
		if u != null and not u.dead and u.team == team:
			out.append(u)
	return out


func _exec_move(unit_list: Array[RTSUnit], center: Vector3) -> void:
	var count := unit_list.size()
	if count == 0:
		return
	var cols := ceili(sqrt(float(count)))
	var rows := ceili(float(count) / float(cols))
	var spacing := 1.25
	for i in range(count):
		var col := i % cols
		var row := i / cols
		var ox := (float(col) - float(cols - 1) * 0.5) * spacing
		var oz := (float(row) - float(rows - 1) * 0.5) * spacing
		unit_list[i].move_to(center + Vector3(ox, 0.0, oz))


func _exec_attack_move(unit_list: Array[RTSUnit], world_pos: Vector3) -> void:
	var count := unit_list.size()
	if count == 0:
		return
	var cols := ceili(sqrt(float(count)))
	var rows := ceili(float(count) / float(cols))
	var spacing := 1.25
	for i in range(count):
		var col := i % cols
		var row := i / cols
		var ox := (float(col) - float(cols - 1) * 0.5) * spacing
		var oz := (float(row) - float(rows - 1) * 0.5) * spacing
		unit_list[i].attack_move(world_pos + Vector3(ox, 0.0, oz))


func _exec_formation(unit_list: Array[RTSUnit], spread: float, cols_override: int) -> void:
	var count := unit_list.size()
	if count < 2:
		return
	var sum := Vector3.ZERO
	for u in unit_list:
		sum += u.global_position
	var centroid := sum / float(count)
	centroid.y = 0.0
	var cols := cols_override if cols_override > 0 else maxi(2, ceili(float(count) / 2.0))
	var rows := ceili(float(count) / float(cols))
	for i in range(count):
		var col := i % cols
		var row := i / cols
		var ox := (float(col) - float(cols - 1) * 0.5) * spread
		var oz := (float(row) - float(rows - 1) * 0.5) * spread
		unit_list[i].move_to(centroid + Vector3(ox, 0.0, oz))


func _exec_gather(unit_list: Array[RTSUnit], r: RTSResourceNode, team: int) -> void:
	if r == null or not is_instance_valid(r) or r.amount_remaining <= 0:
		return
	var rm := res_mgr_for(team)
	var assigned := 0
	if r.max_gatherers > 0:
		for v in units_for(team):
			if is_instance_valid(v) and not v.dead and v.unit_type == "villager" and v._gather_target == r:
				assigned += 1
	for u in unit_list:
		if u.unit_type != "villager":
			continue
		if r.max_gatherers > 0 and u._gather_target != r and assigned >= r.max_gatherers:
			continue
		if u._gather_target != r:
			assigned += 1
		u.gather_from(r, rm)


func cast_wuxia_skill_for_team(team: int, skill_id: String, _cost_hint: int = 0) -> Dictionary:
	const SKILL_COSTS := {"banner": 15, "mandate": 20, "sweep": 25}
	if not SKILL_COSTS.has(skill_id):
		return {"ok": false, "err": "Unknown command skill"}
	var rm := res_mgr_for(team)
	var cost := int(SKILL_COSTS[skill_id])
	if rm == null or rm.jade < cost:
		return {"ok": false, "err": "Need %d Jade" % cost}
	rm.spend({"jade": cost})
	match skill_id:
		"banner":
			var healed := 0
			for u in units_for(team):
				if is_instance_valid(u) and not u.dead and u.hp < u.max_hp:
					u.hp = mini(u.max_hp, u.hp + maxi(10, roundi(float(u.max_hp) * 0.25)))
					u._update_bar()
					healed += 1
			return {"ok": true, "msg": "Dragon Banner! %d units rallied & healed" % healed, "good": true, "pos": null}
		"mandate":
			for b in get_buildings_for(team):
				if is_instance_valid(b) and not b.demolishing:
					if b.constructing:
						b.build_progress = minf(0.99, b.build_progress + 0.25)
					elif not b.queue.is_empty():
						b.queue[0]["elapsed"] = minf(float(b.queue[0]["time"]) - 0.1, float(b.queue[0]["elapsed"]) + float(b.queue[0]["time"]) * 0.25)
			return {"ok": true, "msg": "Imperial Mandate! Production surged +25% & 25s decree active", "good": true, "pos": null}
		"sweep":
			var anchors: Array[Vector3] = []
			for u in units_for(team):
				if is_instance_valid(u) and not u.dead:
					anchors.append(u.global_position)
			for b in get_buildings_for(team):
				if is_instance_valid(b) and not b.demolishing:
					anchors.append(b.global_position)
			var hit := 0
			var hit_pos: Variant = null
			for e in units_for(foe_team_of(team)).duplicate():
				if not is_instance_valid(e) or e.dead:
					continue
				var near := false
				for ap in anchors:
					if e.global_position.distance_to(ap) <= 10.0:
						near = true
						break
				if near:
					e.take_damage(35, null)
					hit += 1
					hit_pos = e.global_position
			var msg := "Guandao Sweep struck %d enemies!" % hit if hit > 0 else "Guandao Sweep unleashed (no enemies within 10m)"
			return {"ok": true, "msg": msg, "good": hit > 0, "pos": hit_pos}
	return {"ok": false, "err": "Unknown skill"}


func _net_submit(cmd: Dictionary) -> String:
	var n := net()
	if n == null:
		return "No network"
	return str(n.call("submit_command", cmd))


func cmd_move(list: Array, pos: Vector3) -> void:
	_order_voice(list, "ack")
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty():
			_net_submit({"op": "move", "uids": uids, "pos": pos})
		return
	var own: Array[RTSUnit] = []
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead:
			own.append(u)
	_exec_move(own, pos)


func cmd_attack(list: Array, target: Node3D) -> void:
	if target == null or not is_instance_valid(target):
		return
	_order_voice(list, "attack")
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if uids.is_empty():
			return
		if target is RTSUnit and (target as RTSUnit).net_id > 0:
			_net_submit({"op": "attack", "uids": uids, "tk": "unit", "tid": (target as RTSUnit).net_id})
		elif target is RTSBuilding and (target as RTSBuilding).net_id > 0:
			_net_submit({"op": "attack", "uids": uids, "tk": "bld", "tid": (target as RTSBuilding).net_id})
		return
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead:
			u.attack(target)


func cmd_attack_move(list: Array, pos: Vector3) -> void:
	_order_voice(list, "attack")
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty():
			_net_submit({"op": "attack_move", "uids": uids, "pos": pos})
		return
	var own: Array[RTSUnit] = []
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead:
			own.append(u)
	_exec_attack_move(own, pos)


func cmd_attack_ground(list: Array, pos: Vector3) -> void:
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty():
			_net_submit({"op": "attack_ground", "uids": uids, "pos": pos})
		return
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead and u.can_attack_ground():
			u.attack_ground(pos)


func cmd_gather(list: Array, res_node: RTSResourceNode) -> void:
	if res_node == null or not is_instance_valid(res_node):
		return
	_order_voice(list, "ack")
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty() and res_node.net_id > 0:
			_net_submit({"op": "gather", "uids": uids, "rid": res_node.net_id})
		return
	var own: Array[RTSUnit] = []
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead:
			own.append(u)
	if not own.is_empty():
		_exec_gather(own, res_node, own[0].team)


func cmd_build(list: Array, b: RTSBuilding) -> void:
	if b == null or not is_instance_valid(b):
		return
	_order_voice(list, "build")
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty() and b.net_id > 0:
			_net_submit({"op": "build", "uids": uids, "bid": b.net_id})
		return
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead and u.unit_type == "villager":
			u.build(b)


func cmd_garrison(list: Array, b: RTSBuilding) -> void:
	if b == null or not is_instance_valid(b):
		return
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty() and b.net_id > 0:
			_net_submit({"op": "garrison", "uids": uids, "bid": b.net_id})
		return
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead and u.garrisoned == null:
			u.start_hide(b)


func cmd_ungarrison(b: RTSBuilding) -> String:
	if b == null or not is_instance_valid(b):
		return "Invalid building"
	if is_multiplayer_match():
		if b.net_id <= 0:
			return "Invalid building"
		return _net_submit({"op": "ungarrison", "bid": b.net_id})
	return "" if ungarrison(b) > 0 else "Nobody inside"


func cmd_ring_bell() -> String:
	_bell_sound(bell_active(_active_local_team))
	if is_multiplayer_match():
		return _net_submit({"op": "ring_bell"})
	return ring_bell(_active_local_team)


## Bell (villagers hide) or all-clear horn (back to work), plus a villager's call. Played
## locally before the order goes out, so a LAN guest hears it too.
func _bell_sound(was_hiding: bool) -> void:
	var has_tc := false
	for b in get_buildings_for(_active_local_team):
		if is_instance_valid(b) and b.data != null and b.data.id == "TC" and not b.constructing and not b.demolishing:
			has_tc = true
			break
	if not has_tc and not was_hiding:
		return
	Sfx.ui("all_clear" if was_hiding else "bell_alarm")
	Sfx.team_voice(_active_local_team, "villager", "work" if was_hiding else "hide")


func cmd_stop(list: Array) -> void:
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty():
			_net_submit({"op": "stop", "uids": uids})
		return
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead:
			u.stop_moving()


func cmd_hold(list: Array) -> void:
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty():
			_net_submit({"op": "hold", "uids": uids})
		return
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead:
			if u.is_military():
				u.stance = "hold"
			u.stop_moving()


func cmd_stance(list: Array, new_stance: String) -> void:
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty():
			_net_submit({"op": "stance", "uids": uids, "stance": new_stance})
		return
	var changed := false
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead and u.is_military():
			u.stance = new_stance
			changed = true
	if changed:
		selection_changed.emit(selected_units, selected_building)


func cmd_formation(list: Array, spread: float = 1.35, cols_override: int = 0) -> void:
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if uids.size() >= 2:
			_net_submit({"op": "formation", "uids": uids, "spread": spread, "cols": cols_override})
		return
	var own: Array[RTSUnit] = []
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead:
			own.append(u)
	_exec_formation(own, spread, cols_override)


func cmd_auto_scout(list: Array, on: bool) -> void:
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty():
			_net_submit({"op": "auto_scout", "uids": uids, "on": on})
		return
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead and u.unit_type == "scout":
			u.set_auto_scout(on)


func cmd_auto_heal(list: Array, on: bool) -> void:
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty():
			_net_submit({"op": "auto_heal", "uids": uids, "on": on})
		return
	for item in list:
		var u := item as RTSUnit
		if u != null and is_instance_valid(u) and not u.dead:
			u.auto_heal = on


func cmd_scout_step(scout: RTSUnit, pos: Vector3) -> void:
	if scout == null or not is_instance_valid(scout) or scout.dead:
		return
	if is_multiplayer_match():
		if scout.net_id > 0:
			_net_submit({"op": "scout_step", "uid": scout.net_id, "pos": pos})
		return
	scout._scout_move_to(pos)


func cmd_kill_units(list: Array) -> void:
	if is_multiplayer_match():
		var uids := _unit_ids(list)
		if not uids.is_empty():
			_net_submit({"op": "kill_units", "uids": uids})
		return
	kill_units(list)


func cmd_set_rally(b: RTSBuilding, pos: Vector3) -> void:
	if b == null or not is_instance_valid(b):
		return
	if is_multiplayer_match():
		if b.net_id > 0:
			_net_submit({"op": "set_rally", "bid": b.net_id, "pos": pos})
		return
	b.rally_point = pos


func cmd_place_building(id: String, cell: Vector2i, turns: int, builder_uids: Array = []) -> String:
	if is_multiplayer_match():
		var uids_copy: Array[int] = []
		for raw in builder_uids:
			uids_copy.append(int(raw))
		return _net_submit({"op": "place_building", "id": id, "cell": cell, "turns": turns, "builder_uids": uids_copy})
	var placed := place_building_for(id, cell, turns, _active_local_team)
	if placed == null:
		return "Cannot place building here"
	for raw in builder_uids:
		var bu := unit_by_net_id(int(raw))
		if bu != null and not bu.dead and bu.team == placed.team and bu.unit_type == "villager":
			bu.build(placed)
	return ""


func cmd_queue_train(b: RTSBuilding, kind: String) -> String:
	if b == null or not is_instance_valid(b):
		return "Invalid building"
	if is_multiplayer_match():
		if b.net_id <= 0:
			return "Invalid building"
		return _net_submit({"op": "queue_train", "bid": b.net_id, "kind": kind})
	return queue_train(b, kind)


func cmd_queue_research(b: RTSBuilding, tech_id: String) -> String:
	if b == null or not is_instance_valid(b):
		return "Invalid building"
	if is_multiplayer_match():
		if b.net_id <= 0:
			return "Invalid building"
		return _net_submit({"op": "queue_research", "bid": b.net_id, "tech_id": tech_id})
	return queue_research(b, tech_id)


func cmd_queue_upgrade(b: RTSBuilding) -> String:
	if b == null or not is_instance_valid(b):
		return "Invalid building"
	if is_multiplayer_match():
		if b.net_id <= 0:
			return "Invalid building"
		return _net_submit({"op": "queue_upgrade", "bid": b.net_id})
	return queue_upgrade(b)


func cmd_queue_repair(b: RTSBuilding) -> String:
	if b == null or not is_instance_valid(b):
		return "Invalid building"
	if is_multiplayer_match():
		if b.net_id <= 0:
			return "Invalid building"
		return _net_submit({"op": "queue_repair", "bid": b.net_id})
	return queue_repair(b)


func cmd_cancel_job(b: RTSBuilding, index: int) -> void:
	if b == null or not is_instance_valid(b):
		return
	if is_multiplayer_match():
		if b.net_id > 0:
			_net_submit({"op": "cancel_job", "bid": b.net_id, "idx": index})
		return
	cancel_job(b, index)


func cmd_move_site(b: RTSBuilding, cell: Vector2i, turns: int) -> String:
	if b == null or not is_instance_valid(b):
		return "Invalid building"
	if is_multiplayer_match():
		if b.net_id <= 0:
			return "Invalid building"
		return _net_submit({"op": "move_site", "bid": b.net_id, "cell": cell, "turns": turns})
	var moved := move_site(b, cell, turns)
	return "" if moved != null else "Cannot move here"


func cmd_demolish(b: RTSBuilding) -> void:
	if b == null or not is_instance_valid(b):
		return
	if is_multiplayer_match():
		if b.net_id > 0:
			_net_submit({"op": "demolish", "bid": b.net_id})
		return
	demolish(b)


func cmd_market_trade(team: int, trade_op: String, res: String, res2: String = "") -> String:
	if is_multiplayer_match():
		return _net_submit({"op": "market_trade", "trade_op": trade_op, "res": res, "res2": res2})
	return market_trade(team, trade_op, res, res2)


func cmd_farm_replant(b: RTSBuilding) -> String:
	if b == null or not is_instance_valid(b) or b.farm == null:
		return ""
	if is_multiplayer_match():
		if b.net_id <= 0:
			return "Invalid farm"
		return _net_submit({"op": "farm_replant", "bid": b.net_id})
	return b.farm.replant()


func cmd_farm_auto_replant(b: RTSBuilding, on: bool) -> String:
	if b == null or not is_instance_valid(b) or b.farm == null:
		return ""
	if is_multiplayer_match():
		if b.net_id <= 0:
			return "Invalid farm"
		return _net_submit({"op": "farm_auto_replant", "bid": b.net_id, "on": on})
	b.farm.auto_replant = on
	return ""


func cmd_set_building_auto_repair(b: RTSBuilding, on: bool) -> String:
	if b == null or not is_instance_valid(b):
		return "Invalid building"
	if is_multiplayer_match():
		if b.net_id <= 0:
			return "Invalid building"
		return _net_submit({"op": "set_building_auto_repair", "bid": b.net_id, "on": on})
	b.auto_repair = on
	return ""


func cmd_cast_wuxia_skill(skill_id: String, cost: int) -> String:
	if is_multiplayer_match():
		return _net_submit({"op": "cast_wuxia", "skill_id": skill_id, "cost": cost})
	var res := cast_wuxia_skill_for_team(_active_local_team, skill_id, cost)
	return "" if bool(res.get("ok", false)) else str(res.get("err", "Failed"))


func apply_network_command(cmd: Dictionary, is_authority: bool) -> Dictionary:
	var team := int(cmd.get("team", TeamColors.PLAYER))
	if team != TeamColors.PLAYER and team != TeamColors.ENEMY:
		return {"ok": false, "err": "Invalid team"}
	var op := str(cmd.get("op", ""))
	var out_cmd := cmd.duplicate(true)

	match op:
		"move":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			if own.is_empty():
				return {"ok": false, "err": ""}
			_exec_move(own, cmd.get("pos", Vector3.ZERO))
			return {"ok": true, "broadcast": out_cmd}
		"attack":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			var tk := str(cmd.get("tk", ""))
			var tid := int(cmd.get("tid", 0))
			var tgt: Node3D = null
			if tk == "unit":
				var tu := unit_by_net_id(tid)
				if tu != null and not tu.dead and tu.team != team:
					tgt = tu
			elif tk == "bld":
				var tb := building_by_net_id(tid)
				if tb != null and not tb.demolishing and tb.team != team:
					tgt = tb
			if own.is_empty() or tgt == null:
				return {"ok": false, "err": ""}
			for u in own:
				u.attack(tgt)
			return {"ok": true, "broadcast": out_cmd}
		"attack_move":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			if own.is_empty():
				return {"ok": false, "err": ""}
			_exec_attack_move(own, cmd.get("pos", Vector3.ZERO))
			return {"ok": true, "broadcast": out_cmd}
		"attack_ground":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			var gp: Vector3 = cmd.get("pos", Vector3.ZERO)
			var any := false
			for u in own:
				if u.can_attack_ground():
					u.attack_ground(gp)
					any = true
			return {"ok": any, "broadcast": out_cmd, "err": ""}
		"gather":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			var r := resource_by_net_id(int(cmd.get("rid", 0)))
			if own.is_empty() or r == null or r.amount_remaining <= 0:
				return {"ok": false, "err": ""}
			_exec_gather(own, r, team)
			return {"ok": true, "broadcast": out_cmd}
		"build":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if own.is_empty() or b == null or b.demolishing or b.team != team or not b.constructing:
				return {"ok": false, "err": ""}
			for u in own:
				if u.unit_type == "villager":
					u.build(b)
			return {"ok": true, "broadcast": out_cmd}
		"garrison":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if own.is_empty() or b == null or b.demolishing or b.constructing or b.team != team:
				return {"ok": false, "err": ""}
			var gs := garrison_spec(b)
			var room := garrison_capacity(b) - garrison_claimed(b)
			if gs.is_empty() or room <= 0:
				return {"ok": false, "err": "Garrison full"}
			for u in own:
				if room <= 0:
					break
				if u.garrisoned == null and gs.get("units", []).has(u.unit_type):
					u.start_hide(b)
					room -= 1
			return {"ok": true, "broadcast": out_cmd}
		"ungarrison":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.team != team:
				return {"ok": false, "err": "Not your building"}
			var n := ungarrison(b)
			if n == 0:
				return {"ok": false, "err": "Nobody inside"}
			return {"ok": true, "broadcast": out_cmd}
		"ring_bell":
			var msg := ring_bell(team)
			return {"ok": true, "broadcast": out_cmd, "toast": msg, "toast_good": true}
		"stop":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			for u in own:
				u.stop_moving()
			return {"ok": true, "broadcast": out_cmd}
		"hold":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			for u in own:
				if u.is_military():
					u.stance = "hold"
				u.stop_moving()
			return {"ok": true, "broadcast": out_cmd}
		"stance":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			var st := str(cmd.get("stance", ""))
			if not (st in STANCES):
				return {"ok": false, "err": "Invalid stance"}
			for u in own:
				if u.is_military():
					u.stance = st
			net_emit_event({"ev": "unit_meta", "uids": cmd.get("uids", []), "k": "stance", "v": st})
			if team == _active_local_team and not own.is_empty():
				selection_changed.emit(selected_units, selected_building)
			return {"ok": true, "broadcast": out_cmd}
		"formation":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			if own.size() < 2:
				return {"ok": false, "err": ""}
			_exec_formation(own, float(cmd.get("spread", 1.35)), int(cmd.get("cols", 0)))
			return {"ok": true, "broadcast": out_cmd}
		"auto_scout":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			var on := bool(cmd.get("on", false))
			for u in own:
				if u.unit_type == "scout":
					u.set_auto_scout(on)
			if team == _active_local_team and not own.is_empty():
				selection_changed.emit(selected_units, selected_building)
			return {"ok": true, "broadcast": out_cmd}
		"auto_heal":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			var on := bool(cmd.get("on", false))
			for u in own:
				u.auto_heal = on
			net_emit_event({"ev": "unit_meta", "uids": cmd.get("uids", []), "k": "auto_heal", "v": on})
			return {"ok": true, "broadcast": out_cmd}
		"scout_step":
			var u := unit_by_net_id(int(cmd.get("uid", 0)))
			if u == null or u.dead or u.team != team or u.unit_type != "scout":
				return {"ok": false, "err": ""}
			u._scout_move_to(cmd.get("pos", Vector3.ZERO))
			return {"ok": true, "broadcast": out_cmd}
		"kill_units":
			var own := _resolve_own_units(cmd.get("uids", []), team)
			if own.is_empty():
				return {"ok": false, "err": ""}
			kill_units(own)
			return {"ok": true, "broadcast": out_cmd}
		"set_rally":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.demolishing or b.team != team:
				return {"ok": false, "err": "Not your building"}
			b.rally_point = cmd.get("pos", Vector3.ZERO)
			net_emit_event({"ev": "bld_rally", "bid": b.net_id, "pos": b.rally_point})
			return {"ok": true, "broadcast": out_cmd}
		"place_building":
			var id := str(cmd.get("id", ""))
			var raw_cell: Variant = cmd.get("cell", Vector2i.ZERO)
			var cell: Vector2i = raw_cell if raw_cell is Vector2i else Vector2i.ZERO
			var turns := int(cmd.get("turns", 0))
			var forced_bid := 0 if is_authority else int(cmd.get("bld_net_id", 0))
			var bdef: BuildingData = _catalog_by_id.get(id) if team == TeamColors.PLAYER else _enemy_catalog_by_id.get(id, _catalog_by_id.get(id))
			var rm := res_mgr_for(team)
			if bdef == null or rm == null:
				return {"ok": false, "err": "Unknown building"}
			if is_authority and not rm.can_afford(bdef.cost):
				return {"ok": false, "err": "Not enough resources"}
			var placed := place_building_for(id, cell, turns, team, forced_bid)
			if placed == null:
				return {"ok": false, "err": "Cannot place building here"}
			out_cmd["bld_net_id"] = placed.net_id
			for raw_uid in cmd.get("builder_uids", []):
				var bu := unit_by_net_id(int(raw_uid))
				if bu != null and not bu.dead and bu.team == team and bu.unit_type == "villager":
					bu.build(placed)
			return {"ok": true, "broadcast": out_cmd}
		"queue_train":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.demolishing or b.team != team:
				return {"ok": false, "err": "Not your building"}
			var err := queue_train(b, str(cmd.get("kind", "")))
			return {"ok": err.is_empty(), "err": err, "broadcast": out_cmd}
		"queue_research":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.demolishing or b.team != team:
				return {"ok": false, "err": "Not your building"}
			var err := queue_research(b, str(cmd.get("tech_id", "")))
			return {"ok": err.is_empty(), "err": err, "broadcast": out_cmd}
		"queue_upgrade":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.demolishing or b.team != team:
				return {"ok": false, "err": "Not your building"}
			var err := queue_upgrade(b)
			return {"ok": err.is_empty(), "err": err, "broadcast": out_cmd}
		"queue_repair":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.demolishing or b.team != team:
				return {"ok": false, "err": "Not your building"}
			var err := queue_repair(b)
			return {"ok": err.is_empty(), "err": err, "broadcast": out_cmd}
		"cancel_job":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.demolishing or b.team != team:
				return {"ok": false, "err": "Not your building"}
			cancel_job(b, int(cmd.get("idx", 0)))
			return {"ok": true, "broadcast": out_cmd}
		"move_site":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.team != team or not can_move_site(b):
				return {"ok": false, "err": "This site can no longer be moved"}
			var raw_mc: Variant = cmd.get("cell", Vector2i.ZERO)
			var forced_mid := 0 if is_authority else int(cmd.get("bld_net_id", 0))
			var moved := move_site(b, raw_mc if raw_mc is Vector2i else Vector2i.ZERO, int(cmd.get("turns", 0)), forced_mid)
			if moved == null:
				return {"ok": false, "err": "Cannot move here"}
			out_cmd["bld_net_id"] = moved.net_id
			return {"ok": true, "broadcast": out_cmd}
		"demolish":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.demolishing or b.team != team:
				return {"ok": false, "err": "Not your building"}
			demolish(b)
			return {"ok": true, "broadcast": out_cmd}
		"market_trade":
			var err := market_trade(team, str(cmd.get("trade_op", "")), str(cmd.get("res", "")), str(cmd.get("res2", "")))
			if err.is_empty():
				net_emit_event({"ev": "market_sync", "team": team, "mult": market_for(team).mult.duplicate()})
			return {"ok": err.is_empty(), "err": err, "broadcast": out_cmd}
		"farm_replant":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.demolishing or b.team != team or b.farm == null:
				return {"ok": false, "err": "Not your farm"}
			var err := b.farm.replant()
			return {"ok": err.is_empty(), "err": err, "broadcast": out_cmd}
		"farm_auto_replant":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.demolishing or b.team != team or b.farm == null:
				return {"ok": false, "err": "Not your farm"}
			b.farm.auto_replant = bool(cmd.get("on", true))
			net_emit_event({"ev": "farm_auto_replant", "bid": b.net_id, "on": b.farm.auto_replant})
			return {"ok": true, "broadcast": out_cmd}
		"set_building_auto_repair":
			var b := building_by_net_id(int(cmd.get("bid", 0)))
			if b == null or b.demolishing or b.team != team:
				return {"ok": false, "err": "Not your building"}
			b.auto_repair = bool(cmd.get("on", false))
			net_emit_event({"ev": "bld_auto_repair", "bid": b.net_id, "on": b.auto_repair})
			return {"ok": true, "broadcast": out_cmd}
		"cast_wuxia":
			var wres := cast_wuxia_skill_for_team(team, str(cmd.get("skill_id", "")), int(cmd.get("cost", 0)))
			if not bool(wres.get("ok", false)):
				return {"ok": false, "err": str(wres.get("err", "Failed"))}
			net_emit_event({"ev": "wuxia_fx", "team": team, "skill_id": str(cmd.get("skill_id", "")), "msg": str(wres.get("msg", "")), "good": bool(wres.get("good", true))})
			return {"ok": true, "broadcast": out_cmd}
	return {"ok": false, "err": "Unknown command"}


func _send_unit_snapshot() -> void:
	if not is_multiplayer_host():
		return
	var n := net()
	if n == null:
		return
	_unit_snap_seq += 1
	var ids := PackedInt32Array()
	var xz := PackedFloat32Array()
	var hps := PackedInt32Array()
	var sts := PackedInt32Array()
	for list in [units, enemy_units]:
		for u: RTSUnit in list:
			if not is_instance_valid(u) or u.dead or u.net_id <= 0:
				continue
			ids.append(u.net_id)
			xz.append(u.global_position.x)
			xz.append(u.global_position.z)
			xz.append(u.rotation.y)
			hps.append(u.hp)
			sts.append(u.pack_net_state())
	n.call("send_unit_snapshot", {"seq": _unit_snap_seq, "id": ids, "xz": xz, "hp": hps, "st": sts})


func _pack_rm_snapshot(rm: ResourceManager, team: int) -> Dictionary:
	if rm == null:
		return {}
	return {
		"res": PackedInt32Array([rm.food, rm.wood, rm.stone, rm.gold, rm.jade, pop_count(team), rm.pop_cap, rm.current_age]),
		"gt": rm.gathered_total.duplicate(),
	}


func _send_world_snapshot() -> void:
	if not is_multiplayer_host():
		return
	var n := net()
	if n == null:
		return
	var bids := PackedInt32Array()
	var bhps := PackedInt32Array()
	var bmxs := PackedInt32Array()
	var bprs := PackedFloat32Array()
	var bshs := PackedInt32Array()
	var bblds := PackedInt32Array()
	var fbids := PackedInt32Array()
	var fsts := PackedInt32Array()
	var frems := PackedInt32Array()
	var fcaps := PackedInt32Array()
	var ftms := PackedFloat32Array()
	var fhss := PackedInt32Array()
	for blist in [get_buildings(), get_enemy_buildings()]:
		for b: RTSBuilding in blist:
			if not is_instance_valid(b) or b.demolishing or b.net_id <= 0:
				continue
			bids.append(b.net_id)
			bhps.append(b.hp)
			bmxs.append(b.max_hp)
			var pr := -1.0
			if b.constructing:
				pr = b.build_progress
			elif not b.queue.is_empty():
				pr = float(b.queue[0].get("elapsed", 0.0))
			bprs.append(pr)
			bshs.append(b.sheltered)
			bblds.append(b.builders_now if b.constructing else 0)
			if b.farm != null and b.farm.field != null:
				fbids.append(b.net_id)
				fsts.append(int(b.farm.state))
				frems.append(b.farm.field.amount_remaining)
				fcaps.append(b.farm.capacity)
				ftms.append(b.farm.timer)
				fhss.append((1 if b.farm.field.harvestable else 0) | (2 if b.farm.field.seeding else 0))
	var rids := PackedInt32Array()
	var rams := PackedInt32Array()
	for rid_raw in _dirty_res_ids.keys():
		var rid := int(rid_raw)
		var r := resource_by_net_id(rid)
		if r != null and not r.renewable and r.amount_remaining > 0:
			rids.append(rid)
			rams.append(r.amount_remaining)
	_dirty_res_ids.clear()
	n.call("send_world_snapshot", {
		"t": match_elapsed,
		"p": _pack_rm_snapshot(_resource_mgr, TeamColors.PLAYER),
		"e": _pack_rm_snapshot(_enemy_res_mgr, TeamColors.ENEMY),
		"bid": bids, "bhp": bhps, "bmx": bmxs, "bpr": bprs, "bsh": bshs, "bbld": bblds,
		"rid": rids, "ram": rams,
		"fbid": fbids, "fst": fsts, "frem": frems, "fcap": fcaps, "ftm": ftms, "fhs": fhss,
	})


func on_network_resumed() -> void:
	if is_multiplayer_host():
		_send_unit_snapshot()
		_send_world_snapshot()


func build_full_resync_snapshot() -> Dictionary:
	var p_pack := _pack_rm_snapshot(_resource_mgr, TeamColors.PLAYER)
	if _resource_mgr != null:
		p_pack["techs"] = _resource_mgr.researched.keys()
	var e_pack := _pack_rm_snapshot(_enemy_res_mgr, TeamColors.ENEMY)
	if _enemy_res_mgr != null:
		e_pack["techs"] = _enemy_res_mgr.researched.keys()

	var blds: Array = []
	for blist in [get_buildings(), get_enemy_buildings()]:
		for b: RTSBuilding in blist:
			if not is_instance_valid(b) or b.demolishing or b.net_id <= 0 or b.data == null:
				continue
			var farm_d := {}
			if b.farm != null and b.farm.field != null:
				farm_d = {
					"st": int(b.farm.state),
					"rem": b.farm.field.amount_remaining,
					"cap": b.farm.capacity,
					"tm": b.farm.timer,
					"ar": b.farm.auto_replant,
					"hs": (1 if b.farm.field.harvestable else 0) | (2 if b.farm.field.seeding else 0),
				}
			var q_copy: Array[Dictionary] = []
			for jq in b.queue:
				q_copy.append(jq.duplicate(true))
			blds.append({
				"bid": b.net_id,
				"team": b.team,
				"id": b.data.id,
				"cell": b.get_meta("grid_cell", Vector2i.ZERO),
				"turns": int(b.get_meta("grid_turns", 0)),
				"lv": b.level,
				"hp": b.hp,
				"max_hp": b.max_hp,
				"cons": b.constructing,
				"bpr": b.build_progress,
				"bbld": b.builders_now,
				"sh": b.sheltered,
				"ar": b.auto_repair,
				"rally": b.rally_point,
				"q": q_copy,
				"farm": farm_d,
			})

	var u_arr: Array = []
	for ulist in [units, enemy_units]:
		for u: RTSUnit in ulist:
			if not is_instance_valid(u) or u.dead or u.net_id <= 0:
				continue
			u_arr.append({
				"uid": u.net_id,
				"team": u.team,
				"kind": u.unit_type,
				"tier": u.tier,
				"x": u.global_position.x,
				"y": u.global_position.y,
				"z": u.global_position.z,
				"yaw": u.rotation.y,
				"hp": u.hp,
				"max_hp": u.max_hp,
				"st": u.pack_net_state(),
				"stance": u.stance,
				"ah": u.auto_heal,
			})

	var res_map: Dictionary = {}
	var felled_ids: Array[int] = []
	for rid_raw in _resources_by_net_id.keys():
		var rid := int(rid_raw)
		var r := resource_by_net_id(rid)
		if r != null and not r.renewable and r.amount_remaining > 0:
			res_map[rid] = r.amount_remaining
			if r.felled:
				felled_ids.append(rid)

	var chest_pos: Array = []
	for ch in jade_chests:
		if is_instance_valid(ch) and not ch.collected:
			chest_pos.append(ch.global_position)

	return {
		"t": match_elapsed,
		"unit_seq": _unit_snap_seq,
		"p": p_pack,
		"e": e_pack,
		"mk_p": market_for(TeamColors.PLAYER).mult.duplicate(true),
		"mk_e": market_for(TeamColors.ENEMY).mult.duplicate(true),
		"blds": blds,
		"units": u_arr,
		"res": res_map,
		"res_felled": felled_ids,
		"chests": chest_pos,
		"obj": {
			"won": objectives.won if objectives != null else false,
			"lost": objectives.lost if objectives != null else false,
		},
	}


func apply_full_resync(snap: Dictionary) -> void:
	if not is_multiplayer_client():
		return
	match_elapsed = float(snap.get("t", match_elapsed))
	_last_unit_snap_seq = maxi(0, int(snap.get("unit_seq", 0)) - 1)

	var p_pack: Dictionary = snap.get("p", {})
	var e_pack: Dictionary = snap.get("e", {})
	for pair in [[_resource_mgr, p_pack], [_enemy_res_mgr, e_pack]]:
		var rm := pair[0] as ResourceManager
		var pack := pair[1] as Dictionary
		if rm != null and not pack.is_empty():
			for tid_raw in pack.get("techs", []):
				var tid := str(tid_raw)
				if not tid.is_empty():
					rm.researched[tid] = true

	for mk_pair in [[TeamColors.PLAYER, snap.get("mk_p", {})], [TeamColors.ENEMY, snap.get("mk_e", {})]]:
		var mk_raw: Variant = mk_pair[1]
		if mk_raw is Dictionary:
			var mk := market_for(int(mk_pair[0]))
			for k in (mk_raw as Dictionary).keys():
				mk.mult[str(k)] = float((mk_raw as Dictionary)[k])

	# Reconcile buildings (remove destroyed, spawn missing, update levels/queues/farms).
	var blds_raw: Array = snap.get("blds", [])
	var live_bids: Dictionary = {}
	for b_raw in blds_raw:
		if b_raw is Dictionary:
			live_bids[int((b_raw as Dictionary).get("bid", 0))] = true

	for existing_raw in _buildings_by_net_id.keys().duplicate():
		var bid := int(existing_raw)
		if live_bids.has(bid):
			continue
		var ob := building_by_net_id(bid)
		_buildings_by_net_id.erase(bid)
		if ob == null:
			continue
		if ob.farm != null and ob.farm.field != null and ob.farm.field.net_id != 0 and _resources_by_net_id.get(ob.farm.field.net_id) == ob.farm.field:
			_resources_by_net_id.erase(ob.farm.field.net_id)
		_free_footprint(ob)
		_release_footprint_path(ob)
		if selected_building == ob:
			selected_building = null
		ob.queue.clear()
		ob.demolishing = true
		ob.collision_layer = 0
		ob.queue_free()
		if defenses != null:
			defenses.refresh_around(ob)

	for b_raw in blds_raw:
		if not (b_raw is Dictionary):
			continue
		var bd := b_raw as Dictionary
		var bid := int(bd.get("bid", 0))
		if bid <= 0:
			continue
		var team := int(bd.get("team", TeamColors.PLAYER))
		var cons := bool(bd.get("cons", false))
		var b := building_by_net_id(bid)
		if b == null or b.demolishing:
			var raw_cell: Variant = bd.get("cell", Vector2i.ZERO)
			var cell: Vector2i = raw_cell if raw_cell is Vector2i else Vector2i.ZERO
			b = spawn_building_for(str(bd.get("id", "")), cell, int(bd.get("max_hp", 0)), cons, int(bd.get("turns", 0)), team, bid)
		if b == null or b.demolishing:
			continue
		if b.constructing and not cons:
			b.apply_client_construction_finished()
		var lv := int(bd.get("lv", b.level))
		if b.level != lv:
			b.apply_level(lv)
		var rm := res_mgr_for(team)
		if not b.constructing and rm != null and b.data != null:
			b.set_hp_mult(rm.building_hp_mult(b.data.id))
		b.max_hp = maxi(1, int(bd.get("max_hp", b.max_hp)))
		b.hp = clampi(int(bd.get("hp", b.hp)), 1, b.max_hp)
		b.refresh_bar()
		b.set_sheltered_exact(int(bd.get("sh", 0)))
		b.auto_repair = bool(bd.get("ar", false))
		b.rally_point = bd.get("rally", null)
		if b.constructing:
			b.build_progress = clampf(float(bd.get("bpr", 0.0)), 0.0, 0.999)
			b.builders_now = int(bd.get("bbld", 0))
			b._set_clip(b.build_progress)
			b._update_countdown()
		else:
			var next_q: Array[Dictionary] = []
			for jq in bd.get("q", []):
				if jq is Dictionary:
					next_q.append((jq as Dictionary).duplicate(true))
			b.queue = next_q
			b.queue_changed.emit(b)
		var f_raw: Variant = bd.get("farm", {})
		if b.farm != null and b.farm.field != null and f_raw is Dictionary and not (f_raw as Dictionary).is_empty():
			var fd := f_raw as Dictionary
			var hs := int(fd.get("hs", 0))
			b.farm.auto_replant = bool(fd.get("ar", true))
			b.farm.apply_net_farm_state(int(fd.get("st", 0)), int(fd.get("rem", 0)), int(fd.get("cap", 4)), float(fd.get("tm", 0.0)), (hs & 1) != 0, (hs & 2) != 0)
		if defenses != null and b.data != null and (defenses.is_wall(b) or b.data.id == "WT" or defenses.is_gate(b)):
			defenses.refresh_around(b)

	# Reconcile units (remove dead, spawn/promote missing, snap coordinates).
	var u_raw_list: Array = snap.get("units", [])
	var live_uids: Dictionary = {}
	for u_raw in u_raw_list:
		if u_raw is Dictionary:
			live_uids[int((u_raw as Dictionary).get("uid", 0))] = true

	for existing_uid_raw in _units_by_net_id.keys().duplicate():
		var uid := int(existing_uid_raw)
		if live_uids.has(uid):
			continue
		var ou := unit_by_net_id(uid)
		_units_by_net_id.erase(uid)
		if ou != null:
			units_for(ou.team).erase(ou)
			selected_units.erase(ou)
			ou.dead = true
			ou.queue_free()

	for u_raw in u_raw_list:
		if not (u_raw is Dictionary):
			continue
		var ud := u_raw as Dictionary
		var uid := int(ud.get("uid", 0))
		if uid <= 0:
			continue
		var team := int(ud.get("team", TeamColors.PLAYER))
		var kind := str(ud.get("kind", "villager"))
		var tier := int(ud.get("tier", 1))
		var pos := Vector3(float(ud.get("x", 0.0)), float(ud.get("y", 0.0)), float(ud.get("z", 0.0)))
		var yaw := float(ud.get("yaw", 0.0))
		var u := unit_by_net_id(uid)
		var was_sel := false
		if u != null and (u.dead or u.unit_type != kind or u.tier != tier):
			was_sel = u.is_selected and u.team == _active_local_team
			units_for(u.team).erase(u)
			if _units_by_net_id.get(uid) == u:
				_units_by_net_id.erase(uid)
			selected_units.erase(u)
			u.dead = true
			u.queue_free()
			u = null
		if u == null:
			u = spawn_troop(kind, tier, pos, team, uid, false)
			if u != null and was_sel:
				u.is_selected = true
				selected_units.append(u)
		if u == null or u.dead:
			continue
		u.apply_research(res_mgr_for(team))
		u.max_hp = maxi(1, int(ud.get("max_hp", u.max_hp)))
		u.stance = str(ud.get("stance", u.stance))
		u.auto_heal = bool(ud.get("ah", u.auto_heal))
		u._net_has_snap = false
		u.apply_net_snapshot(pos.x, pos.z, yaw, int(ud.get("hp", u.hp)), int(ud.get("st", 0)), self)

	# Reconcile finite resource nodes & uncollected jade chests.
	var res_map: Dictionary = snap.get("res", {})
	var felled_set: Dictionary = {}
	for fid in snap.get("res_felled", []):
		felled_set[int(fid)] = true
	for rid_raw in _resources_by_net_id.keys().duplicate():
		var rid := int(rid_raw)
		var r := resource_by_net_id(rid)
		if r == null or r.renewable:
			continue
		if not res_map.has(rid):
			if r.batch != null and r.batch_index >= 0:
				r.batch.hide_instance(r.batch_index)
			r.amount_remaining = 0
			_on_resource_depleted(r)
			r.queue_free()
		else:
			r.amount_remaining = maxi(1, int(res_map[rid]))
			if felled_set.has(rid) and r.resource_type == "wood" and not r.felled:
				r._fell()

	var chest_pos: Array = snap.get("chests", [])
	for ch in jade_chests.duplicate():
		if not is_instance_valid(ch) or ch.collected:
			jade_chests.erase(ch)
			continue
		var keep := false
		for p_raw in chest_pos:
			if p_raw is Vector3 and ch.global_position.distance_to(p_raw as Vector3) < 1.5:
				keep = true
				break
		if not keep:
			jade_chests.erase(ch)
			ch.queue_free()

	# Restore exact Host resource stocks, ages, population counters, fog, and objectives.
	_apply_rm_snapshot(_resource_mgr, p_pack)
	_apply_rm_snapshot(_enemy_res_mgr, e_pack)
	if fog != null:
		fog._refresh()
	selection_changed.emit(selected_units, selected_building)
	var obj_d: Dictionary = snap.get("obj", {})
	if objectives != null and not obj_d.is_empty():
		if bool(obj_d.get("won", false)):
			objectives.apply_net_match_over(TeamColors.PLAYER)
		elif bool(obj_d.get("lost", false)):
			objectives.apply_net_match_over(TeamColors.ENEMY)


func apply_unit_snapshot(snap: Dictionary) -> void:
	if not is_multiplayer_client():
		return
	var seq := int(snap.get("seq", 0))
	if seq <= _last_unit_snap_seq:
		return
	_last_unit_snap_seq = seq
	var ids: PackedInt32Array = snap.get("id", PackedInt32Array())
	var xz: PackedFloat32Array = snap.get("xz", PackedFloat32Array())
	var hps: PackedInt32Array = snap.get("hp", PackedInt32Array())
	var sts: PackedInt32Array = snap.get("st", PackedInt32Array())
	var count := ids.size()
	if xz.size() < count * 3 or hps.size() < count or sts.size() < count:
		return
	for i in range(count):
		var u := unit_by_net_id(ids[i])
		if u != null and not u.dead:
			var j := i * 3
			u.apply_net_snapshot(xz[j], xz[j + 1], xz[j + 2], hps[i], sts[i], self)


func _apply_rm_snapshot(rm: ResourceManager, pack: Dictionary) -> void:
	if rm == null or pack.is_empty():
		return
	var arr: PackedInt32Array = pack.get("res", PackedInt32Array())
	if arr.size() < 8:
		return
	var changed := (rm.food != arr[0] or rm.wood != arr[1] or rm.stone != arr[2] or rm.gold != arr[3] or rm.jade != arr[4] or rm.pop_used != arr[5] or rm.pop_cap != arr[6])
	rm.food = arr[0]
	rm.wood = arr[1]
	rm.stone = arr[2]
	rm.gold = arr[3]
	rm.jade = arr[4]
	rm.pop_used = arr[5]
	rm.pop_cap = arr[6]
	var gt_in: Variant = pack.get("gt", {})
	if gt_in is Dictionary:
		rm.gathered_total = (gt_in as Dictionary).duplicate()
	if rm.current_age != arr[7]:
		rm.set_age(arr[7])
	if changed:
		rm.resources_changed.emit()


func apply_world_snapshot(snap: Dictionary) -> void:
	if not is_multiplayer_client():
		return
	var srv_t := float(snap.get("t", match_elapsed))
	if absf(match_elapsed - srv_t) > 0.35:
		match_elapsed = srv_t
	else:
		match_elapsed = lerpf(match_elapsed, srv_t, 0.35)
	_apply_rm_snapshot(_resource_mgr, snap.get("p", {}))
	_apply_rm_snapshot(_enemy_res_mgr, snap.get("e", {}))

	var bids: PackedInt32Array = snap.get("bid", PackedInt32Array())
	var bhps: PackedInt32Array = snap.get("bhp", PackedInt32Array())
	var bmxs: PackedInt32Array = snap.get("bmx", PackedInt32Array())
	var bprs: PackedFloat32Array = snap.get("bpr", PackedFloat32Array())
	var bshs: PackedInt32Array = snap.get("bsh", PackedInt32Array())
	var bblds: PackedInt32Array = snap.get("bbld", PackedInt32Array())
	for i in range(bids.size()):
		var b := building_by_net_id(bids[i])
		if b == null or b.demolishing:
			continue
		if i < bmxs.size():
			b.max_hp = maxi(1, bmxs[i])
		if i < bhps.size():
			b.hp = clampi(bhps[i], 0, b.max_hp)
		b.refresh_bar()
		if i < bshs.size():
			b.set_sheltered_exact(bshs[i])
		if b.constructing:
			if i < bprs.size() and bprs[i] >= 0.0:
				b.build_progress = clampf(bprs[i], 0.0, 0.999)
			if i < bblds.size():
				b.builders_now = bblds[i]
		elif not b.queue.is_empty() and i < bprs.size() and bprs[i] >= 0.0:
			var j0 := b.queue[0]
			j0["elapsed"] = clampf(bprs[i], 0.0, maxf(float(j0.get("time", 1.0)) - 0.05, 0.0))

	var rids: PackedInt32Array = snap.get("rid", PackedInt32Array())
	var rams: PackedInt32Array = snap.get("ram", PackedInt32Array())
	for i in range(mini(rids.size(), rams.size())):
		var r := resource_by_net_id(rids[i])
		if r != null and not r.renewable:
			var new_amt := maxi(1, rams[i])
			if r.resource_type == "wood" and not r.felled and new_amt < r.amount_max:
				r._fell()
			r.amount_remaining = new_amt

	var fbids: PackedInt32Array = snap.get("fbid", PackedInt32Array())
	var fsts: PackedInt32Array = snap.get("fst", PackedInt32Array())
	var frems: PackedInt32Array = snap.get("frem", PackedInt32Array())
	var fcaps: PackedInt32Array = snap.get("fcap", PackedInt32Array())
	var ftms: PackedFloat32Array = snap.get("ftm", PackedFloat32Array())
	var fhss: PackedInt32Array = snap.get("fhs", PackedInt32Array())
	for i in range(fbids.size()):
		var fb := building_by_net_id(fbids[i])
		if fb != null and not fb.demolishing and fb.farm != null and i < fhss.size():
			fb.farm.apply_net_farm_state(fsts[i], frems[i], fcaps[i], ftms[i], (fhss[i] & 1) != 0, (fhss[i] & 2) != 0)


func apply_network_event(ev: Dictionary) -> void:
	if not is_multiplayer_client():
		return
	var kind_ev := str(ev.get("ev", ""))
	match kind_ev:
		"unit_spawn":
			var uid := int(ev.get("uid", 0))
			if uid <= 0 or unit_by_net_id(uid) != null:
				return
			spawn_troop(str(ev.get("kind", "villager")), int(ev.get("tier", 1)), ev.get("pos", Vector3.ZERO), int(ev.get("team", TeamColors.PLAYER)), uid, false)
			_update_pop_count()
		"unit_promote":
			var old_uid := int(ev.get("old_uid", 0))
			var new_uid := int(ev.get("new_uid", 0))
			var old_u := unit_by_net_id(old_uid)
			var was_sel := false
			var was_auto_scout := false
			if old_u != null:
				was_sel = old_u.is_selected
				was_auto_scout = old_u.auto_scout
				units_for(old_u.team).erase(old_u)
				if _units_by_net_id.get(old_uid) == old_u:
					_units_by_net_id.erase(old_uid)
				if old_u.team == _active_local_team:
					selected_units.erase(old_u)
				old_u.queue_free()
			if new_uid > 0 and unit_by_net_id(new_uid) == null:
				var nu := spawn_troop(str(ev.get("kind", "infantry")), int(ev.get("tier", 1)), ev.get("pos", Vector3.ZERO), int(ev.get("team", TeamColors.PLAYER)), new_uid, false)
				if nu != null:
					if nu.team == _active_local_team and was_sel:
						nu.is_selected = true
						selected_units.append(nu)
					if was_auto_scout:
						nu.auto_scout = true
					_update_pop_count()
					if nu.team == _active_local_team and was_sel:
						selection_changed.emit(selected_units, selected_building)
		"unit_kill":
			var uid := int(ev.get("uid", 0))
			var u := unit_by_net_id(uid)
			if u == null:
				return
			on_unit_killed(u)
		"bld_place":
			var bid := int(ev.get("bid", 0))
			if bid <= 0 or building_by_net_id(bid) != null:
				return
			var b_id := str(ev.get("id", ""))
			var raw_cell: Variant = ev.get("cell", Vector2i.ZERO)
			var cell: Vector2i = raw_cell if raw_cell is Vector2i else Vector2i.ZERO
			var turns := int(ev.get("turns", 0))
			var team := int(ev.get("team", TeamColors.PLAYER))
			var as_site := bool(ev.get("as_site", true))
			var b := spawn_building_for(b_id, cell, int(ev.get("max_hp", 0)), as_site, turns, team, bid)
			if b != null:
				var lv := int(ev.get("lv", b.level))
				if lv != b.level:
					b.apply_level(lv)
				if ev.has("max_hp"):
					b.max_hp = maxi(1, int(ev["max_hp"]))
				if ev.has("hp"):
					b.hp = clampi(int(ev["hp"]), 1, b.max_hp)
				b.refresh_bar()
		"bld_done":
			var b := building_by_net_id(int(ev.get("bid", 0)))
			if b == null or b.demolishing:
				return
			b.apply_client_construction_finished()
			var lv := int(ev.get("lv", b.level))
			if b.level != lv:
				b.apply_level(lv)
				if defenses != null and (defenses.is_wall(b) or b.data.id == "WT" or defenses.is_gate(b)):
					defenses.refresh_around(b)
			if ev.has("max_hp"):
				b.max_hp = maxi(1, int(ev["max_hp"]))
			if ev.has("hp"):
				b.hp = clampi(int(ev["hp"]), 1, b.max_hp)
			b.refresh_bar()
			building_completed.emit(b)
			if b.team == _active_local_team:
				selection_changed.emit(selected_units, selected_building)
		"bld_level":
			var b := building_by_net_id(int(ev.get("bid", 0)))
			if b == null or b.demolishing:
				return
			var lv := int(ev.get("lv", b.level))
			if b.level != lv:
				b.apply_level(lv)
				if defenses != null and (defenses.is_wall(b) or b.data.id == "WT" or defenses.is_gate(b)):
					defenses.refresh_around(b)
			if ev.has("max_hp"):
				b.max_hp = maxi(1, int(ev["max_hp"]))
			if ev.has("hp"):
				b.hp = clampi(int(ev["hp"]), 1, b.max_hp)
			b.refresh_bar()
			var rm := res_mgr_for(b.team)
			if rm != null and b.data != null and b.data.id == "TC" and b.age() > rm.current_age:
				rm.set_age(b.age())
			if b.team == _active_local_team:
				selection_changed.emit(selected_units, selected_building)
		"bld_destroy":
			var bid := int(ev.get("bid", 0))
			var b := building_by_net_id(bid)
			if b == null or b.demolishing:
				return
			var instant := bool(ev.get("instant", false))
			if not instant:
				if b.team != _active_local_team:
					enemy_buildings_razed += 1
				else:
					buildings_lost += 1
			if _buildings_by_net_id.get(bid) == b:
				_buildings_by_net_id.erase(bid)
			if b.farm != null and b.farm.field != null and b.farm.field.net_id != 0 and _resources_by_net_id.get(b.farm.field.net_id) == b.farm.field:
				_resources_by_net_id.erase(b.farm.field.net_id)
			_free_footprint(b)
			var was_sel := (selected_building == b)
			if was_sel:
				selected_building = null
			b.queue.clear()
			_release_footprint_path(b)
			b.demolishing = true
			b.collision_layer = 0
			if instant:
				b.queue_free()
			else:
				b.collapse()
			if defenses != null:
				defenses.refresh_around(b)
			building_destroyed.emit(b)
			if was_sel or b.team == _active_local_team:
				selection_changed.emit(selected_units, selected_building)
		"bld_queue":
			var b := building_by_net_id(int(ev.get("bid", 0)))
			if b == null or b.demolishing:
				return
			var q_raw: Variant = ev.get("q", [])
			var next_q: Array[Dictionary] = []
			if q_raw is Array:
				for item in (q_raw as Array):
					if item is Dictionary:
						next_q.append((item as Dictionary).duplicate(true))
			b.queue = next_q
			b.queue_changed.emit(b)
		"bld_rally":
			var b := building_by_net_id(int(ev.get("bid", 0)))
			if b != null and not b.demolishing:
				b.rally_point = ev.get("pos", null)
				if selected_building == b and _rally_flag != null and b.rally_point != null:
					_rally_flag.place(b.rally_point, false)
		"bld_auto_repair":
			var b := building_by_net_id(int(ev.get("bid", 0)))
			if b != null and not b.demolishing:
				b.auto_repair = bool(ev.get("on", false))
				if selected_building == b:
					selection_changed.emit(selected_units, selected_building)
		"farm_auto_replant":
			var b := building_by_net_id(int(ev.get("bid", 0)))
			if b != null and not b.demolishing and b.farm != null:
				b.farm.auto_replant = bool(ev.get("on", true))
				if selected_building == b:
					selection_changed.emit(selected_units, selected_building)
		"res_deplete":
			var rid := int(ev.get("rid", 0))
			var r := resource_by_net_id(rid)
			if r == null or not is_instance_valid(r):
				return
			if r.batch != null and r.batch_index >= 0:
				r.batch.hide_instance(r.batch_index)
			r.amount_remaining = 0
			_on_resource_depleted(r)
			r.queue_free()
		"chest_claim":
			var pos: Vector3 = ev.get("pos", Vector3.ZERO)
			var c_team := int(ev.get("team", TeamColors.PLAYER))
			var amt := int(ev.get("amt", 0))
			var picked: RTSJadeChest = null
			var best_d := 2.0
			for ch in jade_chests:
				if is_instance_valid(ch) and not ch.collected:
					var d := ch.global_position.distance_to(pos)
					if d < best_d:
						best_d = d
						picked = ch
			if picked != null:
				jade_chests.erase(picked)
				picked.play_collect_fx()
			if c_team == TeamColors.PLAYER:
				jade_chest_collected.emit(amt, pos)
			else:
				enemy_jade_chest_collected.emit(amt, pos)
		"tech_done":
			var t_team := int(ev.get("team", TeamColors.PLAYER))
			var tid := str(ev.get("tech_id", ""))
			var rm := res_mgr_for(t_team)
			if rm != null and not tid.is_empty():
				rm.mark_researched(tid)
				for u in units_for(t_team):
					if is_instance_valid(u) and not u.dead:
						u.apply_research(rm)
				for o in get_buildings_for(t_team):
					if is_instance_valid(o) and not o.constructing:
						o.set_hp_mult(rm.building_hp_mult(o.data.id))
				if t_team == _active_local_team:
					selection_changed.emit(selected_units, selected_building)
		"market_sync":
			var m_team := int(ev.get("team", TeamColors.PLAYER))
			var raw_mult: Variant = ev.get("mult", {})
			if raw_mult is Dictionary:
				var mk := market_for(m_team)
				for k in (raw_mult as Dictionary).keys():
					mk.mult[str(k)] = float((raw_mult as Dictionary)[k])
		"unit_meta":
			var k := str(ev.get("k", ""))
			var v: Variant = ev.get("v", null)
			var any := false
			for raw in ev.get("uids", []):
				var u := unit_by_net_id(int(raw))
				if u != null and not u.dead:
					if k == "stance":
						u.stance = str(v)
						any = true
					elif k == "auto_heal":
						u.auto_heal = bool(v)
						any = true
			if any:
				selection_changed.emit(selected_units, selected_building)
		"wuxia_fx":
			pass
		"match_over":
			if objectives != null:
				objectives.apply_net_match_over(int(ev.get("winner", TeamColors.PLAYER)))


func apply_fx_event(fx: Dictionary) -> void:
	if not is_multiplayer_client() or defenses == null:
		return
	match str(fx.get("k", "")):
		"arrow":
			var target := unit_by_net_id(int(fx.get("tid", 0)))
			if target != null and not target.dead:
				defenses.arrow_fx(fx.get("from", Vector3.ZERO), target, func() -> void: pass)
		"musket":
			defenses.musket_fx(fx.get("from", Vector3.ZERO), fx.get("to", Vector3.ZERO))
		"tower_cannon":
			var b := building_by_net_id(int(fx.get("bid", 0)))
			var from: Vector3 = fx.get("from", Vector3.ZERO)
			var to: Vector3 = fx.get("to", Vector3.ZERO)
			if b != null and not b.demolishing:
				var turret := b.find_child("Turret", true, false) as Node3D
				if turret != null:
					var dir := to - turret.global_position
					turret.global_rotation = Vector3(0.0, atan2(-dir.x, -dir.z), 0.0)
				RTSDefenses._play_clip(b, "fire")
			defenses.musket_fx(from, to, 2.0)
			defenses._lob(from, to, 0.11, Color(0.15, 0.15, 0.16), 0.0, 24.0, false)
		"siege":
			var att := unit_by_net_id(int(fx.get("aid", 0)))
			var tk := str(fx.get("tk", ""))
			var tid := int(fx.get("tid", 0))
			var tgt: Node3D = unit_by_net_id(tid) if tk == "unit" else building_by_net_id(tid)
			if att != null and not att.dead and tgt != null:
				defenses.siege_fx(att, tgt)
		"siege_at":
			var att := unit_by_net_id(int(fx.get("aid", 0)))
			if att != null and not att.dead:
				defenses.siege_fx_at(att, fx.get("to", Vector3.ZERO))
		"siege_splash":
			defenses.siege_splash_fx(fx.get("pos", Vector3.ZERO), float(fx.get("r", 0.0)))
		"heal":
			var from_u := unit_by_net_id(int(fx.get("from", 0)))
			var to_u := unit_by_net_id(int(fx.get("to", 0)))
			if to_u != null and not to_u.dead:
				HealFX.spark(to_u)
				if from_u != null and not from_u.dead and from_u != to_u:
					HealFX.beam(from_u, to_u)
		"jade_pillar":
			if _world_root != null:
				ConstructionFX.jade_pillar(_world_root, fx.get("pos", Vector3.ZERO))
