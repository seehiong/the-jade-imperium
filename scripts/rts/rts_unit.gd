extends StaticBody3D
class_name RTSUnit

@export var unit_type: String = "infantry" # "infantry" or "cavalry"
@export var display_name: String = "Infantry"
@export var move_speed: float = 3.2
@export var turn_speed: float = 10.0

var is_selected: bool = false:
	set(value):
		var next := value and garrisoned == null
		var became := next and not is_selected
		is_selected = next
		if _ring != null:
			_ring.visible = next
			if became:
				_ring.pop_in()
		_update_bar()

## ---------------------------------------------------------------- combat ----
## Team (TeamColors.PLAYER = you; anything else is an enemy). Combat stats come from
## data/units.json "combat"; damage is resolved by RTSGame.deal_damage.
const NET_ACT_IDLE := 0
const NET_ACT_MOVE := 1
const NET_ACT_ATTACK := 2
const NET_ACT_BUILD := 3
const NET_ACT_GATHER_FOOD := 4
const NET_ACT_GATHER_WOOD := 5
const NET_ACT_GATHER_STONE := 6
const NET_ACT_GATHER_GOLD := 7
const NET_ACT_CARRY_FOOD := 8
const NET_ACT_CARRY_WOOD := 9
const NET_ACT_CARRY_STONE := 10
const NET_ACT_CARRY_GOLD := 11
const NET_ACT_GARRISON := 12
const NET_ACT_SCOUT := 13

var team: int = TeamColors.PLAYER
var net_id: int = 0
var _cached_game: RTSGame = null
var _net_swing_seq: int = 0
var _net_hit_seq: int = 0
var _net_has_snap: bool = false
var _net_target_pos: Vector3 = Vector3.ZERO
var _net_target_yaw: float = 0.0
var _net_activity: int = 0
var _net_garrisoned: bool = false
var _net_last_swing_bit: int = -1
var _net_last_hit_bit: int = -1
var hp: int = 50
var max_hp: int = 50
var combat: Dictionary = {}
## "aggressive": engage and chase anything in sight; "defensive": engage in sight, return
## to the guard spot afterwards; "hold": only hit what is in reach, never move.
var stance: String = "aggressive"
var attack_target: Node3D
var _attack_cd: float = 0.0
var _swing_t: float = -1.0   # >= 0 while a swing is under way (damage lands mid-swing)
var _attack_move := false
var _attack_move_dest := Vector3.ZERO
var _attack_ground_active := false
var _attack_ground_pos := Vector3.ZERO
var _guard_spot := Vector3.ZERO
var _auto_target := false     # picked by auto-engage (dropped if it leads us too far)
var _scan_t := 0.0
var _repath_t := 0.0
var _bar: HealthBar
const SCAN_EVERY := 0.4
## Fleeing villagers go back to their resource this long after the last hit.
const FLEE_PAUSE := 5.0
## Maximum horizontal distance (metres) from a drop-off footprint edge to bank resources without walking.
const DROP_REACH := 1.25
var _resume_node: RTSResourceNode
var _resume_t := 0.0

var _target_pos: Vector3 = Vector3.ZERO
var _is_moving: bool = false
var auto_scout: bool = false
var _scout_tick: float = 0.0
var _auto_build_tick: float = 0.0
var _gather_target: RTSResourceNode
var _build_target: RTSBuilding
var dead: bool = false
## Bell: a villager walks to a Town Center and hides inside it (garrisoned), or walks there first (_garrison_to).
var garrisoned: RTSBuilding = null
var _garrison_to: RTSBuilding = null
var _base_layer: int = 0
var _hide_origin: Vector3 = Vector3.ZERO   # where it stood when the bell rang
var _hide_gather: RTSResourceNode          # what it was gathering then, resumed on return
var tier: int = 1
## Villager work: task -> {"tool", "clip"} (data/units.json look.tasks) and the mainhand socket.
var tasks: Dictionary = {}
var hand_socket: BoneAttachment3D
var _task: String = ""
var _work_clip: String = "attack"
static var _tool_cache: Dictionary = {}
var _resource_mgr: ResourceManager
## Gathered resources are carried (up to carry_capacity) and walked to the nearest
## drop-off building (data/buildings.json "drop_off").
var carry_type: String = ""
var carry_amount: int = 0
var _carry_frac: float = 0.0
var _drop_target: RTSBuilding
var _last_gather_type: String = ""
var _last_gather_pos: Vector3
var _drop_retry: float = 0.0
var _path := PackedVector3Array()
var _path_i: int = 0
var _stuck_t: float = 0.0
var _stuck_anchor: Vector3 = Vector3.ZERO
## How far a villager looks for another node of the same resource when its node runs out.
const REGATHER_RADIUS := 14.0
var _ring: SelectionRing
var _rider_anim: AnimationPlayer
var _horse_anim: AnimationPlayer
var _idle_clip: String = "idle"
var _move_clip: String = "run"

## Ground speed (m/s) each locomotion clip covers at 1x, measured from foot travel in the
## troop_base / horse clips. Playback is scaled so the feet keep pace with move_speed.
const CLIP_GROUND_SPEED := {"run": 3.68, "walk": 1.25}
## horse (cavalry tier GLBs): "run" is a transverse gallop.
const HORSE_GROUND_SPEED := {"run": 4.8, "walk": 1.48}
## Playback rate limits, so a clip is never slowed to a crawl or sped up into a blur.
const MIN_CLIP_RATE := 0.6
const MAX_CLIP_RATE := 2.0


## move_clip: what the rider plays while moving ("run" on foot; cavalry keep "riding_idle").
func setup(p_type: String, p_name: String, p_speed: float, rider_anim: AnimationPlayer, horse_anim: AnimationPlayer, idle_clip: String, move_clip: String = "run") -> void:
	unit_type = p_type
	display_name = p_name
	move_speed = p_speed
	_rider_anim = rider_anim
	_horse_anim = horse_anim
	_idle_clip = idle_clip
	_move_clip = move_clip
	_target_pos = global_position
	_ensure_looping(_rider_anim, [_idle_clip, _move_clip])
	_ensure_looping(_horse_anim, ["idle", "walk", "run"])
	_build_selection_ring()
	_apply_xray()
	_play_idle()


## Yellow silhouette where a building or crop hides the unit (shared by every unit).
static var _xray_mat: ShaderMaterial


func _apply_xray() -> void:
	if _xray_mat == null:
		_xray_mat = ShaderMaterial.new()
		_xray_mat.shader = load("res://shaders/unit_xray.gdshader")
		_xray_mat.render_priority = -1  # every unit marks itself before any silhouette draws
		var hidden := ShaderMaterial.new()
		hidden.shader = load("res://shaders/unit_xray_hidden.gdshader")
		hidden.render_priority = 1
		_xray_mat.next_pass = hidden
	for m in _unit_meshes():
		m.material_overlay = _xray_mat


func _unit_meshes() -> Array[GeometryInstance3D]:
	var meshes: Array[GeometryInstance3D] = []
	var stack: Array[Node] = [self]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and n != _bar and not n is SelectionRing:
			meshes.append(n)
		for c in n.get_children():
			stack.append(c)
	return meshes


func _ensure_looping(ap: AnimationPlayer, clips: Array[String]) -> void:
	if ap == null:
		return
	for clip in clips:
		if ap.has_animation(clip):
			var anim := ap.get_animation(clip)
			if anim != null:
				anim.loop_mode = Animation.LOOP_LINEAR


func move_to(dest: Vector3) -> void:
	auto_scout = false
	_clear_combat()
	_release_spot()
	_gather_target = null
	_drop_target = null
	_build_target = null
	_target_pos = Vector3(dest.x, 0.0, dest.z)
	if _start_move():
		_play_walk()


## An idle villager takes a free Defense site within 14 m (one villager per site: a site
## someone is already assigned to is skipped, so a crowd never rushes one building). Host /
## single player only: on a LAN guest units are puppets of the host's state.
func _auto_build_nearby() -> void:
	var g := _game()
	if g == null or g.is_multiplayer_client():
		return
	var best: RTSBuilding = null
	var best_d := 14.0
	for b in g.get_buildings_for(team):
		if is_instance_valid(b) and b.constructing and not b.demolishing and b.data != null and b.data.category == "Defense" \
				and not _site_taken(g, b):
			var d := global_position.distance_to(b.global_position)
			if d <= best_d:
				best_d = d
				best = b
	if best != null:
		build(best)


