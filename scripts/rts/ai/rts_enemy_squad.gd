extends RefCounted
class_name RTSEnemySquad
## Goldfish 4 — Stateless Tactical Combat Squad.
## Works for any team via `commander` (`my_units()`, `foe_units()`, `foe_buildings()`, `team`).
## Foe lookups go through the commander, which only returns what this team can see / has seen.
## Executes a single mission ("defend_base", "eco_harass", "siege_push", "flank_attack")
## using local unit state, speed-matched siege escort, pre-wipe tactical retreats,
## focus-fire targeting, ranged kiting, and a zero-context Goldfish Critic check.

var id: String = ""
var mission: String = "defend_base"
var units: Array[RTSUnit] = []
var target_pos: Vector3 = Vector3.ZERO
var target_node: Node3D = null
var breach_target: RTSBuilding = null
var retreating: bool = false
var use_attack_ground: bool = false
var _retreat_t: float = 0.0
var _pivot_cd: float = 0.0
var _replan_t: float = 0.0
var _config: Dictionary = {}


func _init(p_id: String, p_mission: String, p_cfg: Dictionary) -> void:
	id = p_id
	mission = p_mission
	_config = p_cfg


func prune_dead() -> void:
	for i in range(units.size() - 1, -1, -1):
		var u := units[i]
		if not is_instance_valid(u) or u.dead or u.garrisoned != null:
			units.remove_at(i)


func add_unit(u: RTSUnit) -> void:
	if u != null and is_instance_valid(u) and not u.dead and not units.has(u):
		u.raid_goal = null
		units.append(u)


func replace_unit(old_u: RTSUnit, new_u: RTSUnit) -> void:
	var idx := units.find(old_u)
	if idx >= 0:
		if new_u != null and is_instance_valid(new_u):
			new_u.raid_goal = null
			units[idx] = new_u
		else:
			units.remove_at(idx)


func size() -> int:
	prune_dead()
	return units.size()


