extends Control
class_name HUDTechTree
## The Imperial Tech Tree, drawn from data/research.json in the same AoE layout as
## docs/research_tree.svg: Age bands (I at the top), one orange building tile per branch at
## the top, green icon tiles for each research item, linked to its building or prerequisite.
## Read-only for now: a tile's state (researched, available, locked) comes from the game;
## research is still queued from the building panels until the game reads research.json.
## Hover a tile for its details.

const DATA_PATH := "res://data/research.json"
const BUILDINGS_PATH := "res://data/buildings.json"
const ROW_ORDER := ["TC", "HS", "MI", "LC", "MC", "BA", "SB"]
const AGE_NAMES := ["Discovery", "Colonial", "Fortress", "Industrial", "Imperial"]
const ROMAN := ["I", "II", "III", "IV", "V"]
## Compact tiles: all five Ages of one category fit a 1080p panel without scrolling.
const TILE_W := 92.0
const TILE_H := 106.0
const GAP := 10.0
const PAD := 10.0
const LEFT := 120.0
const TOP := 14.0
const BUILD_H := 54.0
const BAND_H := TILE_H + 12.0
const TARGET_LABEL := {"villager": "Villagers", "infantry": "Infantry", "cavalry": "Cavalry", "ranged": "Ranged", "FM": "Farm"}
const COL_BG_A := Color(0.114, 0.098, 0.078)
const COL_BG_B := Color(0.133, 0.114, 0.086)
const COL_GOLD := Color(0.79, 0.63, 0.29)
const COL_GOLD_BRIGHT := Color(0.90, 0.76, 0.40)
const COL_TEXT := Color(0.94, 0.91, 0.84)
const COL_MUTED := Color(0.61, 0.57, 0.50)
const COL_BUILDING := Color(0.70, 0.33, 0.12)
const COL_RESEARCH := Color(0.25, 0.49, 0.23)
const COL_AVAILABLE := Color(0.56, 0.82, 0.54)
const COL_TILE := Color(0.17, 0.15, 0.10)
const COL_LOCKED := Color(0.42, 0.40, 0.36)
const COL_DONE_BG := Color(0.27, 0.21, 0.09)

var game: RTSGame
var items: Array = []
var by_id: Dictionary = {}
var building_names: Dictionary = {}
var shown: Array = []          # building ids of the current category
var _visible_items: Array = []
var _rect: Dictionary = {}     # research id / "building:X" -> Rect2
var _band_y: Dictionary = {}   # age -> y
var _width := 0.0
var _height := 0.0
var _hover := ""
var _tex_cache: Dictionary = {}


func setup(g: RTSGame) -> void:
	game = g
	var f := FileAccess.open(DATA_PATH, FileAccess.READ)
	var data: Dictionary = JSON.parse_string(f.get_as_text()) if f != null else {}
	items = data.get("research", [])
	for it in items:
		by_id[str(it["id"])] = it
	var bf := FileAccess.open(BUILDINGS_PATH, FileAccess.READ)
	var bdata: Dictionary = JSON.parse_string(bf.get_as_text()) if bf != null else {}
	for bid in bdata.get("buildings", {}):
		building_names[bid] = str(bdata["buildings"][bid].get("name", bid))
	shown = ROW_ORDER.duplicate()
	_layout()


## Show only these buildings' research (a category tab).
func set_buildings(ids: Array) -> void:
	shown = ids.duplicate()
	_layout()
	queue_redraw()


## Uses the same progression shown in docs/research_tree.svg.
func _layout() -> void:
	_rect.clear()
	_visible_items = items.filter(func(it: Dictionary) -> bool: return shown.has(str(it["building"])))
	var rows: Array = []
	for b in ROW_ORDER:
		if shown.has(b):
			rows.append(b)
	var x := LEFT
	for b in rows:
		var counts := {}
		for it in _visible_items:
			if str(it["building"]) == b:
				var a := int(it["age"])
				counts[a] = int(counts.get(a, 0)) + 1
		var n := 1
		for a in counts:
			n = maxi(n, int(counts[a]))
		var w := PAD * 2 + n * TILE_W + (n - 1) * GAP
		_rect["building:" + b] = Rect2(x + w * 0.5 - TILE_W * 0.5, TOP, TILE_W, BUILD_H - 20)
		var slot := {}
		for it in _visible_items:
			if str(it["building"]) != b:
				continue
			var age := int(it["age"])
			var k := int(slot.get(age, 0))
			slot[age] = k + 1
			var ty: float = _band_top(age) + 6.0
			_rect[str(it["id"])] = Rect2(x + PAD + k * (TILE_W + GAP), ty, TILE_W, TILE_H - 4)
		x += w + 18.0
	_width = maxf(x + 20.0, 900.0)
	_height = _band_top(5) + BAND_H + 10.0
	custom_minimum_size = Vector2(_width, _height)


