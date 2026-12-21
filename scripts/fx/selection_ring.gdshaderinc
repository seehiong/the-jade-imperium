// Shared body of selection_ring.gdshader and selection_ring_overlay.gdshader.

uniform vec4 tint : source_color = vec4(0.28, 0.88, 0.56, 1.0);
uniform float opacity = 0.9;
uniform float phase = 0.0;
uniform float speed = 0.75;
// Ring line width as a share of the radius: thin for buildings, bolder for small units.
uniform float width = 0.022;
uniform float segments = 12.0;

void fragment() {
	float t = TIME * speed + phase;
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float a = atan(p.y, p.x);
	float ring_radius = 0.72 + 0.015 * sin(t * 1.6);
	float ring_edge = 1.0 - smoothstep(width, width + 0.014, abs(r - ring_radius));

	// Rotating main segmented arcs
	float a_main = a + t * 0.65;
	float sector_pos = fract((a_main + PI) / TAU * segments);
	float arc_gate = smoothstep(0.06, 0.13, sector_pos) * (1.0 - smoothstep(0.80, 0.88, sector_pos));
	float arc = ring_edge * arc_gate;

	// Counter-rotating sharp outer diamond/chevron rune ticks
	float a_rune = a - t * 0.45;
	float sector_size = TAU / segments;
	float rune_angle = mod(a_rune + sector_size * 0.5, sector_size) - sector_size * 0.5;
	float rune_x = sin(rune_angle) * r;
	float rune_y = r - (ring_radius + 0.095);
	float rune_d = abs(rune_x) / 0.032 + abs(rune_y) / 0.052;
	float runes = (1.0 - smoothstep(0.65, 1.0, rune_d));

	// Outward-expanding sonar pulse wave
	float wave_prog = fract(t * 0.55);
	float wave_r = mix(0.42, ring_radius + 0.14, wave_prog);
	float wave_fade = sin(wave_prog * PI);
	float sonar = exp(-abs(r - wave_r) * 34.0) * wave_fade * 0.42;

	// Twin opposite orbiting specular glints
	float glint = pow(abs(cos(a - t * 1.1)), 14.0) * ring_edge;
	float radial_glow = exp(-abs(r - ring_radius) * 26.0) * 0.18;
	float inner_echo = (1.0 - smoothstep(0.008, 0.02, abs(r - (ring_radius - 0.055)))) * 0.16;

	float breath = 0.84 + 0.16 * sin(t * 2.1 + a * 2.0);
	float alpha = (arc * 0.85 + glint * 1.05 + radial_glow + inner_echo + runes * 0.78 + sonar) * breath * opacity;
	vec3 colour = mix(tint.rgb, vec3(1.0, 0.97, 0.88), clamp(glint * 0.65 + sonar * 0.5, 0.0, 0.75));
	ALBEDO = colour;
	EMISSION = colour * (0.75 + glint * 2.1 + runes * 0.65 + sonar * 0.8);
	ALPHA = clamp(alpha, 0.0, 0.95);
}