func update(game: RTSGame, commander: Node, delta: float) -> void:
	prune_dead()
	if units.is_empty():
		retreating = false
		_retreat_t = 0.0
		_pivot_cd = 0.0
		target_node = null
		target_pos = Vector3.ZERO
		breach_target = null
		return

	_retreat_t = maxf(0.0, _retreat_t - delta)
	_pivot_cd = maxf(0.0, _pivot_cd - delta)

	var centroid := Vector3.ZERO
	var hp_sum := 0.0
	var max_sum := 0.0
	for u in units:
		centroid += u.global_position
		hp_sum += float(u.hp)
		max_sum += float(maxi(u.max_hp, 1))
	centroid /= float(units.size())
	var avg_hp := hp_sum / maxf(max_sum, 1.0)

	# 1. Retreat gate when badly battered (commit at least 10 s so squads don't ping-pong)
	var retreat_thresh := float(_config.get("retreat_hp_ratio", {}).get(mission, 0.0))
	if mission != "defend_base" and retreat_thresh > 0.0 and not retreating and avg_hp <= retreat_thresh:
		retreating = true
		_retreat_t = 10.0
	elif retreating and _retreat_t <= 0.0 and (avg_hp >= minf(0.75, retreat_thresh + 0.35) or centroid.distance_to(commander.home_rally_pos()) <= 9.0):
		retreating = false

	if retreating:
		var rally: Vector3 = commander.home_rally_pos()
		for i in units.size():
			var u := units[i]
			var slot := rally + _formation_offset(i, units.size(), 1.6)
			if u.global_position.distance_to(slot) > 3.5 and (not u._is_moving or u._target_pos.distance_to(slot) > 5.0):
				u.move_to(slot)
		return

	# 2. Stateless Goldfish Critic: local odds audit within 15 m with hysteresis
	var odds := _evaluate_local_odds(commander, centroid)
	var min_ratio := float(_config.get("critic_min_power_ratio", 0.65))
	if mission == "eco_harass" and _pivot_cd <= 0.0 and odds["foe_power"] > 0.0 and odds["ratio"] < min_ratio:
		_replan_t = 0.0
		var alt := _pick_eco_target(commander, centroid, centroid)
		if alt != null and alt != target_node:
			target_node = alt
			target_pos = alt.global_position
			_pivot_cd = 6.0
		elif units.size() >= 3 and avg_hp > 0.45 and odds["ratio"] >= 0.45:
			_pivot_cd = 8.0
		else:
			retreating = true
			_retreat_t = 10.0
			_pivot_cd = 10.0
			var rally: Vector3 = commander.home_rally_pos()
			for i in units.size():
				units[i].move_to(rally + _formation_offset(i, units.size(), 1.6))
			return
	elif mission in ["siege_push", "flank_attack"] and _pivot_cd <= 0.0 and odds["foe_power"] >= 2.5 and odds["ratio"] < 0.45:
		var finishing_tc := false
		if is_instance_valid(target_node) and target_node is RTSBuilding:
			var tb := target_node as RTSBuilding
			if tb.data != null and tb.data.id == "TC" and float(tb.hp) / float(maxi(tb.max_hp, 1)) < 0.35:
				finishing_tc = true
		if not finishing_tc:
			retreating = true
			_retreat_t = 10.0
			_pivot_cd = 10.0
			var rally: Vector3 = commander.home_rally_pos()
			for i in units.size():
				units[i].move_to(rally + _formation_offset(i, units.size(), 1.6))
			return
	elif mission == "siege_push" and odds["has_siege"] and not odds["has_escort"] and odds["foe_power"] > 1.5:
		retreating = true
		_retreat_t = 10.0
		var rally: Vector3 = commander.home_rally_pos()
		for i in units.size():
			units[i].move_to(rally + _formation_offset(i, units.size(), 1.6))
		return

	# 3. Acquire or refresh squad objective every 2.0 s
	_replan_t -= delta
	var did_replan := false
	if _replan_t <= 0.0 or not _target_still_valid():
		_replan_t = 2.0
		did_replan = true
		_select_target(game, commander, centroid)

	if mission == "defend_base" and target_node == null and target_pos == Vector3.ZERO:
		var patrol: Vector3 = commander.home_rally_pos()
		for i in units.size():
			var u := units[i]
			var slot := patrol + _formation_offset(i, units.size(), 1.7)
			if u.attack_target == null and not u._is_moving and u.global_position.distance_to(slot) > 7.5:
				u.attack_move(slot)
		return

	var goal_pos := target_node.global_position if (target_node != null and is_instance_valid(target_node)) else target_pos
	if goal_pos == Vector3.ZERO:
		return

	# 4. Breach check: if path to goal is cut off by walls/gates, pick smart breach avoiding killzones
	if breach_target != null and (not is_instance_valid(breach_target) or breach_target.demolishing):
		breach_target = null
	if breach_target == null and _is_cut_off(game, commander, centroid, goal_pos):
		breach_target = commander.pick_smart_breach(centroid, goal_pos)

	var active_target: Node3D = breach_target if breach_target != null else target_node
	var active_pos: Vector3 = active_target.global_position if (active_target != null and is_instance_valid(active_target)) else goal_pos

	# 5. Speed-matched siege escort + lateral flanking + role-aware tactical orders
	var siege_center := Vector3.ZERO
	var siege_n := 0
	var siege_moving := false
	var vanguard_center := Vector3.ZERO
	var vanguard_n := 0
	for u in units:
		if u.unit_type == "siege":
			siege_center += u.global_position
			siege_n += 1
			if u._is_moving:
				siege_moving = true
		elif u.unit_type in ["infantry", "cavalry"]:
			vanguard_center += u.global_position
			vanguard_n += 1
	if siege_n > 0:
		siege_center /= float(siege_n)
	if vanguard_n > 0:
		vanguard_center /= float(vanguard_n)

	var leash := float(_config.get("escort_leash_m", 5.0))
	var dir_to_goal := active_pos - (siege_center if siege_n > 0 else centroid)
	dir_to_goal.y = 0.0
	var fwd := dir_to_goal.normalized() if dir_to_goal.length() > 0.1 else Vector3.FORWARD

	# Lateral flanking offset while closing on enemy base (> 18m out)
	var approach_anchor := active_pos
	if mission == "flank_attack" and breach_target == null and centroid.distance_to(active_pos) > 18.0:
		var side := Vector3(-fwd.z, 0.0, fwd.x)
		var flank_sign := 1.0 if (commander.team % 2 == 1) else -1.0
		approach_anchor = active_pos + side * (12.0 * flank_sign)

	var foes: Array[RTSUnit] = commander.foe_units()

	for i in units.size():
		var u := units[i]
		u.raid_goal = null

		# Ranged kite micro: step back briefly between shots if an enemy melee unit closes within 2.3m
		if u.unit_type == "ranged" and u._swing_t < 0.0 and u._attack_cd > 0.35:
			var melee_threat := _nearest_melee_threat(u, foes, 2.3)
			if melee_threat != null:
				var away := u.global_position - melee_threat.global_position
				away.y = 0.0
				away = away.normalized() if away.length() > 0.05 else -fwd
				var kite_pos := u.global_position + away * 2.6
				if game.path_grid == null or game.path_grid.is_free(game.path_grid.to_cell(kite_pos)):
					if not u._is_moving or u._target_pos.distance_to(kite_pos) > 1.5:
						u.move_to(kite_pos)
					continue

		# Active combat focus-fire: switch to higher-value reachable targets on replan ticks
		if is_instance_valid(u.attack_target) and u.attack_target is RTSUnit and u._target_alive(u.attack_target) and breach_target == null:
			if did_replan and u.unit_type != "monk" and u.unit_type != "siege":
				var better := _pick_focus_unit_in_reach(u, foes)
				if better != null and better != u.attack_target:
					u.attack(better)
			continue

		var desired_spot := approach_anchor + _formation_offset(i, units.size(), 1.5)

		if u.unit_type == "monk":
			var anchor := vanguard_center if vanguard_n > 0 else (siege_center if siege_n > 0 else centroid)
			var m_spot := anchor - fwd * 2.0
			if u.global_position.distance_to(anchor) > 5.5 and not u._healing and (not u._is_moving or u._target_pos.distance_to(m_spot) > 2.5):
				u.move_to(m_spot)
			continue

		if u.unit_type == "siege":
			if u.can_attack_ground() and breach_target == null and (use_attack_ground or did_replan):
				var splash_r := float(u.combat.get("splash_radius", 2.4))
				var cluster := _find_splash_cluster(u, foes, splash_r)
				if cluster != Vector3.ZERO:
					if not u._attack_ground_active or u._attack_ground_pos.distance_to(cluster) > 1.8:
						u.attack_ground(cluster)
					continue
			if is_instance_valid(active_target) and active_target is RTSBuilding:
				if u._attack_ground_active or u.attack_target != active_target:
					u.attack(active_target)
			elif not u._attack_ground_active and (not u._is_moving or not u._attack_move or u._attack_move_dest.distance_to(desired_spot) > 5.0):
				u.attack_move(desired_spot)
			continue

		# Escort tether: regroup vanguard gently if far ahead of actively moving siege
		if siege_n > 0 and siege_moving and mission == "siege_push" and centroid.distance_to(siege_center) <= 22.0:
			var dist_ahead := u.global_position.distance_to(siege_center)
			var foe_near := game.nearest_enemy(u, 11.0, false)
			if foe_near == null and dist_ahead > leash + 8.0 and u.global_position.distance_to(active_pos) > 14.0:
				var hold_spot := siege_center + fwd * 3.5 + _formation_offset(i, units.size(), 1.5)
				if u.global_position.distance_to(hold_spot) > 3.0 and (not u._is_moving or u._target_pos.distance_to(hold_spot) > 4.0):
					u.attack_move(hold_spot)
				continue

		# Building assault / direct engagement & unstuck fallback
		if breach_target != null and is_instance_valid(breach_target):
			if u.attack_target != breach_target:
				u.attack(breach_target)
		elif active_target != null and is_instance_valid(active_target) and approach_anchor == active_pos:
			if active_target is RTSUnit or (active_target is RTSBuilding and u.global_position.distance_to(active_pos) < 28.0) or not u._is_moving:
				if u.attack_target != active_target:
					u.attack(active_target)
			elif not u._attack_move or u._attack_move_dest.distance_to(desired_spot) > 5.0:
				u.attack_move(desired_spot)
		elif is_instance_valid(u.attack_target) and u._target_alive(u.attack_target):
			continue
		elif not u._is_moving or not u._attack_move or u._attack_move_dest.distance_to(desired_spot) > 5.0:
			u.attack_move(desired_spot)


