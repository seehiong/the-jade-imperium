extends Node3D
class_name RTSJadeChest
## Collectible Imperial Jade Treasure Chest scattered randomly across the map.
## Auto-collects the moment any unit brings it into sight, firing a 5-layer RTS
## loot reveal: squash-pop + lid fling, depth-safe ground shockwave, focused loot beam,
## dual coin/gem & starlight particle fountains + ascending octahedron, and reward banner.

var jade_amount: int = 50
var collected: bool = false

var _body: Node3D
var _lid: Node3D
var _gem: MeshInstance3D
var _aura: MeshInstance3D
var _aura_mat: ShaderMaterial
var _light: OmniLight3D
var _t: float = 0.0
var _base_gem_y: float = 0.58


func setup(amount: int, yaw: float = 0.0) -> void:
	jade_amount = amount
	rotation.y = yaw
	_build_mesh()


func _build_mesh() -> void:
	_body = Node3D.new()
	add_child(_body)

	var lacquer := StandardMaterial3D.new()
	lacquer.albedo_color = Color(0.42, 0.08, 0.07)
	lacquer.roughness = 0.42
	lacquer.metallic = 0.12

	var gold := StandardMaterial3D.new()
	gold.albedo_color = Color(0.92, 0.74, 0.30)
	gold.metallic = 0.82
	gold.roughness = 0.24

	var jade_mat := StandardMaterial3D.new()
	jade_mat.albedo_color = Color(0.28, 0.96, 0.70)
	jade_mat.emission_enabled = true
	jade_mat.emission = Color(0.20, 0.92, 0.64)
	jade_mat.emission_energy_multiplier = 2.8
	jade_mat.roughness = 0.14

	# Chest base box
	var base := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.88, 0.44, 0.58)
	base.mesh = bm
	base.material_override = lacquer
	base.position = Vector3(0.0, 0.22, 0.0)
	_body.add_child(base)

	# Gold bands around base
	for x_off in [-0.30, 0.30]:
		var band := MeshInstance3D.new()
		var bmesh := BoxMesh.new()
		bmesh.size = Vector3(0.08, 0.46, 0.62)
		band.mesh = bmesh
		band.material_override = gold
		band.position = Vector3(x_off, 0.22, 0.0)
		_body.add_child(band)

	# Front imperial gold lockplate
	var lock := MeshInstance3D.new()
	var lmesh := BoxMesh.new()
	lmesh.size = Vector3(0.18, 0.18, 0.06)
	lock.mesh = lmesh
	lock.material_override = gold
	lock.position = Vector3(0.0, 0.34, 0.30)
	_body.add_child(lock)

	# Hinged lid (pivots at back-top edge)
	_lid = Node3D.new()
	_lid.position = Vector3(0.0, 0.44, -0.29)
	_body.add_child(_lid)

	var lid_box := MeshInstance3D.new()
	var lbm := BoxMesh.new()
	lbm.size = Vector3(0.92, 0.18, 0.62)
	lid_box.mesh = lbm
	lid_box.material_override = lacquer
	lid_box.position = Vector3(0.0, 0.09, 0.29)
	_lid.add_child(lid_box)

	for x_off in [-0.30, 0.30]:
		var lband := MeshInstance3D.new()
		var lband_m := BoxMesh.new()
		lband_m.size = Vector3(0.09, 0.20, 0.65)
		lband.mesh = lband_m
		lband.material_override = gold
		lband.position = Vector3(x_off, 0.09, 0.29)
		_lid.add_child(lband)

	# Slightly ajar lid so the jade glow peeks out
	_lid.rotation.x = deg_to_rad(-14.0)

	# Faceted glowing jade octahedron crystal
	_gem = MeshInstance3D.new()
	_gem.mesh = RallyFlag.build_octahedron_mesh(0.16, 0.22)
	_gem.material_override = jade_mat
	_gem.position = Vector3(0.0, _base_gem_y, 0.0)
	add_child(_gem)

	# Warm celadon-jade point light
	_light = OmniLight3D.new()
	_light.light_color = Color(0.32, 0.96, 0.70)
	_light.light_energy = 1.5
	_light.omni_range = 3.4
	_light.position = Vector3(0.0, 0.75, 0.0)
	add_child(_light)

	# Depth-safe idle ground aura with central chest cutout so hillsides never clip it
	var aura_sh := Shader.new()
	aura_sh.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, depth_test_disabled;

