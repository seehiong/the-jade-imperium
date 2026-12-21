extends Node3D
class_name RTSTerrain
## Builds the battlefield ground from the ASCII map with Terrain3D (addons/terrain_3d):
## a smooth heightfield, blended ground textures per terrain token, water and a hilly
## border past the playable edge. Nothing is saved: the .rtsmap stays the only source.
##
## Heights (the [elevation] layer, jadefrost convention): 0 = ground, 1..9 = raised by
## n x elevation_step, -1..-9 = below the waterline by n x elevation_step. A water tile
## (WA) at 0 is sunk one step so rivers always have a bed.
##
## Usage (RTSGame._build_terrain):
##   var t := RTSTerrain.new(); add_child(t); t.build(map_data)
##   t.height_at(world_pos)   # ground height for units, props and buildings

## Terrain token -> texture id (assets/textures/terrain/<name>_albedo/_normal.png).
const TEXTURES := ["grass", "forest", "dirt", "sand", "snow", "rock", "mud", "meadow"]
const MEADOW_ID := 7
const TEXTURE_IDS := {"GR": 0, "FO": 1, "RD": 2, "SA": 3, "SN": 4, "RO": 5, "CL": 5, "WA": 6}
const TEX_DIR := "res://assets/textures/terrain/"
## Metres between terrain vertices (4 per 2 m tile).
const VERTEX_SPACING := 0.5
## Hills ring this far past the playable edge.
const BORDER := 24.0
## Water surface, just below the ground, so river banks meet it.
const WATER_LEVEL := -0.25

var map_data: RTSMapParser.MapData
var terrain: Node3D  # Terrain3D (typed loosely: the class exists only with the add-on)
var _heights: Array = []  # per tile: float
var _noise := FastNoiseLite.new()
## Domain warp for tile lookups: shifts where tile borders fall by up to WARP metres, so
## river banks and terrain edges wander instead of following the 2 m grid. Tile centres
## barely move (buildings and units keep their level ground).
var _warp := FastNoiseLite.new()
const WARP := 0.7
## Rolling ground: gentle undulation (up to RELIEF metres) on open grass, forest and sand,
## faded out round buildings, resources and water so they stand level.
var _relief := FastNoiseLite.new()
const RELIEF := 0.32
var _open: Array = []  # per tile: 1.0 = open ground that may roll, 0.0 = keep level
## Meadow patches: drier grass blended into green grass by a slow noise.
var _meadow := FastNoiseLite.new()
var _cover_items: Array = []  # {"batch": RTSModelBatch, "idx": int, "x": float, "z": float}
var _locked_verts: Dictionary = {}  # Vector2i -> true (vertices under flattened building pads)
var _heights_dirty: bool = false


## Terrain3D ships desktop binaries only, so this is false on Web, and with the user argument
## --no-terrain3d (to see the browser's ground on desktop). RTSGame then draws flat per-tile ground.
static func available() -> bool:
	return ClassDB.class_exists("Terrain3D") and not OS.has_feature("web") \
		and not "--no-terrain3d" in OS.get_cmdline_user_args()


func build(md: RTSMapParser.MapData) -> void:
	map_data = md
	_noise.seed = 7
	_noise.frequency = 0.045
	_warp.seed = 19
	_warp.frequency = 0.35
	_relief.seed = 23
	_relief.frequency = 0.09
	_relief.fractal_octaves = 3
	_meadow.seed = 41
	_meadow.frequency = 0.06
	_tile_heights()
	_open_ground()
	if available():
		terrain = ClassDB.instantiate("Terrain3D")
		terrain.name = "Terrain3D"
		terrain.set("vertex_spacing", VERTEX_SPACING)
		var mat: Object = ClassDB.instantiate("Terrain3DMaterial")
		mat.set("world_background", 0)  # NONE: nothing outside our regions
		mat.set("auto_shader_enabled", false)
		mat.set("macro_variation_enabled", true)  # large-scale tint so big fields don't look tiled
		terrain.set("material", mat)
		terrain.set("assets", _assets())
		terrain.set("free_editor_textures", false)
		add_child(terrain)
		terrain.call("change_region_size", 64)  # 32 m regions (only takes effect once in the tree)
		(terrain.get("material") as Object).set("world_background", 0)  # NONE (set again once in the tree)
		var col: Object = terrain.call("get_collision")
		col.set("layer", 1)  # ground: what move / placement rays hit
		col.set("mode", 3)  # FULL_GAME: collision everywhere, not just near the camera
		_fill(terrain.call("get_data"))
	else:
		_build_web_mesh()
	_add_water()
	_add_border_trees()
	_scatter_ground_cover()


