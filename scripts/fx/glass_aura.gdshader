shader_type spatial;
render_mode unshaded, cull_disabled, blend_mix, depth_draw_never;

uniform vec4 core_color : source_color = vec4(0.32, 0.96, 0.74, 1.0);
uniform vec4 rim_color : source_color = vec4(0.98, 0.82, 0.44, 1.0);
uniform float pulse_speed = 2.6;
uniform float alpha_boost = 1.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	if (r > 1.0) {
		discard;
	}
	float ang = atan(p.y, p.x);
	float pulse = 0.5 + 0.5 * sin(TIME * pulse_speed);

	// Soft frosted-glass base glow fading at outer edge
	float glass_disc = smoothstep(0.22, 0.52, r) * (1.0 - smoothstep(0.68, 0.96, r)) * 0.18;
	// Glowing outer halo rim
	float outer_ring = smoothstep(0.84, 0.90, r) * (1.0 - smoothstep(0.94, 0.99, r));

	// Two counter-rotating segmented filigree rings
	float seg1 = smoothstep(0.15, 0.65, sin(ang * 6.0 + TIME * 2.2) * 0.5 + 0.5);
	float ring1 = smoothstep(0.70, 0.735, r) * (1.0 - smoothstep(0.755, 0.79, r)) * seg1;
	float seg2 = smoothstep(0.25, 0.75, sin(ang * 8.0 - TIME * 1.5) * 0.5 + 0.5);
	float ring2 = smoothstep(0.56, 0.59, r) * (1.0 - smoothstep(0.61, 0.64, r)) * seg2;

	// 4 cardinal compass ticks around the outer halo
	float c4 = pow(abs(cos(ang * 2.0)), 22.0);
	float compass_ticks = c4 * smoothstep(0.78, 0.85, r) * (1.0 - smoothstep(0.95, 1.0, r));

	// Periodic outward radial energy ripple
	float wave_r = mix(0.45, 0.96, fract(TIME * 0.55));
	float ripple = exp(-abs(r - wave_r) * 32.0) * (1.0 - smoothstep(0.80, 0.97, wave_r)) * 0.42;

	float grad_t = clamp(r * 0.75 + 0.2 * sin(ang * 2.0 - TIME * 1.2), 0.0, 1.0);
	vec3 col = mix(core_color.rgb, rim_color.rgb, grad_t);
	col = mix(col, vec3(1.0, 0.96, 0.80), compass_ticks * 0.65);

	float alpha = (glass_disc + outer_ring * (0.72 + 0.25 * pulse) + ring1 * 0.72 + ring2 * 0.55 + compass_ticks * 0.85 + ripple) * alpha_boost;

	ALBEDO = col * (1.28 + 0.35 * pulse);
	ALPHA = clamp(alpha, 0.0, 0.95);
}
