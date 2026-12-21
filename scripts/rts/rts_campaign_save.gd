extends RefCounted
## Atomic persistent storage for dual-campaign chapter completion and difficulty medals.
## Stores schema_version = 1 at user://campaign_progress.json; refuses to overwrite
## files written by a newer schema_version so build rollbacks do not lose progress.

const SAVE_PATH := "user://campaign_progress.json"
const TMP_PATH := "user://campaign_progress.json.tmp"
const BAK_PATH := "user://campaign_progress.json.bak"
const SCHEMA_VERSION := 1


static func default_data() -> Dictionary:
	return {
		"schema_version": SCHEMA_VERSION,
		"last_played": {
			"campaign_id": "chinese",
			"chapter_id": "cn_ch1",
			"difficulty": "normal",
		},
		"campaigns": {
			"chinese": {"chapters": {}},
			"european": {"chapters": {}},
			"steppe": {"chapters": {}},
		},
	}


static func _merge_defaults(raw: Dictionary) -> Dictionary:
	var out := default_data()
	if raw.has("schema_version"):
		out["schema_version"] = int(raw["schema_version"])
	var lp: Variant = raw.get("last_played", null)
	if lp is Dictionary:
		for k in ["campaign_id", "chapter_id", "difficulty"]:
			if (lp as Dictionary).has(k):
				out["last_played"][k] = str((lp as Dictionary)[k])
	var camps: Variant = raw.get("campaigns", null)
	if camps is Dictionary:
		for cid in (camps as Dictionary).keys():
			var c_obj: Variant = (camps as Dictionary)[cid]
			if not (c_obj is Dictionary):
				continue
			if not out["campaigns"].has(cid):
				out["campaigns"][cid] = {"chapters": {}}
			var chaps: Variant = (c_obj as Dictionary).get("chapters", {})
			if chaps is Dictionary:
				for ch_id in (chaps as Dictionary).keys():
					var ch_raw: Variant = (chaps as Dictionary)[ch_id]
					if ch_raw is Dictionary:
						out["campaigns"][cid]["chapters"][ch_id] = _normalize_chapter(ch_raw as Dictionary)
	return out


static func _normalize_chapter(ch: Dictionary) -> Dictionary:
	var comp := {"easy": false, "normal": false, "hard": false}
	var raw_comp: Variant = ch.get("completed_difficulties", {})
	if raw_comp is Dictionary:
		for d in comp.keys():
			comp[d] = bool((raw_comp as Dictionary).get(d, false))
	var best_t := {}
	var raw_bt: Variant = ch.get("best_time_sec", {})
	if raw_bt is Dictionary:
		for d in (raw_bt as Dictionary).keys():
			best_t[str(d)] = int((raw_bt as Dictionary)[d])
	return {
		"completed_difficulties": comp,
		"best_time_sec": best_t,
	}


static func _disk_schema_version() -> int:
	if not FileAccess.file_exists(SAVE_PATH):
		return 0
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		return 0
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if parsed is Dictionary:
		return int((parsed as Dictionary).get("schema_version", 1))
	return 0


static func load_progress() -> Dictionary:
	if not FileAccess.file_exists(SAVE_PATH):
		return default_data()
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null:
		return default_data()
	var text := f.get_as_text()
	var parsed: Variant = JSON.parse_string(text)
	if not (parsed is Dictionary):
		push_warning("RTSCampaignSave: corrupt progress JSON; backing up to %s" % BAK_PATH)
		var bf := FileAccess.open(BAK_PATH, FileAccess.WRITE)
		if bf != null:
			bf.store_string(text)
			bf.close()
		return default_data()
	return _merge_defaults(parsed as Dictionary)


static func save_progress(data: Dictionary) -> bool:
	if _disk_schema_version() > SCHEMA_VERSION:
		push_warning("RTSCampaignSave: newer schema_version on disk; keeping file read-only")
		return false
	var payload := _merge_defaults(data)
	payload["schema_version"] = SCHEMA_VERSION
	var tf := FileAccess.open(TMP_PATH, FileAccess.WRITE)
	if tf == null:
		push_error("RTSCampaignSave: failed to open temp save %s" % TMP_PATH)
		return false
	tf.store_string(JSON.stringify(payload, "  ") + "\n")
	tf.flush()
	tf.close()
	var abs_tmp := ProjectSettings.globalize_path(TMP_PATH)
	var abs_save := ProjectSettings.globalize_path(SAVE_PATH)
	var err := DirAccess.rename_absolute(abs_tmp, abs_save)
	if err != OK:
		push_error("RTSCampaignSave: rename failed (%s)" % error_string(err))
		return false
	return true


static func set_last_played(campaign_id: String, chapter_id: String, difficulty: String) -> void:
	var data := load_progress()
	data["last_played"] = {
		"campaign_id": campaign_id,
		"chapter_id": chapter_id,
		"difficulty": difficulty,
	}
	save_progress(data)


