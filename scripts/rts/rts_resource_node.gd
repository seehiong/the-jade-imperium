extends StaticBody3D
class_name RTSResourceNode

signal depleted(node: RTSResourceNode)

@export var resource_type: String = "wood"
@export var display_name: String = "Forest"
@export var amount_remaining: int = 400
## Full amount (for "left / total" in the HUD); set when spawned or refilled.
var amount_max: int = 400
## Renewable nodes (farm fields) stay when empty and are refilled by their owner.
@export var renewable: bool = false
## Harvestable right now (a farm field is not while fallow or growing).
var harvestable: bool = true
## A farm field being re-seeded: gatherers work (animate) instead of waiting idle.
var seeding: bool = false
## Gatherer limit (0 = unlimited). Gatherers claim a slot each frame they work.
var max_gatherers: int = 0
var _claims: Dictionary = {}  # unit instance id -> frame claimed
## Work spots: each gatherer keeps its own spot (a farm quarter, a place in the ring round
## a tree or mine) so villagers coming back from a drop-off don't pile onto one point.
## spot_radius: ring radius for trees and mines; farms use their four quarters.
var spot_radius: float = 1.3
var _spots: Dictionary = {}  # unit instance id -> spot index
var _spot_drop: Dictionary = {}  # unit instance id -> drop-off building instance id
const RING_SPOTS := 12
## Optional check that a spot is standable (RTSGame sets it from the path grid), so a
## spot blocked by a neighbouring trunk is never handed out.
var spot_ok: Callable
## Active mining indicator: team currently harvesting this deposit + stake pennant.
var active_team: int = 0
var net_id: int = 0
var _cached_game: RTSGame = null
var _active_until_msec: int = 0
var _stake: Node3D
const ACTIVE_HOLD_MSEC := 10000


func is_actively_mined() -> bool:
	return active_team != 0 and Time.get_ticks_msec() <= _active_until_msec


func mining_team() -> int:
	return active_team if is_actively_mined() else 0


func _process(_delta: float) -> void:
	if _stake != null and not is_actively_mined():
		_stake.queue_free()
		_stake = null
		active_team = 0


func _mark_active_miner(unit: Node) -> void:
	if renewable:
		return  # Farms already carry their own corner sigil pennants.
	var u_team: int = int(unit.get("team")) if unit.get("team") != null else TeamColors.PLAYER
	_active_until_msec = Time.get_ticks_msec() + ACTIVE_HOLD_MSEC
	if active_team != u_team or _stake == null:
		active_team = u_team
		if _stake != null:
			_stake.queue_free()
		_stake = LevelBanners.resource_ring(maxf(spot_radius * 0.78, 0.72), u_team)
		add_child(_stake)


## A gatherer calls this each frame before working; false = no free slot (it waits).
func claim(unit: Node) -> bool:
	var f := Engine.get_physics_frames()
	for k in _claims.keys():
		if f - int(_claims[k]) > 2:
			_claims.erase(k)
	var id := unit.get_instance_id()
	if max_gatherers > 0 and not _claims.has(id) and _claims.size() >= max_gatherers:
		return false
	_claims[id] = f
	_mark_active_miner(unit)
	return true


func is_claimed_by(unit: Node) -> bool:
	return _claims.has(unit.get_instance_id()) and Engine.get_physics_frames() - int(_claims[unit.get_instance_id()]) <= 2


## World position where this unit works (assigned once per drop-off, kept until release()).
## When drop_off is supplied, prefers standable spots closest to drop_off's perimeter edge.
func work_spot(unit: Node, drop_off: Node = null) -> Vector3:
	var id := unit.get_instance_id()
	var drop_id: int = drop_off.get_instance_id() if (drop_off != null and is_instance_valid(drop_off)) else 0
	if _spots.has(id) and int(_spot_drop.get(id, 0)) != drop_id:
		_spots.erase(id)
		_spot_drop.erase(id)
	if not _spots.has(id):
		# Free spots whose holder is gone, dead, or now works elsewhere (killed, dismissed,
		# sent to build...): not every path out of gathering calls release().
		for k in _spots.keys():
			var o := instance_from_id(int(k))
			if o == null or not is_instance_valid(o) or o.get("dead") == true or o.get("_gather_target") != self:
				_spots.erase(k)
				_spot_drop.erase(k)
		var used := _spots.values()
		var n := 4 if renewable else RING_SPOTS
		var unit_pos := (unit as Node3D).global_position
		var b := drop_off as RTSBuilding
		var g: RTSGame = unit.call("_game") as RTSGame if (unit != null and unit.has_method("_game")) else null
		var pick := 0
		var best := INF
		var pick_any := -1
		var best_any := INF
		for k in n:
			var p := _spot_pos(k)
			if spot_ok.is_valid() and not spot_ok.call(p):
				continue
			var score: float
			if b != null and is_instance_valid(b):
				var edge_d: float = g.drop_off_edge_dist(b, p) if g != null else p.distance_to(b.global_position)
				score = edge_d + p.distance_to(unit_pos) * 0.02
			else:
				score = p.distance_to(unit_pos)
			if score < best_any:
				best_any = score
				pick_any = k
			if used.has(k):
				continue
			if score < best:
				best = score
				pick = k
		if best == INF:
			pick = pick_any if pick_any >= 0 else (_spots.size() % n)
		_spots[id] = pick
		_spot_drop[id] = drop_id
	return _spot_pos(int(_spots[id]))


