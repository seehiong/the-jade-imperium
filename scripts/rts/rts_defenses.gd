extends Node
class_name RTSDefenses
## Defensive buildings (data/buildings.json): Watch Towers shoot, Walls join their neighbours,
## Gates open for their own side. Owned by RTSGame, which calls the hooks below.
##
## Watch Tower ("tower" block): every attack_time it shoots the nearest enemy unit within
##   range (plus its footprint): attack (+attack_per_level per level above 1) minus the
##   target's pierce armour, at least 1. Under construction it does nothing.
## Wall ("wall": true, 1 x 1): its model is rebuilt from the modular wall kit (WallPieces)
##   whenever it or a neighbour is placed, upgraded or removed. Gates count as neighbours.
## Gate ("gate": true, 1 x 1, turned in 90-degree steps): its tile is a passage in the
##   path grid. It opens while one of its own side's units is within GATE_NEAR; while shut, an
##   enemy unit that reaches it attacks it instead of walking through.

const GATE_NEAR := 5.0
const GATE_SPEED := 2.2

var game: RTSGame
var _tower_cd: Dictionary = {}  # RTSBuilding -> seconds until the next shot


func _process(delta: float) -> void:
	if game == null or game.map_data == null:
		return
	var is_cli := game.is_multiplayer_client()
	for b in _all_buildings():
		if b.constructing or b.demolishing:
			continue
		var def := GameData.building(b.data.id)
		if not is_cli and def.has("tower"):
			_tick_tower(b, def["tower"], delta)
		elif def.get("gate", false):
			_tick_gate(b, delta)


func _all_buildings() -> Array[RTSBuilding]:
	var out := game.get_buildings()
	out.append_array(game.get_enemy_buildings())
	return out


# ---------------------------------------------------------------- towers ----

func _tick_tower(b: RTSBuilding, t: Dictionary, delta: float) -> void:
	var cd := float(_tower_cd.get(b, 0.0)) - delta
	if cd > 0.0:
		_tower_cd[b] = cd
		return
	var trm := game.res_mgr_for(b.team)
	var reach := float(t.get("range", 10.0)) + float(b.data.footprint.x) + (trm.effect_add("tower", "range") if trm != null else 0.0)
	var min_r := maxf(0.0, float(t.get("min_range", 0.0)) + (trm.effect_add("tower", "min_range") if trm != null else 0.0))  # blind spot at the tower's foot
	var foes: Array = game.enemy_units if b.team == TeamColors.PLAYER else game.units
	var in_range: Array = []
	for f: RTSUnit in foes:
		if is_instance_valid(f) and not f.dead and f.garrisoned == null:
			var fp := f.global_position
			var d := Vector2(fp.x - b.global_position.x, fp.z - b.global_position.z).length()
			if d < reach and d >= min_r:
				in_range.append([d, f])
	if in_range.is_empty():
		_tower_cd[b] = 0.3
		return
	in_range.sort_custom(func(x, y): return x[0] < y[0])
	_tower_cd[b] = float(t.get("attack_time", 2.0))
	var atk := float(t.get("attack", 8)) + float(t.get("attack_per_level", 0)) * float(b.level - 1) + (trm.effect_add("tower", "attack") if trm != null else 0.0)
	var top := b.global_position + Vector3(0, 4.2, 0)
	# One arrow from the tower, plus one per unit garrisoned inside (at reduced damage),
	# spread over the nearest enemies in range.
	var gs := game.garrison_spec(b)
	var arrows := 1 + (b.sheltered if not gs.is_empty() else 0)
	# The tower's own weapon (watch_tower GLBs: Turret > Gun > Muzzle, baked `fire` clip): it
	# turns to the first target, kicks, and the first shot leaves its muzzle. Ages I-III shoot
	# crossbow bolts; from Age IV the gun is a cannon (flash, smoke, iron ball).
	var turret := b.find_child("Turret", true, false) as Node3D
	var muzzle := b.find_child("Muzzle", true, false) as Node3D
	var cannon := GameData.age_of_level(b.level) >= 4
	for k in arrows:
		var target: RTSUnit = in_range[k % in_range.size()][1]
		var mult := 1.0 if k == 0 else float(gs.get("arrow_damage", 0.6))
		var dmg := maxi(1, roundi(atk * mult - float(target.combat.get("armor", {}).get("pierce", 0))))
		var tower := b
		var from := top + Vector3(randf_range(-0.3, 0.3), randf_range(-0.2, 0.2), randf_range(-0.3, 0.3))
		if k == 0 and turret != null and muzzle != null:
			var dir := target.global_position - turret.global_position
			turret.global_rotation = Vector3(0.0, atan2(-dir.x, -dir.z), 0.0)  # the gun points along -Z
			from = muzzle.global_position
			_play_clip(b, "fire")
			if cannon:
				var to := target.global_position + Vector3(0, 0.8, 0)
				if game.is_multiplayer_host():
					game.net_emit_fx({"k": "tower_cannon", "bid": b.net_id, "from": from, "to": to})
				musket_fx(from, to, 2.0)
				_lob(from, to, 0.11, Color(0.15, 0.15, 0.16), 0.0, 24.0, false)
				var victim := target
				get_tree().create_timer(from.distance_to(to) / 24.0).timeout.connect(func() -> void:
					if is_instance_valid(victim) and not victim.dead:
						victim.take_damage(dmg, tower if is_instance_valid(tower) else null))
				continue
		# The arrow flies on an arc; the hit lands when it arrives (if the target still lives).
		var fire := func() -> void:
			if is_instance_valid(tower) and is_instance_valid(target) and not target.dead:
				if game.is_multiplayer_host():
					game.net_emit_fx({"k": "arrow", "from": from, "tid": target.net_id})
				arrow_fx(from, target, func() -> void:
					if is_instance_valid(target) and not target.dead:
						target.take_damage(dmg, tower if is_instance_valid(tower) else null))
		if k == 0:
			fire.call()
		else:
			get_tree().create_timer(0.12 * k).timeout.connect(fire)


