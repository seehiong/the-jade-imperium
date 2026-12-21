extends Control
class_name MainMenu
## Title screen: a live valley (the Short Skirmish map playing itself in RTSGame showcase
## mode, a slow cinematic camera drift) behind a frosted-glass column on the left holding the
## seal, title, the "Imperial Court" entries and the build line. The dusk backdrop shows
## while the valley loads, then cross-fades out. Skirmish and Campaign start RTSGame.

const BACKDROP := "res://assets/images/main_menu_background.jpg"
const SEAL := "res://assets/ui/branding/jade_imperium_seal.svg"
const GAME_SCENE := "res://scenes/game/RTSGame.tscn"
const SHOWCASE_MAP := "res://maps/short_skirmish.rtsmap"
const RTSCampaignSave := preload("res://scripts/rts/rts_campaign_save.gd")
const RTSAIMemory := preload("res://scripts/rts/ai/rts_ai_memory.gd")
const COLUMN_W := 440.0

const GOLD := Color(0.84, 0.70, 0.40)
const GOLD_BRIGHT := Color(0.95, 0.83, 0.55)
const GOLD_DIM := Color(0.55, 0.43, 0.24)
const TEXT := Color(0.95, 0.90, 0.79)
const TEXT_OFF := Color(0.62, 0.57, 0.48)
const INK := Color(0.13, 0.10, 0.06)

## [label, action, enabled, tooltip when disabled]
const ITEMS := [
	["Campaign", "campaign", true, ""],
	["Skirmish", "skirmish", true, ""],
	["Multiplayer (LAN)", "multiplayer", true, ""],
	["Settings", "settings", true, ""],
	["Quit", "quit", true, ""],
]

static var return_to_campaign_id: String = ""
static var return_to_chapter_id: String = ""

var _settings: AcceptDialog
var _list_scroll: ScrollContainer
var _list: VBoxContainer
var _head: Label
var _art: TextureRect
var _view_box: SubViewportContainer
var _game: RTSGame
var _rig: Node3D
var _cam: Camera3D
var _focus := Vector3.ZERO
var _t := 0.0
var _mill_t := 0.0

# Campaign browser + right-hand briefing scroll panel
var _campaign_catalog: Dictionary = {}
var _sel_campaign_id: String = ""
var _sel_chapter_id: String = ""
var _sel_difficulty: String = "normal"
var _briefing_panel: PanelContainer
var _map_preview: MapPreview  # map overview beside the Skirmish list and the lobby
var _briefing_kicker: Label
var _briefing_title: Label
var _briefing_meta: Label
var _briefing_medals: Label
var _briefing_body: Label
var _briefing_tactical: Label
var _briefing_diff_pills: Dictionary = {}
var _briefing_diff_hint: Label
var _briefing_launch_btn: Button


var _mp_mode: String = "home"  # "home" or "lobby"
var _mp_ip_edit: LineEdit
var _mp_port_edit: LineEdit
var _mp_status_lbl: Label
var _mp_connect_btn: Button


func _ready() -> void:
	Sfx.play_music("menu")
	set_anchors_preset(Control.PRESET_FULL_RECT)
	theme = HUDStyle.make_theme()
	_build_backdrop()
	_build_column()
	_build_briefing_panel()
	_map_preview = MapPreview.new()
	_map_preview.visible = false
	_map_preview.anchor_left = 1.0
	_map_preview.anchor_right = 1.0
	_map_preview.anchor_top = 0.0
	_map_preview.anchor_bottom = 1.0
	_map_preview.offset_left = -44.0 - 620.0
	_map_preview.offset_right = -44.0
	_map_preview.offset_top = 80.0
	_map_preview.offset_bottom = -80.0
	add_child(_map_preview)
	_build_settings()
	var net := RTSGame.net()
	if net != null:
		if not net.lobby_updated.is_connected(_on_mp_lobby_updated):
			net.lobby_updated.connect(_on_mp_lobby_updated)
		if not net.connection_state_changed.is_connected(_on_mp_conn_state):
			net.connection_state_changed.connect(_on_mp_conn_state)
		if not net.match_starting.is_connected(_on_mp_match_starting):
			net.match_starting.connect(_on_mp_match_starting)
	if not return_to_campaign_id.is_empty():
		var cid := return_to_campaign_id
		var ch_id := return_to_chapter_id
		return_to_campaign_id = ""
		return_to_chapter_id = ""
		_show_campaign(cid, ch_id)
	_load_showcase.call_deferred()


func _exit_tree() -> void:
	var net := RTSGame.net()
	if net != null:
		if net.lobby_updated.is_connected(_on_mp_lobby_updated):
			net.lobby_updated.disconnect(_on_mp_lobby_updated)
		if net.connection_state_changed.is_connected(_on_mp_conn_state):
			net.connection_state_changed.disconnect(_on_mp_conn_state)
		if net.match_starting.is_connected(_on_mp_match_starting):
			net.match_starting.disconnect(_on_mp_match_starting)


func _build_backdrop() -> void:
	var bg := ColorRect.new()
	bg.color = Color(0.08, 0.08, 0.09)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	# The live valley renders here; hidden until it has loaded.
	_view_box = SubViewportContainer.new()
	_view_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_view_box.stretch = true
	_view_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_view_box.modulate.a = 0.0
	add_child(_view_box)
	# Painted dusk valley: shown while the live one loads, then faded out.
	_art = TextureRect.new()
	_art.texture = load(BACKDROP)
	_art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_art.set_anchors_preset(Control.PRESET_FULL_RECT)
	_art.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_art)
	# Warm grade + vignette, heavier on the left behind the column and at the bottom.
	var vig := ColorRect.new()
	vig.set_anchors_preset(Control.PRESET_FULL_RECT)
	vig.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float d = length(p * vec2(0.8, 1.0));
	float a = smoothstep(0.7, 1.5, d) * 0.65;
	a += (1.0 - smoothstep(0.0, 0.45, UV.x)) * 0.25;
	a += smoothstep(0.75, 1.0, UV.y) * 0.25;
	COLOR = vec4(0.06, 0.04, 0.02, clamp(a, 0.0, 0.85));
}
"""
	m.shader = sh
	vig.material = m
	add_child(vig)


## Load the showcase valley into the viewport a couple of frames after the menu is up.
func _load_showcase() -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	var vp := SubViewport.new()
	vp.own_world_3d = true
	vp.msaa_3d = Viewport.MSAA_2X
	vp.gui_disable_input = true
	_view_box.add_child(vp)
	var prev_map := RTSGame.map_path
	var prev_cfg := RTSGame.launch_config.duplicate(true)
	var prev_ps := RTSGame.player_settlement
	var prev_es := RTSGame.enemy_settlement
	var prev_psig := RTSGame.player_sigil
	var prev_esig := RTSGame.enemy_sigil
	var prev_pcol := RTSGame.player_color
	var prev_ecol := RTSGame.enemy_color
	var prev_style := RTSGame.enemy_style_override
	var prev_diff := RTSGame.enemy_difficulty_override
	var prev_pai := RTSGame.player_ai_enabled
	var prev_pstyle := RTSGame.player_ai_style
	var prev_pdiff := RTSGame.player_ai_difficulty
	var prev_lt := RTSGame.local_team
	var prev_s2h := RTSGame.side2_is_human
	var prev_mp := RTSGame.multiplayer_mode
	var prev_seed := RTSGame.match_seed
	var prev_tcol := TeamColors.local_team
	RTSGame.reset_launch_config()
	RTSGame.map_path = SHOWCASE_MAP
	RTSGame.showcase = true
	var root := (load(GAME_SCENE) as PackedScene).instantiate()
	var hud := root.get_node_or_null("HUD")
	if hud != null:
		root.remove_child(hud)
		hud.free()
	vp.add_child(root)
	RTSGame.showcase = false
	RTSGame.map_path = prev_map
	RTSGame.launch_config = prev_cfg
	RTSGame.player_settlement = prev_ps
	RTSGame.enemy_settlement = prev_es
	RTSGame.player_sigil = prev_psig
	RTSGame.enemy_sigil = prev_esig
	RTSGame.player_color = prev_pcol
	RTSGame.enemy_color = prev_ecol
	RTSGame.enemy_style_override = prev_style
	RTSGame.enemy_difficulty_override = prev_diff
	RTSGame.player_ai_enabled = prev_pai
	RTSGame.player_ai_style = prev_pstyle
	RTSGame.player_ai_difficulty = prev_pdiff
	RTSGame.local_team = prev_lt
	RTSGame.side2_is_human = prev_s2h
	RTSGame.multiplayer_mode = prev_mp
	RTSGame.match_seed = prev_seed
	TeamColors.local_team = prev_tcol
	_game = root.get_node_or_null("Game") as RTSGame
	_rig = root.get_node_or_null("CameraRig") as Node3D
	_cam = _rig.get_node_or_null("Camera3D") as Camera3D if _rig != null else null
	if _game == null or _rig == null or _cam == null or _game.map_data == null or not _game.map_data.is_valid():
		return  # keep the painted backdrop
	# Aim at the middle of the town rather than the Town Center alone.
	var bs := _game.get_buildings()
	if bs.is_empty():
		var sv := _game.start_view()
		_focus = Vector3(sv.x, 0.0, sv.y)
	else:
		for b in bs:
			_focus += b.global_position
		_focus /= float(bs.size())
		_focus.y = 0.0
	_cam.h_offset = -1.5  # frame the town right of the glass column
	_add_haze(root)
	_cam.set_cull_mask_value(HIDDEN_LAYER, false)
	_hide_labels()
	_put_villagers_to_work()
	_process(0.0)
	var tw := create_tween().set_parallel(true)
	tw.tween_property(_view_box, "modulate:a", 1.0, 1.2)
	tw.tween_property(_art, "modulate:a", 0.0, 1.6)


## Warm depth haze: the valley fades into dusk mist with distance, hiding the map's edge.
func _add_haze(root: Node) -> void:
	var we := root.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if we == null or we.environment == null:
		return
	var env := we.environment.duplicate() as Environment
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_light_color = Color(0.70, 0.66, 0.60)
	env.fog_light_energy = 1.0
	env.fog_density = 1.0
	env.fog_depth_begin = 22.0
	env.fog_depth_end = 48.0
	env.fog_depth_curve = 1.6
	env.fog_sky_affect = 1.0
	we.environment = env


const HIDDEN_LAYER := 20  # render layer the menu camera skips


## World text (farm stock, build countdowns) is HUD clutter in a title shot.
func _hide_labels() -> void:
	var stack: Array[Node] = [_game]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Label3D:
			(n as Label3D).layers = 1 << (HIDDEN_LAYER - 1)
		stack.append_array(n.get_children())


## Farmers on the farm (its 3 slots), the rest to the nearest wood / gold / stone.
func _put_villagers_to_work() -> void:
	var rm := _game.resource_manager()
	var field: RTSResourceNode = null
	for b in _game.get_buildings():
		if b.farm != null:
			field = b.farm.field
	var n := 0
	for u in _game.units:
		if u.unit_type != "villager":
			continue
		if field != null and n < field.max_gatherers:
			u.gather_from(field, rm)
		else:
			for kind in ["wood", "gold", "stone"]:
				var r := _game.nearest_resource(kind, u.global_position, 30.0)
				if r != null:
					u.gather_from(r, rm)
					break
		n += 1


## Slow cinematic drift: the rig circles the Town Center at low height; troops mill about.
func _process(delta: float) -> void:
	if _cam == null or not is_instance_valid(_cam):
		return
	_t += delta
	_rig.rotation.y = 0.35 + _t * 0.025
	_rig.position = _focus + Vector3(sin(_t * 0.05) * 3.0, 0.0, cos(_t * 0.04) * 2.0)
	# High enough to keep the map's edge below the frame, low enough to read as a title shot.
	_cam.position = Vector3(0.0, 9.0 + sin(_t * 0.07) * 0.5, 15.0)
	_cam.look_at(_rig.global_position + Vector3(0, 0.8, 0), Vector3.UP)
	_mill_t -= delta
	if _mill_t <= 0.0:
		_mill_t = 5.0
		_hide_labels()
		for u in _game.units:
			if u.is_military() and randf() < 0.5:
				var home := u.get_meta("home", u.global_position) as Vector3
				u.set_meta("home", home)
				u.move_to(home + Vector3(randf_range(-3, 3), 0, randf_range(-3, 3)))


## Centred title text with extra letter spacing and a dark outline (the logo's lettering).
func _spaced_label(text: String, px: int, colour: Color, spacing: int, bold: bool) -> Label:
	var l := Label.new()
	l.text = text
	var f := FontVariation.new()
	f.base_font = HUDStyle.serif_bold() if bold else HUDStyle.serif()
	f.spacing_glyph = spacing
	l.add_theme_font_override("font", f)
	l.add_theme_font_size_override("font_size", px)
	l.add_theme_color_override("font_color", colour)
	l.add_theme_color_override("font_outline_color", Color(0.14, 0.10, 0.06))
	l.add_theme_constant_override("outline_size", 6 if bold else 3)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55))
	l.add_theme_constant_override("shadow_offset_y", 4)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.anchor_left = 0.0
	l.anchor_right = 1.0
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## The left column: frosted glass over the live valley, gold hairline on its right edge;
## seal and title at the top, the menu entries in the middle, the build line at the foot.
func _build_column() -> void:
	var glass := ColorRect.new()
	glass.anchor_bottom = 1.0
	glass.offset_right = COLUMN_W
	glass.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var m := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = """shader_type canvas_item;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
