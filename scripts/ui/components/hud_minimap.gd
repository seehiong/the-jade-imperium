extends Control
class_name HUDMinimap
## Diamond minimap from the Village Strategy / Valley Command concepts: the map is drawn
## rotated 45° (north-west corner at the top) inside minimap_frame.svg's diamond window.
##
## Shows terrain, collectible/minable resources, buildings, units and the camera's view;
## click or drag inside the diamond to move the camera.
##   var mm := HUDMinimap.new(); mm.bind(game, camera_rig)

const FRAME_PX := 240.0
const HOLE_R := 100.0  # matches the transparent window in minimap_frame.svg
const RES_COLORS := {
	"gold": Color(1.0, 0.84, 0.30),
	"jade": Color(0.40, 0.95, 0.70),
	"stone": Color(0.80, 0.80, 0.82),
	"food": Color(0.96, 0.82, 0.38),
}
const PLAYER_COLOR := Color(0.30, 0.55, 1.0)
const SQRT2 := 1.41421356

var game: RTSGame
var camera_rig: RTSCamera

var _view: _MapView
var _redraw_t: float = 0.0
## Active pings: [world pos, colour, msec placed]; drawn as pulsing rings for PingMarker.LIFE.
var pings: Array = []


func add_ping(pos: Vector3, col: Color) -> void:
	pings.append([pos, col, Time.get_ticks_msec()])


func _init() -> void:
	custom_minimum_size = Vector2(FRAME_PX, FRAME_PX)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	_view = _MapView.new()
	_view.owner_map = self
	_view.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_view)

	var frame := TextureRect.new()
	frame.texture = HUDArt.tex("minimap_frame")
	frame.set_anchors_preset(Control.PRESET_FULL_RECT)
	frame.stretch_mode = TextureRect.STRETCH_SCALE
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(frame)



func bind(p_game: RTSGame, p_camera_rig: RTSCamera) -> void:
	game = p_game
	camera_rig = p_camera_rig
	_view.reset_texture()


func _process(delta: float) -> void:
	_redraw_t += delta
	if _redraw_t >= 0.1:
		_redraw_t = 0.0
		_view.queue_redraw()
	elif not pings.is_empty():
		_view.queue_redraw()  # smooth ping pulses


