extends Node
class_name ResourceManager

signal resources_changed
signal age_changed(age: int)

const MAX_AGE := 5  # Discovery, Colonial, Fortress, Industrial, Imperial
const MAX_RESOURCE := 99999  # 5-digit cap for Food, Wood, Stone, Gold, Jade
const MAX_POP := 640  # 2 Town Centers (10+10) + 50 Houses (10+2)

var food: int = 300
var wood: int = 350
var stone: int = 200
var gold: int = 100
var jade: int = 50
var pop_used: int = 0
var pop_cap: int = 15
var current_age: int = 1


func get_amount(res_type: String) -> int:
	match res_type:
		"food": return food
		"wood": return wood
		"stone": return stone
		"gold": return gold
		"jade": return jade
	return 0


## Everything gathered or collected since the game began, per resource (objectives read it;
## spending does not reduce it).
var gathered_total: Dictionary = {}


func add_resource(res_type: String, amount: int) -> void:
	if amount > 0:
		gathered_total[res_type] = int(gathered_total.get(res_type, 0)) + amount
	match res_type:
		"food": food = clampi(food + amount, 0, MAX_RESOURCE)
		"wood": wood = clampi(wood + amount, 0, MAX_RESOURCE)
		"stone": stone = clampi(stone + amount, 0, MAX_RESOURCE)
		"gold": gold = clampi(gold + amount, 0, MAX_RESOURCE)
		"jade": jade = clampi(jade + amount, 0, MAX_RESOURCE)
	resources_changed.emit()


func can_afford(cost: Dictionary) -> bool:
	for k in cost.keys():
		if get_amount(str(k)) < int(cost[k]):
			return false
	return true


func spend(cost: Dictionary) -> bool:
	if not can_afford(cost):
		return false
	for k in cost.keys():
		add_resource(str(k), -int(cost[k]))
	return true


func set_age(age: int) -> void:
	var a := clampi(age, 1, mini(MAX_AGE, GameData.build_age_cap()))
	if a == current_age:
		return
	current_age = a
	age_changed.emit(current_age)


func has_pop_space(count: int = 1) -> bool:
	return pop_used + count <= pop_cap


func set_population(used: int, cap: int) -> void:
	pop_used = clampi(used, 0, MAX_POP)
	pop_cap = clampi(cap, 0, MAX_POP)
	resources_changed.emit()


func add_pop_cap(delta: int) -> void:
	pop_cap = clampi(pop_cap + delta, 0, MAX_POP)
	resources_changed.emit()


# ---------------------------------------------------------------- techs ----

var researched: Dictionary = {}  # tech id -> true


func refund(cost: Dictionary) -> void:
	for k in cost.keys():
		add_resource(str(k), int(cost[k]))


func mark_researched(tech_id: String) -> void:
	researched[tech_id] = true
	resources_changed.emit()


## Every effect of every finished research item (data/research.json "effects").
func research_effects() -> Array:
	var out: Array = []
	for t in researched.keys():
		out.append_array(GameData.tech(str(t)).get("effects", []))
	return out


## Gather-rate multiplier for a resource (gather_rate effects; "all" counts for every resource).
func gather_mult(res_type: String) -> float:
	var m := 1.0
	for e in research_effects():
		if e.get("type") == "gather_rate" and str(e.get("resource", "")) in [res_type, "all"]:
			m *= float(e.get("mult", 1.0))
	return m


## unit_stat effects for a troop class: {stat: [add, mult]}.
func stat_mods(cls: String) -> Dictionary:
	var out := {}
	for e in research_effects():
		if e.get("type") == "unit_stat" and str(e.get("class", "")) == cls:
			var st := str(e.get("stat", ""))
			var m: Array = out.get(st, [0.0, 1.0])
			out[st] = [float(m[0]) + float(e.get("add", 0.0)), float(m[1]) * float(e.get("mult", 1.0))]
	return out


## unit_bonus effects: extra damage multiplier for `cls` against `vs`.
func bonus_mult(cls: String, vs: String) -> float:
	var m := 1.0
	for e in research_effects():
		if e.get("type") == "unit_bonus" and str(e.get("class", "")) == cls and str(e.get("vs", "")) == vs:
			m *= float(e.get("mult", 1.0))
	return m


## build_speed effects for a builder class (villagers).
func build_mult(cls: String) -> float:
	var m := 1.0
	for e in research_effects():
		if e.get("type") == "build_speed" and str(e.get("class", "")) == cls:
			m *= float(e.get("mult", 1.0))
	return m


## building_hp effects: max-HP multiplier for a building id ("all" counts for every building).
func building_hp_mult(building_id: String) -> float:
	var m := 1.0
	for e in research_effects():
		if e.get("type") == "building_hp" and str(e.get("building", "")) in [building_id, "all"]:
			m *= float(e.get("mult", 1.0))
	return m


## training_speed effects: speed multiplier for units trained at this building.
func training_mult(building_id: String) -> float:
	var m := 1.0
	for e in research_effects():
		if e.get("type") == "training_speed" and (e.get("buildings", []) as Array).has(building_id):
			m *= float(e.get("mult", 1.0))
	return m


## Flat bonus summed over effects of `type` with this "stat" (tower range, heal radius...).
func effect_add(type: String, stat: String) -> float:
	var n := 0.0
	for e in research_effects():
		if e.get("type") == type and str(e.get("stat", "")) == stat:
			n += float(e.get("add", 0.0))
	return n


## Multiplier over effects of `type` with this "stat" (market spread, heal rate...).
func effect_mult(type: String, stat: String) -> float:
	var m := 1.0
	for e in research_effects():
		if e.get("type") == type and str(e.get("stat", "")) == stat:
			m *= float(e.get("mult", 1.0))
	return m


## pop_cap effects: extra population room each finished building of this id gives.
func pop_add(building_id: String) -> int:
	var n := 0
	for e in research_effects():
		if e.get("type") == "pop_cap" and str(e.get("building", "")) == building_id:
			n += int(e.get("add", 0))
	return n


## Population room a finished building gives: its pop_bonus plus researched pop_cap.
func pop_of(b: BuildingData) -> int:
	return b.pop_bonus + pop_add(b.id)
