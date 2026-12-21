extends RefCounted
class_name AIBasePlanner
## Goldfish 2 — AI Spatial Architect.
## Works for any team via `commander` (`my_buildings()`, `my_units()`, `team`).
## Places the next building requested by the Elephant using shared RTSGame placement rules,
## avoiding choked doors and high-casualty killzones, then assigns nearby villagers to build it.

const MAX_ACTIVE_SITES := 2

var _fail_counts: Dictionary = {}


func try_place_next(game: RTSGame, res_mgr: ResourceManager, commander: Node) -> RTSBuilding:
	if game == null or res_mgr == null or commander == null or game.map_data == null:
		return null
	var want_id: String = str(commander.priority_building)
	if want_id.is_empty():
		return null
	var bdef := GameData.building(want_id)
	if bdef.is_empty():
		return null
	var cost := GameData.int_cost(bdef.get("cost", {}))
	if not res_mgr.can_afford(cost):
		return null

	var active_sites := 0
	var active_hs := 0
	for b in commander.my_buildings():
		if is_instance_valid(b) and b.constructing and not b.demolishing and not game.defenses.is_wall(b) and not game.defenses.is_gate(b):
			active_sites += 1
			if b.data != null and b.data.id == "HS":
				active_hs += 1
	if want_id == "HS":
		if active_hs >= 1:
			return null
	elif active_sites >= MAX_ACTIVE_SITES:
		return null

	if want_id == "WL":
		return _place_wall_arc(game, res_mgr, commander)

	var site := _find_site(game, want_id, commander)
	if site.is_empty():
		var fails := int(_fail_counts.get(want_id, 0)) + 1
		_fail_counts[want_id] = fails
		if fails >= 3:
			_fail_counts[want_id] = 0
			if commander.has_method("clear_stalled_build_reserve"):
				commander.clear_stalled_build_reserve(want_id)
		return null
	_fail_counts[want_id] = 0
	var cell: Vector2i = site["cell"]
	var turns: int = int(site["turns"])
	var placed := game.place_building_for(want_id, cell, turns, int(commander.team))
	if placed != null:
		_assign_initial_builders(commander, placed)
		if commander.has_method("on_building_site_placed"):
			commander.on_building_site_placed()
		else:
			commander.priority_building = ""
			commander.reserved_cost = {}
	return placed