void fragment() {
	vec3 c = textureLod(screen_tex, SCREEN_UV, 4.0).rgb;
	c = mix(c, vec3(0.07, 0.055, 0.04), 0.55);
	c += vec3(0.05, 0.04, 0.02) * (1.0 - UV.y);   // faint warm sheen at the top
	COLOR = vec4(c, 1.0);
}
"""
	m.shader = sh
	glass.material = m
	add_child(glass)
	var edge := ColorRect.new()
	edge.color = Color(GOLD, 0.7)
	edge.anchor_bottom = 1.0
	edge.offset_left = COLUMN_W
	edge.offset_right = COLUMN_W + 1.0
	edge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(edge)

	var margin := MarginContainer.new()
	margin.anchor_bottom = 1.0
	margin.offset_right = COLUMN_W
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 30)
	margin.add_theme_constant_override("margin_top", 40)
	margin.add_theme_constant_override("margin_bottom", 28)
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	margin.add_child(col)

	var seal := TextureRect.new()
	seal.texture = load(SEAL)
	seal.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	seal.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	seal.custom_minimum_size = Vector2(0, 104)
	seal.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(seal)
	col.add_child(_spaced_label("THE", 18, GOLD, 12, false))
	col.add_child(_spaced_label("JADE IMPERIUM", 38, Color(0.97, 0.91, 0.78), 3, true))
	var rule := _TitleRule.new()
	rule.custom_minimum_size = Vector2(0, 14)
	col.add_child(rule)

	var top_gap := Control.new()
	top_gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	top_gap.size_flags_stretch_ratio = 0.18
	col.add_child(top_gap)
	_head = HUDStyle.label("IMPERIAL COURT", 14, GOLD)
	_head.add_theme_constant_override("outline_size", 0)
	col.add_child(_head)
	var hr := ColorRect.new()
	hr.color = GOLD_DIM
	hr.custom_minimum_size = Vector2(0, 1)
	col.add_child(hr)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 8)
	col.add_child(gap)
	_list_scroll = ScrollContainer.new()
	_list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_list_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_list_scroll.size_flags_stretch_ratio = 1.0
	col.add_child(_list_scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 4)
	_list_scroll.add_child(_list)
	var bottom_gap := Control.new()
	bottom_gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bottom_gap.size_flags_stretch_ratio = 0.12
	col.add_child(bottom_gap)
	var build := HUDStyle.label("PRE-ALPHA  •  BUILD %s" % preload("res://scripts/rts/rts_network.gd").build_id(), 13, Color(0.86, 0.80, 0.66, 0.7))
	build.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(build)
	_show_court()


## The main entries.
func _show_court() -> void:
	if _briefing_panel != null:
		_briefing_panel.visible = false
	_head.text = "IMPERIAL COURT"
	_clear_list()
	var first := true
	for it in ITEMS:
		# Web build: single-player only (ENet is unavailable in browsers), and no Quit.
		if OS.has_feature("web") and str(it[1]) in ["multiplayer", "quit"]:
			continue
		var b := _menu_button(str(it[0]), bool(it[2]), str(it[3]))
		var action := str(it[1])
		b.pressed.connect(func() -> void: _on_action(action))
		_list.add_child(b)
		if first and bool(it[2]):
			b.grab_focus.call_deferred()
			first = false


## Skirmish map select: every maps/*.rtsmap, with its name and size, then Back.
func _show_maps() -> void:
	if _briefing_panel != null:
		_briefing_panel.visible = false
	if RTSGame.is_campaign():
		RTSGame.player_settlement = "chinese"
		RTSGame.player_sigil = "sigil_cn_qin"
		RTSGame.player_color = Color(0.14, 0.28, 0.56)
		RTSGame.enemy_color = Color(0.72, 0.14, 0.12)
	RTSGame.reset_launch_config()
	_head.text = "SKIRMISH  ·  CHOOSE A MAP"
	_clear_list()
	var first := true
	for m in list_maps(OS.is_debug_build()):
		var b := _menu_button(str(m["name"]), true, "")
		b.add_theme_font_size_override("font_size", 21)
		var reach := _age_reach(str(m["path"]))
		b.tooltip_text = "%d × %d tiles  ·  %s  (%s)" % [m["w"], m["h"], reach, str(m["path"]).get_file()]
		_add_size_column(b, "%d×%d" % [m["w"], m["h"]])
		var path: String = m["path"]
		var mname := str(m["name"])
		b.pressed.connect(func() -> void:
			RTSGame.map_path = path
			_show_faction_setup())
		var preview := func() -> void: _map_preview.show_map(path, mname, reach)
		b.focus_entered.connect(preview)
		b.mouse_entered.connect(preview)
		_list.add_child(b)
		if first:
			b.grab_focus.call_deferred()
			preview.call()
			first = false
	var back := _menu_button("Back", true, "")
	back.pressed.connect(_show_court)
	_list.add_child(back)


const SIGIL_CHOICES := {
	"chinese": [
		["sigil_cn_qin", "Qin Seal"],
		["sigil_cn_dragon", "Jade Dragon"],
		["sigil_cn_phoenix", "Phoenix"],
		["sigil_cn_tiger", "White Tiger"],
		["sigil_cn_jade_halberd", "Jade Halberds"],
	],
	"european": [
		["sigil_eu_lion", "Royal Lion"],
		["sigil_eu_eagle", "Imperial Eagle"],
		["sigil_eu_tower", "Fortress Cross"],
		["sigil_eu_stag", "Crowned Stag"],
		["sigil_eu_fleur", "Fleur-de-Lis"],
	],
	"steppe": [
		["sigil_st_horse", "Rearing Horse"],
		["sigil_st_wolf", "Grey Wolf"],
		["sigil_st_eagle", "Golden Eagle"],
		["sigil_st_toono", "Sky Crown"],
		["sigil_st_tug", "Horsetail Standards"],
	],
}

const SETTLEMENT_CHOICES := [["chinese", "Chinese"], ["european", "European"], ["steppe", "Steppe"]]

const TEAM_COLOR_CHOICES := TeamColors.CHOICES

const ENEMY_STYLE_CHOICES := [
	["", "Map Default"],
	["adaptive", "Adaptive (Learns)"],
	["random", "Random"],
	["balanced", "Balanced"],
	["rush", "Rush"],
	["aggressive", "Aggressive"],
	["defensive", "Defensive"],
	["turtle", "Turtle"],
	["boom", "Boom"],
]

const ENEMY_DIFF_CHOICES := [
	["", "Auto"],
	["easy", "Easy"],
	["normal", "Normal"],
	["hard", "Hard"],
]

const ENEMY_STYLE_DESC := {
	"adaptive": "Learns from past rounds & evolves doctrine/mix",
	"random": "Randomly rolls a varied personality & doctrine each match",
	"balanced": "Well-rounded economy, expansion & combined-arms",
	"rush": "Early barracks & fast raiding pressure",
	"aggressive": "Relentless attacks & flanking squads",
	"defensive": "Fortifies early with walls & watch towers",
	"turtle": "Heavy fortifications & slow siege buildup",
	"boom": "Greedy villager boom & rapid Age-ups",
}

const ENEMY_DIFF_DESC := {
	"easy": "Relaxed pace",
	"normal": "Standard pace",
	"hard": "Fast & adaptive",
}


const START_AGE_CHOICES := [[1, "Age I"], [2, "Age II"], [3, "Age III"], [4, "Age IV"], [5, "Age V"]]
const START_RES_CHOICES := [["standard", "Standard"], ["high", "High"], ["very_high", "Very High"]]


## Starting Age and Starting Resources (Skirmish setup and the multiplayer lobby). Read-only
## text for a guest; on_change(age, resources) when the host / player picks.
func _match_options_row(age: int, res: String, editable: bool, on_change: Callable) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var mk := func(title: String, choices: Array, cur: Variant, pick: Callable) -> void:
		var l := HUDStyle.label(title, 13, GOLD_BRIGHT, true)
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		row.add_child(l)
		if not editable:
			var cur_txt := str(cur)
			for c in choices:
				if c[0] == cur:
					cur_txt = c[1]
			var v := HUDStyle.label(cur_txt, 13, TEXT)
			v.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(v)
			return
		var o := _DropdownButton.new()
		o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		o.custom_minimum_size = Vector2(0, 32)
		_style_dropdown(o)
		for i in choices.size():
			o.add_item(str(choices[i][1]), i)
			if choices[i][0] == cur:
				o.selected = i
		o.item_selected.connect(func(i: int) -> void: pick.call(choices[i][0]))
		row.add_child(o)
	var age_choices := START_AGE_CHOICES.filter(func(c: Array) -> bool: return int(c[0]) <= GameData.build_age_cap())
	mk.call("Start", age_choices, age, func(v: Variant) -> void: on_change.call(int(v), res))
	mk.call("Resources", START_RES_CHOICES, res, func(v: Variant) -> void: on_change.call(age, str(v)))
	row.tooltip_text = "Both sides start in this Age (never below the map's own) with this stock. Standard keeps the map's stock."
	return row


static func _choice_label(choices: Array, key: String, fallback: String = "") -> String:
	for c in choices:
		if str(c[0]) == key:
			return str(c[1])
	return fallback if not fallback.is_empty() else key.capitalize()


static func _read_map_ai_meta(path: String) -> Dictionary:
	var w := 0
	var h := 0
	var raids := true
	var enemy_ai := "auto"
	var enemy_style := "balanced"
	var enemy_diff := "normal"
	var fa := FileAccess.open(path, FileAccess.READ)
	while fa != null and not fa.eof_reached():
		var line := fa.get_line().strip_edges()
		if line.is_empty() or line.begins_with(";") or line.begins_with("#"):
			continue
		if line.begins_with("["):
			break
		var colon := line.find(":")
		if colon < 0:
			continue
		var k := line.substr(0, colon).strip_edges().to_lower()
		var v := line.substr(colon + 1).strip_edges().to_lower()
		match k:
			"width":
				w = int(v)
			"height":
				h = int(v)
			"raids":
				raids = not (v in ["off", "false", "no", "0"])
			"enemy_ai":
				enemy_ai = v
			"enemy_style":
				enemy_style = v
			"enemy_difficulty":
				enemy_diff = v
	var mode := "off"
	if raids and not (enemy_ai in ["off", "false", "no", "0"]):
		if enemy_ai in ["human", "raids"]:
			mode = enemy_ai
		else:
			mode = "human" if (w >= 32 and h >= 24) else "raids"
	return {"mode": mode, "style": enemy_style, "difficulty": enemy_diff}


func _show_faction_setup() -> void:
	if _briefing_panel != null:
		_briefing_panel.visible = false
	var ai_meta := _read_map_ai_meta(RTSGame.map_path)
	var ai_mode := str(ai_meta["mode"])
	if RTSGame.local_team == TeamColors.ENEMY and ai_mode != "human":
		RTSGame.local_team = TeamColors.PLAYER
		RTSGame.side2_is_human = false
	var is_side2 := RTSGame.local_team == TeamColors.ENEMY
	var ctrl_mode := "side2" if is_side2 else ("arena" if RTSGame.player_ai_enabled else "side1")
	var local_st := RTSGame.enemy_settlement if is_side2 else RTSGame.player_settlement
	var local_sig := RTSGame.enemy_sigil if is_side2 else RTSGame.player_sigil
	var local_col := RTSGame.enemy_color if is_side2 else RTSGame.player_color

	_head.text = "SKIRMISH  ·  SETTLEMENT & SIGIL"
	_clear_list()
	_list.add_child(_match_options_row(int(RTSGame.launch_config.get("start_age", 1)),
		str(RTSGame.launch_config.get("start_resources", "standard")), true,
		func(age: int, res: String) -> void:
			RTSGame.launch_config["start_age"] = age
			RTSGame.launch_config["start_resources"] = res))

	var civ_row := HBoxContainer.new()
	civ_row.add_theme_constant_override("separation", 8)
	_list.add_child(civ_row)
	for civ in SETTLEMENT_CHOICES:
		var cid: String = civ[0]
		var cb := _choice_button(str(civ[1]))
		if local_st == cid:
			cb.modulate = Color(1.2, 1.12, 0.88)
		cb.pressed.connect(func() -> void:
			var sync_opp := RTSGame.enemy_settlement == RTSGame.player_settlement
			if is_side2:
				RTSGame.enemy_settlement = cid
				RTSGame.enemy_sigil = str(SIGIL_CHOICES[cid][0][0])
				if sync_opp:
					RTSGame.player_settlement = cid
					RTSGame.player_sigil = str(SIGIL_CHOICES[cid][1][0]) if SIGIL_CHOICES[cid].size() > 1 else str(SIGIL_CHOICES[cid][0][0])
			else:
				RTSGame.player_settlement = cid
				RTSGame.player_sigil = str(SIGIL_CHOICES[cid][0][0])
				if sync_opp:
					RTSGame.enemy_settlement = cid
					RTSGame.enemy_sigil = str(SIGIL_CHOICES[cid][1][0]) if SIGIL_CHOICES[cid].size() > 1 else str(SIGIL_CHOICES[cid][0][0])
			_show_faction_setup())
		civ_row.add_child(cb)

	var sig_lbl := HUDStyle.label("CHOOSE SIGIL", 13, GOLD_BRIGHT, true)
	_list.add_child(sig_lbl)
	var sig_grid := GridContainer.new()
	sig_grid.columns = 5
	sig_grid.add_theme_constant_override("h_separation", 6)
	sig_grid.add_theme_constant_override("v_separation", 6)
	_list.add_child(sig_grid)
	var pool: Array = SIGIL_CHOICES.get(local_st, SIGIL_CHOICES["chinese"])
	for item in pool:
		var sid: String = item[0]
		var sname: String = item[1]
		var sb := Button.new()
		sb.custom_minimum_size = Vector2(68, 68)
		sb.tooltip_text = sname
		sb.focus_mode = Control.FOCUS_NONE
		var active := local_sig == sid
		sb.modulate = Color(1.25, 1.15, 0.85) if active else Color(0.78, 0.78, 0.78)
		var tex := load("res://assets/ui/sigils/%s.jpg" % sid) as Texture2D
		if tex != null:
			var at := AtlasTexture.new()
			at.atlas = tex
			at.region = Rect2(tex.get_width() * 0.04, tex.get_height() * 0.10, tex.get_width() * 0.44, tex.get_height() * 0.80)
			var tr := TextureRect.new()
			tr.texture = at
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.set_anchors_preset(Control.PRESET_FULL_RECT)
			tr.offset_left = 4
			tr.offset_top = 4
			tr.offset_right = -4
			tr.offset_bottom = -4
			tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
			sb.add_child(tr)
		sb.pressed.connect(func() -> void:
			if is_side2:
				RTSGame.enemy_sigil = sid
			else:
				RTSGame.player_sigil = sid
			_show_faction_setup())
		sig_grid.add_child(sb)

	var col_lbl := HUDStyle.label("TEAM COLOR", 13, GOLD_BRIGHT, true)
	_list.add_child(col_lbl)
	var col_row := HBoxContainer.new()
	col_row.add_theme_constant_override("separation", 6)
	_list.add_child(col_row)
	for tc in TEAM_COLOR_CHOICES:
		var cname: String = tc[0]
		var cval: Color = tc[1]
		var sw := Button.new()
		sw.custom_minimum_size = Vector2(44, 30)
		sw.tooltip_text = cname
		sw.focus_mode = Control.FOCUS_NONE
		var sb_flat := StyleBoxFlat.new()
		sb_flat.bg_color = cval
		sb_flat.border_color = GOLD_BRIGHT if local_col.is_equal_approx(cval) else Color(0.3, 0.25, 0.18)
		sb_flat.set_border_width_all(3 if local_col.is_equal_approx(cval) else 1)
		sb_flat.set_corner_radius_all(4)
		sw.add_theme_stylebox_override("normal", sb_flat)
		sw.add_theme_stylebox_override("hover", sb_flat)
		sw.add_theme_stylebox_override("pressed", sb_flat)
		sw.pressed.connect(func() -> void:
			if is_side2:
				RTSGame.enemy_color = cval
				RTSGame.player_color = Color(0.14, 0.28, 0.56) if cval.r > 0.55 and cval.g < 0.25 else Color(0.72, 0.14, 0.12)
			else:
				RTSGame.player_color = cval
				# Keep opponent visually distinct if player picks Royal Crimson
				RTSGame.enemy_color = Color(0.14, 0.12, 0.12) if cval.r > 0.55 and cval.g < 0.25 else Color(0.72, 0.14, 0.12)
			_show_faction_setup())
		col_row.add_child(sw)

	var ai_top_gap := Control.new()
	ai_top_gap.custom_minimum_size = Vector2(0, 6)
	_list.add_child(ai_top_gap)

	var p_head := HBoxContainer.new()
	p_head.add_theme_constant_override("separation", 6)
	_list.add_child(p_head)
	p_head.add_child(HUDStyle.label("PLAYER CONTROL", 13, GOLD_BRIGHT, true))
	var p_badge_txt := "Human · Side 2" if ctrl_mode == "side2" else ("AI: %s · %s" % [
		_choice_label(ENEMY_STYLE_CHOICES, RTSGame.player_ai_style, RTSGame.player_ai_style.capitalize()),
		_choice_label(ENEMY_DIFF_CHOICES, RTSGame.player_ai_difficulty, RTSGame.player_ai_difficulty.capitalize()),
	] if ctrl_mode == "arena" else "Human · Side 1")
	var p_badge := HUDStyle.label(p_badge_txt, 11, Color(0.55, 0.90, 0.72) if ctrl_mode != "side1" else Color(0.76, 0.67, 0.48))
	p_badge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	p_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	p_head.add_child(p_badge)

	var p_card := PanelContainer.new()
	var p_card_sb := HUDStyle.panel(Color(0.06, 0.05, 0.04, 0.70), Color(GOLD_DIM, 0.60), 1, 4, Vector4(10, 8, 10, 8))
	p_card_sb.shadow_size = 0
	p_card.add_theme_stylebox_override("panel", p_card_sb)
	_list.add_child(p_card)

	var p_box := VBoxContainer.new()
	p_box.add_theme_constant_override("separation", 7)
	p_card.add_child(p_box)

	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 6)
	p_box.add_child(mode_row)
	for pm in [
		["side1", "Human (Side 1)", "Control Side 1 manually"],
		["side2", "Human (Side 2)", "Control Side 2 manually against Side 1 AI (PvP perspective test)"],
		["arena", "AI vs AI", "Pit an AI Commander on Side 1 against Side 2 AI (AI vs AI Arena)"],
	]:
		var mk := str(pm[0])
		var mb := Button.new()
		mb.text = str(pm[1])
		mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mb.custom_minimum_size = Vector2(0, 28)
		mb.focus_mode = Control.FOCUS_NONE
		var s2_blocked := (mk == "side2" and ai_mode != "human")
		mb.disabled = s2_blocked
		mb.tooltip_text = "Requires a 1v1 Skirmish map (not Raider Waves or Sandbox)" if s2_blocked else str(pm[2])
		_apply_pill_style(mb, ctrl_mode == mk)
		mb.add_theme_font_size_override("font_size", 12)
		if s2_blocked:
			mb.modulate = Color(0.55, 0.55, 0.55)
		mb.pressed.connect(func() -> void:
			if ctrl_mode != mk:
				match mk:
					"side1":
						RTSGame.local_team = TeamColors.PLAYER
						RTSGame.player_ai_enabled = false
						RTSGame.side2_is_human = false
					"side2":
						RTSGame.local_team = TeamColors.ENEMY
						RTSGame.player_ai_enabled = true
						RTSGame.side2_is_human = true
					"arena":
						RTSGame.local_team = TeamColors.PLAYER
						RTSGame.player_ai_enabled = true
						RTSGame.side2_is_human = false
				_show_faction_setup())
		mode_row.add_child(mb)

	if ctrl_mode == "side2":
		var s2_note := HUDStyle.label("Playing Side 2 manually against Side 1 AI (configured below).", 12, Color(0.76, 0.70, 0.58))
		s2_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		p_box.add_child(s2_note)
	elif ctrl_mode == "arena":
		var p_desc_lbl := HUDStyle.label("", 12, Color(0.76, 0.70, 0.58))
		p_desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var p_styles: Array = ENEMY_STYLE_CHOICES.slice(1)
		var p_diffs: Array = ENEMY_DIFF_CHOICES.slice(1)
		var update_p_summary := func() -> void:
			var s_desc := str(ENEMY_STYLE_DESC.get(RTSGame.player_ai_style, RTSGame.player_ai_style.capitalize()))
			var d_desc := str(ENEMY_DIFF_DESC.get(RTSGame.player_ai_difficulty, RTSGame.player_ai_difficulty.capitalize()))
			p_desc_lbl.text = "%s · %s" % [s_desc, d_desc]
			p_badge.text = "AI: %s · %s" % [
				_choice_label(p_styles, RTSGame.player_ai_style, RTSGame.player_ai_style.capitalize()),
				_choice_label(p_diffs, RTSGame.player_ai_difficulty, RTSGame.player_ai_difficulty.capitalize()),
			]

		var p_style_row := HBoxContainer.new()
		p_style_row.add_theme_constant_override("separation", 8)
		p_box.add_child(p_style_row)
		var pst_lbl := HUDStyle.label("Style", 13, GOLD)
		pst_lbl.custom_minimum_size = Vector2(68, 0)
		pst_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		p_style_row.add_child(pst_lbl)

		var p_style_opt := _DropdownButton.new()
		p_style_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		p_style_opt.custom_minimum_size = Vector2(0, 32)
		p_style_opt.alignment = HORIZONTAL_ALIGNMENT_LEFT
		p_style_opt.clip_text = true
		p_style_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_style_dropdown(p_style_opt)
		var p_sel_idx := 0
		for i in p_styles.size():
			var sc: Array = p_styles[i]
			p_style_opt.add_item(str(sc[1]), i)
			if str(sc[0]) == RTSGame.player_ai_style:
				p_sel_idx = i
		p_style_opt.selected = p_sel_idx
		p_style_opt.item_selected.connect(func(idx: int) -> void:
			if idx >= 0 and idx < p_styles.size():
				RTSGame.player_ai_style = str(p_styles[idx][0])
			update_p_summary.call())
		p_style_row.add_child(p_style_opt)

		var p_diff_row := HBoxContainer.new()
		p_diff_row.add_theme_constant_override("separation", 8)
		p_box.add_child(p_diff_row)
		var pdf_lbl := HUDStyle.label("Difficulty", 13, GOLD)
		pdf_lbl.custom_minimum_size = Vector2(68, 0)
		pdf_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		p_diff_row.add_child(pdf_lbl)

		var p_pills_row := HBoxContainer.new()
		p_pills_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		p_pills_row.add_theme_constant_override("separation", 4)
		p_diff_row.add_child(p_pills_row)

		var p_pills: Array[Button] = []
		var refresh_p_pills := func() -> void:
			for i in p_pills.size():
				_apply_pill_style(p_pills[i], str(p_diffs[i][0]) == RTSGame.player_ai_difficulty)

		for i in p_diffs.size():
			var dc: Array = p_diffs[i]
			var d_key := str(dc[0])
			var d_lbl := str(dc[1])
			var pb := Button.new()
			pb.text = d_lbl
			pb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			pb.custom_minimum_size = Vector2(0, 28)
			pb.focus_mode = Control.FOCUS_NONE
			pb.tooltip_text = str(ENEMY_DIFF_DESC.get(d_key, d_lbl))
			pb.pressed.connect(func() -> void:
				RTSGame.player_ai_difficulty = d_key
				refresh_p_pills.call()
				update_p_summary.call())
			p_pills.append(pb)
			p_pills_row.add_child(pb)

		refresh_p_pills.call()
		update_p_summary.call()
		p_box.add_child(p_desc_lbl)

	var ai_mid_gap := Control.new()
	ai_mid_gap.custom_minimum_size = Vector2(0, 6)
	_list.add_child(ai_mid_gap)

	var map_style_key := str(ai_meta["style"])
	var map_diff_key := str(ai_meta["difficulty"])
	var map_style_lbl := _choice_label(ENEMY_STYLE_CHOICES, map_style_key, map_style_key.capitalize())
	var map_diff_lbl := _choice_label(ENEMY_DIFF_CHOICES, map_diff_key, map_diff_key.capitalize())

	var ai_head := HBoxContainer.new()
	ai_head.add_theme_constant_override("separation", 6)
	_list.add_child(ai_head)
	ai_head.add_child(HUDStyle.label("OPPONENT AI (SIDE 1)" if is_side2 else "ENEMY AI", 13, GOLD_BRIGHT, true))
	var badge_text := ""
	if is_side2:
		badge_text = "Side 1: %s · %s" % [
			_choice_label(ENEMY_STYLE_CHOICES, RTSGame.player_ai_style, RTSGame.player_ai_style.capitalize()),
			_choice_label(ENEMY_DIFF_CHOICES, RTSGame.player_ai_difficulty, RTSGame.player_ai_difficulty.capitalize()),
		]
	else:
		badge_text = "Map: %s · %s" % [map_style_lbl, map_diff_lbl] if ai_mode == "human" else ("Raider Waves" if ai_mode == "raids" else "Sandbox")
	var ai_badge := HUDStyle.label(badge_text, 11, Color(0.76, 0.67, 0.48))
	ai_badge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ai_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	ai_badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ai_head.add_child(ai_badge)

	var ai_card := PanelContainer.new()
	var card_sb := HUDStyle.panel(Color(0.06, 0.05, 0.04, 0.70), Color(GOLD_DIM, 0.60), 1, 4, Vector4(10, 8, 10, 8))
	card_sb.shadow_size = 0
	ai_card.add_theme_stylebox_override("panel", card_sb)
	_list.add_child(ai_card)

	if not is_side2 and ai_mode != "human":
		var msg := "No enemy AI on this map (Sandbox mode)." if ai_mode == "off" else "This map uses scripted Raider Waves."
		var note := HUDStyle.label(msg, 13, TEXT_OFF)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ai_card.add_child(note)
	else:
		var ai_box := VBoxContainer.new()
		ai_box.add_theme_constant_override("separation", 7)
		ai_card.add_child(ai_box)

		var desc_lbl := HUDStyle.label("", 12, Color(0.76, 0.70, 0.58))
		desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART

		var opp_styles: Array = ENEMY_STYLE_CHOICES.slice(1) if is_side2 else ENEMY_STYLE_CHOICES
		var opp_diffs: Array = ENEMY_DIFF_CHOICES.slice(1) if is_side2 else ENEMY_DIFF_CHOICES

		var update_summary := func() -> void:
			var eff_s := RTSGame.player_ai_style if is_side2 else (RTSGame.enemy_style_override if not RTSGame.enemy_style_override.is_empty() else map_style_key)
			var eff_d := RTSGame.player_ai_difficulty if is_side2 else (RTSGame.enemy_difficulty_override if not RTSGame.enemy_difficulty_override.is_empty() else map_diff_key)
			var s_desc := str(ENEMY_STYLE_DESC.get(eff_s, map_style_lbl))
			var d_desc := str(ENEMY_DIFF_DESC.get(eff_d, map_diff_lbl))
			desc_lbl.text = "%s · %s" % [s_desc, d_desc]
			if is_side2:
				ai_badge.text = "Side 1: %s · %s" % [
					_choice_label(opp_styles, RTSGame.player_ai_style, RTSGame.player_ai_style.capitalize()),
					_choice_label(opp_diffs, RTSGame.player_ai_difficulty, RTSGame.player_ai_difficulty.capitalize()),
				]

		var e_civ_row := HBoxContainer.new()
		e_civ_row.add_theme_constant_override("separation", 8)
		ai_box.add_child(e_civ_row)
		var ec_lbl := HUDStyle.label("Faction", 13, GOLD)
		ec_lbl.custom_minimum_size = Vector2(68, 0)
		ec_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		e_civ_row.add_child(ec_lbl)
		var e_civ_pills := HBoxContainer.new()
		e_civ_pills.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		e_civ_pills.add_theme_constant_override("separation", 4)
		e_civ_row.add_child(e_civ_pills)
		var ec_btns: Array[Button] = []
		var refresh_ec_pills := func() -> void:
			var opp_cur := RTSGame.player_settlement if is_side2 else RTSGame.enemy_settlement
			for i in ec_btns.size():
				var k := str(SETTLEMENT_CHOICES[i][0])
				_apply_pill_style(ec_btns[i], opp_cur == k)
		for eciv in SETTLEMENT_CHOICES:
			var eid: String = str(eciv[0])
			var eb := Button.new()
			eb.text = str(eciv[1])
			eb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			eb.custom_minimum_size = Vector2(0, 28)
			eb.focus_mode = Control.FOCUS_NONE
			eb.pressed.connect(func() -> void:
				var sig_pick := str(SIGIL_CHOICES[eid][1][0]) if SIGIL_CHOICES[eid].size() > 1 else str(SIGIL_CHOICES[eid][0][0])
				if is_side2:
					RTSGame.player_settlement = eid
					RTSGame.player_sigil = sig_pick
				else:
					RTSGame.enemy_settlement = eid
					RTSGame.enemy_sigil = sig_pick
				refresh_ec_pills.call())
			ec_btns.append(eb)
			e_civ_pills.add_child(eb)
		refresh_ec_pills.call()

		var style_row := HBoxContainer.new()
		style_row.add_theme_constant_override("separation", 8)
		ai_box.add_child(style_row)
		var st_lbl := HUDStyle.label("Style", 13, GOLD)
		st_lbl.custom_minimum_size = Vector2(68, 0)
		st_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		style_row.add_child(st_lbl)

		var style_opt := _DropdownButton.new()
		style_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		style_opt.custom_minimum_size = Vector2(0, 32)
		style_opt.alignment = HORIZONTAL_ALIGNMENT_LEFT
		style_opt.clip_text = true
		style_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_style_dropdown(style_opt)
		var sel_idx := 0
		var cur_st := RTSGame.player_ai_style if is_side2 else RTSGame.enemy_style_override
		for i in opp_styles.size():
			var sc: Array = opp_styles[i]
			var key := str(sc[0])
			var item_txt := "Map Default (%s)" % map_style_lbl if key.is_empty() else str(sc[1])
			style_opt.add_item(item_txt, i)
			if key == cur_st:
				sel_idx = i
		style_opt.selected = sel_idx
		style_opt.item_selected.connect(func(idx: int) -> void:
			if idx >= 0 and idx < opp_styles.size():
				var picked := str(opp_styles[idx][0])
				if is_side2:
					RTSGame.player_ai_style = picked
				else:
					RTSGame.enemy_style_override = picked
			update_summary.call())
		style_row.add_child(style_opt)

		var diff_row := HBoxContainer.new()
		diff_row.add_theme_constant_override("separation", 8)
		ai_box.add_child(diff_row)
		var df_lbl := HUDStyle.label("Difficulty", 13, GOLD)
		df_lbl.custom_minimum_size = Vector2(68, 0)
		df_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		diff_row.add_child(df_lbl)

		var pills_row := HBoxContainer.new()
		pills_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pills_row.add_theme_constant_override("separation", 4)
		diff_row.add_child(pills_row)

		var pills: Array[Button] = []
		var refresh_pills := func() -> void:
			var cur_df := RTSGame.player_ai_difficulty if is_side2 else RTSGame.enemy_difficulty_override
			for i in pills.size():
				var dc: Array = opp_diffs[i]
				_apply_pill_style(pills[i], str(dc[0]) == cur_df)

		for i in opp_diffs.size():
			var dc: Array = opp_diffs[i]
			var d_key := str(dc[0])
			var d_lbl := str(dc[1])
			var pb := Button.new()
			pb.text = d_lbl
			pb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			pb.custom_minimum_size = Vector2(0, 28)
			pb.focus_mode = Control.FOCUS_NONE
			pb.tooltip_text = "Use map default (%s)" % map_diff_lbl if d_key.is_empty() else str(ENEMY_DIFF_DESC.get(d_key, d_lbl))
			pb.pressed.connect(func() -> void:
				if is_side2:
					RTSGame.player_ai_difficulty = d_key
				else:
					RTSGame.enemy_difficulty_override = d_key
				refresh_pills.call()
				update_summary.call())
			pills.append(pb)
			pills_row.add_child(pb)

		refresh_pills.call()
		update_summary.call()
		ai_box.add_child(desc_lbl)

	var ai_mem := RTSAIMemory.load_memory()
	var evolved_rounds := int(ai_mem.get("total_rounds", 0))
	if evolved_rounds > 0:
		var mem_row := HBoxContainer.new()
		mem_row.add_theme_constant_override("separation", 6)
		_list.add_child(mem_row)
		var mem_lbl := HUDStyle.label("AI Memory: %d round%s evolved" % [evolved_rounds, "" if evolved_rounds == 1 else "s"], 11, Color(0.76, 0.70, 0.56))
		mem_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mem_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		mem_row.add_child(mem_lbl)
		var reset_mem_b := Button.new()
		reset_mem_b.text = "Reset AI Memory"
		reset_mem_b.custom_minimum_size = Vector2(118, 24)
		reset_mem_b.focus_mode = Control.FOCUS_NONE
		reset_mem_b.tooltip_text = "Clear learned win/loss history & weight offsets (logs/ai_memory.json)"
		reset_mem_b.pressed.connect(func() -> void:
			RTSAIMemory.reset_memory()
			_show_faction_setup())
		mem_row.add_child(reset_mem_b)

	var ai_bot_gap := Control.new()
	ai_bot_gap.custom_minimum_size = Vector2(0, 6)
	_list.add_child(ai_bot_gap)

	var start_b := _menu_button("Start Skirmish", true, "")
	start_b.pressed.connect(func() -> void:
		_show_loading_toast("Loading Battlefield…")
		set_process(false)
		await get_tree().process_frame
		await get_tree().process_frame
		get_tree().change_scene_to_file(GAME_SCENE))
	_list.add_child(start_b)

	var back_b := _menu_button("Back to Maps", true, "")
	back_b.pressed.connect(_show_maps)
	_list.add_child(back_b)


## Map row: the name keeps the left (trimmed with "…" if it ever runs long) and the map
## size sits in its own smaller right-hand column, so the two never overlap.
const SIZE_COL := 96


func _add_size_column(b: Button, text: String) -> void:
	b.clip_text = true
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	for st in ["normal", "disabled", "hover", "focus", "pressed", "hover_pressed"]:
		var sb := (b.get_theme_stylebox(st) as StyleBox).duplicate() as StyleBox
		sb.content_margin_right = SIZE_COL
		b.add_theme_stylebox_override(st, sb)
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", HUDStyle.serif())
	l.add_theme_font_size_override("font_size", 15)
	l.add_theme_color_override("font_color", Color(0.72, 0.64, 0.50))
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.offset_right = -40  # clear of the chevron
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(l)
	# Dark ink on the gold highlight, muted gold otherwise.
	b.focus_entered.connect(func() -> void: l.add_theme_color_override("font_color", Color(0.25, 0.18, 0.08)))
	b.focus_exited.connect(func() -> void: l.add_theme_color_override("font_color", Color(0.72, 0.64, 0.50)))


## The map validator's economy gauge reports the final affordable Age.
static func _age_reach(path: String) -> String:
	var v := RTSMapValidator.validate(RTSMapParser.parse_file(path))
	var best := 1
	for a: Dictionary in v["report"].get("ages", []):
		if not a["ok"]:
			break
		best = int(a["age"])
	best = mini(best, GameData.build_age_cap())
	return "Resources reach Age %s" % ["I", "II", "III", "IV", "V"][best - 1]


func _clear_list() -> void:
	if _map_preview != null:
		_map_preview.visible = false
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()


## Maps in res://maps: [{"path", "name", "w", "h"}] from each file's header, by name. A map whose
## header says "skirmish: hidden" (test maps, the menu's showcase scene) is left out unless
## include_hidden is set.
static func list_maps(include_hidden: bool = false) -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at("res://maps"):
		if not f.ends_with(".rtsmap"):
			continue
		var path := "res://maps/" + f
		var m := {"path": path, "name": f.get_basename().capitalize(), "w": 0, "h": 0}
		var fa := FileAccess.open(path, FileAccess.READ)
		while fa != null and not fa.eof_reached():
			var line := fa.get_line().strip_edges()
			if line.begins_with("["):
				break
			if line.begins_with("name:"):
				m["name"] = line.substr(5).strip_edges()
			elif line.begins_with("width:"):
				m["w"] = int(line.substr(6))
			elif line.begins_with("height:"):
				m["h"] = int(line.substr(7))
			elif line.begins_with("skirmish:"):
				m["hidden"] = line.substr(9).strip_edges().to_lower() == "hidden"
		if bool(m.get("hidden", false)) and not include_hidden:
			continue
		out.append(m)
	out.sort_custom(func(a, b): return str(a["name"]) < str(b["name"]))
	return out


## Concept buttons: plain serif text over a thin gold rule with a small square bullet; the
## hovered / focused one becomes the gold bar with dark text and a chevron.
func _menu_button(text: String, enabled: bool, tip: String) -> Button:
	var b := _MenuButton.new()
	b.text = text
	b.disabled = not enabled
	b.tooltip_text = tip if not enabled else ""
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.custom_minimum_size = Vector2(0, 52)
	b.add_theme_font_override("font", HUDStyle.serif())
	b.add_theme_font_size_override("font_size", 23)
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_disabled_color", TEXT_OFF)
	for c in ["font_hover_color", "font_focus_color", "font_pressed_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(c, INK)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0, 0, 0, 0)
	normal.border_color = Color(GOLD_DIM, 0.8)
	normal.border_width_bottom = 1
	normal.content_margin_left = 34
	var hot := StyleBoxFlat.new()
	hot.bg_color = Color(0.74, 0.55, 0.24)
	hot.border_color = Color(0.95, 0.83, 0.55)
	hot.set_border_width_all(2)
	hot.set_corner_radius_all(3)
	hot.content_margin_left = 34
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("disabled", normal)
	b.add_theme_stylebox_override("hover", hot)
	b.add_theme_stylebox_override("focus", hot)
	b.add_theme_stylebox_override("pressed", hot)
	b.add_theme_stylebox_override("hover_pressed", hot)
	return b


## One of a row of side-by-side choices (settlement, campaign): the menu button's look, but
## centred text with small margins and no hover arrow, so three fit a row without clipping.
func _choice_button(text: String, font_px: int = 18) -> Button:
	var b := _menu_button(text, true, "")
	(b as _MenuButton).show_arrow = false
	b.alignment = HORIZONTAL_ALIGNMENT_CENTER
	b.add_theme_font_size_override("font_size", font_px)
	b.custom_minimum_size = Vector2(0, 44)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.size_flags_stretch_ratio = 1.0
	b.clip_text = true
	for st in ["normal", "disabled", "hover", "focus", "pressed", "hover_pressed"]:
		var sb := b.get_theme_stylebox(st).duplicate() as StyleBoxFlat
		sb.content_margin_left = 6
		sb.content_margin_right = 6
		b.add_theme_stylebox_override(st, sb)
	return b


func _build_settings() -> void:
	_settings = AcceptDialog.new()
	_settings.title = "Settings"
	_settings.ok_button_text = "Close"
	var v := VBoxContainer.new()
	var fs := CheckButton.new()
	fs.text = "Fullscreen"
	fs.button_pressed = DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
	fs.toggled.connect(func(on: bool) -> void:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if on else DisplayServer.WINDOW_MODE_WINDOWED))
	v.add_child(fs)
	var vs := CheckButton.new()
	vs.text = "V-Sync"
	vs.button_pressed = DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_DISABLED
	vs.toggled.connect(func(on: bool) -> void:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if on else DisplayServer.VSYNC_DISABLED))
	v.add_child(vs)
	v.add_child(HSeparator.new())
	v.add_child(Sfx.make_controls())
	_settings.add_child(v)
	add_child(_settings)


func _on_action(action: String) -> void:
	match action:
		"campaign":
			_show_campaign()
		"skirmish":
			_show_maps()
		"multiplayer":
			var net := RTSGame.net()
			if net != null:
				net.call("disconnect_session", false)
			_show_multiplayer_home()
		"settings":
			_settings.popup_centered(Vector2i(420, 330))
		"quit":
			get_tree().quit()


func _style_line_edit(le: LineEdit) -> void:
	var sb := HUDStyle.panel(Color(0.08, 0.07, 0.05, 0.96), GOLD_DIM, 1, 3, Vector4(8, 5, 8, 5))
	sb.shadow_size = 0
	var hot := sb.duplicate() as StyleBoxFlat
	hot.border_color = GOLD_BRIGHT
	le.add_theme_stylebox_override("normal", sb)
	le.add_theme_stylebox_override("focus", hot)
	le.add_theme_font_override("font", HUDStyle.serif())
	le.add_theme_font_size_override("font_size", 14)
	le.add_theme_color_override("font_color", TEXT)
	le.add_theme_color_override("font_placeholder_color", TEXT_OFF)


func _on_mp_lobby_updated(_lobby: Dictionary) -> void:
	if _mp_mode == "lobby":
		_show_mp_lobby()


func _on_mp_conn_state(state: String, detail: String) -> void:
	if _mp_mode == "lobby":
		if state == "error":
			_show_multiplayer_home(detail)
		else:
			_show_mp_lobby()
	elif _mp_mode == "home":
		if _mp_status_lbl != null and is_instance_valid(_mp_status_lbl):
			_mp_status_lbl.text = detail
			_mp_status_lbl.add_theme_color_override("font_color", Color(0.95, 0.45, 0.40) if state == "error" else GOLD)


func _on_mp_match_starting(_payload: Dictionary) -> void:
	_mp_mode = ""
	_show_loading_toast("Launching Multiplayer Match…")
	set_process(false)
	await get_tree().process_frame
	await get_tree().process_frame
	get_tree().change_scene_to_file(GAME_SCENE)


func _show_multiplayer_home(err_msg: String = "") -> void:
	_mp_mode = "home"
	if _briefing_panel != null:
		_briefing_panel.visible = false
	_head.text = "MULTIPLAYER  ·  LAN"
	_clear_list()

	var net := RTSGame.net()
	var def_port := int(net.get("DEFAULT_PORT")) if net != null else 28960

	# Official-release addons may provide optional menu entries.
	var online_addon := get_node_or_null("/root/RTSOnline")
	if online_addon != null:
		_head.text = "MULTIPLAYER  ·  ONLINE / LAN"
		online_addon.call("add_menu_controls", self, _list)

	var host_card := PanelContainer.new()
	var h_sb := HUDStyle.panel(Color(0.06, 0.05, 0.04, 0.78), Color(GOLD_DIM, 0.75), 1, 4, Vector4(12, 10, 12, 10))
	h_sb.shadow_size = 0
	host_card.add_theme_stylebox_override("panel", h_sb)
	_list.add_child(host_card)
	var hv := VBoxContainer.new()
	hv.add_theme_constant_override("separation", 8)
	host_card.add_child(hv)
	hv.add_child(HUDStyle.label("HOST LAN MATCH (SIDE 1)", 13, GOLD_BRIGHT, true))
	var host_hint := HUDStyle.label("Start a 1v1 match as Side 1. A second player joins via 127.0.0.1 (this PC) or your LAN IP.", 12, TEXT_OFF)
	host_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hv.add_child(host_hint)
	var hp_row := HBoxContainer.new()
	hp_row.add_theme_constant_override("separation", 8)
	hv.add_child(hp_row)
	var hp_lbl := HUDStyle.label("Port", 13, GOLD)
	hp_lbl.custom_minimum_size = Vector2(54, 0)
	hp_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hp_row.add_child(hp_lbl)
	var host_port_edit := LineEdit.new()
	host_port_edit.text = str(def_port)
	host_port_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_line_edit(host_port_edit)
	hp_row.add_child(host_port_edit)
	var host_btn := _menu_button("Host Match", true, "Create a LAN lobby as Side 1")
	host_btn.add_theme_font_size_override("font_size", 18)
	host_btn.pressed.connect(func() -> void:
		var n := RTSGame.net()
		if n == null:
			return
		var p := clampi(int(host_port_edit.text.strip_edges()), 1024, 65535) if host_port_edit.text.strip_edges().is_valid_int() else def_port
		if int(n.call("host_lan", p)) == OK:
			_show_mp_lobby())
	hv.add_child(host_btn)

	var mid_gap := Control.new()
	mid_gap.custom_minimum_size = Vector2(0, 6)
	_list.add_child(mid_gap)

	var join_card := PanelContainer.new()
	var j_sb := HUDStyle.panel(Color(0.06, 0.05, 0.04, 0.78), Color(GOLD_DIM, 0.75), 1, 4, Vector4(12, 10, 12, 10))
	j_sb.shadow_size = 0
	join_card.add_theme_stylebox_override("panel", j_sb)
	_list.add_child(join_card)
	var jv := VBoxContainer.new()
	jv.add_theme_constant_override("separation", 8)
	join_card.add_child(jv)
	jv.add_child(HUDStyle.label("JOIN LAN MATCH (SIDE 2)", 13, GOLD_BRIGHT, true))
	var ip_row := HBoxContainer.new()
	ip_row.add_theme_constant_override("separation", 8)
	jv.add_child(ip_row)
	var ip_lbl := HUDStyle.label("Host IP", 13, GOLD)
	ip_lbl.custom_minimum_size = Vector2(54, 0)
	ip_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ip_row.add_child(ip_lbl)
	_mp_ip_edit = LineEdit.new()
	_mp_ip_edit.text = "127.0.0.1"
	_mp_ip_edit.placeholder_text = "127.0.0.1 or LAN IP"
	_mp_ip_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_line_edit(_mp_ip_edit)
	ip_row.add_child(_mp_ip_edit)

	var jp_row := HBoxContainer.new()
	jp_row.add_theme_constant_override("separation", 8)
	jv.add_child(jp_row)
	var jp_lbl := HUDStyle.label("Port", 13, GOLD)
	jp_lbl.custom_minimum_size = Vector2(54, 0)
	jp_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	jp_row.add_child(jp_lbl)
	_mp_port_edit = LineEdit.new()
	_mp_port_edit.text = str(def_port)
	_mp_port_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_line_edit(_mp_port_edit)
	jp_row.add_child(_mp_port_edit)

	_mp_connect_btn = _menu_button("Join Match", true, "Connect to the Host lobby as Side 2")
	_mp_connect_btn.add_theme_font_size_override("font_size", 18)
	_mp_connect_btn.pressed.connect(func() -> void:
		var n := RTSGame.net()
		if n == null:
			return
		var ip_txt := _mp_ip_edit.text.strip_edges()
		if ip_txt.is_empty():
			ip_txt = "127.0.0.1"
		var p := clampi(int(_mp_port_edit.text.strip_edges()), 1024, 65535) if _mp_port_edit.text.strip_edges().is_valid_int() else def_port
		if int(n.call("join_lan", ip_txt, p)) == OK:
			_show_mp_lobby())
	jv.add_child(_mp_connect_btn)

	_mp_status_lbl = HUDStyle.label(err_msg, 12, Color(0.95, 0.45, 0.40) if not err_msg.is_empty() else GOLD)
	_mp_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list.add_child(_mp_status_lbl)

	var back := _menu_button("Back", true, "")
	back.pressed.connect(func() -> void:
		_mp_mode = ""
		var n := RTSGame.net()
		if n != null:
			n.call("disconnect_session", false)
		_show_court())
	_list.add_child(back)


func _show_mp_lobby() -> void:
	_mp_mode = "lobby"
	if _briefing_panel != null:
		_briefing_panel.visible = false
	var net := RTSGame.net()
	if net == null:
		_show_multiplayer_home("Network unavailable.")
		return
	var is_h := bool(net.call("is_host"))
	var lb: Dictionary = net.get("lobby")
	var client_conn := bool(lb.get("client_connected", false))
	var net_peer: Variant = net.get("peer")
	var peer_ok: bool = client_conn if is_h else (int(net.get("remote_peer_id")) != 0 and net_peer is MultiplayerPeer and (net_peer as MultiplayerPeer).get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED)
	_head.text = "%s  ·  %s" % ["ONLINE LOBBY" if not str(net.get("room_code")).is_empty() else "LAN LOBBY", "HOST (SIDE 1)" if is_h else "GUEST (SIDE 2)"]
	_clear_list()

	var conn_card := PanelContainer.new()
	var c_sb := HUDStyle.panel(Color(0.06, 0.05, 0.04, 0.78), Color(GOLD_DIM, 0.75), 1, 4, Vector4(10, 8, 10, 8))
	c_sb.shadow_size = 0
	conn_card.add_theme_stylebox_override("panel", c_sb)
	_list.add_child(conn_card)
	var cv := VBoxContainer.new()
	cv.add_theme_constant_override("separation", 4)
	conn_card.add_child(cv)
	var cur_port := int(net.get("port"))
	var rc := str(net.get("room_code"))
	if is_h and not rc.is_empty():
		var shown := str(get_node("/root/RTSOnline").call("format_room_code", rc))
		var rc_row := HBoxContainer.new()
		rc_row.add_theme_constant_override("separation", 10)
		cv.add_child(rc_row)
		rc_row.add_child(HUDStyle.label("ROOM CODE", 13, GOLD))
		var rc_lbl := HUDStyle.label(shown, 26, GOLD_BRIGHT, true)
		rc_row.add_child(rc_lbl)
		var copy_btn := _choice_button("Copy", 14)  # small, centred, no arrow
		copy_btn.tooltip_text = "Copy the room code to send to your friend"
		copy_btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		copy_btn.custom_minimum_size = Vector2(84, 34)
		copy_btn.pressed.connect(func() -> void:
			DisplayServer.clipboard_set(shown)
			copy_btn.text = "Copied")
		rc_row.add_child(copy_btn)
		var st_on := "Friend joined (Side 2)" if client_conn else "Send this code to your friend; they choose Join Online and enter it."
		cv.add_child(HUDStyle.label(st_on, 12, Color(0.55, 0.92, 0.65) if client_conn else TEXT_OFF))
	elif is_h:
		var ips: PackedStringArray = net.call("local_lan_ips")
		var ip_line := "127.0.0.1:%d" % cur_port
		if not ips.is_empty():
			ip_line += "  ·  LAN: %s" % ", ".join(ips)
		var host_lbl := HUDStyle.label("Listening: %s" % ip_line, 12, GOLD_BRIGHT)
		host_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cv.add_child(host_lbl)
		var st_txt := "Guest joined (Side 2)" if client_conn else "Waiting for Guest to join..."
		cv.add_child(HUDStyle.label(st_txt, 12, Color(0.55, 0.92, 0.65) if client_conn else TEXT_OFF))
	else:
		var h_addr := str(net.get("host_address"))
		var where := "room %s" % str(get_node("/root/RTSOnline").call("format_room_code", rc)) if not rc.is_empty() else "%s:%d" % [h_addr, cur_port]
		var st_txt := "Connected to %s (You play Side 2)" % where if peer_ok else "Connecting to %s..." % where
		var cl_lbl := HUDStyle.label(st_txt, 12, Color(0.55, 0.92, 0.65) if peer_ok else GOLD)
		cl_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cv.add_child(cl_lbl)

	# 1v1 Map Selection
	var pvp_maps: Array[Dictionary] = []
	for m in list_maps():
		if str(_read_map_ai_meta(str(m["path"]))["mode"]) == "human":
			pvp_maps.append(m)
	if pvp_maps.is_empty():
		pvp_maps = list_maps()
	var cur_map_path := str(lb.get("map_path", "res://maps/jade_river_basin.rtsmap"))
	var map_row := HBoxContainer.new()
	map_row.add_theme_constant_override("separation", 8)
	_list.add_child(map_row)
	var ml := HUDStyle.label("Map", 13, GOLD_BRIGHT, true)
	ml.custom_minimum_size = Vector2(54, 0)
	ml.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	map_row.add_child(ml)
	if is_h:
		var m_opt := _DropdownButton.new()
		m_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		m_opt.custom_minimum_size = Vector2(0, 32)
		m_opt.clip_text = true
		m_opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_style_dropdown(m_opt)
		var sel_i := 0
		for i in pvp_maps.size():
			var mp: Dictionary = pvp_maps[i]
			m_opt.add_item("%s (%d×%d)" % [mp["name"], mp["w"], mp["h"]], i)
			if str(mp["path"]) == cur_map_path:
				sel_i = i
		m_opt.selected = sel_i
		m_opt.item_selected.connect(func(idx: int) -> void:
			var n := RTSGame.net()
			if n != null and idx >= 0 and idx < pvp_maps.size():
				n.call("host_set_map", str(pvp_maps[idx]["path"])))
		map_row.add_child(m_opt)
	else:
		var m_name := cur_map_path.get_file()
		for mp in pvp_maps:
			if str(mp["path"]) == cur_map_path:
				m_name = "%s (%d×%d)" % [mp["name"], mp["w"], mp["h"]]
				break
		var mv := HUDStyle.label(m_name, 13, TEXT)
		mv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mv.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		map_row.add_child(mv)

	var shown_name := cur_map_path.get_file()
	for mp in pvp_maps:
		if str(mp["path"]) == cur_map_path:
			shown_name = str(mp["name"])
	_map_preview.show_map(cur_map_path, shown_name)

	_list.add_child(_match_options_row(int(lb.get("start_age", 1)), str(lb.get("start_resources", "standard")), is_h,
		func(age: int, res: String) -> void:
			var n := RTSGame.net()
			if n != null:
				n.call("host_set_options", age, res)))

	# Local player profile (Host -> host_*, Client -> client_*)
	var my_st := str(lb.get("host_settlement" if is_h else "client_settlement", "chinese" if is_h else "european"))
	var my_sig := str(lb.get("host_sigil" if is_h else "client_sigil", "sigil_cn_qin" if is_h else "sigil_eu_lion"))
	var my_col: Color = lb.get("host_color" if is_h else "client_color", Color(0.14, 0.28, 0.56) if is_h else Color(0.68, 0.16, 0.15))
	var my_ready := bool(lb.get("host_ready" if is_h else "client_ready", false))
	# The other human's picks: their colour (and, in a mirror match, their sigil) is greyed out
	# here and refused by the host (RTSNetwork), so both sides never look alike.
	var o_present := client_conn or not is_h
	var o_st := str(lb.get("client_settlement" if is_h else "host_settlement", ""))
	var o_sig := str(lb.get("client_sigil" if is_h else "host_sigil", ""))
	var o_col: Color = lb.get("client_color" if is_h else "host_color", Color(-1, -1, -1))
	var taken_tip := "Taken by Side %d" % (2 if is_h else 1)

	_list.add_child(HUDStyle.label("YOUR SIDE (%s)" % ("SIDE 1" if is_h else "SIDE 2"), 13, GOLD_BRIGHT, true))
	var civ_row := HBoxContainer.new()
	civ_row.add_theme_constant_override("separation", 8)
	_list.add_child(civ_row)
	for civ in SETTLEMENT_CHOICES:
		var cid: String = civ[0]
		var cb := _choice_button(str(civ[1]), 17)
		if my_st == cid:
			cb.modulate = Color(1.2, 1.12, 0.88)
		cb.pressed.connect(func() -> void:
			var n := RTSGame.net()
			if n != null:
				var next_sig := str(SIGIL_CHOICES[cid][0][0])
				for sc in SIGIL_CHOICES[cid]:
					if not (o_present and cid == o_st and str(sc[0]) == o_sig):
						next_sig = str(sc[0])
						break
				n.call("set_local_profile", cid, next_sig, my_col))
		civ_row.add_child(cb)

	var sig_grid := GridContainer.new()
	sig_grid.columns = 5
	sig_grid.add_theme_constant_override("h_separation", 6)
	sig_grid.add_theme_constant_override("v_separation", 6)
	_list.add_child(sig_grid)
	var pool: Array = SIGIL_CHOICES.get(my_st, SIGIL_CHOICES["chinese"])
	for item in pool:
		var sid: String = item[0]
		var sname: String = item[1]
		var sb := Button.new()
		sb.custom_minimum_size = Vector2(64, 64)
		sb.tooltip_text = sname
		sb.focus_mode = Control.FOCUS_NONE
		sb.modulate = Color(1.25, 1.15, 0.85) if my_sig == sid else Color(0.78, 0.78, 0.78)
		if o_present and my_st == o_st and sid == o_sig:
			sb.disabled = true
			sb.modulate = Color(0.32, 0.30, 0.28)
			sb.tooltip_text = "%s (%s)" % [sname, taken_tip]
		var tex := load("res://assets/ui/sigils/%s.jpg" % sid) as Texture2D
		if tex != null:
			var at := AtlasTexture.new()
			at.atlas = tex
			at.region = Rect2(tex.get_width() * 0.04, tex.get_height() * 0.10, tex.get_width() * 0.44, tex.get_height() * 0.80)
			var tr := TextureRect.new()
			tr.texture = at
			tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			tr.set_anchors_preset(Control.PRESET_FULL_RECT)
			tr.offset_left = 4
			tr.offset_top = 4
			tr.offset_right = -4
			tr.offset_bottom = -4
			tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
			sb.add_child(tr)
		sb.pressed.connect(func() -> void:
			var n := RTSGame.net()
			if n != null:
				n.call("set_local_profile", my_st, sid, my_col))
		sig_grid.add_child(sb)

	var col_row := HBoxContainer.new()
	col_row.add_theme_constant_override("separation", 6)
	_list.add_child(col_row)
	for tc in TEAM_COLOR_CHOICES:
		var cname: String = tc[0]
		var cval: Color = tc[1]
		var sw := Button.new()
		sw.custom_minimum_size = Vector2(42, 26)
		sw.tooltip_text = cname
		if o_present and o_col.is_equal_approx(cval):
			sw.disabled = true
			sw.modulate = Color(0.35, 0.35, 0.35)
			sw.tooltip_text = "%s (%s)" % [cname, taken_tip]
		sw.focus_mode = Control.FOCUS_NONE
		var sb_flat := StyleBoxFlat.new()
		sb_flat.bg_color = cval
		sb_flat.border_color = GOLD_BRIGHT if my_col.is_equal_approx(cval) else Color(0.3, 0.25, 0.18)
		sb_flat.set_border_width_all(3 if my_col.is_equal_approx(cval) else 1)
		sb_flat.set_corner_radius_all(4)
		sw.add_theme_stylebox_override("normal", sb_flat)
		sw.add_theme_stylebox_override("hover", sb_flat)
		sw.add_theme_stylebox_override("pressed", sb_flat)
		sw.add_theme_stylebox_override("disabled", sb_flat)
		sw.pressed.connect(func() -> void:
			var n := RTSGame.net()
			if n != null:
				n.call("set_local_profile", my_st, my_sig, cval))
		col_row.add_child(sw)

	# Opponent summary card
	var opp_st := str(lb.get("client_settlement" if is_h else "host_settlement", "european"))
	var opp_sig := str(lb.get("client_sigil" if is_h else "host_sigil", "sigil_eu_lion"))
	var opp_col: Color = lb.get("client_color" if is_h else "host_color", Color(0.68, 0.16, 0.15))
	var opp_ready := bool(lb.get("client_ready" if is_h else "host_ready", false))
	var opp_sig_name := _choice_label(SIGIL_CHOICES.get(opp_st, []), opp_sig, opp_sig)

	var opp_card := PanelContainer.new()
	var o_sb := HUDStyle.panel(Color(0.06, 0.05, 0.04, 0.70), Color(GOLD_DIM, 0.60), 1, 4, Vector4(10, 7, 10, 7))
	o_sb.shadow_size = 0
	opp_card.add_theme_stylebox_override("panel", o_sb)
	_list.add_child(opp_card)
	var oh := HBoxContainer.new()
	oh.add_theme_constant_override("separation", 8)
	opp_card.add_child(oh)
	var opp_chip := ColorRect.new()
	opp_chip.color = opp_col
	opp_chip.custom_minimum_size = Vector2(18, 18)
	opp_chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	oh.add_child(opp_chip)
	var opp_desc := ("Side %d: " % (2 if is_h else 1)) + ("%s · %s" % [opp_st.capitalize(), opp_sig_name] if (client_conn or not is_h) else "Not connected")
	var opp_lbl := HUDStyle.label(opp_desc, 12, TEXT)
	opp_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	oh.add_child(opp_lbl)
	var r_txt := "READY" if opp_ready else "Not Ready"
	oh.add_child(HUDStyle.label(r_txt, 12, Color(0.55, 0.92, 0.65) if opp_ready else TEXT_OFF, true))

	var ready_btn := _menu_button("Ready: ON" if my_ready else "Mark Ready", peer_ok, "Signal ready status to opponent")
	ready_btn.add_theme_font_size_override("font_size", 18)
	if my_ready:
		ready_btn.modulate = Color(0.75, 1.15, 0.80)
	ready_btn.pressed.connect(func() -> void:
		var n := RTSGame.net()
		if n != null:
			n.call("set_local_ready", not my_ready))
	_list.add_child(ready_btn)

	if is_h:
		var start_btn := _menu_button("Start Match", client_conn, "" if client_conn else "Waiting for Guest to join")
		start_btn.pressed.connect(func() -> void:
			var n := RTSGame.net()
			if n != null:
				n.call("host_start_match"))
		_list.add_child(start_btn)

	var leave_btn := _menu_button("Leave Lobby", true, "")
	leave_btn.pressed.connect(func() -> void:
		var n := RTSGame.net()
		if n != null:
			n.call("disconnect_session", false)
		_show_multiplayer_home())
	_list.add_child(leave_btn)


func _build_briefing_panel() -> void:
	_briefing_panel = PanelContainer.new()
	_briefing_panel.visible = false
	_briefing_panel.anchor_left = 0.0
	_briefing_panel.anchor_right = 1.0
	_briefing_panel.anchor_top = 0.0
	_briefing_panel.anchor_bottom = 1.0
	_briefing_panel.offset_left = COLUMN_W + 44.0
	_briefing_panel.offset_right = -44.0
	_briefing_panel.offset_top = 54.0
	_briefing_panel.offset_bottom = -54.0
	var sb := HUDStyle.panel(Color(0.08, 0.065, 0.05, 0.92), GOLD, 2, 6, Vector4(26, 22, 26, 22))
	_briefing_panel.add_theme_stylebox_override("panel", sb)
	add_child(_briefing_panel)

	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 10)
	_briefing_panel.add_child(v)

	_briefing_kicker = HUDStyle.label("", 13, GOLD, true)
	v.add_child(_briefing_kicker)
	_briefing_title = HUDStyle.label("", 28, GOLD_BRIGHT, true)
	v.add_child(_briefing_title)
	_briefing_meta = HUDStyle.label("", 14, Color(0.86, 0.80, 0.66))
	v.add_child(_briefing_meta)
	_briefing_medals = HUDStyle.label("", 13, GOLD_BRIGHT)
	v.add_child(_briefing_medals)

	var rule := ColorRect.new()
	rule.color = Color(GOLD_DIM, 0.8)
	rule.custom_minimum_size = Vector2(0, 1)
	v.add_child(rule)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)

	var sv := VBoxContainer.new()
	sv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sv.add_theme_constant_override("separation", 12)
	scroll.add_child(sv)

	_briefing_body = HUDStyle.label("", 16, TEXT)
	_briefing_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_briefing_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sv.add_child(_briefing_body)

	var tac_rule := ColorRect.new()
	tac_rule.color = Color(GOLD_DIM, 0.45)
	tac_rule.custom_minimum_size = Vector2(0, 1)
	sv.add_child(tac_rule)

	_briefing_tactical = HUDStyle.label("", 14, Color(0.90, 0.85, 0.74))
	_briefing_tactical.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_briefing_tactical.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sv.add_child(_briefing_tactical)

	var bot_rule := ColorRect.new()
	bot_rule.color = Color(GOLD_DIM, 0.8)
	bot_rule.custom_minimum_size = Vector2(0, 1)
	v.add_child(bot_rule)

	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 16)
	v.add_child(footer)

	var diff_col := VBoxContainer.new()
	diff_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	diff_col.add_theme_constant_override("separation", 6)
	footer.add_child(diff_col)

	var diff_lbl := HUDStyle.label("DIFFICULTY", 12, GOLD, true)
	diff_col.add_child(diff_lbl)

	var diff_row := HBoxContainer.new()
	diff_row.add_theme_constant_override("separation", 6)
	diff_col.add_child(diff_row)
	_briefing_diff_pills.clear()
	for did in ["easy", "normal", "hard"]:
		var pb := Button.new()
		pb.text = str(did).capitalize()
		pb.custom_minimum_size = Vector2(104, 34)
		pb.focus_mode = Control.FOCUS_NONE
		var d_key := str(did)
		pb.pressed.connect(func() -> void:
			_sel_difficulty = d_key
			_refresh_briefing_diff_pills())
		diff_row.add_child(pb)
		_briefing_diff_pills[d_key] = pb

	_briefing_diff_hint = HUDStyle.label("", 12, Color(0.76, 0.70, 0.58))
	diff_col.add_child(_briefing_diff_hint)

	_briefing_launch_btn = _menu_button("Launch Mission", true, "")
	_briefing_launch_btn.custom_minimum_size = Vector2(240, 52)
	_briefing_launch_btn.size_flags_vertical = Control.SIZE_SHRINK_END
	_briefing_launch_btn.pressed.connect(_launch_selected_campaign)
	footer.add_child(_briefing_launch_btn)


func _show_campaign(pref_campaign_id: String = "", pref_chapter_id: String = "") -> void:
	if _campaign_catalog.is_empty():
		_campaign_catalog = RTSCampaignSave.load_catalog()
	var prog := RTSCampaignSave.load_progress()
	var lp: Dictionary = prog.get("last_played", {})
	if not pref_campaign_id.is_empty():
		_sel_campaign_id = pref_campaign_id
	elif _sel_campaign_id.is_empty():
		_sel_campaign_id = str(lp.get("campaign_id", "chinese"))
	if not pref_chapter_id.is_empty():
		_sel_chapter_id = pref_chapter_id
	if not ["easy", "normal", "hard"].has(_sel_difficulty):
		_sel_difficulty = str(lp.get("difficulty", "normal"))
		if not ["easy", "normal", "hard"].has(_sel_difficulty):
			_sel_difficulty = "normal"

	var camp := _find_campaign(_sel_campaign_id)
	if camp.is_empty():
		var camps: Array = _campaign_catalog.get("campaigns", [])
		if not camps.is_empty():
			camp = camps[0] as Dictionary
			_sel_campaign_id = str(camp.get("id", "chinese"))

	var chapters: Array = camp.get("chapters", [])
	var ch := _find_chapter(camp, _sel_chapter_id)
	if ch.is_empty() and not chapters.is_empty():
		ch = chapters[0] as Dictionary
		_sel_chapter_id = str(ch.get("id", ""))

	_head.text = "CAMPAIGN  ·  SELECT CHAPTER"
	_clear_list()

	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 8)
	_list.add_child(tab_row)
	for c_item in _campaign_catalog.get("campaigns", []):
		if not (c_item is Dictionary):
			continue
		var cd := c_item as Dictionary
		var cid := str(cd.get("id", ""))
		var tb := _choice_button({"chinese": "Chinese", "european": "European", "steppe": "Steppe"}.get(cid, cid.capitalize()))
		tb.tooltip_text = str(cd.get("title", ""))
		if cid == _sel_campaign_id:
			tb.modulate = Color(1.22, 1.12, 0.88)
		tb.pressed.connect(func() -> void:
			_sel_campaign_id = cid
			var next_camp := _find_campaign(cid)
			var next_chaps: Array = next_camp.get("chapters", [])
			_sel_chapter_id = str((next_chaps[0] as Dictionary).get("id", "")) if not next_chaps.is_empty() else ""
			_show_campaign(_sel_campaign_id, _sel_chapter_id))
		tab_row.add_child(tb)

	var sub_lbl := HUDStyle.label("%s" % str(camp.get("title", "")), 13, Color(0.84, 0.76, 0.58), true)
	_list.add_child(sub_lbl)

	var first_btn: Button = null
	for raw_ch in chapters:
		if not (raw_ch is Dictionary):
			continue
		var ch_d := raw_ch as Dictionary
		var ch_id := str(ch_d.get("id", ""))
		var num := int(ch_d.get("number", 1))
		var b := _menu_button("%d. %s" % [num, str(ch_d.get("title", ""))], true, str(ch_d.get("archetype_label", "")))
		b.custom_minimum_size = Vector2(0, 46)
		b.add_theme_font_size_override("font_size", 18)
		var comp := RTSCampaignSave.completed_difficulties(_sel_campaign_id, ch_id)
		var badge := _format_medal_badge(comp)
		_add_size_column(b, badge)
		if ch_id == _sel_chapter_id:
			b.modulate = Color(1.20, 1.10, 0.86)
			first_btn = b
		b.pressed.connect(func() -> void:
			_sel_chapter_id = ch_id
			_show_campaign(_sel_campaign_id, ch_id))
		_list.add_child(b)
		if first_btn == null:
			first_btn = b

	var back := _menu_button("Back", true, "")
	back.custom_minimum_size = Vector2(0, 46)
	back.pressed.connect(_show_court)
	_list.add_child(back)
	if first_btn != null:
		first_btn.grab_focus.call_deferred()

	if _briefing_panel != null:
		_briefing_panel.visible = true
		_refresh_briefing_panel(camp, ch)


func _find_campaign(cid: String) -> Dictionary:
	for c in _campaign_catalog.get("campaigns", []):
		if c is Dictionary and str((c as Dictionary).get("id", "")) == cid:
			return c as Dictionary
	return {}


func _find_chapter(camp: Dictionary, ch_id: String) -> Dictionary:
	for ch in camp.get("chapters", []):
		if ch is Dictionary and str((ch as Dictionary).get("id", "")) == ch_id:
			return ch as Dictionary
	return {}


static func _format_medal_badge(comp: Dictionary) -> String:
	var tags := PackedStringArray()
	if bool(comp.get("easy", false)):
		tags.append("E")
	if bool(comp.get("normal", false)):
		tags.append("N")
	if bool(comp.get("hard", false)):
		tags.append("H")
	return "Done: " + " / ".join(tags) if not tags.is_empty() else "-"


func _refresh_briefing_panel(camp: Dictionary, ch: Dictionary) -> void:
	if _briefing_panel == null or camp.is_empty() or ch.is_empty():
		return
	var ages := ["", "I", "II", "III", "IV", "V"]
	var player: Dictionary = ch.get("player", {})
	var start_age := clampi(int(player.get("start_age", 1)), 1, 5)
	var cap_age := clampi(int(player.get("age_cap", 5)), 1, GameData.build_age_cap())
	_briefing_kicker.text = "%s  ·  CHAPTER %d  ·  %s" % [
		str(camp.get("title", "")).to_upper(),
		int(ch.get("number", 1)),
		str(ch.get("archetype_label", "")).to_upper(),
	]
	_briefing_title.text = str(ch.get("title", ""))
	var stock: Dictionary = player.get("start_resources", {})
	_briefing_meta.text = "Commander: %s   ·   Start Age %s (Cap Age %s)   ·   Stock: %dF %dW %dS %dG %dJ" % [
		str(camp.get("general_name", "")),
		ages[start_age],
		ages[cap_age],
		int(stock.get("food", 0)),
		int(stock.get("wood", 0)),
		int(stock.get("stone", 0)),
		int(stock.get("gold", 0)),
		int(stock.get("jade", 0)),
	]
	var comp := RTSCampaignSave.completed_difficulties(str(camp.get("id", "")), str(ch.get("id", "")))
	_briefing_medals.text = "Medals Earned:  Easy [%s]   Normal [%s]   Hard [%s]" % [
		"E" if bool(comp.get("easy", false)) else "-",
		"N" if bool(comp.get("normal", false)) else "-",
		"H" if bool(comp.get("hard", false)) else "-",
	]
	_briefing_body.text = str(ch.get("briefing", ""))

	var lines := PackedStringArray()
	lines.append("OBJECTIVES")
	for obj in GameData.reachable_objectives(ch.get("objectives", [])):
		if obj is Dictionary:
			var opt := "" if bool((obj as Dictionary).get("required", true)) else "  (Optional)"
			lines.append("  •  %s%s" % [str((obj as Dictionary).get("text", "")), opt])
	lines.append("")
	lines.append("DEFEAT IF")
	for dc in ch.get("defeat_conditions", []):
		if dc is Dictionary:
			var dtype := str((dc as Dictionary).get("type", "tc_lost"))
			if dtype == "tc_lost":
				lines.append("  •  All Town Centers are destroyed.")
			elif dtype == "rival_jade_limit":
				lines.append("  •  The rival expedition collects %d Jade first." % int((dc as Dictionary).get("goal", 250)))
			else:
				lines.append("  •  %s" % str((dc as Dictionary).get("reason", "Mission objective fails.")))
	_briefing_tactical.text = "\n".join(lines)
	_refresh_briefing_diff_pills()


func _refresh_briefing_diff_pills() -> void:
	for did in _briefing_diff_pills.keys():
		_apply_pill_style(_briefing_diff_pills[did] as Button, str(did) == _sel_difficulty)
	var hints := {
		"easy": "Easy: +120 Food/Wood & +60 Stone starting bonus; lighter enemy waves.",
		"normal": "Normal: Standard mission balance and enemy pressure.",
		"hard": "Hard: Faster, larger enemy assaults and +30% rival expedition pace.",
	}
	if _briefing_diff_hint != null:
		_briefing_diff_hint.text = str(hints.get(_sel_difficulty, ""))


func _launch_selected_campaign() -> void:
	var camp := _find_campaign(_sel_campaign_id)
	var ch := _find_chapter(camp, _sel_chapter_id)
	if camp.is_empty() or ch.is_empty():
		return
	var diff_mods: Dictionary = _campaign_catalog.get("difficulty_modifiers", {})
	RTSCampaignSave.configure_launch(camp, ch, _sel_difficulty, diff_mods)
	_show_loading_toast("Deploying to %s…" % str(ch.get("title", "Battlefield")))
	set_process(false)
	await get_tree().process_frame
	await get_tree().process_frame
	get_tree().change_scene_to_file(GAME_SCENE)


func _show_loading_toast(msg: String) -> void:
	var ov := ColorRect.new()
	ov.color = Color(0.05, 0.04, 0.03, 0.72)
	ov.set_anchors_preset(Control.PRESET_FULL_RECT)
	ov.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(ov)
	var box := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.09, 0.08, 0.06, 0.96)
	sb.border_color = Color(0.79, 0.63, 0.29, 1.0)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(20)
	box.add_theme_stylebox_override("panel", sb)
	box.set_anchors_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	ov.add_child(box)
	var lbl := Label.new()
	lbl.text = msg
	lbl.add_theme_font_size_override("font_size", 22)
	lbl.add_theme_color_override("font_color", Color(0.95, 0.78, 0.36))
	box.add_child(lbl)


static func _empty_icon(w: int = 1, h: int = 1) -> ImageTexture:
	return ImageTexture.create_from_image(Image.create_empty(w, h, false, Image.FORMAT_RGBA8))


static func _gold_diamond_icon() -> ImageTexture:
	var img := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	for y in 8:
		for x in 8:
			if absf(float(x) - 3.5) + absf(float(y) - 3.5) <= 2.6:
				img.set_pixel(x, y, GOLD_BRIGHT)
	return ImageTexture.create_from_image(img)


func _style_dropdown(opt: OptionButton) -> void:
	opt.add_theme_font_override("font", HUDStyle.serif())
	opt.add_theme_font_size_override("font_size", 14)
	opt.add_theme_color_override("font_color", TEXT)
	for c in ["font_hover_color", "font_pressed_color", "font_hover_pressed_color", "font_focus_color"]:
		opt.add_theme_color_override(c, GOLD_BRIGHT)
	var normal := HUDStyle.panel(Color(0.11, 0.09, 0.07, 0.95), GOLD_DIM, 1, 3, Vector4(10, 5, 26, 5))
	normal.shadow_size = 0
	var hot := HUDStyle.panel(Color(0.18, 0.145, 0.10, 0.98), GOLD_BRIGHT, 1, 3, Vector4(10, 5, 26, 5))
	hot.shadow_size = 0
	opt.add_theme_stylebox_override("normal", normal)
	for st in ["hover", "pressed", "hover_pressed", "focus"]:
		opt.add_theme_stylebox_override(st, hot)
	opt.add_theme_icon_override("arrow", _empty_icon(1, 1))
	var pop := opt.get_popup()
	pop.add_theme_font_override("font", HUDStyle.serif())
	pop.add_theme_font_size_override("font_size", 14)
	pop.add_theme_constant_override("v_separation", 5)
	pop.add_theme_icon_override("radio_checked", _gold_diamond_icon())
	pop.add_theme_icon_override("radio_unchecked", _empty_icon(8, 8))


func _apply_pill_style(btn: Button, active: bool) -> void:
	var base := HUDStyle.panel(
		Color(0.86, 0.66, 0.30, 1.0) if active else Color(0.11, 0.09, 0.07, 0.94),
		GOLD_BRIGHT if active else GOLD_DIM,
		1, 3, Vector4(6, 3, 6, 3)
	)
	base.shadow_size = 0
	var hot := base.duplicate() as StyleBoxFlat
	if not active:
		hot.border_color = GOLD_BRIGHT
		hot.bg_color = Color(0.18, 0.145, 0.10, 0.98)
	btn.add_theme_stylebox_override("normal", base)
	btn.add_theme_stylebox_override("focus", base)
	for st in ["hover", "pressed", "hover_pressed"]:
		btn.add_theme_stylebox_override(st, hot)
	btn.add_theme_font_override("font", HUDStyle.serif_bold() if active else HUDStyle.serif())
	btn.add_theme_font_size_override("font_size", 13)
	btn.add_theme_color_override("font_color", INK if active else TEXT)
	btn.add_theme_color_override("font_hover_color", INK if active else GOLD_BRIGHT)
	btn.add_theme_color_override("font_pressed_color", INK)
	btn.add_theme_color_override("font_hover_pressed_color", INK if active else GOLD_BRIGHT)


## Compact dark-lacquer OptionButton with a bespoke antique-gold downward caret.
class _DropdownButton extends OptionButton:
	func _init() -> void:
		focus_mode = Control.FOCUS_NONE
		mouse_entered.connect(queue_redraw)
		mouse_exited.connect(queue_redraw)
		pressed.connect(queue_redraw)
		button_down.connect(queue_redraw)
		button_up.connect(queue_redraw)

	func _draw() -> void:
		var x := size.x - 14.0
		var mid := size.y * 0.5
		var c := GOLD_BRIGHT if (is_hovered() or button_pressed) else GOLD
		draw_polyline(PackedVector2Array([Vector2(x - 4.5, mid - 2.5), Vector2(x, mid + 2.5), Vector2(x + 4.5, mid - 2.5)]), c, 2.0, true)


## Menu entry: draws the chevron when highlighted.
class _MenuButton extends Button:
	var show_arrow := true

	func _init() -> void:
		focus_mode = Control.FOCUS_ALL
		mouse_entered.connect(func() -> void:
			if not disabled:
				grab_focus())
		focus_entered.connect(queue_redraw)
		focus_exited.connect(queue_redraw)

	func _draw() -> void:
		var hot := has_focus() and not disabled
		var mid := size.y * 0.5
		if hot and show_arrow:
			var x := size.x - 22.0
			draw_polyline(PackedVector2Array([Vector2(x - 6, mid - 8), Vector2(x + 2, mid), Vector2(x - 6, mid + 8)]), Color(0.2, 0.14, 0.06), 2.5)


## Gold rule under the title with diamond ends (the logo's underline).
class _TitleRule extends Control:
	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var y := size.y * 0.5
		var c := Color(0.84, 0.66, 0.36)
		draw_line(Vector2(8, y), Vector2(size.x - 8, y), c, 2.0)
		for x in [0.0, size.x]:
			var dx := 1.0 if x == 0.0 else -1.0
			draw_colored_polygon(PackedVector2Array([Vector2(x, y), Vector2(x + 13 * dx, y - 6), Vector2(x + 13 * dx, y + 6)]), Color(0.9, 0.77, 0.47))
