extends MeshInstance3D
class_name SelectionRing
## Animated ground ring under a selected unit, building or resource (selection_ring.gdshader,
## adapted from seahill_vfx's enemy_selection ring). One shared shader; each ring only
## sets its colour, size and a random phase.
##
##   var ring := SelectionRing.create(0.5, SelectionRing.UNIT)
##   add_child(ring); ring.visible = is_selected

const SHADER := preload("res://scripts/fx/selection_ring.gdshader")
## Units: drawn over farm fields and floors that would hide a ring at their feet.
const OVERLAY_SHADER := preload("res://scripts/fx/selection_ring_overlay.gdshader")
const UNIT := Color(0.28, 0.88, 0.56)       # jade: your troops and villagers
const BUILDING := Color(0.95, 0.74, 0.28)   # gold: your buildings
const RESOURCE := Color(0.96, 0.92, 0.76)   # ivory: trees, mines, deposits


## radius: where the ring line sits (metres from the centre).
## lift: height above the owner's origin (units stand on farm fields and floors, so
## their rings sit higher than a building's).
static func create(radius: float, colour: Color, segments := 12, lift := 0.05, overlay := false) -> SelectionRing:
	var ring := SelectionRing.new()
	var plane := PlaneMesh.new()
	# The ring line sits at 0.72 of the decal's half-size (see the shader).
	var half := radius / 0.72
	plane.size = Vector2(half * 2.0, half * 2.0)
	ring.mesh = plane
	ring.position.y = lift
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var m := ShaderMaterial.new()
	m.shader = OVERLAY_SHADER if overlay else SHADER
	m.set_shader_parameter("tint", colour)
	m.set_shader_parameter("phase", randf() * TAU)
	m.set_shader_parameter("segments", float(segments))
	# Keep the line about 4 cm wide whatever the size.
	m.set_shader_parameter("width", clampf(0.04 / half, 0.008, 0.05))
	ring.material_override = m
	ring.visible = false
	return ring


func pop_in() -> void:
	scale = Vector3(0.75, 1.0, 0.75)
	var tw := create_tween()
	tw.tween_property(self, "scale", Vector3.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