func _find_site(game: RTSGame, id: String, commander: Node) -> Dictionary:
	var md := game.map_data
	var ts := md.tile_size
	var my_team: int = int(commander.team)
	var home_pos: Vector3 = commander.home_pos()
	var home_cell := Vector2i(roundi(home_pos.x / ts), roundi(home_pos.z / ts))
	var foe_pos: Vector3 = commander.foe_focus_pos()
	var to_foe := Vector2(foe_pos.x - home_pos.x, foe_pos.z - home_pos.z)
	if to_foe.length() < 0.1:
		to_foe = Vector2(0.0, 1.0)
	else:
		to_foe = to_foe.normalized()

	var fp_arr: Array = GameData.building(id).get("footprint", [2, 2])
	var fp := Vector2i(int(fp_arr[0]), int(fp_arr[1]))
	# Every AI building keeps the default facing (front toward the camera), like the player's;
	# turning them toward the foe left fronts sideways or backwards on east/west/south bases.
	var turns := 0

	var min_r := 3
	var max_r := 14
	if id in ["LC", "MC"]:
		min_r = 4
		max_r = 28
	elif id == "TC":
		min_r = 12
		max_r = 24
	elif id == "WT":
		min_r = 5
		max_r = 13

	# Precompute active gather fronts so dynamic LC/MC expansions land right next to far harvesters
	var far_spots: Array[Vector3] = []
	if id in ["LC", "MC"]:
		var match_rts := ["wood"] if id == "LC" else ["stone", "gold"]
		var drop_offs: Array[RTSBuilding] = []
		for b in commander.my_buildings():
			if is_instance_valid(b) and not b.constructing and not b.demolishing and b.data != null:
				if (id == "LC" and b.data.drop_off.has("wood")) or (id == "MC" and (b.data.drop_off.has("stone") or b.data.drop_off.has("gold"))):
					drop_offs.append(b)
		for u in commander.my_units():
			if is_instance_valid(u) and not u.dead and u.unit_type == "villager" and u._gather_target != null and is_instance_valid(u._gather_target):
				if match_rts.has(str(u._gather_target.resource_type)):
					var gp: Vector3 = u._gather_target.global_position
					var best_d := INF
					for db in drop_offs:
						best_d = minf(best_d, gp.distance_to(db.global_position))
					if best_d > 9.0 * ts:
						far_spots.append(gp)

	var step := 1 if id in ["FM", "MI", "HS", "WT"] else 2
	var best_cell := Vector2i(-1, -1)
	var best_score := INF

	var y0 := maxi(1, home_cell.y - max_r)
	var y1 := mini(md.height - fp.y - 1, home_cell.y + max_r)
	var x0 := maxi(1, home_cell.x - max_r)
	var x1 := mini(md.width - fp.x - 1, home_cell.x + max_r)

	# Only resource nodes that can matter for this search box (scoring radius <= 8 tiles),
	# so per-cell scoring doesn't walk every node on the map.
	var local_nodes: Array[RTSResourceNode] = []
	if id in ["LC", "MC", "TC"]:
		var pad := 9.0 * ts
		var bx0 := float(x0) * ts - pad
		var bx1 := float(x1 + fp.x) * ts + pad
		var bz0 := float(y0) * ts - pad
		var bz1 := float(y1 + fp.y) * ts + pad
		for n in game.resource_nodes:
			if not is_instance_valid(n) or n.amount_remaining <= 0:
				continue
			var np := n.global_position
			if np.x >= bx0 and np.x <= bx1 and np.z >= bz0 and np.z <= bz1:
				local_nodes.append(n)

	for y in range(y0, y1 + 1, step):
		for x in range(x0, x1 + 1, step):
			var c := Vector2i(x, y)
			var d_tiles := Vector2(c - home_cell).length()
			if d_tiles < float(min_r) or d_tiles > float(max_r):
				continue
			if not game.can_place_building_for(id, c, fp, my_team):
				continue
			var wp := Vector3((float(c.x) + float(fp.x - 1) * 0.5) * ts, 0.0, (float(c.y) + float(fp.y - 1) * 0.5) * ts)
			var score := _score_site(game, id, c, fp, wp, home_pos, to_foe, commander, far_spots, local_nodes)
			if score < best_score:
				best_score = score
				best_cell = c

	if best_cell.x < 0 or best_score >= 9000.0:
		return {}
	return {"cell": best_cell, "turns": turns}