## Tile heights from the elevation layer; water tiles at 0 become one step deep.
func _tile_heights() -> void:
	var ter: Array = map_data.layers["terrain"]
	var ele: Array = map_data.layers["elevation"]
	_heights.clear()
	for y in map_data.height:
		var row: Array = []
		for x in map_data.width:
			var e := int(ele[y][x])
			if str(ter[y][x]) == "WA" and e >= 0:
				e = -2
			row.append(float(e) * map_data.elevation_step)
		_heights.append(row)


## Which tiles may roll: open grass / forest / sand with nothing on them, not next to
## water, and outside every building footprint.
func _open_ground() -> void:
	var ter: Array = map_data.layers["terrain"]
	var res: Array = map_data.layers["resources"]
	var bld: Array = map_data.layers["buildings"]
	var w := map_data.width
	var h := map_data.height
	var keep := {}
	_locked_verts.clear()
	for y in h:
		for x in w:
			var b := str(bld[y][x])
			if b != ".." and b != "WL":
				var fp: Vector2i = RTSMapParser.BUILDING_FOOTPRINTS.get(b, Vector2i(2, 2))
				var ts := map_data.tile_size
				var cx := (float(x) + float(fp.x - 1) * 0.5) * ts
				var cz := (float(y) + float(fp.y - 1) * 0.5) * ts
				_lock_pad_verts(Vector3(cx, 0.0, cz), fp)
				for dy in range(-1, fp.y + 1):
					for dx in range(-1, fp.x + 1):
						keep[Vector2i(x + dx, y + dy)] = true
			if str(res[y][x]) in ["AU", "ST"] or str(ter[y][x]) == "WA":
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						keep[Vector2i(x + dx, y + dy)] = true
	_open.clear()
	for y in h:
		var row: Array = []
		for x in w:
			var ok := str(ter[y][x]) in ["GR", "FO", "SA"] and not keep.has(Vector2i(x, y))
			row.append(1.0 if ok else 0.0)
		_open.append(row)


func _tile_at(wx: float, wz: float) -> Vector2i:
	var ts := map_data.tile_size
	return Vector2i(clampi(roundi(wx / ts), 0, map_data.width - 1), clampi(roundi(wz / ts), 0, map_data.height - 1))


func _token(c: Vector2i) -> String:
	return str(map_data.layers["terrain"][c.y][c.x])


## Smooth playable height: bilinear between tile centres (gentle slopes), but flat across
## the middle of each tile so buildings and units stand level; cliffs (CL) stay sharp.
func _warped(wx: float, wz: float) -> Vector2:
	return Vector2(wx + _warp.get_noise_2d(wx, wz) * WARP, wz + _warp.get_noise_2d(wx + 71.3, wz - 19.7) * WARP)


func _base_height(wx: float, wz: float) -> float:
	# Roads stay true to the grid: a ford is a narrow dry strip that warping would flood.
	if _token(_tile_at(wx, wz)) != "RD":
		var wp := _warped(wx, wz)
		wx = wp.x
		wz = wp.y
	return _base_height_warped(wx, wz)


func _base_height_warped(wx: float, wz: float) -> float:
	var ts := map_data.tile_size
	var fx := clampf(wx / ts, 0.0, map_data.width - 1.0)
	var fz := clampf(wz / ts, 0.0, map_data.height - 1.0)
	var x0 := floori(fx)
	var z0 := floori(fz)
	var x1 := mini(x0 + 1, map_data.width - 1)
	var z1 := mini(z0 + 1, map_data.height - 1)
	var tx := _plateau(fx - x0)
	var tz := _plateau(fz - z0)
	var h00: float = _heights[z0][x0]
	var h10: float = _heights[z0][x1]
	var h01: float = _heights[z1][x0]
	var h11: float = _heights[z1][x1]
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


