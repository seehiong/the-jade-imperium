extends Node3D
class_name PlacementController

signal building_placed(building: RTSBuilding)
signal placement_cancelled
signal placement_blocked(reason: String)

var is_placing: bool = false
var _active_data: BuildingData
var _ghost: Node3D
var _spacing_ring: SelectionRing
var _invalid_reason: String = ""
var _map_data: RTSMapParser.MapData
var _occupied: Dictionary = {}
var _resource_mgr: ResourceManager
var _buildings_parent: Node3D
var _team: int = TeamColors.PLAYER
var _valid_mat: StandardMaterial3D
var _invalid_mat: StandardMaterial3D
var _current_cell: Vector2i = Vector2i.ZERO
var _current_valid: bool = false
## Placement facing in 90° steps (R / Shift+R); the building keeps it.
var _turns: int = 0
## A gate snapped along a wall it is next to (R then flips it end for end instead).
var _gate_snapped: bool = false
## Wall line drawing: press on a tile, drag, release to place every tile on the straight line
## (the dominant axis). The tool stays in wall mode until Esc / right-click.
var _drag_start: Variant = null  # Vector2i while dragging a wall line
var _line_ghosts: Array[Node3D] = []
var _line_cells: Array[Vector2i] = []
## Moving an unstarted foundation (start_move): its own tiles count as free, no cost or cap check,
## and confirming calls RTSGame.cmd_move_site instead of placing a new building.
var _move_site: RTSBuilding = null


func setup(map_data: RTSMapParser.MapData, occupied: Dictionary, res_mgr: ResourceManager, buildings_parent: Node3D, team: int = TeamColors.PLAYER) -> void:
	_map_data = map_data
	_occupied = occupied
	_resource_mgr = res_mgr
	_buildings_parent = buildings_parent
	_team = team

	_valid_mat = StandardMaterial3D.new()
	_valid_mat.albedo_color = Color(0.20, 0.85, 0.45, 0.48)
	_valid_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# Both sides: kit-built walls and cut-out cards are drawn double-sided (some face inward), so
	# a back-culled ghost lost whole walls and read as scattered fragments.
	_valid_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	_invalid_mat = StandardMaterial3D.new()
	_invalid_mat.albedo_color = Color(0.90, 0.22, 0.20, 0.48)
	_invalid_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_invalid_mat.cull_mode = BaseMaterial3D.CULL_DISABLED


## Returns "" when placement starts, else the reason it cannot.
func start_placement(data: BuildingData) -> String:
	var moving := _move_site
	var keep_turns := _turns
	cancel()
	_move_site = moving
	if moving != null:
		_turns = keep_turns
	if data == null or _map_data == null:
		return "Nothing to place"
	var cap := GameData.building_limit(data.id)
	if _buildings_parent != null and cap > 0 and moving == null:
		var cnt := 0
		for c in _buildings_parent.get_children():
			if c is RTSBuilding and not (c as RTSBuilding).demolishing and (c as RTSBuilding).data != null and (c as RTSBuilding).data.id == data.id:
				cnt += 1
		if cnt >= cap:
			push_warning("%s limit reached (%d / %d)" % [data.display_name, cnt, cap])
			return "%s limit reached (%d)" % [data.display_name, cap]
	_active_data = data
	is_placing = true

	var scene := load(data.model_path) as PackedScene
	if scene != null:
		_ghost = RTSBuilding.instance_model(scene)
		add_child(_ghost)
		_ghost.rotation.y = _base_yaw()
		if not _is_wall() or _is_gate():
			_add_front_arrow(_ghost)
		_add_footprint_plate(_ghost)
	var min_sp := GameData.building_min_spacing(data.id)
	if min_sp > 0.0:
		_spacing_ring = SelectionRing.create(min_sp * _map_data.tile_size, Color(0.24, 0.90, 0.55), 24, 0.14, true)
		add_child(_spacing_ring)
		_spacing_ring.visible = true
	_update_ghost_at_mouse(get_viewport().get_mouse_position())
	return ""


