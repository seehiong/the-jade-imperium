shader_type spatial;
// Pass 2 of the unit silhouette: a flat yellow shape where a building, wall or crop hides the
// unit, skipping pixels pass 1 marked as the unit's own visible surface.
render_mode unshaded, depth_draw_never, depth_test_inverted, cull_back, shadows_disabled;
stencil_mode read, compare_not_equal, 1;

uniform vec4 tint : source_color = vec4(1.0, 0.82, 0.25, 0.55);

void fragment() {
	ALBEDO = tint.rgb;
	ALPHA = tint.a;
}