func _map_height(wx: float, wz: float) -> float:
	# Roads stay true to the grid: a ford is a narrow dry strip that warping would flood.
	if _token(_tile_at(wx, wz)) != "RD":
		var wp := _warped(wx, wz)
		wx = wp.x
		wz = wp.y
	var base := _base_height_warped(wx, wz)
	var ts := map_data.tile_size
	var fx := clampf(wx / ts, 0.0, map_data.width - 1.0)
	var fz := clampf(wz / ts, 0.0, map_data.height - 1.0)
	var x0 := floori(fx)
	var z0 := floori(fz)
	var x1 := mini(x0 + 1, map_data.width - 1)
	var z1 := mini(z0 + 1, map_data.height - 1)
	# Open ground rolls a little; the mask blends smoothly (plain bilinear) to level ground.
	var ux := fx - x0
	var uz := fz - z0
	var m := lerpf(lerpf(float(_open[z0][x0]), float(_open[z0][x1]), ux), lerpf(float(_open[z1][x0]), float(_open[z1][x1]), ux), uz)
	return base + _relief.get_noise_2d(wx, wz) * RELIEF * smoothstep(0.0, 1.0, m)


## Noise-free elevation average over a building pad (keeps flat tiles at 0.0, slopes level).
func pad_height(center: Vector3, fp: Vector2i) -> float:
	var ts := map_data.tile_size
	var hx := float(fp.x) * ts * 0.45
	var hz := float(fp.y) * ts * 0.45
	var total := 0.0
	for off in [Vector3.ZERO, Vector3(-hx, 0, -hz), Vector3(hx, 0, -hz), Vector3(-hx, 0, hz), Vector3(hx, 0, hz)]:
		var p: Vector3 = center + off
		total += _base_height(p.x, p.z)
	return total * 0.2


## Lowest live terrain height across a wall tile so sloped walls hug uneven hills
## without floating on the downhill edge or flattening the ground.
func wall_height(center: Vector3, fp: Vector2i = Vector2i.ONE) -> float:
	var ts := map_data.tile_size
	var hx := float(fp.x) * ts * 0.45
	var hz := float(fp.y) * ts * 0.45
	var low := height_at(center)
	for off in [Vector3(-hx, 0, -hz), Vector3(hx, 0, -hz), Vector3(-hx, 0, hz), Vector3(hx, 0, hz)]:
		var p: Vector3 = center + off
		low = minf(low, height_at(p))
	return low


func _lock_pad_verts(center: Vector3, fp: Vector2i) -> void:
	var ts := map_data.tile_size
	var hx := float(fp.x) * ts * 0.5 + VERTEX_SPACING
	var hz := float(fp.y) * ts * 0.5 + VERTEX_SPACING
	var gz0 := floori((center.z - hz) / VERTEX_SPACING)
	var gz1 := ceili((center.z + hz) / VERTEX_SPACING)
	var gx0 := floori((center.x - hx) / VERTEX_SPACING)
	var gx1 := ceili((center.x + hx) / VERTEX_SPACING)
	for gz in range(gz0, gz1 + 1):
		for gx in range(gx0, gx1 + 1):
			_locked_verts[Vector2i(gx, gz)] = true


