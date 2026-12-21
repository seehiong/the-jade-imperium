// Fog of war, drawn as a full-screen pass after the scene (RTSFog). Each pixel's world
// position comes from the depth buffer; its spot in the fog texture (R = visible now,
// G = explored) decides how dark it gets. Linear filtering plus a small blur gives soft
// edges. Outside the map: dimmed (the border scenery stays readable). Sky: untouched.
shader_type spatial;
render_mode unshaded, depth_draw_never, depth_test_disabled, cull_disabled, shadows_disabled, fog_disabled;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform sampler2D fog_tex : filter_linear;
uniform vec2 map_origin = vec2(0.0);
uniform vec2 map_size = vec2(32.0);
uniform bool revealed = false;
uniform float explored_dim = 0.5;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float depth = texture(depth_tex, SCREEN_UV).r;
#if CURRENT_RENDERER == RENDERER_COMPATIBILITY
	if (revealed || depth >= 0.9999) {
		discard;  // whole map revealed, or sky (OpenGL depth: far plane is 1)
	}
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, depth * 2.0 - 1.0, 1.0);
#else
	if (revealed || depth <= 0.0) {
		discard;  // whole map revealed, or sky (reverse-Z: far plane is 0)
	}
	vec4 ndc = vec4(SCREEN_UV * 2.0 - 1.0, depth, 1.0);
#endif
	vec4 view = INV_PROJECTION_MATRIX * ndc;
	view.xyz /= view.w;
	vec3 world = (INV_VIEW_MATRIX * vec4(view.xyz, 1.0)).xyz;
	vec2 uv = (world.xz - map_origin) / map_size;
	float shade;
	if (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) {
		shade = explored_dim;
	} else {
		vec2 px = 1.0 / vec2(textureSize(fog_tex, 0));
		vec2 fog = texture(fog_tex, uv).rg * 0.4
			+ (texture(fog_tex, uv + vec2(px.x, 0.0)).rg + texture(fog_tex, uv - vec2(px.x, 0.0)).rg
			+ texture(fog_tex, uv + vec2(0.0, px.y)).rg + texture(fog_tex, uv - vec2(0.0, px.y)).rg) * 0.15;
		float visible = smoothstep(0.15, 0.85, fog.r);
		float explored = smoothstep(0.15, 0.85, fog.g);
		// unexplored: black; explored: dimmed; visible: clear.
		// Visible now clears the fog even if never explored (short reveals for order markers).
		shade = mix(1.0, mix(explored_dim, 0.0, visible), max(explored, visible));
	}
	ALBEDO = vec3(0.02, 0.025, 0.03);
	ALPHA = shade;
}