## Pick up an unstarted foundation and put it down elsewhere with the usual ghost (R turns it).
func start_move(site: RTSBuilding) -> String:
	if site == null or not is_instance_valid(site) or site.data == null:
		return "Nothing to move"
	if GameData.building(site.data.id).get("wall", false) or GameData.building(site.data.id).get("gate", false):
		return "Walls and gates cannot be moved"
	cancel()
	_move_site = site
	_turns = 0
	for t in 4:
		if absf(angle_difference(RTSBuilding.facing_yaw(t), site.rotation.y)) < 0.1:
			_turns = t
	var err := start_placement(site.data)
	if not err.is_empty():
		_move_site = null
	return err


func is_moving() -> bool:
	return is_placing and _move_site != null


func _in_move_site(key: Vector2i) -> bool:
	if _move_site == null or not is_instance_valid(_move_site):
		return false
	var ts := _map_data.tile_size
	var half := Vector2(_move_site.footprint_now()) * ts * 0.5
	return absf(key.x * ts - _move_site.position.x) < half.x and absf(key.y * ts - _move_site.position.z) < half.y


func cancel() -> void:
	_move_site = null
	_drag_start = null
	_clear_line()
	is_placing = false
	_active_data = null
	_invalid_reason = ""
	if _spacing_ring != null:
		_spacing_ring.queue_free()
		_spacing_ring = null
	if _ghost != null:
		_ghost.queue_free()
		_ghost = null


func _unhandled_input(event: InputEvent) -> void:
	if not is_placing:
		return
	if _is_wall() and _move_site == null and event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_update_ghost_at_mouse(event.position)
		if event.pressed:
			_drag_start = _current_cell
			_update_line(_current_cell)
		elif _drag_start != null:
			_place_line()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseMotion:
		_update_ghost_at_mouse(event.position)
		if _drag_start != null:
			_update_line(_current_cell)
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_RIGHT:
			cancel()
			placement_cancelled.emit()
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			_update_ghost_at_mouse(event.position)
			if _current_valid:
				_confirm_place()
			elif not _invalid_reason.is_empty():
				placement_blocked.emit(_invalid_reason)
			get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_R:
		if _is_gate() and _gate_snapped:
			# A gate lying along a wall: R turns it end for end (which side is the outside).
			_turns = posmod(_turns + 2, 4)
		else:
			_turns = posmod(_turns + (-1 if event.shift_pressed else 1), 4)
		if _ghost != null:
			_ghost.rotation.y = _base_yaw()
		_update_ghost_at_mouse(get_viewport().get_mouse_position())
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		cancel()
		placement_cancelled.emit()
		get_viewport().set_input_as_handled()


func _update_ghost_at_mouse(mouse_pos: Vector2) -> void:
	if _ghost == null or _map_data == null or _active_data == null:
		return
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var origin := cam.project_ray_origin(mouse_pos)
	var dir := cam.project_ray_normal(mouse_pos)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * 200.0, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		_current_valid = false
		return

	var pos: Vector3 = hit["position"]
	if _is_gate():
		# Near a wall: turn the gate to whichever way covers more wall tiles (3 along x, or 3
		# along z, centred on the hovered tile), so it lies along the wall, never across it.
		var c := Vector2i(roundi(pos.x / _map_data.tile_size), roundi(pos.z / _map_data.tile_size))
		var nx := 0
		var nz := 0
		var reach := [-2, -1, 1, 2] if _active_data.footprint.x > 1 else [-1, 1]
		for k in reach:  # walls along x and along z around the hovered tile
			if _is_own_wall_or_gate_token(_occupied.get(c + Vector2i(k, 0))):
				nx += 1
			if _is_own_wall_or_gate_token(_occupied.get(c + Vector2i(0, k))):
				nz += 1
		_gate_snapped = nx != nz
		if nx != nz:
			var want := 0 if nx > nz else 1
			if _turns % 2 != want:
				# Keep the player's end-for-end choice (turns 0/2 vs 1/3), change only the axis.
				_turns = want + (2 if _turns >= 2 else 0)
				if _ghost != null:
					_ghost.rotation.y = _base_yaw()
	var fp := _footprint()
	var gx := int(round(pos.x / _map_data.tile_size - float(fp.x - 1) * 0.5))
	var gy := int(round(pos.z / _map_data.tile_size - float(fp.y - 1) * 0.5))
	_current_cell = Vector2i(gx, gy)
	_current_valid = _check_valid(_current_cell, fp)

	var center := _footprint_center(_current_cell, fp)
	_ghost.global_position = center
	_apply_ghost_mat(_ghost, _valid_mat if _current_valid else _invalid_mat)
	if _spacing_ring != null:
		_spacing_ring.global_position = Vector3(center.x, center.y + 0.14, center.z)
		var sm := _spacing_ring.material_override as ShaderMaterial
		if sm != null:
			sm.set_shader_parameter("tint", Color(0.24, 0.90, 0.55) if _current_valid else Color(0.96, 0.26, 0.22))