## Restart a clip baked into a building's model (the tower gun's `fire`).
static func _play_clip(b: Node, clip: String) -> void:
	for n in b.find_children("*", "AnimationPlayer", true, false):
		var ap := n as AnimationPlayer
		if ap.has_animation(clip):
			ap.stop()
			ap.play(clip)
			return


# ------------------------------------------------------------------ shots ----

const SMOKE_SHADER := preload("res://scripts/fx/smoke_puff.gdshader")
static var _mats: Dictionary = {}


static func _mat(key: String, col: Color, glow: float = 0.0) -> StandardMaterial3D:
	if _mats.has(key):
		return (_mats[key] as StandardMaterial3D).duplicate()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED if glow > 0.0 else BaseMaterial3D.SHADING_MODE_PER_PIXEL
	m.albedo_color = col
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if glow > 0.0:
		m.emission_enabled = true
		m.emission = col
		m.emission_energy_multiplier = glow
	_mats[key] = m
	return m.duplicate()


func _spawn_mesh(mesh: Mesh, mat: Material, at: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	game.add_child(mi)
	mi.global_position = at
	return mi


## Matchlock shot: muzzle flash and light pop, a smoke puff that drifts up and spreads, a
## fast tracer to the target and a dust spark where it strikes.
func musket_fx(muzzle: Vector3, to: Vector3, big := 1.0) -> void:
	Sfx.at("cannon" if big > 1.5 else "musket", muzzle)
	# Flash: a hot core that swells and fades in a tenth of a second, with a light pop.
	var core := SphereMesh.new()
	core.radius = 0.09
	core.height = 0.18
	var flash := _spawn_mesh(core, _mat("flash", Color(1.0, 0.82, 0.35), 4.0), muzzle)
	var tw := flash.create_tween().set_parallel(true)
	tw.tween_property(flash, "scale", Vector3.ONE * 2.6 * big, 0.08 * sqrt(big))
	tw.tween_property(flash.material_override, "albedo_color:a", 0.0, 0.1)
	tw.chain().tween_callback(flash.queue_free)
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.75, 0.4)
	light.light_energy = 3.0 * big
	light.omni_range = 4.0 * big
	game.add_child(light)
	light.global_position = muzzle
	var lt := light.create_tween()
	lt.tween_property(light, "light_energy", 0.0, 0.12)
	lt.tween_callback(light.queue_free)
	# Smoke: soft billboard puffs (smoke_puff.gdshader) billowing out along the shot, then
	# rising, spreading and thinning; each puff rolls and fades on its own clock.
	var dir := (to - muzzle).normalized()
	for i in roundi(5 * sqrt(big)):
		var q := QuadMesh.new()
		q.size = Vector2.ONE * 0.45 * big
		var mat := ShaderMaterial.new()
		mat.shader = SMOKE_SHADER
		mat.set_shader_parameter("seed", randf())
		mat.set_shader_parameter("density", 0.45 + 0.1 * randf())
		var p := _spawn_mesh(q, mat, muzzle + dir * (0.05 + 0.16 * i) + Vector3(0, 0.02 * i, 0))
		p.scale = Vector3.ONE * (0.5 + 0.15 * i)
		var drift := dir * (0.5 + 0.25 * i) + Vector3(randf_range(-0.2, 0.2), 0.45 + 0.12 * i, randf_range(-0.2, 0.2))
		var life := 1.4 + 0.3 * i + randf() * 0.4
		var st := p.create_tween().set_parallel(true)
		st.tween_property(p, "global_position", p.global_position + drift, life).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_CUBIC)
		st.tween_property(p, "scale", Vector3.ONE * (2.2 + 0.5 * i), life).set_ease(Tween.EASE_OUT).set_trans(Tween.TRANS_QUAD)
		st.tween_method(func(f: float) -> void: mat.set_shader_parameter("fade", f), 1.0, 0.0, life).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
		st.chain().tween_callback(p.queue_free)
	# Tracer: a short bright streak racing to the target (~120 m/s), then a spark of dust.
	var dist := muzzle.distance_to(to)
	var streak := CylinderMesh.new()
	streak.top_radius = 0.018
	streak.bottom_radius = 0.018
	streak.height = 0.7
	streak.radial_segments = 4
	var tr := _spawn_mesh(streak, _mat("tracer", Color(1.0, 0.9, 0.55), 3.0), muzzle)
	tr.look_at(to, Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT)
	tr.rotate_object_local(Vector3.RIGHT, PI * 0.5)  # cylinder axis (Y) along the flight
	var tt := tr.create_tween()
	tt.tween_property(tr, "global_position", to, maxf(dist / 120.0, 0.04))
	tt.tween_callback(func() -> void:
		tr.queue_free()
		_impact_fx(to))