func set_auto_scout(on: bool) -> void:
	auto_scout = on
	_scout_tick = 0.0
	if on:
		_clear_combat()
		_release_spot()
		_gather_target = null
		_drop_target = null
		_build_target = null
		_pick_auto_scout_target()
	else:
		stop_moving()


func _scout_move_to(dest: Vector3) -> void:
	_clear_combat()
	_target_pos = Vector3(dest.x, 0.0, dest.z)
	if _start_move():
		_play_walk()


func _pick_auto_scout_target() -> void:
	var g := _game()
	if g == null:
		auto_scout = false
		return
	if g.is_multiplayer_match() and not g.is_multiplayer_host():
		return
	var dest: Variant = g.pick_scout_waypoint(self)
	if dest == null:
		return
	_scout_move_to(dest as Vector3)


func gather_from(node: RTSResourceNode, res_mgr: ResourceManager) -> void:
	if unit_type != "villager" or node == null:
		return
	_clear_combat()
	if _gather_target != node:
		_release_spot()
	_build_target = null
	_drop_target = null
	_gather_target = node
	if not node.renewable and not node.depleted.is_connected(_on_target_depleted):
		node.depleted.connect(_on_target_depleted)
	_last_gather_type = node.resource_type
	_last_gather_pos = node.global_position
	if carry_type != node.resource_type:
		carry_amount = 0  # switching resource drops what was carried (as in classic RTS)
		_carry_frac = 0.0
	carry_type = node.resource_type
	set_task(node.resource_type)
	_resource_mgr = res_mgr
	var spot := _gather_work_spot(node)
	_target_pos = Vector3(spot.x, 0.0, spot.z)
	if _start_move():
		_play_walk()


## Idle = not walking and not actually working. A villager waiting at a farm field that is
## fallow / growing (not being seeded) or that has no free farmer slot counts as idle, so
## "Next idle Villager" finds it.
func is_idle() -> bool:
	var g_idle := _game()
	if g_idle != null and g_idle.is_multiplayer_client():
		return not dead and not _net_garrisoned and _net_activity == NET_ACT_IDLE
	if is_hiding() or auto_scout:
		return false
	if _target_alive(attack_target):
		return false
	if _is_moving:
		return false
	if _build_target != null and is_instance_valid(_build_target) and _build_target.constructing:
		return false
	if _gather_target != null and is_instance_valid(_gather_target):
		var g := _gather_target
		if g.seeding:
			return false
		if carry_amount >= carry_capacity():
			return true  # full load and nowhere to drop it
		if g.is_claimed_by(self) and ((g.harvestable and g.amount_remaining > 0) or g.resource_type == "food"):
			return false
	return true


const NEXT_SITE_RADIUS := 12.0


## Nearest of our unfinished building sites within NEXT_SITE_RADIUS of this villager,
## preferring the kind just finished (the next wall section before a house next door).
func _next_site(done: RTSBuilding) -> RTSBuilding:
	var g := _game()
	if g == null:
		return null
	var best: RTSBuilding = null
	var best_score := INF
	for b in g.get_buildings_for(team):
		if not b.constructing or b.demolishing or _site_taken(g, b):
			continue
		var d := b.global_position.distance_to(global_position)
		if d > NEXT_SITE_RADIUS:
			continue
		var score := d + (0.0 if done != null and b.data.id == done.data.id else NEXT_SITE_RADIUS)
		if score < best_score:
			best_score = score
			best = b
	return best


## A site some other villager is already building or walking to. Villagers picking work by
## themselves (idle near a defence site, or moving on after finishing one) take free sites
## only, one each; a player's order can still put any number on one site.
func _site_taken(g: RTSGame, b: RTSBuilding) -> bool:
	for u in g.units_for(team):
		if u != self and is_instance_valid(u) and not u.dead and u._build_target == b:
			return true
	return false


## Walk to a building site and build it (villagers only).
func build(b: RTSBuilding) -> void:
	if unit_type != "villager" or b == null:
		return
	_release_spot()
	_gather_target = null
	_drop_target = null
	_build_target = b
	set_task("build")
	var to := global_position - b.global_position
	to.y = 0.0
	var reach := float(maxi(b.data.footprint.x, b.data.footprint.y)) + 0.4
	_target_pos = b.global_position + (to.normalized() if to.length() > 0.01 else Vector3.BACK) * reach
	_target_pos.y = 0.0
	if _start_move():
		_play_walk()


## What the unit is doing, for the HUD.
func task_text() -> String:
	var g_txt := _game()
	if g_txt != null and g_txt.is_multiplayer_client():
		match _net_activity:
			NET_ACT_SCOUT: return "Auto-Scouting"
			NET_ACT_ATTACK: return "Attacking"
			NET_ACT_BUILD: return "Building"
			NET_ACT_GATHER_FOOD: return "Gathering Food"
			NET_ACT_GATHER_WOOD: return "Gathering Wood"
			NET_ACT_GATHER_STONE: return "Gathering Stone"
			NET_ACT_GATHER_GOLD: return "Gathering Gold"
			NET_ACT_CARRY_FOOD: return "Carrying Food"
			NET_ACT_CARRY_WOOD: return "Carrying Wood"
			NET_ACT_CARRY_STONE: return "Carrying Stone"
			NET_ACT_CARRY_GOLD: return "Carrying Gold"
			NET_ACT_MOVE: return "Moving"
			NET_ACT_GARRISON: return "Sheltering"
		return "Idle"
	if auto_scout:
		return "Auto-Scouting"
	if _target_alive(attack_target):
		return "Attacking the %s" % (attack_target as RTSUnit).display_name if attack_target is RTSUnit else "Attacking the %s" % (attack_target as RTSBuilding).data.display_name
	if _drop_target != null and is_instance_valid(_drop_target):
		return "Carrying %d %s to the %s" % [carry_amount, carry_type.capitalize(), _drop_target.data.display_name]
	if _is_moving:
		return "Moving"
	if _build_target != null and is_instance_valid(_build_target) and _build_target.constructing:
		return "Building %s" % _build_target.data.display_name
	if _gather_target != null and is_instance_valid(_gather_target):
		var g := _gather_target
		if g.seeding:
			return "Seeding the field"
		if not is_idle():
			return "Gathering %s" % g.resource_type.capitalize()
		return "Waiting at %s" % g.display_name
	return "Idle"


## Death: stop everything, drop collision, topple sideways and sink into the ground, then free.
func die() -> void:
	dead = true
	Sfx.at("death", global_position, -3.0)
	_clear_combat()
	if _bar != null:
		_bar.visible = false
	_release_spot()
	_gather_target = null
	_drop_target = null
	_build_target = null
	_is_moving = false
	is_selected = false
	collision_layer = 0
	set_physics_process(false)
	# Death: the "die" clip (from the Seahill species suite: falls onto its back and holds)
	# and, for cavalry, the horse's own "die". Then the body sinks and is freed.
	var clip_played := false
	if _rider_anim != null and _rider_anim.has_animation("die"):
		_rider_anim.play("die")
		clip_played = true
	elif _rider_anim != null:
		_rider_anim.pause()
	var mounted := _horse_anim != null
	if mounted:
		if _horse_anim.has_animation("die"):
			_horse_anim.play("die")
		else:
			_horse_anim.pause()
	var tw := create_tween()
	if not mounted and not clip_played:
		# No clip on this rig: topple sideways instead.
		var side := 1.0 if randf() < 0.5 else -1.0
		tw.tween_property(self, "rotation:z", side * PI * 0.5, 0.5).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_interval(3.0)
	tw.tween_property(self, "position:y", position.y - 1.4, 1.5)
	tw.tween_callback(queue_free)


## ---------------------------------------------------------------- bell ----

func is_hiding() -> bool:
	var g_h := _game()
	if g_h != null and g_h.is_multiplayer_client():
		return _net_garrisoned
	return garrisoned != null or _garrison_to != null


## Walk to the edge of this Town Center and go inside on arrival.
func start_hide(b: RTSBuilding) -> void:
	var g := _game()
	if g == null:
		return
	_hide_origin = global_position
	_hide_gather = _gather_target if (_gather_target != null and is_instance_valid(_gather_target)) else null
	_garrison_to = b
	var angle := atan2(global_position.z - b.global_position.z, global_position.x - b.global_position.x)
	move_to(g.garrison_point(b, angle))


