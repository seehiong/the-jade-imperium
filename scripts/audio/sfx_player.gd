extends Node
## Game audio player (autoload `SfxPlayer`; call it through the static `Sfx` class). Clips live in assets/audio;
## each name has takes `<name>_0.wav`, `<name>_1.wav`...
## and a random take plays.
##   Sfx.ui("ui_click")                    flat, for menus / HUD
##   Sfx.at("sword", world_pos)            positional, quiet off-screen, silent in fog
##   Sfx.unit_voice(unit, "select"|"ack"|"build"|"attack")   one voice line at a time
## Every BaseButton anywhere clicks on press automatically.

const SFX_DIR := "res://assets/audio/sfx/"
const VO_DIR := "res://assets/audio/vo/"
const POOL := 24
## Shortest gap between two plays of the same positional sound (busy armies stay readable).
const MIN_GAP := {"chop": 0.12, "mine": 0.12, "sword": 0.07, "arrow": 0.07, "construct": 0.25, "death": 0.1}
const VOICE_GAP := 0.35

## Volume buses (0..1 linear each), saved to user://audio.cfg. Master scales everything;
## Effects = world + UI sounds, Voices = unit barks.
const BUSES := ["Master", "Music", "Effects", "Voices"]
const CFG_PATH := "user://audio.cfg"
var master_db: float = 0.0
var voice_db: float = 0.0
var muted: bool = false
var volumes: Dictionary = {"Master": 0.8, "Music": 0.5, "Effects": 0.8, "Voices": 0.9}

var _cache: Dictionary = {}       # "sfx/name" -> Array[AudioStream]
var _last: Dictionary = {}        # name -> msec of the last play
var _pool: Array[AudioStreamPlayer3D] = []
var _next: int = 0
var _ui: AudioStreamPlayer
var _voice: AudioStreamPlayer
var _voice_at: int = -100000
var _voice_unit: int = 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for b in BUSES:
		if AudioServer.get_bus_index(b) < 0:
			AudioServer.add_bus()
			var i := AudioServer.bus_count - 1
			AudioServer.set_bus_name(i, b)
			AudioServer.set_bus_send(i, "Master")
	_load_settings()
	_ui = AudioStreamPlayer.new()
	_ui.max_polyphony = 6
	_ui.bus = "Effects"
	add_child(_ui)
	_voice = AudioStreamPlayer.new()
	_voice.bus = "Voices"
	add_child(_voice)
	for i in POOL:
		var p := AudioStreamPlayer3D.new()
		p.unit_size = 18.0
		p.max_distance = 90.0
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		p.panning_strength = 0.6
		p.bus = "Effects"
		add_child(p)
		_pool.append(p)
	get_tree().node_added.connect(_on_node_added)


## Sets a bus volume (0..1) and saves it. Muted state applies to Master.
func set_volume(bus: String, v: float) -> void:
	volumes[bus] = clampf(v, 0.0, 1.0)
	_apply()
	_save_settings()


func set_muted(on: bool) -> void:
	muted = on
	_apply()
	_save_settings()


func _apply() -> void:
	for b in BUSES:
		var i := AudioServer.get_bus_index(b)
		if i < 0:
			continue
		var v := float(volumes.get(b, 1.0))
		AudioServer.set_bus_volume_db(i, linear_to_db(maxf(v, 0.0001)))
		AudioServer.set_bus_mute(i, v <= 0.001 or (b == "Master" and muted))


func _load_settings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(CFG_PATH) == OK:
		for b in BUSES:
			volumes[b] = clampf(float(cfg.get_value("volume", b, volumes[b])), 0.0, 1.0)
		muted = bool(cfg.get_value("volume", "muted", false))
	_apply()


func _save_settings() -> void:
	var cfg := ConfigFile.new()
	for b in BUSES:
		cfg.set_value("volume", b, volumes[b])
	cfg.set_value("volume", "muted", muted)
	cfg.save(CFG_PATH)