## Clears decorative ground cover and (unless `flatten_height` is false, e.g. for walls)
## flattens Terrain3D vertices under a placed building.
func flatten_footprint(center: Vector3, fp: Vector2i, target_y: float, flatten_height: bool = true) -> void:
	var ts := map_data.tile_size
	var cover_hx := float(fp.x) * ts * 0.5 + 0.25
	var cover_hz := float(fp.y) * ts * 0.5 + 0.25
	for i in range(_cover_items.size() - 1, -1, -1):
		var it: Dictionary = _cover_items[i]
		var ix: float = float(it["x"])
		var iz: float = float(it["z"])
		if absf(ix - center.x) <= cover_hx and absf(iz - center.z) <= cover_hz:
			var b_inst: RTSModelBatch = it["batch"] as RTSModelBatch
			if b_inst != null:
				b_inst.hide_instance(int(it["idx"]))
			_cover_items.remove_at(i)
	if not flatten_height or terrain == null:
		return
	var data: Object = terrain.call("get_data")
	var hx := float(fp.x) * ts * 0.5 + VERTEX_SPACING
	var hz := float(fp.y) * ts * 0.5 + VERTEX_SPACING
	var apron := 1.5
	var gz0 := floori((center.z - hz - apron) / VERTEX_SPACING)
	var gz1 := ceili((center.z + hz + apron) / VERTEX_SPACING)
	var gx0 := floori((center.x - hx - apron) / VERTEX_SPACING)
	var gx1 := ceili((center.x + hx + apron) / VERTEX_SPACING)
	for gz in range(gz0, gz1 + 1):
		var wz := float(gz) * VERTEX_SPACING
		var dz := maxf(absf(wz - center.z) - hz, 0.0)
		for gx in range(gx0, gx1 + 1):
			var wx := float(gx) * VERTEX_SPACING
			if _token(_tile_at(wx, wz)) == "WA":
				continue
			var dx := maxf(absf(wx - center.x) - hx, 0.0)
			var d_out := Vector2(dx, dz).length()
			var vkey := Vector2i(gx, gz)
			if d_out <= 0.0:
				data.call("set_height", Vector3(wx, 0.0, wz), target_y)
				_locked_verts[vkey] = true
			elif d_out < apron and not _locked_verts.has(vkey):
				var cur_h: float = data.call("get_height", Vector3(wx, 0.0, wz))
				if not is_nan(cur_h):
					var t := smoothstep(0.0, apron, d_out)
					data.call("set_height", Vector3(wx, 0.0, wz), lerpf(target_y, cur_h, t))
	if not _heights_dirty:
		_heights_dirty = true
		_flush_heights.call_deferred()


func _flush_heights() -> void:
	_heights_dirty = false
	if terrain != null:
		terrain.call("get_data").call("update_maps", 0, true, false)


## 0..1 across a tile pair, held flat near each centre and blended in between.
static func _plateau(t: float) -> float:
	return smoothstep(0.3, 0.7, t)


func height_at(p: Vector3) -> float:
	if terrain != null:
		var h: float = terrain.call("get_data").call("get_height", p)
		if not is_nan(h):
			return h
	return _map_height(p.x, p.z)


func _border_height(wx: float, wz: float) -> float:
	var ts := map_data.tile_size
	var minx := -ts * 0.5
	var minz := -ts * 0.5
	var maxx := (map_data.width - 0.5) * ts
	var maxz := (map_data.height - 0.5) * ts
	var dx := maxf(maxf(minx - wx, wx - maxx), 0.0)
	var dz := maxf(maxf(minz - wz, wz - maxz), 0.0)
	var d := Vector2(dx, dz).length()
	var edge := _map_height(clampf(wx, minx, maxx), clampf(wz, minz, maxz))
	if d <= 0.0:
		return edge
	var rise := smoothstep(0.0, 14.0, d) * (3.0 + 4.0 * (_noise.get_noise_2d(wx, wz) * 0.5 + 0.5))
	return maxf(edge, 0.0) + rise + _noise.get_noise_2d(wx * 2.3, wz * 2.3) * 0.35 * smoothstep(0.0, 4.0, d)


func _fill(data: Object) -> void:
	var ts := map_data.tile_size
	var x0 := -ts * 0.5 - BORDER
	var z0 := -ts * 0.5 - BORDER
	var x1 := (map_data.width - 0.5) * ts + BORDER
	var z1 := (map_data.height - 0.5) * ts + BORDER
	var region_m := 64.0 * VERTEX_SPACING
	var rz := floorf(z0 / region_m) * region_m
	while rz < z1:
		var rx := floorf(x0 / region_m) * region_m
		while rx < x1:
			data.call("add_region_blankp", Vector3(rx + 1.0, 0.0, rz + 1.0), false)
			rx += region_m
		rz += region_m
	# Fill every vertex of every region (no flat leftovers past the border band).
	x0 = floorf(x0 / region_m) * region_m
	z0 = floorf(z0 / region_m) * region_m
	x1 = ceilf(x1 / region_m) * region_m
	z1 = ceilf(z1 / region_m) * region_m
	var util: Object = ClassDB.instantiate("Terrain3DUtil")
	var z := z0
	while z < z1:
		var x := x0
		while x < x1:
			var p := Vector3(x, 0.0, z)
			data.call("set_height", p, _border_height(x, z))
			data.call("set_control", p, _control(x, z, util))
			x += VERTEX_SPACING
		z += VERTEX_SPACING
	data.call("update_maps", 3, true, false)


