extends RefCounted
class_name WallPieces

## Picks the modular wall pieces for one wall tile from its wall neighbours.
## Pieces (assets/models/buildings/<settlement>, via GameData.building_file; origin at the tile
## centre, wall along +X):
##   wall_age<n>.glb       full segment, one whole tile along X (straight runs)
##   wall_half_age<n>.glb  half segment, tile centre to the +X tile edge
##   wall_post_age<n>.glb  post covering the joint at the tile centre
##   wall_gate_age<n>.glb  one-tile gate along X (rotate 0 or 90 degrees only)
## A straight tile (exactly E+W or N+S) is one full segment at 0 or 90 degrees. Any other tile
## is a post plus one half rotated toward each wall neighbour; a lone tile is just a post.
## Only 90-degree rotations.

const EAST := Vector2i(1, 0)
const NORTH := Vector2i(0, -1)  # map rows grow toward +Z, so north is -Z
const WEST := Vector2i(-1, 0)
const SOUTH := Vector2i(0, 1)

## Y rotation (degrees) that turns the +X half toward each neighbour (+90 turns +X to -Z).
const HALF_YAW := {EAST: 0.0, NORTH: 90.0, WEST: 180.0, SOUTH: 270.0}


## `is_wall` is a Callable(Vector2i) -> bool telling whether a tile holds wall (or a gate end).
## Returns [{"model": "wall_age3", "yaw": 90.0}, ...] for the tile at `cell`.
static func pieces_for(cell: Vector2i, is_wall: Callable, age: int) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var links: Array[Vector2i] = []
	for dir: Vector2i in HALF_YAW:
		if is_wall.call(cell + dir) and not _side_by_side(cell, dir, is_wall):
			links.append(dir)
	if links.size() == 2 and links[0] + links[1] == Vector2i.ZERO:
		out.append({"model": "wall_age%d" % age, "yaw": 0.0 if links[0].y == 0 else 90.0})
		return out
	for dir in links:
		out.append({"model": "wall_half_age%d" % age, "yaw": HALF_YAW[dir]})
	out.append({"model": "wall_post_age%d" % age, "yaw": 0.0})
	return out


## Opens (`amount` 1) or closes (0) a gate's two hinged leaves, `door_l` and `door_r`,
## which swing inward (toward +Z, the inside of the wall). Tween `amount` for the motion.
## Gate GLBs (seahill make_wall_kit.py) carry baked `open` / `close` clips: `amount` scrubs
## `open`, so the gate stops wherever the game leaves it. Older models: turn the leaves here.
const GATE_OPEN_DEG := 100.0

static func set_gate_open(gate: Node3D, amount: float) -> void:
	amount = clampf(amount, 0.0, 1.0)
	for n in gate.find_children("*", "AnimationPlayer", true, false):
		var ap := n as AnimationPlayer
		if ap.has_animation("open"):
			if ap.assigned_animation != "open":
				ap.play("open")
				ap.pause()
			ap.seek(ap.get_animation("open").length * amount, true)
			return
	var yaw := deg_to_rad(GATE_OPEN_DEG * amount)
	var left := gate.find_child("door_l", true, false) as Node3D
	var right := gate.find_child("door_r", true, false) as Node3D
	if left:
		left.rotation.y = -yaw
	if right:
		right.rotation.y = yaw


## Two walls lying side by side (a double-thick wall): this tile and its neighbour in `dir`
## each run straight across `dir` (walls on both sides along the other axis). They do not
## join, so parallel lines stay two clean walls; corners, T-junctions and crossings still do.
static func _side_by_side(cell: Vector2i, dir: Vector2i, is_wall: Callable) -> bool:
	var across := Vector2i(dir.y, dir.x)
	var n := cell + dir
	return is_wall.call(cell + across) and is_wall.call(cell - across) \
		and is_wall.call(n + across) and is_wall.call(n - across)


## One-tile gate at `cell`; `along_x` picks 0 or 90 degrees.
static func gate_for(along_x: bool, age: int) -> Dictionary:
	return {"model": "wall_gate_age%d" % age, "yaw": 0.0 if along_x else 90.0}