func _band_top(age: int) -> float:
	return TOP + BUILD_H + 26.0 + float(age - 1) * BAND_H


func _has_building(bid: String) -> bool:
	for b in game.get_buildings_for(game.local_team_id()):
		if b.data.id == bid:
			return true
	return false


## Highest level reached by a finished building of this kind (0 if none).
func _building_level(bid: String) -> int:
	var lv := 0
	for b in game.get_buildings_for(game.local_team_id()):
		if b.data.id == bid and not b.constructing:
			lv = maxi(lv, b.level)
	return lv


## "researched", "available" (requirements met) or "locked".
func _state(it: Dictionary) -> String:
	var id := str(it["id"])
	var rm := game.local_resource_manager()
	if rm == null:
		return "locked"
	if rm.researched.has(id):
		return "researched"
	var req: Dictionary = it.get("requires", {})
	for bid in req.get("levels", {}):
		if _building_level(str(bid)) < int(req["levels"][bid]):
			return "locked"
	for r in req.get("research", []):
		if not rm.researched.has(str(r)):
			return "locked"
	if rm.current_age < int(it["age"]):
		return "locked"
	return "available"


func _draw() -> void:
	if _visible_items.is_empty():
		return
	var font := ThemeDB.fallback_font
	for age in range(1, 6):
		var y: float = _band_top(age)
		var fill := COL_BG_A if age % 2 == 1 else COL_BG_B
		draw_rect(Rect2(8, y - 10, _width - 16, BAND_H - 8), fill)
		var cx := LEFT / 2.0 - 10.0
		draw_circle(Vector2(cx, y + TILE_H / 2.0 - 12), 20, Color(0.11, 0.10, 0.08))
		draw_arc(Vector2(cx, y + TILE_H / 2.0 - 12), 20, 0, TAU, 40, COL_GOLD, 2.0)
		draw_string(font, Vector2(cx - 20, y + TILE_H / 2.0 - 6), ROMAN[age - 1], HORIZONTAL_ALIGNMENT_CENTER, 40, 17, COL_GOLD)
		draw_string(font, Vector2(cx - 58, y + TILE_H / 2.0 + 22), AGE_NAMES[age - 1].to_upper(), HORIZONTAL_ALIGNMENT_CENTER, 116, 10, COL_MUTED)
	# Prerequisite lines, under the tiles.
	for it in _visible_items:
		var dst: Rect2 = _rect.get(str(it["id"]), Rect2())
		var srcs: Array = []
		for r in it.get("requires", {}).get("research", []):
			srcs.append(str(r))
		if srcs.is_empty():
			srcs.append("building:" + str(it["building"]))
		for s in srcs:
			var src: Rect2 = _rect.get(s, Rect2())
			if src.size == Vector2.ZERO:
				continue
			var x1 := src.position.x + src.size.x * 0.5
			var y1 := src.end.y
			var x2 := dst.position.x + dst.size.x * 0.5
			var y2 := dst.position.y - 1.0
			var mid := (y1 + 12.0) if s.begins_with("building:") else (y1 + y2) * 0.5
			draw_polyline(PackedVector2Array([Vector2(x1, y1), Vector2(x1, mid), Vector2(x2, mid), Vector2(x2, y2)]), COL_GOLD, 2.0)
	# Building tiles.
	for b in _building_ids():
		var r: Rect2 = _rect["building:" + b]
		var built := _has_building(b)
		var a := 1.0 if built else 0.35
		draw_rect(r, Color(COL_BUILDING, a))
		draw_rect(r, Color(0.94, 0.63, 0.38, a), false, 2.0)
		_draw_wrapped(font, r.position + Vector2(0, r.size.y * 0.5 - 4), r.size.x, _building_label(b), 12, Color(COL_TEXT, a), 2)
	# Research tiles.
	for it in _visible_items:
		var id := str(it["id"])
		var r: Rect2 = _rect[id]
		var st := _state(it)
		var done := st == "researched"
		var alpha := 1.0 if st != "locked" else 0.5
		# Finished research: gold-lit tile, thick gold frame, check badge and a RESEARCHED banner.
		draw_rect(r, Color(COL_DONE_BG, alpha) if done else Color(COL_TILE, alpha))
		if done:
			draw_rect(r.grow(3), Color(COL_GOLD_BRIGHT, 0.25), false, 2.0)
		var edge := COL_GOLD_BRIGHT if done else (COL_AVAILABLE if st == "available" else COL_LOCKED)
		draw_rect(r, Color(edge, alpha), false, 3.0 if done else 1.5)
		var plate := Rect2(r.position + Vector2((TILE_W - 58) * 0.5, 4), Vector2(58, 58))
		draw_rect(plate, Color(COL_RESEARCH, alpha))
		var tex := _icon(str(it.get("icon", "")))
		if tex != null:
			draw_texture_rect(tex, plate.grow(-2), false, Color(1, 1, 1, alpha))
		_draw_wrapped(font, r.position + Vector2(0, 62), r.size.x, str(it["name"]), 10, Color(COL_TEXT, alpha), 2)
		if done:
			var banner := Rect2(r.position.x, r.end.y - 16, r.size.x, 16)
			draw_rect(banner, COL_GOLD_BRIGHT)
			draw_string(font, banner.position + Vector2(0, 11.5), "RESEARCHED", HORIZONTAL_ALIGNMENT_CENTER, banner.size.x, 9, COL_DONE_BG)
			_draw_check_badge(r.position + Vector2(r.size.x - 6, 6))
		else:
			var tgt := _target_label(str(it.get("affects", "")))
			draw_string(font, r.position + Vector2(0, r.size.y - 2), tgt.to_upper(), HORIZONTAL_ALIGNMENT_CENTER, r.size.x, 8, Color(COL_GOLD, alpha))