func release(unit: Node) -> void:
	_spots.erase(unit.get_instance_id())
	_spot_drop.erase(unit.get_instance_id())
	_claims.erase(unit.get_instance_id())


func _spot_pos(k: int) -> Vector3:
	var p := global_position
	if renewable:
		# Farm: the centre of quarter k (2 x 2 tiles -> quarters 2 m wide).
		return p + Vector3(-1.0 if k % 2 == 0 else 1.0, 0.0, -1.0 if k < 2 else 1.0)
	var a := TAU * float(k) / float(RING_SPOTS) + 0.4
	return p + Vector3(cos(a), 0.0, sin(a)) * spot_radius


func gatherer_count() -> int:
	return _claims.size()


var felled: bool = false
## Trees drawn by a shared RTSModelBatch: which copy is ours, and its transform relative to
## this node (a real instance replaces the copy when the tree falls).
var batch: RTSModelBatch
var batch_index: int = -1
var model_transform: Transform3D
var _ring: SelectionRing
## Selected by the player: an ivory ring sized to the node (spot_radius ~ its footprint).
var is_selected: bool = false:
	set(value):
		is_selected = value
		if value and _ring == null:
			_ring = SelectionRing.create(maxf(spot_radius * 0.8, 0.55), SelectionRing.RESOURCE, 10)
			add_child(_ring)
		if _ring != null:
			_ring.visible = value


func gather(amount: int) -> int:
	if amount_remaining <= 0 or not harvestable:
		return 0
	if resource_type == "wood" and not felled:
		_fell()
	var taken := mini(amount, amount_remaining)
	amount_remaining -= taken
	if taken > 0:
		if _cached_game == null or not is_instance_valid(_cached_game):
			_cached_game = get_tree().get_first_node_in_group("rts_game") as RTSGame
		if _cached_game != null:
			_cached_game.mark_resource_dirty(self)
	if amount_remaining <= 0:
		depleted.emit(self)
		if not renewable:
			queue_free()
	return taken


## A tree's first chop fells it: the model topples over in a random direction and the
## villagers keep chopping the trunk on the ground until it is empty (then a stump is left).
func _fell() -> void:
	felled = true
	if batch != null:
		# Swap the batched copy for a real instance that can animate.
		batch.hide_instance(batch_index)
		var real := batch.scene.instantiate() as Node3D
		real.transform = model_transform
		add_child(real)
	var fall_yaw := 0.0
	var fall_scale := 1.0
	for c in get_children():
		if c is Node3D and not c is CollisionShape3D and not c is SelectionRing:
			var m := c as Node3D
			var s := m.scale
			m.rotation.y = randf() * TAU
			m.scale = s
			fall_yaw = m.rotation.y
			fall_scale = s.x
			var tw := create_tween()
			tw.tween_property(m, "rotation:x", deg_to_rad(86.0), 1.4).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
			tw.tween_property(m, "rotation:x", deg_to_rad(80.0), 0.12)
			tw.tween_property(m, "rotation:x", deg_to_rad(84.0), 0.18)
	_lay_collider(fall_yaw, fall_scale)


## The click target follows the felled trunk: a low box along the ground from the stump in
## the fall direction (the model tips about X, so its top lands along local +Z after the yaw),
## so the tree being chopped can still be selected to see what is left.
func _lay_collider(yaw: float, s: float) -> void:
	for c in get_children():
		if c is CollisionShape3D:
			var col := c as CollisionShape3D
			var length := 4.5 * s
			var box := BoxShape3D.new()
			box.size = Vector3(1.3 * s, 1.2, length)
			col.shape = box
			var dir := Basis(Vector3.UP, yaw) * Vector3(0, 0, 1)
			col.position = dir * (length * 0.5) + Vector3(0, 0.6, 0)
			col.rotation = Vector3(0, yaw, 0)
			return