func cancel_hide() -> void:
	_garrison_to = null
	stop_moving()


## "Return to work" before reaching the Town Center: stop heading in and go back to the
## resource being gathered when the bell rang (a bare cancel_hide left them standing idle).
func abort_hide() -> void:
	var node := _hide_gather
	_hide_gather = null
	cancel_hide()
	var g := _game()
	if node != null and is_instance_valid(node) and (node.renewable or node.amount_remaining > 0) and g != null:
		gather_from(node, g.res_mgr_for(team))


func _hide_tick() -> void:
	var b := _garrison_to
	if b == null or not is_instance_valid(b) or b.demolishing or b.constructing:
		cancel_hide()
		return
	var g := _game()
	var half := g.garrison_half(b) if g != null else 3.0
	var d := Vector2(global_position.x - b.global_position.x, global_position.z - b.global_position.z).length()
	if d <= half + 2.5:
		var g2 := _game()
		if g2 != null and b.data.id != "TC" and b.sheltered >= g2.garrison_capacity(b):
			cancel_hide()  # filled up while we walked here
			return
		enter(b)
	elif not _is_moving:
		cancel_hide()  # no route in: stand where we are


func enter(b: RTSBuilding) -> void:
	_garrison_to = null
	_clear_combat()
	_clear_tasks()
	_is_moving = false
	is_selected = false
	garrisoned = b
	global_position = b.global_position
	b.shelter_changed(1)
	_base_layer = collision_layer
	collision_layer = 0
	if _bar != null:
		_bar.visible = false
	visible = false


## Back out of the Town Center to where it stood, and back to its gathering if that node still has work.
func leave_home() -> void:
	var pos := _hide_origin
	var node := _hide_gather
	_hide_gather = null
	leave(pos)
	var g := _game()
	if node != null and is_instance_valid(node) and (node.renewable or node.amount_remaining > 0) and g != null:
		gather_from(node, g.res_mgr_for(team))


## Come out of a Town Center at pos.
func leave(pos: Vector3) -> void:
	if garrisoned != null and is_instance_valid(garrisoned):
		garrisoned.shelter_changed(-1)
	garrisoned = null
	var g := _game()
	global_position = Vector3(pos.x, g.unit_ground_height(pos) if g != null else pos.y, pos.z)
	_target_pos = global_position
	_path = PackedVector3Array()
	collision_layer = _base_layer
	visible = true
	_update_bar()
	_play_idle()


func stop_moving() -> void:
	auto_scout = false
	_clear_combat()
	_release_spot()
	_gather_target = null
	_drop_target = null
	_is_moving = false
	_target_pos = global_position
	_play_idle()


func _physics_process(delta: float) -> void:
	var g_phys := _game()
	if g_phys != null and g_phys.is_multiplayer_client():
		_client_net_tick(delta, g_phys)
		return
	if garrisoned != null:
		return  # hidden inside a Town Center
	if unit_type == "siege":
		_roll_wheels()
	_avoid(delta)
	if _garrison_to != null:
		_hide_tick()  # may enter the Town Center; otherwise carry on below, which walks us there
		if garrisoned != null:
			return
	_heal_tick(delta)
	if unit_type == "villager" and not dead and is_idle():
		_auto_build_tick += delta
		if _auto_build_tick >= 0.8:
			_auto_build_tick = 0.0
			_auto_build_nearby()
	if _combat_tick(delta):
		return
	if auto_scout and not dead:
		_scout_tick += delta
		if not _is_moving and _scout_tick >= 0.25:
			_scout_tick = 0.0
			_pick_auto_scout_target()
		elif _is_moving and _scout_tick >= 0.65:
			_scout_tick = 0.0
			var g_sc := _game()
			if g_sc != null and g_sc.is_scout_threat_ahead(self):
				_pick_auto_scout_target()
	if _drop_target != null and (not is_instance_valid(_drop_target) or _drop_target.demolishing):
		_drop_target = null
		_go_drop()  # the drop-off went away: try the next nearest
	if _gather_target != null and not is_instance_valid(_gather_target):
		# The node ran out: bank what we carry, then move on to the nearest same resource.
		_gather_target = null
		if carry_amount > 0 and _drop_target == null:
			_go_drop()
		elif _drop_target == null and not _regather():
			_is_moving = false
			_play_idle()
		return

	if _is_moving:
		if is_instance_valid(attack_target) and _in_reach(attack_target):
			_is_moving = false  # close enough to strike: the combat tick takes over
			_stuck_t = 0.0
			return
		if is_instance_valid(_drop_target) and g_phys != null and g_phys.drop_off_edge_dist(_drop_target, global_position) <= DROP_REACH:
			_is_moving = false
			_stuck_t = 0.0
			_deposit()
			return
		var stop_dist := 0.25 if _drop_target != null else 0.12
		var final := _path_i >= _path.size() - 1
		var aim := _target_pos if final else _path[_path_i]
		var to_target := aim - global_position
		to_target.y = 0.0
		var dist := to_target.length()
		if not final and dist <= 0.3:
			_path_i += 1  # corner reached: head for the next waypoint
			_stuck_t = 0.0
			_stuck_anchor = global_position
			return
		_stuck_t += delta
		if _stuck_t >= 0.65:
			var moved_d := Vector2(global_position.x - _stuck_anchor.x, global_position.z - _stuck_anchor.z).length()
			if moved_d >= 0.30:
				_stuck_anchor = global_position
				_stuck_t = 0.0
			elif is_instance_valid(attack_target) and attack_target is RTSBuilding:
				_approach_turn = (_approach_turn + 1) % 6
				_repath_t = 0.0
				_stuck_t = 0.0
				_stuck_anchor = global_position
			elif final and dist <= 2.4 and attack_target == null and _build_target == null and _gather_target == null and _drop_target == null:
				_is_moving = false
				_stuck_t = 0.0
				_play_idle()
				return
			elif final and _build_target != null and is_instance_valid(_build_target) and dist <= 2.2:
				# Already right beside the construction site (e.g. nudged by a rock or peer): start building.
				_is_moving = false
				_stuck_t = 0.0
				return
			elif _stuck_t >= 1.8:
				_stuck_t = 0.0
				_stuck_anchor = global_position
				if attack_target == null and _build_target == null and _gather_target == null and _drop_target == null:
					_is_moving = false
					_play_idle()
					return
				_repath_t = 0.0
		if final and dist <= stop_dist:
			if _drop_target == null:
				global_position.x = _target_pos.x
				global_position.z = _target_pos.z
				var ga := _game()
				if ga != null and ga.terrain != null:
					global_position.y = ga.unit_ground_height(global_position)  # the snap moved it
			_is_moving = false
			_stuck_t = 0.0
			_play_idle()
		else:
			var dir := to_target / dist
			var target_yaw := atan2(dir.x, dir.z)
			rotation.y = lerp_angle(rotation.y, target_yaw, minf(1.0, turn_speed * delta))
			var step := minf(dist, move_speed * delta)
			global_position += dir * step
			var g := _game()
			if g != null and g.terrain != null:
				global_position.y = g.unit_ground_height(global_position)  # follow slopes, feet never sink
		return

	if _drop_target != null:
		_deposit()
		return

	if carry_amount >= carry_capacity() and _gather_target != null:
		_drop_retry -= delta
		_play_idle()
		if _drop_retry <= 0.0:
			_drop_retry = 1.0
			_go_drop()  # waiting for a drop-off to exist
		return

	if _build_target != null:
		if not is_instance_valid(_build_target) or not _build_target.constructing:
			var done := _build_target if is_instance_valid(_build_target) else null
			_build_target = null
			# Finished (not destroyed): carry on with the next unbuilt site nearby, e.g. the
			# next section of a wall line. A farm's builders start farming it instead.
			var nxt := _next_site(done)
			if nxt != null and _gather_target == null:
				build(nxt)
			else:
				_play_idle()
			return
		_build_target.register_work(self)
		var to_b := _build_target.global_position - global_position
		rotation.y = lerp_angle(rotation.y, atan2(to_b.x, to_b.z), minf(1.0, turn_speed * delta))
		_play_work()
		return

	if _gather_target != null and _resource_mgr == null:
		var g_rm := _game()
		if g_rm != null:
			_resource_mgr = g_rm.res_mgr_for(team)
	if _gather_target != null and _resource_mgr != null:
		if not _gather_target.claim(self):
			_play_idle()  # field full (max farmers): wait
			return
		if not _gather_target.harvestable:
			if carry_amount > 0 and _drop_target == null and _go_drop():
				return  # the field emptied: bank the partial load first, then come back
			# Work only while the field is being seeded; fallow or growing -> wait idle.
			if _gather_target.seeding:
				set_task("build")  # seeding: mallet and build clip
				_play_work()
			else:
				_play_idle()
			return
		set_task(_gather_target.resource_type)
		_play_work()
		if not _gather_target.renewable:
			var to_n := _gather_target.global_position - global_position
			rotation.y = lerp_angle(rotation.y, atan2(to_n.x, to_n.z), minf(1.0, turn_speed * delta))
		# Every resource is carried (farm food too) and walked to the nearest drop-off.
		_carry_frac += delta * gather_rate(_gather_target.resource_type) * _resource_mgr.gather_mult(_gather_target.resource_type)
		var want := mini(int(_carry_frac), carry_capacity() - carry_amount)
		if want > 0:
			_carry_frac -= want
			carry_type = _gather_target.resource_type
			_last_gather_pos = _gather_target.global_position
			var gt := _gather_target.resource_type
			if gt == "wood":
				Sfx.at("chop", global_position, -6.0)
			elif gt == "gold" or gt == "stone":
				Sfx.at("mine", global_position, -6.0)
			carry_amount += _gather_target.gather(want)  # may deplete -> _on_target_depleted
			if _gather_target != null and _drop_target == null and carry_amount >= carry_capacity():
				_go_drop()


