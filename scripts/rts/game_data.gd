extends RefCounted
class_name GameData
## Loads data/buildings.json and data/units.json: the single source of truth for building
## costs, build times, HP, provides and commands, and for trainable units.

const BUILDINGS_PATH := "res://data/buildings.json"
const UNITS_PATH := "res://data/units.json"

static var _buildings: Dictionary = {}
static var _units: Dictionary = {}


static func _load(path: String) -> Dictionary:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		push_error("GameData: cannot open %s" % path)
		return {}
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


static func buildings_file() -> Dictionary:
	if _buildings.is_empty():
		_buildings = _load(BUILDINGS_PATH)
	return _buildings


static func building(id: String) -> Dictionary:
	return buildings_file().get("buildings", {}).get(id, {})


static func building_order() -> Array:
	return buildings_file().get("order", [])


## Max number of this building per team (0 = unlimited). Reads optional JSON "limit";
## Defense buildings default to unlimited; otherwise TC=2, HS=50, others=10.
static func building_limit(id: String) -> int:
	var b := building(id)
	if b.has("limit"):
		return int(b["limit"])
	if str(b.get("category", "")) == "Defense":
		return 0
	return 2 if id == "TC" else (50 if id == "HS" else 10)


## Minimum centre-to-centre tile spacing between same-team buildings of this kind (0 = none).
static func building_min_spacing(id: String) -> float:
	return float(building(id).get("min_spacing", 0))


static var _research: Dictionary = {}


## A research item from data/research.json (name, building, age, cost, time, requires, effects,
## icon); "effect" mirrors "desc" for the HUD. {} if unknown.
static func tech(id: String) -> Dictionary:
	if _research.is_empty():
		var f := FileAccess.open("res://data/research.json", FileAccess.READ)
		var d: Variant = JSON.parse_string(f.get_as_text()) if f != null else null
		if d is Dictionary:
			for it in d.get("research", []):
				var t: Dictionary = it
				t["effect"] = str(t.get("desc", ""))
				_research[str(t.get("id", ""))] = t
	return _research.get(id, {})


## One research effect (data/research.json "effects") as a short player-facing line.
static func effect_text(e: Dictionary) -> String:
	var pct := int(round((float(e.get("mult", 1.0)) - 1.0) * 100.0))
	match str(e.get("type", "")):
		"gather_rate":
			var what := "all resources" if e["resource"] == "all" else str(e["resource"]).capitalize()
			return "%s gather +%d%%" % [what, pct]
		"carry":
			return "carry +%d" % int(e["add"])
		"unit_stat":
			var cls := str(e["class"]).capitalize()
			var stat: String = {"hp": "HP", "attack": "attack", "melee_armor": "melee armour", "pierce_armor": "pierce armour",
				"move_speed": "move speed", "attack_speed": "attack speed", "sight": "sight", "range": "range"}.get(str(e["stat"]), str(e["stat"]))
			if e.has("add"):
				return "%s %s %s" % [cls, stat, _signed(float(e["add"]))]
			return "%s %s +%d%%" % [cls, stat, pct]
		"unit_bonus":
			return "%s +%d%% vs %s" % [str(e["class"]).capitalize(), pct, str(e["vs"]).capitalize()]
		"building_hp":
			return "%s HP +%d%%" % ["All buildings" if e["building"] == "all" else str(building(str(e["building"])).get("name", e["building"])), pct]
		"training_speed":
			return "training speed +%d%%" % pct
		"build_speed":
			return "build speed +%d%%" % pct
		"pop_cap":
			return "population +%d" % int(e["add"])
		"tower":
			var tstat: String = {"attack": "Tower attack", "range": "Tower range", "min_range": "Tower blind spot"}.get(str(e["stat"]), "Tower")
			return "%s %s%s" % [tstat, _signed(float(e["add"])), "" if str(e["stat"]) == "attack" else " m"]
		"market":
			var mstat := "Market fee" if str(e["stat"]) == "spread" else "Market price swing"
			return "%s %+d%%" % [mstat, pct]
		"jade_income":
			return "%s Jade per minute (with a Market)" % _signed(float(e["add"]))
		"heal":
			if str(e["stat"]) == "radius":
				return "Healing radius %s m" % _signed(float(e["add"]))
			return "Healing rate +%d%%" % pct
	return str(e.get("type", ""))


## "+1", "+0.5", "-2.5": a signed number without trailing zeros.
static func _signed(x: float) -> String:
	var s := str(snappedf(x, 0.01))
	if s.ends_with(".0"):
		s = s.substr(0, s.length() - 2)
	return ("+" + s) if x >= 0.0 else s


## A research item's own vector art (data/research.json "icon"); null if it has none.
static func research_icon(id: String) -> Texture2D:
	var path := str(tech(id).get("icon", ""))
	return load("res://" + path) as Texture2D if path != "" else null


static func command_info(cmd: String) -> String:
	return str(buildings_file().get("command_info", {}).get(cmd, ""))


static func units() -> Dictionary:
	if _units.is_empty():
		var all := _load(UNITS_PATH)
		for k in all.keys():
			if not str(k).begins_with("_"):
				_units[k] = all[k]
	return _units