func _score_site(game: RTSGame, id: String, cell: Vector2i, fp: Vector2i, wp: Vector3, home_pos: Vector3, to_foe: Vector2, commander: Node, far_spots: Array[Vector3], local_nodes: Array[RTSResourceNode]) -> float:
	var ts := game.map_data.tile_size
	var dist_home := wp.distance_to(home_pos) / ts
	var dir_from_home := Vector2(wp.x - home_pos.x, wp.z - home_pos.z)
	var forward := dir_from_home.normalized().dot(to_foe) if dir_from_home.length() > 0.1 else 0.0
	var danger := float(commander.heatmap_danger_at(wp))
	var score := dist_home * 0.8 + danger * 4.0

	match id:
		"LC":
			var near_trees := 0
			for n in local_nodes:
				if n.resource_type == "wood":
					if n.global_position.distance_to(wp) <= 4.5 * ts:
						near_trees += 1
			if near_trees < 3:
				return 9999.0
			for b in commander.my_buildings():
				if b.data != null and b.data.id in ["LC", "TC"] and b.global_position.distance_to(wp) < 8.5 * ts:
					score += 40.0
			for fp_pos in far_spots:
				if fp_pos.distance_to(wp) <= 6.0 * ts:
					score -= 14.0
			score -= float(near_trees) * 4.5
		"MC":
			var near_ore := 0
			var best_ore_d := INF
			for n in local_nodes:
				if n.resource_type in ["stone", "gold"]:
					var d := n.global_position.distance_to(wp)
					if d <= 5.0 * ts:
						near_ore += 1
						best_ore_d = minf(best_ore_d, d)
			if near_ore == 0:
				return 9999.0
			for b in commander.my_buildings():
				if b.data != null and b.data.id in ["MC", "TC"] and b.global_position.distance_to(wp) < 7.5 * ts:
					score += 45.0
			for fp_pos in far_spots:
				if fp_pos.distance_to(wp) <= 6.5 * ts:
					score -= 14.0
			score += best_ore_d - float(near_ore) * 8.0
		"MI":
			score += forward * 5.0
			if _touches_building_margin(game, cell, fp, 1):
				score += 20.0
		"FM":
			var mill_dist := INF
			for b in commander.my_buildings():
				if b.data != null and b.data.id == "MI":
					mill_dist = minf(mill_dist, b.global_position.distance_to(wp) / ts)
			score = (mill_dist * 1.4 if mill_dist < INF else dist_home * 1.2) + forward * 3.0 + danger * 3.0
		"HS", "MK", "AC":
			score += forward * 7.0  # tuck civilian/tech buildings safely behind TC
			if _touches_building_margin(game, cell, fp, 1):
				score += 18.0
		"WT":
			score -= forward * 7.5
			var guarded_wall := false
			var wp_home: float = wp.distance_to(home_pos)
			for b in commander.my_buildings():
				if b.data == null or b.demolishing:
					continue
				if b.data.id == "WT" and float(b.global_position.distance_to(wp)) < 6.0 * ts:
					score += 35.0
				elif not guarded_wall and b.data.id in ["GT", "WL"]:
					var dw: float = b.global_position.distance_to(wp)
					if dw >= 2.0 * ts and dw <= 5.5 * ts and wp_home < float(b.global_position.distance_to(home_pos)) - 1.5 * ts:
						guarded_wall = true
			if guarded_wall:
				score -= 12.0
		"TC":
			var near_res := 0
			for n in local_nodes:
				if not n.renewable and n.global_position.distance_to(wp) <= 8.0 * ts:
					near_res += 1
			if near_res < 3:
				score += 50.0
			if _touches_building_margin(game, cell, fp, 1):
				score += 35.0
		_:
			# Military production: BA, SB, AR, SG, TP — leave 1-tile walking lanes around doors
			score -= forward * 3.5
			if _touches_building_margin(game, cell, fp, 1):
				score += 28.0
	return score


func _touches_building_margin(game: RTSGame, cell: Vector2i, fp: Vector2i, margin: int) -> bool:
	for dy in range(-margin, fp.y + margin):
		for dx in range(-margin, fp.x + margin):
			if dx >= 0 and dx < fp.x and dy >= 0 and dy < fp.y:
				continue
			var k := Vector2i(cell.x + dx, cell.y + dy)
			if game.occupied_cells.has(k):
				return true
	return false


