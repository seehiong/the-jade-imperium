extends Node
## Post-Mortem AI Match Logger & Automated Anomaly Detector.
## Records discrete lifecycle events (Age-ups, techs researched, buildings built/lost,
## combat losses) and 15-second telemetry snapshots to `res://logs/ai_postmortem_latest.jsonl`
## and generates a structured Markdown report at `res://logs/ai_postmortem_summary.md`
## (falling back to `user://logs/` if `res://logs` is not writable in exported builds).

const SAMPLE_INTERVAL := 15.0
const SUMMARY_FLUSH_INTERVAL := 30.0
const RES_LOG_DIR := "res://logs"
const USER_LOG_DIR := "user://logs"

var game: RTSGame
var log_dir: String = RES_LOG_DIR
var jsonl_path: String = ""
var summary_path: String = ""

var _sample_t: float = 0.0
var _flush_t: float = 0.0
var _snapshots: Array[Dictionary] = []
var _events: Array[Dictionary] = []
var _anomalies: Array[Dictionary] = []
var _anomaly_seen: Dictionary = {}  # key -> true
var _streak: Dictionary = {}        # key -> consecutive snapshot count
var _seen_techs: Dictionary = {1: {}, 2: {}}
var _match_result: String = "In Progress"


func setup(g: RTSGame) -> void:
	game = g
	log_dir = _pick_writable_dir()
	jsonl_path = log_dir + "/ai_postmortem_latest.jsonl"
	summary_path = log_dir + "/ai_postmortem_summary.md"

	var f := FileAccess.open(jsonl_path, FileAccess.WRITE)
	if f != null:
		f.close()

	if game.building_completed.is_connected(_on_building_completed) == false:
		game.building_completed.connect(_on_building_completed)
	if game.building_destroyed.is_connected(_on_building_destroyed) == false:
		game.building_destroyed.connect(_on_building_destroyed)
	var prm := game.res_mgr_for(TeamColors.PLAYER)
	if prm != null and not prm.age_changed.is_connected(_on_p_age_changed):
		prm.age_changed.connect(_on_p_age_changed)
	var erm := game.res_mgr_for(TeamColors.ENEMY)
	if erm != null and not erm.age_changed.is_connected(_on_e_age_changed):
		erm.age_changed.connect(_on_e_age_changed)
	if game.objectives != null:
		if not game.objectives.victory.is_connected(_on_victory):
			game.objectives.victory.connect(_on_victory)
		if not game.objectives.defeat.is_connected(_on_defeat):
			game.objectives.defeat.connect(_on_defeat)

	var md := game.map_data
	var p_cmd: RTSEnemyCommander = game.player_ai as RTSEnemyCommander if (RTSGame.player_ai_enabled and game.player_ai is RTSEnemyCommander) else null
	var e_cmd: RTSEnemyCommander = game.enemy_ai as RTSEnemyCommander if (game.enemy_ai is RTSEnemyCommander) else null
	log_event("match_start", 0, {
		"map": md.name if md != null else "Unknown",
		"player_settlement": RTSGame.player_settlement,
		"enemy_settlement": RTSGame.enemy_settlement,
		"player_ai_enabled": RTSGame.player_ai_enabled,
		"player_ai_style": p_cmd.style_id if p_cmd != null else (RTSGame.player_ai_style if RTSGame.player_ai_enabled else "human"),
		"player_ai_requested_style": p_cmd.requested_style_id if p_cmd != null else (RTSGame.player_ai_style if RTSGame.player_ai_enabled else "human"),
		"player_ai_doctrine": p_cmd.doctrine_id if p_cmd != null else "none",
		"player_generation": p_cmd.generation_num if p_cmd != null else 0,
		"enemy_ai_style": e_cmd.style_id if e_cmd != null else "raids",
		"enemy_ai_requested_style": e_cmd.requested_style_id if e_cmd != null else "raids",
		"enemy_ai_doctrine": e_cmd.doctrine_id if e_cmd != null else "none",
		"enemy_generation": e_cmd.generation_num if e_cmd != null else 0,
		"upgrade_mode": game.upgrade_mode,
	})
	_take_snapshot()
	flush_summary("match_start")


