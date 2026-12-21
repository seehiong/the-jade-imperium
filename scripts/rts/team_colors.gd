extends RefCounted
class_name TeamColors
## Player colours. Player 1 is you (models as authored); every other owner is an enemy and
## gets a red outline plus a light red tint: each MeshInstance3D under a node gets copies of its
## materials with an inverted-hull outline pass (cached per original material, so a hundred
## raiders share a handful of materials). Textures stay readable, unlike a full red multiply.
##   TeamColors.apply(model_root, owner)

const PLAYER := 1
const ENEMY := 2
const ENEMY_TINT := Color(1.0, 0.52, 0.48)     # 50% crimson team-color wash; keeps armor/skin details readable
const OUTLINE_COLOR := Color(0.95, 0.12, 0.08)
const OUTLINE_WIDTH := 0.022                     # subtle crisp rim so enemy silhouettes pop without looking blocky
const ENEMY_UI := Color(0.88, 0.22, 0.18)   # rings, minimap, health bars

## The pickable team colours (banners, seal). Two humans never share one (LAN lobby).
const CHOICES := [
	["Imperial Indigo", Color(0.14, 0.28, 0.56)],
	["Jade Emerald", Color(0.14, 0.48, 0.34)],
	["Royal Crimson", Color(0.68, 0.16, 0.15)],
	["Saffron Gold", Color(0.76, 0.56, 0.14)],
	["Violet Court", Color(0.42, 0.20, 0.54)],
	["Obsidian", Color(0.18, 0.18, 0.20)],
]

static var local_team: int = PLAYER


## The first pickable colour that is not `taken` (for a LAN guest who picked the host's).
static func free_choice(taken: Color) -> Color:
	for c in CHOICES:
		if not (c[1] as Color).is_equal_approx(taken):
			return c[1]
	return CHOICES[0][1]
static var _cache: Dictionary = {}
static var _outline: StandardMaterial3D


## Shared outline pass: the mesh redrawn slightly inflated, front faces culled, flat red.
static func _outline_mat() -> StandardMaterial3D:
	if _outline == null:
		_outline = StandardMaterial3D.new()
		_outline.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_outline.cull_mode = BaseMaterial3D.CULL_FRONT
		_outline.albedo_color = OUTLINE_COLOR
		_outline.grow = true
		_outline.grow_amount = OUTLINE_WIDTH
	return _outline


static func foe_of(team: int) -> int:
	return ENEMY if team == PLAYER else PLAYER


static func is_enemy(owner_id: int) -> bool:
	return owner_id != local_team


static func apply(root: Node, owner_id: int) -> void:
	if not is_enemy(owner_id):
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D and not n is SelectionRing:
			var mi := n as MeshInstance3D
			if mi.material_override != null:
				mi.material_override = _tinted(mi.material_override)
			elif mi.mesh != null:
				for s in mi.mesh.get_surface_count():
					var m: Material = mi.get_surface_override_material(s)
					if m == null:
						m = mi.mesh.surface_get_material(s)
					if m != null:
						mi.set_surface_override_material(s, _tinted(m))
		for c in n.get_children():
			stack.append(c)


static func _tinted(m: Material) -> Material:
	if not m is BaseMaterial3D:
		return m
	var key := m.get_instance_id()
	if not _cache.has(key):
		var t := (m as BaseMaterial3D).duplicate() as BaseMaterial3D
		t.albedo_color = t.albedo_color * ENEMY_TINT
		t.next_pass = _outline_mat()
		_cache[key] = t
	return _cache[key]
