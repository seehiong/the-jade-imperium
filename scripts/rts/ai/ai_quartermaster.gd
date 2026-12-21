extends RefCounted
class_name AIQuartermaster
## Goldfish 3 — AI Production, Tech, Building Upgrades & Age-Up Quartermaster.
## Works for any team via `commander` (`my_buildings()`, `my_units()`, `team`).
## Queues research & upgrades BEFORE routine unit queues so tech never starves,
## and prioritizes Siege Workshops in Age III+. Spends only what the team has gathered.

const BUILDING_UNITS := {
	"BA": "infantry",
	"SB": "cavalry",
	"AR": "ranged",
	"SG": "siege",
	"TP": "monk",
}

const UPGRADE_PRIORITY := ["SG", "BA", "SB", "AR", "LC", "MC", "MI", "WT"]


func tick(game: RTSGame, res_mgr: ResourceManager, commander: Node) -> void:
	if game == null or res_mgr == null or commander == null:
		return
	var my_team: int = int(commander.team)
	var settlement := RTSGame.team_settlement(my_team)
	var reserve: Dictionary = commander.reserved_cost
	var blds: Array[RTSBuilding] = commander.my_buildings()
	var home_pos: Vector3 = commander.home_pos()
	var foe_pos: Vector3 = commander.foe_focus_pos()
	var rally_dir := (foe_pos - home_pos)
	rally_dir.y = 0.0
	rally_dir = rally_dir.normalized() if rally_dir.length() > 0.1 else Vector3.BACK
	var rally_spot := home_pos + rally_dir * 9.0

	# Count living + queued units per kind
	var have_counts := {"villager": 0, "scout": 0, "infantry": 0, "cavalry": 0, "ranged": 0, "siege": 0, "monk": 0}
	var mil_total := 0
	for u in commander.my_units():
		if is_instance_valid(u) and not u.dead:
			have_counts[u.unit_type] = int(have_counts.get(u.unit_type, 0)) + 1
			if u.is_military():
				mil_total += 1
	for b in blds:
		for j in b.queue:
			if str(j.get("type", "")) == "train":
				var k := str(j.get("id", ""))
				have_counts[k] = int(have_counts.get(k, 0)) + 1
				if k != "villager" and k != "scout":
					mil_total += 1

	var urgent_defense: bool = bool(commander.under_attack())

	# 1. Town Centers: Emergency repair and Age-up
	var tcs: Array[RTSBuilding] = []
	for b in blds:
		if is_instance_valid(b) and not b.constructing and not b.demolishing and b.data != null and b.data.id == "TC":
			tcs.append(b)
			if b.rally_point == null:
				b.rally_point = b.global_position + rally_dir * 4.5

	var vil_n := int(have_counts.get("villager", 0))
	_market_trade(game, res_mgr, my_team, reserve, vil_n, int(commander.target_villagers), commander)

	for tc in tcs:
		if tc.hp < tc.max_hp * 0.75 and not tc.has_queued("repair"):
			game.queue_repair(tc)
		if commander.wants_age_up() and game.upgrade_block(tc).is_empty() and tc.queue.size() < 2 and not tc.has_queued("upgrade"):
			if game.queue_upgrade(tc).is_empty():
				continue

	# 2. Research & Building Upgrades BEFORE routine troop training (prioritize military techs!)
	var mil_tech_count := 0
	for tid in res_mgr.researched.keys():
		if str(GameData.tech(str(tid)).get("building", "")) in ["BA", "SB", "AR", "SG", "AC"]:
			mil_tech_count += 1
	var allow_catchup_mil_tech := (mil_tech_count < res_mgr.current_age) and not urgent_defense and mil_total >= 2 and not bool(commander.wants_age_up())

	if not urgent_defense and mil_total >= 2:
		var mil_blds: Array[RTSBuilding] = []
		var eco_blds: Array[RTSBuilding] = []
		for b in blds:
			if not is_instance_valid(b) or b.constructing or b.demolishing or b.data == null:
				continue
			if b.data.id in ["BA", "SB", "AR", "SG", "AC"]:
				mil_blds.append(b)
			else:
				eco_blds.append(b)
		for b in mil_blds:
			if b.queue.size() < 2 and not b.has_queued("research"):
				if _try_queue_research(game, res_mgr, b, {} if allow_catchup_mil_tech else reserve):
					allow_catchup_mil_tech = false
		if mil_total >= 3:
			for b in eco_blds:
				if b.data.id == "TC" and vil_n < 6:
					continue
				if b.queue.size() < 2 and not b.has_queued("research"):
					_try_queue_research(game, res_mgr, b, reserve)

		if mil_total >= 4:
			var up_cands: Array[RTSBuilding] = []
			for b in blds:
				if not is_instance_valid(b) or b.constructing or b.demolishing or b.data == null:
					continue
				if b.data.id != "TC" and UPGRADE_PRIORITY.has(b.data.id) and b.queue.size() < 2 and not b.has_queued("upgrade") and game.upgrade_block(b).is_empty():
					up_cands.append(b)
			if not up_cands.is_empty():
				up_cands.sort_custom(func(a: RTSBuilding, b: RTSBuilding) -> bool:
					var pa := UPGRADE_PRIORITY.find(a.data.id)
					var pb := UPGRADE_PRIORITY.find(b.data.id)
					if a.level != b.level:
						return a.level < b.level
					return pa < pb)
				for ub in up_cands:
					var up_cost := GameData.upgrade_cost(ub.data.id, ub.level + 1)
					if _can_spend(res_mgr, up_cost, reserve, false):
						if game.queue_upgrade(ub).is_empty():
							break

	# 3. Town Center villager & scout training + fallback research
	var has_basic_mil_bld := false
	for b in blds:
		if is_instance_valid(b) and not b.constructing and not b.demolishing and b.data != null and b.data.id in ["BA", "SB", "AR"]:
			has_basic_mil_bld = true
			break
	var tc_want_vils := int(commander.target_villagers)
	if not commander.wants_age_up() and res_mgr.food > 950:
		tc_want_vils = mini(42, tc_want_vils + 4)
	for tc in tcs:
		if tc.queue.size() < 2:
			if commander.wants_age_up() and not tc.has_queued("upgrade") and not tc.queue.is_empty():
				continue
			vil_n = int(have_counts.get("villager", 0))
			var hold_vils_for_def := has_basic_mil_bld and mil_total < 3 and vil_n >= 9 and res_mgr.food < 130
			if not hold_vils_for_def and vil_n < tc_want_vils:
				var vcost := GameData.int_cost(GameData.unit("villager", settlement).get("cost", {}))
				if _can_spend(res_mgr, vcost, reserve, vil_n < 10):
					if game.queue_train(tc, "villager").is_empty():
						have_counts["villager"] = vil_n + 1
						continue
			if int(have_counts.get("scout", 0)) == 0 and vil_n >= 4:
				var sc_cost := GameData.int_cost(GameData.unit("scout", settlement).get("cost", {}))
				if _can_spend(res_mgr, sc_cost, reserve, false):
					if game.queue_train(tc, "scout").is_empty():
						have_counts["scout"] = 1
						continue
			if not tc.has_queued("research"):
				_try_queue_research(game, res_mgr, tc, reserve)

	# 4. Military production buildings weighted by Elephant's desired_army_weights + Age III+ Siege floor
	var weights: Dictionary = commander.desired_army_weights
	var prod_blds: Array[RTSBuilding] = []
	for b in blds:
		if not is_instance_valid(b) or b.constructing or b.demolishing or b.data == null:
			continue
		if BUILDING_UNITS.has(b.data.id) and b.queue.size() < 3:
			if b.rally_point == null:
				var r: RandomNumberGenerator = commander.rng()
				b.rally_point = rally_spot + Vector3(r.randf_range(-2.5, 2.5), 0.0, r.randf_range(-2.5, 2.5))
			prod_blds.append(b)

	var want_siege_min := (2 if res_mgr.current_age == 3 else 3) if res_mgr.current_age >= 3 else 0
	var need_siege_priority := int(have_counts.get("siege", 0)) < want_siege_min
	var has_ready_sg := false
	var has_ready_tp := false
	for pb in prod_blds:
		if pb.data.id == "SG":
			has_ready_sg = true
		elif pb.data.id == "TP":
			has_ready_tp = true
	var monk_w := float(weights.get("monk", 0.0))
	var want_monk_min := 2 if monk_w >= 0.12 else (1 if monk_w >= 0.04 else 0)
	var need_monk_priority := has_ready_tp and mil_total >= 4 and int(have_counts.get("monk", 0)) < want_monk_min
	var denom := float(maxi(mil_total, 1))
	prod_blds.sort_custom(func(a: RTSBuilding, b: RTSBuilding) -> bool:
		if need_siege_priority:
			var a_sg := a.data.id == "SG"
			var b_sg := b.data.id == "SG"
			if a_sg != b_sg:
				return a_sg
		if need_monk_priority:
			var a_tp := a.data.id == "TP"
			var b_tp := b.data.id == "TP"
			if a_tp != b_tp:
				return a_tp
		var ka: String = BUILDING_UNITS[a.data.id]
		var kb: String = BUILDING_UNITS[b.data.id]
		var da := float(weights.get(ka, 0.0)) - float(have_counts.get(ka, 0)) / denom
		var db := float(weights.get(kb, 0.0)) - float(have_counts.get(kb, 0)) / denom
		return da > db)

	var hold_for_age_up := bool(commander.wants_age_up()) and not urgent_defense and mil_total >= 18 and res_mgr.stone >= int(reserve.get("stone", 0)) - 180
	for b in prod_blds:
		var kind: String = BUILDING_UNITS[b.data.id]
		if float(weights.get(kind, 0.0)) <= 0.01 and mil_total >= 4 and not (kind == "siege" and need_siege_priority):
			continue
		var ucost := GameData.int_cost(GameData.unit(kind, settlement).get("cost", {}))
		var first_siege := (kind == "siege" and int(have_counts.get("siege", 0)) == 0)
		if has_ready_sg and int(have_counts.get("siege", 0)) == 0 and kind != "siege" and int(ucost.get("gold", 0)) > 0 and res_mgr.gold < 260:
			continue
		if hold_for_age_up and not first_siege and not _has_surplus(res_mgr, ucost, reserve, 2.0):
			continue
		if b.queue.size() >= 2 and not _has_surplus(res_mgr, ucost, reserve, 2.5):
			continue
		if not _can_spend(res_mgr, ucost, reserve, urgent_defense or first_siege):
			continue
		if game.queue_train(b, kind).is_empty():
			have_counts[kind] = int(have_counts.get(kind, 0)) + 1
			mil_total += 1
			if kind == "siege":
				need_siege_priority = int(have_counts.get("siege", 0)) < want_siege_min
			elif kind == "monk":
				need_monk_priority = has_ready_tp and mil_total >= 4 and int(have_counts.get("monk", 0)) < want_monk_min

	# 5. Building repairs
	for b in blds:
		if not is_instance_valid(b) or b.constructing or b.demolishing or b.data == null:
			continue
		if b.hp < b.max_hp * 0.65 and not b.has_queued("repair") and b.queue.size() < 2:
			if _can_spend(res_mgr, game.repair_cost(b), reserve, b.data.id == "WT"):
				game.queue_repair(b)