## Base units per second for a resource (data/buildings.json "gather_rate"); techs multiply it.
static func gather_rate(res_type: String) -> float:
	return float(GameData.buildings_file().get("gather_rate", {}).get(res_type, 1.5))


static func carry_capacity() -> int:
	return int(GameData.buildings_file().get("carry_capacity", 10))


func _game() -> RTSGame:
	if _cached_game == null or not is_instance_valid(_cached_game):
		_cached_game = get_tree().get_first_node_in_group("rts_game") as RTSGame
	return _cached_game


## Pick a work spot on `node` biased toward its nearest drop-off for this villager.
func _gather_work_spot(node: RTSResourceNode) -> Vector3:
	var g := _game()
	var drop := g.nearest_drop_off(node.resource_type, node.global_position, team) if g != null else null
	return node.work_spot(self, drop)


## Walk to the nearest perimeter edge of the drop-off for what we carry (or bank immediately if within DROP_REACH).
func _go_drop() -> bool:
	var g := _game()
	var b := g.nearest_drop_off(carry_type, global_position, team) if g != null else null
	if b == null:
		return false
	if g != null and g.drop_off_edge_dist(b, global_position) <= DROP_REACH:
		_deposit()
		return true
	_drop_target = b
	_target_pos = g.drop_off_edge_point(b, global_position, 0.45) if g != null else b.global_position
	_target_pos.y = 0.0
	if _start_move():
		_play_walk()
	return true


## At the drop-off: bank the load, then head back to the node (or the nearest like it).
func _deposit() -> void:
	if _resource_mgr != null and carry_amount > 0:
		_resource_mgr.add_resource(carry_type, carry_amount)
	carry_amount = 0
	_drop_target = null
	if _gather_target != null and is_instance_valid(_gather_target):
		var spot := _gather_work_spot(_gather_target)
		_target_pos = Vector3(spot.x, 0.0, spot.z)
		if _start_move():
			_play_walk()
	elif not _regather():
		_play_idle()


## Our node was emptied (by us or others): bank any load, else move on to the nearest like it.
func _on_target_depleted(n: RTSResourceNode) -> void:
	if n != _gather_target or dead:
		return
	_gather_target = null
	if _drop_target != null:
		return  # already walking to the drop-off; _deposit() regathers afterwards
	if carry_amount > 0 and _go_drop():
		return
	if not _regather():
		_is_moving = false
		_play_idle()


## Find another node of the last gathered resource near where we worked and walk to it.
func _regather() -> bool:
	var g := _game()
	if g == null or _last_gather_type == "":
		return false
	var n := g.nearest_resource(_last_gather_type, _last_gather_pos, REGATHER_RADIUS)
	if n == null:
		return false
	gather_from(n, _resource_mgr)
	return true


## Path to _target_pos round buildings, trees, mines and impassable terrain (RTSPathGrid).
func _start_move() -> bool:
	_path_i = 0
	var g := _game()
	_path = g.find_path(global_position, _target_pos, team, unit_type == "siege") if g != null else PackedVector3Array([_target_pos])
	if _path.is_empty():
		# No route (walled in or the goal is cut off): give up instead of walking through.
		_path = PackedVector3Array([Vector3(global_position.x, 0.0, global_position.z)])
	_target_pos = _path[_path.size() - 1]
	var flat_dist := Vector2(_target_pos.x - global_position.x, _target_pos.z - global_position.z).length()
	if _path.size() <= 1 and flat_dist <= 0.25:
		_is_moving = false
		_play_idle()
		return false
	_is_moving = true
	_stuck_t = 0.0
	_stuck_anchor = global_position
	return true


## Units are solid to each other, as in AoE. Every living unit, every frame (walking, idle or
## fighting), is pushed out of any unit closer than AVOID_R. Walking units hold their ground
## a little (they are on an errand), idle ones give way, and a pair walking towards each other
## also sidesteps, so crossing traffic flows round rather than through. Never pushes into a
## blocked cell.
const AVOID_R := 0.75
const AVOID_PUSH := 0.6   # max metres per second, times move_speed


func _avoid(delta: float) -> void:
	if dead:
		return
	var g := _game()
	if g == null:
		return
	var push := Vector3.ZERO
	for o: RTSUnit in g.nearby_units(global_position, AVOID_R + 0.5):
		if o == self or not is_instance_valid(o) or o.dead or o.garrisoned != null:
			continue
		var d := global_position - o.global_position
		d.y = 0.0
		var l := d.length()
		if l >= AVOID_R:
			continue
		if l < 0.001:
			# Exactly on top of each other: split by a direction unique to this pair.
			var pair_id := (net_id ^ o.net_id) if (net_id > 0 and o.net_id > 0) else (get_instance_id() ^ o.get_instance_id())
			var ang := float(posmod(pair_id, 360)) * PI / 180.0
			d = Vector3(cos(ang), 0.0, sin(ang))
			l = 0.001
		var w := (AVOID_R - l) / AVOID_R
		# Yield to a unit that is standing still; a walking unit holds its course.
		if not o._is_moving and _is_moving:
			w *= 0.5
		elif o._is_moving and not _is_moving:
			w *= 1.4
		push += d / l * w
		# Head-on or crossing traffic: sidestep to the right of the other unit's heading.
		if _is_moving and o._is_moving:
			var mine := (_target_pos - global_position)
			var theirs := (o._target_pos - o.global_position)
			mine.y = 0.0
			theirs.y = 0.0
			if mine.length() > 0.01 and theirs.length() > 0.01 and mine.normalized().dot(theirs.normalized()) < -0.2:
				push += Vector3(-theirs.z, 0.0, theirs.x).normalized() * w * 0.6
	if push == Vector3.ZERO:
		return
	var speed := AVOID_PUSH * maxf(move_speed, 1.0)
	var step := push.limit_length(1.0) * speed * delta
	var next := global_position + step
	if g.path_grid == null or g.path_grid.is_free(g.path_grid.to_cell(next)):
		global_position = next


## Our node is going away (a demolished / destroyed farm): stop working it now. A load in
## hand is banked first; otherwise stand idle.
func abandon_gather() -> void:
	_release_spot()
	_gather_target = null
	if carry_amount > 0 and _drop_target == null and _go_drop():
		return
	if _drop_target == null:
		_is_moving = false
		_play_idle()


func _release_spot() -> void:
	if _gather_target != null and is_instance_valid(_gather_target):
		_gather_target.release(self)


