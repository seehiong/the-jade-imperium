extends Node
class_name HUDThumbnails
## Renders building .glb models once into off-screen SubViewports so the build
## menu and detail card can show isometric thumbnails without baked PNG assets.

const THUMB_SIZE := Vector2i(256, 200)
const VIEW_DIR := Vector3(0.62, 0.70, 1.0)
const PORTRAIT_SIZE := Vector2i(256, 216)
## Three-quarter view from the unit's front-left, slightly above eye level.
const PORTRAIT_DIR := Vector3(0.55, 0.18, 1.0)

var _cache: Dictionary = {}


func get_thumbnail(model_path: String) -> Texture2D:
	if model_path.is_empty():
		return null
	if _cache.has(model_path):
		return _cache[model_path]
	var scene := load(model_path) as PackedScene
	if scene == null:
		return null

	var vp := SubViewport.new()
	vp.size = THUMB_SIZE
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(vp)

	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.95, 0.88, 0.78)
	env.ambient_light_energy = 0.75
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.93, 0.80)
	sun.rotation_degrees = Vector3(-52, 35, 0)
	vp.add_child(sun)

	sun.shadow_enabled = true
	var model := scene.instantiate() as Node3D
	vp.add_child(model)

	var aabb := _merged_aabb(model)
	# Diorama base, as in the concept's build cards: a grass tile with an earth rim.
	var base := MeshInstance3D.new()
	var bm := BoxMesh.new()
	var ext := Vector2(aabb.size.x, aabb.size.z) + Vector2(0.9, 0.9)
	bm.size = Vector3(ext.x, 0.25, ext.y)
	base.mesh = bm
	var grass := StandardMaterial3D.new()
	grass.albedo_color = Color(0.36, 0.52, 0.27)
	grass.roughness = 1.0
	base.material_override = grass
	base.position = Vector3(aabb.get_center().x, -0.13, aabb.get_center().z)
	vp.add_child(base)
	var rim := MeshInstance3D.new()
	var rm := BoxMesh.new()
	rm.size = Vector3(ext.x + 0.16, 0.22, ext.y + 0.16)
	rim.mesh = rm
	var earth := StandardMaterial3D.new()
	earth.albedo_color = Color(0.36, 0.27, 0.18)
	rim.material_override = earth
	rim.position = base.position + Vector3(0, -0.06, 0)
	vp.add_child(rim)
	aabb = aabb.merge(AABB(Vector3(base.position.x - ext.x / 2, -0.25, base.position.z - ext.y / 2), Vector3(ext.x, 0.25, ext.y)))
	var center := aabb.get_center()
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	var extent := maxf(aabb.size.x, aabb.size.z)
	cam.size = maxf(extent * 1.08, aabb.size.y * 1.42) + 0.15
	cam.near = 0.05
	cam.far = 400.0
	vp.add_child(cam)
	cam.position = center + VIEW_DIR.normalized() * (aabb.size.length() + 20.0)
	cam.look_at(center, Vector3.UP)
	cam.current = true

	var tex := vp.get_texture()
	_cache[model_path] = tex
	return tex


## Portrait of a troop kind at a tier, built exactly as on the field (RTSGame.build_troop_look)
## and posed on the first frame of its idle clip: head and torso for foot units, horse and
## rider for mounted ones, on a warm backdrop. Cached per kind and tier.
func get_unit_portrait(kind: String, tier: int, game: RTSGame, settlement: String = "") -> Texture2D:
	var eff := settlement if not settlement.is_empty() else RTSGame.player_settlement
	var key := "unit:%s:%s:%d" % [eff, kind, tier]
	if _cache.has(key):
		return _cache[key]
	if game == null:
		return null
	var vp := SubViewport.new()
	vp.size = PORTRAIT_SIZE
	vp.own_world_3d = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(vp)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.40, 0.31, 0.21)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.95, 0.88, 0.78)
	env.ambient_light_energy = 0.8
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)
	var key_light := DirectionalLight3D.new()
	key_light.light_energy = 1.3
	key_light.light_color = Color(1.0, 0.93, 0.80)
	key_light.rotation_degrees = Vector3(-35, 30, 0)
	vp.add_child(key_light)
	var rim := DirectionalLight3D.new()
	rim.light_energy = 0.6
	rim.light_color = Color(0.85, 0.95, 1.0)
	rim.rotation_degrees = Vector3(-20, 200, 0)
	vp.add_child(rim)

	var holder := Node3D.new()
	vp.add_child(holder)
	var parts := game.build_troop_look(kind, tier, holder, eff)
	if parts.is_empty():
		vp.queue_free()
		return null
	for k in ["body_anim", "mount_anim"]:
		var ap := parts[k] as AnimationPlayer
		if ap != null and ap.has_animation("idle"):
			ap.play("idle")
			ap.seek(0.0, true)
			ap.pause()
	var mounted: bool = parts["mount_anim"] != null
	# Frame from the look's collider height (skinned meshes report inflated AABBs).
	var col: Array = GameData.unit(kind).get("look", {}).get("collider", [0.42, 1.75])
	var h := float(col[1])
	var cam := Camera3D.new()
	cam.fov = 28.0
	vp.add_child(cam)
	var target: Vector3
	var frame_h: float
	var dir: Vector3
	if mounted:
		# Horse and rider from the side-front, so the horse's length reads.
		# Horse and rider stand ~2.9 m to the helmet plume (taller than the collider).
		frame_h = maxf(h * 1.05, 3.05)
		target = Vector3(0.0, frame_h * 0.5, 0.0)
		dir = Vector3(1.0, 0.22, 0.75)
	else:
		# Head and torso.
		target = Vector3(0.0, h * 0.72, 0.0)
		frame_h = h * 0.68
		dir = PORTRAIT_DIR
	var dist := frame_h * 0.5 / tan(deg_to_rad(cam.fov * 0.5))
	cam.position = target + dir.normalized() * dist
	cam.look_at(target, Vector3.UP)
	cam.current = true
	var tex := vp.get_texture()
	_cache[key] = tex
	return tex


func _merged_aabb(root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is VisualInstance3D:
			var vi := n as VisualInstance3D
			var box := vi.global_transform * vi.get_aabb()
			if first:
				out = box
				first = false
			else:
				out = out.merge(box)
		for c in n.get_children():
			stack.append(c)
	if first:
		out = AABB(Vector3(-1, 0, -1), Vector3(2, 2, 2))
	return out