## Ready-made volume sliders (Master / Effects / Voices + Mute) for any settings screen.
func make_controls(label_color: Color = Color(0.96, 0.91, 0.80)) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	var names := {"Master": "Master Volume", "Music": "Music", "Effects": "Sound Effects", "Voices": "Unit Voices"}
	for b in BUSES:
		var row := HBoxContainer.new()
		var l := Label.new()
		l.text = names[b]
		l.custom_minimum_size = Vector2(130, 0)
		l.add_theme_color_override("font_color", label_color)
		row.add_child(l)
		var s := HSlider.new()
		s.min_value = 0.0
		s.max_value = 100.0
		s.step = 1.0
		s.value = float(volumes[b]) * 100.0
		s.custom_minimum_size = Vector2(170, 0)
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(s)
		var pct := Label.new()
		pct.text = "%d%%" % int(s.value)
		pct.custom_minimum_size = Vector2(44, 0)
		pct.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		pct.add_theme_color_override("font_color", label_color)
		row.add_child(pct)
		var bus: String = b
		s.value_changed.connect(func(v: float) -> void:
			pct.text = "%d%%" % int(v)
			set_volume(bus, v / 100.0))
		# A sample on release so the player hears the new level.
		s.drag_ended.connect(func(_changed: bool) -> void:
			if bus == "Voices":
				_preview_voice()
			elif bus == "Music":
				pass  # music is already playing (or will be in a match)
			else:
				ui("construct_done"))
		box.add_child(row)
	var mute := CheckButton.new()
	mute.text = "Mute All (Ctrl+M)"
	mute.button_pressed = muted
	mute.set_meta("no_click", true)
	mute.toggled.connect(func(on: bool) -> void: set_muted(on))
	box.add_child(mute)
	return box


func _preview_voice() -> void:
	var s := _pick("vo/chinese_villager/select")
	if s != null:
		_voice.stream = s
		_voice.volume_db = 0.0
		_voice.play()


func _unhandled_key_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k != null and k.pressed and not k.echo and k.keycode == KEY_M and k.ctrl_pressed and not k.alt_pressed:
		set_muted(not muted)
		get_viewport().set_input_as_handled()


func _on_node_added(n: Node) -> void:
	if n is BaseButton and not n.has_meta("no_click"):
		(n as BaseButton).pressed.connect(func() -> void: ui("ui_click", -6.0))


func _takes(key: String) -> Array:
	if _cache.has(key):
		return _cache[key]
	var out: Array = []
	var i := 0
	while true:
		var path := "res://assets/audio/%s_%d.wav" % [key, i]
		if not ResourceLoader.exists(path):
			break
		out.append(load(path))
		i += 1
	_cache[key] = out
	return out


func _pick(key: String) -> AudioStream:
	var t := _takes(key)
	return null if t.is_empty() else t[randi() % t.size()]


func _throttled(name: String) -> bool:
	var now := Time.get_ticks_msec()
	if now - int(_last.get(name, -100000)) < int(float(MIN_GAP.get(name, 0.04)) * 1000.0):
		return true
	_last[name] = now
	return false


## A flat (non-positional) sound: menus, HUD, player-wide events.
func ui(name: String, db: float = 0.0) -> void:
	if muted or _throttled("ui:" + name):
		return
	var s := _pick("sfx/" + name)
	if s == null:
		return
	_ui.stream = s
	_ui.volume_db = master_db + db
	_ui.pitch_scale = 1.0
	_ui.play()


## A sound in the world; skipped while the spot is fogged for the local player.
func at(name: String, pos: Vector3, db: float = 0.0) -> void:
	if muted or not _audible(pos) or _throttled(name):
		return
	var s := _pick("sfx/" + name)
	if s == null:
		return
	var p := _pool[_next]
	_next = (_next + 1) % POOL
	p.stream = s
	p.global_position = pos
	p.volume_db = master_db + db
	p.pitch_scale = randf_range(0.93, 1.07)
	p.play()


func _audible(pos: Vector3) -> bool:
	var g := get_tree().get_first_node_in_group("rts_game")
	if g == null:
		return true
	var fog: Variant = g.get("fog")
	if fog != null and fog.has_method("is_visible_at") and not fog.is_visible_at(pos):
		return false
	return true


## Voice role for a unit: "<settlement>_villager" or "<settlement>_soldier".
func role_for(u: Node) -> String:
	var settlement := "chinese"
	var g := get_tree().get_first_node_in_group("rts_game")
	if g != null and g.has_method("team_settlement"):
		settlement = str(g.call("team_settlement", int(u.get("team"))))
	var kind := "villager" if str(u.get("unit_type")) == "villager" else "soldier"
	return "%s_%s" % [settlement, kind]


