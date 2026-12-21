extends Node3D
class_name RTSModelBatch
## Draws many copies of one model in a few draw calls (MultiMesh, one per mesh part of the
## model) instead of one scene instance each. Used for the map's trees: a large map has
## thousands, and a scene per tree took ~36 s to load and cost frame time once running.
##
## Each copy is addressed by the index add() returns; hide(i) removes it from view (a tree
## that is being chopped is swapped for a real scene instance so it can fall).
##   var batch := RTSModelBatch.create(scene, 3000); parent.add_child(batch)
##   var i := batch.add(xform); ...; batch.hide(i)

var scene: PackedScene
var _parts: Array = []  # [{"mm": MultiMesh, "local": Transform3D}]
var _count: int = 0


static func create(p_scene: PackedScene, capacity: int) -> RTSModelBatch:
	var b := RTSModelBatch.new()
	b.scene = p_scene
	var probe := p_scene.instantiate() as Node3D
	b._collect(probe, Transform3D.IDENTITY, capacity)
	probe.free()
	return b


func _collect(n: Node, parent_xf: Transform3D, capacity: int) -> void:
	var xf := parent_xf
	if n is Node3D:
		xf = parent_xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		var mi := n as MeshInstance3D
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _mesh_with_overrides(mi)
		mm.instance_count = capacity
		mm.visible_instance_count = 0
		var holder := MultiMeshInstance3D.new()
		holder.multimesh = mm
		add_child(holder)
		_parts.append({"mm": mm, "local": xf})
	for c in n.get_children():
		_collect(c, xf, capacity)


## A mesh whose surfaces carry the instance's override materials (MultiMesh draws the mesh's
## own surface materials).
static func _mesh_with_overrides(mi: MeshInstance3D) -> Mesh:
	var any := false
	for s in mi.mesh.get_surface_count():
		if mi.get_surface_override_material(s) != null or mi.material_override != null:
			any = true
	if not any:
		return mi.mesh
	var m := mi.mesh.duplicate() as Mesh
	for s in m.get_surface_count():
		var mat: Material = mi.material_override if mi.material_override != null else mi.get_surface_override_material(s)
		if mat != null:
			m.surface_set_material(s, mat)
	return m


## Adds one copy at `xform` (world space if the batch sits at the origin); returns its index.
func add(xform: Transform3D) -> int:
	var i := _count
	for p in _parts:
		var mm: MultiMesh = p["mm"]
		if i >= mm.instance_count:
			push_error("RTSModelBatch: capacity %d exceeded" % mm.instance_count)
			return -1
		mm.set_instance_transform(i, xform * (p["local"] as Transform3D))
		mm.visible_instance_count = i + 1
	_count += 1
	return i


## Hides copy i (collapsed to zero scale; indices stay stable).
func hide_instance(i: int) -> void:
	if i < 0:
		return
	for p in _parts:
		(p["mm"] as MultiMesh).set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO))
