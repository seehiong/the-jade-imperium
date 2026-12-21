extends RefCounted
## Persistent Cross-Round Adaptive AI Memory & Evolution History (Tier B).
## Stores per-slot `(style, doctrine)` bandit records and evolved bias offsets in
## `res://logs/ai_memory.json` (fallback `user://logs/ai_memory.json`) and logs each
## finished skirmish round to `res://logs/ai_evolution_history.md`.
## Loaded via `preload(...)` with no global `class_name` so uncached editor boots stay clean.

const RES_LOG_DIR := "res://logs"
const USER_LOG_DIR := "user://logs"
const MEMORY_FILE := "ai_memory.json"
const HISTORY_FILE := "ai_evolution_history.md"
const EXPLORE_EPSILON := 0.25

const HISTORY_HEADER := "# AI Cross-Round Evolution History\n\n| Round | Map | Player Strategy | Enemy Strategy | Winner | Duration | Key Adaptation |\n|---:|---|---|---|---|---:|---|\n"


static func pick_writable_dir() -> String:
	for d: String in [RES_LOG_DIR, USER_LOG_DIR]:
		var abs_dir := ProjectSettings.globalize_path(d)
		DirAccess.make_dir_recursive_absolute(abs_dir)
		var probe_path: String = d + "/.mem_write_probe"
		var probe := FileAccess.open(probe_path, FileAccess.WRITE)
		if probe != null:
			probe.close()
			DirAccess.remove_absolute(ProjectSettings.globalize_path(probe_path))
			return d
	return USER_LOG_DIR


static func memory_path() -> String:
	return pick_writable_dir() + "/" + MEMORY_FILE


static func history_path() -> String:
	return pick_writable_dir() + "/" + HISTORY_FILE


## Self-play (AI vs AI) learns in its own slots so tuning runs never change what a
## human player faces.
const SLOT_KEYS := ["player", "enemy", "selfplay_player", "selfplay_enemy"]


static func slot_key_for_team(team: int, selfplay: bool = false) -> String:
	var base := "player" if team == TeamColors.PLAYER else "enemy"
	return ("selfplay_" + base) if selfplay else base


static func _default_offsets() -> Dictionary:
	return {
		"mix_bias": {"infantry": 0.0, "cavalry": 0.0, "ranged": 0.0, "siege": 0.0, "monk": 0.0},
		"gather_bias": {"food": 0.0, "wood": 0.0, "stone": 0.0, "gold": 0.0},
		"home_guard_offset": 0.0,
		"flank_offset": 0.0,
		"attack_min_offset": 0,
		"cooldown_mult": 1.0,
		"age_up_min_army": 5,
		"villager_offset": 0,
	}


static func _default_slot() -> Dictionary:
	return {
		"generation": 0,
		"wins": 0,
		"losses": 0,
		"last_lost_combo": "",
		"combo_stats": {},
		"offsets": _default_offsets(),
		"last_note": "",
	}


static func _default_memory() -> Dictionary:
	return {
		"version": 1,
		"total_rounds": 0,
		"slots": {
			"player": _default_slot(),
			"enemy": _default_slot(),
			"selfplay_player": _default_slot(),
			"selfplay_enemy": _default_slot(),
		},
	}


