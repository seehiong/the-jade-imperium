extends Node
class_name RTSObjectives
## Skirmish objectives, driven by data/objectives.json. Each objective is checked a couple of
## times a second against the game state. When every "required" objective is met the game
## raises `victory` (you may keep playing afterwards). Losing your last Town Center raises
## `defeat`. Adding a goal means adding a data entry, not code, as long as its type exists.

signal completed(id: String)
signal objectives_changed
signal victory
signal defeat

const DATA_PATH := "res://data/objectives.json"
const CHECK_EVERY := 0.5
## Jade paid to the player when an objective is met, unless the entry sets "jade".
const DEFAULT_JADE_REQUIRED := 20
const DEFAULT_JADE_OPTIONAL := 35

var game: RTSGame
var defs: Array = []      # the objectives in file order (dictionaries)
var defeat_defs: Array = []
var defeat_reason: String = ""
var done: Dictionary = {}  # id -> true
var _max_units: Dictionary = {}  # unit_type -> highest count seen
var won := false
var lost := false
var _t := 0.0


func setup(g: RTSGame, custom_defs: Array = [], custom_defeat: Array = []) -> void:
	game = g
	if not custom_defs.is_empty():
		defs = custom_defs.duplicate(true)
	else:
		var f := FileAccess.open(DATA_PATH, FileAccess.READ)
		var data: Dictionary = JSON.parse_string(f.get_as_text()) if f != null else {}
		defs = data.get("objectives", [])
	defeat_defs = custom_defeat.duplicate(true)
	defeat_reason = ""
	if not game.building_destroyed.is_connected(_on_building_destroyed):
		game.building_destroyed.connect(_on_building_destroyed)


func set_objectives(new_defs: Array) -> void:
	defs = new_defs.duplicate(true)
	objectives_changed.emit()


## The objectives that apply to this map (an objective needing raids is hidden on a map with none).
func active() -> Array:
	var out: Array = []
	for d in defs:
		if str(d.get("needs", "")) == "raids" and not _has_raids():
			continue
		out.append(d)
	return out


func is_done(id: String) -> bool:
	return done.has(id)


## Progress text for the panel: "120/300", "Done", or "" for a plain yes/no goal.
func progress_text(d: Dictionary) -> String:
	var goal := int(d.get("goal", 1))
	if done.has(str(d["id"])):
		return "Done"
	var t := str(d.get("type", ""))
	if t == "survive_time":
		var rem_s := maxi(0, goal - int(floor(game.match_elapsed if game != null else 0.0)))
		return "%02d:%02d" % [rem_s / 60, rem_s % 60]
	if t == "destroy_tagged":
		var left := _tagged_enemy_buildings_left(str(d.get("tag", "")))
		return "%d left" % left if left > 0 else "Done"
	if t == "opponent_tc_destroyed" and game != null:
		var ft := game.foe_team_of(game.local_team_id())
		var left_tc := 0
		for b in game.get_buildings_for(ft):
			if is_instance_valid(b) and not b.demolishing and b.data != null and b.data.id == "TC":
				left_tc += 1
		return "%d TC left" % left_tc if left_tc > 0 else "Done"
	if t in ["raid_camp_destroyed", "enemy_defeated"] and game != null:
		var ft := game.foe_team_of(game.local_team_id())
		var foe_ai := game.commander_for(ft)
		if foe_ai != null and foe_ai.has_method("remaining_stronghold_buildings"):
			var rem: int = int(foe_ai.remaining_stronghold_buildings())
			return "%d left" % rem if rem > 0 else "Done"
		if game.local_team_id() != TeamColors.PLAYER or game.is_side2_human():
			var rem_s := game.remaining_stronghold_buildings_for(ft)
			return "%d left" % rem_s if rem_s > 0 else "Done"
	if goal <= 1:
		return ""
	return "%d/%d" % [mini(_value(d), goal), goal]


func _process(delta: float) -> void:
	# Keep ticking after victory (you may play on): optional objectives met later still
	# turn Done. Defeat is no longer checked once you have won.
	if game == null or lost or game.is_multiplayer_client():
		return
	_t += delta
	if _t < CHECK_EVERY:
		return
	_t = 0.0
	if not won:
		_check_custom_defeat()
		_check_total_defeat()
	if not lost:
		evaluate()


## Checks every objective now; emits completed for each newly met one and victory once all
## required ones are met.
func evaluate() -> void:
	for d in active():
		var id := str(d["id"])
		if done.has(id):
			continue
		if _value(d) >= int(d.get("goal", 1)):
			done[id] = true
			_pay_reward(d)
			completed.emit(id)
	if not won and _all_required_met():
		won = true
		victory.emit()


## Jade reward for an objective: its "jade" value, else the required/optional default.
func reward_jade(d: Dictionary) -> int:
	if d.has("jade"):
		return maxi(0, int(d["jade"]))
	return DEFAULT_JADE_REQUIRED if bool(d.get("required", false)) else DEFAULT_JADE_OPTIONAL


func _pay_reward(d: Dictionary) -> void:
	var n := reward_jade(d)
	var rm := game.local_resource_manager() if game != null else null
	if n <= 0 or rm == null:
		return
	# Credited directly: a reward is not "gathered" (gathered objectives must not count it).
	rm.jade = mini(ResourceManager.MAX_RESOURCE, rm.jade + n)
	rm.resources_changed.emit()