func _impact_fx(at: Vector3) -> void:
	for i in 4:
		var bit := SphereMesh.new()
		bit.radius = 0.05
		bit.height = 0.1
		var b := _spawn_mesh(bit, _mat("dust", Color(0.72, 0.62, 0.48, 0.8)), at)
		var out := Vector3(randf_range(-1, 1), randf_range(0.3, 1.0), randf_range(-1, 1)).normalized() * randf_range(0.25, 0.5)
		var t := b.create_tween().set_parallel(true)
		t.tween_property(b, "global_position", at + out, 0.35).set_ease(Tween.EASE_OUT)
		t.tween_property(b.material_override, "albedo_color:a", 0.0, 0.35)
		t.chain().tween_callback(b.queue_free)


## Siege shot by tier, from the engine's front (+Z):
##   rams (1-2): a heavy jolt and a burst of dust at the target, no projectile;
##   catapults / trebuchet (3-6): a boulder on a high arc, dust thrown up on landing;
##   cannons (7-8): a big muzzle flash, a bank of smoke, a hard recoil, a fast iron ball;
##   rocket carts (9-10): a ripple volley of fire rockets trailing smoke, spread over the target.
func siege_fx(attacker: RTSUnit, target: Node3D) -> void:
	if target == null or not is_instance_valid(target):
		return
	siege_fx_at(attacker, target.global_position + Vector3(0, 0.8, 0))


