extends Node3D
class_name OrderMarker
## Futuristic glassmorphic ground pulse for right-click orders:
##   MOVE         jade-gold   (walk here)
##   ATTACK_MOVE  crimson     (fight on the way)
##   ATTACK       crimson     (strike this foe)
##   GATHER       emerald     (work this resource)
##   BUILD        amber-gold  (raise this site)

enum Kind { MOVE, ATTACK_MOVE, ATTACK, GATHER, BUILD }

const LIFE := 0.85
const OVERLAY_PRIORITY := 120

var _disc: MeshInstance3D
var _mat: ShaderMaterial
var _t := -1.0


func _init() -> void:
	visible = false
	var sh := Shader.new()
	sh.code = """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never, depth_test_disabled;

uniform vec4 core_color : source_color = vec4(0.32, 0.96, 0.74, 1.0);
uniform vec4 rim_color : source_color = vec4(0.98, 0.82, 0.44, 1.0);
uniform float pulse_speed = 6.0;
uniform float alpha_boost = 1.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	if (r > 1.0) {
		discard;
	}
	float ang = atan(p.y, p.x);
	float pulse = 0.5 + 0.5 * sin(TIME * pulse_speed);
	float glass_disc = (1.0 - smoothstep(0.0, 0.92, r)) * 0.16;
	float outer_ring = smoothstep(0.82, 0.91, r) * (1.0 - smoothstep(0.95, 1.0, r));
	float seg = 0.55 + 0.45 * sin(ang * 4.0 + TIME * 2.2);
	float inner_ring = smoothstep(0.62, 0.67, r) * (1.0 - smoothstep(0.71, 0.75, r)) * seg;
	vec3 col = mix(core_color.rgb, rim_color.rgb, clamp(r * 0.8, 0.0, 1.0));
	float alpha = (glass_disc + outer_ring * (0.8 + 0.2 * pulse) + inner_ring * 0.7) * alpha_boost;
	ALBEDO = col * (1.35 + 0.3 * pulse);
	ALPHA = clamp(alpha, 0.0, 0.95);
}
"""
	_mat = ShaderMaterial.new()
	_mat.shader = sh
	_mat.render_priority = OVERLAY_PRIORITY

	_disc = MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(1.8, 1.8)
	_disc.mesh = pm
	_disc.position.y = 0.07
	_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_disc.material_override = _mat
	add_child(_disc)


func show_at(pos: Vector3, kind: Kind, _height: float = 0.0) -> void:
	global_position = Vector3(pos.x, pos.y, pos.z)
	var cols := _colours(kind)
	_mat.set_shader_parameter("core_color", cols[0])
	_mat.set_shader_parameter("rim_color", cols[1])
	_mat.set_shader_parameter("alpha_boost", 1.0)
	_disc.scale = Vector3(0.4, 1.0, 0.4)
	_t = 0.0
	visible = true


func _process(delta: float) -> void:
	if _t < 0.0:
		return
	_t += delta
	if _t >= LIFE:
		_t = -1.0
		visible = false
		return
	var p := clampf(_t / LIFE, 0.0, 1.0)
	var s := lerpf(0.45, 1.25, 1.0 - pow(1.0 - p, 2.0))
	_disc.scale = Vector3(s, 1.0, s)
	_mat.set_shader_parameter("alpha_boost", (1.0 - p * p))


static func _colours(kind: Kind) -> Array[Color]:
	match kind:
		Kind.ATTACK_MOVE, Kind.ATTACK:
			return [Color(0.98, 0.25, 0.22), Color(1.0, 0.58, 0.32)]
		Kind.GATHER:
			return [Color(0.24, 0.95, 0.65), Color(0.75, 1.0, 0.65)]
		Kind.BUILD:
			return [Color(0.98, 0.78, 0.32), Color(1.0, 0.95, 0.68)]
	return [Color(0.32, 0.96, 0.74), Color(0.96, 0.82, 0.42)]
