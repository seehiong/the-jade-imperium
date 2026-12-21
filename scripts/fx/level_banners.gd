extends Node3D
class_name LevelBanners
## Settlement sigil pennants on buildings and actively mined resource nodes:
##   - Odd building levels  (Lv 1, 3, 5, 7, 9): 1 sigil flag at the front-right corner.
##   - Even building levels (Lv 2, 4, 6, 8, 10): 2 sigil flags flanking both front corners.
##   - Farms (compact = true): shorter fence-post corner pennants so wheat stays unobstructed.
##   - Resource stakes: small team-colored waving pennant beside an actively mined deposit.
## Cloth waves with flag_cloth.gdshader and automatically picks up a settlement sigil PNG
## if placed at SIGIL_PATHS[team_id].

const CLOTH := Vector2(1.0, 0.66)
const COMPACT_CLOTH := Vector2(0.68, 0.44)
const STAKE_CLOTH := Vector2(0.60, 0.38)

const PLAYER_CLOTH := Color(0.14, 0.28, 0.56)  # Imperial indigo-blue (matches HUD Dynastic Seal)
const ENEMY_CLOTH := Color(0.72, 0.14, 0.12)   # Raider crimson
const TRIM_GOLD := Color(0.95, 0.78, 0.36)

## Drop a transparent PNG sigil here to stamp it onto every flag for that team.
const SIGIL_PATHS := {
	TeamColors.PLAYER: "res://assets/ui/hud/sigil_player.png",
	TeamColors.ENEMY: "res://assets/ui/hud/sigil_enemy.png",
}

static var _sigil_cache: Dictionary = {}
var flag_count: int = 1
var team_id: int = TeamColors.PLAYER


static func _sigil_for(p_team: int) -> Texture2D:
	var sigil_id: String = RTSGame.team_sigil(p_team)
	if sigil_id.is_empty():
		return null
	var cache_key := "%d:%s" % [p_team, sigil_id]
	if _sigil_cache.has(cache_key):
		return _sigil_cache[cache_key]
	var tex: Texture2D = null
	var runtime_path := "res://assets/ui/sigils/%s.jpg" % sigil_id
	if ResourceLoader.exists(runtime_path):
		tex = load(runtime_path) as Texture2D
	else:
		var path: String = str(SIGIL_PATHS.get(p_team, ""))
		if not path.is_empty() and ResourceLoader.exists(path):
			tex = load(path) as Texture2D
	_sigil_cache[cache_key] = tex
	return tex


static func create(footprint_m: Vector2, count: int = 1, p_team: int = TeamColors.PLAYER, compact: bool = false) -> LevelBanners:
	var n := LevelBanners.new()
	n.name = "LevelBanners"
	n.flag_count = clampi(count, 1, 2)
	n.team_id = p_team
	var hx := footprint_m.x * 0.5 - 0.12
	var hz := footprint_m.y * 0.5 - 0.12
	var pole_h := 1.65 if compact else clampf(2.2 + footprint_m.x * 0.22, 2.8, 3.6)
	var cloth_sz := COMPACT_CLOTH if compact else CLOTH
	var sides: Array = [1.0] if n.flag_count == 1 else [-1.0, 1.0]
	for side_val in sides:
		var side: float = float(side_val)
		n.add_child(_pennant(Vector3(side * hx, 0.0, -hz), pole_h, side, cloth_sz, p_team))
	return n


## Subtle team-colored ground ring around an actively mined resource deposit (no extra flagpole).
static func resource_ring(radius: float, p_team: int = TeamColors.PLAYER) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	m.name = "MiningRing"
	var tor := TorusMesh.new()
	var r := maxf(radius, 0.75)
	tor.inner_radius = r - 0.08
	tor.outer_radius = r
	tor.rings = 24
	tor.ring_segments = 6
	m.mesh = tor
	m.scale = Vector3(1.0, 0.15, 1.0)
	m.position.y = 0.06
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(RTSGame.team_color(p_team), 0.78)
	m.material_override = mat
	return m


static func _pennant(at: Vector3, pole_h: float, side: float, cloth_sz: Vector2, p_team: int) -> Node3D:
	var root := Node3D.new()
	root.position = at
	var pole := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.022
	cyl.bottom_radius = 0.032
	cyl.height = pole_h
	pole.mesh = cyl
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(0.24, 0.15, 0.09)
	pole.material_override = pm
	pole.position.y = pole_h * 0.5
	root.add_child(pole)

	var tip := MeshInstance3D.new()
	var sph := SphereMesh.new()
	sph.radius = 0.055
	sph.height = 0.11
	tip.mesh = sph
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.95, 0.76, 0.32)
	gm.metallic = 0.6
	gm.roughness = 0.35
	tip.material_override = gm
	tip.position.y = pole_h + 0.04
	root.add_child(tip)

	var cloth := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = cloth_sz
	plane.subdivide_width = 12
	plane.subdivide_depth = 3
	plane.orientation = PlaneMesh.FACE_Z
	cloth.mesh = plane
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://scripts/fx/flag_cloth.gdshader")
	var field_col := RTSGame.team_color(p_team)
	sm.set_shader_parameter("cloth_color", field_col)
	sm.set_shader_parameter("trim_color", TRIM_GOLD)
	sm.set_shader_parameter("amplitude", 0.09)
	var sigil := _sigil_for(p_team)
	if TeamColors.is_enemy(p_team) and (sigil == null or (not RTSGame.is_campaign() and not RTSGame.multiplayer_mode)):
		# Skirmish / Raider Camps fly a hostile crossed-swords pennant
		sm.set_shader_parameter("use_sigil", false)
		sm.set_shader_parameter("emblem", 1)
	elif sigil != null:
		sm.set_shader_parameter("sigil_tex", sigil)
		sm.set_shader_parameter("use_sigil", true)
	cloth.material_override = sm
	# Both flags fly in the same global wind direction (+X) so they wave together naturally.
	cloth.position = Vector3(cloth_sz.x * 0.5 + 0.03, pole_h - cloth_sz.y * 0.5 - 0.05, 0.0)
	root.add_child(cloth)
	return root