func _check_valid(cell: Vector2i, fp: Vector2i) -> bool:
	_invalid_reason = ""
	if _move_site != null and not is_instance_valid(_move_site):
		_invalid_reason = "The site is gone"
		return false
	if _move_site == null and _resource_mgr != null and not _resource_mgr.can_afford(_active_data.cost):
		_invalid_reason = "Not enough resources"
		return false
	if cell.x < 0 or cell.y < 0 or cell.x + fp.x > _map_data.width or cell.y + fp.y > _map_data.height:
		return false
	var game := get_tree().get_first_node_in_group("rts_game") as RTSGame
	if _move_site != null:
		_move_site.demolishing = true  # the site being moved is not a neighbour to keep away from
	var too_close := game != null and game.too_close_to_same_building(_active_data.id, _footprint_center(cell, fp), _team)
	if _move_site != null:
		_move_site.demolishing = false
	if too_close:
		_invalid_reason = "Too close to another %s (min %d tiles apart)" % [_active_data.display_name, int(GameData.building_min_spacing(_active_data.id))]
		return false
	var terrain: Array = _map_data.layers["terrain"]
	var ts := _map_data.tile_size
	var wl_tok := _occ_token("WL")
	for dy in range(fp.y):
		for dx in range(fp.x):
			var key := Vector2i(cell.x + dx, cell.y + dy)
			if _is_wall() or _is_gate():
				if _occupied.has(key) and not _in_move_site(key) and not (_is_gate() and _move_site == null and str(_occupied[key]) == wl_tok):
					return false
				# A wall/gate can be placed next to anything (no 1-tile clearance gap needed).
				continue
			if _occupied.has(key) and not _in_move_site(key):
				return false
			var tok: String = terrain[key.y][key.x]
			if not RTSMapParser.TERRAIN_WALKABLE.get(tok, false):
				return false
			# Trees, mines and stone block building too (their trunks / outcrops are in the path grid).
			if game != null and game.path_grid != null:
				var c := Vector3(key.x * ts, 0, key.y * ts)
				for o in [Vector3(-0.45, 0, -0.45), Vector3(0.45, 0, -0.45), Vector3(-0.45, 0, 0.45), Vector3(0.45, 0, 0.45), Vector3.ZERO]:
					if not game.path_grid.is_free(game.path_grid.to_cell(c + o * ts)) and not _in_move_site(key):
						return false
				if _is_gate():
					# Prevent placing a gate on a T-junction (perpendicular wall touching the gate's middle passage).
					var mid := cell + (Vector2i(1, 0) if fp.x > fp.y else Vector2i(0, 1))
					var perp_dirs := [Vector2i(0, -1), Vector2i(0, 1)] if fp.x > fp.y else [Vector2i(-1, 0), Vector2i(1, 0)]
					for pd in perp_dirs:
						if _is_own_wall_or_gate_token(_occupied.get(mid + pd)):
							return false
	return true