func _pick_writable_dir() -> String:
	for d: String in [RES_LOG_DIR, USER_LOG_DIR]:
		var abs_dir := ProjectSettings.globalize_path(d)
		DirAccess.make_dir_recursive_absolute(abs_dir)
		var probe_path: String = d + "/.write_probe"
		var probe := FileAccess.open(probe_path, FileAccess.WRITE)
		if probe != null:
			probe.close()
			DirAccess.remove_absolute(ProjectSettings.globalize_path(probe_path))
			return d
	return USER_LOG_DIR


func _process(delta: float) -> void:
	if game == null:
		return
	if game.objectives != null and (game.objectives.won or game.objectives.lost):
		return
	_check_new_researches(TeamColors.PLAYER)
	_check_new_researches(TeamColors.ENEMY)
	_sample_t += delta
	if _sample_t >= SAMPLE_INTERVAL:
		_sample_t -= SAMPLE_INTERVAL
		_take_snapshot()
	_flush_t += delta
	if _flush_t >= SUMMARY_FLUSH_INTERVAL:
		_flush_t -= SUMMARY_FLUSH_INTERVAL
		flush_summary("periodic")


func _check_new_researches(team: int) -> void:
	var rm := game.res_mgr_for(team)
	if rm == null:
		return
	var seen: Dictionary = _seen_techs[team]
	for tid in rm.researched.keys():
		var s := str(tid)
		if not seen.has(s):
			seen[s] = true
			log_event("tech_researched", team, {"tech": s, "name": str(GameData.tech(s).get("name", s))})


func _on_p_age_changed(age: int) -> void:
	log_event("age_up", TeamColors.PLAYER, {"age": age})


func _on_e_age_changed(age: int) -> void:
	log_event("age_up", TeamColors.ENEMY, {"age": age})


func _on_building_completed(b: RTSBuilding) -> void:
	if b == null or b.data == null:
		return
	if GameData.building(b.data.id).get("wall", false):
		return
	log_event("building_completed", b.team, {"id": b.data.id, "name": b.data.display_name, "level": b.level})


func _on_building_destroyed(b: RTSBuilding) -> void:
	if b == null or b.data == null:
		return
	if GameData.building(b.data.id).get("wall", false):
		return
	log_event("building_destroyed", b.team, {"id": b.data.id, "name": b.data.display_name})


func _on_victory() -> void:
	_match_result = "Victory (Player Side)"
	_take_snapshot()
	flush_summary("victory")


func _on_defeat() -> void:
	_match_result = "Defeat (Enemy Side Won)"
	_take_snapshot()
	flush_summary("defeat")


func log_event(kind: String, team: int, payload: Dictionary = {}) -> void:
	var t := game.match_elapsed if game != null else 0.0
	var rec := {
		"t": snappedf(t, 0.1),
		"event": kind,
		"team": team,
		"data": payload,
	}
	_events.append(rec)
	if _events.size() > 400:
		_events.remove_at(0)
	_append_jsonl(rec)


func _append_jsonl(rec: Dictionary) -> void:
	if jsonl_path.is_empty():
		return
	var f := FileAccess.open(jsonl_path, FileAccess.READ_WRITE)
	if f == null:
		f = FileAccess.open(jsonl_path, FileAccess.WRITE)
	if f == null:
		return
	f.seek_end()
	f.store_line(JSON.stringify(rec))
	f.close()


