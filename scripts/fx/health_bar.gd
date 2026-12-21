extends MeshInstance3D
class_name HealthBar
## Floating health bar over a unit or building: a billboard quad drawn by a tiny shader
## (dark frame, coloured fill, red when low). Shown while damaged or selected.
##   var bar := HealthBar.create(1.2, 2.3, false); add_child(bar); bar.set_value(hp, max_hp)

const SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_test_disabled, shadows_disabled;
uniform float fill = 1.0;
uniform vec4 colour : source_color = vec4(0.35, 0.85, 0.35, 1.0);
void vertex() {
	// Billboard: keep the quad facing the camera.
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}
void fragment() {
	vec2 uv = UV;
	float edge = step(uv.x, 0.04) + step(0.96, uv.x) + step(uv.y, 0.16) + step(0.84, uv.y);
	vec3 c = uv.x < fill ? colour.rgb : vec3(0.12, 0.08, 0.06);
	c = mix(c, vec3(0.04, 0.03, 0.02), clamp(edge, 0.0, 1.0));
	ALBEDO = c;
}
"""

static var _shader: Shader
var _mat: ShaderMaterial
var _enemy := false


static func create(width: float, height_above: float, enemy: bool) -> HealthBar:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	var b := HealthBar.new()
	var q := QuadMesh.new()
	q.size = Vector2(width, maxf(0.12, width * 0.11))
	b.mesh = q
	b.position.y = height_above
	b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	b._enemy = enemy
	b._mat = ShaderMaterial.new()
	b._mat.shader = _shader
	b._mat.render_priority = 10
	b.material_override = b._mat
	b.visible = false
	return b


func set_value(hp: int, max_hp: int) -> void:
	var f := clampf(float(hp) / float(maxi(max_hp, 1)), 0.0, 1.0)
	_mat.set_shader_parameter("fill", f)
	var col := TeamColors.ENEMY_UI if _enemy else (Color(0.40, 0.82, 0.36) if f > 0.35 else Color(0.90, 0.30, 0.20))
	_mat.set_shader_parameter("colour", col)