func _all_required_met() -> bool:
	var any := false
	for d in active():
		if not bool(d.get("required", false)):
			continue
		any = true
		if not done.has(str(d["id"])):
			return false
	return any


func _on_building_destroyed(b: RTSBuilding) -> void:
	if game != null and game.is_multiplayer_client():
		return
	var lt := game.local_team_id() if game != null else TeamColors.PLAYER
	if lost or b.team != lt:
		return
	# The destroyed building is still in the list while it collapses: count standing ones only.
	if b.data.id == "TC" and not game.get_buildings_for(lt).any(func(x: RTSBuilding) -> bool: return x != b and x.data.id == "TC" and not x.demolishing):
		lost = true
		defeat.emit()
		return
	_check_total_defeat()


func _check_total_defeat() -> void:
	if lost or game == null:
		return
	var lt := game.local_team_id()
	if game.get_buildings_for(lt).any(func(x: RTSBuilding) -> bool: return not x.demolishing):
		return
	if game.units_for(lt).any(func(u: RTSUnit) -> bool: return u.team == lt and not u.dead):
		return
	lost = true
	defeat.emit()


func _tagged_enemy_buildings_left(tag: String) -> int:
	if game == null or tag.is_empty():
		return 0
	var ft := game.foe_team_of(game.local_team_id())
	var n := 0
	for b in game.get_buildings_for(ft):
		if is_instance_valid(b) and not b.demolishing and str(b.get_meta("mission_tag", "")) == tag:
			n += 1
	return n


func trigger_defeat(reason: String = "") -> void:
	if lost or won:
		return
	lost = true
	defeat_reason = reason
	defeat.emit()


func _check_custom_defeat() -> void:
	if lost or game == null:
		return
	var lt := game.local_team_id()
	var ft := game.foe_team_of(lt)
	for cd in defeat_defs:
		if not (cd is Dictionary):
			continue
		var t := str((cd as Dictionary).get("type", ""))
		match t:
			"rival_jade_limit":
				var goal := int((cd as Dictionary).get("goal", 300))
				var erm := game.res_mgr_for(ft)
				var e_jade := int(erm.gathered_total.get("jade", 0)) if erm != null else 0
				if e_jade >= goal:
					trigger_defeat(str((cd as Dictionary).get("reason", "The rival force claimed enough Jade first.")))
					return
			"protect_building_lost":
				var tag := str((cd as Dictionary).get("tag", ""))
				var alive := false
				for b in game.get_buildings_for(lt):
					if is_instance_valid(b) and not b.demolishing and str(b.get_meta("mission_tag", "")) == tag:
						alive = true
						break
				if not alive:
					trigger_defeat(str((cd as Dictionary).get("reason", "A vital structure was destroyed.")))
					return


## Current value of an objective (how far along it is).
func _value(d: Dictionary) -> int:
	var lt := game.local_team_id() if game != null else TeamColors.PLAYER
	var ft := game.foe_team_of(lt) if game != null else TeamColors.ENEMY
	var rm := game.res_mgr_for(lt) if game != null else null
	match str(d.get("type", "")):
		"gathered":
			return int(rm.gathered_total.get(str(d.get("resource", "wood")), 0)) if rm != null else 0
		"jade_collected":
			return int(rm.gathered_total.get("jade", 0)) if rm != null else 0
		"survive_time":
			return int(floor(game.match_elapsed))
		"destroy_tagged":
			return 1 if _tagged_enemy_buildings_left(str(d.get("tag", ""))) == 0 else 0
		"opponent_tc_destroyed":
			if game == null:
				return 0
			for b in game.get_buildings_for(ft):
				if is_instance_valid(b) and not b.demolishing and b.data != null and b.data.id == "TC":
					return 0
			return 1
		"buildings":
			var n := 0
			for b in game.get_buildings_for(lt):
				if b.data.id == str(d.get("building", "")) and not b.constructing:
					n += 1
			return n
		"units":
			var utype := str(d.get("unit", ""))
			return int(game.units_created_for(lt).get(utype, 0))
		"living_units":
			var ltype := str(d.get("unit", ""))
			var cnt := 0
			for u in game.units_for(lt):
				if is_instance_valid(u) and not u.dead and u.unit_type == ltype:
					cnt += 1
			return cnt
		"age":
			return rm.current_age if rm != null else 1
		"raid_camp_destroyed", "enemy_defeated":
			var foe_ai := game.commander_for(ft)
			if foe_ai != null:
				return 1 if bool(foe_ai.defeated) else 0
			if lt != TeamColors.PLAYER or game.is_side2_human():
				return 1 if game.remaining_stronghold_buildings_for(ft) == 0 else 0
			return 1 if game.raids != null and game.raids.over else 0
	push_warning("objectives: unknown type '%s' in %s" % [d.get("type", ""), d.get("id", "?")])
	return 0


func _has_raids() -> bool:
	if game == null:
		return false
	var lt := game.local_team_id()
	var ft := game.foe_team_of(lt)
	return (game.raids != null and game.raids.camp_cell.x >= 0) or game.commander_for(ft) != null or game.is_side2_human()


func apply_net_match_over(winner_team: int) -> void:
	if won or lost:
		return
	var lt := game.local_team_id() if game != null else TeamColors.PLAYER
	if winner_team == lt:
		for d in active():
			if bool(d.get("required", false)):
				var id := str(d.get("id", ""))
				if not id.is_empty() and not done.has(id):
					done[id] = true
					completed.emit(id)
		won = true
		victory.emit()
	else:
		lost = true
		defeat.emit()