## Stats and the health bar, from data/units.json (called by RTSGame after setup).
func init_combat(p_team: int) -> void:
	team = p_team
	var u := GameData.unit(unit_type, RTSGame.team_settlement(p_team))
	combat = u.get("combat", {})
	max_hp = int(u.get("hp", 50))
	hp = max_hp
	_base_combat = combat.duplicate(true)
	_base_hp = max_hp
	_base_speed = move_speed
	var h := 2.9 if is_mounted() else (3.4 if unit_type == "siege" else 2.15)
	_bar = HealthBar.create(1.2 if is_mounted() else 0.9, h, TeamColors.is_enemy(team))
	add_child(_bar)
	if TeamColors.is_enemy(team) and _ring != null:
		_ring.queue_free()
		_ring = SelectionRing.create(0.95 if is_mounted() else 0.5, TeamColors.ENEMY_UI, 10, 0.05, true)
		add_child(_ring)


## Per-tier stats (data/units.json "tier_combat"; siege engines differ a lot by tier).
func apply_tier_combat(t: int) -> void:
	var tc: Dictionary = my_data().get("tier_combat", {}).get(str(t), {})
	if tc.is_empty():
		return
	for key in tc.keys():
		if key == "hp":
			max_hp = int(tc["hp"])
			hp = max_hp
			_base_hp = max_hp
		else:
			combat[key] = tc[key]
	_base_combat = combat.duplicate(true)
	_update_bar()


var _base_combat: Dictionary = {}
var _base_hp: int = 0
var _base_speed: float = 0.0


## Re-derive stats from the unit's base data plus finished research (unit_stat, unit_bonus).
## Damage already taken is kept: a +20 HP upgrade heals by 20, it does not refill.
func apply_research(rm: ResourceManager) -> void:
	if rm == null or dead or _base_hp <= 0:
		return
	var mods := rm.stat_mods(unit_type)
	var f := func(st: String, base: float) -> float:
		var m: Array = mods.get(st, [0.0, 1.0])
		return (base + float(m[0])) * float(m[1])
	var c := _base_combat.duplicate(true)
	if not c.is_empty():
		c["attack"] = f.call("attack", float(c.get("attack", 1)))
		c["sight"] = f.call("sight", float(c.get("sight", 8)))
		if c.has("range"):
			c["range"] = f.call("range", float(c.get("range", 1.0)))
		var arm: Dictionary = c.get("armor", {})
		arm["melee"] = f.call("melee_armor", float(arm.get("melee", 0)))
		arm["pierce"] = f.call("pierce_armor", float(arm.get("pierce", 0)))
		c["armor"] = arm
		c["attack_time"] = float(c.get("attack_time", 1.5)) / maxf(f.call("attack_speed", 1.0), 0.1)
		var bonus: Dictionary = c.get("bonus", {})
		for vs in ["villager", "infantry", "cavalry", "ranged", "recon", "economy"]:
			var bm := rm.bonus_mult(unit_type, vs)
			if bm != 1.0:
				bonus[vs] = float(bonus.get(vs, 1.0)) * bm
		c["bonus"] = bonus
		combat = c
	move_speed = f.call("move_speed", _base_speed)
	var new_max := maxi(1, roundi(f.call("hp", float(_base_hp))))
	hp = clampi(hp + new_max - max_hp, 1, new_max)
	max_hp = new_max
	if _bar != null:
		_update_bar()


## This unit's data for its own settlement (look and settlement_stats applied).
func my_data() -> Dictionary:
	return GameData.unit(unit_type, RTSGame.team_settlement(team))


## Rides a horse: cavalry everywhere, and any kind whose settlement look is mounted (the
## Steppe horse archer). Sizes the health bar, rings and body radius like cavalry.
func is_mounted() -> bool:
	return unit_type == "cavalry" or bool(my_data().get("look", {}).get("mounted_model", false))


func is_military() -> bool:
	return unit_type != "villager" and unit_type != "scout"


func sight() -> float:
	return float(combat.get("sight", 8.0))


func can_attack_ground() -> bool:
	return unit_type == "siege" and float(combat.get("splash_radius", 0.0)) > 0.0 and float(combat.get("range", 1.0)) >= 4.0


## Order: attack this unit or building.
func attack(target: Node3D) -> void:
	if target == null or target == self:
		return
	_clear_tasks()
	_attack_ground_active = false
	attack_target = target
	_auto_target = false
	_attack_move = false
	_guard_spot = global_position
	_repath_t = 0.0


## Order: bombard a target ground location with splash damage (ranged siege engines).
func attack_ground(pos: Vector3) -> void:
	if not can_attack_ground():
		attack_move(pos)
		return
	_clear_tasks()
	_clear_combat()
	_attack_ground_active = true
	_attack_ground_pos = Vector3(pos.x, 0.0, pos.z)
	_guard_spot = global_position
	_repath_t = 0.0


## Order: walk to dest, fighting anything met on the way (A + click).
func attack_move(dest: Vector3) -> void:
	move_to(dest)
	_attack_move = true
	_attack_move_dest = dest


func _clear_tasks() -> void:
	_release_spot()
	_gather_target = null
	_drop_target = null
	_build_target = null


func _clear_combat() -> void:
	attack_target = null
	_attack_move = false
	_attack_ground_active = false
	_auto_target = false
	_swing_t = -1.0


var last_attacker: Node3D = null


## Taking a hit: lose HP, flash, show the bar; fight back (soldiers) or run (villagers).
func take_damage(amount: int, attacker: Node3D) -> void:
	if dead:
		return
	if attacker != null and is_instance_valid(attacker):
		last_attacker = attacker
		var g := _game()
		if g != null and amount > 0:
			g.notify_attacked(team, global_position, attacker)
	hp = maxi(0, hp - amount)
	if amount > 0 and hp > 0:
		_net_hit_seq += 1
	_update_bar()
	_flash()
	if hp > 0:
		_play_hit()
	if hp <= 0:
		var g := _game()
		if g != null:
			g.on_unit_killed(self)
		return
	if attacker == null or not is_instance_valid(attacker):
		return
	if attack_target != null and not is_instance_valid(attack_target):
		attack_target = null
	if raid_goal != null and not is_instance_valid(raid_goal):
		raid_goal = null
	if bool(combat.get("flees", false)):
		if attack_target == null:
			var away := (global_position - attacker.global_position)
			away.y = 0.0
			var dest := global_position + away.normalized() * 6.0
			if _gather_target != null and is_instance_valid(_gather_target):
				_resume_node = _gather_target
			_release_spot()
			_gather_target = null
			_drop_target = null
			_resume_t = FLEE_PAUSE
			_target_pos = Vector3(dest.x, 0.0, dest.z)
			if _start_move():
				_play_walk()
	elif stance != "hold" and not _attack_ground_active and attacker is RTSUnit and (not is_instance_valid(attack_target) or attack_target is RTSBuilding):
		# Hit by a unit while busy with a building: fight the unit, then return to the building.
		_retarget(attacker)
	elif stance != "hold" and not _attack_ground_active and attacker is RTSBuilding and is_military() and attacker != attack_target \
			and (not is_instance_valid(attack_target) or not _is_moving or _cut_off_from(attack_target)) \
			and raid_goal == null:  # raiders leave towers to the raid director (Town Center first)
		# Shot by a tower and not busy with a reachable fight: go and take the tower down
		# (through the wall if one is in the way) instead of standing in its fire.
		_resume_attack = attack_target if (is_instance_valid(attack_target) and attack_target is RTSUnit) else null
		attack_target = attacker
		_auto_target = false


func _update_bar() -> void:
	if _bar == null:
		return
	_bar.set_value(hp, max_hp)
	_bar.visible = not dead and (hp < max_hp or is_selected)


var _flash_mat: StandardMaterial3D


func _flash() -> void:
	if _flash_mat == null:
		_flash_mat = StandardMaterial3D.new()
		_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_flash_mat.albedo_color = Color(1, 0.9, 0.8, 0.0)
	var meshes := _unit_meshes()
	for m in meshes:
		m.material_overlay = _flash_mat
	var tw := create_tween()
	tw.tween_method(func(a: float) -> void: _flash_mat.albedo_color.a = a, 0.55, 0.0, 0.18)
	tw.tween_callback(func() -> void:
		for m in meshes:
			if is_instance_valid(m):
				m.material_overlay = _xray_mat)


## Switch to a unit that is fighting us; a building order is remembered and resumed after.
func _retarget(unit: Node3D) -> void:
	if is_instance_valid(attack_target) and attack_target is RTSBuilding and not _auto_target and not _breaching:
		_resume_attack = attack_target
	attack_target = unit
	_auto_target = true
	_guard_spot = global_position