func siege_fx_at(attacker: RTSUnit, to: Vector3) -> void:
	if attacker != null and is_instance_valid(attacker):
		Sfx.at("siege", attacker.global_position)
	var tier := attacker.tier
	var fwd := attacker.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var base := attacker.global_position
	if tier <= 2:
		attacker.siege_recoil()  # lunge forward
		for i in 3:
			_impact_fx(to + Vector3(randf_range(-0.4, 0.4), -0.4, randf_range(-0.4, 0.4)))
		return
	if tier <= 6:
		attacker.siege_recoil()
		var from := base + Vector3(0, 2.2, 0) - fwd * 0.6
		_lob(from, to, 0.18, Color(0.45, 0.43, 0.4), 0.0, 14.0, true)
		return
	var muzzle := base + fwd * 1.15 + Vector3(0, 1.25 if tier <= 8 else 1.45, 0)
	if tier <= 8:
		attacker.siege_recoil()
		musket_fx(muzzle, to, 2.4)
		_lob(muzzle, to, 0.12, Color(0.15, 0.15, 0.16), 0.0, 26.0, false)
		return
	# Rocket volley.
	attacker.siege_recoil()
	var n := 5 if tier >= 5 else 4
	musket_fx(muzzle, to, 1.6)
	for i in n:
		var aim := to + Vector3(randf_range(-0.9, 0.9), 0.0, randf_range(-0.9, 0.9))
		var start := muzzle + Vector3(randf_range(-0.15, 0.15), randf_range(-0.1, 0.1), 0)
		get_tree().create_timer(0.09 * i).timeout.connect(func() -> void:
			_rocket(start, aim, tier >= 5))


func siege_splash_fx(at: Vector3, radius: float) -> void:
	if game == null or not is_instance_valid(game) or radius <= 0.1:
		return
	var ring := TorusMesh.new()
	ring.inner_radius = 0.85
	ring.outer_radius = 1.0
	ring.rings = 18
	ring.ring_segments = 6
	var mat := _mat("splash_ring", Color(0.95, 0.62, 0.25, 0.72), 1.8)
	var mi := _spawn_mesh(ring, mat, Vector3(at.x, 0.12, at.z))
	mi.scale = Vector3(0.25, 0.4, 0.25)
	var tw := mi.create_tween().set_parallel(true)
	tw.tween_property(mi, "scale", Vector3(radius, 0.4, radius), 0.32).set_ease(Tween.EASE_OUT)
	tw.tween_property(mi.material_override, "albedo_color:a", 0.0, 0.35)
	tw.chain().tween_callback(mi.queue_free)


## A projectile on a ballistic arc; dust (and a second puff if `heavy`) where it lands.
func _lob(from: Vector3, to: Vector3, r: float, col: Color, glow: float, speed: float, heavy: bool) -> void:
	var ball := SphereMesh.new()
	ball.radius = r
	ball.height = r * 2.0
	ball.radial_segments = 8
	ball.rings = 4
	var mi := _spawn_mesh(ball, _mat("lob%s" % col.to_html(), col, glow), from)
	var dist := from.distance_to(to)
	var dur := clampf(dist / speed, 0.25, 1.5)
	var apex := (1.5 + dist * 0.25) if heavy else (0.3 + dist * 0.04)
	var tw := mi.create_tween()
	tw.tween_method(func(t: float) -> void:
		if is_instance_valid(mi):
			mi.global_position = from.lerp(to, t) + Vector3(0, apex * 4.0 * t * (1.0 - t), 0), 0.0, 1.0, dur)
	tw.tween_callback(func() -> void:
		_impact_fx(to)
		_impact_fx(to + Vector3(0.3, 0, 0.2))
		if heavy:
			_impact_fx(to + Vector3(-0.3, 0, -0.1))
		mi.queue_free())