func _team_metrics(team: int) -> Dictionary:
	var rm := game.res_mgr_for(team)
	var blds := game.get_buildings_for(team)
	var wb := game.worker_breakdown(team)
	var cmd: Node = game.player_ai if team == TeamColors.PLAYER else game.enemy_ai
	var ai_d: Dictionary = cmd.debug_summary() if (cmd != null and cmd.has_method("debug_summary") and (team != TeamColors.PLAYER or RTSGame.player_ai_enabled)) else {}

	var b_counts: Dictionary = {}
	var queued_jobs := 0
	var has_tc := false
	for b in blds:
		if not is_instance_valid(b) or b.demolishing or b.data == null:
			continue
		b_counts[b.data.id] = int(b_counts.get(b.data.id, 0)) + 1
		if b.data.id == "TC" and not b.constructing:
			has_tc = true
		queued_jobs += b.queue.size()

	var vils := 0
	var mil := 0
	var siege := 0
	for u in game.units_for(team):
		if is_instance_valid(u) and not u.dead:
			if u.unit_type == "villager":
				vils += 1
			elif u.is_military():
				mil += 1
				if u.unit_type == "siege":
					siege += 1

	var mil_techs := 0
	if rm != null:
		for tid in rm.researched.keys():
			var b_src := str(GameData.tech(str(tid)).get("building", ""))
			if b_src in ["BA", "SB", "AR", "SG", "AC"]:
				mil_techs += 1

	return {
		"age": rm.current_age if rm != null else 1,
		"vils": vils,
		"mil": mil,
		"idle_mil": int(wb.get("idle_military", 0)),
		"siege": siege,
		"sg_blds": int(b_counts.get("SG", 0)),
		"has_tc": has_tc,
		"queued": queued_jobs,
		"techs": rm.researched.size() if rm != null else 0,
		"mil_techs": mil_techs,
		"food": rm.food if rm != null else 0,
		"wood": rm.wood if rm != null else 0,
		"stone": rm.stone if rm != null else 0,
		"gold": rm.gold if rm != null else 0,
		"jade": rm.jade if rm != null else 0,
		"pop_cap": rm.pop_cap if rm != null else 0,
		"build": str(ai_d.get("priority_building", "")),
		"age_up": bool(ai_d.get("wants_age_up", false)),
		"squads": ai_d.get("squads", {}),
	}


func _take_snapshot() -> void:
	if game == null:
		return
	var p := _team_metrics(TeamColors.PLAYER)
	var e := _team_metrics(TeamColors.ENEMY)
	var snap := {"t": snappedf(game.match_elapsed, 0.1), "p": p, "e": e}
	_snapshots.append(snap)
	_append_jsonl({"t": snap["t"], "event": "snapshot", "p": p, "e": e})
	_detect_anomalies(snap["t"], TeamColors.PLAYER, p, e)
	_detect_anomalies(snap["t"], TeamColors.ENEMY, e, p)