## Gold disc with a dark check mark, drawn as vectors so it never depends on a font glyph.
func _draw_check_badge(c: Vector2) -> void:
	draw_circle(c, 9.0, COL_DONE_BG)
	draw_circle(c, 7.5, COL_GOLD_BRIGHT)
	draw_polyline(PackedVector2Array([c + Vector2(-4, 0), c + Vector2(-1, 3.5), c + Vector2(4.5, -3.5)]), COL_DONE_BG, 2.2)


func _building_ids() -> Array:
	var out: Array = []
	for b in shown:
		if _rect.has("building:" + str(b)):
			out.append(str(b))
	return out


func _building_label(bid: String) -> String:
	return str(building_names.get(bid, bid))


func _target_label(t: String) -> String:
	if TARGET_LABEL.has(t):
		return str(TARGET_LABEL[t])
	return str(building_names.get(t, t))


func _icon(path: String) -> Texture2D:
	if path == "":
		return null
	if not _tex_cache.has(path):
		_tex_cache[path] = load("res://" + path) as Texture2D
	return _tex_cache[path]


## Word-wrapped centred text inside a tile, at most `max_lines` lines.
func _draw_wrapped(font: Font, at: Vector2, width: float, text: String, size: int, col: Color, max_lines: int) -> void:
	var lines: Array = []
	var line := ""
	for word in text.split(" "):
		var trial := word if line == "" else line + " " + word
		if font.get_string_size(trial, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= width - 8.0:
			line = trial
		else:
			if line != "":
				lines.append(line)
			line = word
	if line != "":
		lines.append(line)
	for i in range(mini(lines.size(), max_lines)):
		draw_string(font, at + Vector2(0, 11.5 * (i + 1)), str(lines[i]), HORIZONTAL_ALIGNMENT_CENTER, width, size, col)


func _get_tooltip(at_position: Vector2) -> String:
	for it in _visible_items:
		if _rect[str(it["id"])].has_point(at_position):
			return _tooltip(it)
	for b in _building_ids():
		if (_rect["building:" + b] as Rect2).has_point(at_position):
			return "%s\nBuilding: %s" % [_building_label(b), "built" if _has_building(b) else "not built"]
	return ""


func _tooltip(it: Dictionary) -> String:
	var lines: Array = []
	lines.append(str(it["name"]))
	var cost: Array = []
	for r in ["food", "wood", "stone", "gold"]:
		if it.get("cost", {}).has(r):
			cost.append("%s %d" % [r.capitalize(), int(it["cost"][r])])
	lines.append("Age %s  ·  %ds  ·  %s" % [ROMAN[int(it["age"]) - 1], int(it["time"]), "  ".join(cost)])
	lines.append("Researched at: %s" % _building_label(str(it["building"])))
	lines.append("Affects: %s" % _target_label(str(it.get("affects", ""))))
	for e in it.get("effects", []):
		lines.append(GameData.effect_text(e))
	var req: Array = []
	for b in it.get("requires", {}).get("levels", {}):
		req.append("%s Lv %d" % [_building_label(str(b)), int(it["requires"]["levels"][b])])
	for r in it.get("requires", {}).get("research", []):
		req.append(str(by_id.get(str(r), {}).get("name", r)))
	lines.append("Requires: %s" % (", ".join(req) if not req.is_empty() else "none"))
	var st := _state(it)
	lines.append({"researched": "Researched", "available": "Available", "locked": "Locked"}[st])
	if it.has("note"):
		lines.append("Note: %s" % str(it["note"]))
	return "\n".join(lines)
