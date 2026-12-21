class_name Sfx
## Static front door to the `SfxPlayer` autoload (scripts/audio/sfx_player.gd). Game code
## calls `Sfx.at(...)` etc.; when the autoload is absent (headless `-s` tools such as the
## self-play bench) every call is a silent no-op instead of a compile error.


static func _p() -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	return tree.root.get_node_or_null("SfxPlayer") if tree != null else null


## Flat sound (menus, HUD, player-wide events).
static func ui(name: String, db: float = 0.0) -> void:
	var p := _p()
	if p != null:
		p.ui(name, db)


## Positional sound; silent in fog.
static func at(name: String, pos: Vector3, db: float = 0.0) -> void:
	var p := _p()
	if p != null:
		p.at(name, pos, db)


## Spoken bark for a unit: "select", "ack", "build" or "attack".
static func unit_voice(u: Node, kind: String) -> void:
	var p := _p()
	if p != null:
		p.unit_voice(u, kind)


## Master / Effects / Voices sliders + mute, for any settings screen.
static func make_controls() -> Control:
	var p := _p()
	return p.make_controls() if p != null else Control.new()


## Side-wide bark: `unit_kind` "villager" or "soldier", `kind` e.g. "found", "alarm".
static func team_voice(team: int, unit_kind: String, kind: String) -> void:
	var p := _p()
	if p != null:
		p.team_voice(team, unit_kind, kind)


## Background music set ("menu", "<settlement>_skirmish", "<settlement>_campaign").
static func play_music(set_name: String) -> void:
	var p := _p()
	if p != null:
		p.play_music(set_name)


static func stop_music() -> void:
	var p := _p()
	if p != null:
		p.stop_music()