func _detect_anomalies(t: float, team: int, m: Dictionary, foe_m: Dictionary) -> void:
	var tag := "PLAYER" if team == TeamColors.PLAYER else "ENEMY"
	var is_ai := (team == TeamColors.ENEMY and game.enemy_ai != null) or (team == TeamColors.PLAYER and RTSGame.player_ai_enabled and game.player_ai != null)
	if not is_ai:
		return

	var mil_t_k := "%d_no_mil_tech" % team
	if int(m["age"]) >= 3 and int(m["mil_techs"]) == 0:
		_streak[mil_t_k] = int(_streak.get(mil_t_k, 0)) + 1
		if int(_streak[mil_t_k]) >= 14:
			_flag_anomaly(t, team, "NO_MIL_TECH_BY_AGE3", "%s in Age %d with 0 military techs researched" % [tag, int(m["age"])])
	else:
		_streak[mil_t_k] = 0

	var sg_k := "%d_no_siege" % team
	var foe_has_sg := int(m["sg_blds"]) > 0
	if int(m["age"]) >= 4 and (not foe_has_sg or (int(m["siege"]) == 0 and int((game.units_created if team == TeamColors.PLAYER else game.enemy_units_created).get("siege", 0)) == 0)):
		_streak[sg_k] = int(_streak.get(sg_k, 0)) + 1
		if int(_streak[sg_k]) >= 8:
			_flag_anomaly(t, team, "NO_SIEGE_BY_AGE4", "%s in Age %d with %d SG and 0 siege engines built" % [tag, int(m["age"]), int(m["sg_blds"])])
	else:
		_streak[sg_k] = 0

	var idle_k := "%d_idle_mil" % team
	var foe_has_stronghold: bool = (int(game.enemy_ai.remaining_stronghold_buildings()) > 0) if (team == TeamColors.PLAYER and game.enemy_ai != null and game.enemy_ai.has_method("remaining_stronghold_buildings")) else bool(foe_m["has_tc"])
	var sq_d: Dictionary = m.get("squads", {})
	var atk_active := int(sq_d.get("siege_push", {}).get("size", 0)) + int(sq_d.get("flank_attack", {}).get("size", 0)) + int(sq_d.get("eco_harass", {}).get("size", 0))
	var idle_limit := 4 if atk_active > 0 else 10
	if int(m["idle_mil"]) >= 6 and foe_has_stronghold:
		_streak[idle_k] = int(_streak.get(idle_k, 0)) + 1
		if int(_streak[idle_k]) >= idle_limit:
			_flag_anomaly(t, team, "HIGH_IDLE_MILITARY", "%s has %d idle military units for >=%ds" % [tag, int(m["idle_mil"]), idle_limit * 15])
	else:
		_streak[idle_k] = 0

	var float_k := "%d_float" % team
	if int(m["food"]) + int(m["wood"]) > 1500 and int(m["vils"]) + int(m["mil"]) < 50 and int(m["queued"]) == 0:
		_streak[float_k] = int(_streak.get(float_k, 0)) + 1
		if int(_streak[float_k]) >= 2:
			_flag_anomaly(t, team, "RESOURCE_FLOAT_STALL", "%s floating %d Food+%d Wood with empty queues" % [tag, int(m["food"]), int(m["wood"])])
	else:
		_streak[float_k] = 0

	var vil_k := "%d_zero_vil" % team
	if int(m["vils"]) == 0 and bool(m["has_tc"]):
		_streak[vil_k] = int(_streak.get(vil_k, 0)) + 1
		if int(_streak[vil_k]) >= 2:
			_flag_anomaly(t, team, "VILLAGER_WIPEOUT_LOCK", "%s stuck at 0 villagers while TC still stands (Food=%d Gold=%d)" % [tag, int(m["food"]), int(m["gold"])])
	else:
		_streak[vil_k] = 0


func _flag_anomaly(t: float, team: int, code: String, msg: String) -> void:
	var key := "%d:%s" % [team, code]
	if _anomaly_seen.has(key):
		return
	_anomaly_seen[key] = true
	var entry := {"t": t, "team": team, "code": code, "message": msg}
	_anomalies.append(entry)
	log_event("anomaly", team, {"code": code, "message": msg})


func _fmt_time(seconds: float) -> String:
	var s := maxi(0, int(seconds))
	if s >= 3600:
		return "%dh %02dm %02ds" % [s / 3600, (s % 3600) / 60, s % 60]
	return "%02d:%02d" % [s / 60, s % 60]


static func _format_ctrl_mode(cmd: RTSEnemyCommander, fallback_diff: String) -> String:
	var req := cmd.requested_style_id
	var st := cmd.style_id
	var style_part := "%s→%s" % [req, st] if (req in ["adaptive", "random"] and req != st) else st
	if not cmd.pivoted_from.is_empty():
		style_part = "%s (pivoted from %s)" % [style_part, cmd.pivoted_from]
	var gen_part := " · Gen #%d" % cmd.generation_num if cmd.generation_num > 0 else ""
	return "AI (%s/%s · %s%s)" % [style_part, cmd.difficulty_id if not cmd.difficulty_id.is_empty() else fallback_diff, cmd.doctrine_label, gen_part]


