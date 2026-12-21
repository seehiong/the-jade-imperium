extends Node3D
class_name ConstructionFX
## Scaffolding and dust for a building under construction (or repair). Generated per
## footprint, so it fits every 2x2 / 3x3 building. Call set_working() as builders come and go.

var _dust: GPUParticles3D
static var _wood: StandardMaterial3D
static var _dust_mat: StandardMaterial3D


static func create(footprint_m: Vector2, height: float) -> ConstructionFX:
	var fx := ConstructionFX.new()
	fx._build(footprint_m, height)
	return fx


static func _wood_mat() -> StandardMaterial3D:
	if _wood == null:
		_wood = StandardMaterial3D.new()
		_wood.albedo_color = Color(0.55, 0.38, 0.22)
		_wood.roughness = 0.95
	return _wood


func _beam(a: Vector3, b: Vector3, t: float) -> void:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	var d := b - a
	bm.size = Vector3(t, t, d.length())
	mi.mesh = bm
	mi.material_override = _wood_mat()
	add_child(mi)
	mi.position = (a + b) * 0.5
	if d.length() > 0.001:
		mi.look_at_from_position(mi.position, b, Vector3.UP if absf(d.normalized().y) < 0.99 else Vector3.FORWARD)


func _build(fp: Vector2, h: float) -> void:
	var hx := fp.x * 0.5 + 0.15
	var hz := fp.y * 0.5 + 0.15
	var top := h + 0.3
	var corners := [Vector3(-hx, 0, -hz), Vector3(hx, 0, -hz), Vector3(hx, 0, hz), Vector3(-hx, 0, hz)]
	# Posts at the corners and mid-sides, ledgers every 1.2 m, diagonal braces on each face.
	for i in range(4):
		var a: Vector3 = corners[i]
		var b: Vector3 = corners[(i + 1) % 4]
		for p in [a, (a + b) * 0.5]:
			_beam(Vector3(p.x, 0, p.z), Vector3(p.x, top, p.z), 0.09)
		var y := 1.2
		while y < top:
			_beam(Vector3(a.x, y, a.z), Vector3(b.x, y, b.z), 0.06)
			y += 1.2
		_beam(Vector3(a.x, 0.1, a.z), Vector3((a.x + b.x) * 0.5, minf(2.4, top), (a.z + b.z) * 0.5), 0.05)
	# Dust kicked up at the base while villagers work.
	_dust = GPUParticles3D.new()
	_dust.amount = 24
	_dust.lifetime = 1.6
	_dust.emitting = false
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pm.emission_box_extents = Vector3(hx, 0.1, hz)
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 35.0
	pm.initial_velocity_min = 0.3
	pm.initial_velocity_max = 0.9
	pm.gravity = Vector3(0, -0.2, 0)
	pm.scale_min = 0.6
	pm.scale_max = 1.4
	_dust.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.5, 0.5)
	if _dust_mat == null:
		_dust_mat = StandardMaterial3D.new()
		_dust_mat.albedo_color = Color(0.72, 0.64, 0.50, 0.45)
		_dust_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_dust_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_dust_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		# Soft round puff instead of a hard square quad.
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.set_color(1, Color(1, 1, 1, 0))
		var gt := GradientTexture2D.new()
		gt.gradient = g
		gt.fill = GradientTexture2D.FILL_RADIAL
		gt.fill_from = Vector2(0.5, 0.5)
		gt.fill_to = Vector2(1.0, 0.5)
		gt.width = 64
		gt.height = 64
		_dust_mat.albedo_texture = gt
	q.material = _dust_mat
	_dust.draw_pass_1 = q
	add_child(_dust)


func set_working(on: bool) -> void:
	_dust.emitting = on


## One-shot dust ring when construction finishes (or a model swaps on upgrade).
static func burst(parent: Node3D, pos: Vector3, radius: float) -> void:
	var p := GPUParticles3D.new()
	p.one_shot = true
	p.amount = 40
	p.lifetime = 1.4
	p.explosiveness = 0.9
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_radius = radius
	pm.emission_ring_inner_radius = radius * 0.6
	pm.emission_ring_height = 0.2
	pm.emission_ring_axis = Vector3(0, 1, 0)
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 60.0
	pm.initial_velocity_min = 1.0
	pm.initial_velocity_max = 2.4
	pm.gravity = Vector3(0, -1.2, 0)
	pm.scale_min = 1.0
	pm.scale_max = 2.2
	p.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.7, 0.7)
	if _dust_mat == null:
		create(Vector2.ONE, 1.0).queue_free()
	q.material = _dust_mat
	p.draw_pass_1 = q
	parent.add_child(p)
	p.global_position = pos
	p.emitting = true
	p.finished.connect(p.queue_free)