class _MapView extends Control:
	var owner_map: HUDMinimap
	var _tex: ImageTexture
	var _dragging: bool = false

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_CROSS
		texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST  # crisp map tiles

	func reset_texture() -> void:
		_tex = null

	func _has_point(point: Vector2) -> bool:
		var d := point - size * 0.5
		return absf(d.x) + absf(d.y) <= HUDMinimap.HOLE_R

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
			_dragging = event.pressed
			if event.pressed:
				_jump(event.position)
			accept_event()
		elif event is InputEventMouseMotion and _dragging:
			_jump(event.position)
			accept_event()

	# --- map <-> screen ------------------------------------------------------

	func _ready_map() -> bool:
		return owner_map.game != null and owner_map.game.map_data != null

	func _world_size() -> Vector2:
		var md := owner_map.game.map_data
		return Vector2(float(md.width) * md.tile_size, float(md.height) * md.tile_size)

	## Per-axis scale (px per metre) so the map fills the whole diamond, whatever its aspect.
	func _scale() -> Vector2:
		var ws := _world_size()
		var side := HUDMinimap.HOLE_R * HUDMinimap.SQRT2
		return Vector2(side / ws.x, side / ws.y)

	## World XZ (tile centres at k*tile_size) -> local px; map rotated 45° clockwise.
	func _w2m(p: Vector3) -> Vector2:
		var ts := owner_map.game.map_data.tile_size
		var ws := _world_size()
		var k := _scale()
		var x := (p.x + ts * 0.5 - ws.x * 0.5) * k.x
		var y := (p.z + ts * 0.5 - ws.y * 0.5) * k.y
		return size * 0.5 + Vector2(x - y, x + y) / HUDMinimap.SQRT2

	func _m2w(pos: Vector2) -> Vector2:
		var ts := owner_map.game.map_data.tile_size
		var ws := _world_size()
		var k := _scale()
		var d := pos - size * 0.5
		var x := (d.x + d.y) / HUDMinimap.SQRT2 / k.x
		var y := (d.y - d.x) / HUDMinimap.SQRT2 / k.y
		var w := Vector2(x + ws.x * 0.5 - ts * 0.5, y + ws.y * 0.5 - ts * 0.5)
		return w.clamp(Vector2(-ts * 0.5, -ts * 0.5), ws - Vector2(ts * 0.5, ts * 0.5))

	func _jump(pos: Vector2) -> void:
		if not _ready_map() or owner_map.camera_rig == null:
			return
		owner_map.camera_rig.jump_to(_m2w(pos))
		queue_redraw()

	func _ensure_tex() -> void:
		if _tex != null:
			return
		var md := owner_map.game.map_data
		var img := Image.create(md.width, md.height, false, Image.FORMAT_RGBA8)
		var terrain: Array = md.layers["terrain"]
		var elev: Array = md.layers["elevation"]
		for y in range(md.height):
			for x in range(md.width):
				var col: Color = RTSGame.TERRAIN_COLORS.get(terrain[y][x], Color(0.3, 0.4, 0.2))
				col = col.lightened(clampf(float(int(elev[y][x])) * 0.08, 0.0, 0.4))
				img.set_pixel(x, y, col)
		_tex = ImageTexture.create_from_image(img)

	# --- drawing ---------------------------------------------------------------

	func _draw() -> void:
		var c := size * 0.5
		var r := HUDMinimap.HOLE_R
		draw_colored_polygon(PackedVector2Array([c + Vector2(0, -r), c + Vector2(r, 0), c + Vector2(0, r), c + Vector2(-r, 0)]), Color(0.05, 0.08, 0.07))
		if not _ready_map():
			return
		_ensure_tex()
		var game := owner_map.game
		var ws := _world_size()
		var s := _scale()

		# Terrain: the tile texture, rotated into the diamond.
		draw_set_transform(c, PI * 0.25, s)
		draw_texture_rect(_tex, Rect2(-ws * 0.5, ws), false)
		if game.fog != null and game.fog.minimap_texture != null:
			draw_texture_rect(game.fog.minimap_texture, Rect2(-ws * 0.5, ws), false)
		draw_set_transform(Vector2.ZERO)

		var ts := game.map_data.tile_size
		var px := ts * minf(s.x, s.y)
		for n in game.minimap_resource_nodes:
			if not is_instance_valid(n) or not HUDMinimap.RES_COLORS.has(n.resource_type):
				continue
			if game.fog != null and not game.fog.is_explored(n.global_position):
				continue  # not discovered yet
			var p := _w2m(n.global_position)
			var rr := maxf(1.8, px * 0.24)
			if n.is_actively_mined():
				var mcol := TeamColors.ENEMY_UI if TeamColors.is_enemy(n.mining_team()) else HUDMinimap.PLAYER_COLOR
				draw_circle(p, rr + 1.8, mcol)
			draw_circle(p, rr + 0.8, Color(0, 0, 0, 0.6))
			draw_circle(p, rr, HUDMinimap.RES_COLORS[n.resource_type])

		for ch in game.jade_chests:
			if not is_instance_valid(ch) or ch.collected:
				continue
			if game.fog != null and not game.fog.is_explored(ch.global_position):
				continue
			var cp := _w2m(ch.global_position)
			var dr := 3.6
			var outer := PackedVector2Array([cp + Vector2(0, -dr - 1.0), cp + Vector2(dr + 1.0, 0), cp + Vector2(0, dr + 1.0), cp + Vector2(-dr - 1.0, 0)])
			var inner := PackedVector2Array([cp + Vector2(0, -dr), cp + Vector2(dr, 0), cp + Vector2(0, dr), cp + Vector2(-dr, 0)])
			draw_colored_polygon(outer, Color(0.03, 0.08, 0.06, 0.9))
			draw_colored_polygon(inner, Color(0.28, 0.96, 0.70, 1.0))

		var lt := game.local_team_id()
		var ft := game.foe_team_of(lt)
		for b in game.get_buildings_for(lt):
			var hx := float(b.data.footprint.x) * ts * 0.5 * 0.9
			var hz := float(b.data.footprint.y) * ts * 0.5 * 0.9
			var gp := b.global_position
			var quad := PackedVector2Array([
				_w2m(gp + Vector3(-hx, 0, -hz)), _w2m(gp + Vector3(hx, 0, -hz)),
				_w2m(gp + Vector3(hx, 0, hz)), _w2m(gp + Vector3(-hx, 0, hz)),
			])
			draw_colored_polygon(quad, HUDMinimap.PLAYER_COLOR.darkened(0.25))
			quad.append(quad[0])
			draw_polyline(quad, Color(1, 1, 1, 0.95) if b.is_selected else HUDStyle.GOLD, 1.2, true)

		for b in game.get_buildings_for(ft):
			if not b.visible:
				continue
			var ehx := float(b.data.footprint.x) * ts * 0.45
			var gpe := b.global_position
			draw_colored_polygon(PackedVector2Array([_w2m(gpe + Vector3(-ehx, 0, -ehx)), _w2m(gpe + Vector3(ehx, 0, -ehx)),
				_w2m(gpe + Vector3(ehx, 0, ehx)), _w2m(gpe + Vector3(-ehx, 0, ehx))]), TeamColors.ENEMY_UI)
		for e in game.units_for(ft):
			if is_instance_valid(e) and e.visible and not e.dead:
				var pe := _w2m(e.global_position)
				draw_circle(pe, 3.0, Color(0.1, 0.02, 0.02))
				draw_circle(pe, 2.1, TeamColors.ENEMY_UI)
		for u in game.units_for(lt):
			if not is_instance_valid(u):
				continue
			var pt := _w2m(u.global_position)
			draw_circle(pt, 3.0, Color(0.02, 0.04, 0.10))
			draw_circle(pt, 2.1, HUDStyle.GOLD_BRIGHT if u.is_selected else HUDMinimap.PLAYER_COLOR)

		_draw_camera_view(ws, ts)
		_draw_pings()

		# Subtle N / E / S / W compass markers on the rotated diamond corners
		var cf := HUDStyle.serif_bold()
		var off := HUDMinimap.HOLE_R - 7.0
		for lbl_pos in [
			["N", c + Vector2(off * 0.707, -off * 0.707) + Vector2(-4, 4)],
			["E", c + Vector2(off * 0.707, off * 0.707) + Vector2(-4, 4)],
			["S", c + Vector2(-off * 0.707, off * 0.707) + Vector2(-4, 4)],
			["W", c + Vector2(-off * 0.707, -off * 0.707) + Vector2(-4, 4)],
		]:
			draw_string(cf, lbl_pos[1], str(lbl_pos[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(HUDStyle.GOLD_BRIGHT, 0.85))

	func _draw_pings() -> void:
		var now := Time.get_ticks_msec()
		var keep: Array = []
		for p in owner_map.pings:
			var age := (now - int(p[2])) / 1000.0
			if age > PingMarker.LIFE:
				continue
			keep.append(p)
			var m := _w2m(p[0])
			var t := fmod(age, PingMarker.PULSE) / PingMarker.PULSE
			draw_arc(m, lerpf(3.0, 14.0, t), 0.0, TAU, 24, Color(p[1], 1.0 - t), 2.0)
			draw_circle(m, 3.0, p[1])
		owner_map.pings = keep

	func _draw_camera_view(ws: Vector2, ts: float) -> void:
		var cam := get_viewport().get_camera_3d()
		if cam == null:
			return
		var vs := get_viewport().get_visible_rect().size
		var ground := PackedVector2Array()
		for corner in [Vector2.ZERO, Vector2(vs.x, 0), vs, Vector2(0, vs.y)]:
			var o := cam.project_ray_origin(corner)
			var d := cam.project_ray_normal(corner)
			if d.y >= -0.01:
				d.y = -0.01
			var hit := o + d * minf(-o.y / d.y, 400.0)
			ground.append(Vector2(hit.x, hit.z))
		# Clip the view to the map's bounds before projecting into the diamond.
		var lo := Vector2(-ts * 0.5, -ts * 0.5)
		var hi := ws - Vector2(ts * 0.5, ts * 0.5)
		var bounds := PackedVector2Array([lo, Vector2(hi.x, lo.y), hi, Vector2(lo.x, hi.y)])
		for poly in Geometry2D.intersect_polygons(ground, bounds):
			var pts := PackedVector2Array()
			for g in poly:
				pts.append(_w2m(Vector3(g.x, 0.0, g.y)))
			if pts.size() < 2:
				continue
			pts.append(pts[0])
			draw_polyline(pts, Color(0, 0, 0, 0.5), 3.0, true)
			draw_polyline(pts, Color(1, 1, 1, 0.95), 1.5, true)