## At most one Market trade per tick, through the same game.market_trade() players use.
## Sells a bloated resource into a starved one (or for Jade), and buys with spare Jade
## when food runs out while villagers are still wanted. Never dips into reserved Jade.
func _market_trade(game: RTSGame, res_mgr: ResourceManager, team: int, reserve: Dictionary, vil_n: int, want_vils: int, commander: Node) -> void:
	if not game.has_finished_market(team):
		return
	var mk := game.market_for(team)
	var mcfg: Dictionary = commander.cfg.get("commander", {}).get("market", {})
	var active := str(commander.doctrine.get("market", "")) == "active"
	var jade_keep := int(reserve.get("jade", 0)) + int(mcfg.get("keep_jade", 40))
	var sell_at := int(mcfg.get("active_sell_surplus_at", 800)) if active else int(mcfg.get("sell_surplus_at", 1400))
	var scarce := ""
	var scarce_amt := 999999
	for r in RTSMarket.RESOURCES:
		var amt := res_mgr.get_amount(r)
		var need := maxi(150, int(reserve.get(r, 0)))
		if amt < need and amt < scarce_amt:
			scarce_amt = amt
			scarce = r
	if res_mgr.food < 90 and vil_n < want_vils:
		scarce = "food"
	var bloat := ""
	var bloat_amt := 0
	for r in RTSMarket.RESOURCES:
		var amt := res_mgr.get_amount(r)
		if r != scarce and amt > int(mcfg.get("float_at", 500)) and amt >= int(reserve.get(r, 0)) + 300 and amt > bloat_amt:
			bloat_amt = amt
			bloat = r
	if not scarce.is_empty():
		if not bloat.is_empty() and res_mgr.jade + mk.sell_price(bloat) - mk.buy_price(scarce) >= jade_keep:
			game.market_trade(team, "exchange", bloat, scarce)
			return
		if res_mgr.jade - mk.buy_price(scarce) >= jade_keep + 60:
			game.market_trade(team, "buy", scarce)
			return
	if not bloat.is_empty() and bloat_amt > sell_at:
		game.market_trade(team, "sell", bloat)


