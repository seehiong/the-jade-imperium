extends Node3D
class_name PingMarker
## Map ping for coordinating with the other player: a light beam, a ground ring that pulses
## outward, and a floating label, for LIFE seconds. Kinds: LOOK (gold), ATTACK (red),
## DEFEND (blue).
##   var p := PingMarker.new(); add_child(p); p.show_at(pos, PingMarker.Kind.ATTACK, "Opponent")

enum Kind { LOOK, ATTACK, DEFEND }

const LIFE := 6.0
const PULSE := 0.9
const TEXT := ["Look here", "Attack here", "Defend here"]

var _t := 0.0
var _ring: MeshInstance3D
var _beam: MeshInstance3D
var _ring_mat: StandardMaterial3D
var _beam_mat: StandardMaterial3D
var _label: Label3D


static func colour(kind: Kind) -> Color:
	match kind:
		Kind.ATTACK:
			return Color(1.0, 0.28, 0.22)
		Kind.DEFEND:
			return Color(0.35, 0.65, 1.0)
	return Color(1.0, 0.84, 0.32)


static func text(kind: Kind) -> String:
	return TEXT[int(kind)]


func _unlit(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.no_depth_test = true
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_color = c
	return m


func show_at(pos: Vector3, kind: Kind, who: String) -> void:
	global_position = pos
	var c := colour(kind)
	var torus := TorusMesh.new()
	torus.inner_radius = 0.9
	torus.outer_radius = 1.0
	_ring = MeshInstance3D.new()
	_ring.mesh = torus
	_ring_mat = _unlit(c)
	_ring.material_override = _ring_mat
	add_child(_ring)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.06
	cyl.bottom_radius = 0.12
	cyl.height = 6.0
	_beam = MeshInstance3D.new()
	_beam.mesh = cyl
	_beam.position.y = 3.0
	_beam_mat = _unlit(Color(c, 0.55))
	_beam.material_override = _beam_mat
	add_child(_beam)
	_label = Label3D.new()
	_label.text = "%s: %s" % [who, text(kind)]
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.fixed_size = true
	_label.pixel_size = 0.0012
	_label.font_size = 22
	_label.outline_size = 8
	_label.modulate = c.lightened(0.3)
	_label.position.y = 6.4
	add_child(_label)


func _process(delta: float) -> void:
	_t += delta
	if _t >= LIFE:
		queue_free()
		return
	var p := fmod(_t, PULSE) / PULSE
	var s := lerpf(0.4, 2.2, p)
	_ring.scale = Vector3(s, 1.0, s)
	var fade := 1.0 - clampf((_t - (LIFE - 1.0)), 0.0, 1.0)  # last second fades out
	_ring_mat.albedo_color.a = (1.0 - p) * fade
	_beam_mat.albedo_color.a = 0.55 * fade
	_label.modulate.a = fade
