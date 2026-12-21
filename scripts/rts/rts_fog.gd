extends Node3D
class_name RTSFog
## Fog of war: what your units and buildings can see right now, what you have explored,
## and darkness everywhere else.
##
## A 1 m grid over the map holds, per cell, "explored" (ever seen) and "visible" (seen this
## update). Every UPDATE seconds each unit and finished building reveals a circle of its
## sight radius (data/units.json "sight", data/buildings.json "sight", defaults below).
## The result goes into a small texture (R = visible, G = explored) that a full-screen pass
## (fog_of_war.gdshader) applies to everything drawn: it rebuilds each pixel's world
## position from the depth buffer and darkens it: black where unexplored, dimmed where
## explored but not in sight. Outside the map the border scenery shows dimmed.
##
## Usage (RTSGame): fog = RTSFog.new(); add_child(fog); fog.setup(self)
##   fog.revealed = true          # reveal the whole map (pause menu toggle)
##   fog.is_explored(world_pos)   # for the minimap and future enemy hiding
##   fog.minimap_texture          # per-cell black overlay for the minimap

const CELL := 1.0
const UPDATE := 0.25
const UNIT_SIGHT := {"villager": 8.0, "infantry": 9.0, "cavalry": 11.0, "scout": 16.0, "ranged": 10.0, "siege": 10.0}
const BUILDING_SIGHT := 12.0
const SITE_SIGHT := 5.0  # a building still under construction

var game: RTSGame
var revealed: bool = false:
	set(v):
		revealed = v
		if _mat != null:
			_mat.set_shader_parameter("revealed", v)
var minimap_texture: ImageTexture

var _w: int
var _h: int
var _origin: Vector2
var _explored: PackedByteArray
var _visible: PackedByteArray
var _img: Image
var _tex: ImageTexture
var _mm_img: Image
var _fog_data: PackedByteArray
var _mm_data: PackedByteArray
var _prev_vis: PackedInt32Array
var _cur_vis: PackedInt32Array
var _mat: ShaderMaterial
var _tick := 0.0


func setup(g: RTSGame) -> void:
	game = g
	var md := g.map_data
	var ts := md.tile_size
	_origin = Vector2(-ts * 0.5, -ts * 0.5)
	_w = ceili(md.width * ts / CELL)
	_h = ceili(md.height * ts / CELL)
	_explored = PackedByteArray()
	_explored.resize(_w * _h)
	_visible = PackedByteArray()
	_visible.resize(_w * _h)
	_fog_data = PackedByteArray()
	_fog_data.resize(_w * _h * 2)
	_fog_data.fill(0)
	_prev_vis = PackedInt32Array()
	_cur_vis = PackedInt32Array()
	_img = Image.create(_w, _h, false, Image.FORMAT_RG8)
	_tex = ImageTexture.create_from_image(_img)
	_mm_data = PackedByteArray()
	_mm_data.resize(md.width * md.height * 4)
	_mm_data.fill(0)
	_mm_img = Image.create(md.width, md.height, false, Image.FORMAT_RGBA8)
	minimap_texture = ImageTexture.create_from_image(_mm_img)
	_build_overlay()
	_refresh()


## Full-screen quad drawn after the scene; the shader does the darkening.
func _build_overlay() -> void:
	var quad := MeshInstance3D.new()
	var qm := QuadMesh.new()
	qm.size = Vector2(2, 2)
	qm.flip_faces = true
	quad.mesh = qm
	quad.extra_cull_margin = 16384.0
	quad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mat = ShaderMaterial.new()
	_mat.shader = preload("res://scripts/fx/fog_of_war.gdshader")
	_mat.render_priority = 100
	_mat.set_shader_parameter("fog_tex", _tex)
	_mat.set_shader_parameter("map_origin", _origin)
	_mat.set_shader_parameter("map_size", Vector2(_w, _h) * CELL)
	_mat.set_shader_parameter("revealed", revealed)
	quad.material_override = _mat
	quad.name = "FogOfWar"
	add_child(quad)


func _process(delta: float) -> void:
	_tick += delta
	if _tick >= UPDATE:
		_tick = 0.0
		_refresh()


## Short reveals (an order's target): visible now, not explored, expire after `secs`.
var _temp: Array = []  # [{"pos": Vector3, "r": float, "until": int (msec)}]


func reveal_for(p: Vector3, r: float, secs: float) -> void:
	_temp.append({"pos": p, "r": r, "until": Time.get_ticks_msec() + int(secs * 1000.0)})