func _collect_builder_uids(game: RTSGame) -> Array[int]:
	var uids: Array[int] = []
	if game == null:
		return uids
	for u in game.selected_units:
		if is_instance_valid(u) and not u.dead and u.unit_type == "villager" and u.team == _team and u.net_id > 0:
			uids.append(u.net_id)
	return uids


func _confirm_place() -> void:
	var game := get_tree().get_first_node_in_group("rts_game") as RTSGame
	if _move_site != null:
		var merr := game.cmd_move_site(_move_site, _current_cell, _turns) if game != null else "No game"
		if not merr.is_empty():
			placement_blocked.emit(merr)
			return
		Sfx.ui("build_place")
		cancel()
		placement_cancelled.emit()
		return
	if game != null and game.is_multiplayer_match():
		if _active_data == null or _resource_mgr == null or not _resource_mgr.can_afford(_active_data.cost):
			placement_blocked.emit("Not enough resources")
			return
		var err := game.cmd_place_building(_active_data.id, _current_cell, _turns, _collect_builder_uids(game))
		if not err.is_empty():
			placement_blocked.emit(err)
			return
		Sfx.ui("build_place")
		cancel()
		placement_cancelled.emit()
		return
	if _is_gate():
		_replace_walls(_current_cell, _footprint())
	if _place_at(_current_cell) == null:
		return
	cancel()


## Spends the cost and places the active building at `cell`; null if it cannot be afforded.
func _place_at(cell: Vector2i) -> RTSBuilding:
	if _resource_mgr == null or not _resource_mgr.spend(_active_data.cost):
		return null
	var fp := _footprint()
	var b := RTSBuilding.new()
	b.collision_layer = 8
	b.collision_mask = 0
	b.position = _footprint_center(cell, fp)
	b.rotation.y = _base_yaw()
	_buildings_parent.add_child(b)

	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(float(_active_data.footprint.x) * _map_data.tile_size * 0.9, 2.2, float(_active_data.footprint.y) * _map_data.tile_size * 0.9)
	col.shape = box
	col.position = Vector3(0.0, 1.1, 0.0)
	b.add_child(col)

	var scene := load(_active_data.model_path) as PackedScene
	if scene != null:
		b.add_child(RTSBuilding.instance_model(scene))

	b.team = _team
	b.setup(_active_data)
	var tok := _occ_token(_active_data.id)
	for dy in range(fp.y):
		for dx in range(fp.x):
			_occupied[Vector2i(cell.x + dx, cell.y + dy)] = tok
	# Population bonus is granted when construction finishes (RTSGame._on_construction_finished).
	building_placed.emit(b)
	Sfx.at("build_place", b.position)
	return b


func _occ_token(id: String) -> String:
	return id if _team == TeamColors.PLAYER else "ENEMY:" + id


func _is_own_wall_or_gate_token(v: Variant) -> bool:
	var s := str(v)
	return s == _occ_token("WL") or s == _occ_token("GT")


func _is_wall() -> bool:
	return _active_data != null and GameData.building(_active_data.id).get("wall", false)


func _is_gate() -> bool:
	return _active_data != null and GameData.building(_active_data.id).get("gate", false)


## The straight line of tiles from the drag start to `end` along the longer axis.
func _line_to(end: Vector2i) -> Array[Vector2i]:
	var a: Vector2i = _drag_start
	var d := end - a
	var out: Array[Vector2i] = []
	if absi(d.x) >= absi(d.y):
		for i in range(absi(d.x) + 1):
			out.append(a + Vector2i(signi(d.x) * i, 0))
	else:
		for i in range(absi(d.y) + 1):
			out.append(a + Vector2i(0, signi(d.y) * i))
	# A line that starts or ends one tile diagonally off an existing wall would leave a gap
	# (walls join only side to side): add the corner tile that links them.
	for tip in [out[0], out[out.size() - 1]]:
		var corner: Variant = _diagonal_link(tip, out)
		if corner != null and not out.has(corner):
			if tip == out[0]:
				out.push_front(corner)
			else:
				out.append(corner)
	return out