var _resume_attack: Node3D
var _breaching := false
## Raider (RTSRaids): the Town Center its wave is after. Raiders ignore towers and units they
## cannot reach without breaking a wall; the raid director picks the breach for the wave.
var raid_goal: Node3D = null
var _approach_target: Node3D = null  # building being walked up to, and how many sides tried
var _approach_turn := 0
var _approach_base := 0.0  # attacking a wall / gate to reach _resume_attack behind it


## True when the path to `t` ends well short of it (a wall in between).
func _cut_off_from(t: Variant) -> bool:
	if t == null or not is_instance_valid(t):
		return false
	var g := _game()
	if g == null:
		return false
	var p := g.find_path(global_position, t.global_position, team, unit_type == "siege")
	return p.is_empty() or Vector2(p[p.size() - 1].x - t.global_position.x, p[p.size() - 1].z - t.global_position.z).length() > 2.0


func _target_alive(t: Variant) -> bool:
	if t == null or not is_instance_valid(t):
		return false
	if t is RTSUnit:
		return not (t as RTSUnit).dead and (t as RTSUnit).garrisoned == null
	if t is RTSBuilding:
		return not (t as RTSBuilding).demolishing
	return false


## How far the target's body reaches from its centre (buildings: half their footprint).
func _target_radius(t: Variant) -> float:
	if t == null or not is_instance_valid(t):
		return 0.4
	if t is RTSBuilding:
		var b := t as RTSBuilding
		return float(maxi(b.data.footprint.x, b.data.footprint.y))
	if t is RTSUnit:
		return 0.9 if (t as RTSUnit).is_mounted() else 0.4
	return 0.4


func _in_reach(t: Variant) -> bool:
	if t == null or not is_instance_valid(t):
		return false
	var d := (t as Node3D).global_position - global_position
	d.y = 0.0
	var me := 0.9 if is_mounted() else 0.4
	return d.length() <= float(combat.get("range", 0.9)) + me + _target_radius(t)


## Healers (data/units.json "heal": rate HP/s, radius m, every s). With auto_heal on, healing
## comes before fighting: a healer walks to the nearest wounded ally in sight, then each pulse
## mends every wounded ally within radius, with a jade beam and sparkle. An enemy that is
## actually hitting the healer still draws a fight.
var auto_heal := true
var _heal_t := 0.0
var _healing := false  # walking to (or mending) wounded allies


func _heal_tick(delta: float) -> void:
	var h: Dictionary = GameData.unit(unit_type).get("heal", {})
	_healing = false
	if h.is_empty() or not auto_heal or dead or garrisoned != null:
		return
	if attack_target != null and not is_instance_valid(attack_target):
		attack_target = null
	if attack_target != null and not _auto_target:
		return  # an explicit order to attack
	var g := _game()
	if g == null:
		return
	var heal_rm := g.res_mgr_for(team)
	var r := float(h.get("radius", 7.0)) + (heal_rm.effect_add("heal", "radius") if heal_rm != null else 0.0)
	var wounded: Array = []   # in reach now
	var outside: Array = []   # in sight, not yet in reach
	for o: RTSUnit in (g.units if team == TeamColors.PLAYER else g.enemy_units):
		if o == self or not is_instance_valid(o) or o.dead or o.garrisoned != null or o.hp >= o.max_hp:
			continue
		var d := o.global_position.distance_to(global_position)
		if d <= r * 0.85:
			wounded.append(o)
		elif d <= sight():
			outside.append(o)
	if bool(h.get("self", false)) and hp < max_hp:
		wounded.append(self)  # heals himself too (no walking needed)
	if wounded.is_empty() and outside.is_empty():
		if _heal_walk:
			_heal_walk = false
			_is_moving = false
			_play_idle()
		return
	_healing = true
	if _auto_target:
		attack_target = null  # mending comes before an auto-picked fight
		_auto_target = false
	# Wounded allies out of reach: walk toward the middle of everyone who needs mending
	# (unless walking somewhere on an order).
	if not outside.is_empty() and (not _is_moving or _heal_walk):
		var c := Vector3.ZERO
		for o in wounded + outside:
			c += (o as RTSUnit).global_position
		c /= float(wounded.size() + outside.size())
		_heal_repath -= delta
		if _heal_repath <= 0.0 or not _is_moving:
			_heal_repath = 0.6
			_heal_walk = true
			_target_pos = Vector3(c.x, 0.0, c.z)
			if _start_move():
				_play_walk()
			else:
				_heal_walk = false
	elif _heal_walk:
		_heal_walk = false
		_is_moving = false
		_play_idle()
	if wounded.is_empty():
		return
	_heal_t -= delta
	if _heal_t > 0.0:
		return
	var every := float(h.get("every", 1.0))
	_heal_t = every
	var rate_mult := heal_rm.effect_mult("heal", "rate") if heal_rm != null else 1.0
	var amount := maxi(1, roundi(float(h.get("rate", 4)) * rate_mult * every))
	for o: RTSUnit in wounded:
		o.hp = mini(o.max_hp, o.hp + amount)
		o._update_bar()
		HealFX.spark(o)
		if o != self:
			HealFX.beam(self, o)
		if g.is_multiplayer_host():
			g.net_emit_fx({"k": "heal", "from": net_id, "to": o.net_id})


var _heal_walk := false
var _heal_repath := 0.0


