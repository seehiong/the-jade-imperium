extends RefCounted
class_name RTSPathGrid
## Ground pathfinding on a fine grid over the map (AStarGrid2D, 0.5 m cells, 8-way).
##
## Blocked: impassable terrain tokens (water, rock, cliffs), building footprints (not farms:
## fields are walked on), tree trunks and mine outcrops. Blockers are reference-counted so
## overlapping ones can come and go independently (a building placed, a tree cut down).
## Paths are smoothed by line of sight, so units walk straight wherever they can and only
## turn at corners.
##
## Usage (RTSGame):
##   grid = RTSPathGrid.new(); grid.build(map_data)
##   grid.block_rect(center, size) / grid.block_circle(center, r)   (+ unblock_*)
##   var pts := grid.find_path(from, to)   # world points, last = reachable goal
##
## Wide units (siege engines) path on a second grid where every blocked cell is grown by
## WIDE_R, so a route only goes where the whole vehicle fits: no clipping through walls or
## corners, through a 1.7 m gateway.
##   var pts := grid.find_path(from, to, true)

const CELL := 0.5
const BLOCKING_TERRAIN := {"WA": true, "RO": true, "CL": true}

var astar := AStarGrid2D.new()
var origin := Vector2.ZERO  # world x/z of cell (0, 0)'s corner
var size := Vector2i.ZERO
var _terrain_solid: Dictionary = {}  # Vector2i -> true
var _count: Dictionary = {}  # Vector2i -> blocker count
const WIDE_R := 0.75  # metres: a siege engine's half-width (at most 1.5 m across)
var wide := AStarGrid2D.new()
var _wide_count: Dictionary = {}  # Vector2i -> number of solid base cells within WIDE_R
var _base_solid: Dictionary = {}  # Vector2i -> true while the base cell is solid
var _disk: Array[Vector2i] = []


func build(md: RTSMapParser.MapData) -> void:
	var ts := md.tile_size
	origin = Vector2(-ts * 0.5, -ts * 0.5)
	var per := roundi(ts / CELL)
	size = Vector2i(md.width * per, md.height * per)
	astar.region = Rect2i(Vector2i.ZERO, size)
	astar.cell_size = Vector2(CELL, CELL)
	astar.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	astar.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	astar.update()
	for g in [wide]:
		g.region = astar.region
		g.cell_size = astar.cell_size
		g.diagonal_mode = astar.diagonal_mode
		g.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
		g.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
		g.update()
	var rc := WIDE_R / CELL
	for dy in range(-ceili(rc), ceili(rc) + 1):
		for dx in range(-ceili(rc), ceili(rc) + 1):
			if Vector2(dx, dy).length() <= rc:
				_disk.append(Vector2i(dx, dy))
	var ter: Array = md.layers["terrain"]
	for ty in md.height:
		for tx in md.width:
			if BLOCKING_TERRAIN.has(str(ter[ty][tx])):
				for dy in per:
					for dx in per:
						var c := Vector2i(tx * per + dx, ty * per + dy)
						_terrain_solid[c] = true
						_set_base(c, true)


func to_cell(p: Vector3) -> Vector2i:
	return Vector2i(floori((p.x - origin.x) / CELL), floori((p.z - origin.y) / CELL))


func to_world(c: Vector2i, y := 0.0) -> Vector3:
	return Vector3(origin.x + (c.x + 0.5) * CELL, y, origin.y + (c.y + 0.5) * CELL)


func in_bounds(c: Vector2i) -> bool:
	return c.x >= 0 and c.y >= 0 and c.x < size.x and c.y < size.y


func is_free(c: Vector2i, big := false) -> bool:
	return in_bounds(c) and not (wide if big else astar).is_point_solid(c)


## Base cell solid state; keeps the wide grid's grown blockers in step.
func _set_base(c: Vector2i, solid: bool) -> void:
	astar.set_point_solid(c, solid)
	if solid == _base_solid.has(c):
		return
	if solid:
		_base_solid[c] = true
	else:
		_base_solid.erase(c)
	var d := 1 if solid else -1
	for o in _disk:
		var n := c + o
		if not in_bounds(n):
			continue
		var k: int = int(_wide_count.get(n, 0)) + d
		if k <= 0:
			_wide_count.erase(n)
			wide.set_point_solid(n, false)
		else:
			_wide_count[n] = k
			wide.set_point_solid(n, true)