func _place_wall_arc(game: RTSGame, res_mgr: ResourceManager, commander: Node) -> RTSBuilding:
	var ts := game.map_data.tile_size
	var my_team: int = int(commander.team)
	var home_pos: Vector3 = commander.home_pos()
	var foe_pos: Vector3 = commander.foe_focus_pos()
	var fwd := Vector2(foe_pos.x - home_pos.x, foe_pos.z - home_pos.z)
	if fwd.length() < 0.1:
		return null
	fwd = fwd.normalized()
	var perp := Vector2(-fwd.y, fwd.x)
	var along_x := absf(fwd.y) >= absf(fwd.x)
	var turns := 0 if along_x else 1

	var best_cells: Array[Vector2i] = []
	var best_gate_cell := Vector2i(-999, -999)
	var best_r := 9.0
	var best_cnt := -1
	for r_t: float in [9.0, 10.5, 7.5]:
		var cand: Array[Vector2i] = []
		var g_cell := Vector2i(-999, -999)
		var prev_c := Vector2i(-999, -999)
		for i in range(-6, 7):
			var back_shift := float(maxi(0, absi(i) - 3))
			var pf := Vector2(home_pos.x, home_pos.z) + fwd * ((r_t - back_shift) * ts) + perp * (float(i) * ts)
			var c := Vector2i(roundi(pf.x / ts), roundi(pf.y / ts))
			if prev_c.x > -900 and absi(c.x - prev_c.x) > 0 and absi(c.y - prev_c.y) > 0:
				var br1 := Vector2i(c.x, prev_c.y)
				var br2 := Vector2i(prev_c.x, c.y)
				var br := br1 if game.can_place_building_for("WL", br1, Vector2i.ONE, my_team) else br2
				if not cand.has(br):
					cand.append(br)
			if not cand.has(c):
				cand.append(c)
			if i == 0:
				g_cell = c
			prev_c = c
		var ok_n := 0
		for cc in cand:
			if game.can_place_building_for("WL", cc, Vector2i.ONE, my_team):
				ok_n += 1
		if ok_n > best_cnt:
			best_cnt = ok_n
			best_cells = cand
			best_gate_cell = g_cell
			best_r = r_t

	if best_cnt <= 0:
		if commander.has_method("clear_stalled_build_reserve"):
			commander.clear_stalled_build_reserve("WL")
		return null

	var center := home_pos + Vector3(fwd.x, 0.0, fwd.y) * (best_r * ts)
	var has_gate := false
	for b in commander.my_buildings():
		if is_instance_valid(b) and not b.demolishing and b.data != null and b.data.id == "GT":
			if b.global_position.distance_to(center) <= 12.0 * ts:
				has_gate = true
				break

	# Order cells from center outward so central Gate + core front segments always go up first
	var ordered: Array[Vector2i] = []
	if best_gate_cell.x > -900:
		ordered = best_cells.duplicate()
		ordered.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
			return Vector2(a - best_gate_cell).length_squared() < Vector2(b - best_gate_cell).length_squared())
	else:
		ordered = best_cells

	var first_b: RTSBuilding = null
	var placed_sites: Array[RTSBuilding] = []
	for c in ordered:
		var bid := "WL"
		var cost := GameData.int_cost(GameData.building("WL").get("cost", {}))
		if not has_gate:
			var gt_cost := GameData.int_cost(GameData.building("GT").get("cost", {}))
			if res_mgr.can_afford(gt_cost) and game.can_place_building_for("GT", c, Vector2i.ONE, my_team):
				bid = "GT"
				cost = gt_cost
		if not res_mgr.can_afford(cost):
			break
		if not game.can_place_building_for(bid, c, Vector2i.ONE, my_team):
			continue
		var b := game.place_building_for(bid, c, turns, my_team)
		if b != null:
			if bid == "GT":
				has_gate = true
			if first_b == null:
				first_b = b
			placed_sites.append(b)
	if first_b != null:
		for si in range(mini(2, placed_sites.size())):
			_assign_initial_builders(commander, placed_sites[si])
		if commander.has_method("on_building_site_placed"):
			commander.on_building_site_placed()
		else:
			commander.priority_building = ""
			commander.reserved_cost = {}
	elif commander.has_method("clear_stalled_build_reserve"):
		commander.clear_stalled_build_reserve("WL")
	return first_b


func _assign_initial_builders(commander: Node, site: RTSBuilding) -> void:
	var best: RTSUnit = null
	var best_d := INF
	for u in commander.my_units():
		if not is_instance_valid(u) or u.dead or u.unit_type != "villager" or u.is_hiding():
			continue
		if u._build_target != null and is_instance_valid(u._build_target) and u._build_target.constructing:
			continue
		var d: float = u.global_position.distance_to(site.global_position) + (0.0 if u.is_idle() else 14.0)
		if d < best_d:
			best_d = d
			best = u
	if best != null:
		best.build(site)