## Fire rocket: a glowing head with a flame tail, nose along the flight, leaving soft smoke
## puffs behind; bursts in a flash and dust where it lands. `jade`: the top tier's jade-green fire.
func _rocket(from: Vector3, to: Vector3, jade: bool) -> void:
	if game == null or not is_instance_valid(game):
		return
	var fire := Color(0.35, 1.0, 0.6) if jade else Color(1.0, 0.55, 0.15)
	var r := Node3D.new()
	game.add_child(r)
	r.global_position = from
	var body := CylinderMesh.new()
	body.top_radius = 0.035
	body.bottom_radius = 0.035
	body.height = 0.4
	body.radial_segments = 5
	var b := MeshInstance3D.new()
	b.mesh = body
	b.material_override = _mat("rocket_body", Color(0.25, 0.2, 0.16))
	b.rotation.x = PI * 0.5
	r.add_child(b)
	var flame := CylinderMesh.new()
	flame.top_radius = 0.06
	flame.bottom_radius = 0.0
	flame.height = 0.35
	flame.radial_segments = 5
	var fm := MeshInstance3D.new()
	fm.mesh = flame
	fm.material_override = _mat("rocket_flame%s" % fire.to_html(), fire, 4.0)
	fm.rotation.x = -PI * 0.5
	fm.position.z = 0.36  # behind the body (look_at points -Z forward)
	r.add_child(fm)
	var dist := from.distance_to(to)
	var dur := clampf(dist / 18.0, 0.3, 1.4)
	var apex := 0.8 + dist * 0.12
	var prev := [from, 0.0]  # last point, distance since the last smoke puff
	var tw := r.create_tween()
	tw.tween_method(func(t: float) -> void:
		if not is_instance_valid(r):
			return
		var p := from.lerp(to, t) + Vector3(0, apex * 4.0 * t * (1.0 - t), 0)
		var last: Vector3 = prev[0]
		if p.distance_to(last) > 0.001:
			r.look_at_from_position(p, p + (p - last), Vector3.UP)
			prev[1] = float(prev[1]) + p.distance_to(last)
			if float(prev[1]) > 0.55:
				prev[1] = 0.0
				_trail_puff(p)
		prev[0] = p, 0.0, 1.0, dur)
	tw.tween_callback(func() -> void:
		r.queue_free()
		var flash := SphereMesh.new()
		flash.radius = 0.25
		flash.height = 0.5
		var fl := _spawn_mesh(flash, _mat("rocket_burst%s" % fire.to_html(), fire, 4.0), to)
		var ft := fl.create_tween().set_parallel(true)
		ft.tween_property(fl, "scale", Vector3.ONE * 3.0, 0.15)
		ft.tween_property(fl.material_override, "albedo_color:a", 0.0, 0.2)
		ft.chain().tween_callback(fl.queue_free)
		_impact_fx(to)
		_trail_puff(to + Vector3(0, 0.3, 0), 2.0))


## One soft smoke puff that swells, rises and fades (rocket trails, bursts).
func _trail_puff(at: Vector3, size := 1.0) -> void:
	var q := QuadMesh.new()
	q.size = Vector2.ONE * 0.4 * size
	var mat := ShaderMaterial.new()
	mat.shader = SMOKE_SHADER
	mat.set_shader_parameter("seed", randf())
	mat.set_shader_parameter("density", 0.4)
	var p := _spawn_mesh(q, mat, at)
	var life := 0.9 + randf() * 0.5
	var st := p.create_tween().set_parallel(true)
	st.tween_property(p, "global_position", at + Vector3(randf_range(-0.15, 0.15), 0.4, randf_range(-0.15, 0.15)), life)
	st.tween_property(p, "scale", Vector3.ONE * 2.2, life).set_ease(Tween.EASE_OUT)
	st.tween_method(func(f: float) -> void: mat.set_shader_parameter("fade", f), 1.0, 0.0, life)
	st.chain().tween_callback(p.queue_free)


