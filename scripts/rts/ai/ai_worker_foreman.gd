extends RefCounted
class_name AIWorkerForeman
## Goldfish 1 — AI Economy & Builder Foreman (only small timers kept between ticks).
## Works for any team via `commander` (`my_units()`, `my_buildings()`, `foe_buildings()`, `team`).
## Reads the Elephant's current target_gather_ratios + bell policy and assigns idle or
## misallocated villagers every tick without retaining cross-wave state.

var _bell_held_t: float = 0.0
var _rebalance_t: float = 0.0
var _bell_cd: float = 0.0


func tick(game: RTSGame, res_mgr: ResourceManager, commander: Node, delta: float) -> void:
	if game == null or res_mgr == null or commander == null:
		return
	var my_team: int = int(commander.team)
	_rebalance_t += delta
	var vils: Array[RTSUnit] = []
	for u in commander.my_units():
		if is_instance_valid(u) and not u.dead and u.unit_type == "villager":
			vils.append(u)
	if vils.is_empty():
		return

	# 1. Emergency Town Center Bell: ring while outnumbered at a TC, but at most 15 s at a
	# time with a 20 s cooldown so villagers don't flip between hiding and working.
	var want_bell: bool = bool(commander.should_ring_bell())
	var bell_on := game.bell_active(my_team)
	_bell_cd = maxf(0.0, _bell_cd - delta)
	if bell_on:
		_bell_held_t += delta
		if not want_bell or _bell_held_t >= 15.0:
			game.ring_bell(my_team)
			_bell_held_t = 0.0
			_bell_cd = 20.0 if want_bell else 0.0
	elif want_bell and _bell_cd <= 0.0:
		game.ring_bell(my_team)
		_bell_held_t = 0.0

	# 2. Keep all unfinished construction sites staffed
	var sites: Array[RTSBuilding] = []
	for b in commander.my_buildings():
		if is_instance_valid(b) and b.constructing and not b.demolishing:
			sites.append(b)
	for b in sites:
		var builders_on := 0
		for u in vils:
			if u._build_target == b and not u.is_hiding():
				builders_on += 1
		var want_builders := 3 if (b.data != null and b.data.id in ["TC", "SG"]) else (1 if (b.data != null and b.data.id in ["WL", "GT", "FM"]) else 2)
		while builders_on < want_builders:
			var helper := _pick_builder(vils, b.global_position)
			if helper == null:
				break
			helper.build(b)
			builders_on += 1

	# 3. Tally current gatherers by resource
	var counts := {"food": 0, "wood": 0, "stone": 0, "gold": 0}
	var busy_gatherers: Dictionary = {"food": [], "wood": [], "stone": [], "gold": []}
	var idle_vils: Array[RTSUnit] = []
	for u in vils:
		if u.is_hiding() or u._resume_t > 0.0:
			continue
		if u._build_target != null and is_instance_valid(u._build_target) and u._build_target.constructing:
			continue
		if u._gather_target != null and is_instance_valid(u._gather_target):
			var rt := str(u._gather_target.resource_type)
			if counts.has(rt):
				counts[rt] += 1
				(busy_gatherers[rt] as Array).append(u)
				continue
		if u._drop_target != null and is_instance_valid(u._drop_target) and counts.has(u.carry_type):
			counts[u.carry_type] += 1
			continue
		if u.is_idle():
			idle_vils.append(u)

	var ratios: Dictionary = commander.target_gather_ratios
	var total_active := int(counts["food"]) + int(counts["wood"]) + int(counts["stone"]) + int(counts["gold"]) + idle_vils.size()

	# Periodically shift 1 villager if a critical resource fell to 0 while another has surplus
	if idle_vils.is_empty() and _rebalance_t >= 6.0 and total_active >= 4:
		_rebalance_t = 0.0
		var starving := ""
		var surplus := ""
		var worst_gap := -999.0
		var best_excess := -999.0
		for rt in ["food", "wood", "stone", "gold"]:
			var want_n := float(ratios.get(rt, 0.0)) * float(total_active)
			if total_active >= 6 and float(ratios.get(rt, 0.0)) >= 0.04:
				want_n = maxf(want_n, 1.0)
			var gap := want_n - float(counts[rt])
			if int(counts[rt]) == 0 and want_n >= 0.8 and gap > worst_gap:
				worst_gap = gap
				starving = rt
			var excess := float(counts[rt]) - want_n
			if int(counts[rt]) >= 2 and excess > best_excess and not (busy_gatherers[rt] as Array).is_empty():
				best_excess = excess
				surplus = rt
		if not starving.is_empty() and not surplus.is_empty() and best_excess >= 0.8:
			var moved: RTSUnit = (busy_gatherers[surplus] as Array).back()
			idle_vils.append(moved)
			counts[surplus] -= 1

	# 4. Assign all idle / rebalanced villagers to the largest ratio deficit
	for u in idle_vils:
		var chosen := _pick_needed_resource(ratios, counts, total_active)
		var assigned := chosen
		if not _assign_gather(game, res_mgr, u, chosen, commander):
			var fallback := "wood" if chosen != "wood" else "gold"
			if _assign_gather(game, res_mgr, u, fallback, commander):
				assigned = fallback
			else:
				for alt in ["food", "wood", "gold", "stone"]:
					if alt != chosen and alt != fallback and _assign_gather(game, res_mgr, u, alt, commander):
						assigned = alt
						break
		counts[assigned] = int(counts.get(assigned, 0)) + 1


