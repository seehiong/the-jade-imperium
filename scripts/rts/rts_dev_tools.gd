extends Node
class_name RTSDevTools
## Sandbox test hotkeys, on only when the map header says "dev_tools: on" (builders_sandbox).
## Enemies spawn at the map's start_unit_tier, as the sandbox's own troops do.
##
##   F6        spawn an enemy squad at the cursor        Shift+F6  next squad type
##   F7        set the enemy rally point at the cursor   Shift+F7  clear the rally point
##   F8        next enemy behaviour                      Shift+F8  remove every enemy
##
## Behaviours: "attack" - attack-move to the rally point (or hunt the nearest of yours);
## "march" - walk to the rally point and stand there, only hitting what is in reach (to walk
## them through a tower's range or into its blind spot); "hold" - stand where spawned, as
## target dummies.

const SQUADS := {
	"mixed": ["infantry", "infantry", "ranged", "ranged", "cavalry", "cavalry"],
	"infantry": ["infantry", "infantry", "infantry", "infantry", "infantry", "infantry"],
	"cavalry": ["cavalry", "cavalry", "cavalry", "cavalry"],
	"ranged": ["ranged", "ranged", "ranged", "ranged", "ranged", "ranged"],
	"siege": ["siege", "siege"],
}
const SQUAD_ORDER := ["mixed", "infantry", "cavalry", "ranged", "siege"]
const MODES := ["attack", "march", "hold"]

var game: RTSGame
var squad := 0
var mode := 0
var rally: Variant = null  # Vector3 or null
var _flag: RallyFlag


func setup(g: RTSGame) -> void:
	game = g
	_flag = RallyFlag.new()
	_flag.visible = false
	game.add_child(_flag)
	_flag.set_colour(Color(0.8, 0.15, 0.1), Color(0.95, 0.2, 0.15))  # red: the enemy's
	_say("Dev tools: F6 spawn enemies, F7 enemy rally point, F8 behaviour (Shift: cycle / clear / remove all)")


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var ke := event as InputEventKey
	match ke.keycode:
		KEY_F6:
			if ke.shift_pressed:
				squad = (squad + 1) % SQUAD_ORDER.size()
				_say("Dev: next squad is %s" % SQUAD_ORDER[squad])
			else:
				_spawn_at_cursor()
		KEY_F7:
			if ke.shift_pressed:
				rally = null
				_flag.visible = false
				_say("Dev: enemy rally point cleared")
			else:
				var p: Variant = game._raycast_ground(get_viewport().get_mouse_position())
				if p == null:
					return
				rally = p
				_flag.place(p, true)
				_say("Dev: enemy rally point set")
			_reorder_all()
		KEY_F8:
			if ke.shift_pressed:
				var n := 0
				for e in game.enemy_units.duplicate():
					if is_instance_valid(e) and not e.dead:
						e.take_damage(999999, null)
						n += 1
				_say("Dev: removed %d enemies" % n)
			else:
				mode = (mode + 1) % MODES.size()
				_say("Dev: enemies %s" % MODES[mode])
				_reorder_all()
		_:
			return
	get_viewport().set_input_as_handled()


func _spawn_at_cursor() -> void:
	var p: Variant = game._raycast_ground(get_viewport().get_mouse_position())
	if p != null:
		spawn_at(p as Vector3)


func spawn_at(at: Vector3) -> void:
	var kinds: Array = SQUADS[SQUAD_ORDER[squad]]
	var tier := game.map_data.start_unit_tier if game.map_data.start_unit_tier > 0 else -1
	var n := 0
	for i in kinds.size():
		var off := Vector3(float(i % 3) - 1.0, 0.0, float(i / 3) - 0.5) * 1.4
		var u := game.spawn_troop(str(kinds[i]), tier, at + off, TeamColors.ENEMY)
		if u == null:
			continue
		u.set_meta("dev_enemy", true)
		u.display_name = "Test " + str(GameData.unit(str(kinds[i])).get("name", kinds[i]))
		_order(u)
		n += 1
	_say("Dev: %d %s enemies (%s)" % [n, SQUAD_ORDER[squad], MODES[mode]])


func _reorder_all() -> void:
	for e in game.enemy_units:
		if is_instance_valid(e) and not e.dead and e.has_meta("dev_enemy"):
			_order(e)


func _order(u: RTSUnit) -> void:
	# Test enemies with a rally point follow it, not the raid director (rts_raids.gd).
	if rally != null:
		u.set_meta("dev_rally", true)
	elif u.has_meta("dev_rally"):
		u.remove_meta("dev_rally")
	match MODES[mode]:
		"attack":
			u.stance = "aggressive"
			if rally != null:
				u.attack_move(rally)
		"march":
			u.stance = "hold"
			if rally != null:
				u.move_to(rally)
		"hold":
			u.stance = "hold"
			u.stop_moving()


func _say(text: String) -> void:
	if game.raids != null:
		game.raids.announce.emit(text)
	print(text)
