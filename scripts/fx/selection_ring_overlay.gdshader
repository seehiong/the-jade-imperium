// Selection ring for units: drawn over whatever covers their feet (farm fields, wheat,
// floors), as RTS selection circles are. Same look as selection_ring.gdshader.
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, depth_test_disabled, shadows_disabled;

#include "res://scripts/fx/selection_ring.gdshaderinc"
