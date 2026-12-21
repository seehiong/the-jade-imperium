shader_type spatial;
// Waving pennant: the cloth's left edge (UV.x = 0) is pinned to the pole; the wave grows
// toward the free end. Drawn procedurally: crimson field, gold border and sun disc.
render_mode cull_disabled, blend_mix;  // transparent pass, so it can sort above the fog overlay

uniform vec4 cloth_color : source_color = vec4(0.70, 0.12, 0.10, 1.0);
uniform vec4 trim_color : source_color = vec4(0.95, 0.76, 0.32, 1.0);
uniform float amplitude = 0.16;
uniform float frequency = 7.0;
uniform float speed = 5.5;
// Emblem on the pennant: 0 none (rally point), 1 crossed swords (attack), 2 pick (gather),
// 3 hammer (build), 4 arrow (move, attack-move). Drawn in the trim colour.
uniform int emblem = 0;
// Optional settlement sigil texture (replaces procedural disc when use_sigil = true).
uniform sampler2D sigil_tex : source_color, filter_linear;
uniform bool use_sigil = false;

void vertex() {
	float k = UV.x;  // 0 at the pole, 1 at the tip
	float w = sin(UV.x * frequency - TIME * speed) * amplitude * k;
	VERTEX.z += w;
	VERTEX.y += sin(UV.x * frequency * 0.5 - TIME * speed * 0.8) * amplitude * 0.25 * k;
	// Approximate the bent surface's normal for shading.
	NORMAL = normalize(vec3(-cos(UV.x * frequency - TIME * speed) * amplitude * k * frequency * 0.3, 0.0, 1.0));
}

void fragment() {
	vec2 uv = UV;
	// Swallowtail: notch cut into the free end.
	if (uv.x > 0.82 && abs(uv.y - 0.5) < (uv.x - 0.82) * 1.6) {
		discard;
	}
	vec3 c = cloth_color.rgb;
	float border = step(uv.y, 0.09) + step(0.91, uv.y) + step(uv.x, 0.06);
	vec2 d = (uv - vec2(0.38, 0.5)) * vec2(1.6, 1.0);
	float r = length(d);
	float disc = step(r, 0.22) * (1.0 - step(r, 0.15)) + step(r, 0.08);
	float glyph = 0.0;
	if (emblem > 0) {
		float dx = d.x * 1.25;
		float dy = d.y * 1.25;
		if (emblem == 1) {
			float a = min(abs(dx - dy), abs(dx + dy));
			glyph = step(a, 0.06) * step(abs(dx), 0.2) * step(abs(dy), 0.2);
		} else if (emblem == 2) {
			glyph = max(step(abs(dx), 0.05) * step(abs(dy), 0.2), step(abs(dy - 0.17), 0.05) * step(abs(dx), 0.18));
		} else if (emblem == 3) {
			glyph = max(step(abs(dx - dy), 0.06) * step(abs(dx), 0.17), step(abs(dx - 0.15), 0.08) * step(abs(dy - 0.15), 0.08));
		} else {
			float shaft = step(abs(dy), 0.05) * step(-0.18, dx) * step(dx, 0.1);
			float head = step(abs(abs(dy) - (0.18 - dx)), 0.06) * step(0.0, dx) * step(dx, 0.2);
			glyph = max(shaft, head);
		}
	}
	// An emblem or settlement sigil texture replaces the plain sun disc.
	if (use_sigil) {
		// Left half of the sigil sheet holds the centered emblem on white background;
		// key out near-white background pixels so only the crest & gold border show.
		vec2 suv = (uv - vec2(0.10, 0.14)) / vec2(0.56, 0.72);
		if (suv.x >= 0.0 && suv.x <= 1.0 && suv.y >= 0.0 && suv.y <= 1.0) {
			vec2 sheet_uv = vec2(suv.x * 0.44 + 0.04, suv.y * 0.80 + 0.10);
			vec4 s = texture(sigil_tex, sheet_uv);
			float lum = dot(s.rgb, vec3(0.299, 0.587, 0.114));
			float sat = max(s.r, max(s.g, s.b)) - min(s.r, min(s.g, s.b));
			float bg_mask = smoothstep(0.86, 0.96, lum) * (1.0 - smoothstep(0.05, 0.16, sat));
			c = mix(c, s.rgb, s.a * (1.0 - bg_mask));
		}
		c = mix(c, trim_color.rgb, clamp(border, 0.0, 1.0));
	} else {
		c = mix(c, trim_color.rgb, clamp(border + (emblem > 0 ? 0.0 : disc) + glyph, 0.0, 1.0));
	}
	// Folds: darker in the wave troughs.
	c *= 0.82 + 0.18 * sin(uv.x * 7.0 - TIME * 5.5);
	ALBEDO = c;
	ROUGHNESS = 0.9;
}
