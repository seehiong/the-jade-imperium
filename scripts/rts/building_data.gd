extends Resource
class_name BuildingData

@export var id: String = ""
@export var display_name: String = ""
@export var category: String = "Economy"
@export var footprint: Vector2i = Vector2i(2, 2)
@export var cost: Dictionary = {}
@export var build_time: float = 15.0
@export var required_age: int = 1
@export var pop_bonus: int = 0
@export var model_path: String = ""
@export var description: String = ""
@export var hp: int = 1000
@export var provides: Array = []
@export var commands: Array = []
## Resources this building accepts from villagers (data/buildings.json "drop_off").
@export var drop_off: Array = []
@export var min_spacing: int = 0
@export var build_limit: int = 0


static func make_def(
	p_id: String,
	p_name: String,
	p_cat: String,
	p_fp: Vector2i,
	p_cost: Dictionary,
	p_time: float,
	p_pop: int,
	p_model: String,
	p_desc: String
) -> BuildingData:
	var d := BuildingData.new()
	d.id = p_id
	d.display_name = p_name
	d.category = p_cat
	d.footprint = p_fp
	d.cost = p_cost
	d.build_time = p_time
	d.pop_bonus = p_pop
	d.model_path = p_model
	d.description = p_desc
	return d


## Phase 1 catalog, read from data/buildings.json (see GameData).
static func get_phase1_catalog(settlement: String = "") -> Array[BuildingData]:
	var out: Array[BuildingData] = []
	for id in GameData.building_order():
		var b := GameData.building(str(id))
		var fp: Array = b.get("footprint", [2, 2])
		var d := make_def(str(id), str(b.get("name", id)), str(b.get("category", "Economy")),
			Vector2i(int(fp[0]), int(fp[1])), GameData.int_cost(b.get("cost", {})), float(b.get("build_time", 15)),
			int(b.get("pop_bonus", 0)), GameData.building_file(str(b.get("models", [""])[0]), settlement), str(b.get("desc", "")))
		d.hp = int(b.get("hp", 1000))
		d.provides = b.get("provides", [])
		d.commands = b.get("commands", [])
		d.drop_off = b.get("drop_off", [])
		d.min_spacing = int(b.get("min_spacing", 0))
		d.build_limit = GameData.building_limit(str(id))
		out.append(d)
	return out
