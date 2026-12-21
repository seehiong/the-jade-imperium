shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform float water_level = -0.25;
uniform vec3 cliff_color : source_color = vec3(0.36, 0.34, 0.31);
uniform vec3 wet_tint : source_color = vec3(0.48, 0.44, 0.38);

varying vec3 v_world_pos;
varying vec3 v_world_normal;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(17.1, 31.7);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 wp = v_world_pos.xz;
	vec3 base = COLOR.rgb;

	// Multi-scale procedural ground detail (macro variation + medium patches + fine grain).
	float macro = fbm(wp * 0.06);
	float med = fbm(wp * 0.38);
	float fine = vnoise(wp * 2.4);

	// Modulate albedo with warm/cool organic variation so fields never look flat.
	vec3 warm_shift = mix(vec3(0.90, 0.94, 0.88), vec3(1.10, 1.05, 0.92), macro);
	float detail = 0.86 + 0.18 * med + 0.10 * (fine - 0.5);
	vec3 col = base * warm_shift * detail;

	// Automatic cliff rock on steep slopes with horizontal strata.
	float slope = 1.0 - clamp(v_world_normal.y, 0.0, 1.0);
	float cliff_mask = smoothstep(0.16, 0.42, slope);
	float strata = 0.82 + 0.30 * vnoise(vec2(wp.x * 0.35 + wp.y * 0.35, v_world_pos.y * 2.2));
	col = mix(col, cliff_color * strata, cliff_mask);

	// Wet shoreline darkening near water_level.
	float shore = 1.0 - smoothstep(water_level - 0.15, water_level + 0.45, v_world_pos.y);
	col = mix(col, col * wet_tint * 1.35, shore * 0.65);

	ALBEDO = col;
	ROUGHNESS = mix(0.90 - 0.08 * fine, 0.38, shore * 0.75);
	METALLIC = 0.0;
	SPECULAR = mix(0.18, 0.45, shore * 0.7);
}