func _pick_builder(vils: Array[RTSUnit], site_pos: Vector3) -> RTSUnit:
	var best: RTSUnit = null
	var best_score := INF
	for u in vils:
		if u.is_hiding() or u._resume_t > 0.0:
			continue
		if u._build_target != null and is_instance_valid(u._build_target) and u._build_target.constructing:
			continue
		var d := u.global_position.distance_to(site_pos)
		var score := d
		if not u.is_idle():
			score += 18.0  # strongly prefer idle villagers before pulling active gatherers
		if u.carry_amount > 0:
			score += 12.0
		if score < best_score:
			best_score = score
			best = u
	return best


func _pick_needed_resource(ratios: Dictionary, counts: Dictionary, total_active: int) -> String:
	var best_rt := "food"
	var best_deficit := -INF
	var denom := float(maxi(total_active, 1))
	for rt in ["food", "wood", "stone", "gold"]:
		var want := float(ratios.get(rt, 0.0)) * denom
		if total_active >= 6 and float(ratios.get(rt, 0.0)) >= 0.04:
			want = maxf(want, 1.0)
		var deficit := want - float(counts.get(rt, 0))
		if deficit > best_deficit:
			best_deficit = deficit
			best_rt = rt
	return best_rt


func _assign_gather(game: RTSGame, res_mgr: ResourceManager, u: RTSUnit, res_type: String, commander: Node) -> bool:
	var my_team: int = int(commander.team)
	if res_type == "food":
		var best_field: RTSResourceNode = null
		var best_fd := INF
		for b in commander.my_buildings():
			if not is_instance_valid(b) or b.constructing or b.demolishing or b.data == null or b.data.id != "FM":
				continue
			if b.farm == null or b.farm.field == null or not is_instance_valid(b.farm.field):
				continue
			var fld: RTSResourceNode = b.farm.field
			if _assigned_to_node(commander, fld) >= fld.max_gatherers:
				continue
			var d: float = u.global_position.distance_to(fld.global_position)
			if not fld.harvestable and not fld.seeding:
				d += 20.0
			if d < best_fd:
				best_fd = d
				best_field = fld
		if best_field != null:
			u.gather_from(best_field, res_mgr)
			return true
		return false

	# Natural wood / stone / gold nodes scored by proximity to a friendly drop-off and safety
	var drop_offs: Array[RTSBuilding] = []
	for b in commander.my_buildings():
		if is_instance_valid(b) and not b.constructing and not b.demolishing and b.data != null and b.data.drop_off.has(res_type):
			drop_offs.append(b)

	var cands: Array[Dictionary] = []
	for n in game.resource_nodes:
		if not is_instance_valid(n) or n.renewable or n.resource_type != res_type or n.amount_remaining <= 0:
			continue
		var drop_d := 0.0
		if not drop_offs.is_empty():
			drop_d = INF
			for db in drop_offs:
				drop_d = minf(drop_d, n.global_position.distance_to(db.global_position))
		var score := drop_d + u.global_position.distance_to(n.global_position) * 0.25
		score += float(commander.heatmap_danger_at(n.global_position)) * 3.5
		if _near_foe_tower(commander, n.global_position):
			score += 65.0
		cands.append({"node": n, "score": score})

	if cands.is_empty():
		return false
	cands.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["score"]) < float(b["score"]))
	var check_n := mini(cands.size(), 4)
	for i in range(check_n):
		var node: RTSResourceNode = cands[i]["node"]
		if not game.find_path(u.global_position, node.global_position, my_team).is_empty():
			u.gather_from(node, res_mgr)
			return true
	return false


func _assigned_to_node(commander: Node, node: RTSResourceNode) -> int:
	var n := 0
	for u in commander.my_units():
		if is_instance_valid(u) and not u.dead and u._gather_target == node:
			n += 1
	return n


func _near_foe_tower(commander: Node, pos: Vector3) -> bool:
	for b in commander.foe_buildings():
		if not is_instance_valid(b) or b.constructing or b.demolishing:
			continue
		if GameData.building(b.data.id).has("tower") and b.global_position.distance_to(pos) < 13.5:
			return true
	return false
