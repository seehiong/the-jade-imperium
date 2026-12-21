extends Node3D
class_name RallyFlag
## Depth-safe RTS rally-point beacon: terrain-conformant glowing waypoint disc with
## inward-contracting ripples, counter-rotating tactical arcs, vertical spire, and faceted jade octahedron.

var _root: Node3D
var _disc: MeshInstance3D
var _spire: MeshInstance3D
var _crystal: MeshInstance3D
var _disc_mat: ShaderMaterial
var _spire_mat: ShaderMaterial
var _crystal_mat: ShaderMaterial
var _t: float = 0.0


static func build_octahedron_mesh(radius: float, half_height: float) -> ArrayMesh:
	var top := Vector3(0.0, half_height, 0.0)
	var bot := Vector3(0.0, -half_height, 0.0)
	var ring: Array[Vector3] = [
		Vector3(radius, 0.0, 0.0),
		Vector3(0.0, 0.0, -radius),
		Vector3(-radius, 0.0, 0.0),
		Vector3(0.0, 0.0, radius),
	]
	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	for i in 4:
		var a: Vector3 = ring[i]
		var b: Vector3 = ring[(i + 1) % 4]
		_add_octa_tri(verts, norms, uvs, top, a, b)
		_add_octa_tri(verts, norms, uvs, bot, b, a)
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _add_octa_tri(verts: PackedVector3Array, norms: PackedVector3Array, uvs: PackedVector2Array, a: Vector3, b: Vector3, c: Vector3) -> void:
	var mid := (a + b + c) / 3.0
	var n := (b - a).cross(c - a).normalized()
	if n.dot(mid) < 0.0:
		n = -n
	verts.append(a)
	verts.append(b)
	verts.append(c)
	norms.append(n)
	norms.append(n)
	norms.append(n)
	uvs.append(Vector2(0.5, 0.0))
	uvs.append(Vector2(0.0, 1.0))
	uvs.append(Vector2(1.0, 1.0))


func _init() -> void:
	_root = Node3D.new()
	add_child(_root)

	# Depth-disabled ground beacon disc so sloped terrain never slices through it
	var disc_sh := Shader.new()
	disc_sh.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, depth_test_disabled;

uniform vec4 core_color : source_color = vec4(0.28, 0.96, 0.74, 1.0);
uniform vec4 rim_color : source_color = vec4(0.98, 0.82, 0.44, 1.0);
uniform float pulse_speed = 3.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	if (r > 1.0) {
		discard;
	}
	float ang = atan(p.y, p.x);
	float pulse = 0.5 + 0.5 * sin(TIME * pulse_speed);

	// Soft luminous base disc
	float base_glow = (1.0 - smoothstep(0.0, 0.92, r)) * 0.14;
	// Outer golden halo rim + 4 cardinal compass notches
	float outer_ring = smoothstep(0.85, 0.90, r) * (1.0 - smoothstep(0.94, 0.99, r));
	float notches = pow(abs(cos(ang * 2.0)), 24.0) * smoothstep(0.76, 0.84, r) * (1.0 - smoothstep(0.95, 1.0, r));
	// Counter-rotating segmented tactical arc
	float seg = smoothstep(0.2, 0.7, sin(ang * 6.0 + TIME * 2.2) * 0.5 + 0.5);
	float inner_arc = smoothstep(0.62, 0.66, r) * (1.0 - smoothstep(0.70, 0.74, r)) * seg;
	// Inward-contracting waypoint ripples drawing the eye toward the center
	float ripple_phase = fract(r * 2.5 + TIME * 1.6);
	float ripples = smoothstep(0.0, 0.25, ripple_phase) * (1.0 - smoothstep(0.25, 0.65, ripple_phase)) * (1.0 - smoothstep(0.55, 0.82, r)) * 0.45;
	float center_dot = (1.0 - smoothstep(0.0, 0.16, r)) * (0.55 + 0.25 * pulse);

	vec3 col = mix(core_color.rgb, rim_color.rgb, clamp(r * 0.85, 0.0, 1.0));
	col = mix(col, vec3(1.0, 0.96, 0.82), notches * 0.6 + center_dot * 0.5);
	float alpha = base_glow + outer_ring * (0.78 + 0.22 * pulse) + notches * 0.85 + inner_arc * 0.72 + ripples + center_dot;

	ALBEDO = col * (1.3 + 0.3 * pulse);
	ALPHA = clamp(alpha, 0.0, 0.95);
}
"""
	_disc_mat = ShaderMaterial.new()
	_disc_mat.shader = disc_sh
	_disc_mat.render_priority = 110

	_disc = MeshInstance3D.new()
	var qm := PlaneMesh.new()
	qm.size = Vector2(2.2, 2.2)
	_disc.mesh = qm
	_disc.position.y = 0.06
	_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_disc.material_override = _disc_mat
	_root.add_child(_disc)

	# Vertical translucent beacon spire
	var spire_sh := Shader.new()
	spire_sh.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, depth_test_disabled;

uniform vec4 core_color : source_color = vec4(0.28, 0.96, 0.74, 1.0);
uniform vec4 rim_color : source_color = vec4(0.98, 0.82, 0.44, 1.0);

void fragment() {
	float fresnel = pow(1.0 - abs(dot(normalize(NORMAL), normalize(VIEW))), 1.6);
	float v_fade = smoothstep(0.0, 0.14, UV.y) * (1.0 - smoothstep(0.25, 1.0, UV.y));
	float shimmer = 0.75 + 0.25 * sin(UV.y * 10.0 - TIME * 4.5);
	vec3 col = mix(core_color.rgb, rim_color.rgb, UV.y * 0.65);
	ALBEDO = col * 1.4;
	ALPHA = clamp((0.15 + fresnel * 0.65) * v_fade * shimmer * 0.75, 0.0, 0.9);
}
"""
	_spire_mat = ShaderMaterial.new()
	_spire_mat.shader = spire_sh
	_spire_mat.render_priority = 111

	_spire = MeshInstance3D.new()
	var sm := CylinderMesh.new()
	sm.top_radius = 0.03
	sm.bottom_radius = 0.14
	sm.height = 1.35
	sm.radial_segments = 20
	sm.cap_top = false
	sm.cap_bottom = false
	_spire.mesh = sm
	_spire.position.y = 0.70
	_spire.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_spire.material_override = _spire_mat
	_root.add_child(_spire)

	# Faceted glowing jade-gold octahedron crystal
	var crys_sh := Shader.new()
	crys_sh.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, depth_test_disabled;