uniform vec4 core_color : source_color = vec4(0.26, 0.96, 0.70, 1.0);
uniform vec4 rim_color : source_color = vec4(0.98, 0.82, 0.42, 1.0);
uniform float pulse_speed = 2.4;
uniform float alpha_boost = 0.85;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	if (r > 1.0) {
		discard;
	}
	float ang = atan(p.y, p.x);
	float pulse = 0.5 + 0.5 * sin(TIME * pulse_speed);
	// Leave center transparent so the chest box stays unobstructed
	float hole = smoothstep(0.34, 0.52, r);
	float soft_glow = (1.0 - smoothstep(0.45, 0.96, r)) * hole * 0.22;
	float outer_ring = smoothstep(0.82, 0.89, r) * (1.0 - smoothstep(0.94, 0.99, r));
	float seg = 0.55 + 0.45 * sin(ang * 4.0 + TIME * 2.0);
	float inner_ring = smoothstep(0.62, 0.66, r) * (1.0 - smoothstep(0.70, 0.74, r)) * seg;
	vec3 col = mix(core_color.rgb, rim_color.rgb, clamp(r * 0.8, 0.0, 1.0));
	float alpha = (soft_glow + outer_ring * (0.78 + 0.22 * pulse) + inner_ring * 0.65) * alpha_boost;
	ALBEDO = col * (1.35 + 0.3 * pulse);
	ALPHA = clamp(alpha, 0.0, 0.95);
}
"""
	_aura_mat = ShaderMaterial.new()
	_aura_mat.shader = aura_sh
	_aura_mat.render_priority = 95

	_aura = MeshInstance3D.new()
	var am := PlaneMesh.new()
	am.size = Vector2(2.3, 2.3)
	_aura.mesh = am
	_aura.position.y = 0.06
	_aura.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_aura.material_override = _aura_mat
	add_child(_aura)


func _process(delta: float) -> void:
	if collected:
		return
	_t += delta
	if _gem != null:
		_gem.rotation.y += delta * 2.1
		_gem.position.y = _base_gem_y + sin(_t * 3.0) * 0.08
	if _light != null:
		_light.light_energy = 1.3 + sin(_t * 3.0) * 0.35


static func _make_gradient(offsets: Array, colors: Array) -> Gradient:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array(offsets)
	g.colors = PackedColorArray(colors)
	return g


static func _radial_orb_texture() -> GradientTexture2D:
	var orb_tex := GradientTexture2D.new()
	orb_tex.width = 64
	orb_tex.height = 64
	orb_tex.fill = GradientTexture2D.FILL_RADIAL
	orb_tex.fill_from = Vector2(0.5, 0.5)
	orb_tex.fill_to = Vector2(0.5, 0.04)
	orb_tex.gradient = _make_gradient(
		[0.0, 0.35, 0.72, 1.0],
		[Color(1, 1, 1, 1), Color(1, 1, 1, 0.75), Color(1, 1, 1, 0.2), Color(1, 1, 1, 0.0)]
	)
	return orb_tex


func _spawn_shockwave() -> void:
	var sw_sh := Shader.new()
	sw_sh.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, depth_test_disabled;

uniform float alpha_scale = 1.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	if (r > 1.0 || r < 0.35) {
		discard;
	}
	float ring = smoothstep(0.60, 0.78, r) * (1.0 - smoothstep(0.84, 0.99, r));
	vec3 col = mix(vec3(0.28, 0.98, 0.72), vec3(1.0, 0.86, 0.40), smoothstep(0.65, 0.92, r));
	ALBEDO = col * 1.8;
	ALPHA = clamp(ring * alpha_scale, 0.0, 0.95);
}
"""
	var sw_mat := ShaderMaterial.new()
	sw_mat.shader = sw_sh
	sw_mat.render_priority = 115

	var sw := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(2.2, 2.2)
	sw.mesh = pm
	sw.position.y = 0.08
	sw.scale = Vector3(0.35, 1.0, 0.35)
	sw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sw.material_override = sw_mat
	add_child(sw)

	var stw := create_tween().set_parallel(true)
	stw.tween_property(sw, "scale", Vector3(3.2, 1.0, 3.2), 0.65).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	stw.tween_method(func(v: float) -> void: sw_mat.set_shader_parameter("alpha_scale", v), 1.0, 0.0, 0.65)
	stw.chain().tween_callback(sw.queue_free)