static func _normalize_memory(raw: Variant) -> Dictionary:
	var out := _default_memory()
	if not (raw is Dictionary):
		return out
	var d := raw as Dictionary
	out["version"] = int(d.get("version", 1))
	out["total_rounds"] = maxi(0, int(d.get("total_rounds", 0)))
	var raw_slots: Variant = d.get("slots", {})
	if raw_slots is Dictionary:
		for sk: String in SLOT_KEYS:
			var s_raw: Variant = (raw_slots as Dictionary).get(sk, null)
			if not (s_raw is Dictionary):
				continue
			var s_def := _default_slot()
			var sd := s_raw as Dictionary
			s_def["generation"] = maxi(0, int(sd.get("generation", 0)))
			s_def["wins"] = maxi(0, int(sd.get("wins", 0)))
			s_def["losses"] = maxi(0, int(sd.get("losses", 0)))
			s_def["last_lost_combo"] = str(sd.get("last_lost_combo", ""))
			s_def["last_note"] = str(sd.get("last_note", ""))
			var cs_raw: Variant = sd.get("combo_stats", {})
			if cs_raw is Dictionary:
				s_def["combo_stats"] = (cs_raw as Dictionary).duplicate(true)
			var off_raw: Variant = sd.get("offsets", {})
			if off_raw is Dictionary:
				var od := off_raw as Dictionary
				var odef: Dictionary = s_def["offsets"]
				for map_k: String in ["mix_bias", "gather_bias"]:
					var sub_raw: Variant = od.get(map_k, {})
					if sub_raw is Dictionary:
						for k in (odef[map_k] as Dictionary).keys():
							odef[map_k][k] = float((sub_raw as Dictionary).get(k, odef[map_k][k]))
				odef["home_guard_offset"] = clampf(float(od.get("home_guard_offset", 0.0)), -0.10, 0.18)
				odef["flank_offset"] = clampf(float(od.get("flank_offset", 0.0)), -0.15, 0.20)
				odef["attack_min_offset"] = clampi(int(od.get("attack_min_offset", 0)), -2, 3)
				odef["cooldown_mult"] = clampf(float(od.get("cooldown_mult", 1.0)), 0.72, 1.35)
				odef["age_up_min_army"] = clampi(int(od.get("age_up_min_army", 5)), 3, 10)
				odef["villager_offset"] = clampi(int(od.get("villager_offset", 0)), -4, 6)
			out["slots"][sk] = s_def
	return out


static func load_memory() -> Dictionary:
	var p := memory_path()
	if not FileAccess.file_exists(p):
		return _default_memory()
	var f := FileAccess.open(p, FileAccess.READ)
	if f == null:
		return _default_memory()
	var txt := f.get_as_text()
	f.close()
	var parsed: Variant = JSON.parse_string(txt)
	return _normalize_memory(parsed)


static func save_memory(mem: Dictionary) -> bool:
	var p := memory_path()
	var f := FileAccess.open(p, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(mem, "\t") + "\n")
	f.close()
	return true


static func reset_memory() -> bool:
	var ok := save_memory(_default_memory())
	var hp := history_path()
	var hf := FileAccess.open(hp, FileAccess.WRITE)
	if hf != null:
		hf.store_string(HISTORY_HEADER)
		hf.close()
	return ok


static func get_slot_summary(sk: String) -> Dictionary:
	var mem := load_memory()
	var slot: Dictionary = mem.get("slots", {}).get(sk, _default_slot())
	return {
		"total_rounds": int(mem.get("total_rounds", 0)),
		"generation": int(slot.get("generation", 0)),
		"wins": int(slot.get("wins", 0)),
		"losses": int(slot.get("losses", 0)),
		"last_note": str(slot.get("last_note", "")),
		"offsets": (slot.get("offsets", _default_offsets()) as Dictionary).duplicate(true),
	}


