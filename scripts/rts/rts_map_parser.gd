extends RefCounted
class_name RTSMapParser

const TERRAIN_WALKABLE := {
	"GR": true, "FO": true, "RD": true, "SA": true, "SN": true,
	"WA": false, "RO": false, "CL": false,
}
const RESOURCE_TOKENS := {"TR": true, "ST": true, "AU": true, "FI": true}  # Jade is collected, not gathered; food comes from Farms
const BUILDING_FOOTPRINTS := {
	"TC": Vector2i(3, 3),
	"HS": Vector2i(2, 2),
	"FM": Vector2i(2, 2),
	"MI": Vector2i(2, 2),
	"LC": Vector2i(2, 2),
	"MC": Vector2i(2, 2),
	"BA": Vector2i(2, 2),
	"SB": Vector2i(2, 2),
	"AR": Vector2i(2, 2),
	"SG": Vector2i(2, 2),
	"WT": Vector2i(1, 1),
	"WL": Vector2i(1, 1),
	"GT": Vector2i(1, 1),
	"MK": Vector2i(2, 2),
	"AC": Vector2i(2, 2),
	"TP": Vector2i(2, 2),
	"DK": Vector2i(2, 2),
}
const DECORATION_TOKENS := {"TR": true, "BS": true, "RK": true, "FL": true, "LP": true, "BR": true}
const UNIT_TOKENS := {"VL": true, "SW": true, "AR": true, "HR": true, "SC": true, "GN": true, "MO": true, "SE": true}
const REQUIRED_LAYERS := ["terrain", "elevation", "resources", "buildings", "decorations", "units"]
## Optional [facing] layer: a building's front (its door side) at its anchor cell, as a numpad
## digit seen from above with north up (jadefrost's convention). Buildings face south (2), the
## way the camera looks, when the layer is absent or the cell is "..".
const FACING_YAW := {
	"8": 0.0, "9": -PI * 0.25, "6": -PI * 0.5, "3": -PI * 0.75,
	"2": PI, "1": PI * 0.75, "4": PI * 0.5, "7": PI * 0.25,
}
const DEFAULT_FACING_YAW := PI


## Yaw (radians) of a building whose [facing] token is `tok` (".." or unknown = default).
static func facing_yaw(tok: String) -> float:
	return float(FACING_YAW.get(tok, DEFAULT_FACING_YAW))


class MapData extends RefCounted:
	var name: String = ""
	var version: String = "0.1"
	var width: int = 0
	var height: int = 0
	var tile_size: float = 2.0
	var start_age: int = 1
	var upgrade_mode: String = "manual"
	var upgrade_troop: String = "manual"
	var elevation_step: float = 0.6
	## Optional sandbox header keys: "raids: off", "start_resources: 99999" (every resource),
	## "start_pop_cap: 200" (a floor on the population cap). -1 = not set.
	var raids: bool = true
	var start_resources: int = -1
	var start_pop_cap: int = -1
	var start_unit_tier: int = -1  # "start_unit_tier: 10": tier of the map's military units
	var dev_tools: bool = false  # "dev_tools: on": sandbox test hotkeys (RTSDevTools, F6-F8)
	## Enemy AI header configuration:
	##   enemy_ai: auto | human | raids | off
	##   enemy_style: balanced | rush | aggressive | defensive | turtle | boom
	##   enemy_difficulty: easy | normal | hard
	##   enemy_start: auto | <cell_x>,<cell_y>
	var enemy_ai: String = "auto"
	var enemy_style: String = "balanced"
	var enemy_difficulty: String = "normal"
	var enemy_start: Vector2i = Vector2i(-1, -1)
	var player_age_cap: int = 5
	var enemy_age_cap: int = 5
	var validation_profile: String = "skirmish"
	var layers: Dictionary = {}
	var errors: Array[String] = []

	func is_valid() -> bool:
		return errors.is_empty()

	func effective_enemy_ai() -> String:
		if not raids or enemy_ai in ["off", "false", "no", "0"]:
			return "off"
		if enemy_ai in ["human", "raids"]:
			return enemy_ai
		return "human" if (width >= 32 and height >= 24) else "raids"

	func grid_to_world(cell: Vector2i, elev: int = 0) -> Vector3:
		return Vector3(float(cell.x) * tile_size, float(elev) * elevation_step, float(cell.y) * tile_size)


static func parse_file(res_path: String) -> MapData:
	var data := MapData.new()
	var f := FileAccess.open(res_path, FileAccess.READ)
	if f == null:
		data.errors.append("ERROR: FILE_OPEN_FAILED | Path: %s" % res_path)
		return data

	var current_section := ""
	while not f.eof_reached():
		var line := f.get_line().strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		if line.begins_with("[") and line.ends_with("]"):
			current_section = line.substr(1, line.length() - 2).strip_edges()
			if not data.layers.has(current_section):
				data.layers[current_section] = []
			continue
		if current_section.is_empty():
			var colon := line.find(":")
			if colon > 0:
				var k := line.substr(0, colon).strip_edges()
				var v := line.substr(colon + 1).strip_edges()
				match k:
					"start_age":
						data.start_age = clampi(int(v), 1, 5)
					"upgrade_mode":
						data.upgrade_mode = v
					"upgrade_troop":
						data.upgrade_troop = v
					"raids": data.raids = v.to_lower() not in ["off", "false", "no", "0"]
					"start_resources": data.start_resources = int(v)
					"start_pop_cap": data.start_pop_cap = int(v)
					"start_unit_tier": data.start_unit_tier = int(v)
					"dev_tools": data.dev_tools = v.to_lower() in ["on", "true", "yes", "1"]
					"enemy_ai": data.enemy_ai = v.to_lower()
					"enemy_style": data.enemy_style = v.to_lower()
					"enemy_difficulty": data.enemy_difficulty = v.to_lower()
					"player_age_cap": data.player_age_cap = clampi(int(v), 1, 5)
					"enemy_age_cap": data.enemy_age_cap = clampi(int(v), 1, 5)
					"validation_profile": data.validation_profile = v.to_lower()
					"enemy_start":
						var vl := v.to_lower()
						if vl != "auto" and vl.contains(","):
							var parts := vl.split(",")
							if parts.size() >= 2:
								data.enemy_start = Vector2i(int(parts[0].strip_edges()), int(parts[1].strip_edges()))
					"name": data.name = v
					"version": data.version = v
					"width": data.width = int(v)
					"height": data.height = int(v)
					"tile_size": data.tile_size = float(v)
					"elevation_step": data.elevation_step = float(v)
		else:
			var row_tokens := line.split(" ", false)
			data.layers[current_section].append(row_tokens)

	_validate(data)
	return data