func _nearest_melee_threat(u: RTSUnit, foes: Array[RTSUnit], max_d: float) -> RTSUnit:
	var best: RTSUnit = null
	var best_d := max_d
	for f in foes:
		if not is_instance_valid(f) or f.dead or f.garrisoned != null:
			continue
		if not (f.unit_type in ["infantry", "cavalry"]):
			continue
		var d := u.global_position.distance_to(f.global_position)
		if d < best_d:
			best_d = d
			best = f
	return best


func _find_splash_cluster(u: RTSUnit, foes: Array[RTSUnit], splash_r: float) -> Vector3:
	var max_range := float(u.combat.get("range", 12.0)) + 1.0
	var in_range: Array[RTSUnit] = []
	for f in foes:
		if is_instance_valid(f) and not f.dead and f.garrisoned == null and u.global_position.distance_to(f.global_position) <= max_range:
			in_range.append(f)
	if in_range.size() < 3:
		return Vector3.ZERO
	var best_cnt := 2
	var best_center := Vector3.ZERO
	for anchor in in_range:
		var cnt := 0
		var sum := Vector3.ZERO
		for f in in_range:
			if anchor.global_position.distance_to(f.global_position) <= splash_r:
				cnt += 1
				sum += f.global_position
		if cnt > best_cnt:
			best_cnt = cnt
			best_center = sum / float(cnt)
			best_center.y = 0.0
	return best_center if best_cnt >= 3 else Vector3.ZERO