## Runs before movement each physics frame; true = it handled this frame.
func _combat_tick(delta: float) -> bool:
	if dead or combat.is_empty():
		return false
	if attack_target != null and not is_instance_valid(attack_target):
		attack_target = null
		_auto_target = false
		_breaching = false
		_approach_target = null
	if _resume_attack != null and not is_instance_valid(_resume_attack):
		_resume_attack = null
	if _approach_target != null and not is_instance_valid(_approach_target):
		_approach_target = null
	if raid_goal != null and not is_instance_valid(raid_goal):
		raid_goal = null
	_attack_cd = maxf(0.0, _attack_cd - delta)
	if _resume_t > 0.0:
		_resume_t -= delta
		if _resume_t <= 0.0 and _resume_node != null and is_instance_valid(_resume_node) and not _is_moving:
			var n := _resume_node
			_resume_node = null
			gather_from(n, _resource_mgr)
	# A swing in progress lands its hit part-way through.
	if _swing_t >= 0.0:
		_swing_t += delta
		if _swing_t >= float(combat.get("attack_time", 1.5)) * 0.4:
			_swing_t = -1.0
			if _attack_ground_active:
				var flat_d := Vector2(_attack_ground_pos.x - global_position.x, _attack_ground_pos.z - global_position.z).length()
				if flat_d <= float(combat.get("range", 1.0)) + 1.8:
					var g := _game()
					if g != null:
						g.deal_ground_damage(self, _attack_ground_pos)
			elif _target_alive(attack_target) and _in_reach(attack_target):
				var g := _game()
				if g != null:
					g.deal_damage(self, attack_target)
					# Ranged and siege shots sound from their effects (rts_defenses); melee here.
					if str(combat.get("damage", "melee")) == "melee":
						Sfx.at("sword", global_position)
	if _attack_ground_active:
		var d_g := Vector2(_attack_ground_pos.x - global_position.x, _attack_ground_pos.z - global_position.z).length()
		var r_g := float(combat.get("range", 1.0)) + 0.6
		if d_g <= r_g:
			_is_moving = false
			var to_g := _attack_ground_pos - global_position
			rotation.y = lerp_angle(rotation.y, atan2(to_g.x, to_g.z), minf(1.0, turn_speed * delta))
			if _attack_cd <= 0.0 and _swing_t < 0.0:
				_attack_cd = float(combat.get("attack_time", 1.5))
				_swing_t = 0.0
				_play_attack()
			elif _swing_t < 0.0 and _attack_cd < float(combat.get("attack_time", 1.5)) * 0.4:
				_play_idle()
			return true
		if stance == "hold":
			_attack_ground_active = false
			return false
		_repath_t -= delta
		if _repath_t <= 0.0:
			_repath_t = 0.5
			_target_pos = _attack_ground_pos
			if _start_move():
				_play_walk()
		return false
	if attack_target != null and not _target_alive(attack_target):
		attack_target = null
		_auto_target = false
		if _attack_move:
			_target_pos = Vector3(_attack_move_dest.x, 0.0, _attack_move_dest.z)
			if _start_move():
				_play_walk()
		elif stance == "defensive" and global_position.distance_to(_guard_spot) > 1.0:
			_target_pos = Vector3(_guard_spot.x, 0.0, _guard_spot.z)
			if _start_move():
				_play_walk()
		elif _swing_t < 0.0:
			# Killed by someone else while we closed in (stopped, still in the run clip): stand.
			_is_moving = false
			_play_idle()
	# Target lost (killed): go back to a building we were ordered to attack, if still standing.
	if attack_target == null and _resume_attack != null and _target_alive(_resume_attack):
		attack_target = _resume_attack
		_resume_attack = null
		_auto_target = false
		_breaching = false
	# Look for enemies: soldiers when idle, attack-moving or guarding, and also while busy
	# with a building (a new enemy unit in sight draws them off it); villagers never.
	_scan_t -= delta
	var on_building := is_instance_valid(attack_target) and attack_target is RTSBuilding and not _auto_target
	if (attack_target == null or on_building) and is_military() and _scan_t <= 0.0 and not _healing:
		_scan_t = SCAN_EVERY
		var idle_like := not _is_moving or _attack_move or on_building
		if idle_like and _gather_target == null and _build_target == null:
			var g := _game()
			# Raiders pick only units they can reach (walls and towers are the director's call).
			var found: Node3D = g.nearest_enemy(self, sight(), _attack_move and raid_goal == null) if g != null else null
			if raid_goal != null and found != null and _cut_off_from(found):
				found = null
			if found != null and on_building and found is RTSUnit:
				# Breaking through a wall to reach a unit behind it: keep at the wall unless a
				# unit we can actually reach turns up.
				if not (_breaching and _cut_off_from(found)):
					_retarget(found)
			elif found != null:
				attack_target = found
				_auto_target = true
				_repath_t = 0.0
				if not _attack_move:
					_guard_spot = global_position
	if not is_instance_valid(attack_target):
		attack_target = null
		return false
	# Too far from where we were standing for an auto-picked target: let it go.
	if _auto_target and not _attack_move and stance != "aggressive" and global_position.distance_to(_guard_spot) > sight() * 1.2:
		attack_target = null
		_target_pos = Vector3(_guard_spot.x, 0.0, _guard_spot.z)
		if _start_move():
			_play_walk()
		return false
	if _in_reach(attack_target):
		_is_moving = false
		var to := attack_target.global_position - global_position
		rotation.y = lerp_angle(rotation.y, atan2(to.x, to.z), minf(1.0, turn_speed * delta))
		if _attack_cd <= 0.0 and _swing_t < 0.0:
			_attack_cd = float(combat.get("attack_time", 1.5))
			_swing_t = 0.0
			_play_attack()
		elif _swing_t < 0.0 and _attack_cd < float(combat.get("attack_time", 1.5)) * 0.4:
			_play_idle()
		return true
	if stance == "hold":
		attack_target = null
		return false
	# Chase: re-path toward the target on cooldown (never reset at 30 Hz when blocked).
	_repath_t -= delta
	var new_target := attack_target is RTSBuilding and _approach_target != attack_target
	if new_target or _repath_t <= 0.0:
		_repath_t = 0.5
		var want := Vector3(attack_target.global_position.x, 0.0, attack_target.global_position.z)
		if attack_target is RTSBuilding:
			# Walk to the building's near face, not its (blocked) centre. Arrived and still
			# out of reach (that face is in water or against another building): try the next
			# side, 60 degrees round, until one works.
			if _approach_target != attack_target:
				_approach_target = attack_target
				_approach_turn = 0
				_approach_base = atan2(global_position.z - attack_target.global_position.z, global_position.x - attack_target.global_position.x)
			elif not _is_moving and Vector2(global_position.x - _target_pos.x, global_position.z - _target_pos.z).length() < 0.8:
				_approach_turn = (_approach_turn + 1) % 6  # got there, still out of reach: next side
			var ang := _approach_base + float((_approach_turn + 1) / 2 * (1 if _approach_turn % 2 == 1 else -1)) * PI / 3.0
			var away := Vector3(cos(ang), 0.0, sin(ang))
			var half := float(maxi((attack_target as RTSBuilding).data.footprint.x, (attack_target as RTSBuilding).data.footprint.y))
			want += (away.normalized() if away.length() > 0.01 else Vector3.BACK) * (half + 0.5)
		_target_pos = want
		if _start_move():
			_play_walk()
		elif attack_target is RTSBuilding:
			_approach_turn = (_approach_turn + 1) % 6
			_repath_t = 0.25
		# Cut off from the target (it is behind a wall): break through the nearest wall
		# section or gate on the way, then go back for the target.
		if attack_target is RTSUnit and _target_pos.distance_to(want) > 2.0 and raid_goal == null:
			var g := _game()
			var breach: RTSBuilding = g.defenses.blocking_wall(_target_pos, attack_target as RTSUnit) if g != null else null
			if breach != null:
				if not (_breaching and is_instance_valid(_resume_attack) and _resume_attack is RTSUnit and _target_alive(_resume_attack)):
					_resume_attack = attack_target
				attack_target = breach
				_auto_target = false
				_breaching = true
	return false


## Flinch: the rider's "hit" (and the horse's), unless mid-swing; finished -> resume.
func _play_hit() -> void:
	if _swing_t >= 0.0:
		return
	# Mounted: the rider stays seated (no standing "hit"); only the horse flinches.
	if _rider_anim != null and _horse_anim == null and _rider_anim.has_animation("hit"):
		_rider_anim.stop()
		_rider_anim.play("hit")
		if not _rider_anim.animation_finished.is_connected(_on_anim_finished):
			_rider_anim.animation_finished.connect(_on_anim_finished)
	if _horse_anim != null and _horse_anim.has_animation("hit"):
		_horse_anim.play("hit")


func _hit_playing() -> bool:
	return _rider_anim != null and _rider_anim.is_playing() and _rider_anim.current_animation == "hit"


func _on_anim_finished(clip: StringName) -> void:
	if clip != &"hit" or dead:
		return
	if _is_moving:
		_play_walk()
	else:
		_play_idle()


func _play_attack() -> void:
	_net_swing_seq += 1
	var clip := str(GameData.unit(unit_type).get("look", {}).get("attack_clip", "attack"))
	if _rider_anim != null and _rider_anim.has_animation(clip):
		_rider_anim.stop()
		var atk_t := float(combat.get("attack_time", 1.5))
		# The shared melee swing keeps its tempo; a unit's own clip (the Arquebusier's "shoot")
		# is stretched to span attack_time exactly, so its shot lands with the hit (40% in).
		var spd := clampf(1.2 / atk_t, 0.6, 1.6) if clip == "attack" \
			else _rider_anim.get_animation(clip).length / maxf(atk_t, 0.1)
		_rider_anim.play(clip, -1, spd)
	if _horse_anim != null and _horse_anim.has_animation("attack"):
		_horse_anim.play("attack")


func _play_idle() -> void:
	if _hit_playing():
		return
	if _rider_anim != null and _rider_anim.has_animation(_idle_clip):
		if _rider_anim.current_animation != _idle_clip:
			_rider_anim.play(_idle_clip)
	if _horse_anim != null and _horse_anim.has_animation("idle"):
		if _horse_anim.current_animation != "idle":
			_horse_anim.play("idle")


## Hammering while building: the "attack" clip if the rig has it, else idle.
## Switch to a task's tool (in the hand) and work clip: "food", "wood", "stone", "gold", "build".
func set_task(task: String) -> void:
	if task == _task or not tasks.has(task):
		return
	_task = task
	var t: Dictionary = tasks[task]
	_work_clip = str(t.get("clip", "attack"))
	if hand_socket != null and hand_socket.get_child_count() > 0:
		var old := hand_socket.get_child(0) as Node3D
		var path := "res://assets/models/" + str(t.get("tool", ""))
		if not _tool_cache.has(path):
			_tool_cache[path] = load(path)
		var scene := _tool_cache[path] as PackedScene
		if scene != null:
			var inst := scene.instantiate() as Node3D
			inst.transform = old.transform
			hand_socket.add_child(inst)
			old.queue_free()


func _play_work() -> void:
	if _rider_anim == null or _hit_playing():
		return
	var clip := _work_clip if _rider_anim.has_animation(_work_clip) else ("attack" if _rider_anim.has_animation("attack") else _idle_clip)
	if _rider_anim.current_animation != clip:
		var a := _rider_anim.get_animation(clip)
		if a != null:
			a.loop_mode = Animation.LOOP_LINEAR
		_rider_anim.play(clip)

