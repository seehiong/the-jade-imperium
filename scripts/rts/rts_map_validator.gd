extends RefCounted
class_name RTSMapValidator
## Checks that a skirmish map is playable, beyond what RTSMapParser checks (format, tokens,
## footprints). Rules have codes; thresholds live in data/map_rules.json.
##
##   MAP-001  ERROR    the map does not parse (RTSMapParser errors)
##   MAP-010  ERROR    no Town Center (no player start)
##   MAP-011  WARNING  more than one Town Center (skirmish has one player for now)
##   MAP-012  WARNING  fewer starting villagers than min_start_villagers
##   MAP-020  ERROR    wood, gold or stone missing from the map
##   MAP-021  WARNING  less than min_home of a resource within home_radius of the TC
##   MAP-022  WARNING  resources no villager can walk to from the TC
##   MAP-030  ERROR    starting units that cannot reach the TC
##   MAP-031  WARNING  fewer free 2x2 building sites near the TC than min_build_sites
##   MAP-040  WARNING  the map's resources cannot even reach Age II (economy gauge)
##
## The economy gauge sums, per Age, the Town Center upgrades (GameData.upgrade_cost) and the
## age_plan buildings, and compares them with the starting stock plus every reachable
## resource on the map. Food is renewable (farms), so only their wood counts. Jade (from
## level 7) is not on maps; Ages needing it are reported as such.
##
##   var r := RTSMapValidator.validate(map_data)
##   r["findings"]  -> [{"code", "level", "msg"}]     r["report"] -> {...}

const RULES_PATH := "res://data/map_rules.json"
const RES_TOKENS := {"TR": "wood", "AU": "gold", "ST": "stone"}


static func rules() -> Dictionary:
	var f := FileAccess.open(RULES_PATH, FileAccess.READ)
	return JSON.parse_string(f.get_as_text()) if f != null else {}