func _pick_focus_unit_in_reach(u: RTSUnit, foes: Array[RTSUnit]) -> RTSUnit:
	var reach := float(u.combat.get("range", 0.9)) + (3.0 if u.unit_type == "ranged" else 2.6)
	var bonus_map: Dictionary = u.combat.get("bonus", {})
	var best: RTSUnit = null
	var best_score := -INF
	for f in foes:
		if not is_instance_valid(f) or f.dead or f.garrisoned != null:
			continue
		var d := u.global_position.distance_to(f.global_position)
		if d > reach:
			continue
		var score := -d * 0.4
		if f.unit_type in ["siege", "monk"]:
			score += 5.0
		var hp_frac := float(f.hp) / float(maxi(f.max_hp, 1))
		if hp_frac < 0.35:
			score += 4.5
		else:
			score += (1.0 - hp_frac) * 1.5
		if float(bonus_map.get(f.unit_type, 1.0)) > 1.05:
			score += 3.5
		if score > best_score:
			best_score = score
			best = f
	return best


func _formation_offset(idx: int, total: int, spacing: float = 1.6) -> Vector3:
	if total <= 1:
		return Vector3.ZERO
	var cols := ceili(sqrt(float(total)))
	var rows := ceili(float(total) / float(cols))
	var col := idx % cols
	var row := idx / cols
	return Vector3((float(col) - float(cols - 1) * 0.5) * spacing, 0.0, (float(row) - float(rows - 1) * 0.5) * spacing)


func _target_still_valid() -> bool:
	if target_node == null:
		return false
	if not is_instance_valid(target_node):
		return false
	if target_node is RTSUnit:
		return not (target_node as RTSUnit).dead and (target_node as RTSUnit).garrisoned == null
	if target_node is RTSBuilding:
		return not (target_node as RTSBuilding).demolishing
	return false


func _select_target(game: RTSGame, commander: Node, centroid: Vector3) -> void:
	if mission == "defend_base":
		var threat: Node3D = commander.nearest_home_threat(centroid)
		target_node = threat
		target_pos = threat.global_position if threat != null else Vector3.ZERO
		return

	if mission == "flank_attack":
		var hvt := _nearest_flank_hvt(commander, centroid, 32.0)
		if hvt != null:
			target_node = hvt
			target_pos = hvt.global_position
			return
		var foe_mil_f := _nearest_foe_military(commander, centroid, 24.0)
		if foe_mil_f != null:
			target_node = foe_mil_f
			target_pos = foe_mil_f.global_position
			return
		var best_fb: RTSBuilding = null
		var best_fs := INF
		for b in commander.foe_buildings():
			if not is_instance_valid(b) or b.demolishing or not commander.is_foe_building_known(b):
				continue
			var bid: String = b.data.id if b.data != null else ""
			var d := centroid.distance_to(b.global_position)
			var w := 0.0
			if bid in ["SG", "AR", "SB", "BA"]:
				w = 0.0
			elif bid == "TC":
				w = 12.0
			elif bid in ["WT", "GT"]:
				w = 24.0
			else:
				w = 350.0
			var s := d + w + float(commander.heatmap_danger_at(b.global_position)) * 0.8
			if s < best_fs:
				best_fs = s
				best_fb = b
		if best_fb != null:
			target_node = best_fb
			target_pos = best_fb.global_position
			return

	# PRIORITY 1: Defending Foe Military Threats within 28 m
	var foe_mil := _nearest_foe_military(commander, centroid, 28.0)
	if foe_mil != null:
		target_node = foe_mil
		target_pos = foe_mil.global_position
		return

	# PRIORITY 2: If eco_harass, hunt exposed, un-sheltered villagers.
	if mission == "eco_harass":
		var eco := _pick_eco_target(commander, centroid, Vector3.INF)
		if eco != null:
			target_node = eco
			target_pos = eco.global_position
			return

	# PRIORITY 3: Strategic Core Targets (only buildings this team has seen)
	for require_known in [true]:
		var best_b: RTSBuilding = null
		var best_s := INF
		for b in commander.foe_buildings():
			if not is_instance_valid(b) or b.demolishing:
				continue
			if require_known and not commander.is_foe_building_known(b):
				continue
			var d := centroid.distance_to(b.global_position)
			var bid: String = b.data.id if b.data != null else ""
			var w: float = 0.0
			var danger_mult: float = 1.8
			if bid == "TC":
				w = 0.0
				danger_mult = 0.0
			elif bid in ["WT", "GT"]:
				w = 10.0
				danger_mult = 0.5
			elif bid in ["BA", "SB", "AR", "SG"]:
				w = 18.0
			elif bid == "WL":
				w = 38.0
			else:
				w = 400.0
			var s := d + w + float(commander.heatmap_danger_at(b.global_position)) * danger_mult
			if s < best_s:
				best_s = s
				best_b = b
		if best_b != null:
			target_node = best_b
			target_pos = best_b.global_position
			return

	# Nothing known: head for where the foe is believed to be (or the next area to scout).
	target_node = null
	target_pos = commander.foe_focus_pos()