## A spoken bark for the local player's unit. One voice at a time; repeated clicks on the
## same unit do not stack. `kind` falls back to "ack" when a role has no such line.
func unit_voice(u: Node, kind: String) -> void:
	if muted or u == null or not is_instance_valid(u):
		return
	var now := Time.get_ticks_msec()
	if _voice.playing and (now - _voice_at < int(VOICE_GAP * 1000.0) or u.get_instance_id() == _voice_unit):
		return
	var role := role_for(u)
	var s := _pick("vo/%s/%s" % [role, kind])
	if s == null:
		s = _pick("vo/%s/ack" % role)
	if s == null:
		return
	_voice_at = now
	_voice_unit = u.get_instance_id()
	_voice.stream = s
	_voice.volume_db = master_db + voice_db
	_voice.play()


## A bark for a whole side, not one unit ("found" from a villager, "alarm" from a soldier).
## It cuts in over any unit chatter: these are announcements the player must hear.
func team_voice(team: int, unit_kind: String, kind: String) -> void:
	if muted:
		return
	var settlement := "chinese"
	var g := get_tree().get_first_node_in_group("rts_game")
	if g != null and g.has_method("team_settlement"):
		settlement = str(g.call("team_settlement", team))
	var s := _pick("vo/%s_%s/%s" % [settlement, unit_kind, kind])
	if s == null:
		return
	_voice_at = Time.get_ticks_msec()
	_voice_unit = 0
	_voice.stream = s
	_voice.volume_db = master_db + voice_db
	_voice.play()


## ---- Background music ----
## `play_music("chinese_skirmish")` shuffles assets/audio/music/<set>_<n>.ogg: one track,
## a short pause, then another (never the same twice running), with a fade between sets.
## `stop_music()` fades out. Volume follows the "Music" bus.
const MUSIC_GAP := 6.0
const MUSIC_FADE := 2.0
var _music: AudioStreamPlayer
var _music_set: String = ""
var _music_last: int = -1
var _music_tw: Tween


func play_music(set_name: String) -> void:
	if set_name == _music_set and _music != null and _music.playing:
		return
	_music_set = set_name
	_music_last = -1
	if _music != null and _music.playing:
		_fade_music(-40.0, func() -> void: _next_track())
	else:
		_next_track()


func stop_music() -> void:
	_music_set = ""
	if _music != null and _music.playing:
		_fade_music(-40.0, func() -> void: _music.stop())


func _music_takes(set_name: String) -> Array:
	var key := "music/" + set_name
	if _cache.has(key):
		return _cache[key]
	var out: Array = []
	var i := 0
	while ResourceLoader.exists("res://assets/audio/music/%s_%d.ogg" % [set_name, i]):
		out.append(load("res://assets/audio/music/%s_%d.ogg" % [set_name, i]))
		i += 1
	_cache[key] = out
	return out


func _next_track() -> void:
	if _music_set.is_empty():
		return
	var takes := _music_takes(_music_set)
	if takes.is_empty():
		return
	if _music == null:
		_music = AudioStreamPlayer.new()
		_music.bus = "Music"
		add_child(_music)
		_music.finished.connect(func() -> void:
			get_tree().create_timer(MUSIC_GAP, true).timeout.connect(_next_track))
	var idx := randi() % takes.size()
	if takes.size() > 1 and idx == _music_last:
		idx = (idx + 1) % takes.size()
	_music_last = idx
	var st: AudioStream = takes[idx]
	if st is AudioStreamOggVorbis:
		(st as AudioStreamOggVorbis).loop = false
	_music.stream = st
	_music.volume_db = -40.0
	_music.play()
	_fade_music(0.0, Callable())


func _fade_music(to_db: float, done: Callable) -> void:
	if _music_tw != null and _music_tw.is_valid():
		_music_tw.kill()
	_music_tw = create_tween()
	_music_tw.tween_property(_music, "volume_db", to_db, MUSIC_FADE)
	if done.is_valid():
		_music_tw.tween_callback(done)