## Base texture of the vertex's tile, overlaid with the neighbour's near tile edges so
## terrain types fade into each other over about half a metre.
func _control(wx: float, wz: float, util: Object) -> int:
	var ts := map_data.tile_size
	var inside := wx >= -ts * 0.5 and wz >= -ts * 0.5 and wx <= (map_data.width - 0.5) * ts and wz <= (map_data.height - 0.5) * ts
	var wp := _warped(wx, wz)
	if inside:
		wx = wp.x
		wz = wp.y
	var c := _tile_at(wx, wz)
	var base: int = TEXTURE_IDS.get(_token(c), 0)
	var overlay := base
	var blend := 0.0
	if not inside:
		return _border_control(wx, wz, util)
	if inside:
		var lx := wx / ts - c.x
		var lz := wz / ts - c.y
		var nx := Vector2i(c.x + (1 if lx > 0 else -1), c.y)
		var nz := Vector2i(c.x, c.y + (1 if lz > 0 else -1))
		var n := nx if absf(lx) > absf(lz) else nz
		var edge := maxf(absf(lx), absf(lz))  # 0 at the centre, 0.5 at the tile edge
		if n.x >= 0 and n.y >= 0 and n.x < map_data.width and n.y < map_data.height:
			var nid: int = TEXTURE_IDS.get(_token(n), 0)
			if nid != base:
				overlay = nid
				blend = smoothstep(0.25, 0.5, edge) * 0.5
	if base == 0 and overlay == base:
		overlay = MEADOW_ID
		blend = _meadow_blend(wx, wz)
	var bits: int = util.call("enc_base", base) | util.call("enc_overlay", overlay) | util.call("enc_blend", int(blend * 255.0))
	return bits


## How much drier meadow shows through green grass here (0..0.85, in soft patches).
func _meadow_blend(wx: float, wz: float) -> float:
	return smoothstep(-0.05, 0.45, _meadow.get_noise_2d(wx, wz)) * 0.85


## Past the edge: grass in the dips, forest floor on the slopes, rock on the tops,
## blended by height and noise so the patches have soft edges.
func _border_control(wx: float, wz: float, util: Object) -> int:
	var h := _border_height(wx, wz) + _noise.get_noise_2d(wx * 0.9, wz * 0.9) * 1.2
	var base := 0
	var overlay := 1
	var blend := smoothstep(1.2, 2.6, h)
	if h < 1.2:
		overlay = MEADOW_ID
		blend = _meadow_blend(wx, wz)
	elif h > 4.2:
		base = 1
		overlay = 5
		blend = smoothstep(4.2, 6.0, h)
	return util.call("enc_base", base) | util.call("enc_overlay", overlay) | util.call("enc_blend", int(blend * 255.0))


## Scenery trees on the border hills: birch and oak only. Pines are the gatherable trees,
## so anything that is not a pine reads as scenery at a glance.
const SCENERY_TREES := [
	["res://assets/models/nature/tree_birch.glb", 0.65, 0.95],
	["res://assets/models/nature/tree_birch_b.glb", 0.65, 0.95],
	["res://assets/models/nature/tree_oak.glb", 0.6, 0.85],
	["res://assets/models/nature/tree_oak_b.glb", 0.6, 0.85],
	["res://assets/models/nature/tree_oak_c.glb", 0.55, 0.8],
]


func _add_border_trees() -> void:
	var scenes: Array = SCENERY_TREES.map(func(t): return load(t[0]))
	var ts := map_data.tile_size
	var rng := RandomNumberGenerator.new()
	rng.seed = 31
	var holder := Node3D.new()
	holder.name = "BorderTrees"
	add_child(holder)
	var minx := -ts * 0.5
	var minz := -ts * 0.5
	var maxx := (map_data.width - 0.5) * ts
	var maxz := (map_data.height - 0.5) * ts
	var placed := 0
	var tries := 0
	while placed < 420 and tries < 9000:
		tries += 1
		var x := rng.randf_range(minx - BORDER, maxx + BORDER)
		var z := rng.randf_range(minz - BORDER, maxz + BORDER)
		var out := maxf(maxf(minx - x, x - maxx), maxf(minz - z, z - maxz))
		if out < 1.5:
			continue
		var h := _border_height(x, z)
		if h > 5.5 or _noise.get_noise_2d(x * 0.5, z * 0.5) < -0.15:
			continue  # bare tops and open glades
		var k := rng.randi() % scenes.size()
		var sc := rng.randf_range(SCENERY_TREES[k][1], SCENERY_TREES[k][2])
		var at := Vector3(x, h - 0.05, z)
		_batch(holder, SCENERY_TREES[k][0], scenes[k], at).add(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * sc), at))
		placed += 1