func _nearest_flank_hvt(commander: Node, centroid: Vector3, max_dist: float) -> RTSUnit:
	var best: RTSUnit = null
	var best_s := max_dist
	for u in commander.foe_units():
		if is_instance_valid(u) and not u.dead and u.garrisoned == null and u.unit_type in ["siege", "monk", "ranged"]:
			var bonus := 6.0 if u.unit_type in ["siege", "monk"] else 0.0
			var d := centroid.distance_to(u.global_position) - bonus
			if d < best_s and centroid.distance_to(u.global_position) <= max_dist:
				best_s = d
				best = u
	return best


func _nearest_foe_military(commander: Node, centroid: Vector3, max_dist: float) -> RTSUnit:
	var best: RTSUnit = null
	var best_d := max_dist
	for u in commander.foe_units():
		if is_instance_valid(u) and not u.dead and u.garrisoned == null and u.is_military():
			var d := centroid.distance_to(u.global_position)
			if d < best_d:
				best_d = d
				best = u
	return best


func _pick_eco_target(commander: Node, from: Vector3, avoid_near: Vector3) -> Node3D:
	var best: Node3D = null
	var best_s := INF
	for u in commander.foe_units():
		if not is_instance_valid(u) or u.dead or u.garrisoned != null or u.unit_type != "villager":
			continue
		if avoid_near != Vector3.INF and u.global_position.distance_to(avoid_near) < 12.0:
			continue
		var s := from.distance_to(u.global_position)
		if _near_foe_tower(commander, u.global_position):
			s += 25.0
		if s < best_s:
			best_s = s
			best = u
	return best


func _near_foe_tower(commander: Node, pos: Vector3) -> bool:
	for b in commander.foe_buildings():
		if is_instance_valid(b) and not b.constructing and not b.demolishing:
			if b.data.id == "TC" or GameData.building(b.data.id).has("tower"):
				if b.global_position.distance_to(pos) < 14.0:
					return true
	return false


func _is_cut_off(game: RTSGame, commander: Node, from: Vector3, to: Vector3) -> bool:
	var has_siege := false
	for u in units:
		if u.unit_type == "siege":
			has_siege = true
			break
	var path := game.find_path(from, to, int(commander.team), has_siege)
	if path.is_empty():
		return true
	var end := path[path.size() - 1]
	return Vector2(end.x - to.x, end.z - to.z).length() > 6.0


func _evaluate_local_odds(commander: Node, centroid: Vector3) -> Dictionary:
	var my_power := 0.0
	var has_siege := false
	var has_escort := false
	for u in units:
		var hp_frac := float(u.hp) / float(maxi(u.max_hp, 1))
		if u.unit_type == "siege":
			has_siege = true
			my_power += 0.6 * hp_frac
		elif u.unit_type == "monk":
			my_power += 0.5 * hp_frac
		else:
			has_escort = true
			my_power += (1.3 if u.unit_type == "cavalry" else 1.0) * hp_frac

	var foe_power := 0.0
	for p in commander.foe_units():
		if not is_instance_valid(p) or p.dead or p.garrisoned != null:
			continue
		if p.global_position.distance_to(centroid) <= 15.0 and p.is_military():
			foe_power += (1.3 if p.unit_type == "cavalry" else 1.0) * (float(p.hp) / float(maxi(p.max_hp, 1)))
	for b in commander.foe_buildings():
		if is_instance_valid(b) and not b.constructing and not b.demolishing and GameData.building(b.data.id).has("tower"):
			if b.global_position.distance_to(centroid) <= 15.0:
				foe_power += 1.6 + float(b.sheltered) * 0.7

	return {
		"my_power": my_power,
		"foe_power": foe_power,
		"ratio": my_power / maxf(foe_power, 0.25),
		"has_siege": has_siege,
		"has_escort": has_escort,
	}