static func validate(md: RTSMapParser.MapData, mission: Dictionary = {}) -> Dictionary:
	var out: Array = []
	var report := {}
	if md == null:
		out.append(_f("MAP-001", "ERROR", "map could not be read"))
		return {"findings": out, "report": report}
	for e in md.errors:
		out.append(_f("MAP-001", "ERROR", str(e)))
	if not md.errors.is_empty():
		return {"findings": out, "report": report}
	var r := rules()
	var w := md.width
	var h := md.height
	var ter: Array = md.layers["terrain"]
	var res: Array = md.layers["resources"]
	var bld: Array = md.layers["buildings"]
	var uni: Array = md.layers["units"]

	# Blocked tiles: impassable terrain, building footprints, resource tiles (trees and mines).
	var blocked := {}
	var tcs: Array[Vector2i] = []
	for y in h:
		for x in w:
			if not RTSMapParser.TERRAIN_WALKABLE.get(str(ter[y][x]), false):
				blocked[Vector2i(x, y)] = true
			# Mines and stone block for good; trees only until cut, so forests are walked
			# into as they are cleared (an inner tree is reachable once its neighbours fall).
			if str(res[y][x]) in ["AU", "ST"]:
				blocked[Vector2i(x, y)] = true
			var b := str(bld[y][x])
			if b != "..":
				if b == "TC":
					tcs.append(Vector2i(x, y))
				if b == "FM":
					continue  # fields are walked on (as in the path grid)
				var fp: Vector2i = RTSMapParser.BUILDING_FOOTPRINTS.get(b, Vector2i(2, 2))
				for dy in fp.y:
					for dx in fp.x:
						blocked[Vector2i(x + dx, y + dy)] = true

	if tcs.is_empty():
		out.append(_f("MAP-010", "ERROR", "no Town Center: the player has no start"))
		return {"findings": out, "report": report}
	if tcs.size() > 1:
		out.append(_f("MAP-011", "WARNING", "%d Town Centers: skirmish uses the first as the player start" % tcs.size()))
	var tc := tcs[0]
	var tc_center := Vector2(tc) + Vector2(1, 1)  # 3x3 footprint
	report["town_center"] = tc

	# Walkable flood from the tiles round the Town Center.
	var reach := {}
	var queue: Array[Vector2i] = []
	for dy in range(-1, 4):
		for dx in range(-1, 4):
			var c := tc + Vector2i(dx, dy)
			if _in(c, w, h) and not blocked.has(c):
				reach[c] = true
				queue.append(c)
	while not queue.is_empty():
		var c: Vector2i = queue.pop_back()
		for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var n: Vector2i = c + d
			if _in(n, w, h) and not blocked.has(n) and not reach.has(n):
				reach[n] = true
				queue.append(n)

	# Units: count villagers, and every start unit must reach home.
	var villagers := 0
	var stranded := 0
	for y in h:
		for x in w:
			var u := str(uni[y][x])
			if u == "..":
				continue
			if u == "VL":
				villagers += 1
			if not reach.has(Vector2i(x, y)):
				stranded += 1
	report["start_villagers"] = villagers
	if villagers < int(r.get("min_start_villagers", 3)):
		out.append(_f("MAP-012", "WARNING", "%d starting villagers (want at least %d)" % [villagers, int(r.get("min_start_villagers", 3))]))
	if stranded > 0:
		out.append(_f("MAP-030", "ERROR", "%d starting units cannot walk to the Town Center" % stranded))

	# Resources: totals, reachable totals, home totals.
	var amount := {}
	for tok in RES_TOKENS:
		amount[tok] = int(RTSGame.RESOURCE_SPECS[tok][2])
	var total := {"wood": 0, "gold": 0, "stone": 0}
	var reachable := {"wood": 0, "gold": 0, "stone": 0}
	var home := {"wood": 0, "gold": 0, "stone": 0}
	var unreachable_tiles := 0
	var radius := float(r.get("home_radius", 12))
	for y in h:
		for x in w:
			var tok := str(res[y][x])
			if not RES_TOKENS.has(tok):
				continue
			var kind: String = RES_TOKENS[tok]
			var a: int = amount[tok]
			total[kind] += a
			var c := Vector2i(x, y)
			var ok := reach.has(c)
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, -1), Vector2i(1, -1), Vector2i(-1, 1)]:
				if reach.has(c + d):
					ok = true
					break
			if ok:
				reachable[kind] += a
				if Vector2(c).distance_to(tc_center) <= radius:
					home[kind] += a
			else:
				unreachable_tiles += 1
	report["total"] = total
	report["reachable"] = reachable
	report["home"] = home
	for kind in ["wood", "gold", "stone"]:
		if int(total[kind]) == 0:
			out.append(_f("MAP-020", "ERROR", "no %s on the map" % kind))
	var min_home: Dictionary = r.get("min_home", {})
	for kind in min_home:
		if int(total.get(kind, 0)) > 0 and int(home.get(kind, 0)) < int(min_home[kind]):
			out.append(_f("MAP-021", "WARNING", "only %d %s within %d tiles of the Town Center (want %d)" % [home[kind], kind, int(radius), int(min_home[kind])]))
	if unreachable_tiles > 0:
		out.append(_f("MAP-022", "WARNING", "%d resource tiles cannot be reached on foot from the Town Center" % unreachable_tiles))

	# Building sites: non-overlapping free 2x2 squares near home.
	var sites := 0
	var taken := {}
	for y in range(int(tc_center.y - radius), int(tc_center.y + radius)):
		for x in range(int(tc_center.x - radius), int(tc_center.x + radius)):
			var free := true
			for dy in 2:
				for dx in 2:
					var c := Vector2i(x + dx, y + dy)
					if not _in(c, w, h) or not reach.has(c) or taken.has(c) or str(ter[c.y][c.x]) == "RD" or str(res[c.y][c.x]) != "..":
						free = false
			if free:
				sites += 1
				for dy in 2:
					for dx in 2:
						taken[Vector2i(x + dx, y + dy)] = true
	report["build_sites"] = sites
	if sites < int(r.get("min_build_sites", 10)):
		out.append(_f("MAP-031", "WARNING", "%d free 2x2 building sites near the Town Center (want %d)" % [sites, int(r.get("min_build_sites", 10))]))

	# Economy gauge.
	var p_cfg: Dictionary = mission.get("player", {})
	var eff_age := int(p_cfg.get("start_age", md.start_age))
	var eff_stock: Dictionary = p_cfg.get("start_resources", {})
	var gauge := economy_gauge(reachable, r, eff_age, eff_stock, md.start_resources)
	report["ages"] = gauge
	if eff_age < 2 and gauge.size() > 0 and not bool(gauge[0]["ok"]):
		out.append(_f("MAP-040", "WARNING", "the map's resources cannot reach Age II: short of %s" % gauge[0]["short"]))

	# Campaign archetype checks (wide-grid siege fords & fixed Jade Race coordinates).
	var arch := str(mission.get("archetype", ""))
	if arch == "siege_assault" or arch == "river_siege":
		var e_cfg: Dictionary = mission.get("enemy", {})
		var enemy_pt := Vector2(-1.0, -1.0)
		var pre_b: Array = e_cfg.get("preplaced_buildings", [])
		for pb in pre_b:
			if pb is Dictionary and str((pb as Dictionary).get("id", "")) == "TC":
				var pc: Array = (pb as Dictionary).get("cell", [])
				if pc.size() >= 2:
					enemy_pt = Vector2(float(pc[0]) + 1.0, float(pc[1]) + 1.0)
					break
		if enemy_pt.x < 0.0 and md.enemy_start.x >= 0:
			enemy_pt = Vector2(md.enemy_start) + Vector2(1.0, 1.0)
		if enemy_pt.x >= 0.0:
			var pg := RTSPathGrid.new()
			pg.build(md)
			var p_from := Vector3((tc_center.x + 2.5) * md.tile_size, 0.0, tc_center.y * md.tile_size)
			var p_to := Vector3((enemy_pt.x - 2.5) * md.tile_size, 0.0, enemy_pt.y * md.tile_size)
			if not pg.is_free(pg.to_cell(p_from), true):
				p_from = Vector3(tc_center.x * md.tile_size, 0.0, (tc_center.y + 3.0) * md.tile_size)
			if not pg.is_free(pg.to_cell(p_to), true):
				p_to = Vector3(enemy_pt.x * md.tile_size, 0.0, (enemy_pt.y + 3.0) * md.tile_size)
			var siege_pts := pg.find_path(p_from, p_to, true)
			var siege_reached := false
			if not siege_pts.is_empty():
				var end_pt := siege_pts[siege_pts.size() - 1]
				siege_reached = Vector2(end_pt.x - p_to.x, end_pt.z - p_to.z).length() <= md.tile_size * 3.0
			if not siege_reached:
				out.append(_f("MAP-050", "ERROR", "no siege-passable (big=true) route from player TC to enemy fortress"))

	var jade_setup: Dictionary = mission.get("jade_setup", {})
	if not jade_setup.is_empty():
		for item in jade_setup.get("fixed_chests", []):
			if item is Dictionary and (item as Dictionary).get("cell", []).size() >= 2:
				var jc := Vector2i(int(item["cell"][0]), int(item["cell"][1]))
				if not _in(jc, w, h) or not RTSMapParser.TERRAIN_WALKABLE.get(str(ter[jc.y][jc.x]), false) or blocked.has(jc):
					out.append(_f("MAP-051", "ERROR", "fixed Jade chest cell %s is unwalkable or blocked" % jc))
		for rc in jade_setup.get("respawn_cells", []):
			if rc is Array and rc.size() >= 2:
				var rcell := Vector2i(int(rc[0]), int(rc[1]))
				if not _in(rcell, w, h) or not RTSMapParser.TERRAIN_WALKABLE.get(str(ter[rcell.y][rcell.x]), false) or blocked.has(rcell):
					out.append(_f("MAP-051", "ERROR", "Jade respawn cell %s is unwalkable or blocked" % rcell))

	return {"findings": out, "report": report}