## The free tile joining `tip` to a wall that touches it only diagonally, else null.
func _diagonal_link(tip: Vector2i, line: Array[Vector2i]) -> Variant:
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		if _is_wall_at(tip + d):
			return null  # already joined side to side
	for dg in [Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]:
		if not _is_wall_at(tip + dg):
			continue
		for corner in [Vector2i(tip.x + dg.x, tip.y), Vector2i(tip.x, tip.y + dg.y)]:
			if not line.has(corner) and not _occupied.has(corner) and _check_valid(corner, Vector2i.ONE):
				return corner
	return null


func _is_wall_at(c: Vector2i) -> bool:
	return _is_own_wall_or_gate_token(_occupied.get(c))


func _clear_line() -> void:
	for g in _line_ghosts:
		g.queue_free()
	_line_ghosts.clear()
	_line_cells.clear()


## Preview: one see-through post per tile, green if it can be placed (and afforded so far).
func _update_line(end: Vector2i) -> void:
	_clear_line()
	var scene := load(_active_data.model_path) as PackedScene
	var budget := _active_data.cost.duplicate()
	var n := 0
	for c in _line_to(end):
		var ok := _check_valid(c, Vector2i.ONE)
		if ok:
			n += 1
			for r in budget.keys():
				ok = ok and _resource_mgr.get_amount(str(r)) >= int(_active_data.cost[r]) * n
		if ok:
			_line_cells.append(c)
		if scene != null:
			var g := RTSBuilding.instance_model(scene)
			add_child(g)
			g.global_position = _footprint_center(c, Vector2i.ONE)
			_apply_ghost_mat(g, _valid_mat if ok else _invalid_mat)
			_line_ghosts.append(g)
	if _ghost != null:
		_ghost.visible = false


## Places the previewed line (nearest the selected villagers last, so they start there) and
## stays in wall mode for the next line.
func _place_line() -> void:
	var cells := _line_cells.duplicate()
	_drag_start = null
	_clear_line()
	if _ghost != null:
		_ghost.visible = true
	var game := get_tree().get_first_node_in_group("rts_game") as RTSGame
	if game != null and game.is_multiplayer_match():
		if _active_data == null:
			return
		var uids := _collect_builder_uids(game)
		for c in cells:
			if _check_valid(c, Vector2i.ONE):
				var err := game.cmd_place_building(_active_data.id, c, _turns, uids)
				if not err.is_empty():
					placement_blocked.emit(err)
					break
		return
	for c in cells:
		if _check_valid(c, Vector2i.ONE):
			_place_at(c)


## A gate dropped onto wall sections: the walls under it go (their stone back in full).
func _replace_walls(cell: Vector2i, fp: Vector2i) -> void:
	var game := get_tree().get_first_node_in_group("rts_game") as RTSGame
	if game == null:
		return
	var wl_tok := _occ_token("WL")
	for dy in range(fp.y):
		for dx in range(fp.x):
			var key := Vector2i(cell.x + dx, cell.y + dy)
			if str(_occupied.get(key, "")) != wl_tok:
				continue
			for b in game.get_buildings_for(_team):
				if b.data.id == "WL" and Vector2i(roundi(b.position.x / _map_data.tile_size), roundi(b.position.z / _map_data.tile_size)) == key:
					_resource_mgr.refund(b.data.cost)
					_occupied.erase(key)
					b.collision_layer = 0
					b.demolishing = true
					if game.path_grid != null:
						pass  # unblocked when the wall node leaves the tree
					b.queue_free()


## Player-placed buildings face the camera (south) by default; R turns them in 90° steps.
func _base_yaw() -> float:
	return RTSBuilding.facing_yaw(_turns)


## Footprint in tiles at the current facing (width and depth swap on a quarter turn).
func _footprint() -> Vector2i:
	var fp := _active_data.footprint
	return Vector2i(fp.y, fp.x) if _turns % 2 == 1 else fp