static func record_victory(campaign_id: String, chapter_id: String, difficulty: String, elapsed_sec: float) -> void:
	var data := load_progress()
	if not data["campaigns"].has(campaign_id):
		data["campaigns"][campaign_id] = {"chapters": {}}
	var chaps: Dictionary = data["campaigns"][campaign_id]["chapters"]
	var ch: Dictionary = _normalize_chapter(chaps.get(chapter_id, {}))
	var diff := difficulty if difficulty in ["easy", "normal", "hard"] else "normal"
	ch["completed_difficulties"][diff] = true
	var secs := maxi(1, roundi(elapsed_sec))
	var bt: Dictionary = ch["best_time_sec"]
	if not bt.has(diff) or secs < int(bt[diff]):
		bt[diff] = secs
	chaps[chapter_id] = ch
	data["last_played"] = {
		"campaign_id": campaign_id,
		"chapter_id": chapter_id,
		"difficulty": diff,
	}
	save_progress(data)


static func completed_difficulties(campaign_id: String, chapter_id: String) -> Dictionary:
	var data := load_progress()
	var chaps: Dictionary = data.get("campaigns", {}).get(campaign_id, {}).get("chapters", {})
	var ch: Dictionary = _normalize_chapter(chaps.get(chapter_id, {}))
	return ch["completed_difficulties"]


static func is_completed(campaign_id: String, chapter_id: String, difficulty: String = "") -> bool:
	var comp := completed_difficulties(campaign_id, chapter_id)
	if not difficulty.is_empty():
		return bool(comp.get(difficulty, false))
	return bool(comp.get("easy", false) or comp.get("normal", false) or comp.get("hard", false))


static func load_catalog() -> Dictionary:
	var f := FileAccess.open("res://data/campaigns.json", FileAccess.READ)
	if f == null:
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return (parsed as Dictionary) if parsed is Dictionary else {}


static func _color_from(arr: Variant, fallback: Color) -> Color:
	if arr is Array and (arr as Array).size() >= 3:
		var a := arr as Array
		return Color(float(a[0]), float(a[1]), float(a[2]))
	return fallback


static func configure_launch(campaign: Dictionary, chapter: Dictionary, diff_id: String, diff_mods: Dictionary) -> void:
	var cid := str(campaign.get("id", "chinese"))
	var ch_id := str(chapter.get("id", ""))
	var player: Dictionary = chapter.get("player", {})
	var enemy: Dictionary = chapter.get("enemy", {})
	var p_settle := str(campaign.get("settlement", "chinese"))
	var e_settle := str(enemy.get("settlement", p_settle))
	var p_sigil := str(campaign.get("default_sigil", "sigil_cn_qin"))
	var e_sigil := str(enemy.get("sigil", "sigil_cn_tiger"))
	var p_col := _color_from(campaign.get("default_color", []), Color(0.14, 0.28, 0.56))
	var e_col := _color_from(enemy.get("color", []), Color(0.72, 0.14, 0.12))
	var mission_copy := chapter.duplicate(true)
	mission_copy["campaign_id"] = cid
	RTSGame.launch_config = {
		"mode": "campaign",
		"campaign_id": cid,
		"chapter_id": ch_id,
		"chapter_number": int(chapter.get("number", 1)),
		"archetype": str(chapter.get("archetype", "")),
		"map_path": str(chapter.get("map_path", RTSGame.MAP_PATH)),
		"player_settlement": p_settle,
		"enemy_settlement": e_settle,
		"player_sigil": p_sigil,
		"enemy_sigil": e_sigil,
		"player_color": p_col,
		"enemy_color": e_col,
		"enemy_ai_mode": str(enemy.get("ai_mode", "human")),
		"enemy_style": str(enemy.get("style", "balanced")),
		"difficulty": diff_id,
		"difficulty_modifiers": diff_mods.duplicate(true),
		"player_start_age": int(player.get("start_age", 1)),
		"player_age_cap": mini(int(player.get("age_cap", 5)), GameData.build_age_cap()),
		"player_start_resources": (player.get("start_resources", {}) as Dictionary).duplicate(true),
		"enemy_start_age": int(enemy.get("start_age", 1)),
		"enemy_age_cap": mini(int(enemy.get("age_cap", 5)), GameData.build_age_cap()),
		"enemy_start_resources": (enemy.get("start_resources", {}) as Dictionary).duplicate(true),
		"enemy_preplaced_buildings": (enemy.get("preplaced_buildings", []) as Array).duplicate(true),
		"enemy_preplaced_units": (enemy.get("preplaced_units", []) as Array).duplicate(true),
		"player_preplaced_units": (player.get("preplaced_units", []) as Array).duplicate(true),
		"jade_setup": (chapter.get("jade_setup", {}) as Dictionary).duplicate(true),
		"objectives": GameData.reachable_objectives((chapter.get("objectives", []) as Array).duplicate(true)),
		"defeat_conditions": (chapter.get("defeat_conditions", []) as Array).duplicate(true),
		"general_name": str(campaign.get("general_name", "")),
		"campaign_title": str(campaign.get("title", "Campaign")),
		"mission_data": mission_copy,
	}
	RTSGame.map_path = str(RTSGame.launch_config["map_path"])
	RTSGame.player_settlement = p_settle
	RTSGame.enemy_settlement = e_settle
	RTSGame.player_sigil = p_sigil
	RTSGame.enemy_sigil = e_sigil
	RTSGame.player_color = p_col
	RTSGame.enemy_color = e_col
	RTSGame.enemy_style_override = str(enemy.get("style", "balanced"))
	RTSGame.enemy_difficulty_override = diff_id
	set_last_played(cid, ch_id, diff_id)