static func pick_adaptive_plan(sk: String, core_styles: Array, doctrines_cfg: Dictionary, rng: RandomNumberGenerator) -> Dictionary:
	var mem := load_memory()
	var slot: Dictionary = mem.get("slots", {}).get(sk, _default_slot())
	var gen := int(slot.get("generation", 0))
	var combo_stats: Dictionary = slot.get("combo_stats", {})
	var last_lost := str(slot.get("last_lost_combo", ""))

	var candidates: Array[Array] = []
	if doctrines_cfg.is_empty():
		for st in core_styles:
			candidates.append([str(st), "standard"])
	else:
		for did in doctrines_cfg.keys():
			var dd: Variant = doctrines_cfg[did]
			if not (dd is Dictionary):
				continue
			var compat: Array = (dd as Dictionary).get("compatible_styles", [])
			for st in core_styles:
				var s_str := str(st)
				if compat.is_empty() or compat.has(s_str):
					candidates.append([s_str, str(did)])
	if candidates.is_empty():
		candidates.append(["balanced", "standard"])

	var untried: Array[Array] = []
	for pair in candidates:
		var ck := "%s/%s" % [str(pair[0]), str(pair[1])]
		var st_d: Variant = combo_stats.get(ck, null)
		if not (st_d is Dictionary) or (int((st_d as Dictionary).get("wins", 0)) + int((st_d as Dictionary).get("losses", 0))) == 0:
			untried.append(pair)

	var did_explore := (gen == 0) or (rng.randf() < EXPLORE_EPSILON)
	var picked: Array = candidates[0]
	if did_explore:
		if not untried.is_empty():
			picked = untried[rng.randi_range(0, untried.size() - 1)]
		else:
			picked = candidates[rng.randi_range(0, candidates.size() - 1)]
	else:
		var best_score := -INF
		for pair in candidates:
			var ck := "%s/%s" % [str(pair[0]), str(pair[1])]
			var rec: Dictionary = combo_stats.get(ck, {}) if combo_stats.get(ck, {}) is Dictionary else {}
			var w := float(rec.get("wins", 0))
			var l := float(rec.get("losses", 0))
			var score := (w + 1.0) / (w + l + 2.0) + rng.randf_range(-0.04, 0.04)
			if not last_lost.is_empty() and ck == last_lost:
				score -= 0.12
			if score > best_score:
				best_score = score
				picked = pair

	var mutated_offsets: Dictionary = (slot.get("offsets", _default_offsets()) as Dictionary).duplicate(true)
	var mix_b: Dictionary = mutated_offsets.get("mix_bias", {})
	for k in mix_b.keys():
		mix_b[k] = clampf(float(mix_b[k]) + rng.randf_range(-0.03, 0.03), -0.18, 0.18)
	var gath_b: Dictionary = mutated_offsets.get("gather_bias", {})
	for k in gath_b.keys():
		gath_b[k] = clampf(float(gath_b[k]) + rng.randf_range(-0.02, 0.02), -0.10, 0.10)
	mutated_offsets["home_guard_offset"] = clampf(float(mutated_offsets.get("home_guard_offset", 0.0)) + rng.randf_range(-0.03, 0.03), -0.10, 0.18)
	mutated_offsets["flank_offset"] = clampf(float(mutated_offsets.get("flank_offset", 0.0)) + rng.randf_range(-0.04, 0.04), -0.15, 0.20)
	mutated_offsets["cooldown_mult"] = clampf(float(mutated_offsets.get("cooldown_mult", 1.0)) * rng.randf_range(0.92, 1.08), 0.72, 1.35)
	mutated_offsets["age_up_min_army"] = clampi(int(mutated_offsets.get("age_up_min_army", 5)), 3, 10)
	mutated_offsets["villager_offset"] = clampi(int(mutated_offsets.get("villager_offset", 0)), -4, 6)

	return {
		"style_id": str(picked[0]),
		"doctrine_id": str(picked[1]),
		"generation": gen + 1,
		"offsets": mutated_offsets,
		"explored": did_explore,
	}