## Per Age (II..V): cumulative cost (TC upgrades + age_plan buildings), what the starting
## stock plus `reachable` covers, and what is short. [{"age", "cost", "ok", "short", "jade"}]
static func economy_gauge(reachable: Dictionary, r: Dictionary, start_age: int = 1, start_res: Dictionary = {}, flat_start_res: int = -1) -> Array:
	var rm := ResourceManager.new()
	var base_w := int(start_res.get("wood", flat_start_res if flat_start_res >= 0 else rm.wood))
	var base_s := int(start_res.get("stone", flat_start_res if flat_start_res >= 0 else rm.stone))
	var base_g := int(start_res.get("gold", flat_start_res if flat_start_res >= 0 else rm.gold))
	var jade_start := int(start_res.get("jade", flat_start_res if flat_start_res >= 0 else rm.jade))
	var have := {"wood": base_w + int(reachable.get("wood", 0)), "stone": base_s + int(reachable.get("stone", 0)),
		"gold": base_g + int(reachable.get("gold", 0))}
	rm.free()
	var need := {"wood": 0, "stone": 0, "gold": 0, "jade": 0}
	var per_age := int(GameData.levels().get("per_age", 2))
	var plan: Dictionary = r.get("age_plan", {})
	var out: Array = []
	var eff_start := clampi(start_age, 1, 5)
	var level := maxi(1, eff_start * per_age - 1)
	for age in range(maxi(2, eff_start + 1), 6):
		# Town Center: up to the first level of this Age (2n - 1).
		var target := per_age * (age - 1) + 1
		while level < target:
			level += 1
			var c := GameData.upgrade_cost("TC", level)
			for k in c:
				need[k] = int(need.get(k, 0)) + int(c[k])
		for id in plan.get(str(age), {}):
			var bc := GameData.int_cost(GameData.building(str(id)).get("cost", {}))
			for k in bc:
				need[k] = int(need.get(k, 0)) + int(bc[k]) * int(plan[str(age)][id])
		var short := []
		for k in ["wood", "stone", "gold"]:
			if int(need.get(k, 0)) > int(have[k]):
				short.append("%d %s" % [int(need[k]) - int(have[k]), k])
		var jade_short := int(need.get("jade", 0)) > jade_start
		out.append({"age": age, "cost": need.duplicate(), "ok": short.is_empty(), "short": ", ".join(short), "jade": jade_short})
	return out


static func _f(code: String, level: String, msg: String) -> Dictionary:
	return {"code": code, "level": level, "msg": msg}


static func _in(c: Vector2i, w: int, h: int) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < w and c.y < h