uniform vec4 core_color : source_color = vec4(0.28, 0.96, 0.74, 1.0);
uniform vec4 rim_color : source_color = vec4(0.98, 0.86, 0.48, 1.0);

void fragment() {
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	float light = 0.48 + 0.52 * clamp(dot(n, normalize(vec3(0.45, 0.72, 0.53))), 0.0, 1.0);
	float fresnel = pow(1.0 - abs(dot(n, v)), 2.2);
	vec3 col = mix(core_color.rgb * light, rim_color.rgb, fresnel * 0.72);
	col += vec3(0.25, 0.40, 0.30) * pow(max(0.0, dot(n, v)), 4.0);
	ALBEDO = col * 1.35;
	ALPHA = 0.92;
}
"""
	_crystal_mat = ShaderMaterial.new()
	_crystal_mat.shader = crys_sh
	_crystal_mat.render_priority = 112

	_crystal = MeshInstance3D.new()
	_crystal.mesh = build_octahedron_mesh(0.17, 0.24)
	_crystal.position.y = 0.62
	_crystal.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_crystal.material_override = _crystal_mat
	_root.add_child(_crystal)

	visible = false


func _process(delta: float) -> void:
	if not visible:
		return
	_t += delta
	if _crystal != null:
		_crystal.rotation.y += delta * 2.1
		_crystal.position.y = 0.62 + sin(_t * 3.2) * 0.09


func set_colour(_cloth: Color, ring: Color) -> void:
	if _disc_mat != null:
		_disc_mat.set_shader_parameter("rim_color", ring)
	if _spire_mat != null:
		_spire_mat.set_shader_parameter("rim_color", ring)
	if _crystal_mat != null:
		_crystal_mat.set_shader_parameter("rim_color", ring)


func set_emblem(_e: int) -> void:
	pass


func place(pos: Vector3, animate: bool) -> void:
	var g := get_tree().get_first_node_in_group("rts_game") as RTSGame
	if g != null:
		pos.y = g.unit_ground_height(pos)
	global_position = pos
	visible = true
	if not animate:
		_root.scale = Vector3.ONE
		return
	_root.scale = Vector3(1.4, 0.2, 1.4)
	create_tween().tween_property(_root, "scale", Vector3.ONE, 0.32).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
