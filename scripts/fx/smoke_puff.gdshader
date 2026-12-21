shader_type spatial;
// Musket smoke: a camera-facing soft puff. Radial falloff broken up by drifting noise, a
// warm-white core thinning to clear edges, and a slight refraction of what is behind it
// (a glassy heat-haze shimmer). Driven per puff by `fade` (1 -> 0 over its life) and `seed`.
render_mode unshaded, depth_draw_never, cull_disabled, blend_mix;

uniform float fade : hint_range(0.0, 1.0) = 1.0;
uniform float seed = 0.0;
uniform vec3 tint : source_color = vec3(0.93, 0.92, 0.88);
uniform float density = 0.55;
uniform float refraction = 0.012;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;

float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float noise(vec2 p) {
	vec2 i = floor(p), f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), u.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), u.x), u.y);
}
float fbm(vec2 p) {
	float v = 0.0, a = 0.5;
	for (int k = 0; k < 4; k++) { v += a * noise(p); p *= 2.03; a *= 0.5; }
	return v;
}

void vertex() {
	// Billboard: keep the quad facing the camera.
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(vec4(length(MODEL_MATRIX[0].xyz), 0, 0, 0), vec4(0, length(MODEL_MATRIX[1].xyz), 0, 0), vec4(0, 0, length(MODEL_MATRIX[2].xyz), 0), vec4(0, 0, 0, 1));
}

void fragment() {
	vec2 c = UV - 0.5;
	float t = TIME * 0.35 + seed * 17.0;
	// Swirl the lookup so the puff rolls as it drifts.
	float ang = seed * 6.283 + t * 0.6;
	vec2 r = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang))) * c;
	float n = fbm(r * 3.2 + vec2(t, -t * 0.7) + seed * 9.0);
	float d = length(c) * 2.0;
	float body = smoothstep(1.0, 0.15, d + (n - 0.5) * 0.75);
	float a = body * density * fade * (0.55 + 0.45 * n);
	// Glassy shimmer: bend the scene behind by the puff's noise.
	vec2 off = (vec2(n, fbm(r * 2.7 - t)) - 0.5) * refraction * body * fade;
	vec3 behind = textureLod(screen_tex, SCREEN_UV + off, 0.0).rgb;
	vec3 smoke = tint * (0.82 + 0.25 * n);
	ALBEDO = mix(behind, smoke, clamp(a * 1.4, 0.0, 1.0));
	ALPHA = clamp(body * fade * 0.95, 0.0, 1.0);
}