func flush_summary(reason: String = "manual") -> String:
	if game == null or summary_path.is_empty():
		return ""
	var lines := PackedStringArray()
	var md := game.map_data
	var p_mode := _format_ctrl_mode(game.player_ai as RTSEnemyCommander, RTSGame.player_ai_difficulty) if (RTSGame.player_ai_enabled and game.player_ai is RTSEnemyCommander) else ("AI (%s/%s)" % [RTSGame.player_ai_style, RTSGame.player_ai_difficulty] if RTSGame.player_ai_enabled else "Human")
	var e_mode := _format_ctrl_mode(game.enemy_ai as RTSEnemyCommander, "normal") if game.enemy_ai is RTSEnemyCommander else "Raider Waves"

	lines.append("# AI Match Post-Mortem Summary")
	lines.append("")
	lines.append("- **Map:** %s | **Factions:** %s vs %s" % [md.name if md != null else "Unknown", RTSGame.player_settlement.capitalize(), RTSGame.enemy_settlement.capitalize()])
	lines.append("- **Controllers:** Player = `%s` | Enemy = `%s`" % [p_mode, e_mode])
	lines.append("- **Match Elapsed:** %s | **Status:** %s (flushed: `%s`)" % [_fmt_time(game.match_elapsed), _match_result, reason])
	lines.append("")

	if not game.last_ai_adaptation_summary.is_empty():
		var ad := game.last_ai_adaptation_summary
		lines.append("## Cross-Round Adaptation (Tier B)")
		lines.append("- **Round Recorded:** #%d | **Winner:** %s" % [int(ad.get("round", 0)), str(ad.get("winner", ""))])
		var ad_notes: Dictionary = ad.get("notes", {})
		for sk in ad_notes.keys():
			lines.append("- **%s Slot:** %s" % [str(sk).capitalize(), str(ad_notes[sk])])
		lines.append("")

	lines.append("## Automated Anomaly Diagnostics")
	if _anomalies.is_empty():
		lines.append("- None detected so far.")
	else:
		for a in _anomalies:
			lines.append("- `[%s]` **%s** — %s" % [_fmt_time(float(a["t"])), str(a["code"]), str(a["message"])])
	lines.append("")

	lines.append("## Timeline Snapshots (15s)")
	lines.append("| Time | P Age | P V/M (Idle) | P Siege | P Tech (Mil) | P F/W/S/G | P Build | E Age | E V/M (Idle) | E Siege | E Tech (Mil) | E F/W/S/G | E Build |")
	lines.append("|---|---:|---|---:|---:|---|---|---:|---|---:|---:|---|---|")
	for s in _snapshots:
		var p: Dictionary = s["p"]
		var e: Dictionary = s["e"]
		lines.append("| %s | %d | %d/%d (%d) | %d | %d (%d) | %d/%d/%d/%d | %s%s | %d | %d/%d (%d) | %d | %d (%d) | %d/%d/%d/%d | %s%s |" % [
			_fmt_time(float(s["t"])),
			int(p["age"]), int(p["vils"]), int(p["mil"]), int(p["idle_mil"]), int(p["siege"]), int(p["techs"]), int(p["mil_techs"]),
			int(p["food"]), int(p["wood"]), int(p["stone"]), int(p["gold"]),
			str(p["build"]) if not str(p["build"]).is_empty() else "-", "↑" if bool(p["age_up"]) else "",
			int(e["age"]), int(e["vils"]), int(e["mil"]), int(e["idle_mil"]), int(e["siege"]), int(e["techs"]), int(e["mil_techs"]),
			int(e["food"]), int(e["wood"]), int(e["stone"]), int(e["gold"]),
			str(e["build"]) if not str(e["build"]).is_empty() else "-", "↑" if bool(e["age_up"]) else "",
		])
	lines.append("")

	lines.append("## Chronological Key Events")
	for ev in _events:
		var k := str(ev["event"])
		if k in ["match_start", "age_up", "tech_researched", "building_completed", "building_destroyed", "tactical_pivot", "wave_launched", "anomaly"]:
			var tm := "SYS" if int(ev["team"]) == 0 else ("PLAYER" if int(ev["team"]) == TeamColors.PLAYER else "ENEMY")
			lines.append("- `[%s]` **%s** `%s`: `%s`" % [_fmt_time(float(ev["t"])), tm, k, JSON.stringify(ev["data"])])

	var f := FileAccess.open(summary_path, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(lines) + "\n")
		f.close()
	return ProjectSettings.globalize_path(summary_path)