## A unit's data with its look for the player's settlement: a look may carry
## "settlements": {<settlement>: {...}} whose keys replace the shared ones ("tiers" as a whole),
## and the unit may carry "settlement_stats" (see below),
## as seahill make_troop_tier.py --culture reads it. Cached per settlement.
static var _unit_cache: Dictionary = {}

static func unit(kind: String, settlement: String = "") -> Dictionary:
	var eff := settlement if not settlement.is_empty() else RTSGame.player_settlement
	var key := "%s/%s" % [eff, kind]
	if _unit_cache.has(key):
		return _unit_cache[key]
	var u: Dictionary = units().get(kind, {})
	var look: Dictionary = u.get("look", {})
	var over: Dictionary = look.get("settlements", {}).get(eff, {})
	if not over.is_empty():
		u = u.duplicate()
		look = look.duplicate()
		for k in over:
			look[k] = over[k]
		u["look"] = look
	# "settlement_stats": {<settlement>: {speed, hp, combat...}}: a settlement's own numbers
	# (the Steppe horse archer is faster and frailer); top-level keys replace the shared ones.
	var stats: Dictionary = u.get("settlement_stats", {}).get(eff, {})
	if not stats.is_empty():
		u = u.duplicate()
		for k in stats:
			u[k] = stats[k]
	_unit_cache[key] = u
	return u


## Units a building can train, from its "train:<unit>" commands.
static func trainables(building_id: String) -> Array:
	var out: Array = []
	for c in building(building_id).get("commands", []):
		if str(c).begins_with("train:"):
			out.append(str(c).substr(6))
	return out


## JSON numbers arrive as floats; costs are whole resource amounts.
static func int_cost(cost: Dictionary) -> Dictionary:
	var out := {}
	for k in cost.keys():
		out[k] = int(cost[k])
	return out


# ---------------------------------------------------------------- levels ----

## The browser build ships all 5 Ages (shared GLB textures keep index.pck well under itch.io's 200 MB limit).
const WEB_AGE_CAP := 5


## Highest Age (= building level = troop tier) this build has models for.
static func build_age_cap() -> int:
	return WEB_AGE_CAP if OS.has_feature("web") else 5


## Age-goal objectives supported by this build.
static func reachable_objectives(objectives: Array) -> Array:
	return objectives.filter(func(o: Variant) -> bool:
		return not (o is Dictionary and str(o.get("type", "")) == "age" and int(o.get("goal", 0)) > build_age_cap()))


static func levels() -> Dictionary:
	return buildings_file().get("levels", {})


## The first level of an Age (levels per Age from data/buildings.json "levels.per_age").
static func first_level(age: int) -> int:
	return clampi((maxi(age, 1) - 1) * int(levels().get("per_age", 1)) + 1, 1, max_level())


static func max_level() -> int:
	return int(levels().get("max", 10))


static func age_of_level(level: int) -> int:
	return int(ceil(float(level) / float(levels().get("per_age", 2))))


## Cost to upgrade building `id` to `to_level` (see "levels" in data/buildings.json).
static func upgrade_cost(id: String, to_level: int) -> Dictionary:
	var lv := levels()
	var base := int_cost(building(id).get("cost", {}))
	var mult := 1.0 + float(lv.get("cost_growth", 0.35)) * float(to_level - 1)
	var out := {}
	var total := 0
	for k in base.keys():
		out[k] = int(round(base[k] * mult))
		total += int(out[k])
	var age := age_of_level(to_level)
	var mats: Dictionary = lv.get("age_materials", {})
	for a in mats.keys():
		if age >= int(a):
			for res in mats[a].keys():
				out[res] = int(out.get(res, 0)) + int(round(total * float(mats[a][res])))
	var jade_from := int(lv.get("jade_from_level", 7))
	if to_level >= jade_from:
		out["jade"] = int(lv.get("jade_per_level", 45)) * (to_level - jade_from + 1)
	return out


static func upgrade_time(id: String, to_level: int) -> float:
	return float(building(id).get("build_time", 15)) * (1.0 + float(levels().get("time_growth", 0.35)) * float(to_level - 1))


static func max_hp(id: String, level: int) -> int:
	return int(round(float(building(id).get("hp", 1000)) * (1.0 + float(levels().get("hp_growth", 0.25)) * float(level - 1))))


## Model for the building's Age: models[age - 1], or the last one for single-model buildings.
static func model_path(id: String, level: int, settlement: String = "") -> String:
	var models: Array = building(id).get("models", [])
	if models.is_empty():
		return ""
	var i := clampi(age_of_level(mini(level, build_age_cap())) - 1, 0, models.size() - 1)
	return building_file(str(models[i]), settlement)


## A building GLB for a settlement (defaulting to lobby pick, RTSGame.player_settlement):
## buildings/<settlement>/<file>. No fallback to another settlement's model: a missing file
## is an error, so a gap in a settlement's set shows up at once.
static func building_file(file: String, settlement: String = "") -> String:
	var eff := settlement if not settlement.is_empty() else RTSGame.player_settlement
	var own := "res://assets/models/buildings/%s/%s" % [eff, file]
	if not ResourceLoader.exists(own):
		push_error("missing building model for the %s settlement: %s" % [eff, own])
	return own