## Tower arrow: a shaft with a head and fletching on a ballistic arc to a moving target;
## `on_hit` runs when it arrives.
func arrow_fx(from: Vector3, target: Node3D, on_hit: Callable) -> void:
	Sfx.at("arrow", from)  # archers, crossbows, Town Centers, towers (host and LAN clients)
	var arrow := Node3D.new()
	game.add_child(arrow)
	arrow.global_position = from
	var shaft := CylinderMesh.new()
	# A little over true scale (AoE-style: arrows read by their arc and numbers, not size).
	shaft.top_radius = 0.022
	shaft.bottom_radius = 0.022
	shaft.height = 0.8
	shaft.radial_segments = 4
	var s_mi := MeshInstance3D.new()
	s_mi.mesh = shaft
	s_mi.material_override = _mat("shaft", Color(0.78, 0.58, 0.32), 0.6)
	s_mi.rotation.x = PI * 0.5  # along -Z, the way look_at points
	arrow.add_child(s_mi)
	var head := CylinderMesh.new()
	head.top_radius = 0.0
	head.bottom_radius = 0.05
	head.height = 0.14
	head.radial_segments = 4
	var h_mi := MeshInstance3D.new()
	h_mi.mesh = head
	h_mi.material_override = _mat("head", Color(0.35, 0.36, 0.4))
	h_mi.rotation.x = -PI * 0.5
	h_mi.position.z = -0.46
	arrow.add_child(h_mi)
	var fl := BoxMesh.new()
	fl.size = Vector3(0.11, 0.008, 0.16)
	var f_mi := MeshInstance3D.new()
	f_mi.mesh = fl
	f_mi.material_override = _mat("fletch", Color(0.92, 0.9, 0.84))
	f_mi.position.z = 0.33
	arrow.add_child(f_mi)
	# A short, faint streak behind it, just enough to catch the eye in flight.
	var tr := BoxMesh.new()
	tr.size = Vector3(0.015, 0.015, 0.7)
	var t_mi := MeshInstance3D.new()
	t_mi.mesh = tr
	var tmat := _mat("arrow_trail", Color(1.0, 0.95, 0.8), 1.2).duplicate() as StandardMaterial3D
	tmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	tmat.albedo_color.a = 0.22
	t_mi.material_override = tmat
	t_mi.position.z = 0.75
	arrow.add_child(t_mi)
	# A unit: its chest. A building: the point of its footprint nearest the shooter, on the
	# wall facing it (its centre hid the arrow behind the front wall on arrival).
	var aim_off := Vector3(0, 1.1, 0)
	if target is RTSBuilding:
		var tb := target as RTSBuilding
		var half := Vector2(tb.footprint_now()) * game.map_data.tile_size * 0.42
		var rel := from - tb.global_position
		aim_off = Vector3(clampf(rel.x, -half.x, half.x), 1.3, clampf(rel.z, -half.y, half.y))
	var to0 := target.global_position + aim_off
	var dist := from.distance_to(to0)
	var dur := clampf(dist / 16.0, 0.4, 1.0)
	var apex := 0.6 + dist * 0.08
	var prev := [from]  # lambdas capture by value: keep the last point in an array
	var tw := arrow.create_tween()
	tw.tween_method(func(t: float) -> void:
		if not is_instance_valid(arrow):
			return
		var aim := (target.global_position + aim_off) if is_instance_valid(target) else to0
		var p := from.lerp(aim, t) + Vector3(0, apex * 4.0 * t * (1.0 - t), 0)
		var last: Vector3 = prev[0]
		if p.distance_to(last) > 0.001:
			arrow.look_at_from_position(p, p + (p - last), Vector3.UP)
		prev[0] = p, 0.0, 1.0, dur)
	tw.tween_callback(func() -> void:
		on_hit.call()
		arrow.queue_free())


# ----------------------------------------------------------------- walls ----

func is_wall(b: RTSBuilding) -> bool:
	return b != null and GameData.building(b.data.id).get("wall", false)


func is_gate(b: RTSBuilding) -> bool:
	return b != null and GameData.building(b.data.id).get("gate", false)


## The tile a 1 x 1 building stands on (buildings are centred on their footprint).
func _cell_of(b: RTSBuilding) -> Vector2i:
	var ts := game.map_data.tile_size
	return Vector2i(roundi(b.position.x / ts), roundi(b.position.z / ts))


## Wall or gate (of the same side) covering a tile, else null.
func _joiner_at(cell: Vector2i, team: int) -> RTSBuilding:
	var ts := game.map_data.tile_size
	for b in (game.get_buildings() if team == TeamColors.PLAYER else game.get_enemy_buildings()):
		if not (is_wall(b) or is_gate(b)) or b.demolishing:
			continue
		var fp := b.footprint_now()
		var half := Vector2(fp) * ts * 0.5
		var c := Vector3(float(cell.x) * ts, 0.0, float(cell.y) * ts)
		if absf(c.x - b.position.x) < half.x and absf(c.z - b.position.z) < half.y:
			return b
	return null


