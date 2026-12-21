extends RefCounted
class_name HealFX
## Soft, serene jade-and-gold healing FX (replaces the jagged zapping lines):
##   spark(u): gentle rising radial-glow orb motes around the healed unit.
##   beam(from, to): expanding frosted-glass jade aura ring at the healed unit's feet.

static var _orb_tex: GradientTexture2D


static func _get_orb_tex() -> GradientTexture2D:
	if _orb_tex == null:
		_orb_tex = GradientTexture2D.new()
		_orb_tex.width = 32
		_orb_tex.height = 32
		_orb_tex.fill = GradientTexture2D.FILL_RADIAL
		_orb_tex.fill_from = Vector2(0.5, 0.5)
		_orb_tex.fill_to = Vector2(0.5, 0.0)
		var g := Gradient.new()
		g.set_color(0, Color(1, 1, 1, 1))
		g.add_point(0.45, Color(1, 1, 1, 0.55))
		g.set_color(1, Color(1, 1, 1, 0.0))
		_orb_tex.gradient = g
	return _orb_tex


static func spark(u: Node3D) -> void:
	var tex := _get_orb_tex()
	for i in 4:
		var q := QuadMesh.new()
		q.size = Vector2.ONE * randf_range(0.18, 0.28)
		var mi := MeshInstance3D.new()
		mi.mesh = q
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
		m.albedo_texture = tex
		m.albedo_color = Color(0.42, 0.98, 0.74, 0.85) if i % 2 == 0 else Color(0.98, 0.86, 0.48, 0.75)
		m.no_depth_test = true
		mi.material_override = m
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		u.add_child(mi)
		var ang := randf() * TAU
		var rad := randf_range(0.18, 0.36)
		mi.position = Vector3(cos(ang) * rad, 0.45 + randf() * 0.4, sin(ang) * rad)
		var tw := mi.create_tween().set_parallel(true)
		tw.tween_property(mi, "position:y", mi.position.y + 0.95, 0.95).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		tw.tween_property(mi, "scale", Vector3.ONE * 0.4, 0.95)
		tw.tween_property(m, "albedo_color:a", 0.0, 0.6).set_delay(0.35)
		tw.chain().tween_callback(mi.queue_free)


## Gentle expanding glassmorphic jade-gold aura ring at the healed unit's feet (no zapping lines).
static func beam(_from: Node3D, to: Node3D) -> void:
	if to == null or not is_instance_valid(to):
		return
	var ring := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1.4, 1.4)
	ring.mesh = pm
	ring.position = Vector3(0, 0.08, 0)
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://scripts/fx/glass_aura.gdshader")
	sm.set_shader_parameter("core_color", Color(0.32, 0.96, 0.74, 1.0))
	sm.set_shader_parameter("rim_color", Color(0.98, 0.84, 0.46, 1.0))
	sm.set_shader_parameter("pulse_speed", 4.0)
	sm.set_shader_parameter("alpha_boost", 0.95)
	sm.render_priority = 115
	ring.material_override = sm
	to.add_child(ring)
	ring.scale = Vector3(0.5, 1.0, 0.5)
	var tw := ring.create_tween().set_parallel(true)
	tw.tween_property(ring, "scale", Vector3(1.15, 1.0, 1.15), 0.65).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_method(func(v: float) -> void: sm.set_shader_parameter("alpha_boost", v), 0.95, 0.0, 0.65)
	tw.chain().tween_callback(ring.queue_free)