static func _validate(data: MapData) -> void:
	for layer_name in REQUIRED_LAYERS:
		if not data.layers.has(layer_name):
			data.errors.append("ERROR: MISSING_LAYER | Layer: %s" % layer_name)
			return
		var rows: Array = data.layers[layer_name]
		if rows.size() != data.height:
			data.errors.append("ERROR: LAYER_HEIGHT_MISMATCH | Layer: %s | Expected: %d | Got: %d" % [layer_name, data.height, rows.size()])
			return
		for r in range(rows.size()):
			var cols: PackedStringArray = rows[r]
			if cols.size() != data.width:
				data.errors.append("ERROR: LAYER_WIDTH_MISMATCH | Layer: %s | Row: %d | Expected: %d | Got: %d" % [layer_name, r, data.width, cols.size()])
				return

	var terrain: Array = data.layers["terrain"]
	var elevation: Array = data.layers["elevation"]
	var resources: Array = data.layers["resources"]
	var buildings: Array = data.layers["buildings"]
	var decorations: Array = data.layers["decorations"]
	var units: Array = data.layers["units"]

	var occupied: Dictionary = {}
	var has_tc := false

	for y in range(data.height):
		for x in range(data.width):
			var t_tok: String = terrain[y][x]
			if not TERRAIN_WALKABLE.has(t_tok):
				data.errors.append("ERROR: UNKNOWN_TOKEN | Layer: terrain | Cell: (%d, %d) | Token: %s" % [x, y, t_tok])

			var e_tok: String = elevation[y][x]
			if not e_tok.is_valid_int():
				data.errors.append("ERROR: INVALID_ELEVATION | Layer: elevation | Cell: (%d, %d) | Token: %s" % [x, y, e_tok])

			var r_tok: String = resources[y][x]
			if r_tok != "..":
				if not RESOURCE_TOKENS.has(r_tok):
					data.errors.append("ERROR: UNKNOWN_TOKEN | Layer: resources | Cell: (%d, %d) | Token: %s" % [x, y, r_tok])
				elif r_tok != "FI" and TERRAIN_WALKABLE.get(t_tok, false) == false:
					data.errors.append("ERROR: RESOURCE_ON_UNWALKABLE | Layer: resources | Cell: (%d, %d) | Token: %s | Terrain: %s" % [x, y, r_tok, t_tok])

			var d_tok: String = decorations[y][x]
			if d_tok != ".." and not DECORATION_TOKENS.has(d_tok):
				data.errors.append("ERROR: UNKNOWN_TOKEN | Layer: decorations | Cell: (%d, %d) | Token: %s" % [x, y, d_tok])

			var b_tok: String = buildings[y][x]
			if b_tok != "..":
				if not BUILDING_FOOTPRINTS.has(b_tok):
					data.errors.append("ERROR: UNKNOWN_TOKEN | Layer: buildings | Cell: (%d, %d) | Token: %s" % [x, y, b_tok])
				else:
					if b_tok == "TC":
						has_tc = true
					var fp: Vector2i = BUILDING_FOOTPRINTS[b_tok]
					if x + fp.x > data.width or y + fp.y > data.height:
						data.errors.append("ERROR: BUILDING_FOOTPRINT_INVALID | Layer: buildings | Building: %s | Cell: (%d, %d) | Reason: Extends outside map boundary" % [b_tok, x, y])
					else:
						for dy in range(fp.y):
							for dx in range(fp.x):
								var key := Vector2i(x + dx, y + dy)
								if occupied.has(key):
									data.errors.append("ERROR: BUILDING_OVERLAP | Layer: buildings | Building: %s | Cell: (%d, %d)" % [b_tok, key.x, key.y])
								elif not TERRAIN_WALKABLE.get(terrain[key.y][key.x], false):
									data.errors.append("ERROR: BUILDING_ON_UNWALKABLE | Layer: buildings | Building: %s | Cell: (%d, %d)" % [b_tok, key.x, key.y])
								occupied[key] = b_tok

			var u_tok: String = units[y][x]
			if u_tok != "..":
				if not UNIT_TOKENS.has(u_tok):
					data.errors.append("ERROR: UNKNOWN_TOKEN | Layer: units | Cell: (%d, %d) | Token: %s" % [x, y, u_tok])
				elif not TERRAIN_WALKABLE.get(t_tok, false):
					data.errors.append("ERROR: UNIT_ON_UNWALKABLE | Layer: units | Unit: %s | Cell: (%d, %d)" % [u_tok, x, y])

	if not has_tc:
		data.errors.append("ERROR: MISSING_TOWN_CENTER | Layer: buildings | Reason: No TC spawn found")
