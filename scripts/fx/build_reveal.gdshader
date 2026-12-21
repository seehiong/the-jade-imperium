shader_type spatial;
// Construction reveal: the building's albedo is shown only below `clip_y` (world space, metres
// above the building's base); a glowing gold band marks the line being built.
render_mode cull_disabled;

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform bool use_texture = true;
uniform float base_y = 0.0;
uniform float clip_y = 0.0;
uniform float band = 0.12;
uniform vec4 band_color : source_color = vec4(1.0, 0.78, 0.32, 1.0);

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	float h = world_pos.y - base_y;
	if (h > clip_y) {
		discard;
	}
	vec4 c = use_texture ? texture(albedo_tex, UV) * albedo_color : albedo_color;
	ALBEDO = c.rgb;
	ROUGHNESS = 0.85;
	float edge = 1.0 - smoothstep(0.0, band, clip_y - h);
	EMISSION = band_color.rgb * edge * 2.2;
}
