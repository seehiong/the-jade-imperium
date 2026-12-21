shader_type spatial;
// Pass 1 of the unit silhouette: invisible, marks (stencil 1) every pixel where the unit itself
// is the nearest thing on screen. Pass 2 (unit_xray_hidden) then draws only where something
// else hides the unit, so a unit's own arm or armour never turns its body yellow.
render_mode unshaded, depth_draw_never, cull_back, shadows_disabled;
stencil_mode write, compare_always, 1;

void fragment() {
	ALBEDO = vec3(0.0);
	ALPHA = 0.0;
}