static func record_match_outcome(report: Dictionary) -> Dictionary:
	var mem := load_memory()
	var round_num := int(mem.get("total_rounds", 0)) + 1
	mem["total_rounds"] = round_num

	var map_name := str(report.get("map", "Unknown"))
	var duration := float(report.get("duration", 0.0))
	var winner := str(report.get("winner", "Unknown"))
	var player_human := bool(report.get("player_human", false))
	var sides: Array = report.get("sides", [])
	var selfplay := not player_human

	var p_desc := "Human" if player_human else "-"
	var e_desc := "-"
	var per_slot_notes: Dictionary = {}
	var all_notes := PackedStringArray()

	for raw_side in sides:
		if not (raw_side is Dictionary):
			continue
		var side := raw_side as Dictionary
		var team := int(side.get("team", TeamColors.ENEMY))
		var sk := slot_key_for_team(team, selfplay)
		var tag := "P" if team == TeamColors.PLAYER else "E"
		var won := bool(side.get("won", false))
		var cur_style := str(side.get("style_id", "balanced"))
		var piv_from := str(side.get("pivoted_from", ""))
		var orig_style := piv_from if not piv_from.is_empty() else cur_style
		var doc_id := str(side.get("doctrine_id", "standard"))
		var doc_lbl := str(side.get("doctrine_label", doc_id.capitalize()))
		var req_style := str(side.get("requested_style", orig_style))
		var combo_key := "%s/%s" % [orig_style, doc_id]

		var desc_str := "%s/%s" % [orig_style, doc_id]
		if req_style in ["adaptive", "random"]:
			desc_str = "%s:%s/%s" % [req_style, orig_style, doc_id]
		if not piv_from.is_empty():
			desc_str += "->%s" % cur_style
		if team == TeamColors.PLAYER:
			p_desc = desc_str
		else:
			e_desc = desc_str

		var slot: Dictionary = mem["slots"].get(sk, _default_slot())
		slot["generation"] = int(slot.get("generation", 0)) + 1
		if won:
			slot["wins"] = int(slot.get("wins", 0)) + 1
			if str(slot.get("last_lost_combo", "")) == combo_key:
				slot["last_lost_combo"] = ""
		else:
			slot["losses"] = int(slot.get("losses", 0)) + 1
			slot["last_lost_combo"] = combo_key

		var cstats: Dictionary = slot.get("combo_stats", {})
		var rec: Dictionary = cstats.get(combo_key, {"wins": 0, "losses": 0, "total_duration": 0.0})
		if won:
			rec["wins"] = int(rec.get("wins", 0)) + 1
		else:
			rec["losses"] = int(rec.get("losses", 0)) + 1
		rec["total_duration"] = snappedf(float(rec.get("total_duration", 0.0)) + duration, 0.1)
		cstats[combo_key] = rec
		slot["combo_stats"] = cstats

		var off: Dictionary = slot.get("offsets", _default_offsets())
		var mix_b: Dictionary = off.get("mix_bias", {})
		var gath_b: Dictionary = off.get("gather_bias", {})
		var notes := PackedStringArray()

		if not won:
			if duration < 1080.0:
				off["home_guard_offset"] = clampf(float(off.get("home_guard_offset", 0.0)) + 0.04, -0.10, 0.18)
				gath_b["stone"] = clampf(float(gath_b.get("stone", 0.0)) + 0.02, -0.10, 0.10)
				off["age_up_min_army"] = clampi(int(off.get("age_up_min_army", 5)) + 1, 3, 10)
				off["villager_offset"] = clampi(int(off.get("villager_offset", 0)) - 1, -4, 6)
				notes.append("Early loss (<18m): +guard/stone, ageGuard=%d" % int(off["age_up_min_army"]))
			elif bool(side.get("greedy_age_up_punished", false)):
				off["age_up_min_army"] = clampi(int(off.get("age_up_min_army", 5)) + 1, 3, 10)
				notes.append("Age-up guard -> %d mil" % int(off["age_up_min_army"]))

			var foe_units: Dictionary = side.get("foe_units_created", {})
			var foe_total := 0
			var dom_class := ""
			var dom_cnt := 0
			for uk: String in ["infantry", "cavalry", "ranged", "siege"]:
				var cnt := int(foe_units.get(uk, 0))
				foe_total += cnt
				if cnt > dom_cnt:
					dom_cnt = cnt
					dom_class = uk
			if foe_total >= 4 and dom_cnt >= 4 and float(dom_cnt) / float(foe_total) >= 0.35:
				var counter_pick := ""
				match dom_class:
					"cavalry":
						mix_b["infantry"] = float(mix_b.get("infantry", 0.0)) + 0.06
						mix_b["cavalry"] = float(mix_b.get("cavalry", 0.0)) - 0.02
						mix_b["ranged"] = float(mix_b.get("ranged", 0.0)) - 0.02
						counter_pick = "infantry"
					"infantry":
						mix_b["ranged"] = float(mix_b.get("ranged", 0.0)) + 0.06
						mix_b["cavalry"] = float(mix_b.get("cavalry", 0.0)) - 0.02
						counter_pick = "ranged"
					"ranged":
						mix_b["cavalry"] = float(mix_b.get("cavalry", 0.0)) + 0.06
						mix_b["infantry"] = float(mix_b.get("infantry", 0.0)) - 0.02
						counter_pick = "cavalry"
					"siege":
						mix_b["cavalry"] = float(mix_b.get("cavalry", 0.0)) + 0.04
						mix_b["siege"] = float(mix_b.get("siege", 0.0)) + 0.03
						counter_pick = "cavalry"
				if not counter_pick.is_empty():
					notes.append("Counter foe %s -> +%s" % [dom_class, counter_pick])

			if float(side.get("observed_fortified", 0.0)) >= 3.0:
				mix_b["siege"] = float(mix_b.get("siege", 0.0)) + 0.05
				notes.append("+siege vs towers/walls")

			if duration >= 1080.0 and int(side.get("peak_vils", 0)) + 4 < int(side.get("foe_peak_vils", 0)):
				off["villager_offset"] = clampi(int(off.get("villager_offset", 0)) + 2, -4, 6)
				gath_b["food"] = clampf(float(gath_b.get("food", 0.0)) + 0.02, -0.10, 0.10)
				notes.append("Out-boomed: +2 vils")

			# Gently zero-center mix_bias and clamp bounds
			var mean_mb := 0.0
			for mk: String in ["infantry", "cavalry", "ranged", "siege", "monk"]:
				mean_mb += float(mix_b.get(mk, 0.0))
			mean_mb *= 0.2
			for mk: String in ["infantry", "cavalry", "ranged", "siege", "monk"]:
				mix_b[mk] = snappedf(clampf(float(mix_b.get(mk, 0.0)) - mean_mb * 0.5, -0.18, 0.18), 0.001)
		else:
			var eff_mix: Dictionary = side.get("eff_mix_delta", {})
			for mk: String in ["infantry", "cavalry", "ranged", "siege", "monk"]:
				if eff_mix.has(mk):
					var blended := lerpf(float(mix_b.get(mk, 0.0)), float(eff_mix.get(mk, 0.0)), 0.25)
					mix_b[mk] = snappedf(clampf(blended, -0.18, 0.18), 0.001)
			off["home_guard_offset"] = snappedf(clampf(lerpf(float(off.get("home_guard_offset", 0.0)), float(side.get("eff_home_guard_offset", 0.0)), 0.25), -0.10, 0.18), 0.001)
			off["flank_offset"] = snappedf(clampf(lerpf(float(off.get("flank_offset", 0.0)), float(side.get("eff_flank_offset", 0.0)), 0.25), -0.15, 0.20), 0.001)
			off["cooldown_mult"] = snappedf(clampf(lerpf(float(off.get("cooldown_mult", 1.0)), float(side.get("eff_cooldown_mult", 1.0)), 0.25), 0.72, 1.35), 0.001)
			if duration < 1500.0:
				off["cooldown_mult"] = snappedf(clampf(float(off["cooldown_mult"]) * 0.96, 0.72, 1.35), 0.001)
			elif duration >= 2400.0:
				mix_b["siege"] = snappedf(clampf(float(mix_b.get("siege", 0.0)) + 0.03, -0.18, 0.18), 0.001)
				off["cooldown_mult"] = snappedf(clampf(float(off["cooldown_mult"]) * 0.95, 0.72, 1.35), 0.001)
			notes.append("Reinforced %s (%s)" % [cur_style, doc_lbl])

		off["mix_bias"] = mix_b
		off["gather_bias"] = gath_b
		slot["offsets"] = off
		var slot_note := "; ".join(notes) if not notes.is_empty() else "Logged outcome"
		slot["last_note"] = slot_note
		mem["slots"][sk] = slot
		per_slot_notes[sk] = slot_note
		all_notes.append("%s: %s" % [tag, slot_note])

	save_memory(mem)
	var combined_note := " | ".join(all_notes) if not all_notes.is_empty() else "Recorded"
	append_evolution_row(round_num, map_name, p_desc, e_desc, winner, duration, combined_note)

	return {
		"round": round_num,
		"winner": winner,
		"notes": per_slot_notes,
		"combined_note": combined_note,
		"memory_path": ProjectSettings.globalize_path(memory_path()),
		"history_path": ProjectSettings.globalize_path(history_path()),
	}