func _assets() -> Object:
	var assets: Object = ClassDB.instantiate("Terrain3DAssets")
	var list: Array = []
	for i in TEXTURES.size():
		var t: Object = ClassDB.instantiate("Terrain3DTextureAsset")
		t.set("name", TEXTURES[i])
		t.set("id", i)
		t.set("albedo_texture", load(TEX_DIR + TEXTURES[i] + "_albedo.png"))
		t.set("normal_texture", load(TEX_DIR + TEXTURES[i] + "_normal.png"))
		t.set("uv_scale", 0.25)
		t.set("detiling_rotation", 0.2)
		list.append(t)
	assets.call("set_texture_list", list)
	return assets


## One water sheet over the whole map; the terrain hides it wherever ground is higher.
func _add_water() -> void:
	var ts := map_data.tile_size
	var mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(map_data.width * ts + BORDER * 2.0, map_data.height * ts + BORDER * 2.0)
	mi.mesh = plane
	mi.position = Vector3((map_data.width - 1) * ts * 0.5, WATER_LEVEL, (map_data.height - 1) * ts * 0.5)
	var m := ShaderMaterial.new()
	m.shader = load("res://scripts/fx/water.gdshader")
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.name = "Water"
	add_child(mi)


## Ground cover inside the map: grass tufts, flowers and ferns on open ground, shrubs now
## and then, reeds on banks beside water, loose rocks on rock tiles. Purely decorative
## (no collision, not resources), seeded per map so it is the same every load.
const COVER := {
	"tuft": ["res://assets/models/nature/flora_grass_tuft.glb", 0.45, 0.8],
	"fern": ["res://assets/models/nature/flora_fern.glb", 0.4, 0.65],
	"flower_y": ["res://assets/models/nature/flora_flower_yellow.glb", 0.45, 0.7],
	"flower_w": ["res://assets/models/nature/flora_flower_white.glb", 0.45, 0.7],
	"shrub": ["res://assets/models/nature/shrub_b.glb", 0.35, 0.55],
	"shrub_f": ["res://assets/models/nature/shrub_flowering.glb", 0.35, 0.55],
	"juniper": ["res://assets/models/nature/shrub_juniper.glb", 0.35, 0.5],
	"reed": ["res://assets/models/nature/flora_reed_cattail.glb", 0.45, 0.7],
	"rock_s": ["res://assets/models/nature/rock_small.glb", 0.35, 0.6],
	"rock_m": ["res://assets/models/nature/rock_medium.glb", 0.3, 0.5],
}
## Per terrain: [chance per tile, [[cover, weight], ...]]
const COVER_BY_TERRAIN := {
	# No loose rocks on open ground: a rock in the open always means a stone quarry.
	"GR": [0.55, [["tuft", 6], ["flower_y", 2], ["flower_w", 2], ["shrub", 1], ["shrub_f", 1]]],
	"FO": [0.35, [["fern", 4], ["juniper", 1], ["tuft", 2]]],
	"SA": [0.3, [["reed", 3], ["tuft", 1]]],
	"RO": [0.6, [["rock_s", 3], ["rock_m", 2]]],
	"RD": [0.08, [["tuft", 1]]],
}