## Permanently marks a spot explored and briefly reveals it (e.g. announced Raider Camp).
func announce_spot(p: Vector3, r: float = 5.5, secs: float = 4.0) -> void:
	_reveal(p, r, true)
	reveal_for(p, r, secs)
	_refresh()


func _refresh() -> void:
	for idx in _prev_vis:
		_visible[idx] = 0
		_fog_data[idx * 2] = 0
	_cur_vis.clear()
	var now := Time.get_ticks_msec()
	_temp = _temp.filter(func(t: Dictionary) -> bool: return t["until"] > now)
	for t in _temp:
		_reveal(t["pos"], t["r"], false)
	var lt := game.local_team_id()
	var ft := game.foe_team_of(lt)
	var is_cli := game.is_multiplayer_client()
	var lt_settlement := RTSGame.team_settlement(lt)
	for u in game.units_for(lt):
		if is_instance_valid(u) and not u.dead:
			var u_garr := u._net_garrisoned if is_cli else (u.garrisoned != null)
			if not u_garr:
				u.visible = true
				var ucfg: Dictionary = GameData.unit(u.unit_type, lt_settlement)
				var u_sight: float = float(ucfg.get("los", ucfg.get("sight", UNIT_SIGHT.get(u.unit_type, 8.0))))
				_reveal(u.global_position, u_sight)
	for b in game.get_buildings_for(lt):
		b.visible = true
		var r := SITE_SIGHT if b.constructing else float(GameData.building(b.data.id).get("sight", BUILDING_SIGHT))
		var gsp: Dictionary = GameData.building(b.data.id).get("garrison", {})
		if not gsp.is_empty() and b.sheltered > 0:
			r += minf(float(gsp.get("sight_per_unit", 0)) * b.sheltered, float(gsp.get("sight_max", 0)))
		_reveal(b.global_position, r + float(maxi(b.data.footprint.x, b.data.footprint.y)))
	_prev_vis = _cur_vis.duplicate()
	# Pack R = visible, G = explored for the shader; the minimap gets a per-tile overlay.
	_img.set_data(_w, _h, false, Image.FORMAT_RG8, _fog_data)
	_tex.update(_img)
	var md := game.map_data
	var per := int(md.tile_size / CELL)
	var off := 0
	for ty in md.height:
		var row_base := (ty * per) * _w
		for tx in md.width:
			var i := row_base + tx * per
			var a_byte := 0 if revealed else (0 if _visible[i] else (128 if _explored[i] else 235))
			_mm_data[off] = 5
			_mm_data[off + 1] = 8
			_mm_data[off + 2] = 8
			_mm_data[off + 3] = a_byte
			off += 4
	_mm_img.set_data(md.width, md.height, false, Image.FORMAT_RGBA8, _mm_data)
	minimap_texture.update(_mm_img)
	# Enemies: units only while in sight; buildings once explored (as last seen).
	for e in game.units_for(ft):
		if is_instance_valid(e):
			var e_garr := e._net_garrisoned if is_cli else (e.garrisoned != null)
			e.visible = (not e_garr) and is_visible_at(e.global_position)
	for b in game.get_buildings_for(ft):
		b.visible = is_explored(b.global_position)


func _reveal(p: Vector3, r: float, explore: bool = true) -> void:
	var cx := (p.x - _origin.x) / CELL
	var cz := (p.z - _origin.y) / CELL
	var rc := r / CELL
	var y0 := maxi(0, floori(cz - rc))
	var y1 := mini(_h - 1, ceili(cz + rc))
	var x0 := maxi(0, floori(cx - rc))
	var x1 := mini(_w - 1, ceili(cx + rc))
	var r2 := rc * rc
	for y in range(y0, y1 + 1):
		var dy := y + 0.5 - cz
		for x in range(x0, x1 + 1):
			var dx := x + 0.5 - cx
			if dx * dx + dy * dy <= r2:
				var i := y * _w + x
				if _visible[i] == 0:
					_visible[i] = 1
					_fog_data[i * 2] = 255
					_cur_vis.append(i)
				if explore and _explored[i] == 0:
					_explored[i] = 1
					_fog_data[i * 2 + 1] = 255


func is_explored(p: Vector3) -> bool:
	if revealed:
		return true
	var x := floori((p.x - _origin.x) / CELL)
	var y := floori((p.z - _origin.y) / CELL)
	return x >= 0 and y >= 0 and x < _w and y < _h and _explored[y * _w + x] == 1


func is_visible_at(p: Vector3) -> bool:
	if revealed:
		return true
	var x := floori((p.x - _origin.x) / CELL)
	var y := floori((p.z - _origin.y) / CELL)
	return x >= 0 and y >= 0 and x < _w and y < _h and _visible[y * _w + x] == 1