## Rubble left after a demolition: low stone and timber chunks that fade out after ~20 s.
static func rubble(parent: Node3D, pos: Vector3, footprint_m: Vector2) -> void:
	var root := Node3D.new()
	parent.add_child(root)
	root.global_position = pos
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.46, 0.44, 0.40)
	stone.roughness = 1.0
	stone.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.40, 0.27, 0.16)
	wood.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for i in range(int(footprint_m.x * footprint_m.y * 1.2)):
		var mi := MeshInstance3D.new()
		var bm := BoxMesh.new()
		var is_wood := rng.randf() < 0.35
		bm.size = Vector3(rng.randf_range(0.15, 0.45), rng.randf_range(0.08, 0.22), rng.randf_range(0.15, 0.45)) \
			if not is_wood else Vector3(rng.randf_range(0.6, 1.4), 0.08, 0.1)
		mi.mesh = bm
		mi.material_override = wood if is_wood else stone
		root.add_child(mi)
		mi.position = Vector3(rng.randf_range(-0.5, 0.5) * footprint_m.x, bm.size.y * 0.4, rng.randf_range(-0.5, 0.5) * footprint_m.y)
		mi.rotation = Vector3(rng.randf_range(-0.3, 0.3), rng.randf() * TAU, rng.randf_range(-0.3, 0.3))
	var tw := root.create_tween()
	tw.tween_interval(20.0)
	tw.tween_method(func(a: float) -> void:
		stone.albedo_color.a = a
		wood.albedo_color.a = a, 1.0, 0.0, 3.0)
	tw.tween_callback(root.queue_free)


## Age-up fanfare at the Town Center: a jade light pillar and rising gold sparks (~3 s).
static func jade_pillar(parent: Node3D, pos: Vector3) -> void:
	var root := Node3D.new()
	parent.add_child(root)
	root.global_position = pos
	var beam := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.6
	cyl.bottom_radius = 2.0
	cyl.height = 14.0
	cyl.radial_segments = 32
	cyl.cap_top = false
	cyl.cap_bottom = false
	beam.mesh = cyl
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never;
uniform float alpha_scale = 0.0;
void fragment() {
	float fresnel = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 2.2);
	float v_fade = smoothstep(0.0, 0.18, UV.y) * (1.0 - smoothstep(0.45, 1.0, UV.y));
	vec3 jade = vec3(0.28, 0.92, 0.68);
	vec3 gold = vec3(0.96, 0.80, 0.36);
	ALBEDO = mix(jade, gold, fresnel * 0.45);
	ALPHA = (0.12 + fresnel * 0.78) * v_fade * alpha_scale;
}
"""
	var bm := ShaderMaterial.new()
	bm.shader = sh
	bm.set_shader_parameter("alpha_scale", 0.85)
	beam.material_override = bm
	beam.position.y = 7.0
	root.add_child(beam)

	# Expanding glassmorphic ground ring (soft radial gradient, no rigid edges)
	var ring := MeshInstance3D.new()
	var tor := TorusMesh.new()
	tor.inner_radius = 1.6
	tor.outer_radius = 2.4
	ring.mesh = tor
	var rsh := Shader.new()
	rsh.code = """
shader_type spatial;
render_mode blend_mix, unshaded, cull_disabled, depth_draw_never;
uniform float alpha_scale = 0.75;
void fragment() {
	float fresnel = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 1.8);
	vec3 jade = vec3(0.32, 0.90, 0.68);
	vec3 gold = vec3(0.96, 0.80, 0.36);
	ALBEDO = mix(jade, gold, fresnel * 0.5);
	ALPHA = fresnel * 0.65 * alpha_scale;
}
"""
	var rm := ShaderMaterial.new()
	rm.shader = rsh
	rm.set_shader_parameter("alpha_scale", 0.85)
	ring.material_override = rm
	ring.position.y = 0.12
	root.add_child(ring)
	var rt := root.create_tween().set_parallel(true)
	rt.tween_property(ring, "scale", Vector3(3.2, 0.35, 3.2), 1.4).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	rt.tween_method(func(a: float) -> void: rm.set_shader_parameter("alpha_scale", a), 0.85, 0.0, 1.4)
	var sparks := GPUParticles3D.new()
	sparks.amount = 60
	sparks.lifetime = 2.2
	sparks.one_shot = true
	sparks.explosiveness = 0.3
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 1.6
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 20.0
	pm.initial_velocity_min = 3.0
	pm.initial_velocity_max = 6.0
	pm.gravity = Vector3(0, -0.6, 0)
	pm.scale_min = 0.6
	pm.scale_max = 1.2
	sparks.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(0.18, 0.18)
	var sm := StandardMaterial3D.new()
	sm.albedo_color = Color(1.0, 0.85, 0.4)
	sm.emission_enabled = true
	sm.emission = Color(1.0, 0.8, 0.3)
	sm.emission_energy_multiplier = 3.0
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	q.material = sm
	sparks.draw_pass_1 = q
	root.add_child(sparks)
	sparks.emitting = true
	var tw := root.create_tween()
	tw.tween_method(func(a: float) -> void: bm.set_shader_parameter("alpha_scale", a), 0.0, 0.85, 0.5)
	tw.tween_interval(1.6)
	tw.tween_method(func(a: float) -> void: bm.set_shader_parameter("alpha_scale", a), 0.85, 0.0, 1.2)
	tw.tween_callback(root.queue_free)