func _try_queue_research(game: RTSGame, res_mgr: ResourceManager, b: RTSBuilding, reserve: Dictionary) -> bool:
	for cmd in b.data.commands:
		var s := str(cmd)
		if not s.begins_with("research:"):
			continue
		var tid := s.substr(9)
		if res_mgr.researched.has(tid) or game.research_queued_at(tid, b.team) != null:
			continue
		if not game.research_block(b, tid).is_empty():
			continue
		var cost := GameData.int_cost(GameData.tech(tid).get("cost", {}))
		if _can_spend(res_mgr, cost, reserve, false):
			if game.queue_research(b, tid).is_empty():
				return true
	return false


func _can_spend(res_mgr: ResourceManager, cost: Dictionary, reserve: Dictionary, urgent: bool) -> bool:
	if not res_mgr.can_afford(cost):
		return false
	if urgent or reserve.is_empty():
		return true
	for k in reserve.keys():
		var ks := str(k)
		var spend := int(cost.get(ks, 0))
		if spend <= 0:
			continue
		var left := res_mgr.get_amount(ks) - spend
		if left < int(reserve[k]):
			return false
	return true


func _has_surplus(res_mgr: ResourceManager, cost: Dictionary, reserve: Dictionary, mult: float) -> bool:
	for k in cost.keys():
		var ks := str(k)
		var req := ceili(float(cost[k]) * mult) + int(reserve.get(ks, 0))
		if res_mgr.get_amount(ks) < req:
			return false
	return true