func _footprint_center(cell: Vector2i, fp: Vector2i) -> Vector3:
	var ts := _map_data.tile_size
	var cx := (float(cell.x) + float(fp.x - 1) * 0.5) * ts
	var cz := (float(cell.y) + float(fp.y - 1) * 0.5) * ts
	var elev := int(_map_data.layers["elevation"][clampi(cell.y, 0, _map_data.height - 1)][clampi(cell.x, 0, _map_data.width - 1)])
	var y := float(elev) * _map_data.elevation_step
	# Sample the noise-free terrain pad height so buildings sit level without sinking;
	# walls skip terrain flattening so they follow rolling/sloped terrain directly.
	var game := get_tree().get_first_node_in_group("rts_game") as RTSGame
	if game != null and game.terrain != null:
		y = game.terrain.wall_height(Vector3(cx, 0, cz), fp) if _is_wall() else game.terrain.pad_height(Vector3(cx, 0, cz), fp)
	return Vector3(cx, y, cz)


## A flat arrow on the ground at the ghost's front edge, pointing out of the front, so the
## player sees which way the building will face before placing it (R / Shift+R turn it).
## Child of the ghost: it turns with it. The model's `Front` marker gives the side; without
## one the arrow goes to the model's -Z (the builders' front).
## A flat plate over the building's whole footprint (tinted with the ghost), so a building
## whose model is open-plan (a booth and a target board on a yard) still reads as the
## rectangle it will take up.
func _add_footprint_plate(ghost: Node3D) -> void:
	var sc := ghost.scale
	var plate := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(float(_active_data.footprint.x) * _map_data.tile_size / maxf(sc.x, 0.001),
		float(_active_data.footprint.y) * _map_data.tile_size / maxf(sc.z, 0.001))
	plate.mesh = pm
	plate.position.y = 0.06 / maxf(sc.y, 0.001)
	ghost.add_child(plate)


func _add_front_arrow(ghost: Node3D) -> void:
	var sc := ghost.scale
	var dir := Vector3(0, 0, -1)
	# Distance to the front edge in the ghost's own (unscaled) units.
	var reach := 0.5 * float(maxi(_active_data.footprint.x, _active_data.footprint.y)) * _map_data.tile_size / maxf(sc.x, 0.001)
	var front := ghost.find_child("Front", true, false) as Node3D
	if front != null:
		var p := ghost.global_transform.affine_inverse() * front.global_position
		p.y = 0.0
		if p.length() > 0.05:
			dir = p.normalized()
			reach = p.length()
	var ts := _map_data.tile_size
	var w := 0.45 * ts   # half width of the head
	var hl := 0.7 * ts   # head length
	var sw := 0.16 * ts  # half width of the shaft
	var sl := 0.6 * ts   # shaft length
	# Arrow along +Z in its own frame, base at z = 0.
	var pts := PackedVector3Array([
		Vector3(-sw, 0, 0), Vector3(sw, 0, 0), Vector3(sw, 0, sl),
		Vector3(-sw, 0, 0), Vector3(sw, 0, sl), Vector3(-sw, 0, sl),
		Vector3(-w, 0, sl), Vector3(w, 0, sl), Vector3(0, 0, sl + hl),
	])
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for v in pts:
		st.set_normal(Vector3.UP)
		st.add_vertex(v)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.82, 0.18)
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.no_depth_test = true
	mat.render_priority = 10
	var mi := MeshInstance3D.new()
	mi.name = "FrontArrow"
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.set_meta("keep_material", true)
	ghost.add_child(mi)
	# Undo the ghost's scale so the arrow keeps its size; place it just outside the front edge.
	mi.scale = Vector3(1.0 / maxf(sc.x, 0.001), 1.0 / maxf(sc.y, 0.001), 1.0 / maxf(sc.z, 0.001))
	mi.position = dir * (reach + 0.15 * ts / maxf(sc.x, 0.001)) + Vector3(0, 0.12 / maxf(sc.y, 0.001), 0)
	mi.rotation.y = atan2(dir.x, dir.z)


func _apply_ghost_mat(node: Node, mat: Material) -> void:
	if node.has_meta("keep_material"):
		return
	if node is MeshInstance3D:
		node.material_override = mat
	for child in node.get_children():
		_apply_ghost_mat(child, mat)