func _scatter_ground_cover() -> void:
	var scenes := {}
	for k in COVER:
		scenes[k] = load(COVER[k][0])
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(map_data.name)
	var holder := Node3D.new()
	holder.name = "GroundCover"
	add_child(holder)
	var ts := map_data.tile_size
	var ter: Array = map_data.layers["terrain"]
	var res: Array = map_data.layers["resources"]
	var bld: Array = map_data.layers["buildings"]
	var uni: Array = map_data.layers["units"]
	var blocked := {}
	_cover_items.clear()
	for y in map_data.height:
		for x in map_data.width:
			var b := str(bld[y][x])
			if b != "..":
				var fp: Vector2i = RTSMapParser.BUILDING_FOOTPRINTS.get(b, Vector2i(2, 2))
				for dy in fp.y:
					for dx in fp.x:
						blocked[Vector2i(x + dx, y + dy)] = true
	for y in map_data.height:
		for x in map_data.width:
			var c := Vector2i(x, y)
			var tok := str(ter[y][x])
			if blocked.has(c) or str(uni[y][x]) != ".." or str(res[y][x]) in ["AU", "ST"] or not COVER_BY_TERRAIN.has(tok):
				continue
			var spec: Array = COVER_BY_TERRAIN[tok]
			if tok == "SA" and not _near(c, "WA"):
				spec = COVER_BY_TERRAIN["GR"]
			var n := 2 if rng.randf() < float(spec[0]) * 0.4 else (1 if rng.randf() < float(spec[0]) else 0)
			for i in n:
				var kind := _weighted(spec[1], rng)
				var p := Vector3((x + rng.randf_range(-0.45, 0.45)) * ts, 0.0, (y + rng.randf_range(-0.45, 0.45)) * ts)
				p.y = _map_height(p.x, p.z) - 0.02
				var sc := rng.randf_range(COVER[kind][1], COVER[kind][2])
				var b_inst := _batch(holder, COVER[kind][0], scenes[kind], p)
				var idx := b_inst.add(Transform3D(Basis(Vector3.UP, rng.randf() * TAU).scaled(Vector3.ONE * sc), p))
				if idx >= 0:
					_cover_items.append({"batch": b_inst, "idx": idx, "x": p.x, "z": p.z})


func _near(c: Vector2i, tok: String) -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var n := c + Vector2i(dx, dy)
			if n.x >= 0 and n.y >= 0 and n.x < map_data.width and n.y < map_data.height and _token(n) == tok:
				return true
	return false


static func _weighted(options: Array, rng: RandomNumberGenerator) -> String:
	var total := 0
	for o in options:
		total += int(o[1])
	var r := rng.randi_range(1, total)
	for o in options:
		r -= int(o[1])
		if r <= 0:
			return str(o[0])
	return str(options[0][0])


## Scenery is drawn in MultiMesh batches (one per model per 16 m chunk, so off-screen chunks
## are culled): a large map scatters thousands of tufts, flowers, rocks and trees.
const BATCH_CHUNK := 16.0
var _batches: Dictionary = {}


## Scenery must never use a model from assets/models/resources/: those mean "gather me"
## (pine = wood, gold_mine = gold, quarry_mine = stone), so a decorative copy would mislead.
static func scenery_path_ok(path: String) -> bool:
	if path.contains("/models/resources/"):
		push_error("scenery uses a resource model (%s): resources/ models are gatherable only" % path)
		return false
	return true


func _batch(holder: Node3D, path: String, scene: PackedScene, at: Vector3) -> RTSModelBatch:
	assert(scenery_path_ok(path))
	var chunk := Vector2i(floori(at.x / BATCH_CHUNK), floori(at.z / BATCH_CHUNK))
	var key := "%s|%d|%d" % [path, chunk.x, chunk.y]
	if not _batches.has(key):
		var b := RTSModelBatch.create(scene, 256)
		holder.add_child(b)
		_batches[key] = b
	return _batches[key]


## WebGL2 / Compatibility fallback: builds a single smooth ArrayMesh heightfield with
## procedural detail shader, border hills, and HeightMapShape3D collision (no Terrain3D needed).
const WEB_STEP := 2.0
const WEB_BIOME_COLORS := {
	"GR": Color(0.32, 0.49, 0.21),  # lush grass
	"ME": Color(0.45, 0.54, 0.23),  # warm meadow patch
	"FO": Color(0.22, 0.36, 0.17),  # forest floor moss
	"RD": Color(0.56, 0.45, 0.30),  # packed dirt road
	"SA": Color(0.74, 0.66, 0.45),  # sandy bank
	"SN": Color(0.84, 0.88, 0.91),  # snow
	"RO": Color(0.42, 0.41, 0.38),  # rock
	"CL": Color(0.36, 0.35, 0.32),  # cliff
	"WA": Color(0.24, 0.26, 0.20),  # muddy riverbed
}


