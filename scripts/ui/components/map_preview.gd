extends PanelContainer
class_name MapPreview
## Overview of a .rtsmap for the map pickers (Skirmish list, LAN / online lobby): the lie of the
## land only (terrain shaded by height: forests, water, ridges, passes), plus a caption with size,
## starting Age and resource totals. Deposits and start positions are left out on purpose: the
## fog of war keeps them to be scouted, as AoE's map previews do. Textures are cached per map.

const PX := 4  # texture pixels per tile

static var _cache: Dictionary = {}  # path -> {"tex": ImageTexture, "info": String}

var _title: Label
var _tex: TextureRect
var _info: Label
var _path := ""


func _init() -> void:
	add_theme_stylebox_override("panel", HUDStyle.panel(Color(0.08, 0.065, 0.05, 0.92), Color(0.78, 0.62, 0.32), 2, 6, Vector4(20, 16, 20, 16)))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	add_child(v)
	_title = HUDStyle.label("", 22, Color(0.98, 0.86, 0.55), true)
	v.add_child(_title)
	_tex = TextureRect.new()
	_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_tex.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_tex.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tex.custom_minimum_size = Vector2(0, 260)
	v.add_child(_tex)
	_info = HUDStyle.label("", 14, Color(0.86, 0.80, 0.66))
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	v.add_child(_info)


func show_map(path: String, display_name: String = "", extra: String = "") -> void:
	visible = true
	if path == _path and extra.is_empty():
		return
	_path = path
	var e := entry(path)
	_title.text = display_name if not display_name.is_empty() else str(e["name"])
	_tex.texture = e["tex"]
	_info.text = str(e["info"]) + ("\n" + extra if not extra.is_empty() else "")


static func entry(path: String) -> Dictionary:
	if _cache.has(path):
		return _cache[path]
	var md := RTSMapParser.parse_file(path)
	var out := {"name": md.name, "tex": null, "info": ""}
	if md.width <= 0:
		_cache[path] = out
		return out
	var terrain: Array = md.layers.get("terrain", [])
	var elev: Array = md.layers.get("elevation", [])
	var res: Array = md.layers.get("resources", [])
	var img := Image.create(md.width * PX, md.height * PX, false, Image.FORMAT_RGBA8)
	var counts := {"gold": 0, "stone": 0, "trees": 0}
	for y in md.height:
		for x in md.width:
			var col: Color = RTSGame.TERRAIN_COLORS.get(str(terrain[y][x]), Color(0.3, 0.4, 0.2))
			var h := int(str(elev[y][x])) if y < elev.size() and x < elev[y].size() and str(elev[y][x]).is_valid_int() else 0
			col = col.lightened(clampf(float(h) * 0.07, 0.0, 0.45)) if h > 0 else col.darkened(clampf(float(-h) * 0.08, 0.0, 0.4))
			var r := str(res[y][x]) if y < res.size() and x < res[y].size() else ".."
			match r:
				"AU":
					counts["gold"] += 1
				"ST":
					counts["stone"] += 1
				"TR":
					counts["trees"] += 1
			img.fill_rect(Rect2i(x * PX, y * PX, PX, PX), col)
	out["tex"] = ImageTexture.create_from_image(img)
	var ages := ["I", "II", "III", "IV", "V"]
	var info := "%d × %d tiles  ·  starts in Age %s" % [md.width, md.height, ages[clampi(md.start_age, 1, 5) - 1]]
	if md.start_resources >= 0:
		info += "  ·  %d of each resource" % md.start_resources
	info += "\nGold tiles %d  ·  Stone tiles %d  ·  Trees %d" % [counts["gold"], counts["stone"], counts["trees"]]
	out["info"] = info
	_cache[path] = out
	return out