## --------------------------------------------------------------- blockers ----

func _cells_rect(center: Vector3, sz: Vector2) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var a := to_cell(center - Vector3(sz.x * 0.5 - 0.01, 0, sz.y * 0.5 - 0.01))
	var b := to_cell(center + Vector3(sz.x * 0.5 - 0.01, 0, sz.y * 0.5 - 0.01))
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			out.append(Vector2i(x, y))
	return out


func _cells_circle(center: Vector3, r: float) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var a := to_cell(center - Vector3(r, 0, r))
	var b := to_cell(center + Vector3(r, 0, r))
	for y in range(a.y, b.y + 1):
		for x in range(a.x, b.x + 1):
			var w := to_world(Vector2i(x, y))
			if Vector2(w.x - center.x, w.z - center.z).length() <= r:
				out.append(Vector2i(x, y))
	if out.is_empty():
		out.append(to_cell(center))
	return out


func _add(cells: Array[Vector2i], delta: int) -> void:
	for c in cells:
		if not in_bounds(c):
			continue
		var n: int = _count.get(c, 0) + delta
		if n <= 0:
			_count.erase(c)
		else:
			_count[c] = n
		_set_base(c, n > 0 or _terrain_solid.has(c))


func block_rect(center: Vector3, sz: Vector2) -> void:
	_add(_cells_rect(center, sz), 1)


func unblock_rect(center: Vector3, sz: Vector2) -> void:
	_add(_cells_rect(center, sz), -1)


func block_circle(center: Vector3, r: float) -> void:
	_add(_cells_circle(center, r), 1)


func unblock_circle(center: Vector3, r: float) -> void:
	_add(_cells_circle(center, r), -1)


## ------------------------------------------------------------------ paths ----

## Nearest free cell to c (rings outward), or c itself if nothing is free nearby.
func nearest_free(c: Vector2i, max_r := 12, big := false) -> Vector2i:
	if is_free(c, big):
		return c
	var best := c
	var best_d := INF
	for r in range(1, max_r + 1):
		for y in range(c.y - r, c.y + r + 1):
			for x in range(c.x - r, c.x + r + 1):
				if absi(x - c.x) != r and absi(y - c.y) != r:
					continue
				var n := Vector2i(x, y)
				if is_free(n, big):
					var d := Vector2(n - c).length_squared()
					if d < best_d:
						best_d = d
						best = n
		if best_d < INF:
			return best
	return c


## Straight walkable line between two cells (every cell the segment crosses is free).
func line_free(a: Vector2i, b: Vector2i, big := false) -> bool:
	var d := Vector2(b - a)
	var steps := int(ceil(maxf(absf(d.x), absf(d.y)) * 2.0))
	for i in range(1, steps):
		var p := Vector2(a) + d * (float(i) / float(steps))
		# Check the cells either side of the line too, so units don't clip corners.
		for off in [Vector2(0.3, 0.3), Vector2(-0.3, -0.3), Vector2(0.3, -0.3), Vector2(-0.3, 0.3)]:
			if not is_free(Vector2i((p + off + Vector2(0.5, 0.5)).floor()), big):
				return false
	return true


## World waypoints from `from` to `to` (y = 0; callers set ground height). The goal is
## moved to the nearest free cell if it is blocked; empty if no route exists.
func find_path(from: Vector3, to: Vector3, big := false) -> PackedVector3Array:
	var out := PackedVector3Array()
	var g := wide if big else astar
	var a := nearest_free(to_cell(from), 12, big)
	var goal_cell := to_cell(to)
	var b := nearest_free(goal_cell, 12, big)
	if not is_free(a, big) or not is_free(b, big):
		return out
	var goal := Vector3(to.x, 0.0, to.z) if b == goal_cell else to_world(b)
	if line_free(a, b, big):
		out.append(goal)
		return out
	var ids := g.get_id_path(a, b, true)
	if ids.is_empty():
		return out
	if ids[ids.size() - 1] != b:
		# The goal is cut off (walled in): end at the closest reachable cell, never step
		# straight through to the goal.
		b = ids[ids.size() - 1]
		goal = to_world(b)
	# Line-of-sight smoothing: keep only the corners.
	var anchor := a
	var i := 1
	while i < ids.size():
		if not line_free(anchor, ids[i], big):
			anchor = ids[i - 1]
			out.append(to_world(anchor))
		i += 1
	out.append(goal)
	return out
