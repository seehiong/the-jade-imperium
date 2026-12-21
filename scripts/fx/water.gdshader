shader_type spatial;
// River / lake surface for RTSTerrain: deep-to-shallow tint from the depth behind it,
// drifting ripples in the normal, a soft foam line where it meets the bank.
render_mode blend_mix, depth_draw_opaque, cull_back, specular_schlick_ggx;

uniform vec3 shallow : source_color = vec3(0.30, 0.56, 0.60);
uniform vec3 deep : source_color = vec3(0.08, 0.24, 0.36);
uniform float depth_fade = 0.5;
uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;

float wave(vec2 p, float t) {
	return sin(p.x * 1.7 + t * 1.1) * 0.5 + sin(p.y * 2.3 - t * 0.9) * 0.35 + sin((p.x + p.y) * 3.1 + t * 1.6) * 0.15;
}

void fragment() {
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float t = TIME;
	float e = 0.05;
	vec2 q = wp.xz;
	// Gentle ripples: two wave sets, the slope taken by finite differences and scaled down
	// so the surface reads as calm river water, not a pattern of dents.
	float h = wave(q, t) + 0.5 * wave(q * 2.7 + 13.0, t * 1.4);
	float hx = wave(q + vec2(e, 0.0), t) + 0.5 * wave((q + vec2(e, 0.0)) * 2.7 + 13.0, t * 1.4);
	float hz = wave(q + vec2(0.0, e), t) + 0.5 * wave((q + vec2(0.0, e)) * 2.7 + 13.0, t * 1.4);
	vec3 n = normalize(vec3(-(hx - h) / e * 0.06, 1.0, -(hz - h) / e * 0.06));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	float d = texture(depth_tex, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d * 2.0 - 1.0, 1.0);
#else
	vec4 behind = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
#endif
	behind.xyz /= behind.w;
	float thickness = clamp((VERTEX.z - behind.z) / depth_fade, 0.0, 1.0);
	float foam = 1.0 - smoothstep(0.0, 0.12, VERTEX.z - behind.z);
	ALBEDO = mix(shallow, deep, thickness) + foam * 0.12;
	ALPHA = mix(0.55, 0.92, thickness);
	ROUGHNESS = 0.08;
	SPECULAR = 0.6;
}