func _web_biome_color(wx: float, wz: float) -> Color:
	var ts := map_data.tile_size
	var minx := -ts * 0.5
	var minz := -ts * 0.5
	var maxx := (map_data.width - 0.5) * ts
	var maxz := (map_data.height - 0.5) * ts
	var out := maxf(maxf(minx - wx, wx - maxx), maxf(minz - wz, wz - maxz))
	var sx := wx
	var sz := wz
	var raw_tok := _token(_tile_at(wx, wz))
	if raw_tok != "RD":
		var wp := _warped(wx, wz)
		sx = wp.x
		sz = wp.y
	var tok := _token(_tile_at(clampf(sx, minx, maxx), clampf(sz, minz, maxz)))
	var c: Color = WEB_BIOME_COLORS.get(tok, WEB_BIOME_COLORS["GR"])
	if tok == "GR":
		var m := smoothstep(-0.15, 0.45, _meadow.get_noise_2d(wx, wz))
		c = c.lerp(WEB_BIOME_COLORS["ME"], m * 0.65)
	if out > 0.0:
		var edge_t := smoothstep(0.0, 8.0, out)
		c = c.lerp(WEB_BIOME_COLORS["FO"], edge_t * 0.55)
	return c


func _build_web_mesh() -> void:
	var ts := map_data.tile_size
	var x0 := -ts * 0.5 - BORDER
	var z0 := -ts * 0.5 - BORDER
	var x1 := (map_data.width - 0.5) * ts + BORDER
	var z1 := (map_data.height - 0.5) * ts + BORDER
	var cols := int(ceilf((x1 - x0) / WEB_STEP)) + 1
	var rows := int(ceilf((z1 - z0) / WEB_STEP)) + 1
	var count := cols * rows

	var heights := PackedFloat32Array()
	heights.resize(count)
	var verts := PackedVector3Array()
	verts.resize(count)
	var colors := PackedColorArray()
	colors.resize(count)

	for rz in rows:
		var wz := z0 + float(rz) * WEB_STEP
		var row_off := rz * cols
		for cx in cols:
			var wx := x0 + float(cx) * WEB_STEP
			var h := _border_height(wx, wz)
			var idx := row_off + cx
			heights[idx] = h
			verts[idx] = Vector3(wx, h, wz)
			colors[idx] = _web_biome_color(wx, wz)

	var normals := PackedVector3Array()
	normals.resize(count)
	for rz in rows:
		var r_up := maxi(rz - 1, 0) * cols
		var r_dn := mini(rz + 1, rows - 1) * cols
		var row_off := rz * cols
		for cx in cols:
			var c_l := maxi(cx - 1, 0)
			var c_r := mini(cx + 1, cols - 1)
			var h_l := heights[row_off + c_l]
			var h_r := heights[row_off + c_r]
			var h_u := heights[r_up + cx]
			var h_d := heights[r_dn + cx]
			normals[row_off + cx] = Vector3(h_l - h_r, 2.0 * WEB_STEP, h_u - h_d).normalized()

	var indices := PackedInt32Array()
	indices.resize((cols - 1) * (rows - 1) * 6)
	var k := 0
	for rz in range(rows - 1):
		var r0 := rz * cols
		var r1 := r0 + cols
		for cx in range(cols - 1):
			var i00 := r0 + cx
			var i10 := i00 + 1
			var i01 := r1 + cx
			var i11 := i01 + 1
			indices[k] = i00
			indices[k + 1] = i10
			indices[k + 2] = i11
			indices[k + 3] = i00
			indices[k + 4] = i11
			indices[k + 5] = i01
			k += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)

	var mat := ShaderMaterial.new()
	mat.shader = load("res://scripts/fx/terrain_web.gdshader")
	mat.set_shader_parameter("water_level", WATER_LEVEL)

	var mi := MeshInstance3D.new()
	mi.name = "WebTerrainMesh"
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

	# Fast flat BoxShape3D collider on layer 1 (HeightMapShape3D is heavy in single-threaded WASM;
	# exact Y heights are already sampled via height_at() / pad_height()).
	var body := StaticBody3D.new()
	body.name = "WebTerrainBody"
	body.collision_layer = 1
	body.collision_mask = 0
	var col_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(x1 - x0, 0.2, z1 - z0)
	col_shape.shape = box
	col_shape.position = Vector3((x0 + x1) * 0.5, -0.1, (z0 + z1) * 0.5)
	body.add_child(col_shape)
	add_child(body)