static func append_evolution_row(round_num: int, map_name: String, p_desc: String, e_desc: String, winner: String, duration: float, key_note: String) -> void:
	var hp := history_path()
	var needs_header := true
	if FileAccess.file_exists(hp):
		var rf := FileAccess.open(hp, FileAccess.READ)
		if rf != null:
			needs_header = rf.get_length() == 0
			rf.close()
	var clean_note := key_note.replace("|", "/").replace("\n", " ")
	var clean_map := map_name.replace("|", "/")
	var row := "| %d | %s | `%s` | `%s` | %s | %s | %s |\n" % [
		round_num,
		clean_map,
		p_desc,
		e_desc,
		winner,
		_fmt_duration(duration),
		clean_note,
	]
	if needs_header:
		var wf := FileAccess.open(hp, FileAccess.WRITE)
		if wf != null:
			wf.store_string(HISTORY_HEADER + row)
			wf.close()
	else:
		var af := FileAccess.open(hp, FileAccess.READ_WRITE)
		if af != null:
			af.seek_end()
			af.store_string(row)
			af.close()


static func _fmt_duration(seconds: float) -> String:
	var s := maxi(0, int(seconds))
	if s >= 3600:
		return "%dh %02dm %02ds" % [s / 3600, (s % 3600) / 60, s % 60]
	return "%02d:%02d" % [s / 60, s % 60]