## Rebuilds the model of the wall at `b` and of the walls around it.
func refresh_around(b: RTSBuilding) -> void:
	if game == null or b == null:
		return
	var cells: Array[Vector2i] = []
	if is_gate(b):
		var fp := b.footprint_now()
		var ts := game.map_data.tile_size
		var c0 := Vector2i(roundi(b.position.x / ts - (fp.x - 1) * 0.5), roundi(b.position.z / ts - (fp.y - 1) * 0.5))
		for dy in range(-1, fp.y + 1):
			for dx in range(-1, fp.x + 1):
				cells.append(c0 + Vector2i(dx, dy))
	else:
		var c := _cell_of(b)
		for d in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			cells.append(c + d)
	for c in cells:
		var w := _joiner_at(c, b.team)
		if w != null and is_wall(w):
			_rebuild_wall(w)


func _rebuild_wall(w: RTSBuilding) -> void:
	var cell := _cell_of(w)
	var team := w.team
	var is_joined := func(c: Vector2i) -> bool: return _joiner_at(c, team) != null
	var age := clampi(w.age(), 1, 5)
	var root := w.get_node_or_null("WallPieces") as Node3D
	if root == null:
		root = Node3D.new()
		root.name = "WallPieces"
		w.add_child(root)
	# Drop the placeholder model (the post GLB, or a new one an Age-up swapped in).
	for c in w.get_children():
		if c != root and c.scene_file_path.ends_with(".glb"):
			c.queue_free()
	for c in root.get_children():
		c.queue_free()
	for p in WallPieces.pieces_for(cell, is_joined, age):
		var scene := load(GameData.building_file("%s.glb" % p["model"], RTSGame.team_settlement(team))) as PackedScene
		if scene == null:
			continue
		var inst := scene.instantiate() as Node3D
		root.add_child(inst)
		# Piece yaw is in world terms; the building itself may be turned.
		inst.rotation.y = deg_to_rad(float(p["yaw"])) - w.rotation.y
	TeamColors.apply(root, team)


## The wall section or gate (of the target's side) nearest to `near`, within 6 m: what a unit
## cut off from `target` should break through.
func blocking_wall(near: Vector3, target: RTSUnit) -> RTSBuilding:
	var blds := game.get_buildings() if target.team == TeamColors.PLAYER else game.get_enemy_buildings()
	var best: RTSBuilding = null
	var best_d := 6.0
	for b in blds:
		if (is_wall(b) or is_gate(b)) and not b.demolishing:
			var d := Vector2(b.global_position.x - near.x, b.global_position.z - near.z).length()
			if d < best_d:
				best_d = d
				best = b
	return best


# ----------------------------------------------------------------- gates ----

func _tick_gate(g: RTSBuilding, delta: float) -> void:
	var own: Array = game.units if g.team == TeamColors.PLAYER else game.enemy_units
	var foes: Array = game.enemy_units if g.team == TeamColors.PLAYER else game.units
	var near := false
	for u: RTSUnit in own:
		if is_instance_valid(u) and not u.dead and u.garrisoned == null and u.global_position.distance_to(g.global_position) < GATE_NEAR:
			near = true
			break
	var amt := float(g.get_meta("open", 0.0))
	var target := 1.0 if near else 0.0
	if amt <= 0.0 and target > 0.0:
		Sfx.at("gate_open", g.global_position, -3.0)
	elif amt >= 1.0 and target < 1.0:
		Sfx.at("gate_close", g.global_position, -3.0)
	if not is_equal_approx(amt, target):
		amt = move_toward(amt, target, delta * GATE_SPEED)
		g.set_meta("open", amt)
	if amt > 0.0 or g.has_meta("open"):
		# Applied every tick: an Age-up swaps in a fresh gate model whose doors start shut.
		WallPieces.set_gate_open(g, amt)
	if amt > 0.6 or game.is_multiplayer_client():
		return
	# Shut: enemies that reach the passage turn on the gate.
	for f: RTSUnit in foes:
		if is_instance_valid(f) and not f.dead and f.garrisoned == null and f.attack_target != g \
				and f.global_position.distance_to(g.global_position) < 2.2:
			f.attack_target = g