func _play_walk() -> void:
	if _rider_anim != null and _rider_anim.has_animation(_move_clip):
		if _rider_anim.current_animation != _move_clip:
			var ground := float(my_data().get("look", {}).get("move_ground_speed", CLIP_GROUND_SPEED.get(_move_clip, 0.0)))
			_rider_anim.play(_move_clip, -1, _clip_rate(ground))
	if _horse_anim != null:
		var gait := "run" if _horse_anim.has_animation("run") else "walk"
		if _horse_anim.has_animation(gait) and _horse_anim.current_animation != gait:
			_horse_anim.play(gait, -1, _clip_rate(HORSE_GROUND_SPEED[gait]))


## Playback rate that matches a clip's ground speed to move_speed; 1x for clips that stay in place.
func _clip_rate(ground_speed: float) -> float:
	if ground_speed <= 0.0:
		return 1.0
	return clampf(move_speed / ground_speed, MIN_CLIP_RATE, MAX_CLIP_RATE)



func _build_selection_ring() -> void:
	_ring = SelectionRing.create(0.95 if is_mounted() else 0.5, SelectionRing.UNIT, 10, 0.05, true)
	_ring.visible = is_selected
	add_child(_ring)


## ------------------------------------------------------------ siege wheels ----
## Siege GLBs carry their own clips (seahill make_siege_3d.py): "roll" turns the four wheel
## nodes once per second (looped here, its speed set from how far the engine moved along its
## facing, so backing up rolls the wheels backward) and "fire" kicks the body back and
## settles it. They animate different nodes, so each runs on its own AnimationPlayer.

var _roll_player: AnimationPlayer
var _fire_player: AnimationPlayer
var _wheel_circ := 2.0  # wheel circumference in metres (world scale)
var _wheel_last := Vector3.INF


func _roll_wheels() -> void:
	if _wheel_last == Vector3.INF:
		_wheel_last = global_position
		_setup_siege_clips()
		return
	var moved := global_position - _wheel_last
	_wheel_last = global_position
	if _roll_player == null:
		return
	var fwd := global_transform.basis.z
	fwd.y = 0.0
	var dt := get_physics_process_delta_time()
	var turns := moved.dot(fwd.normalized()) / _wheel_circ / maxf(dt, 1e-4)  # wheel turns per second
	if absf(turns) < 0.02:
		_roll_player.pause()
	else:
		_roll_player.speed_scale = turns
		_roll_player.play("roll")


func _setup_siege_clips() -> void:
	var src: AnimationPlayer = null
	for n in find_children("*", "AnimationPlayer", true, false):
		if (n as AnimationPlayer).has_animation("roll"):
			src = n
			break
	if src == null:
		return
	_fire_player = src
	_roll_player = AnimationPlayer.new()
	src.get_parent().add_child(_roll_player)
	_roll_player.root_node = _roll_player.get_path_to(src.get_node(src.root_node))
	_roll_player.add_animation_library("", src.get_animation_library(""))
	src.get_animation("roll").loop_mode = Animation.LOOP_LINEAR
	var w := find_children("wheel_*", "MeshInstance3D", true, false)
	if not w.is_empty():
		var mi := w[0] as MeshInstance3D
		_wheel_circ = maxf(0.2, TAU * mi.get_aabb().size.y * 0.5 * mi.global_transform.basis.get_scale().y)


## Firing kick (the GLB's "fire" clip), played on each shot by siege_fx.
func siege_recoil() -> void:
	if _fire_player != null:
		_fire_player.stop()
		_fire_player.play("fire")


func pack_net_state() -> int:
	var act := NET_ACT_IDLE
	if garrisoned != null:
		act = NET_ACT_GARRISON
	elif auto_scout:
		act = NET_ACT_SCOUT
	elif _target_alive(attack_target) or _attack_ground_active:
		act = NET_ACT_ATTACK
	elif _build_target != null and is_instance_valid(_build_target) and _build_target.constructing:
		act = NET_ACT_BUILD
	elif _drop_target != null and is_instance_valid(_drop_target):
		match carry_type:
			"food": act = NET_ACT_CARRY_FOOD
			"wood": act = NET_ACT_CARRY_WOOD
			"stone": act = NET_ACT_CARRY_STONE
			"gold": act = NET_ACT_CARRY_GOLD
			_: act = NET_ACT_MOVE
	elif _gather_target != null and is_instance_valid(_gather_target):
		match _gather_target.resource_type:
			"food": act = NET_ACT_GATHER_FOOD
			"wood": act = NET_ACT_GATHER_WOOD
			"stone": act = NET_ACT_GATHER_STONE
			"gold": act = NET_ACT_GATHER_GOLD
			_: act = NET_ACT_MOVE
	elif _is_moving:
		act = NET_ACT_MOVE
	return (act & 0x0F) \
		| (16 if _is_moving else 0) \
		| (32 if garrisoned != null else 0) \
		| ((_net_swing_seq & 1) << 6) \
		| ((_net_hit_seq & 1) << 7)


func apply_net_snapshot(px: float, pz: float, yaw: float, new_hp: int, packed_state: int, g: RTSGame) -> void:
	if dead:
		return
	hp = clampi(new_hp, 1, maxi(max_hp, 1))
	_update_bar()
	var act := packed_state & 0x0F
	var moving := (packed_state & 16) != 0
	var garr := (packed_state & 32) != 0
	var swing_bit := (packed_state >> 6) & 1
	var hit_bit := (packed_state >> 7) & 1
	if garr != _net_garrisoned:
		_net_garrisoned = garr
		if garr:
			_base_layer = collision_layer if collision_layer != 0 else 2
			collision_layer = 0
			is_selected = false
			visible = false
			if _bar != null:
				_bar.visible = false
		else:
			collision_layer = _base_layer if _base_layer != 0 else 2
			global_position = Vector3(px, g.unit_ground_height(Vector3(px, 0.0, pz)), pz)
			visible = true
			_update_bar()
	_net_activity = act
	_is_moving = moving
	auto_scout = (act == NET_ACT_SCOUT)
	_net_target_pos = Vector3(px, 0.0, pz)
	_net_target_yaw = yaw
	if not _net_has_snap:
		_net_has_snap = true
		_net_last_swing_bit = swing_bit
		_net_last_hit_bit = hit_bit
		global_position = Vector3(px, g.unit_ground_height(_net_target_pos), pz)
		rotation.y = yaw
	else:
		if swing_bit != _net_last_swing_bit:
			_net_last_swing_bit = swing_bit
			_play_attack()
		if hit_bit != _net_last_hit_bit:
			_net_last_hit_bit = hit_bit
			_flash()
			_play_hit()


func _client_net_tick(delta: float, g: RTSGame) -> void:
	if dead or _net_garrisoned:
		return
	if unit_type == "siege":
		_roll_wheels()
	if _net_has_snap:
		var d := Vector2(_net_target_pos.x - global_position.x, _net_target_pos.z - global_position.z)
		if d.length() > 4.5:
			global_position.x = _net_target_pos.x
			global_position.z = _net_target_pos.z
		elif d.length() > 0.015:
			var t := minf(1.0, 16.0 * delta)
			global_position.x = lerpf(global_position.x, _net_target_pos.x, t)
			global_position.z = lerpf(global_position.z, _net_target_pos.z, t)
		global_position.y = g.unit_ground_height(global_position)
		rotation.y = lerp_angle(rotation.y, _net_target_yaw, minf(1.0, 16.0 * delta))
	var atk_clip := str(GameData.unit(unit_type).get("look", {}).get("attack_clip", "attack"))
	var atk_playing := _rider_anim != null and _rider_anim.is_playing() and _rider_anim.current_animation == atk_clip and _net_activity == NET_ACT_ATTACK
	if _is_moving:
		_play_walk()
	elif _net_activity == NET_ACT_BUILD:
		set_task("build")
		_play_work()
	elif _net_activity >= NET_ACT_GATHER_FOOD and _net_activity <= NET_ACT_GATHER_GOLD:
		var gather_tasks := ["food", "wood", "stone", "gold"]
		set_task(gather_tasks[_net_activity - NET_ACT_GATHER_FOOD])
		_play_work()
	elif not atk_playing:
		_play_idle()
