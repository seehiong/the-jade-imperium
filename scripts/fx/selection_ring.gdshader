// Selection ring ground decal (adapted from seahill_vfx effects/enemy_selection):
// a segmented ring with a travelling glint, small rune ticks outside it and a soft pulse.
// Animated from TIME so rings need no per-frame script; `phase` staggers neighbours.
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

#include "res://scripts/fx/selection_ring.gdshaderinc"