func _spawn_loot_beam() -> void:
	var beam_sh := Shader.new()
	beam_sh.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never;

uniform float alpha_scale = 0.0;

void fragment() {
	float fresnel = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 1.7);
	float v_fade = smoothstep(0.0, 0.14, UV.y) * (1.0 - smoothstep(0.32, 1.0, UV.y));
	float shimmer = 0.78 + 0.22 * sin(UV.y * 18.0 - TIME * 8.0);
	vec3 jade = vec3(0.26, 0.98, 0.72);
	vec3 gold = vec3(1.0, 0.86, 0.40);
	ALBEDO = mix(jade, gold, fresnel * 0.55) * 1.7;
	ALPHA = clamp((0.18 + fresnel * 0.75) * v_fade * shimmer * alpha_scale, 0.0, 0.95);
}
"""
	var bm := ShaderMaterial.new()
	bm.shader = beam_sh
	bm.render_priority = 113

	var beam := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.32
	cyl.bottom_radius = 0.62
	cyl.height = 8.5
	cyl.radial_segments = 24
	cyl.cap_top = false
	cyl.cap_bottom = false
	beam.mesh = cyl
	beam.position.y = 4.25
	beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	beam.material_override = bm
	add_child(beam)

	var btw := create_tween()
	btw.tween_method(func(v: float) -> void: bm.set_shader_parameter("alpha_scale", v), 0.0, 1.0, 0.12)
	btw.tween_interval(0.08)
	var fade := btw.parallel()
	fade.tween_method(func(v: float) -> void: bm.set_shader_parameter("alpha_scale", v), 1.0, 0.0, 0.95)
	fade.tween_property(beam, "scale", Vector3(0.35, 1.15, 0.35), 0.95).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	btw.tween_callback(beam.queue_free)


func _spawn_particle_fountains(orb_tex: Texture2D) -> void:
	# 1) Arcing gold coins & jade gem burst under real gravity
	var coins := GPUParticles3D.new()
	coins.emitting = true
	coins.one_shot = true
	coins.explosiveness = 0.9
	coins.amount = 36
	coins.lifetime = 0.95
	var cpm := ParticleProcessMaterial.new()
	cpm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	cpm.emission_box_extents = Vector3(0.28, 0.08, 0.2)
	cpm.direction = Vector3(0.0, 1.0, 0.0)
	cpm.spread = 42.0
	cpm.initial_velocity_min = 4.2
	cpm.initial_velocity_max = 7.0
	cpm.gravity = Vector3(0.0, -11.0, 0.0)
	cpm.scale_min = 0.55
	cpm.scale_max = 1.15
	var scale_curve := Curve.new()
	scale_curve.add_point(Vector2(0.0, 1.0))
	scale_curve.add_point(Vector2(0.7, 0.85))
	scale_curve.add_point(Vector2(1.0, 0.05))
	var scale_tex := CurveTexture.new()
	scale_tex.curve = scale_curve

	var cgrad_tex := GradientTexture1D.new()
	cgrad_tex.gradient = _make_gradient(
		[0.0, 0.45, 1.0],
		[Color(1.0, 0.90, 0.42, 1.0), Color(0.35, 0.98, 0.72, 0.95), Color(0.98, 0.80, 0.32, 0.0)]
	)
	cpm.color_ramp = cgrad_tex
	cpm.scale_curve = scale_tex
	coins.process_material = cpm

	var cq := QuadMesh.new()
	cq.size = Vector2(0.24, 0.24)
	var cmat := StandardMaterial3D.new()
	cmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	cmat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	cmat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	cmat.vertex_color_use_as_albedo = true
	cmat.albedo_texture = orb_tex
	cmat.texture_repeat = false
	cmat.no_depth_test = true
	cq.material = cmat
	coins.draw_pass_1 = cq
	coins.position = Vector3(0.0, 0.52, 0.0)
	add_child(coins)

	# 2) Buoyant rising starlight motes spiraling up the beam
	var sparks := GPUParticles3D.new()
	sparks.emitting = true
	sparks.one_shot = true
	sparks.explosiveness = 0.65
	sparks.amount = 24
	sparks.lifetime = 1.15
	var spm := ParticleProcessMaterial.new()
	spm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	spm.emission_ring_radius = 0.48
	spm.emission_ring_inner_radius = 0.1
	spm.emission_ring_height = 0.12
	spm.emission_ring_axis = Vector3(0, 1, 0)
	spm.direction = Vector3(0, 1, 0)
	spm.spread = 18.0
	spm.initial_velocity_min = 2.6
	spm.initial_velocity_max = 4.8
	spm.gravity = Vector3(0.0, 0.6, 0.0)
	spm.damping_min = 0.8
	spm.damping_max = 1.4
	spm.scale_min = 0.45
	spm.scale_max = 1.05
	var sgrad_tex := GradientTexture1D.new()
	sgrad_tex.gradient = _make_gradient(
		[0.0, 0.40, 1.0],
		[Color(1.0, 0.95, 0.68, 1.0), Color(0.32, 0.98, 0.74, 0.90), Color(0.20, 0.85, 0.62, 0.0)]
	)
	spm.color_ramp = sgrad_tex
	spm.scale_curve = scale_tex
	sparks.process_material = spm

	var sq := QuadMesh.new()
	sq.size = Vector2(0.24, 0.24)
	sq.material = cmat
	sparks.draw_pass_1 = sq
	sparks.position = Vector3(0.0, 0.48, 0.0)
	add_child(sparks)


func play_collect_fx() -> void:
	collected = true

	# Layer 1: Chest squash-pop, -105° lid fling & OmniLight3D spike
	if _body != null:
		var btw := create_tween()
		btw.tween_property(_body, "scale", Vector3(1.22, 0.82, 1.22), 0.08).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		btw.tween_property(_body, "scale", Vector3(0.96, 1.14, 0.96), 0.12).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		btw.tween_property(_body, "scale", Vector3.ONE, 0.12)
		btw.tween_interval(0.53)
		btw.tween_property(_body, "scale", Vector3.ZERO, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	if _lid != null:
		create_tween().tween_property(_lid, "rotation:x", deg_to_rad(-105.0), 0.26).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	if _light != null:
		_light.omni_range = 6.0
		var ltw := create_tween()
		ltw.tween_property(_light, "light_energy", 7.5, 0.12)
		ltw.tween_property(_light, "light_energy", 0.0, 0.85).set_delay(0.15)

	# Layer 2: Depth-safe ground shockwave & aura burst
	_spawn_shockwave()
	if _aura != null and _aura_mat != null:
		var atw := create_tween().set_parallel(true)
		atw.tween_property(_aura, "scale", Vector3(2.4, 1.0, 2.4), 0.65).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		atw.tween_method(func(v: float) -> void: _aura_mat.set_shader_parameter("alpha_boost", v), 1.1, 0.0, 0.65)

	# Layer 3: Focused chest-scaled loot light pillar
	_spawn_loot_beam()

	# Layer 4: Dual particle fountains & spinning octahedron ascent
	_spawn_particle_fountains(_radial_orb_texture())
	if _gem != null:
		var gtw := create_tween().set_parallel(true)
		gtw.tween_property(_gem, "scale", Vector3.ONE * 1.65, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		gtw.tween_property(_gem, "position:y", 2.5, 0.85).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		gtw.tween_property(_gem, "rotation:y", _gem.rotation.y + TAU * 3.0, 0.85)
		gtw.tween_property(_gem, "scale", Vector3.ZERO, 0.30).set_delay(0.65)

	# Layer 5: Elastic pop-in "+N Jade" banner & cleanup
	var lbl := Label3D.new()
	lbl.text = "+%d Jade" % jade_amount
	lbl.font_size = 68
	lbl.pixel_size = 0.013
	lbl.modulate = Color(0.55, 1.0, 0.80)
	lbl.outline_modulate = Color(0.03, 0.14, 0.09)
	lbl.outline_size = 14
	lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lbl.no_depth_test = true
	lbl.position = Vector3(0.0, 1.2, 0.0)
	lbl.scale = Vector3.ONE * 0.25
	add_child(lbl)

	var ptw := create_tween()
	ptw.tween_property(lbl, "scale", Vector3.ONE * 1.2, 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	ptw.tween_property(lbl, "scale", Vector3.ONE, 0.14)

	var mtw := create_tween().set_parallel(true)
	mtw.tween_property(lbl, "position:y", 3.1, 1.35).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	mtw.tween_property(lbl, "modulate:a", 0.0, 0.45).set_delay(0.90)
	mtw.chain().tween_interval(0.15)
	mtw.chain().tween_callback(queue_free)
