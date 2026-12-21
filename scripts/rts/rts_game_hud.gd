extends CanvasLayer
class_name RTSGameHUD
## In-game HUD for RTSGame, laid out after
## assets/concepts/interface/Village Strategy HUD.png:
##   top-left     General portrait, name, level + Objectives scroll
##   top          Resource bar (amount + gathered/min) and population
##   top-right    Age plate + game clock, pause / speed / settings
##   bottom-left  Minimap (terrain, buildings, units, camera view) + command column
##   bottom       Context panel: Build Menu (tabs) / Train panel / Army panel
##   bottom-right Parchment detail card for the hovered or selected item

@export var game_path: NodePath
@export var camera_rig_path: NodePath
@export var resource_mgr_path: NodePath
@export var placement_path: NodePath
@export var general_name: String = "Lin Yue"
@export var general_level: int = 5
@export_range(0.0, 1.0) var general_xp: float = 0.72

const RTSCampaignSave := preload("res://scripts/rts/rts_campaign_save.gd")
const CATEGORIES := ["Economy", "Military", "Defense", "Culture"]
const BOTTOM_PANEL_H := 176.0  # contoured bottom console & detail card
const GRID_KEYS := ["Q", "W", "E", "R", "A", "S", "D", "F", "Z", "X", "C", "V"]
const GRID_KEYCODES := [KEY_Q, KEY_W, KEY_E, KEY_R, KEY_A, KEY_S, KEY_D, KEY_F, KEY_Z, KEY_X, KEY_C, KEY_V]

var _game: RTSGame
var _camera_rig: RTSCamera
var _res_mgr: ResourceManager
var _placement: PlacementController
var _thumbs: HUDThumbnails

var _root: Control
var _marquee: Control
var _minimap: HUDMinimap
var _command_column: HUDCommandColumn
var _idle_vil_btn: Button
var _bell_btn: Button
var _return_btn: Button
var _auto_repair_btn: Button
var _nameplate: HUDFrame
var _nameplate_title: Label
var _nameplate_bar: _Bar

# General & Wuxia skills
var _general_plate: HUDFrame
var _general_portrait: _Portrait
var _general_qi_lbl: Label
var _wuxia_btns: Array[Button] = []
var _wuxia_cd_lbls: Array[Label] = []
var _wuxia_cds: Array[float] = [0.0, 0.0, 0.0]
var _mandate_left: float = 0.0
var _mandate_pulse: float = 0.0
var _general_hp_ratio: float = 1.0
var _general_qi_ratio: float = 0.72

# Top bar & Global Queue
var _resource_bar: HUDResourceBar
var _global_queue: HBoxContainer
var _raid_plate: HUDFrame
var _raid_label: Label
var _age_plate: HUDAgePlate
var _pause_btn: Button
var _tech_btn: Button
var _tech_tree_panel: PanelContainer
var _tech_tree: HUDTechTree
var _speed_btns: Dictionary = {}
var _settings_menu: PopupMenu
var _ai_btn: Button
## ×4 / ×8 and the AI inspector button: shown only in AI-vs-AI matches or on dev maps.
var _arena_btns: Array[Control] = []
var _top_right_box: HBoxContainer
var _raid_row2: HBoxContainer  # second-row holder for the Wave pill when the top bar is too narrow
var _ai_panel: PanelContainer
var _ai_p_toggle_btn: Button
var _ai_p_push_btn: Button
var _ai_p_style_opt: OptionButton
var _ai_e_style_opt: OptionButton
var _ai_fog_btn: Button
var _ai_p_body: Label
var _ai_e_body: Label

# Objectives & Event feed
var _objectives_frame: HUDFrame
var _objectives_body: VBoxContainer
var _objectives_toggle: Button
var _objective_rows: Array = []
var _event_feed: VBoxContainer
# Chat (multiplayer): Enter opens the input, Enter sends, Esc cancels; lines fade after a while.
const CHAT_LINES := 6
const CHAT_FADE_MS := 12000
var _chat_log: VBoxContainer
# Hotkey reference (F2): every binding, grouped, from one table.
var _hotkeys_panel: Control
const HOTKEYS := [
	["Camera", [["Arrows / screen edge", "Pan"], ["Mouse wheel", "Zoom"], ["Middle-drag", "Drag the map"],
		["Right-drag, Alt+Middle-drag", "Turn and tilt"], ["Page Up / Down", "Rotate"], ["Backspace, middle-click", "Reset view"],
		["Space", "Centre on selection"], ["Shift+Space", "Follow selection"], ["Home", "Jump to last alert"]]],
	["Selection", [["Left-click / drag", "Select / box-select"], ["Double-click", "Select all of that type"],
		["Ctrl+A", "Select all units"], ["Ctrl+1 - 9", "Set control group"], ["1 - 9", "Recall control group"],
		["Tab", "Cycle unit type in a mixed selection"], ["Period (.)", "Next idle villager"], ["Comma (,)", "Next idle soldier"],
		["F1", "Focus your General"], ["Esc", "Clear selection / cancel"]]],
	["Unit orders", [["Right-click", "Move / attack / gather / build"], ["A", "Attack-move"], ["R", "Attack ground (siege)"],
		["X", "Stop"], ["H", "Hold"], ["V", "Cycle stance"], ["D", "Defensive stance"], ["G", "Hold-position stance"],
		["F", "Arrange formation"], ["E", "Auto-scout on/off"], ["Delete", "Dismiss unit"], ["Alt+1 / 2 / 3", "Wuxia skills"]]],
	["Buildings and economy", [["Q W E R A S", "Build menu slots (villager)"], ["Q W E R / A S D F / Z X C V", "Building command grid"],
		["H", "Go to Town Center"], ["B", "Ring the town bell"], ["M", "Auto-repair on/off"]]],
	["Team play", [["Enter", "Chat"], ["Alt+click", "Ping: look here"], ["Alt+Shift+click", "Ping: attack here"],
		["Alt+Ctrl+click", "Ping: defend here"]]],
	["Panels", [["F2", "This hotkey list"], ["T", "Tech tree"], ["O", "Objectives"], ["F9", "Statistics"],
		["F10", "Settings"], ["P / Pause", "Pause"]]],
]
var _chat_input: LineEdit
var _event_items: Array[Dictionary] = []
var _dialog: HUDDialog
var _reconnect_dialog_open: bool = false
var _reconnect_dialog_can_retry: bool = false
var _was_box_selecting: bool = false
var _last_nameplate_text: String = ""

# Control groups & Centre context panel
var _cg_bar: HBoxContainer
var _center_title: Label
var _center_hp: HBoxContainer
var _center_hp_bar: _Bar
var _center_hp_label: Label
var _tabs_row: HBoxContainer
var _tab_buttons: Dictionary = {}
var _sub_label: Label
var _center_rule: Control
var _cards_area: Control
var _cards: HBoxContainer
var _army_sep: ColorRect
var _army_grid: GridContainer
var _bpanel: HUDBuildingPanel
var _placeholder: Label
var _mode: String = "build"
var _unit_subfilter: String = "all"
var _active_category: String = "Economy"
var _placing_id: String = ""
var _card_defs: Array = []
var _build_card_actions: Array[Callable] = []

# Detail card & Seal
var _detail_card: HUDDetailCard
var _seal_frame: HUDFrame
var _hover_detail: bool = false

# Banner / toast / campaign dispatches
var _banner: HUDFrame
var _banner_label: Label
var _toast: HUDFrame
var _toast_label: Label
var _toast_until: int = 0
var _dispatch_banner: HUDFrame
var _dispatch_speaker: Label
var _dispatch_text: Label
var _dispatch_focus_btn: Button
var _dispatch_queue: Array[Dictionary] = []
var _dispatch_active: Dictionary = {}
var _dispatch_ttl: float = 0.0

# Post-match flow
var _post_match_mode: String = ""
var _freeplay_after_victory: bool = false
var _stats_from_dialog: bool = false

# State
var _elapsed: float = 0.0
var _tick: float = 0.0
var _q_tick: float = 0.0
var _paused: bool = false
var _speed: int = 1
var _idle_cursor: int = 0
var _idle_mil_cursor: int = 0
var _tc_cursor: int = 0
var _last_afford_sig: String = ""
var _last_queue_sig: String = ""


func _ready() -> void:
	_game = get_node_or_null(game_path) as RTSGame
	_camera_rig = get_node_or_null(camera_rig_path) as RTSCamera
	_res_mgr = _game.local_resource_manager() if _game != null else (get_node_or_null(resource_mgr_path) as ResourceManager)
	_placement = get_node_or_null(placement_path) as PlacementController
	if RTSGame.is_campaign() and RTSGame.launch_config.has("general_name"):
		var raw_gen := str(RTSGame.launch_config["general_name"])
		general_name = raw_gen.trim_prefix("General ").trim_prefix("Commander ")

	_thumbs = HUDThumbnails.new()
	_thumbs.name = "Thumbnails"
	add_child(_thumbs)

	_root = Control.new()
	_root.name = "HUDRoot"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.theme = HUDStyle.make_theme()
	add_child(_root)

	_build_marquee()
	_build_nameplate()
	_build_general()
	_build_objectives()
	_build_resource_bar()
	_build_global_queue()
	_build_top_right()
	_build_event_feed()
	_build_chat()
	if _game != null:
		_game.ping_placed.connect(_on_ping_placed)
	_build_banner_and_toast()
	_build_minimap()
	_build_command_column()
	_build_control_groups_bar()
	_build_center_panel()
	_build_detail_card()
	_build_dynastic_seal()
	_build_settings_menu()
	if _camera_rig != null and _camera_rig.hint_pending:
		# Once per install: show the camera controls a moment after the match opens.
		get_tree().create_timer(1.5).timeout.connect(func() -> void:
			if is_instance_valid(_camera_rig):
				_show_toast(RTSCamera.CONTROLS_TEXT, true, 9000)
				_camera_rig.hint_pending = false
				_camera_rig.save_settings())
	_build_tech_tree()
	_build_ai_inspector()
	_refresh_arena_controls()
	get_viewport().size_changed.connect(_fit_top_bar)

	if _game != null:
		_game.selection_changed.connect(_on_selection_changed)
		_game.attack_move_armed_changed.connect(_on_attack_move_armed_changed)
		_game.attack_ground_armed_changed.connect(_on_attack_ground_armed_changed)
		_game.auto_repair_changed.connect(_on_auto_repair_changed)
		_game.local_under_attack.connect(func(pos: Vector3) -> void:
			_push_event("Under attack! (Home to view)", "alert", pos)
			if _minimap != null:
				_minimap.add_ping(pos, Color(0.95, 0.25, 0.2)))
		_game.local_jade_found.connect(func(pos: Vector3) -> void:
			if _minimap != null:
				_minimap.add_ping(pos, Color(0.35, 0.95, 0.6)))
		(func() -> void:
			if _game.raids != null:
				_game.raids.announce.connect(func(t: String) -> void:
					_show_toast(t)
					var pos: Variant = _game.raids.camp.global_position if (_game.raids.camp != null and is_instance_valid(_game.raids.camp)) else null
					_push_event(t, "alert", pos))
			if _game.campaign_director != null and not _game.campaign_director.dispatch_requested.is_connected(queue_campaign_dispatch):
				_game.campaign_director.dispatch_requested.connect(queue_campaign_dispatch)).call_deferred()
		_game.building_completed.connect(func(b: RTSBuilding) -> void:
			if b.team != _game.local_team_id():
				return
			if GameData.building(b.data.id).get("wall", false):
				return  # one toast per wall tile would flood the feed
			var msg := "%s completed" % b.data.display_name
			_show_toast(msg, true)
			_push_event(msg, "good", b.global_position))
		var jade_sig := _game.jade_chest_collected if _game.local_team_id() == TeamColors.PLAYER else _game.enemy_jade_chest_collected
		jade_sig.connect(func(amt: int, pos: Vector3) -> void:
			_show_toast("Jade Treasure found! +%d Jade" % amt, true)
			_push_event("Jade Treasure collected (+%d Jade)" % amt, "good", pos))
		if _game.is_multiplayer_match():
			var net := RTSGame.net()
			if net != null:
				net.command_feedback.connect(_on_mp_command_feedback)
				net.chat_received.connect(_on_chat_received)
				net.map_ping_received.connect(_on_net_ping)
				net.peer_disconnected_in_match.connect(_on_mp_peer_disconnected)
				if net.has_signal("reconnect_state_changed"):
					net.connect("reconnect_state_changed", _on_mp_reconnect_state_changed)
	if _res_mgr != null:
		_res_mgr.resources_changed.connect(_refresh_resources)
		_res_mgr.age_changed.connect(func(a: int) -> void:
			if a > 1:
				var aname := str(HUDAgePlate.AGES[clampi(a - 1, 0, 4)]["name"])
				var tc_pos: Variant = null
				if _game != null:
					for b in _game.local_buildings():
						if b.data.id == "TC":
							tc_pos = b.global_position
							break
				_push_event("Reached %s Age (Age %s)!" % [aname, HUDBuildingPanel.AGES[a - 1]], "good", tc_pos))
	if _placement != null:
		_placement.building_placed.connect(func(_b: RTSBuilding) -> void: _end_placement())
		_placement.placement_cancelled.connect(_end_placement)
		_placement.placement_blocked.connect(_show_toast)

	_refresh_resources()
	_refresh_objectives()
	_refresh_live_telemetry()
	_on_selection_changed([], null)


func _exit_tree() -> void:
	Engine.time_scale = 1.0
	var net := RTSGame.net()
	if net != null:
		if net.command_feedback.is_connected(_on_mp_command_feedback):
			net.command_feedback.disconnect(_on_mp_command_feedback)
		if net.chat_received.is_connected(_on_chat_received):
			net.chat_received.disconnect(_on_chat_received)
		if net.map_ping_received.is_connected(_on_net_ping):
			net.map_ping_received.disconnect(_on_net_ping)
		if net.peer_disconnected_in_match.is_connected(_on_mp_peer_disconnected):
			net.peer_disconnected_in_match.disconnect(_on_mp_peer_disconnected)
		if net.has_signal("reconnect_state_changed") and net.is_connected("reconnect_state_changed", _on_mp_reconnect_state_changed):
			net.disconnect("reconnect_state_changed", _on_mp_reconnect_state_changed)


func _on_mp_command_feedback(msg: String, good: bool) -> void:
	_show_toast(msg, good)


func _on_mp_peer_disconnected(reason: String) -> void:
	_reconnect_dialog_open = false
	if _dialog != null:
		_dialog.open("Connection Lost", "%s\nReturning to the Main Menu." % reason, [
			["Main Menu", _go_main_menu],
		])


func _on_mp_reconnect_state_changed(active: bool, title: String, detail: String, can_retry: bool) -> void:
	if active:
		if _reconnect_dialog_open and _dialog != null and _dialog.visible and _reconnect_dialog_can_retry == can_retry:
			_dialog.set_title(title)
			_dialog.set_body(detail)
			return
		if _dialog != null:
			var btns: Array = [["Retry Now", _retry_mp_reconnect, true], ["Main Menu", _go_main_menu]] if can_retry else [["Main Menu", _go_main_menu]]
			_dialog.open(title, detail, btns)
			_reconnect_dialog_open = true
			_reconnect_dialog_can_retry = can_retry
	elif _reconnect_dialog_open:
		if _dialog != null:
			_dialog.close()
		_reconnect_dialog_open = false
		var n := RTSGame.net()
		if n != null and bool(n.call("is_match_running")):
			_show_toast("Connection restored — Match resumed!", true)


func _retry_mp_reconnect() -> void:
	var n := RTSGame.net()
	if n != null:
		n.call("retry_reconnect_now")


func _process(delta: float) -> void:
	_elapsed += delta
	_age_plate.set_time(_game.match_elapsed if _game != null else _elapsed)

	_tick_wuxia(delta)
	_tick_event_feed(delta)
	var rt_dt := (delta / maxf(Engine.time_scale, 0.001)) if (not _paused and Engine.time_scale > 0.001) else 0.0
	_tick_dispatch_banner(rt_dt)

	_q_tick += delta
	if _q_tick >= 0.25:
		_q_tick = 0.0
		if _game != null and _bell_btn != null:
			var hiding := _game.bell_active()
			_bell_btn.visible = not hiding
			_return_btn.visible = hiding
		_refresh_global_queue()

	_tick += delta
	if _tick >= 0.5:
		_tick = 0.0
		_refresh_objectives()
		_refresh_live_telemetry()
		if _tech_tree_panel != null and _tech_tree_panel.visible:
			_refresh_tech_tree()
		if _ai_panel != null and _ai_panel.visible:
			_refresh_ai_inspector()
		if _mode == "building" and _game != null and _game.selected_building != null and not _hover_detail:
			_show_default_detail()  # keep HP / level current
		elif _mode == "resource" and _game != null:
			if _game.selected_resource == null or not is_instance_valid(_game.selected_resource):
				_game.clear_selection()  # used up while selected
			else:
				_update_center_resource()
				if not _hover_detail:
					_show_default_detail()
		elif _mode == "units" and not _hover_detail and _game != null and not _game.selected_units.is_empty():
			_show_default_detail()

	if _game != null and _game.is_box_selecting:
		_was_box_selecting = true
		_marquee.queue_redraw()
	elif _was_box_selecting:
		_was_box_selecting = false
		_marquee.queue_redraw()
	_update_nameplate()

	if _game != null and (_game.attack_move_armed or _game.attack_ground_armed):
		_banner.visible = true
	else:
		_banner.visible = _placement != null and _placement.is_placing
	if _toast.visible and Time.get_ticks_msec() > _toast_until:
		_toast.visible = false


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var ke := event as InputEventKey
	var key := ke.keycode
	if (key == KEY_ENTER or key == KEY_KP_ENTER) and _chat_input != null and _game != null and _game.is_multiplayer_match():
		_open_chat()
		get_viewport().set_input_as_handled()
		return
	if _hotkeys_panel != null and _hotkeys_panel.visible:
		if key == KEY_ESCAPE or key == KEY_F2:
			_hotkeys_panel.visible = false
		get_viewport().set_input_as_handled()
		return
	if key == KEY_F2:
		_toggle_hotkeys()
		get_viewport().set_input_as_handled()
		return
	if _stats_panel != null and is_instance_valid(_stats_panel):
		if key == KEY_ESCAPE or key == KEY_F9:
			_close_stats_screen()
			get_viewport().set_input_as_handled()
		return
	if _tech_tree_panel != null and _tech_tree_panel.visible:
		if key == KEY_ESCAPE or key == KEY_T:
			_toggle_tech_tree()
			get_viewport().set_input_as_handled()
		return
	if _placement != null and _placement.is_placing:
		return
	if ke.alt_pressed and key in [KEY_1, KEY_2, KEY_3]:
		_cast_wuxia_skill(int(key - KEY_1))
		get_viewport().set_input_as_handled()
		return
	if key >= KEY_1 and key <= KEY_9:
		_control_group(int(key - KEY_0), ke.ctrl_pressed)
		get_viewport().set_input_as_handled()
		return
	if ke.ctrl_pressed:
		return  # leave Ctrl+A etc. to RTSGame
	match key:
		KEY_F1:
			_focus_general()
		KEY_F9:
			_toggle_stats_screen()
		KEY_SPACE:
			if ke.shift_pressed:
				_toggle_follow()
			else:
				_center_on_selection()
		KEY_HOME:
			_jump_to_last_alert()
		KEY_O:
			_objectives_frame.visible = not _objectives_frame.visible
		KEY_PERIOD:
			_next_idle_villager()
		KEY_COMMA:
			_next_idle_military()
		KEY_B:
			_ring_bell()
		KEY_M:
			_toggle_auto_repair()
		KEY_P, KEY_PAUSE:
			_set_paused(not _paused)
		KEY_T:
			_toggle_tech_tree()
		KEY_F4:
			_toggle_ai_inspector()
		KEY_F10:
			_open_settings()
		KEY_TAB:
			if _cycle_mixed_subfilter():
				get_viewport().set_input_as_handled()
			return
		_:
			if _handle_context_hotkey(key):
				get_viewport().set_input_as_handled()
			return
	get_viewport().set_input_as_handled()


func _handle_context_hotkey(key: int) -> bool:
	if _mode == "building" and _bpanel != null:
		var idx := GRID_KEYCODES.find(key)
		if idx >= 0:
			return _bpanel.trigger_slot(idx)
		if key == KEY_H:
			_go_home()
			return true
		return false
	if _mode == "build":
		var build_keys := [KEY_Q, KEY_W, KEY_E, KEY_R, KEY_A, KEY_S]
		var idx := build_keys.find(key)
		if idx >= 0 and idx < _build_card_actions.size():
			_build_card_actions[idx].call()
			return true
		if key == KEY_H:
			_go_home()
			return true
		return false
	if _mode == "units" and _game != null and not _game.selected_units.is_empty():
		match key:
			KEY_A:
				_toggle_attack_move()
				return true
			KEY_R:
				for su in _game.selected_units:
					if is_instance_valid(su) and su.can_attack_ground():
						_toggle_attack_ground()
						return true
				return false
			KEY_X:
				_game.stop_selected_units()
				return true
			KEY_H:
				_game.hold_selected_units()
				return true
			KEY_V:
				var st := _game.cycle_stance()
				if not st.is_empty():
					_show_toast("Stance: %s" % st.capitalize(), true)
				return true
			KEY_D:
				_game.set_selected_stance("defensive")
				_show_toast("Stance: Defensive", true)
				return true
			KEY_G:
				_game.set_selected_stance("hold")
				_show_toast("Stance: Hold Position", true)
				return true
			KEY_F:
				_game.arrange_selected_formation()
				return true
			KEY_E:
				var res: Variant = _game.toggle_selected_auto_scout()
				if res != null:
					_show_toast("Auto-Scout: %s" % ("ON" if bool(res) else "OFF"), true)
					return true
				return false
		return false
	if key == KEY_H:
		_go_home()
		return true
	return false


# ---------------------------------------------------------------- layout ----

func _build_marquee() -> void:
	_marquee = _MarqueeOverlay.new()
	_marquee.game = _game
	_marquee.set_anchors_preset(Control.PRESET_FULL_RECT)
	_marquee.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_marquee)


func _build_nameplate() -> void:
	# Floating plate above the selected building.
	_nameplate = HUDFrame.create(HUDFrame.Kind.LACQUER, Vector4(10, 4, 10, 6))
	_nameplate.inner_rim = false
	_nameplate.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_nameplate.visible = false
	_root.add_child(_nameplate)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 3)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_nameplate.add_child(v)
	_nameplate_title = HUDStyle.label("", 15, HUDStyle.TEXT, true)
	_nameplate_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_nameplate_title)
	_nameplate_bar = _Bar.new()
	_nameplate_bar.custom_minimum_size = Vector2(110, 6)
	v.add_child(_nameplate_bar)


const WUXIA_SKILLS := [
	{"id": "banner", "name": "Dragon Banner", "key": "Alt+1", "cost": 15, "cd": 30.0, "glyph": "wuxia_banner", "desc": "Rally all friendly forces, restoring 25% of maximum HP across your army and villagers."},
	{"id": "mandate", "name": "Imperial Mandate", "key": "Alt+2", "cost": 20, "cd": 40.0, "glyph": "wuxia_mandate", "desc": "Advance active training, research & construction queues by 25% and grant a 25s resource edict."},
	{"id": "sweep", "name": "Guandao Sweep", "key": "Alt+3", "cost": 25, "cd": 25.0, "glyph": "wuxia_sweep", "desc": "Cleaves all raiders within 10m of your units or Town Center for 35 damage."},
]


## The Wuxia skills (1-3, paid in Jade): three bare tiles at the top-left of the strip.
## No commander portrait or name: the General is still focused with F1.
func _build_general() -> void:
	var skills_r := HBoxContainer.new()
	skills_r.add_theme_constant_override("separation", 4)
	skills_r.position = Vector2(10, 9)
	skills_r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(skills_r)
	_wuxia_btns.clear()
	_wuxia_cd_lbls.clear()
	for i in range(WUXIA_SKILLS.size()):
		var sk: Dictionary = WUXIA_SKILLS[i]
		var idx := i
		var sb := HUDArt.tile_button("", 34, 0, "%s (%s · %d Jade)\n%s" % [sk["name"], sk["key"], int(sk["cost"]), sk["desc"]])
		var vg := HUDArt.vector_glyph(str(sk["glyph"]), 22)
		vg.set_anchors_preset(Control.PRESET_CENTER)
		vg.offset_left = -11
		vg.offset_top = -11
		vg.offset_right = 11
		vg.offset_bottom = 11
		sb.add_child(vg)
		var hk := HUDArt.hotkey_badge(str(i + 1))
		hk.position = Vector2(1, 1)
		sb.add_child(hk)
		var cd_lbl := HUDStyle.label("", 11, Color(1, 0.95, 0.8), true)
		cd_lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
		cd_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		cd_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		cd_lbl.visible = false
		sb.add_child(cd_lbl)
		sb.pressed.connect(func() -> void: _cast_wuxia_skill(idx))
		sb.mouse_entered.connect(func() -> void:
			_hover_detail = true
			_show_wuxia_skill_detail(idx))
		sb.mouse_exited.connect(_on_card_exit)
		skills_r.add_child(sb)
		_wuxia_btns.append(sb)
		_wuxia_cd_lbls.append(cd_lbl)


func _build_objectives() -> void:
	_objectives_frame = HUDFrame.create(HUDFrame.Kind.LACQUER, Vector4(12, 7, 12, 9))
	_objectives_frame.position = Vector2(8, 58)
	_objectives_frame.custom_minimum_size = Vector2(256, 0)
	_root.add_child(_objectives_frame)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 5)
	_objectives_frame.add_child(v)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 6)
	v.add_child(hdr)
	var title := HUDStyle.label("Objectives", 17, HUDStyle.GOLD_BRIGHT, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)
	_objectives_toggle = Button.new()
	_objectives_toggle.icon = load("res://assets/ui/hud/icon_chevron_down.svg") as Texture2D
	_objectives_toggle.expand_icon = true
	_objectives_toggle.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_objectives_toggle.focus_mode = Control.FOCUS_NONE
	_objectives_toggle.custom_minimum_size = Vector2(24, 22)
	_objectives_toggle.tooltip_text = "Collapse / expand objectives (O hides panel)"
	_objectives_toggle.pressed.connect(func() -> void:
		_objectives_body.visible = not _objectives_body.visible
		_objectives_toggle.icon = load("res://assets/ui/hud/icon_chevron_down.svg" if _objectives_body.visible else "res://assets/ui/hud/icon_chevron_right.svg") as Texture2D
		_objectives_frame.reset_size())
	hdr.add_child(_objectives_toggle)

	_objectives_body = VBoxContainer.new()
	_objectives_body.add_theme_constant_override("separation", 5)
	v.add_child(_objectives_body)
	_rebuild_objectives_list()
	_wire_objectives()


func _rebuild_objectives_list() -> void:
	if _objectives_body == null:
		return
	for c in _objectives_body.get_children():
		c.queue_free()
	_objective_rows.clear()
	if _game != null and _game.objectives != null:
		for d in _game.objectives.active():
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 7)
			_objectives_body.add_child(row)
			var dia := _Diamond.new()
			dia.custom_minimum_size = Vector2(13, 13)
			dia.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(dia)
			var foe_stronghold := _game.commander_for(_game.remote_team_id()) != null or _game.is_side2_human()
			var obj_label := "Defeat Enemy Stronghold" if (not RTSGame.is_campaign() and str(d["id"]) == "raid_camp" and foe_stronghold) else str(d["text"])
			var txt := HUDStyle.label(obj_label, 13, HUDStyle.TEXT)
			txt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			txt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			row.add_child(txt)
			var jade_n: int = _game.objectives.reward_jade(d)
			if jade_n > 0:
				var rw := HUDStyle.label("+%d Jade" % jade_n, 11, Color(0.49, 0.95, 0.68))
				rw.tooltip_text = "Jade paid when this objective is met"
				rw.mouse_filter = Control.MOUSE_FILTER_PASS
				row.add_child(rw)
			var prog := HUDStyle.label("", 12, HUDStyle.TEXT_MUTED)
			row.add_child(prog)
			_objective_rows.append({"def": d, "diamond": dia, "text": txt, "prog": prog})
	_refresh_objectives()


## Toast per completed objective; the Victory dialog once all required ones are met (the
## game goes on if you keep playing); the Defeat dialog, and a pause, when defeat triggers.
func _wire_objectives() -> void:
	_dialog = HUDDialog.new()
	add_child(_dialog)
	if _game == null or _game.objectives == null:
		return
	var obj := _game.objectives
	obj.objectives_changed.connect(_rebuild_objectives_list)
	obj.completed.connect(func(id: String) -> void:
		for d in obj.active():
			if str(d["id"]) == id:
				var foe_stronghold := _game.commander_for(_game.remote_team_id()) != null or _game.is_side2_human()
				var title := "Defeat Enemy Stronghold" if (not RTSGame.is_campaign() and id == "raid_camp" and foe_stronghold) else str(d["text"])
				var msg := "Objective complete: %s" % title
				var jade_n := obj.reward_jade(d)
				if jade_n > 0:
					msg += "  (+%d Jade)" % jade_n
				_show_toast(msg, true)
				_push_event(msg, "good", null))
	obj.victory.connect(func() -> void:
		if _game != null:
			_game._record_timeline_sample()
			if RTSGame.is_campaign():
				RTSCampaignSave.record_victory(
					str(RTSGame.launch_config.get("campaign_id", "")),
					str(RTSGame.launch_config.get("chapter_id", "")),
					str(RTSGame.launch_config.get("difficulty", "normal")),
					_game.match_elapsed
				)
		_set_paused(true)
		_post_match_mode = "victory"
		_freeplay_after_victory = false
		_show_victory_dialog())
	obj.defeat.connect(func() -> void:
		if _game != null:
			_game._record_timeline_sample()
		_set_paused(true)
		_post_match_mode = "defeat"
		_show_defeat_dialog())


func _find_next_campaign_chapter() -> Dictionary:
	if not RTSGame.is_campaign():
		return {}
	var cid := str(RTSGame.launch_config.get("campaign_id", ""))
	var cur_num := int(RTSGame.launch_config.get("chapter_number", 1))
	var catalog := RTSCampaignSave.load_catalog()
	for raw_camp in catalog.get("campaigns", []):
		if raw_camp is Dictionary and str((raw_camp as Dictionary).get("id", "")) == cid:
			var camp := raw_camp as Dictionary
			for raw_ch in camp.get("chapters", []):
				if raw_ch is Dictionary and int((raw_ch as Dictionary).get("number", 0)) == cur_num + 1:
					return {
						"campaign": camp,
						"chapter": raw_ch as Dictionary,
						"diff_mods": catalog.get("difficulty_modifiers", {}),
					}
	return {}


func _show_victory_dialog() -> void:
	if _dialog == null:
		return
	if _game != null and _game.is_multiplayer_match():
		_dialog.open("Victory", "You have destroyed the opponent's Town Center!", [
			["View Stats", _open_post_match_stats],
			["Main menu", _go_main_menu],
		])
		return
	if not RTSGame.is_campaign():
		_dialog.open("Victory", "Your objectives are complete. You may keep playing, or return to the menu.", [
			["Keep playing", _keep_playing_after_victory],
			["View Stats", _open_post_match_stats],
			["Main menu", _go_main_menu],
		])
		return
	var secs := roundi(_game.match_elapsed if _game != null else 0.0)
	var diff := str(RTSGame.launch_config.get("difficulty", "normal")).capitalize()
	var ch_num := int(RTSGame.launch_config.get("chapter_number", 1))
	var next_info := _find_next_campaign_chapter()
	if not next_info.is_empty():
		var next_ch: Dictionary = next_info["chapter"]
		_dialog.open(
			"Victory  ·  Chapter %d Complete" % ch_num,
			"Cleared on %s difficulty in %s. Next chapter ready: %s." % [
				diff, HUDAgePlate.format_time(float(secs)), str(next_ch.get("title", ""))
			],
			[
				["Next Chapter", _launch_next_chapter],
				["View Stats", _open_post_match_stats],
				["Keep playing", _keep_playing_after_victory],
				["Back to Campaign", _go_back_to_campaign],
			]
		)
	else:
		var camp_title := str(RTSGame.launch_config.get("campaign_title", "Campaign"))
		_dialog.open(
			"Campaign Complete  ·  %s" % camp_title,
			"All five chapters of %s stand victorious! Victory Medal (%s) earned in %s." % [
				camp_title, diff, HUDAgePlate.format_time(float(secs))
			],
			[
				["View Stats", _open_post_match_stats],
				["Keep playing", _keep_playing_after_victory],
				["Back to Campaign", _go_back_to_campaign],
			]
		)


func _show_defeat_dialog() -> void:
	if _dialog == null:
		return
	var reason := "Your forces have fallen."
	if _game != null and _game.objectives != null and not _game.objectives.defeat_reason.is_empty():
		reason = _game.objectives.defeat_reason
	if _game != null and _game.is_multiplayer_match():
		_dialog.open("Defeat", reason, [
			["View Stats", _open_post_match_stats],
			["Main menu", _go_main_menu],
		])
		return
	if RTSGame.is_campaign():
		_dialog.open("Defeat", reason, [
			["Restart Mission", _restart_game],
			["View Stats", _open_post_match_stats],
			["Back to Campaign", _go_back_to_campaign],
		])
	else:
		_dialog.open("Defeat", reason, [
			["Restart", _restart_game],
			["View Stats", _open_post_match_stats],
			["Main menu", _go_main_menu],
		])


func _open_post_match_stats() -> void:
	_stats_from_dialog = true
	_open_stats_screen()


func _keep_playing_after_victory() -> void:
	_freeplay_after_victory = true
	_post_match_mode = ""
	_set_paused(false)


func _launch_next_chapter() -> void:
	var next_info := _find_next_campaign_chapter()
	if next_info.is_empty():
		_go_back_to_campaign()
		return
	var diff := str(RTSGame.launch_config.get("difficulty", "normal"))
	RTSCampaignSave.configure_launch(
		next_info["campaign"] as Dictionary,
		next_info["chapter"] as Dictionary,
		diff,
		next_info["diff_mods"] as Dictionary
	)
	_restart_game()


func _go_back_to_campaign() -> void:
	MainMenu.return_to_campaign_id = str(RTSGame.launch_config.get("campaign_id", "chinese"))
	MainMenu.return_to_chapter_id = str(RTSGame.launch_config.get("chapter_id", ""))
	_go_main_menu()


func _open_mission_briefing() -> void:
	if _dialog == null or not RTSGame.is_campaign():
		return
	var md: Dictionary = RTSGame.launch_config.get("mission_data", {})
	var title := "Chapter %d · %s" % [int(md.get("number", 1)), str(md.get("title", "Mission Briefing"))]
	var body := "%s\n\nArchetype: %s  ·  Difficulty: %s" % [
		str(md.get("briefing", "")),
		str(md.get("archetype_label", "")),
		str(RTSGame.launch_config.get("difficulty", "normal")).capitalize(),
	]
	_set_paused(true)
	_dialog.open(title, body, [["Resume", func() -> void: _set_paused(false)]])


var _stats_panel: PanelContainer


func _toggle_stats_screen() -> void:
	if _stats_panel != null and is_instance_valid(_stats_panel):
		_close_stats_screen()
	else:
		_open_stats_screen()


func _close_stats_screen() -> void:
	if _stats_panel != null and is_instance_valid(_stats_panel):
		_stats_panel.queue_free()
		_stats_panel = null
	if _stats_from_dialog and not _freeplay_after_victory:
		_stats_from_dialog = false
		if _post_match_mode == "victory":
			_show_victory_dialog()
		elif _post_match_mode == "defeat":
			_show_defeat_dialog()


func _open_stats_screen() -> void:
	if _stats_panel != null and is_instance_valid(_stats_panel):
		_stats_panel.queue_free()
	_stats_panel = PanelContainer.new()
	_stats_panel.anchor_left = 0.5
	_stats_panel.anchor_right = 0.5
	_stats_panel.anchor_top = 0.5
	_stats_panel.anchor_bottom = 0.5
	_stats_panel.offset_left = -425
	_stats_panel.offset_right = 425
	_stats_panel.offset_top = -285
	_stats_panel.offset_bottom = 285
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.07, 0.055, 0.97)
	sb.border_color = HUDStyle.GOLD
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(8)
	sb.set_content_margin_all(18)
	_stats_panel.add_theme_stylebox_override("panel", sb)
	_root.add_child(_stats_panel)

	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", 10)
	_stats_panel.add_child(v)

	var lt := _game.local_team_id() if _game != null else TeamColors.PLAYER
	var ft := _game.remote_team_id() if _game != null else TeamColors.ENEMY
	var erm: ResourceManager = _game.res_mgr_for(ft) if _game != null else null
	var foe_ai: Node = _game.commander_for(ft) if _game != null else null
	var has_enemy_eco: bool = _game != null and erm != null and (foe_ai != null or lt != TeamColors.PLAYER or _game.is_side2_human())

	var hdr := HBoxContainer.new()
	v.add_child(hdr)
	var age_num: int = clampi(_res_mgr.current_age if _res_mgr != null else (_age_plate.age if _age_plate != null else 1), 1, 5)
	var title_txt := "Imperial Match Statistics  ·  Age %s (%s)" % [HUDBuildingPanel.AGES[age_num - 1], HUDAgePlate.AGES[age_num - 1]["name"]]
	if has_enemy_eco:
		var e_age: int = clampi(erm.current_age, 1, 5)
		var cmd := foe_ai as RTSEnemyCommander
		var e_style: String = str(cmd.style.get("label", cmd.style_id.capitalize())) if cmd != null else "Opponent"
		title_txt = "Imperial Match Statistics  ·  You: Age %s  vs  Enemy (%s): Age %s" % [
			HUDBuildingPanel.AGES[age_num - 1], e_style, HUDBuildingPanel.AGES[e_age - 1]
		]
	var title := HUDStyle.label(title_txt, 19, HUDStyle.GOLD_BRIGHT, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)
	var close_b := Button.new()
	close_b.icon = load("res://assets/ui/hud/icon_close.svg") as Texture2D
	close_b.expand_icon = true
	close_b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	close_b.custom_minimum_size = Vector2(28, 28)
	close_b.pressed.connect(_close_stats_screen)
	hdr.add_child(close_b)

	var tab_bar := HBoxContainer.new()
	tab_bar.add_theme_constant_override("separation", 6)
	v.add_child(tab_bar)

	var body_host := PanelContainer.new()
	body_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var bsb := StyleBoxFlat.new()
	bsb.bg_color = Color(0.11, 0.095, 0.075, 0.92)
	bsb.border_color = Color(HUDStyle.GOLD_DIM, 0.7)
	bsb.set_border_width_all(1)
	bsb.set_corner_radius_all(6)
	bsb.set_content_margin_all(12)
	body_host.add_theme_stylebox_override("panel", bsb)
	v.add_child(body_host)

	var panes: Dictionary = {}
	var tab_btns: Dictionary = {}
	var tab_defs := [
		["eco", "Economy & Workforce"],
		["mil", "Military & Combat"],
		["tech", "Tech & Dynasty"],
		["graph", "Timeline Graph"],
	]
	for td in tab_defs:
		var pane := VBoxContainer.new()
		pane.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pane.size_flags_vertical = Control.SIZE_EXPAND_FILL
		pane.add_theme_constant_override("separation", 8)
		pane.visible = (td[0] == "eco")
		body_host.add_child(pane)
		panes[td[0]] = pane

		var tb := HUDArt.tab_button(str(td[1]), str(td[0]) == "eco")
		tb.custom_minimum_size = Vector2(165, 28)
		tab_bar.add_child(tb)
		tab_btns[td[0]] = tb
		var key_id: String = str(td[0])
		tb.pressed.connect(func() -> void:
			for oid in panes.keys():
				(panes[oid] as Control).visible = (oid == key_id)
				HUDArt.set_tab_active(tab_btns[oid] as Button, oid == key_id))

	_populate_stats_tabs(panes, has_enemy_eco, erm)


func _building_summary(team_id: int) -> String:
	if _game == null:
		return "0: None"
	var blds := _game.get_buildings_for(team_id)
	var bld_map: Dictionary = {}
	var bld_max_lv: Dictionary = {}
	for b in blds:
		var bname: String = b.data.display_name if b.data != null else "Building"
		bld_map[bname] = int(bld_map.get(bname, 0)) + 1
		bld_max_lv[bname] = maxi(int(bld_max_lv.get(bname, 1)), b.level)
	var bld_lines: Array[String] = []
	for bname in bld_map:
		bld_lines.append("%s ×%d (Lv %d)" % [bname, int(bld_map[bname]), int(bld_max_lv[bname])])
	var summary := ", ".join(bld_lines) if not bld_lines.is_empty() else "None"
	return "%d: %s" % [blds.size(), summary]


func _tech_scroll_col(heading: String, color: Color, rm: ResourceManager, empty_msg: String) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	col.custom_minimum_size = Vector2(340, 130)
	col.add_theme_constant_override("separation", 6)
	var res_keys: Array = rm.researched.keys() if rm != null else []
	var title_lbl := HUDStyle.label("%s (%d complete)" % [heading, res_keys.size()], 13, color, true)
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_child(title_lbl)
	var sc := ScrollContainer.new()
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	sc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.custom_minimum_size = Vector2(340, 100)
	col.add_child(sc)
	var tv := VBoxContainer.new()
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.add_theme_constant_override("separation", 5)
	sc.add_child(tv)
	if res_keys.is_empty():
		var el := HUDStyle.label(empty_msg, 12, HUDStyle.TEXT_MUTED)
		el.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		el.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tv.add_child(el)
	else:
		for tid in res_keys:
			var tdef := GameData.tech(str(tid))
			var tname := str(tdef.get("name", tid))
			var fx: Array = []
			for e in tdef.get("effects", []):
				fx.append(GameData.effect_text(e))
			var desc := ", ".join(fx)
			if desc.is_empty():
				desc = str(tdef.get("desc", ""))

			var card := PanelContainer.new()
			card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var csb := StyleBoxFlat.new()
			csb.bg_color = Color(0.13, 0.11, 0.09, 0.82)
			csb.border_color = Color(color, 0.38)
			csb.set_border_width_all(1)
			csb.set_corner_radius_all(3)
			csb.set_content_margin_all(6)
			card.add_theme_stylebox_override("panel", csb)

			var cv := VBoxContainer.new()
			cv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cv.add_theme_constant_override("separation", 2)
			card.add_child(cv)

			var nl := HUDStyle.label("• %s" % tname, 12, color, true)
			nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			cv.add_child(nl)

			if not desc.is_empty():
				var dl := HUDStyle.label(desc, 11, HUDStyle.TEXT)
				dl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				dl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				cv.add_child(dl)

			tv.add_child(card)
	return col


func _populate_stats_tabs(panes: Dictionary, has_enemy_eco: bool, erm: ResourceManager) -> void:
	var lt := _game.local_team_id() if _game != null else TeamColors.PLAYER
	var ft := _game.remote_team_id() if _game != null else TeamColors.ENEMY
	var g: Dictionary = _res_mgr.gathered_total if _res_mgr != null else {}
	var wb: Dictionary = _game.worker_breakdown(lt) if _game != null else {}
	var eg: Dictionary = erm.gathered_total if erm != null else {}
	var ewb: Dictionary = _game.worker_breakdown(ft) if (has_enemy_eco and _game != null) else {}
	var eco := panes["eco"] as VBoxContainer
	var total_gathered := int(g.get("food", 0)) + int(g.get("wood", 0)) + int(g.get("stone", 0)) + int(g.get("gold", 0))
	var e_total_gathered := int(eg.get("food", 0)) + int(eg.get("wood", 0)) + int(eg.get("stone", 0)) + int(eg.get("gold", 0))
	var vils_alive := _count_units_for("villager", lt)
	var e_vils_alive := _count_units_for("villager", ft) if has_enemy_eco else 0
	var vils_busy := int(wb.get("food", 0)) + int(wb.get("wood", 0)) + int(wb.get("stone", 0)) + int(wb.get("gold", 0)) + int(wb.get("build", 0))
	var net_rate := 0
	if _resource_bar != null:
		for rid in ["food", "wood", "stone", "gold"]:
			net_rate += _resource_bar.get_rate(rid)

	if has_enemy_eco:
		eco.add_child(_stats_kpi_row([
			["Total Gathered (You / AI)", "%d / %d" % [total_gathered, e_total_gathered]],
			["Villagers (You / AI)", "%d / %d alive" % [vils_alive, e_vils_alive]],
			["Jade Collected (You / AI)", "%d / %d" % [int(g.get("jade", 0)), int(eg.get("jade", 0))]],
			["Your Gather Flow", "+%d / min" % net_rate],
		]))
		var eco_tbl := GridContainer.new()
		eco_tbl.columns = 6
		eco_tbl.add_theme_constant_override("h_separation", 16)
		eco_tbl.add_theme_constant_override("v_separation", 6)
		eco.add_child(eco_tbl)
		for h in ["Resource", "You Stock", "You Total", "Enemy Stock", "Enemy Total", "Workers (You/AI)"]:
			eco_tbl.add_child(HUDStyle.label(h, 13, HUDStyle.GOLD_BRIGHT, true))
		for rid in ["food", "wood", "stone", "gold", "jade"]:
			eco_tbl.add_child(HUDStyle.label(rid.capitalize(), 13, HUDStyle.TEXT, true))
			eco_tbl.add_child(HUDStyle.label(str(_res_mgr.get_amount(rid) if _res_mgr != null else 0), 13, HUDStyle.TEXT))
			eco_tbl.add_child(HUDStyle.label(str(int(g.get(rid, 0))), 13, HUDStyle.JADE))
			eco_tbl.add_child(HUDStyle.label(str(erm.get_amount(rid) if erm != null else 0), 13, HUDStyle.TEXT_BAD))
			eco_tbl.add_child(HUDStyle.label(str(int(eg.get(rid, 0))), 13, Color(0.95, 0.62, 0.56)))
			var w_txt := "Relics" if rid == "jade" else ("%d / %d" % [int(wb.get(rid, 0)), int(ewb.get(rid, 0))])
			eco_tbl.add_child(HUDStyle.label(w_txt, 13, HUDStyle.TEXT_MUTED))
		var e_busy := int(ewb.get("food", 0)) + int(ewb.get("wood", 0)) + int(ewb.get("stone", 0)) + int(ewb.get("gold", 0)) + int(ewb.get("build", 0))
		eco.add_child(HUDStyle.label("You — Builders: %d · Idle Vils: %d · Idle Mil: %d   |   Enemy — Working: %d · Builders: %d · Idle: %d" % [
			int(wb.get("build", 0)), int(wb.get("idle", 0)), int(wb.get("idle_military", 0)),
			e_busy, int(ewb.get("build", 0)), int(ewb.get("idle", 0))], 12, HUDStyle.TEXT_MUTED))
	else:
		eco.add_child(_stats_kpi_row([
			["Total Gathered", str(total_gathered)],
			["Villagers", "%d alive (%d working, %d idle)" % [vils_alive, vils_busy, int(wb.get("idle", 0))]],
			["Gather Flow", "+%d / min" % net_rate],
			["Jade Collected", str(int(g.get("jade", 0)))],
		]))
		var eco_tbl := GridContainer.new()
		eco_tbl.columns = 5
		eco_tbl.add_theme_constant_override("h_separation", 18)
		eco_tbl.add_theme_constant_override("v_separation", 5)
		eco.add_child(eco_tbl)
		for h in ["Resource", "Stockpile", "Rate / min", "Cumulative", "Workers"]:
			eco_tbl.add_child(HUDStyle.label(h, 13, HUDStyle.GOLD_BRIGHT, true))
		for rid in ["food", "wood", "stone", "gold", "jade"]:
			eco_tbl.add_child(HUDStyle.label(rid.capitalize(), 13, HUDStyle.TEXT, true))
			eco_tbl.add_child(HUDStyle.label(str(_res_mgr.get_amount(rid) if _res_mgr != null else 0), 13, HUDStyle.TEXT))
			var r_txt := "Collectible" if rid == "jade" else ("+%d/min" % (_resource_bar.get_rate(rid) if _resource_bar != null else 0))
			eco_tbl.add_child(HUDStyle.label(r_txt, 13, HUDStyle.TEXT_MUTED))
			eco_tbl.add_child(HUDStyle.label(str(int(g.get(rid, 0))), 13, HUDStyle.TEXT))
			var w_txt := "Relics/Events" if rid == "jade" else ("%d Gatherers" % int(wb.get(rid, 0)))
			eco_tbl.add_child(HUDStyle.label(w_txt, 13, HUDStyle.JADE if int(wb.get(rid, 0)) > 0 else HUDStyle.TEXT_MUTED))
		eco.add_child(HUDStyle.label("Builders: %d   ·   Idle Villagers: %d   ·   Idle Military: %d" % [
			int(wb.get("build", 0)), int(wb.get("idle", 0)), int(wb.get("idle_military", 0))], 13, HUDStyle.TEXT_MUTED))

	# ---- Tab 2: Military & Combat
	var mil := panes["mil"] as VBoxContainer
	var uc: Dictionary = _game.units_created_for(lt) if _game != null else {}
	var ul: Dictionary = _game.units_lost_for(lt) if _game != null else {}
	var e_uc: Dictionary = _game.units_created_for(ft) if _game != null else {}
	var e_ul: Dictionary = _game.units_lost_for(ft) if _game != null else {}
	var total_lost := 0
	for k in ul.keys():
		total_lost += int(ul[k])
	var killed: int = _game.enemies_killed if _game != null else 0
	var bld_lost: int = _game.buildings_lost if _game != null else 0
	var waves: int = _game.raids.wave if (_game != null and _game.raids != null) else 0
	var razed: int = _game.enemy_buildings_razed if _game != null else 0
	var camp_status := "Active"
	var foe_ai: Node = _game.commander_for(ft) if _game != null else null
	if foe_ai != null and foe_ai.has_method("remaining_stronghold_buildings"):
		var rem_b := int(foe_ai.remaining_stronghold_buildings())
		camp_status = "Destroyed" if rem_b == 0 else "%d blds" % rem_b
	elif _game != null and (lt != TeamColors.PLAYER or _game.is_side2_human()):
		var rem_sb := _game.remaining_stronghold_buildings_for(ft)
		camp_status = "Destroyed" if rem_sb == 0 else "%d blds" % rem_sb
	elif _game != null and _game.raids != null:
		camp_status = "Destroyed" if _game.raids.over else ("No Raids" if _game.raids.camp_cell.x < 0 else "Standing")
	var kd_you := float(killed) / float(maxi(total_lost, 1))
	var kd_ai := float(total_lost) / float(maxi(killed, 1))
	mil.add_child(_stats_kpi_row([
		["Units Slain (You / AI)", "%d / %d" % [killed, total_lost]],
		["K/D Ratio (You / AI)", "%.2f / %.2f" % [kd_you, kd_ai]],
		["Blds Razed (You / AI)", "%d / %d" % [razed, bld_lost]],
		["Waves / Stronghold", "%d (%s)" % [waves, camp_status]],
	]))
	var mil_tbl := GridContainer.new()
	mil_tbl.columns = 4
	mil_tbl.add_theme_constant_override("h_separation", 26)
	mil_tbl.add_theme_constant_override("v_separation", 5)
	mil.add_child(mil_tbl)
	for h in ["Unit Class", "Trained (You / AI)", "Alive (You / AI)", "Lost (You / AI)"]:
		mil_tbl.add_child(HUDStyle.label(h, 13, HUDStyle.GOLD_BRIGHT, true))
	for kind in ["villager", "scout", "infantry", "cavalry", "ranged", "monk", "siege"]:
		var uname := str(GameData.unit(kind).get("name", kind.capitalize()))
		var p_tr := int(uc.get(kind, 0))
		var e_tr := int(e_uc.get(kind, 0))
		var p_al := _count_units_for(kind, lt)
		var e_al := _count_units_for(kind, ft)
		var p_lo := int(ul.get(kind, 0))
		var e_lo := int(e_ul.get(kind, 0))
		mil_tbl.add_child(HUDStyle.label(uname, 13, HUDStyle.TEXT, true))
		mil_tbl.add_child(HUDStyle.label("%d / %d" % [p_tr, e_tr], 13, HUDStyle.TEXT))
		mil_tbl.add_child(HUDStyle.label("%d / %d" % [p_al, e_al], 13, Color(0.55, 0.93, 0.72)))
		mil_tbl.add_child(HUDStyle.label("%d / %d" % [p_lo, e_lo], 13, HUDStyle.TEXT_BAD if (p_lo > 0 or e_lo > 0) else HUDStyle.TEXT_MUTED))

	# ---- Tab 3: Tech & Dynasty
	var tech := panes["tech"] as VBoxContainer
	var age_kpis: Array = []
	var ts_map: Dictionary = _game.age_timestamps_for(lt) if _game != null else {1: 0.0}
	for a in range(1, 6):
		var val_txt := "—"
		if ts_map.has(a):
			val_txt = HUDAgePlate.format_time(float(ts_map[a]))
		age_kpis.append(["Age %s (%s)" % [HUDBuildingPanel.AGES[a - 1], HUDAgePlate.AGES[a - 1]["name"]], val_txt])
	if has_enemy_eco:
		tech.add_child(HUDStyle.label("Your Dynasty", 12, HUDStyle.JADE, true))
		tech.add_child(_stats_kpi_row(age_kpis))
		var e_age_kpis: Array = []
		var e_ts: Dictionary = _game.age_timestamps_for(ft) if _game != null else {1: 0.0}
		for a in range(1, 6):
			var val_e := "—"
			if e_ts.has(a):
				val_e = HUDAgePlate.format_time(float(e_ts[a]))
			e_age_kpis.append(["AI Age %s" % HUDBuildingPanel.AGES[a - 1], val_e])
		tech.add_child(HUDStyle.label("Enemy Dynasty", 12, HUDStyle.TEXT_BAD, true))
		tech.add_child(_stats_kpi_row(e_age_kpis))
		var pb_lbl := HUDStyle.label("Your Buildings (%s)" % _building_summary(lt), 12, HUDStyle.TEXT_MUTED)
		pb_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		pb_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tech.add_child(pb_lbl)
		var eb_lbl := HUDStyle.label("Enemy Buildings (%s)" % _building_summary(ft), 12, HUDStyle.TEXT_MUTED)
		eb_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		eb_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tech.add_child(eb_lbl)
		var tech_cols := HBoxContainer.new()
		tech_cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tech_cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
		tech_cols.add_theme_constant_override("separation", 16)
		tech.add_child(tech_cols)
		tech_cols.add_child(_tech_scroll_col("Your Technologies", HUDStyle.GOLD_BRIGHT, _res_mgr, "No technologies researched yet."))
		tech_cols.add_child(_tech_scroll_col("Enemy Technologies", HUDStyle.TEXT_BAD, erm, "Enemy has not researched technologies yet."))
	else:
		tech.add_child(_stats_kpi_row(age_kpis))
		var b_lbl := HUDStyle.label("Buildings Standing (%s)" % _building_summary(lt), 12, HUDStyle.TEXT_MUTED)
		b_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tech.add_child(b_lbl)
		tech.add_child(_tech_scroll_col("Researched Technologies", HUDStyle.GOLD_BRIGHT, _res_mgr,
			"No technologies researched yet. Select the Town Center, Mill, Camps, Barracks, or Stable to research."))

	# ---- Tab 4: Timeline Graph
	var graph := panes["graph"] as VBoxContainer
	graph.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	graph.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var g_bar := HBoxContainer.new()
	g_bar.add_theme_constant_override("separation", 6)
	graph.add_child(g_bar)
	var chart := _TimelineChart.new()
	chart.samples = _game.timeline_history if _game != null else []
	chart.show_enemy = has_enemy_eco
	chart.swap_sides = (lt != TeamColors.PLAYER)
	chart.mode = "resources"
	chart.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chart.size_flags_vertical = Control.SIZE_EXPAND_FILL
	chart.custom_minimum_size = Vector2(720, 275)
	var g_btns: Dictionary = {}
	var tab_modes := [
		["resources", "Resources (You vs Enemy)" if has_enemy_eco else "Resources"],
		["military", "Military (You vs Enemy)" if has_enemy_eco else "Military"],
		["villagers", "Villagers (You vs Enemy)" if has_enemy_eco else "Villagers"],
		["combined", "All Metrics (You vs Enemy)" if has_enemy_eco else "All Metrics (Combined)"],
	]
	for gd in tab_modes:
		var gm: String = str(gd[0])
		var gb := HUDArt.tab_button(str(gd[1]), gm == "resources")
		gb.custom_minimum_size = Vector2(165, 26)
		g_bar.add_child(gb)
		g_btns[gm] = gb
		gb.pressed.connect(func() -> void:
			chart.mode = gm
			for oid in g_btns.keys():
				HUDArt.set_tab_active(g_btns[oid] as Button, oid == gm)
			chart.queue_redraw())
	graph.add_child(chart)


func _stats_kpi_row(items: Array) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	for it in items:
		var box := PanelContainer.new()
		box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var bsb := StyleBoxFlat.new()
		bsb.bg_color = Color(0.15, 0.13, 0.10, 0.95)
		bsb.border_color = Color(HUDStyle.GOLD_DIM, 0.65)
		bsb.set_border_width_all(1)
		bsb.set_corner_radius_all(4)
		bsb.set_content_margin_all(7)
		box.add_theme_stylebox_override("panel", bsb)
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", 2)
		box.add_child(vb)
		vb.add_child(HUDStyle.label(str(it[0]), 11, HUDStyle.TEXT_MUTED))
		vb.add_child(HUDStyle.label(str(it[1]), 14, HUDStyle.GOLD_BRIGHT, true))
		row.add_child(box)
	return row


func _go_main_menu() -> void:
	Engine.time_scale = 1.0
	get_tree().paused = false
	var net := RTSGame.net()
	if net != null:
		net.call("disconnect_session", false)
	RTSGame.reset_launch_config()
	get_tree().change_scene_to_file("res://scenes/menu/MainMenu.tscn")


func _restart_game() -> void:
	Engine.time_scale = 1.0
	get_tree().paused = false
	get_tree().reload_current_scene()


func _build_resource_bar() -> void:
	# Top-middle bar (scripts/ui/components/hud_resource_bar.gd): Food, Wood, Stone,
	# Gold (gathered) | Jade (special) | Population.
	_resource_bar = HUDResourceBar.new()
	_resource_bar.position = Vector2(126, 6)
	_root.add_child(_resource_bar)
	_resource_bar.bind(_res_mgr)


func _build_global_queue() -> void:
	_global_queue = HBoxContainer.new()
	_global_queue.position = Vector2(272, 58)
	_global_queue.add_theme_constant_override("separation", 6)
	_global_queue.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_global_queue)


func _build_top_right() -> void:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 6)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.anchor_left = 1.0
	h.anchor_right = 1.0
	h.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	h.offset_right = -10
	h.offset_top = 6
	_root.add_child(h)
	_top_right_box = h

	# Raid countdown pill (click to pan to Raider Camp / raiders).
	# Fixed width fits "Wave 99 · 59:59" and "Raid Active (99)" with zero per-second jitter.
	_raid_plate = HUDFrame.create(HUDFrame.Kind.LACQUER, Vector4(8, 5, 8, 5))
	_raid_plate.custom_minimum_size = Vector2(128, 32)
	_raid_plate.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_raid_plate.visible = false
	_raid_plate.tooltip_text = "Click to jump camera to Raid threat / Camp"
	_raid_plate.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			_jump_to_raid_threat())
	h.add_child(_raid_plate)
	_raid_label = HUDStyle.label("Wave 1", 12, HUDStyle.TEXT_BAD, true)
	_raid_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_raid_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_raid_plate.add_child(_raid_label)

	# Age counter (scripts/ui/components/hud_age_plate.gd): emblem I–V, name, pips, clock.
	_age_plate = HUDAgePlate.new()
	_age_plate.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(_age_plate)
	_age_plate.bind(_res_mgr)

	# Pause / speed / tech / stats / menu (scripts/ui/components/hud_action_plate.gd), same plate height.
	var actions := HUDActionPlate.new()
	actions.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(actions)
	var is_mp := _game != null and _game.is_multiplayer_match()
	_pause_btn = actions.add_action("icon_act_pause", "Pause (P)", true)
	_pause_btn.pressed.connect(func() -> void: _set_paused(_pause_btn.button_pressed))
	_pause_btn.visible = not is_mp
	for spd in [2, 3]:
		var b := actions.add_action("icon_act_speed%d" % spd, "Game speed ×%d" % spd, true)
		b.pressed.connect(func() -> void: _set_speed(spd if b.button_pressed else 1))
		b.visible = not is_mp
		_speed_btns[spd] = b
	for fast_spd in [4, 8]:
		var fb := actions.add_action("", "Fast-forward ×%d (AI Arena)" % fast_spd, true)
		var fl := HUDStyle.label("×%d" % fast_spd, 12, HUDStyle.GOLD_BRIGHT, true)
		fl.set_anchors_preset(Control.PRESET_FULL_RECT)
		fl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		fl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		fl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		fb.add_child(fl)
		var sp_val: int = int(fast_spd)
		fb.pressed.connect(func() -> void: _set_speed(sp_val if fb.button_pressed else 1))
		_speed_btns[sp_val] = fb
		_arena_btns.append(fb)
	actions.add_divider()
	if not RTSGame.is_campaign():
		_ai_btn = actions.add_action("", "AI Brain Inspector (F4)", true)
		var ai_lbl := HUDStyle.label("AI", 12, HUDStyle.JADE, true)
		ai_lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
		ai_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		ai_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		ai_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_ai_btn.add_child(ai_lbl)
		_ai_btn.pressed.connect(_toggle_ai_inspector)
		_arena_btns.append(_ai_btn)
	_tech_btn = actions.add_action("icon_act_tech", "Tech Tree (T)", true)
	_tech_btn.pressed.connect(_toggle_tech_tree)
	var stats_btn := actions.add_action("", "Match Statistics (F9)", false)
	var stats_g := HUDArt.vector_glyph("stats", 18)
	stats_g.set_anchors_preset(Control.PRESET_CENTER)
	stats_g.offset_left = -9
	stats_g.offset_top = -9
	stats_g.offset_right = 9
	stats_g.offset_bottom = 9
	stats_btn.add_child(stats_g)
	stats_btn.pressed.connect(_toggle_stats_screen)
	var gear := actions.add_action("icon_act_gear", "Menu (F10)")
	gear.pressed.connect(_open_settings)


func _build_event_feed() -> void:
	_event_feed = VBoxContainer.new()
	_event_feed.anchor_left = 1.0
	_event_feed.anchor_right = 1.0
	_event_feed.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_event_feed.offset_right = -12
	_event_feed.offset_top = 64
	_event_feed.add_theme_constant_override("separation", 5)
	_event_feed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_event_feed)


func _toggle_hotkeys() -> void:
	if _hotkeys_panel == null:
		_hotkeys_panel = _build_hotkeys_panel()
	_hotkeys_panel.visible = not _hotkeys_panel.visible


func _build_hotkeys_panel() -> Control:
	var frame := HUDFrame.create(HUDFrame.Kind.LACQUER, Vector4(22, 16, 22, 16))
	frame.set_anchors_preset(Control.PRESET_CENTER)
	frame.grow_horizontal = Control.GROW_DIRECTION_BOTH
	frame.grow_vertical = Control.GROW_DIRECTION_BOTH
	frame.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(frame)
	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	frame.add_child(outer)
	var head := HBoxContainer.new()
	outer.add_child(head)
	var title := HUDStyle.label("Hotkeys", 20, HUDStyle.GOLD_BRIGHT, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	head.add_child(HUDStyle.label("F2 or Esc to close", 12, HUDStyle.TEXT))
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 28)
	outer.add_child(cols)
	var col_boxes: Array = []
	for i in 3:
		var c := VBoxContainer.new()
		c.add_theme_constant_override("separation", 12)
		cols.add_child(c)
		col_boxes.append(c)
	for gi in HOTKEYS.size():
		var g: Array = HOTKEYS[gi]
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 3)
		(col_boxes[gi % 3] as VBoxContainer).add_child(box)
		box.add_child(HUDStyle.label(str(g[0]), 15, HUDStyle.GOLD_BRIGHT, true))
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 14)
		grid.add_theme_constant_override("v_separation", 2)
		box.add_child(grid)
		for row in g[1]:
			var k := HUDStyle.label(str(row[0]), 13, HUDStyle.GOLD_BRIGHT)
			k.custom_minimum_size = Vector2(170, 0)
			grid.add_child(k)
			grid.add_child(HUDStyle.label(str(row[1]), 13, HUDStyle.TEXT))
	frame.visible = false
	return frame


func _build_chat() -> void:
	var box := VBoxContainer.new()
	box.anchor_top = 1.0
	box.anchor_bottom = 1.0
	box.grow_vertical = Control.GROW_DIRECTION_BEGIN
	box.offset_left = 16
	box.offset_bottom = -230  # above the command bar
	box.custom_minimum_size = Vector2(420, 0)
	box.add_theme_constant_override("separation", 3)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(box)
	_chat_log = VBoxContainer.new()
	_chat_log.add_theme_constant_override("separation", 2)
	_chat_log.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(_chat_log)
	_chat_input = LineEdit.new()
	_chat_input.placeholder_text = "Say to all  (Enter send, Esc cancel)"
	_chat_input.max_length = 120
	_chat_input.custom_minimum_size = Vector2(420, 30)
	_chat_input.visible = false
	_chat_input.text_submitted.connect(_on_chat_submitted)
	_chat_input.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventKey and ev.pressed and (ev as InputEventKey).keycode == KEY_ESCAPE:
			_close_chat()
			_chat_input.accept_event())
	box.add_child(_chat_input)


func _open_chat() -> void:
	_chat_input.visible = true
	_chat_input.text = ""
	_chat_input.grab_focus()
	for c in _chat_log.get_children():  # show the recent history while typing
		(c as CanvasItem).modulate.a = 1.0


func _close_chat() -> void:
	_chat_input.release_focus()
	_chat_input.visible = false


func _on_chat_submitted(text: String) -> void:
	var net := RTSGame.net()
	if net != null:
		net.send_chat(text)
	_close_chat()


func _on_chat_received(text: String, col: Color, is_local: bool) -> void:
	var line := HUDStyle.label("", 14, HUDStyle.TEXT)
	line.text = ("You: " if is_local else "Opponent: ") + text
	line.add_theme_color_override("font_color", col.lightened(0.35))
	line.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	line.add_theme_constant_override("shadow_offset_x", 1)
	line.add_theme_constant_override("shadow_offset_y", 1)
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.custom_minimum_size = Vector2(420, 0)
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chat_log.add_child(line)
	while _chat_log.get_child_count() > CHAT_LINES:
		var old := _chat_log.get_child(0)
		_chat_log.remove_child(old)
		old.queue_free()
	var tw := line.create_tween()
	tw.tween_interval(CHAT_FADE_MS / 1000.0)
	tw.tween_property(line, "modulate:a", 0.0, 1.5)
	if not is_local:
		Sfx.ui("ui_click")


func _on_net_ping(pos: Vector3, kind: int) -> void:
	_game.place_ping(pos, kind, false)


func _on_ping_placed(pos: Vector3, kind: int, is_local: bool) -> void:
	var col := PingMarker.colour(kind as PingMarker.Kind)
	if _minimap != null:
		_minimap.add_ping(pos, col)
	_on_chat_received("[%s]" % PingMarker.text(kind as PingMarker.Kind), col.darkened(0.25), is_local)
	if not is_local:
		Sfx.ui("treasure")


func _build_banner_and_toast() -> void:
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.anchor_left = 0.5
	v.anchor_right = 0.5
	v.grow_horizontal = Control.GROW_DIRECTION_BOTH
	v.offset_top = 96
	v.add_theme_constant_override("separation", 6)
	_root.add_child(v)

	_banner = HUDFrame.create(HUDFrame.Kind.LACQUER, Vector4(18, 6, 18, 6))
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_banner.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_banner.visible = false
	v.add_child(_banner)
	_banner_label = HUDStyle.label("", 15, HUDStyle.TEXT)
	_banner.add_child(_banner_label)

	_toast = HUDFrame.create(HUDFrame.Kind.LACQUER, Vector4(18, 6, 18, 6))
	_toast.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_toast.visible = false
	v.add_child(_toast)
	_toast_label = HUDStyle.label("", 15, HUDStyle.TEXT_BAD, true)
	_toast.add_child(_toast_label)

	_dispatch_banner = HUDFrame.create(HUDFrame.Kind.LACQUER, Vector4(14, 8, 14, 8))
	_dispatch_banner.mouse_filter = Control.MOUSE_FILTER_STOP
	_dispatch_banner.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_dispatch_banner.visible = false
	v.add_child(_dispatch_banner)
	var db_row := HBoxContainer.new()
	db_row.add_theme_constant_override("separation", 10)
	_dispatch_banner.add_child(db_row)
	var db_col := VBoxContainer.new()
	db_col.add_theme_constant_override("separation", 2)
	db_row.add_child(db_col)
	_dispatch_speaker = HUDStyle.label("", 12, HUDStyle.GOLD_BRIGHT, true)
	db_col.add_child(_dispatch_speaker)
	_dispatch_text = HUDStyle.label("", 14, HUDStyle.TEXT)
	_dispatch_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dispatch_text.custom_minimum_size = Vector2(440, 0)
	db_col.add_child(_dispatch_text)
	_dispatch_focus_btn = Button.new()
	_dispatch_focus_btn.text = "Focus"
	_dispatch_focus_btn.focus_mode = Control.FOCUS_NONE
	_dispatch_focus_btn.custom_minimum_size = Vector2(64, 28)
	_dispatch_focus_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_dispatch_focus_btn.pressed.connect(func() -> void:
		var fp: Variant = _dispatch_active.get("pos", null)
		if fp is Vector3 and _camera_rig != null:
			var p: Vector3 = fp
			_camera_rig.jump_to(Vector2(p.x, p.z)))
	db_row.add_child(_dispatch_focus_btn)
	var db_close := Button.new()
	db_close.icon = load("res://assets/ui/hud/icon_close.svg") as Texture2D
	db_close.expand_icon = true
	db_close.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	db_close.focus_mode = Control.FOCUS_NONE
	db_close.custom_minimum_size = Vector2(28, 28)
	db_close.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	db_close.pressed.connect(func() -> void:
		_dispatch_active = {}
		_dispatch_ttl = 0.0
		_dispatch_banner.visible = false
		_show_next_dispatch())
	db_row.add_child(db_close)


func queue_campaign_dispatch(speaker: String, text: String, focus_pos: Variant = null) -> void:
	_push_event("%s: %s" % [speaker, text], "info", focus_pos)
	_dispatch_queue.append({"speaker": speaker, "text": text, "pos": focus_pos})
	if _dispatch_active.is_empty():
		_show_next_dispatch()


func _show_next_dispatch() -> void:
	if _dispatch_queue.is_empty() or _dispatch_banner == null:
		_dispatch_active = {}
		if _dispatch_banner != null:
			_dispatch_banner.visible = false
		return
	_dispatch_active = _dispatch_queue.pop_front()
	_dispatch_ttl = 7.5
	_dispatch_speaker.text = str(_dispatch_active.get("speaker", "Dispatch")).to_upper()
	_dispatch_text.text = str(_dispatch_active.get("text", ""))
	_dispatch_focus_btn.visible = _dispatch_active.get("pos", null) is Vector3
	_dispatch_banner.visible = true


func _tick_dispatch_banner(rt_dt: float) -> void:
	if _dispatch_active.is_empty() or rt_dt <= 0.0:
		return
	_dispatch_ttl -= rt_dt
	if _dispatch_ttl <= 0.0:
		_dispatch_active = {}
		if _dispatch_banner != null:
			_dispatch_banner.visible = false
		_show_next_dispatch()


func _build_minimap() -> void:
	# Diamond minimap (scripts/ui/components/hud_minimap.gd).
	_minimap = HUDMinimap.new()
	_minimap.anchor_top = 1.0
	_minimap.anchor_bottom = 1.0
	_minimap.offset_left = 8
	_minimap.offset_right = 8 + HUDMinimap.FRAME_PX
	_minimap.offset_top = -8 - HUDMinimap.FRAME_PX
	_minimap.offset_bottom = -8
	_root.add_child(_minimap)
	_minimap.bind(_game, _camera_rig)


func _build_command_column() -> void:
	# Compact command column beside the minimap (scripts/ui/components/hud_command_column.gd).
	_command_column = HUDCommandColumn.new()
	_command_column.anchor_top = 1.0
	_command_column.anchor_bottom = 1.0
	_command_column.offset_left = 252
	_command_column.offset_top = -8 - 270
	_command_column.offset_bottom = -8
	_root.add_child(_command_column)
	_command_column.add_command("icon_cmd_home", "Town Center (H)", _go_home, "H")
	_command_column.add_command("icon_cmd_objectives", "Objectives (O)", func() -> void:
		_objectives_frame.visible = not _objectives_frame.visible, "O")
	_idle_vil_btn = _command_column.add_command("icon_cmd_idle", "Next idle Villager (.)", _next_idle_villager, ".")
	_bell_btn = _command_column.add_command("icon_cmd_bell", "Ring the bell (B): Villagers take shelter in the Town Center", _ring_bell, "B")
	_return_btn = _command_column.add_command("icon_cmd_return", "Return to work (B): Villagers come out to where they stood", _ring_bell, "B")
	_return_btn.visible = false
	_auto_repair_btn = _command_column.add_command("icon_cmd_repair",
		"Auto-Repair (M): Automatically repair idle damaged TC & Defenses (and enabled buildings) 4s after combat",
		_toggle_auto_repair, "M")
	_refresh_auto_repair_btn()


func _build_control_groups_bar() -> void:
	_cg_bar = HBoxContainer.new()
	_cg_bar.anchor_top = 1.0
	_cg_bar.anchor_bottom = 1.0
	_cg_bar.offset_left = 318
	_cg_bar.offset_top = -8 - BOTTOM_PANEL_H - 28
	_cg_bar.offset_bottom = -8 - BOTTOM_PANEL_H - 2
	_cg_bar.add_theme_constant_override("separation", 6)
	_cg_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_cg_bar)


func _build_center_panel() -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", HUDArt.panel(Vector4(12, 8, 12, 8)))
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.anchor_top = 1.0
	panel.anchor_bottom = 1.0
	panel.anchor_right = 1.0
	panel.offset_left = 314
	panel.offset_right = -346
	panel.offset_top = -8 - BOTTOM_PANEL_H
	panel.offset_bottom = -8
	_root.add_child(panel)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	panel.add_child(v)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 10)
	v.add_child(header)
	_center_title = HUDStyle.label("Build Menu", 17, HUDStyle.TEXT, true)
	header.add_child(_center_title)
	# Subtitle sits on the title row so every mode leaves the same height for the cards.
	_sub_label = HUDStyle.label("", 12, HUDStyle.TEXT_MUTED)
	_sub_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sub_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_sub_label.clip_text = true
	header.add_child(_sub_label)
	_center_hp = HBoxContainer.new()
	_center_hp.add_theme_constant_override("separation", 8)
	header.add_child(_center_hp)
	_center_hp_bar = _Bar.new()
	_center_hp_bar.custom_minimum_size = Vector2(140, 8)
	_center_hp_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_center_hp.add_child(_center_hp_bar)
	_center_hp_label = HUDStyle.label("", 12, HUDStyle.TEXT_MUTED)
	_center_hp.add_child(_center_hp_label)

	_tabs_row = HBoxContainer.new()
	_tabs_row.add_theme_constant_override("separation", 6)
	v.add_child(_tabs_row)

	_center_rule = HUDArt.rule()
	_center_rule.custom_minimum_size = Vector2(0, 8)
	v.add_child(_center_rule)

	# Selected building: Valley Command info + QWER command grid (scripts/ui/components/hud_building_panel.gd).
	_bpanel = HUDBuildingPanel.new()
	_bpanel.visible = false
	v.add_child(_bpanel)
	_bpanel.bind(_game, _res_mgr, _thumbs)
	_bpanel.toast.connect(_show_toast)
	_bpanel.move_requested.connect(func(b: RTSBuilding) -> void:
		if _placement == null:
			return
		var err := _placement.start_move(b)
		if err.is_empty():
			_show_toast("Click a new spot for the %s  ·  R to turn  ·  right-click to keep it" % b.data.display_name, true, 3500)
		else:
			_show_toast(err))
	_bpanel.command_hovered.connect(func(cmd: String) -> void:
		if cmd.is_empty():
			_hover_detail = false
			_show_default_detail()
		else:
			_hover_detail = true
			_show_command_detail(cmd))

	var area := Control.new()
	_cards_area = area
	area.size_flags_vertical = Control.SIZE_EXPAND_FILL
	area.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(area)

	var content_row := HBoxContainer.new()
	content_row.add_theme_constant_override("separation", 10)
	content_row.set_anchors_preset(Control.PRESET_FULL_RECT)
	content_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	area.add_child(content_row)

	_cards = HBoxContainer.new()
	_cards.add_theme_constant_override("separation", 8)
	_cards.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_cards.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content_row.add_child(_cards)

	_army_sep = ColorRect.new()
	_army_sep.color = Color(HUDStyle.GOLD_DIM, 0.55)
	_army_sep.custom_minimum_size = Vector2(1, 0)
	_army_sep.visible = false
	_army_sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	content_row.add_child(_army_sep)

	_army_grid = GridContainer.new()
	_army_grid.columns = 4
	_army_grid.add_theme_constant_override("h_separation", 4)
	_army_grid.add_theme_constant_override("v_separation", 4)
	_army_grid.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_army_grid.visible = false
	content_row.add_child(_army_grid)

	_placeholder = HUDStyle.label("", 13, HUDStyle.TEXT_MUTED)
	_placeholder.set_anchors_preset(Control.PRESET_FULL_RECT)
	_placeholder.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_placeholder.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_placeholder.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	area.add_child(_placeholder)


func _build_detail_card() -> void:
	# Parchment detail card (scripts/ui/components/hud_detail_card.gd).
	_detail_card = HUDDetailCard.new()
	_detail_card.anchor_left = 1.0
	_detail_card.anchor_right = 1.0
	_detail_card.anchor_top = 1.0
	_detail_card.anchor_bottom = 1.0
	_detail_card.offset_left = -338
	_detail_card.offset_right = -64
	_detail_card.offset_top = -8 - BOTTOM_PANEL_H
	_detail_card.offset_bottom = -8
	_root.add_child(_detail_card)


func _build_dynastic_seal() -> void:
	# Imperial Seal Banner (秦) flanking the bottom-right dock (Valley Command concept).
	_seal_frame = HUDFrame.create(HUDFrame.Kind.LACQUER, Vector4(4, 6, 4, 6))
	var seal_bg := StyleBoxFlat.new()
	seal_bg.bg_color = _game.local_color() if _game != null else RTSGame.team_color(TeamColors.local_team)
	seal_bg.border_color = HUDStyle.GOLD_BRIGHT
	seal_bg.set_border_width_all(2)
	seal_bg.set_corner_radius_all(3)
	seal_bg.set_content_margin_all(4)
	_seal_frame.add_theme_stylebox_override("panel", seal_bg)
	_seal_frame.anchor_left = 1.0
	_seal_frame.anchor_right = 1.0
	_seal_frame.anchor_top = 1.0
	_seal_frame.anchor_bottom = 1.0
	_seal_frame.offset_left = -58
	_seal_frame.offset_right = -8
	_seal_frame.offset_top = -8 - BOTTOM_PANEL_H
	_seal_frame.offset_bottom = -8
	_seal_frame.tooltip_text = "Imperial Seal — Click or press F9 to view Match Statistics"
	_seal_frame.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_seal_frame.gui_input.connect(func(ev: InputEvent) -> void:
		if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			_toggle_stats_screen())
	_seal_frame.mouse_entered.connect(func() -> void:
		_hover_detail = true
		_show_dynasty_seal_detail())
	_seal_frame.mouse_exited.connect(_on_card_exit)
	_root.add_child(_seal_frame)

	var banner := _DynasticBanner.new()
	banner.set_anchors_preset(Control.PRESET_FULL_RECT)
	_seal_frame.add_child(banner)


func _build_settings_menu() -> void:
	_settings_menu = PopupMenu.new()
	var camp_mode := RTSGame.is_campaign()
	var is_mp := _game != null and _game.is_multiplayer_match()
	var allow_dev := ((not camp_mode) or (_game != null and _game.map_data != null and _game.map_data.dev_tools)) and not is_mp
	_settings_menu.add_item("Resume", 0)
	if camp_mode:
		_settings_menu.add_item("Mission Briefing", 7)
	_settings_menu.add_item("Match Statistics (F9)", 6)
	if not is_mp:
		_settings_menu.add_item("Restart Mission" if camp_mode else "Restart Skirmish", 1)
	_settings_menu.add_check_item("Edge Scrolling", 9)
	_settings_menu.set_item_checked(_settings_menu.get_item_index(9), _camera_rig == null or _camera_rig.edge_scroll)
	_settings_menu.add_item("Camera…", 13)
	_settings_menu.add_item("Sound Volume…", 12)
	if allow_dev:
		_settings_menu.add_separator()
		_settings_menu.add_check_item("Reveal Map", 4)
		if _game != null and _game.fog != null and _game.fog.revealed:
			_settings_menu.set_item_checked(_settings_menu.get_item_index(4), true)
		_settings_menu.add_item("Spawn Raid Now", 5)
		if not camp_mode:
			_settings_menu.add_check_item("Player AI Auto-Play", 10)
			_settings_menu.set_item_checked(_settings_menu.get_item_index(10), RTSGame.player_ai_enabled)
			_settings_menu.add_item("AI Brain Inspector (F4)", 11)
	_settings_menu.add_separator()
	if camp_mode:
		_settings_menu.add_item("Back to Campaign", 8)
	_settings_menu.add_item("Main Menu", 3)
	_settings_menu.add_item("Quit to Desktop", 2)
	_settings_menu.id_pressed.connect(func(id: int) -> void:
		match id:
			12:
				_open_volume_dialog()
			13:
				_open_camera_dialog()
			9:
				if _camera_rig != null:
					_camera_rig.edge_scroll = not _camera_rig.edge_scroll
					_camera_rig.save_settings()
					_settings_menu.set_item_checked(_settings_menu.get_item_index(9), _camera_rig.edge_scroll)
				_set_paused(false)
			0:
				_set_paused(false)
			7:
				_open_mission_briefing()
			6:
				_open_stats_screen()
			1:
				_restart_game()
			2:
				get_tree().quit()
			4:
				if _game != null and _game.fog != null:
					_game.fog.revealed = not _game.fog.revealed
					_settings_menu.set_item_checked(_settings_menu.get_item_index(4), _game.fog.revealed)
					if _ai_panel != null and _ai_panel.visible:
						_refresh_ai_inspector()
				_set_paused(false)
			5:
				if _game != null and _game.raids != null:
					_game.raids.spawn_wave_now()
				_set_paused(false)
			10:
				_toggle_player_ai_runtime()
				_set_paused(false)
			11:
				_set_paused(false)
				_toggle_ai_inspector()
			8:
				_go_back_to_campaign()
			3:
				_go_main_menu()
	)
	_root.add_child(_settings_menu)


## Master / Effects / Voices sliders (Sfx.make_controls), opened from the F10 menu. The game
## stays paused while it is open, same as the menu itself.
func _open_volume_dialog() -> void:
	var dlg := AcceptDialog.new()
	dlg.title = "Sound Volume"
	dlg.ok_button_text = "Close"
	dlg.process_mode = Node.PROCESS_MODE_ALWAYS
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_left", 8)
	m.add_theme_constant_override("margin_right", 8)
	m.add_child(Sfx.make_controls())
	dlg.add_child(m)
	var close_dlg := func() -> void:
		dlg.queue_free()
		_set_paused(false)
	dlg.close_requested.connect(close_dlg)
	dlg.confirmed.connect(close_dlg)
	_root.add_child(dlg)
	dlg.popup_centered(Vector2i(420, 230))


## Camera options (saved to RTSCamera.CFG_PATH) and the full camera controls list.
func _open_camera_dialog() -> void:
	if _camera_rig == null:
		return
	var rig := _camera_rig
	var dlg := AcceptDialog.new()
	dlg.title = "Camera"
	dlg.ok_button_text = "Close"
	dlg.process_mode = Node.PROCESS_MODE_ALWAYS
	var m := MarginContainer.new()
	for side in ["left", "right"]:
		m.add_theme_constant_override("margin_" + side, 8)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	m.add_child(box)
	var edge := CheckBox.new()
	edge.text = "Edge scrolling"
	edge.button_pressed = rig.edge_scroll
	edge.toggled.connect(func(on: bool) -> void:
		rig.edge_scroll = on
		rig.save_settings()
		_settings_menu.set_item_checked(_settings_menu.get_item_index(9), on))
	box.add_child(edge)
	var inv := CheckBox.new()
	inv.text = "Invert middle-drag (move the view, not the map)"
	inv.button_pressed = rig.invert_drag
	inv.toggled.connect(func(on: bool) -> void:
		rig.invert_drag = on
		rig.save_settings())
	box.add_child(inv)
	for spec in [["Pan speed", 0.25, 3.0, 0.05, "pan_speed_mult", "%.2f×"], ["Rotate step (Page Up / Down)", 5.0, 90.0, 5.0, "rotate_step_deg", "%d°"]]:
		var row := HBoxContainer.new()
		var lbl := Label.new()
		lbl.text = str(spec[0])
		lbl.custom_minimum_size = Vector2(190, 0)
		row.add_child(lbl)
		var sl := HSlider.new()
		sl.min_value = float(spec[1])
		sl.max_value = float(spec[2])
		sl.step = float(spec[3])
		sl.value = float(rig.get(str(spec[4])))
		sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sl.custom_minimum_size = Vector2(140, 0)
		row.add_child(sl)
		var val := Label.new()
		val.custom_minimum_size = Vector2(48, 0)
		var fmt := str(spec[5])
		val.text = fmt % (int(sl.value) if fmt.contains("%d") else sl.value)
		row.add_child(val)
		var prop := str(spec[4])
		sl.value_changed.connect(func(v: float) -> void:
			rig.set(prop, v)
			val.text = fmt % (int(v) if fmt.contains("%d") else v)
			rig.save_settings())
		box.add_child(row)
	var reset := Button.new()
	reset.text = "Reset view (Backspace)"
	reset.pressed.connect(rig.reset_view)
	box.add_child(reset)
	var help := Label.new()
	help.text = "Arrow keys / screen edge — pan\nMiddle-drag — drag the map  ·  middle-click — reset view\nTrackpad: two-finger drag — pan  ·  pinch — zoom\nWheel — zoom toward the cursor\nRight-drag (or Alt + middle-drag) — turn (sideways) and tilt (up/down); a right click still gives orders\nAlt + wheel, Page Up / Page Down — rotate\nBackspace — reset rotation and tilt"
	help.add_theme_color_override("font_color", HUDStyle.TEXT)
	box.add_child(help)
	dlg.add_child(m)
	var close_dlg := func() -> void:
		dlg.queue_free()
		_set_paused(false)
	dlg.close_requested.connect(close_dlg)
	dlg.confirmed.connect(close_dlg)
	_root.add_child(dlg)
	dlg.popup_centered(Vector2i(520, 360))


# --------------------------------------------------------------- helpers ----

func _vsep() -> Control:
	var c := ColorRect.new()
	c.color = Color(HUDStyle.GOLD_DIM, 0.8)
	c.custom_minimum_size = Vector2(1, 30)
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _ignore_mouse(n: Node) -> void:
	for c in n.get_children():
		if c is Control:
			(c as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
		_ignore_mouse(c)


func _cost_row(cost: Dictionary, px: int, dark: bool) -> HBoxContainer:
	return HUDArt.cost_row(cost, _res_mgr, px, dark)


func _missing_text(cost: Dictionary) -> String:
	if _res_mgr == null:
		return ""
	for k in cost.keys():
		var lack := int(cost[k]) - _res_mgr.get_amount(str(k))
		if lack > 0:
			return "Need %d more %s" % [lack, str(k).capitalize()]
	return ""


func _show_toast(text: String, good: bool = false, ms: int = 2200) -> void:
	_toast_label.text = text
	_toast_label.add_theme_color_override("font_color", HUDStyle.GOLD_BRIGHT if good else HUDStyle.TEXT_BAD)
	_toast.visible = true
	_toast_until = Time.get_ticks_msec() + ms


func _count_buildings(id: String) -> int:
	if _game == null:
		return 0
	var n := 0
	for b in _game.local_buildings():
		if b.data.id == id:
			n += 1
	return n


func _count_units(kind: String) -> int:
	return _count_units_for(kind, _game.local_team_id() if _game != null else TeamColors.PLAYER)


func _count_units_for(kind: String, p_team: int = TeamColors.PLAYER) -> int:
	if _game == null:
		return 0
	var n := 0
	for u in _game.units_for(p_team):
		if is_instance_valid(u) and not u.dead and u.unit_type == kind:
			n += 1
	return n


# --------------------------------------------------------------- refresh ----

func _refresh_resources() -> void:
	if _res_mgr == null:
		return
	# Card colouring depends on affordability; only rebuild when that flips so
	# hover state is not reset on every gather tick.
	var sig := _afford_signature()
	if sig != _last_afford_sig:
		_last_afford_sig = sig
		_rebuild_center()
		if not _hover_detail:
			_show_default_detail()


func _refresh_live_telemetry() -> void:
	if _game == null:
		return
	var wb := _game.worker_breakdown()
	if _resource_bar != null:
		_resource_bar.set_worker_counts(wb)
	if _command_column != null and _idle_vil_btn != null:
		_command_column.set_badge(_idle_vil_btn, int(wb.get("idle", 0)), true)
	_refresh_auto_repair_btn()
	_refresh_raid_plate()
	_refresh_control_groups_bar()
	_refresh_general_stats()


var _raid_vis_last: int = -1


func _refresh_raid_plate() -> void:
	_refresh_raid_plate_inner()
	var v := int(_raid_plate != null and _raid_plate.visible)
	if v != _raid_vis_last:
		_raid_vis_last = v
		_fit_top_bar.call_deferred()


func _refresh_raid_plate_inner() -> void:
	if _raid_plate == null or _game == null or _game.raids == null:
		return
	var rd := _game.raids
	var ft := _game.remote_team_id()
	if RTSGame.is_campaign():
		var arch := str(RTSGame.launch_config.get("archetype", ""))
		if arch == "timed_defense":
			_raid_plate.visible = true
			var goal := 360.0
			if _game.objectives != null:
				for d in _game.objectives.active():
					if str(d.get("type", "")) == "survive_time":
						goal = float(d.get("goal", 360))
						break
			var rem := maxi(0, ceili(goal - _game.match_elapsed))
			var foes := 0
			for e in _game.foe_units_for_local():
				if is_instance_valid(e) and not e.dead:
					foes += 1
			_raid_label.text = "Hold · %02d:%02d (%d foes)" % [rem / 60, rem % 60, foes] if foes > 0 else "Hold · %02d:%02d" % [rem / 60, rem % 60]
			_raid_label.add_theme_color_override("font_color", HUDStyle.TEXT_BAD if foes > 0 else HUDStyle.GOLD_BRIGHT)
			return
		elif arch == "jade_race":
			_raid_plate.visible = true
			var goal := 250
			if _game.objectives != null:
				for d in _game.objectives.active():
					if str(d.get("type", "")) == "jade_collected":
						goal = int(d.get("goal", 250))
						break
			var p_jade := int(_res_mgr.gathered_total.get("jade", 0)) if _res_mgr != null else 0
			var erm := _game.res_mgr_for(ft)
			var e_jade := int(erm.gathered_total.get("jade", 0)) if erm != null else 0
			_raid_label.text = "Jade %d/%d · Rival %d" % [p_jade, goal, e_jade]
			_raid_label.add_theme_color_override("font_color", HUDStyle.TEXT_BAD if e_jade > p_jade else HUDStyle.JADE)
			return
	var foe_ai := _game.commander_for(ft)
	if foe_ai != null:
		if bool(foe_ai.defeated) or (rd.over and _game.local_team_id() == TeamColors.PLAYER):
			_raid_plate.visible = false
			return
		_raid_plate.visible = true
		var atk := int(foe_ai.active_attacking_count()) if foe_ai.has_method("active_attacking_count") else 0
		if atk > 0:
			_raid_label.text = "Enemy Attack (%d)" % atk
			_raid_label.add_theme_color_override("font_color", HUDStyle.TEXT_BAD)
		else:
			var erm := _game.res_mgr_for(ft)
			var eage := clampi(erm.current_age if erm != null else 1, 1, 5)
			_raid_label.text = "Enemy · Age %s" % ["I", "II", "III", "IV", "V"][eage - 1]
			_raid_label.add_theme_color_override("font_color", HUDStyle.GOLD_BRIGHT)
		return
	if _game.is_side2_human():
		if _game.remaining_stronghold_buildings_for(ft) == 0:
			_raid_plate.visible = false
			return
		var orm := _game.res_mgr_for(ft)
		var oage := clampi(orm.current_age if orm != null else 1, 1, 5)
		var age_roman: String = ["I", "II", "III", "IV", "V"][oage - 1]
		_raid_plate.visible = true
		if _game.is_multiplayer_match():
			var net := RTSGame.net()
			var ping := int(net.get("ping_ms")) if net != null else -1
			if ping >= 0:
				_raid_label.text = "Opponent · Age %s · %dms" % [age_roman, ping]
				var col := HUDStyle.TEXT_BAD if ping >= 200 else (Color(0.95, 0.72, 0.25) if ping >= 100 else HUDStyle.GOLD_BRIGHT)
				_raid_label.add_theme_color_override("font_color", col)
			else:
				_raid_label.text = "Opponent · Age %s" % age_roman
				_raid_label.add_theme_color_override("font_color", HUDStyle.GOLD_BRIGHT)
		else:
			_raid_label.text = "Opponent · Age %s" % age_roman
			_raid_label.add_theme_color_override("font_color", HUDStyle.GOLD_BRIGHT)
		return
	if rd.camp_cell.x < 0:
		_raid_plate.visible = false
		return
	_raid_plate.visible = true
	if rd.over:
		_raid_plate.visible = false  # cleared: nothing to report, keep the strip lean
		return
	var foes := 0
	for e in _game.foe_units_for_local():
		if is_instance_valid(e) and not e.dead:
			foes += 1
	if foes > 0:
		_raid_label.text = "Raid Active (%d)" % foes
		_raid_label.add_theme_color_override("font_color", HUDStyle.TEXT_BAD)
	else:
		var rem := maxi(0, int(ceil(rd._next_wave - rd._t)))
		_raid_label.text = "Wave %d · %02d:%02d" % [rd.wave + 1, rem / 60, rem % 60]
		_raid_label.add_theme_color_override("font_color", HUDStyle.GOLD_BRIGHT if rem > 30 else HUDStyle.TEXT_BAD)


func _jump_to_raid_threat() -> void:
	if _game == null or _camera_rig == null:
		return
	for e in _game.foe_units_for_local():
		if is_instance_valid(e) and not e.dead and e.visible:
			_camera_rig.jump_to(Vector2(e.global_position.x, e.global_position.z))
			return
	for eb in _game.foe_buildings_for_local():
		if is_instance_valid(eb) and eb.visible:
			_camera_rig.jump_to(Vector2(eb.global_position.x, eb.global_position.z))
			return
	if _game.raids != null and _game.raids.camp != null and is_instance_valid(_game.raids.camp):
		var cp := _game.raids.camp.global_position
		_camera_rig.jump_to(Vector2(cp.x, cp.z))
		return
	_show_toast("No active enemy location spotted yet")


var _gq_entries: Array[Dictionary] = []


func _refresh_global_queue() -> void:
	if _global_queue == null or _game == null:
		return
	var jobs: Array[Dictionary] = []
	for b in _game.local_buildings():
		if b.constructing:
			jobs.append({"building": b, "kind": "construct", "title": "%s" % b.data.display_name, "prog": b.build_progress, "remain": 0})
		else:
			var j := b.current_job()
			if not j.is_empty():
				var remain := maxi(0, int(ceil(maxf(0.0, float(j["time"]) - float(j["elapsed"])))))
				jobs.append({"building": b, "kind": str(j["type"]), "job": j, "title": _short_job_name(b, j), "prog": b.progress(), "remain": remain})
		if jobs.size() >= 6:
			break
	var idle_mil := _game.idle_military_units().size()
	var sig := "%d" % idle_mil
	for entry in jobs:
		var b := entry["building"] as RTSBuilding
		sig += "|%d:%s:%s" % [b.get_instance_id(), entry["kind"], entry["title"]]
	if sig != _last_queue_sig:
		_last_queue_sig = sig
		_rebuild_global_queue(jobs, idle_mil)
	else:
		for i in range(mini(jobs.size(), _gq_entries.size())):
			var e: Dictionary = _gq_entries[i]
			var prog := float(jobs[i]["prog"])
			(e["bar"] as ProgressBar).value = prog
			var rem := int(jobs[i]["remain"])
			var tlabel: String = "%s %d%%" % [jobs[i]["title"], int(prog * 100.0)] if str(jobs[i]["kind"]) == "construct" else "%s %ds" % [jobs[i]["title"], rem]
			(e["lbl"] as Label).text = tlabel


func _short_job_name(b: RTSBuilding, j: Dictionary) -> String:
	match str(j["type"]):
		"train": return "%s" % str(GameData.unit(str(j["id"])).get("name", j["id"]))
		"research": return "%s" % str(GameData.tech(str(j["id"])).get("name", j["id"]))
		"upgrade": return "%s Lv%s" % [b.data.id, str(j["id"])]
		"repair": return "Repair %s" % b.data.id
	return b.data.display_name


func _rebuild_global_queue(jobs: Array[Dictionary], idle_mil: int) -> void:
	for c in _global_queue.get_children():
		c.queue_free()
	_gq_entries.clear()
	for entry in jobs:
		var b := entry["building"] as RTSBuilding
		var pill := PanelContainer.new()
		pill.custom_minimum_size = Vector2(126, 30)
		var ps := StyleBoxFlat.new()
		ps.bg_color = Color(0.08, 0.07, 0.055, 0.92)
		ps.border_color = HUDStyle.JADE if str(entry["kind"]) == "research" else HUDStyle.GOLD_DIM
		ps.set_border_width_all(1)
		ps.set_corner_radius_all(4)
		ps.content_margin_left = 5
		ps.content_margin_right = 6
		ps.content_margin_top = 3
		ps.content_margin_bottom = 3
		pill.add_theme_stylebox_override("panel", ps)
		pill.tooltip_text = "Left-click: jump to %s  ·  Right-click: cancel" % b.data.display_name
		pill.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var b_ref := b
		var is_const: bool = (str(entry["kind"]) == "construct")
		pill.gui_input.connect(func(ev: InputEvent) -> void:
			if ev is InputEventMouseButton and ev.pressed:
				if not is_instance_valid(b_ref) or b_ref.demolishing:
					return
				if ev.button_index == MOUSE_BUTTON_LEFT:
					_game.select_building(b_ref)
					if _camera_rig != null:
						_camera_rig.jump_to(Vector2(b_ref.global_position.x, b_ref.global_position.z))
				elif ev.button_index == MOUSE_BUTTON_RIGHT and not is_const:
					_game.cmd_cancel_job(b_ref, 0))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 5)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pill.add_child(row)
		var icon_ctrl := _global_job_icon(entry)
		row.add_child(icon_ctrl)
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", 2)
		vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(vb)
		var lbl := HUDStyle.label(str(entry["title"]), 10, HUDStyle.TEXT, true)
		lbl.clip_text = true
		vb.add_child(lbl)
		var bar := ProgressBar.new()
		bar.min_value = 0.0
		bar.max_value = 1.0
		bar.value = float(entry["prog"])
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(78, 4)
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(0.05, 0.04, 0.03)
		var fg := StyleBoxFlat.new()
		fg.bg_color = HUDStyle.JADE if str(entry["kind"]) == "research" else (HUDStyle.GOLD_BRIGHT if is_const else Color(0.28, 0.60, 0.95))
		bar.add_theme_stylebox_override("background", bg)
		bar.add_theme_stylebox_override("fill", fg)
		vb.add_child(bar)
		_global_queue.add_child(pill)
		_gq_entries.append({"bar": bar, "lbl": lbl})

	if idle_mil > 0:
		var mb := Button.new()
		mb.text = str(idle_mil)
		mb.icon = HUDArt.tex("icon_unit_infantry")
		mb.add_theme_constant_override("icon_max_width", 18)
		mb.focus_mode = Control.FOCUS_NONE
		mb.custom_minimum_size = Vector2(0, 28)
		mb.tooltip_text = "%d idle soldier%s — click or press , to cycle" % [idle_mil, "" if idle_mil == 1 else "s"]
		var msb := StyleBoxFlat.new()
		msb.bg_color = Color(0.32, 0.09, 0.08, 0.94)
		msb.border_color = HUDStyle.TEXT_BAD
		msb.set_border_width_all(1)
		msb.set_corner_radius_all(4)
		msb.content_margin_left = 8
		msb.content_margin_right = 8
		mb.add_theme_stylebox_override("normal", msb)
		var msb_hov := msb.duplicate() as StyleBoxFlat
		msb_hov.bg_color = Color(0.42, 0.12, 0.10, 0.98)
		msb_hov.border_color = HUDStyle.GOLD_BRIGHT
		mb.add_theme_stylebox_override("hover", msb_hov)
		mb.add_theme_stylebox_override("pressed", msb_hov)
		mb.add_theme_font_size_override("font_size", 13)
		mb.add_theme_color_override("font_color", Color(1.0, 0.88, 0.85))
		mb.pressed.connect(_next_idle_military)
		_global_queue.add_child(mb)


func _global_job_icon(entry: Dictionary) -> Control:
	if str(entry["kind"]) == "construct":
		return HUDArt.icon("icon_cmd_repair", 20)
	var j: Dictionary = entry.get("job", {})
	match str(j.get("type", "")):
		"train":
			return HUDArt.icon(HUDArt.glyph_svg(str(j.get("id", "villager"))), 20)
		"research":
			var tex := GameData.research_icon(str(j.get("id", "")))
			if tex != null:
				var tr := TextureRect.new()
				tr.texture = tex
				tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
				tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
				tr.custom_minimum_size = Vector2(20, 20)
				tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
				return tr
			return HUDArt.icon("icon_cmd_research", 20)
		"upgrade":
			return HUDArt.icon("icon_cmd_upgrade", 20)
	return HUDArt.icon("icon_cmd_repair", 20)


# --------------------------------------------------------------- Wuxia skills ----

func _tick_wuxia(delta: float) -> void:
	for i in range(_wuxia_cds.size()):
		if _wuxia_cds[i] > 0.0:
			_wuxia_cds[i] = maxf(0.0, _wuxia_cds[i] - delta)
			if i < _wuxia_cd_lbls.size():
				_wuxia_cd_lbls[i].visible = _wuxia_cds[i] > 0.05
				_wuxia_cd_lbls[i].text = "%d" % int(ceil(_wuxia_cds[i]))
		elif i < _wuxia_cd_lbls.size():
			_wuxia_cd_lbls[i].visible = false
		if i < _wuxia_btns.size() and i < WUXIA_SKILLS.size():
			var cost := int(WUXIA_SKILLS[i]["cost"])
			var can := _wuxia_cds[i] <= 0.0 and _res_mgr != null and _res_mgr.jade >= cost
			_wuxia_btns[i].modulate = Color(1, 1, 1) if can else Color(0.55, 0.55, 0.55)
	if _mandate_left > 0.0:
		_mandate_left = maxf(0.0, _mandate_left - delta)
		_mandate_pulse += delta
		if _mandate_pulse >= 5.0:
			_mandate_pulse -= 5.0
			if _res_mgr != null:
				_res_mgr.add_resource("food", 20)
				_res_mgr.add_resource("wood", 20)


func _refresh_general_stats() -> void:
	var sum_hp := 0.0
	var sum_max := 0.0
	for u in _game.local_units():
		if is_instance_valid(u) and not u.dead:
			sum_hp += float(u.hp)
			sum_max += float(maxi(u.max_hp, 1))
	_general_hp_ratio = clampf(sum_hp / sum_max, 0.0, 1.0) if sum_max > 0.0 else 1.0
	var jade_amt := _res_mgr.jade if _res_mgr != null else 0
	_general_qi_ratio = clampf(float(jade_amt) / 50.0, 0.1, 1.0)
	if _general_qi_lbl != null:
		_general_qi_lbl.text = "%d Jade" % jade_amt
	if _general_portrait != null:
		_general_portrait.hp_ratio = _general_hp_ratio
		_general_portrait.qi_ratio = _general_qi_ratio


func _focus_general() -> void:
	if _game == null:
		return
	var mil: Array[RTSUnit] = []
	var lt := _game.local_team_id()
	for u in _game.local_units():
		if is_instance_valid(u) and not u.dead and u.team == lt and u.is_military():
			mil.append(u)
	if not mil.is_empty():
		_game.select_units(mil)
		_center_on_selection()
	else:
		_go_home()
	_show_general_detail()


func _cast_wuxia_skill(idx: int) -> void:
	if idx < 0 or idx >= WUXIA_SKILLS.size() or _game == null or _res_mgr == null:
		return
	var sk: Dictionary = WUXIA_SKILLS[idx]
	if _wuxia_cds[idx] > 0.0:
		_show_toast("%s cooling down (%ds)" % [sk["name"], int(ceil(_wuxia_cds[idx]))])
		return
	var cost := int(sk["cost"])
	if _res_mgr.jade < cost:
		_show_toast("Need %d Jade for %s" % [cost, sk["name"]])
		return
	var skill_id := str(sk["id"])
	if skill_id == "mandate":
		_mandate_left = 25.0
		_mandate_pulse = 0.0
	_wuxia_cds[idx] = float(sk["cd"])
	if _game.is_multiplayer_match():
		var err := _game.cmd_cast_wuxia_skill(skill_id, cost)
		if not err.is_empty():
			_show_toast(err)
		else:
			var mp_msg := "%s unleashed!" % str(sk["name"])
			_show_toast(mp_msg, true)
			_push_event(mp_msg, "good", null)
		return
	var res := _game.cast_wuxia_skill_for_team(_game.local_team_id(), skill_id, cost)
	var msg := str(res.get("msg", ""))
	var good := bool(res.get("good", true))
	var pos: Variant = res.get("pos", null)
	if not msg.is_empty():
		_show_toast(msg, good)
		_push_event(msg, "good" if good else "info", pos)


# --------------------------------------------------------------- Event feed ----

func _push_event(text: String, severity: String = "info", focus_pos: Variant = null) -> void:
	if _event_feed == null:
		return
	_event_items.push_front({
		"text": text,
		"severity": severity,
		"pos": focus_pos,
		"ttl": 8.0,
	})
	while _event_items.size() > 3:
		_event_items.pop_back()
	_rebuild_event_feed()


func _tick_event_feed(delta: float) -> void:
	if _event_items.is_empty():
		return
	var dirty := false
	for i in range(_event_items.size() - 1, -1, -1):
		_event_items[i]["ttl"] = float(_event_items[i]["ttl"]) - delta
		if float(_event_items[i]["ttl"]) <= 0.0:
			_event_items.remove_at(i)
			dirty = true
	if dirty:
		_rebuild_event_feed()


func _rebuild_event_feed() -> void:
	for c in _event_feed.get_children():
		c.queue_free()
	for i in range(_event_items.size()):
		var ev: Dictionary = _event_items[i]
		var sev := str(ev["severity"])
		var col := HUDStyle.TEXT_BAD if sev == "alert" else (HUDStyle.JADE if sev == "good" else HUDStyle.GOLD)
		var card := PanelContainer.new()
		card.custom_minimum_size = Vector2(246, 0)
		var cs := StyleBoxFlat.new()
		cs.bg_color = Color(0.20, 0.07, 0.06, 0.94) if sev == "alert" else Color(0.08, 0.07, 0.055, 0.93)
		cs.border_color = col
		cs.set_border_width_all(1)
		cs.border_width_left = 3
		cs.set_corner_radius_all(4)
		cs.content_margin_left = 9
		cs.content_margin_right = 8
		cs.content_margin_top = 5
		cs.content_margin_bottom = 5
		card.add_theme_stylebox_override("panel", cs)
		card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var focus_pos: Variant = ev["pos"]
		var idx := i
		card.gui_input.connect(func(inp: InputEvent) -> void:
			if inp is InputEventMouseButton and inp.pressed and inp.button_index == MOUSE_BUTTON_LEFT:
				if focus_pos is Vector3 and _camera_rig != null:
					var p: Vector3 = focus_pos
					_camera_rig.jump_to(Vector2(p.x, p.z))
				elif idx < _event_items.size():
					_event_items.remove_at(idx)
					_rebuild_event_feed())
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		card.add_child(row)
		var lbl := HUDStyle.label(str(ev["text"]), 11, HUDStyle.TEXT, sev == "alert")
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.add_child(lbl)
		if focus_pos is Vector3:
			var jump := HUDStyle.label("Jump", 10, col, true)
			jump.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(jump)
		_event_feed.add_child(card)


func _afford_signature() -> String:
	var bits := PackedStringArray()
	var costs: Array = []
	var st := _game.local_settlement() if _game != null else RTSGame.team_settlement(TeamColors.local_team)
	for bdef in BuildingData.get_phase1_catalog(st):
		costs.append(bdef.cost)
	for k in GameData.units().keys():
		costs.append(GameData.unit(k).get("cost", {}))
	for cost in costs:
		for r in cost.keys():
			bits.append("1" if _res_mgr.get_amount(str(r)) >= int(cost[r]) else "0")
	bits.append("1" if _res_mgr.has_pop_space(1) else "0")
	return "".join(bits)


func _refresh_objectives() -> void:
	if _game == null or _game.objectives == null:
		return
	for row in _objective_rows:
		var d: Dictionary = row["def"]
		var id := str(d["id"])
		var done := _game.objectives.is_done(id)
		(row["diamond"] as _Diamond).done = done
		var txt := row["text"] as Label
		txt.add_theme_color_override("font_color", HUDStyle.TEXT_MUTED if done else HUDStyle.TEXT)
		(row["prog"] as Label).text = _game.objectives.progress_text(d)


## Resource panel: what is left (bar + "n / total") and who is working it.
func _update_center_resource() -> void:
	var n := _game.selected_resource
	if n == null or not is_instance_valid(n):
		return
	var g := _game.gatherers_on(n)
	_center_title.text = n.display_name
	_center_hp_bar.value = float(n.amount_remaining) / float(maxi(n.amount_max, 1))
	_center_hp_label.text = "%d / %d %s left" % [n.amount_remaining, n.amount_max, n.resource_type.capitalize()]
	_sub_label.text = _gatherer_text(n, g)
	var drop := {"wood": "a Lumber Camp", "stone": "a Mining Camp", "gold": "a Mining Camp", "food": "a Mill"}
	_placeholder.text = "Select Villagers and right-click here to gather. Carry %d to nearest %s or Town Center." % [
		RTSUnit.carry_capacity(), drop.get(n.resource_type, "drop-off")]


func _gatherer_text(n: RTSResourceNode, g: Dictionary) -> String:
	var a: int = g["assigned"]
	var lim := " / %d" % n.max_gatherers if n.max_gatherers > 0 else ""
	if a == 0:
		return "No gatherers%s." % lim
	var t := "Gatherers: %d%s  (%d working" % [a, lim, g["working"]]
	if int(g["carrying"]) > 0:
		t += ", %d carrying" % g["carrying"]
	return t + ")."


func _update_center_hp(b: RTSBuilding) -> void:
	_center_hp_bar.value = float(b.hp) / float(maxi(b.max_hp, 1))
	_center_hp_label.text = "%d / %d" % [b.hp, b.max_hp]


# ------------------------------------------------------- context panel ----

func _has_own_selected_unit() -> bool:
	if _game == null:
		return false
	var lt := _game.local_team_id()
	for u in _game.selected_units:
		if is_instance_valid(u) and not u.dead and u.team == lt:
			return true
	return false


func _on_selection_changed(sel_units: Array[RTSUnit], sel_bldg: RTSBuilding) -> void:
	_unit_subfilter = "all"
	if sel_bldg != null and sel_bldg.data != null:
		_mode = "building"
	elif sel_units.is_empty() and _game != null and _game.selected_resource != null:
		_mode = "resource"
	elif sel_units.is_empty():
		_mode = "build"
	else:
		var has_non_vil := false
		for u in sel_units:
			if u.unit_type != "villager":
				has_non_vil = true
				break
		_mode = "units" if (has_non_vil or not _has_own_selected_unit()) else "build"
	_hover_detail = false
	_rebuild_center()
	_refresh_control_groups_bar()
	_show_default_detail()


func _is_build_cards_visible() -> bool:
	return _mode == "build" or (_mode == "units" and _unit_subfilter == "villager")


func _cycle_mixed_subfilter() -> bool:
	if _mode != "units" or _game == null:
		return false
	var vil_n := _count_selected("villager")
	if vil_n == 0:
		return false
	var order := ["all", "military", "villager"]
	_unit_subfilter = order[(order.find(_unit_subfilter) + 1) % order.size()]
	_rebuild_center()
	_show_default_detail()
	return true


func _rebuild_center() -> void:
	for c in _cards.get_children():
		c.queue_free()
	for c in _army_grid.get_children():
		c.queue_free()
	for c in _tabs_row.get_children():
		c.queue_free()
	_tab_buttons.clear()
	_card_defs.clear()
	_build_card_actions.clear()
	_placeholder.text = ""
	_center_hp.visible = false
	_center_title.get_parent().visible = true
	_center_rule.visible = true
	_cards_area.visible = true
	_bpanel.visible = false
	_tabs_row.visible = false
	_sub_label.visible = false
	_sub_label.text = ""
	_army_sep.visible = false
	_army_grid.visible = false

	if _is_build_cards_visible():
		_center_title.get_parent().visible = false
		_tabs_row.visible = true
		for cat in CATEGORIES:
			var c_name: String = str(cat)
			var tb := HUDArt.tab_button(c_name, c_name == _active_category)
			tb.pressed.connect(func() -> void:
				_active_category = c_name
				_rebuild_center())
			_tabs_row.add_child(tb)
			_tab_buttons[c_name] = tb
		if _mode == "units" and _unit_subfilter == "villager":
			var back_btn := HUDArt.tab_button("Back to Army [Tab]", false)
			back_btn.custom_minimum_size = Vector2(148, 28)
			back_btn.pressed.connect(func() -> void:
				_unit_subfilter = "all"
				_rebuild_center()
				_show_default_detail())
			_tabs_row.add_child(back_btn)
		var any := false
		var build_keys := ["Q", "W", "E", "R", "A", "S"]
		var idx := 0
		var st := _game.local_settlement() if _game != null else RTSGame.team_settlement(TeamColors.local_team)
		for bdef in BuildingData.get_phase1_catalog(st):
			if bdef.category != _active_category:
				continue
			any = true
			var hk: String = build_keys[idx] if idx < build_keys.size() else ""
			var card := _build_card(bdef, hk)
			_cards.add_child(card)
			idx += 1
		if not any:
			_placeholder.text = "%s structures unlock in later Ages." % _active_category
		if any and not _game.selected_units.is_empty() and _has_own_selected_unit():
			_cards.add_child(_dismiss_tile(42.0))
		return

	match _mode:
		"building":
			_center_title.get_parent().visible = false
			_center_rule.visible = false
			_cards_area.visible = false
			_bpanel.visible = true
			_bpanel.show_building(_game.selected_building)
		"resource":
			_center_hp.visible = true
			_sub_label.visible = true
			_update_center_resource()
		"units":
			var own_sel := _has_own_selected_unit()
			var all_n := _game.selected_units.size()
			var vil_n := _count_selected("villager") if own_sel else 0
			var mil_n := all_n - vil_n
			var groups := _unit_groups(_unit_subfilter == "military")
			if not own_sel:
				_center_title.text = "Enemy · %d inspected" % all_n
				_sub_label.visible = true
				_sub_label.text = "Read-only inspection"
				for g in groups:
					_cards.add_child(_unit_group_card(g))
				return
			_center_title.text = "Army · %d selected" % all_n if _unit_subfilter != "military" else "Military · %d selected" % mil_n
			_sub_label.visible = true
			var st := ""
			for u in _game.selected_units:
				if u.is_military():
					st = u.stance.capitalize()
					break
			var st_txt := "Stance: %s" % st if not st.is_empty() else "Recon / Guard"
			_sub_label.text = "%s  ·  RMB: Engage  ·  [A] Atk-Move  ·  [Tab] Filter" % st_txt
			if vil_n > 0 or groups.size() > 1:
				_tabs_row.visible = true
				var tb_all := HUDArt.tab_button("All (%d)" % all_n, _unit_subfilter == "all")
				tb_all.custom_minimum_size = Vector2(90, 26)
				tb_all.pressed.connect(func() -> void:
					_unit_subfilter = "all"
					_rebuild_center())
				_tabs_row.add_child(tb_all)
				if mil_n > 0 and vil_n > 0:
					var tb_mil := HUDArt.tab_button("Military (%d)" % mil_n, _unit_subfilter == "military")
					tb_mil.custom_minimum_size = Vector2(108, 26)
					tb_mil.pressed.connect(func() -> void:
						_unit_subfilter = "military"
						_rebuild_center())
					_tabs_row.add_child(tb_mil)
				if vil_n > 0:
					var tb_vil := HUDArt.tab_button("Build (%d Vil)" % vil_n, false)
					tb_vil.custom_minimum_size = Vector2(114, 26)
					tb_vil.pressed.connect(func() -> void:
						_unit_subfilter = "villager"
						_rebuild_center())
					_tabs_row.add_child(tb_vil)
			for g in groups:
				_cards.add_child(_unit_group_card(g))
			_army_sep.visible = true
			_army_grid.visible = true
			_populate_army_grid(st.to_lower())


func _populate_army_grid(active_stance: String) -> void:
	var has_scout := false
	var has_combat := false
	var scout_auto := false
	var sel_count := 0
	if _game != null:
		for u in _game.selected_units:
			if not is_instance_valid(u) or u.dead:
				continue
			sel_count += 1
			if u.unit_type == "scout":
				has_scout = true
				if u.auto_scout:
					scout_auto = true
			elif u.is_military():
				has_combat = true

	var btns: Array = []
	if has_scout:
		btns.append(["E", "auto_scout", "Auto-Scout (E): Sweep unexplored fog of war, find Jade Chests & avoid enemies (villagers or troops open them)", func() -> void:
			var on: Variant = _game.toggle_selected_auto_scout()
			if on != null:
				_show_toast("Auto-Scout: %s" % ("ON" if bool(on) else "OFF"), true), scout_auto])
	var healers: Array = []
	for u in _game.selected_units:
		if is_instance_valid(u) and not GameData.unit(u.unit_type).get("heal", {}).is_empty():
			healers.append(u)
	if not healers.is_empty():
		var heal_on := false
		for u in healers:
			heal_on = heal_on or u.auto_heal
		btns.append(["H", "heal", "Auto-Heal (H): %s. Monks walk to wounded allies in sight and mend them before fighting" % ("ON" if heal_on else "OFF"), func() -> void:
			_game.cmd_auto_heal(healers, not heal_on)
			_show_toast("Auto-Heal: %s" % ("OFF" if heal_on else "ON"), true)
			_rebuild_center(), heal_on])
	if has_combat:
		btns.append(["A", "attack_move", "Attack-Move (A): Move and engage enemies along the route", _toggle_attack_move, _game != null and _game.attack_move_armed])
	var has_bombard := false
	for su in _game.selected_units:
		if is_instance_valid(su) and not su.dead and su.can_attack_ground():
			has_bombard = true
			break
	if has_bombard:
		btns.append(["R", "attack_ground", "Attack Ground (R): Bombard a target area with Siege splash damage", _toggle_attack_ground, _game != null and _game.attack_ground_armed])
	btns.append(["X", "stop", "Stop (X): Halt movement and current orders", func() -> void: _game.stop_selected_units(), false])
	if has_combat:
		var st_glyph := "stance_aggr"
		var st_label := "Aggressive"
		if active_stance == "defensive":
			st_glyph = "stance_def"
			st_label = "Defensive"
		elif active_stance == "hold":
			st_glyph = "stance_hold"
			st_label = "Hold Ground"
		btns.append(["V", st_glyph, "Stance: %s (Click or press V to cycle Aggressive / Defensive / Hold)" % st_label, func() -> void:
			var nxt := _game.cycle_stance()
			if not nxt.is_empty():
				_show_toast("Stance: %s" % nxt.capitalize(), true), active_stance != "aggressive"])
		if sel_count >= 2:
			btns.append(["F", "form_line", "Line Formation (F): Arrange selected units into a battle line", func() -> void: _game.arrange_selected_formation(), false])

	_army_grid.columns = mini(4, btns.size() + 1)
	for bd in btns:
		var btn := HUDArt.tile_button("", 40, 0, str(bd[2]))
		var vg := HUDArt.vector_glyph(str(bd[1]), 24)
		vg.set_anchors_preset(Control.PRESET_CENTER)
		vg.offset_left = -12
		vg.offset_top = -12
		vg.offset_right = 12
		vg.offset_bottom = 12
		btn.add_child(vg)
		var hk := HUDArt.hotkey_badge(str(bd[0]))
		hk.position = Vector2(2, 2)
		btn.add_child(hk)
		if bool(bd[4]):
			btn.modulate = Color(1.25, 1.15, 0.85)
		btn.pressed.connect(bd[3])
		_army_grid.add_child(btn)
	_army_grid.add_child(_dismiss_tile(40.0))


func _toggle_attack_move() -> void:
	if _game == null or not _has_own_selected_unit():
		return
	_game.attack_move_armed = not _game.attack_move_armed
	_rebuild_center()


func _on_attack_move_armed_changed(armed: bool) -> void:
	if armed:
		_banner_label.text = "Attack-Move  —  Left-click target ground or enemy to march & engage  ·  Right-click / Esc to cancel"
	_rebuild_center()


func _toggle_attack_ground() -> void:
	if _game == null or not _has_own_selected_unit():
		return
	_game.attack_ground_armed = not _game.attack_ground_armed
	_rebuild_center()


func _on_attack_ground_armed_changed(armed: bool) -> void:
	if armed:
		_banner_label.text = "Attack Ground  —  Left-click target area to bombard with Siege splash  ·  Right-click / Esc to cancel"
	_rebuild_center()


func _make_card(title: String, thumb: Texture2D, icon_kind: String, cost: Dictionary, active: bool, enabled_look: bool, badge: String = "", hotkey: String = "", hp_ratio: float = -1.0) -> Button:
	# Build / train / army card (scripts/ui/components/hud_build_card.gd).
	var state := HUDBuildCard.State.ACTIVE if active else (HUDBuildCard.State.NORMAL if enabled_look else HUDBuildCard.State.DISABLED)
	var b := HUDBuildCard.create(title, thumb, icon_kind, cost, _res_mgr, state, badge, hotkey, hp_ratio)
	_ignore_mouse(b)
	return b


## The model the player would get now: the building at the Town Center's level (the current Age's
## look) in the player's settlement, so build cards match what stands in the town.
func _current_model(bdef: BuildingData) -> String:
	if _game == null:
		return bdef.model_path
	var team := _game.local_team_id()
	var lv := _game.team_tc_level(team, _res_mgr)
	var p := GameData.model_path(bdef.id, lv, RTSGame.team_settlement(team))
	return p if not p.is_empty() else bdef.model_path


func _build_card(bdef: BuildingData, hotkey: String = "") -> Button:
	var affordable := _res_mgr == null or _res_mgr.can_afford(bdef.cost)
	var built_cnt := _count_buildings(bdef.id)
	var badge := "×%d" % built_cnt if built_cnt > 0 else ""
	var b := _make_card(bdef.display_name, _thumbs.get_thumbnail(_current_model(bdef)), "hammer", bdef.cost, bdef.id == _placing_id, affordable, badge, hotkey)
	b.tooltip_text = ""
	var activate := func() -> void:
		if _placement == null:
			return
		if not affordable:
			_show_toast(_missing_text(bdef.cost))
			return
		var why := _placement.start_placement(bdef)
		if not why.is_empty():
			_show_toast(why)
			return
		_placing_id = bdef.id
		var sp_hint := (" (min %d tiles apart)" % bdef.min_spacing) if bdef.min_spacing > 0 else ""
		_banner_label.text = "Placing %s%s  —  Left-click to build  ·  R / Shift+R to rotate  ·  Right-click / Esc to cancel" % [bdef.display_name, sp_hint]
		_rebuild_center()
	_build_card_actions.append(activate)
	b.pressed.connect(activate)
	b.mouse_entered.connect(func() -> void:
		_hover_detail = true
		_show_building_def_detail(bdef)
	)
	b.mouse_exited.connect(_on_card_exit)
	return b


func _train_card(kind: String) -> Button:
	var cost := GameData.int_cost(GameData.unit(kind).get("cost", {}))
	var info := GameData.unit(kind)
	var affordable := _res_mgr == null or (_res_mgr.can_afford(cost) and _res_mgr.has_pop_space(1))
	var st := _game.local_settlement() if _game != null else RTSGame.team_settlement(TeamColors.local_team)
	var b := _make_card(str(info.get("name", kind)), _thumbs.get_unit_portrait(kind, int(info.get("look", {}).get("default_tier", 1)), _game, st), kind, cost, false, affordable)
	b.pressed.connect(func() -> void:
		if _game == null or _res_mgr == null:
			return
		if not _res_mgr.has_pop_space(1):
			_show_toast("Population limit reached — build Houses")
			return
		if not _res_mgr.can_afford(cost):
			_show_toast(_missing_text(cost))
			return
		_game.train_unit_from_selected(kind)
	)
	b.mouse_entered.connect(func() -> void:
		_hover_detail = true
		_show_unit_kind_detail(kind, -1)
	)
	b.mouse_exited.connect(_on_card_exit)
	return b


var _dismiss_armed: int = 0


## Dismiss the selected units (second click confirms), like Demolish for buildings.
func _dismiss_tile(tile_px: float = 44.0) -> Control:
	var b := HUDArt.tile_button("icon_cmd_delete", tile_px, tile_px * 0.72, "Dismiss selected units (Del)")
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var hk := HUDArt.hotkey_badge("Del")
	hk.position = Vector2(2, 2)
	b.add_child(hk)
	if _dismiss_armed > Time.get_ticks_msec():
		b.modulate = Color(1.5, 0.75, 0.7)
	b.pressed.connect(func() -> void:
		if _dismiss_armed > Time.get_ticks_msec():
			_dismiss_armed = 0
			_game.cmd_kill_units(_game.selected_units.duplicate())
		else:
			_dismiss_armed = Time.get_ticks_msec() + 2500
			_show_toast("Click Dismiss again to confirm")
			_rebuild_center())
	return b


func _unit_groups(military_only: bool = false) -> Array:
	var by_name := {}
	var order: Array = []
	for u in _game.selected_units:
		if military_only and u.unit_type == "villager":
			continue
		var key := u.unit_type
		if not by_name.has(key):
			by_name[key] = {"name": u.display_name, "kind": u.unit_type, "tier": u.tier, "count": 0, "hp_sum": 0.0, "max_sum": 0.0}
			order.append(key)
		elif u.tier > int(by_name[key]["tier"]):
			by_name[key]["tier"] = u.tier
		by_name[key]["count"] += 1
		by_name[key]["hp_sum"] += float(u.hp)
		by_name[key]["max_sum"] += float(maxi(u.max_hp, 1))
	var out: Array = []
	for n in order:
		out.append(by_name[n])
	return out


func _unit_group_card(g: Dictionary) -> Button:
	var kind := str(g["kind"])
	var tier := int(g["tier"])
	var title := str(GameData.unit(kind).get("name", g["name"]))
	var hp_ratio := float(g["hp_sum"]) / maxf(float(g["max_sum"]), 1.0)
	var st := RTSGame.team_settlement(_game.selected_units[0].team) if (_game != null and not _game.selected_units.is_empty() and is_instance_valid(_game.selected_units[0])) else RTSGame.team_settlement(TeamColors.local_team)
	var b := _make_card(title, _thumbs.get_unit_portrait(kind, tier, _game, st), kind, {}, false, true, "×%d" % int(g["count"]), "", hp_ratio)
	b.tooltip_text = "Click to keep only %s selected" % title
	b.pressed.connect(func() -> void:
		if _game != null:
			var keep: Array[RTSUnit] = []
			for u in _game.selected_units:
				if u.unit_type == kind:
					keep.append(u)
			_game.select_units(keep)
	)
	b.mouse_entered.connect(func() -> void:
		_hover_detail = true
		_show_unit_kind_detail(kind, int(g["count"]), tier)
	)
	b.mouse_exited.connect(_on_card_exit)
	return b


func _on_card_exit() -> void:
	if _bpanel != null and _bpanel.get_global_rect().has_point(get_viewport().get_mouse_position()):
		return
	_hover_detail = false
	_show_default_detail()


func _end_placement() -> void:
	_placing_id = ""
	_rebuild_center()


# ---------------------------------------------------------- detail card ----

func _show_detail(title: String, desc: String, thumb: Texture2D, icon_kind: String, rows: Array, kind: String = "") -> void:
	_detail_card.show_info(title, desc, thumb, HUDArt.glyph_svg(icon_kind), rows, kind)

func _clock_value(seconds: float) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 4)
	var ic := HUDArt.icon("icon_clock", 18)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)
	h.add_child(HUDStyle.label("%ds" % int(seconds), 12, HUDStyle.INK, true))
	return h


func _show_building_def_detail(bdef: BuildingData) -> void:
	var rows: Array = [
		["Cost:", _cost_row(bdef.cost, 12, true)],
		["Build Time:", _clock_value(bdef.build_time)],
	]
	if bdef.pop_bonus > 0:
		rows.append(["Population:", "+%d" % bdef.pop_bonus])
	elif not bdef.provides.is_empty():
		rows.append(["Effect:", str(bdef.provides[0])])
	if bdef.min_spacing > 0:
		rows.append(["Min Spacing:", "%d tiles between %ss" % [bdef.min_spacing, bdef.display_name]])
	_show_detail(bdef.display_name, bdef.description, _thumbs.get_thumbnail(bdef.model_path), "hammer", rows,
		"%s · %d × %d tiles" % [bdef.category, bdef.footprint.x, bdef.footprint.y])


func _show_unit_kind_detail(kind: String, count: int, tier: int = -1) -> void:
	var info := GameData.unit(kind)
	if tier < 0:
		tier = int(info.get("look", {}).get("default_tier", 1))
	var rows: Array = []
	var role_txt := str(info.get("role", ""))
	if count < 0:
		rows.append(["Cost:", _cost_row(GameData.int_cost(info.get("cost", {})), 12, true)])
		rows.append(["Train Time:", _clock_value(float(info.get("train_time", 0)))])
		var bc: Dictionary = info.get("combat", {})
		if bc.is_empty():
			rows.append(["Stats:", "HP %d · Spd %.1f · LoS %dm" % [int(info.get("hp", 70)), float(info.get("speed", 4.8)), int(info.get("los", 16))]])
		else:
			var arm: Dictionary = bc.get("armor", {})
			rows.append(["Stats:", "HP %d · Atk %d · Arm %d/%d" % [int(info.get("hp", 50)), int(bc.get("attack", 0)), int(arm.get("melee", 0)), int(arm.get("pierce", 0))]])
	else:
		var sel := 0
		var idle := 0
		var sum_hp := 0
		var sum_max := 0
		var rep: RTSUnit = null
		for u in _game.selected_units:
			if u.unit_type == kind:
				sel += 1
				sum_hp += u.hp
				sum_max += maxi(u.max_hp, 1)
				if u.is_idle():
					idle += 1
				if rep == null or u.tier == tier:
					rep = u
		if rep != null:
			var hp_pct := roundi(100.0 * float(sum_hp) / float(maxi(sum_max, 1)))
			var hp_txt := "%d / %d" % [sum_hp, sum_max] if sel == 1 else "%d / %d (%d%%)" % [sum_hp, sum_max, hp_pct]
			rows.append(["HP:", {"bar": float(sum_hp) / float(maxi(sum_max, 1)), "text": hp_txt}])
			if kind == "villager":
				var rt: String = rep._gather_target.resource_type if (rep._gather_target != null and is_instance_valid(rep._gather_target)) else (rep.carry_type if not rep.carry_type.is_empty() else "wood")
				var gmult: float = _res_mgr.gather_mult(rt) if _res_mgr != null else 1.0
				var grate := RTSUnit.gather_rate(rt) * gmult
				var gpct := roundi((gmult - 1.0) * 100.0)
				var arm: Dictionary = rep.combat.get("armor", {})
				rows.append(["Task:", rep.task_text() if sel == 1 else "%d selected (%d idle)" % [sel, idle]])
				rows.append(["Gather:", "Carry %d/%d · %.2f/s%s" % [rep.carry_amount, RTSUnit.carry_capacity(), grate, (" (+%d%%)" % gpct) if gpct > 0 else ""]])
				rows.append(["Arm / Spd:", "%d/%d · %.1f m/s · LoS %dm" % [roundi(float(arm.get("melee", 0))), roundi(float(arm.get("pierce", 0))), rep.move_speed, roundi(rep.sight())]])
			elif rep.combat.is_empty():
				rows.append(["Move / LoS:", "%.1f m/s · LoS %dm" % [rep.move_speed, roundi(float(info.get("los", rep.sight())))]])
				rows.append(["Status:", rep.task_text() if sel == 1 else "%d selected (%d idle)" % [sel, idle]])
			else:
				var bc: Dictionary = info.get("combat", {})
				var c: Dictionary = rep.combat
				var base_atk := float(bc.get("attack", 1))
				var cur_atk := float(c.get("attack", base_atk))
				var atk_delta := roundi(cur_atk - base_atk)
				var b_arm: Dictionary = bc.get("armor", {})
				var c_arm: Dictionary = c.get("armor", {})
				var cur_m := roundi(float(c_arm.get("melee", 0)))
				var cur_p := roundi(float(c_arm.get("pierce", 0)))
				var arm_delta := (cur_m - int(b_arm.get("melee", 0))) + (cur_p - int(b_arm.get("pierce", 0)))
				var bonus_parts: Array[String] = []
				var bdict: Dictionary = c.get("bonus", {})
				for bk in bdict.keys():
					var bpct := roundi((float(bdict[bk]) - 1.0) * 100.0)
					if bpct != 0:
						bonus_parts.append("+%d%% vs %s" % [bpct, str(bk).capitalize()])
				var tac := ", ".join(bonus_parts) if not bonus_parts.is_empty() else "×%.1f vs Bldg" % float(c.get("vs_building", 0.5))
				rows.append(["Atk / Arm:", "%d%s (%.1fs) · %d/%d%s" % [roundi(cur_atk), (" (+%d)" % atk_delta) if atk_delta > 0 else "", float(c.get("attack_time", 1.5)), cur_m, cur_p, (" (+%d)" % arm_delta) if arm_delta > 0 else ""]])
				rows.append(["Move / Rng:", "%.1f m/s · Rng %.1fm · LoS %dm" % [rep.move_speed, float(c.get("range", 0.9)), roundi(rep.sight())]])
				rows.append(["Tactical:", "%s · %s" % [tac, rep.stance.capitalize()]])
				var hl: Dictionary = GameData.unit(kind).get("heal", {})
				if not hl.is_empty():
					rows.append(["Heal:", "%d HP/s · %.0fm · %s" % [int(hl.get("rate", 4)), float(hl.get("radius", 7)), "Auto" if rep.auto_heal else "Off"]])
		else:
			rows.append(["Selected:", str(sel)])
	var portrait_settlement := ""
	for u in _game.selected_units:
		if u.unit_type == kind:
			portrait_settlement = RTSGame.team_settlement(u.team)
			break
	# Units keep one plain class name; a tier's flavour name (siege: "Bronze Cannon") is only a subtitle.
	var flavour := str(GameData.unit(kind, portrait_settlement).get("look", {}).get("tier_names", {}).get(str(tier), ""))
	var sub := role_txt if info.get("look", {}).get("tiers", {}).size() <= 1 else "%s · Tier T%d" % [role_txt, tier]
	if not flavour.is_empty():
		sub += " · " + flavour
	_show_detail(str(info.get("name", kind)), str(info.get("desc", "")), _thumbs.get_unit_portrait(kind, tier, _game, portrait_settlement), kind, rows, sub)


## Parchment card for a hovered command in the selected building's grid.
func _show_command_detail(cmd: String) -> void:
	var b := _game.selected_building
	if b == null:
		return
	var parts := cmd.split(":")
	var title := HUDBuildingPanel.command_title(cmd, b)
	var desc := ""
	var cost := {}
	var time := 0.0
	var icon := "hammer"
	var thumb: Texture2D = null
	var done := false
	var effect := ""
	var kind := ""
	match parts[0]:
		"train":
			var u := GameData.unit(parts[1])
			desc = str(u.get("desc", ""))
			cost = GameData.int_cost(u.get("cost", {}))
			time = float(u.get("train_time", 0))
			icon = parts[1]
		"research":
			icon = "research"
			thumb = GameData.research_icon(parts[1])
			var t := GameData.tech(parts[1])
			desc = str(t.get("effect", ""))
			done = _res_mgr.researched.has(parts[1]) if _res_mgr != null else false
			var fx: Array = []
			for e in t.get("effects", []):
				fx.append(GameData.effect_text(e))
			effect = ", ".join(fx)
			kind = "Research · Age %s" % HUDBuildingPanel.AGES[int(t.get("age", 1)) - 1]
			if done:
				kind += " · Researched"
			else:
				cost = GameData.int_cost(t.get("cost", {}))
				time = float(t.get("time", 0))
		"upgrade":
			icon = "upgrade"
			var to := b.level + 1
			desc = "Max HP %d → %d. %s" % [b.max_hp, GameData.max_hp(b.data.id, to), GameData.command_info("upgrade")]
			cost = GameData.upgrade_cost(b.data.id, to)
			time = GameData.upgrade_time(b.data.id, to)
		"repair":
			icon = "repair"
			desc = GameData.command_info("repair")
			cost = _game.repair_cost(b)
			time = 10.0
		"trade":
			icon = "trade"
			desc = GameData.command_info("trade")
			kind = "Market"
		_:
			icon = parts[0]
			desc = GameData.command_info(parts[0])
	var rows: Array = []
	if parts[0] == "research":
		if done:
			rows.append(["Status:", HUDStyle.label("Researched", 12, Color(0.22, 0.45, 0.2), true)])
		rows.append(["Effect:", effect if not effect.is_empty() else "None"])
	elif parts[0] == "repair" and _game != null and b != null:
		var ar_txt := "On (4s after combat · Right-click to toggle)"
		if not b.auto_repair:
			ar_txt = "Off for this building (Right-click to enable)"
		elif not _game.auto_repair_enabled:
			ar_txt = "Off globally (Press M to enable)"
		rows.append(["Auto-Repair:", ar_txt])
	if not cost.is_empty():
		rows.append(["Cost:", _cost_row(cost, 12, true)])
	if parts[0] == "trade":
		var mk2 := _game.market_for(b.team)
		rows.append(["Buy %d:" % mk2.lot, _cost_row({"jade": mk2.buy_price(parts[1])}, 12, true)])
		rows.append(["Sell %d:" % mk2.lot, _cost_row({"jade": mk2.sell_price(parts[1])}, 12, true)])
	if time > 0.0:
		rows.append(["Time:", _clock_value(time)])
	_show_detail(title, desc, thumb, icon, rows, kind)


func _commander_title() -> String:
	var st := _game.local_settlement() if _game != null else RTSGame.team_settlement(TeamColors.local_team)
	var prefix: String = {"european": "Commander", "steppe": "Khan"}.get(st, "General")
	return "%s %s" % [prefix, general_name]


func _show_general_detail() -> void:
	var jade_amt := _res_mgr.jade if _res_mgr != null else 0
	var rows: Array = [
		["Force HP:", {"bar": _general_hp_ratio, "text": "%d%% Army Health" % roundi(_general_hp_ratio * 100.0)}],
		["Qi / Jade:", "%d Jade  ·  %s" % [jade_amt, "Mandate Active (%ds)" % int(ceil(_mandate_left)) if _mandate_left > 0.0 else "Ready"]],
		["Skills:", "[Alt+1] Banner · [Alt+2] Mandate · [Alt+3] Sweep"],
	]
	_show_detail(_commander_title(), "Commanding officer leading your forces. Click portrait or press F1 to rally army.", null, "infantry", rows,
		"Commander · Lv %d" % general_level)


func _show_wuxia_skill_detail(idx: int) -> void:
	if idx < 0 or idx >= WUXIA_SKILLS.size():
		return
	var sk: Dictionary = WUXIA_SKILLS[idx]
	var status := "Ready" if _wuxia_cds[idx] <= 0.0 else "Cooldown: %ds" % int(ceil(_wuxia_cds[idx]))
	var rows: Array = [
		["Cost:", _cost_row({"jade": int(sk["cost"])}, 12, true)],
		["Cooldown:", "%ds  (%s)" % [int(sk["cd"]), status]],
		["Hotkey:", str(sk["key"])],
	]
	_show_detail(str(sk["name"]), str(sk["desc"]), null, "jade", rows, "Command Skill · %s" % _commander_title())


func _show_dynasty_seal_detail() -> void:
	var age_num: int = _res_mgr.current_age if _res_mgr != null else 1
	var killed := _game.enemies_killed if _game != null else 0
	var wb: Dictionary = _game.worker_breakdown() if _game != null else {}
	var st := _game.local_settlement() if _game != null else RTSGame.team_settlement(TeamColors.local_team)
	var seal_title: String = {"european": "Expedition Seal (F9)", "steppe": "Horde Seal (F9)"}.get(st, "Qin Imperium Seal (F9)")
	_show_detail(seal_title, "Open full 4-Tab Imperial Match Statistics & Timeline Graph.", null, "pagoda", [
		["Dynasty Age:", "Age %s · %s" % [HUDBuildingPanel.AGES[age_num - 1], HUDAgePlate.AGES[age_num - 1]["name"]]],
		["Workforce:", "%d Workers  (%d Idle)" % [_count_units("villager"), int(wb.get("idle", 0))]],
		["Combat Record:", "%d Enemies Slain  ·  Wave %d" % [killed, _game.raids.wave if (_game != null and _game.raids != null) else 0]],
	], "Telemetry · Click or press F9")


func _show_default_detail() -> void:
	if _hover_detail or _game == null:
		return
	var b := _game.selected_building
	if b != null and b.data != null:
		var trains: Array = []
		for k in GameData.trainables(b.data.id):
			trains.append(str(GameData.unit(k).get("name", k)))
		var ba: Dictionary = GameData.buildings_file().get("building_armor", {})
		var rows: Array = [
			["Hit Points:", {"bar": float(b.hp) / float(maxi(b.max_hp, 1)), "text": "%d / %d" % [b.hp, b.max_hp]}],
			["Armor:", "%d Melee / %d Pierce" % [int(ba.get("melee", 3)), int(ba.get("pierce", 10))]],
		]
		if not trains.is_empty():
			rows.append(["Trains:", ", ".join(trains)])
		elif not b.data.provides.is_empty():
			rows.append(["Provides:", str(b.data.provides[0])])
		var j := b.current_job()
		if b.constructing:
			rows.append(["Status:", "Constructing (%d%%)" % roundi(b.build_progress * 100.0)])
		elif not j.is_empty():
			rows.append(["Job:", "%s (%d%%)" % [_short_job_name(b, j), roundi(b.progress() * 100.0)]])
		elif b.farm != null:
			var fg := _game.gatherers_on(b.farm.field)
			rows.append(["Field:", "%s (%d/%d)" % [b.farm.status_text(), int(fg["assigned"]), b.farm.field.max_gatherers]])
		var state := " · Constructing" if b.constructing else ""
		_show_detail(b.data.display_name, b.data.description, _thumbs.get_thumbnail(GameData.model_path(b.data.id, b.level, RTSGame.team_settlement(b.team))), "hammer", rows,
			"%s · Lv %d · Age %s%s" % [b.data.category, b.level, HUDBuildingPanel.AGES[b.age() - 1], state])
		return
	var r := _game.selected_resource
	if r != null and is_instance_valid(r) and _game.selected_units.is_empty():
		var g := _game.gatherers_on(r)
		var bar_col := {"wood": Color(0.62, 0.42, 0.22), "stone": Color(0.52, 0.52, 0.5), "gold": Color(0.86, 0.66, 0.16), "food": Color(0.78, 0.62, 0.2)}
		var rows: Array = [["Left:", {"bar": float(r.amount_remaining) / float(maxi(r.amount_max, 1)), "warn": false,
				"text": "%d / %d" % [r.amount_remaining, r.amount_max], "color": bar_col.get(r.resource_type, Color(0.6, 0.5, 0.3))}],
			["Gatherers:", "%d%s  (%d working)" % [g["assigned"], (" / %d" % r.max_gatherers) if r.max_gatherers > 0 else "", g["working"]]]]
		var drop := {"wood": "Lumber Camp or Town Center", "stone": "Mining Camp or Town Center", "gold": "Mining Camp or Town Center", "food": "Mill or Town Center"}
		if r.is_actively_mined():
			var st := _game.local_settlement()
			var own_lbl: String = {"european": "Expedition (Yours)", "steppe": "Horde (Yours)"}.get(st, "Qin (Yours)")
			var foe_lbl := "Rival" if RTSGame.is_campaign() else "Opponent"
			var who := foe_lbl if TeamColors.is_enemy(r.mining_team()) else own_lbl
			rows.append(["Mined by:", "%s · %d working" % [who, g["working"]]])
		rows.append(["Drop-off:", str(drop.get(r.resource_type, "Town Center"))])
		_show_detail(r.display_name, "Villagers carry it %d at a time to the nearest drop-off." % RTSUnit.carry_capacity(), null, "icon_" + r.resource_type, rows,
			"Resource · %s" % r.resource_type.capitalize())
		return
	if not _game.selected_units.is_empty():
		var target_first := _game.selected_units[0]
		if _unit_subfilter == "military":
			for u in _game.selected_units:
				if u.unit_type != "villager":
					target_first = u
					break
		elif _unit_subfilter == "villager":
			for u in _game.selected_units:
				if u.unit_type == "villager":
					target_first = u
					break
		if _mode == "units" or _game.selected_units.size() == 1:
			_show_unit_kind_detail(target_first.unit_type, _count_selected(target_first.unit_type), target_first.tier)
			return
		var wb_sel := _game.worker_breakdown()
		_show_detail("Work Party", "Right-click resources with Villagers to gather, or pick a building card [Q–S].", null, "villager", [
			["Villagers:", "%d sel (%d total idle)" % [_count_selected("villager"), int(wb_sel.get("idle", 0))]],
			["Carry / Spd:", "%d max  ·  %.1f m/s" % [RTSUnit.carry_capacity(), target_first.move_speed]],
		], "%d units selected" % _game.selected_units.size())
		return
	var map_name := _game.map_data.name if _game.map_data != null else "Skirmish"
	var wb := _game.worker_breakdown()
	var killed := _game.enemies_killed
	var mode_tag := "Campaign" if RTSGame.is_campaign() else "Skirmish"
	var st := _game.local_settlement()
	var settle_desc: String = "Your %s settlement. Press F9 or click the Seal for full statistics." % {"european": "expedition", "steppe": "steppe camp"}.get(st, "valley")
	_show_detail(map_name, settle_desc, null, "pagoda", [
		["Buildings:", str(_game.local_buildings().size())],
		["Villagers:", "%d  (%d idle)" % [_count_units("villager"), int(wb.get("idle", 0))]],
		["Army / Slain:", "%d forces  ·  %d slain" % [_game.local_units().size() - _count_units("villager"), killed]],
	], "%s · Age %s" % [mode_tag, HUDBuildingPanel.AGES[(_res_mgr.current_age if _res_mgr != null else 1) - 1]])


func _count_selected(kind: String) -> int:
	var n := 0
	for u in _game.selected_units:
		if u.unit_type == kind:
			n += 1
	return n


# -------------------------------------------------------------- commands ----

func _set_paused(on: bool) -> void:
	if _game != null and _game.is_multiplayer_match():
		_paused = false
		_pause_btn.set_pressed_no_signal(false)
		Engine.time_scale = 1.0
		return
	_paused = on
	_pause_btn.set_pressed_no_signal(on)
	_apply_time_scale()


func _set_speed(spd: int) -> void:
	if _game != null and _game.is_multiplayer_match():
		_speed = 1
		Engine.time_scale = 1.0
		return
	_speed = spd
	for k in _speed_btns.keys():
		var b := _speed_btns[k] as Button
		b.set_pressed_no_signal(int(k) == spd)
	_apply_time_scale()


func _apply_time_scale() -> void:
	Engine.time_scale = 0.0 if _paused else float(_speed)


func _open_settings() -> void:
	if _game == null or not _game.is_multiplayer_match():
		_set_paused(true)
	var vp_size := _root.get_viewport_rect().size
	_settings_menu.popup(Rect2i(Vector2i(int(vp_size.x) - 200, 60), Vector2i(190, 0)))


func _go_home() -> void:
	if _game == null:
		return
	var tcs: Array[RTSBuilding] = []
	for b in _game.local_buildings():
		if is_instance_valid(b) and not b.demolishing and b.data != null and b.data.id == "TC":
			tcs.append(b)
	if tcs.is_empty():
		_show_toast("No Town Center")
		return
	var cur_idx := tcs.find(_game.selected_building)
	var next_idx: int
	if cur_idx >= 0:
		next_idx = (cur_idx + 1) % tcs.size()
	else:
		next_idx = _tc_cursor % tcs.size()
	_tc_cursor = next_idx
	var pick := tcs[next_idx]
	_game.select_building(pick)
	if _camera_rig != null:
		_camera_rig.jump_to(Vector2(pick.global_position.x, pick.global_position.z))


## Space: centre the camera on what is selected (units' middle, a building or a resource).
## Shift+Space: keep the selected unit centred (the camera stops following on any pan).
func _toggle_follow() -> void:
	if _camera_rig == null or _game == null:
		return
	if _camera_rig.is_following():
		_camera_rig.follow(null)
		_show_toast("Camera: free", true)
		return
	for u in _game.selected_units:
		if is_instance_valid(u) and not u.dead:
			_camera_rig.follow(u)
			_show_toast("Camera: following %s" % str(GameData.unit(u.unit_type).get("name", u.unit_type)), true)
			return


## Home: jump to the newest event in the feed that has a place (attacks, finished buildings).
func _jump_to_last_alert() -> void:
	if _camera_rig == null:
		return
	for ev in _event_items:
		if ev.get("pos", null) is Vector3:
			var p := ev["pos"] as Vector3
			_camera_rig.jump_to(Vector2(p.x, p.z))
			return
	_show_toast("No recent alerts", true)


func _center_on_selection() -> void:
	if _game == null or _camera_rig == null:
		return
	var p := Vector3.INF
	if not _game.selected_units.is_empty():
		var sum := Vector3.ZERO
		var n := 0
		for u in _game.selected_units:
			if is_instance_valid(u) and not u.dead:
				sum += u.global_position
				n += 1
		if n > 0:
			p = sum / n
	elif _game.selected_building != null:
		p = _game.selected_building.global_position
	elif _game.selected_resource != null and is_instance_valid(_game.selected_resource):
		p = _game.selected_resource.global_position
	if p != Vector3.INF:
		_camera_rig.jump_to(Vector2(p.x, p.z))


## Control groups (as in AoE): Ctrl+1..9 saves the selected units as group n; n reselects
## them; pressing n twice within GROUP_DOUBLE_TAP seconds also centres the camera on them.
const GROUP_DOUBLE_TAP := 0.4
var _groups: Dictionary = {}  # n -> Array[RTSUnit]
var _last_group := -1
var _last_group_at := 0.0


func _control_group(n: int, assign: bool) -> void:
	if _game == null:
		return
	if assign:
		_groups[n] = _game.selected_units.duplicate()
		_show_toast("Group %d: %d units" % [n, _game.selected_units.size()])
		_refresh_control_groups_bar()
		return
	var alive: Array[RTSUnit] = []
	for u in _groups.get(n, []):
		if is_instance_valid(u) and not u.dead:
			alive.append(u)
	if alive.is_empty():
		_refresh_control_groups_bar()
		return
	var now := Time.get_ticks_msec() / 1000.0
	var double := n == _last_group and now - _last_group_at < GROUP_DOUBLE_TAP
	_last_group = n
	_last_group_at = now
	_game.select_units(alive)
	if double:
		_center_on_selection()


func _refresh_control_groups_bar() -> void:
	if _cg_bar == null or _game == null:
		return
	for c in _cg_bar.get_children():
		c.queue_free()
	for n in range(1, 10):
		var raw: Array = _groups.get(n, [])
		if raw.is_empty():
			continue
		var alive: Array[RTSUnit] = []
		var hp_sum := 0.0
		var max_sum := 0.0
		var all_sel := true
		for u in raw:
			if is_instance_valid(u) and not u.dead:
				alive.append(u)
				hp_sum += float(u.hp)
				max_sum += float(maxi(u.max_hp, 1))
				if not u.is_selected:
					all_sel = false
		if alive.is_empty():
			continue
		_groups[n] = alive
		var avg_hp := clampf(hp_sum / maxf(max_sum, 1.0), 0.0, 1.0)
		var lead := alive[0]
		var tab := Button.new()
		tab.focus_mode = Control.FOCUS_NONE
		tab.custom_minimum_size = Vector2(74, 24)
		tab.tooltip_text = "Control Group %d (%d units) — click to select, double-tap key to center" % [n, alive.size()]
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.20, 0.16, 0.10, 0.96) if all_sel else Color(0.08, 0.07, 0.055, 0.90)
		sb.border_color = HUDStyle.GOLD_BRIGHT if all_sel else HUDStyle.GOLD_DIM
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(3)
		sb.content_margin_left = 5
		sb.content_margin_right = 5
		sb.content_margin_top = 2
		sb.content_margin_bottom = 4
		tab.add_theme_stylebox_override("normal", sb)
		tab.add_theme_stylebox_override("hover", sb)
		tab.add_theme_stylebox_override("pressed", sb)
		var gn := n
		tab.pressed.connect(func() -> void: _control_group(gn, false))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		row.set_anchors_preset(Control.PRESET_FULL_RECT)
		row.offset_left = 5
		row.offset_right = -5
		row.offset_top = 2
		row.offset_bottom = -5
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tab.add_child(row)
		row.add_child(HUDStyle.label(str(n), 11, HUDStyle.GOLD_BRIGHT, true))
		row.add_child(HUDArt.icon(HUDArt.glyph_svg(lead.unit_type), 15))
		row.add_child(HUDStyle.label("×%d" % alive.size(), 11, HUDStyle.TEXT, true))
		var hp_bg := ColorRect.new()
		hp_bg.color = Color(0.05, 0.04, 0.03)
		hp_bg.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		hp_bg.offset_left = 4
		hp_bg.offset_right = -4
		hp_bg.offset_top = -4
		hp_bg.offset_bottom = -1
		hp_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tab.add_child(hp_bg)
		var hp_fg := ColorRect.new()
		hp_fg.color = HUDStyle.TEXT_BAD if avg_hp < 0.35 else HUDStyle.XP_GREEN
		hp_fg.anchor_top = 0.0
		hp_fg.anchor_bottom = 1.0
		hp_fg.anchor_right = avg_hp
		hp_fg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hp_bg.add_child(hp_fg)
		_cg_bar.add_child(tab)


func _ring_bell() -> void:
	if _game == null:
		return
	var msg := _game.cmd_ring_bell()
	if not msg.is_empty():
		_show_toast(msg, true)


func _toggle_auto_repair() -> void:
	if _game == null:
		return
	var on := _game.toggle_auto_repair()
	_show_toast("Auto-Repair: %s" % ("ON" if on else "OFF"), on)


func _on_auto_repair_changed(_on: bool) -> void:
	_refresh_auto_repair_btn()


func _refresh_auto_repair_btn() -> void:
	if _command_column == null or _auto_repair_btn == null:
		return
	var on := _game != null and _game.auto_repair_enabled
	_command_column.set_toggle_badge(_auto_repair_btn, on)
	var dmg := _game.damaged_player_buildings_count() if _game != null else 0
	var dmg_txt := "\nDamaged idle buildings awaiting repair: %d" % dmg if dmg > 0 else ""
	_auto_repair_btn.tooltip_text = "Auto-Repair: %s (M)%s\nAutomatically repairs idle damaged TC & Defenses (and any enabled building) 4s after combat.\nRight-click a building's Repair tile to toggle per building." % ["ON" if on else "OFF", dmg_txt]


func _next_idle_villager() -> void:
	if _game == null:
		return
	var idle: Array[RTSUnit] = []
	for u in _game.local_units():
		if is_instance_valid(u) and u.unit_type == "villager" and u.is_idle():
			idle.append(u)
	if idle.is_empty():
		_show_toast("No idle Villagers")
		return
	_idle_cursor = (_idle_cursor + 1) % idle.size()
	var pick: RTSUnit = idle[_idle_cursor]
	var one: Array[RTSUnit] = [pick]
	_game.select_units(one)
	if _camera_rig != null:
		_camera_rig.jump_to(Vector2(pick.global_position.x, pick.global_position.z))


func _next_idle_military() -> void:
	if _game == null:
		return
	var idle := _game.idle_military_units()
	if idle.is_empty():
		_show_toast("No idle military units")
		return
	_idle_mil_cursor = (_idle_mil_cursor + 1) % idle.size()
	var pick: RTSUnit = idle[_idle_mil_cursor]
	var one: Array[RTSUnit] = [pick]
	_game.select_units(one)
	if _camera_rig != null:
		_camera_rig.jump_to(Vector2(pick.global_position.x, pick.global_position.z))


func _update_nameplate() -> void:
	var b: RTSBuilding = _game.selected_building if _game != null else null
	var cam := get_viewport().get_camera_3d()
	if b == null or b.data == null or cam == null:
		_nameplate.visible = false
		return
	var anchor := b.global_position + Vector3(0.0, 3.4, 0.0)
	if cam.is_position_behind(anchor):
		_nameplate.visible = false
		return
	var title := "%s  ·  Lv %d" % [b.data.display_name, b.level]
	if title != _last_nameplate_text:
		_last_nameplate_text = title
		_nameplate_title.text = title
		_nameplate.visible = true
		_nameplate.reset_size()
	else:
		_nameplate.visible = true
	_nameplate_bar.value = float(b.hp) / float(maxi(b.max_hp, 1))
	_nameplate.position = cam.unproject_position(anchor) - Vector2(_nameplate.size.x * 0.5, _nameplate.size.y)


# --------------------------------------------------------- inner widgets ----

class _Bar extends Control:
	var value: float = 1.0:
		set(v):
			value = clampf(v, 0.0, 1.0)
			queue_redraw()
	var fill: Color = HUDStyle.XP_GREEN
	var warn_low: bool = true

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.04, 0.035, 0.03, 1.0))
		var f := Rect2(Vector2(1, 1), Vector2((size.x - 2.0) * value, size.y - 2.0))
		var col := fill
		if warn_low and value < 0.35:
			col = HUDStyle.TEXT_BAD
		draw_rect(f, col)
		draw_rect(Rect2(f.position, Vector2(f.size.x, f.size.y * 0.4)), Color(1, 1, 1, 0.22))
		draw_rect(r, HUDStyle.GOLD_DIM, false, 1.0)


class _Diamond extends Control:
	var done: bool = false:
		set(v):
			done = v
			queue_redraw()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var c := size * 0.5
		var s := minf(size.x, size.y) * 0.5
		var outer := PackedVector2Array([c + Vector2(0, -s), c + Vector2(s, 0), c + Vector2(0, s), c + Vector2(-s, 0)])
		draw_colored_polygon(outer, HUDStyle.GOLD_DIM)
		var k := s - 2.0
		var inner := PackedVector2Array([c + Vector2(0, -k), c + Vector2(k, 0), c + Vector2(0, k), c + Vector2(-k, 0)])
		draw_colored_polygon(inner, HUDStyle.JADE if done else HUDStyle.GOLD_BRIGHT)
		if done:
			draw_polyline(PackedVector2Array([c + Vector2(-3, 0), c + Vector2(-1, 2.5), c + Vector2(3.5, -2.5)]), HUDStyle.TEXT, 1.6, true)


class _Portrait extends Control:
	## Stylised general bust inside a gold medallion with outer live HP and Qi/Jade arcs.
	var hp_ratio: float = 1.0:
		set(v):
			hp_ratio = clampf(v, 0.0, 1.0)
			queue_redraw()
	var qi_ratio: float = 0.72:
		set(v):
			qi_ratio = clampf(v, 0.0, 1.0)
			queue_redraw()

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_PASS
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND

	func _draw() -> void:
		var c := size * 0.5
		var r := minf(size.x, size.y) * 0.5
		draw_circle(c + Vector2(0, 2), r, Color(0, 0, 0, 0.45))
		draw_circle(c, r, HUDStyle.GOLD_DIM)
		draw_circle(c, r - 2.0, HUDStyle.GOLD_BRIGHT)
		draw_circle(c, r - 5.0, HUDStyle.LACQUER_LO)
		# Backdrop: jade dusk with a pale moon.
		draw_circle(c, r - 7.0, HUDStyle.JADE_DEEP)
		draw_circle(c + Vector2(r * 0.32, -r * 0.30), r * 0.30, Color(0.85, 0.80, 0.62, 0.35))
		var k := (r - 7.0) / 34.0
		var o := c
		var P := func(x: float, y: float) -> Vector2: return o + Vector2(x, y) * k
		# Clip-free bust: shoulders/robe.
		var robe := PackedVector2Array([P.call(-30, 34), P.call(-24, 16), P.call(-10, 9), P.call(0, 14), P.call(10, 9), P.call(24, 16), P.call(30, 34)])
		draw_colored_polygon(robe, Color(0.58, 0.12, 0.10))
		draw_colored_polygon(PackedVector2Array([P.call(-10, 9), P.call(0, 26), P.call(10, 9), P.call(4, 9), P.call(0, 16), P.call(-4, 9)]), Color(0.92, 0.86, 0.70))
		draw_line(P.call(-24, 16), P.call(-8, 30), HUDStyle.GOLD, 2.0 * k, true)
		draw_line(P.call(24, 16), P.call(8, 30), HUDStyle.GOLD, 2.0 * k, true)
		# Neck + face.
		draw_rect(Rect2(P.call(-4, 2), Vector2(8, 9) * k), Color(0.86, 0.68, 0.54))
		draw_set_transform(P.call(0, -6), 0.0, Vector2(1.0, 1.18))
		draw_circle(Vector2.ZERO, 10.0 * k, Color(0.95, 0.78, 0.64))
		draw_set_transform(Vector2.ZERO)
		# Hair: crown, side locks, top knot with red ribbon.
		var hair := Color(0.08, 0.06, 0.06)
		draw_colored_polygon(PackedVector2Array([P.call(-11, -6), P.call(-10, -15), P.call(-4, -20), P.call(5, -20), P.call(11, -14), P.call(11, -5), P.call(6, -13), P.call(-2, -12)]), hair)
		draw_colored_polygon(PackedVector2Array([P.call(-11, -8), P.call(-14, 10), P.call(-9, 6), P.call(-9, -4)]), hair)
		draw_colored_polygon(PackedVector2Array([P.call(11, -8), P.call(14, 10), P.call(9, 6), P.call(9, -4)]), hair)
		draw_circle(P.call(1, -23), 5.0 * k, hair)
		draw_line(P.call(4, -22), P.call(16, -28), Color(0.85, 0.16, 0.12), 2.6 * k, true)
		draw_line(P.call(4, -21), P.call(14, -16), Color(0.85, 0.16, 0.12), 2.2 * k, true)
		draw_circle(P.call(-1, -21), 1.6 * k, HUDStyle.GOLD_BRIGHT)
		# Eyes + brows.
		for sx in [-4.0, 4.0]:
			draw_line(P.call(sx - 2.2, -7.5), P.call(sx + 2.2, -7.5), hair, 1.2 * k, true)
			draw_circle(P.call(sx, -5), 1.1 * k, hair)
		draw_line(P.call(-1.5, 2), P.call(1.5, 2), Color(0.70, 0.30, 0.28), 1.2 * k, true)
		draw_arc(c, r - 5.0, 0, TAU, 48, HUDStyle.GOLD_DIM, 1.5, true)
		# Outer left HP arc + right Qi/Jade arc.
		var arc_r := r - 3.2
		draw_arc(c, arc_r, -PI * 0.5, -PI * 0.5 - PI * 0.85 * hp_ratio, 24, HUDStyle.XP_GREEN, 2.8, true)
		draw_arc(c, arc_r, -PI * 0.5, -PI * 0.5 + PI * 0.85 * qi_ratio, 24, Color(0.49, 0.89, 0.72), 2.8, true)


class _DynasticBanner extends Control:
	var _sigil_mats: Dictionary = {}

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var w := size.x
		var h := size.y
		if w <= 8.0 or h <= 8.0:
			return
		var tc := RTSGame.team_color(TeamColors.local_team)
		# Entire panel background is the team-colored war banner
		draw_rect(Rect2(0, 0, w, h), tc)
		draw_rect(Rect2(2, 2, w - 4, h - 4), Color(HUDStyle.GOLD, 0.55), false, 1.2)
		var f := HUDStyle.serif_bold()
		var sig_id := RTSGame.team_sigil(TeamColors.local_team)
		var sig_path := "res://assets/ui/sigils/%s.jpg" % sig_id
		var sig_tex := load(sig_path) as Texture2D if ResourceLoader.exists(sig_path) else null
		if sig_tex != null:
			var sz := w - 6.0
			var dst := Rect2((w - sz) * 0.5, (h - 24.0 - sz) * 0.5, sz, sz)
			var src := Rect2(sig_tex.get_width() * 0.04, sig_tex.get_height() * 0.10, sig_tex.get_width() * 0.44, sig_tex.get_height() * 0.80)
			if not _sigil_mats.has(sig_id):
				var sm := ShaderMaterial.new()
				var sh := Shader.new()
				sh.code = """shader_type canvas_item;
void fragment() {
	vec4 s = texture(TEXTURE, UV);
	float lum = dot(s.rgb, vec3(0.299, 0.587, 0.114));
	float sat = max(s.r, max(s.g, s.b)) - min(s.r, min(s.g, s.b));
	float bg = smoothstep(0.86, 0.96, lum) * (1.0 - smoothstep(0.05, 0.16, sat));
	COLOR = vec4(s.rgb, s.a * (1.0 - bg));
}
"""
				sm.shader = sh
				_sigil_mats[sig_id] = sm
			material = _sigil_mats[sig_id]
			draw_texture_rect_region(sig_tex, dst, src)
		else:
			var fallback_ch: String = {"european": "E", "steppe": "S"}.get(RTSGame.team_settlement(TeamColors.local_team), "秦")
			draw_string(f, Vector2(0, h * 0.46), fallback_ch, HORIZONTAL_ALIGNMENT_CENTER, w, 24, HUDStyle.TEXT)
		draw_string(f, Vector2(0, h - 8), "STATS", HORIZONTAL_ALIGNMENT_CENTER, w, 9, HUDStyle.GOLD_BRIGHT)


class _TimelineChart extends Control:
	var samples: Array[Dictionary] = []
	var mode: String = "resources"
	var show_enemy: bool = false
	var swap_sides: bool = false
	var _hover_idx: int = -1

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _notification(what: int) -> void:
		if what == NOTIFICATION_MOUSE_EXIT:
			if _hover_idx != -1:
				_hover_idx = -1
				queue_redraw()

	func _gui_input(ev: InputEvent) -> void:
		if ev is InputEventMouseMotion:
			var pad_l := 52.0
			var pad_r := 20.0
			var pw := maxf(20.0, size.x - pad_l - pad_r)
			var mx: float = (ev as InputEventMouseMotion).position.x
			if samples.is_empty() or mx < pad_l or mx > pad_l + pw:
				if _hover_idx != -1:
					_hover_idx = -1
					queue_redraw()
				return
			var max_t := 60.0
			for s in samples:
				max_t = maxf(max_t, float(s.get("t", 0.0)))
			var target_t := ((mx - pad_l) / pw) * max_t
			var best_idx := 0
			var best_diff := 999999.0
			for i in range(samples.size()):
				var dt := absf(float(samples[i].get("t", 0.0)) - target_t)
				if dt < best_diff:
					best_diff = dt
					best_idx = i
			if best_idx != _hover_idx:
				_hover_idx = best_idx
				queue_redraw()

	func _draw_dashed_polyline(pts: PackedVector2Array, col: Color, w: float, dash_len: float = 7.0, gap_len: float = 4.0) -> void:
		if pts.size() < 2:
			return
		var is_drawing := true
		var remaining := dash_len
		for i in range(pts.size() - 1):
			var p0 := pts[i]
			var p1 := pts[i + 1]
			var dist := p0.distance_to(p1)
			if dist < 0.5:
				continue
			var dir := (p1 - p0) / dist
			var cur := 0.0
			while cur < dist:
				var step := minf(remaining, dist - cur)
				var seg_start := p0 + dir * cur
				var seg_end := p0 + dir * (cur + step)
				if is_drawing:
					draw_line(seg_start, seg_end, col, w, true)
				cur += step
				remaining -= step
				if remaining <= 0.001:
					is_drawing = not is_drawing
					remaining = dash_len if is_drawing else gap_len

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.05, 0.045, 0.035, 1.0), true)
		draw_rect(r, Color(HUDStyle.GOLD_DIM, 0.7), false, 1.0)
		var pad_l := 52.0
		var pad_r := 20.0
		var pad_t := 32.0
		var pad_b := 28.0
		var pw := maxf(20.0, size.x - pad_l - pad_r)
		var ph := maxf(20.0, size.y - pad_t - pad_b)
		var ox := pad_l
		var oy := pad_t + ph
		for i in range(4):
			var gy := pad_t + ph * float(i) / 3.0
			draw_line(Vector2(ox, gy), Vector2(ox + pw, gy), Color(HUDStyle.GOLD_DIM, 0.22), 1.0)
		draw_line(Vector2(ox, pad_t), Vector2(ox, oy), HUDStyle.GOLD_DIM, 1.2)
		draw_line(Vector2(ox, oy), Vector2(ox + pw, oy), HUDStyle.GOLD_DIM, 1.2)

		var max_t := 60.0
		for s in samples:
			max_t = maxf(max_t, float(s.get("t", 0.0)))
		var f := HUDStyle.serif_bold()

		if samples.is_empty():
			draw_string(f, Vector2(ox + pw * 0.3, oy - ph * 0.45), "Recording match timeline data...", HORIZONTAL_ALIGNMENT_CENTER, -1, 13, HUDStyle.TEXT_MUTED)
			draw_string(f, Vector2(ox, oy + 16), "0:00", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, HUDStyle.TEXT_MUTED)
			return

		var hover_sample: Dictionary = samples[_hover_idx] if (_hover_idx >= 0 and _hover_idx < samples.size()) else {}
		var hover_x := -1.0
		if not hover_sample.is_empty():
			hover_x = ox + (float(hover_sample.get("t", 0.0)) / max_t) * pw
			draw_line(Vector2(hover_x, pad_t), Vector2(hover_x, oy), Color(HUDStyle.GOLD_BRIGHT, 0.45), 1.0)

		if mode == "combined":
			var k_res := "e_resources" if swap_sides else "resources"
			var k_vil := "e_villagers" if swap_sides else "villagers"
			var k_mil := "e_military" if swap_sides else "military"
			var k_e_res := "resources" if swap_sides else "e_resources"
			var k_e_vil := "villagers" if swap_sides else "e_villagers"
			var k_e_mil := "military" if swap_sides else "e_military"
			var max_pop := 10.0
			var max_res := 500.0
			for s in samples:
				max_pop = maxf(max_pop, maxf(float(s.get(k_vil, 0)), float(s.get(k_mil, 0))) * 1.15)
				max_res = maxf(max_res, float(s.get(k_res, 0)) * 1.1)
				if show_enemy:
					max_pop = maxf(max_pop, maxf(float(s.get(k_e_vil, 0)), float(s.get(k_e_mil, 0))) * 1.15)
					max_res = maxf(max_res, float(s.get(k_e_res, 0)) * 1.1)
			var pts_res := PackedVector2Array()
			var pts_vil := PackedVector2Array()
			var pts_mil := PackedVector2Array()
			var pts_e_res := PackedVector2Array()
			var pts_e_vil := PackedVector2Array()
			var pts_e_mil := PackedVector2Array()
			for s in samples:
				var x := ox + (float(s.get("t", 0.0)) / max_t) * pw
				pts_res.append(Vector2(x, oy - (float(s.get(k_res, 0)) / max_res) * ph))
				pts_vil.append(Vector2(x, oy - (float(s.get(k_vil, 0)) / max_pop) * ph))
				pts_mil.append(Vector2(x, oy - (float(s.get(k_mil, 0)) / max_pop) * ph))
				if show_enemy:
					pts_e_res.append(Vector2(x, oy - (float(s.get(k_e_res, 0)) / max_res) * ph))
					pts_e_vil.append(Vector2(x, oy - (float(s.get(k_e_vil, 0)) / max_pop) * ph))
					pts_e_mil.append(Vector2(x, oy - (float(s.get(k_e_mil, 0)) / max_pop) * ph))

			# Draw You (Solid)
			if pts_res.size() >= 2:
				draw_polyline(pts_res, HUDStyle.GOLD_BRIGHT, 2.4, true)
				draw_polyline(pts_vil, HUDStyle.JADE, 2.4, true)
				draw_polyline(pts_mil, HUDStyle.TEXT_BAD, 2.4, true)
			elif pts_res.size() == 1:
				draw_circle(pts_res[0], 3.5, HUDStyle.GOLD_BRIGHT)
				draw_circle(pts_vil[0], 3.5, HUDStyle.JADE)
				draw_circle(pts_mil[0], 3.5, HUDStyle.TEXT_BAD)

			# Draw Enemy (Dashed)
			if show_enemy:
				if pts_e_res.size() >= 2:
					_draw_dashed_polyline(pts_e_res, Color(1.0, 0.82, 0.45, 0.85), 2.0, 7.0, 4.0)
					_draw_dashed_polyline(pts_e_vil, Color(0.55, 0.93, 0.72, 0.85), 2.0, 7.0, 4.0)
					_draw_dashed_polyline(pts_e_mil, Color(0.98, 0.55, 0.55, 0.85), 2.0, 7.0, 4.0)
				elif not pts_e_res.is_empty():
					draw_circle(pts_e_res[0], 3.0, Color(1.0, 0.82, 0.45))
					draw_circle(pts_e_vil[0], 3.0, Color(0.55, 0.93, 0.72))
					draw_circle(pts_e_mil[0], 3.0, Color(0.98, 0.55, 0.55))

			# Draw hover points
			if hover_x >= 0.0 and _hover_idx < pts_res.size():
				draw_circle(pts_res[_hover_idx], 4.5, HUDStyle.GOLD_BRIGHT)
				draw_circle(pts_vil[_hover_idx], 4.5, HUDStyle.JADE)
				draw_circle(pts_mil[_hover_idx], 4.5, HUDStyle.TEXT_BAD)
				if show_enemy and _hover_idx < pts_e_res.size():
					draw_circle(pts_e_res[_hover_idx], 4.0, Color(1.0, 0.82, 0.45))
					draw_circle(pts_e_vil[_hover_idx], 4.0, Color(0.55, 0.93, 0.72))
					draw_circle(pts_e_mil[_hover_idx], 4.0, Color(0.98, 0.55, 0.55))

			# Header / Legend
			if not hover_sample.is_empty():
				var h_txt := "[%s] You: %d Res · %d Vils · %d Mil" % [
					HUDAgePlate.format_time(float(hover_sample.get("t", 0.0))),
					int(hover_sample.get(k_res, 0)),
					int(hover_sample.get(k_vil, 0)),
					int(hover_sample.get(k_mil, 0))
				]
				if show_enemy:
					h_txt += "   │   AI: %d Res · %d Vils · %d Mil" % [
						int(hover_sample.get(k_e_res, 0)),
						int(hover_sample.get(k_e_vil, 0)),
						int(hover_sample.get(k_e_mil, 0))
					]
				draw_string(f, Vector2(ox + 8, 18), h_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, HUDStyle.GOLD_BRIGHT)
			else:
				draw_circle(Vector2(ox + 8, 14), 4.0, HUDStyle.GOLD_BRIGHT)
				draw_string(f, Vector2(ox + 16, 18), "Resources (Res)", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, HUDStyle.GOLD_BRIGHT)
				draw_circle(Vector2(ox + 130, 14), 4.0, HUDStyle.JADE)
				draw_string(f, Vector2(ox + 138, 18), "Villagers (Pop)", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.55, 0.93, 0.72))
				draw_circle(Vector2(ox + 245, 14), 4.0, HUDStyle.TEXT_BAD)
				draw_string(f, Vector2(ox + 253, 18), "Military (Pop)", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, HUDStyle.TEXT_BAD)
				if show_enemy:
					draw_string(f, Vector2(ox + pw - 230, 18), "── You (Solid)   - - - Enemy (Dashed)", HORIZONTAL_ALIGNMENT_RIGHT, 230, 11, HUDStyle.TEXT_MUTED)

			draw_string(f, Vector2(4, pad_t + 10), str(int(max_res)), HORIZONTAL_ALIGNMENT_LEFT, 44, 9, HUDStyle.GOLD_BRIGHT)
			draw_string(f, Vector2(4, pad_t + ph * 0.5 + 4), "%d Pop" % int(round(max_pop * 0.5)), HORIZONTAL_ALIGNMENT_LEFT, 44, 9, Color(0.55, 0.93, 0.72))
		else:
			var y_key := ("e_" + mode) if swap_sides else mode
			var e_key := mode if swap_sides else ("e_" + mode)
			var max_val := 500.0 if mode == "resources" else 10.0
			for s in samples:
				max_val = maxf(max_val, float(s.get(y_key, 0)) * 1.15)
				if show_enemy:
					max_val = maxf(max_val, float(s.get(e_key, 0)) * 1.15)
			var pts_you := PackedVector2Array()
			var pts_ai := PackedVector2Array()
			for s in samples:
				var x := ox + (float(s.get("t", 0.0)) / max_t) * pw
				pts_you.append(Vector2(x, oy - (float(s.get(y_key, 0)) / max_val) * ph))
				if show_enemy:
					pts_ai.append(Vector2(x, oy - (float(s.get(e_key, 0)) / max_val) * ph))

			var col_you: Color = HUDStyle.GOLD_BRIGHT
			var col_ai: Color = Color(0.95, 0.42, 0.42)
			if mode == "military":
				col_you = HUDStyle.TEXT_BAD
				col_ai = Color(1.0, 0.65, 0.22)
			elif mode == "villagers":
				col_you = HUDStyle.JADE
				col_ai = Color(0.38, 0.78, 1.0)

			if pts_you.size() >= 2:
				draw_polyline(pts_you, col_you, 2.6, true)
			elif pts_you.size() == 1:
				draw_circle(pts_you[0], 4.0, col_you)

			if show_enemy:
				if pts_ai.size() >= 2:
					_draw_dashed_polyline(pts_ai, col_ai, 2.2, 7.0, 4.0)
				elif not pts_ai.is_empty():
					draw_circle(pts_ai[0], 4.0, col_ai)

			if hover_x >= 0.0 and _hover_idx < pts_you.size():
				draw_circle(pts_you[_hover_idx], 5.0, col_you)
				if show_enemy and _hover_idx < pts_ai.size():
					draw_circle(pts_ai[_hover_idx], 4.5, col_ai)

			var m_title := mode.capitalize()
			if not hover_sample.is_empty():
				var h_txt := "[%s]  You: %d" % [HUDAgePlate.format_time(float(hover_sample.get("t", 0.0))), int(hover_sample.get(y_key, 0))]
				if show_enemy:
					h_txt += "   │   Enemy: %d" % int(hover_sample.get(e_key, 0))
				draw_string(f, Vector2(ox + 8, 18), h_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, HUDStyle.GOLD_BRIGHT)
			else:
				var last_s: Dictionary = samples[samples.size() - 1]
				var y_val := int(last_s.get(y_key, 0))
				draw_circle(Vector2(ox + 8, 14), 4.0, col_you)
				draw_string(f, Vector2(ox + 16, 18), "─── You: %d (%s)" % [y_val, m_title], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col_you)
				if show_enemy:
					var ai_val := int(last_s.get(e_key, 0))
					draw_circle(Vector2(ox + 195, 14), 4.0, col_ai)
					draw_string(f, Vector2(ox + 203, 18), "- - - Enemy: %d (%s)" % [ai_val, m_title], HORIZONTAL_ALIGNMENT_LEFT, -1, 11, col_ai)

			draw_string(f, Vector2(4, pad_t + 10), str(int(ceil(max_val))), HORIZONTAL_ALIGNMENT_LEFT, 44, 9, HUDStyle.TEXT_MUTED)
			draw_string(f, Vector2(4, pad_t + ph * 0.5 + 4), str(int(round(max_val * 0.5))), HORIZONTAL_ALIGNMENT_LEFT, 44, 9, HUDStyle.TEXT_MUTED)

		var mt := int(max_t)
		draw_string(f, Vector2(ox, oy + 16), "0:00", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, HUDStyle.TEXT_MUTED)
		draw_string(f, Vector2(ox + pw - 64, oy + 16), HUDAgePlate.format_time(float(mt)), HORIZONTAL_ALIGNMENT_RIGHT, 64, 10, HUDStyle.TEXT_MUTED)


class _MarqueeOverlay extends Control:
	var game: RTSGame

	func _draw() -> void:
		if game == null or not game.is_box_selecting:
			return
		var rect := Rect2(game.box_start, game.box_end - game.box_start).abs()
		if rect.size.length() < 4.0:
			return
		draw_rect(rect, Color(0.22, 0.80, 0.52, 0.16), true)
		draw_rect(rect, HUDStyle.GOLD_BRIGHT, false, 1.5)


# ---------------------------------------------------------------- tech tree ----

## The Imperial Tech Tree (T): HUDTechTree draws data/research.json in an AoE-style layout,
## inside a scroll view on the parchment-lacquer panel.
func _build_tech_tree() -> void:
	_tech_tree_panel = PanelContainer.new()
	_tech_tree_panel.visible = false
	_tech_tree_panel.anchor_left = 0.035
	_tech_tree_panel.anchor_right = 0.965
	_tech_tree_panel.anchor_top = 0.045
	_tech_tree_panel.anchor_bottom = 0.955
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.09, 0.08, 0.06, 0.97)
	sb.border_color = Color(0.79, 0.63, 0.29, 1.0)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(14)
	_tech_tree_panel.add_theme_stylebox_override("panel", sb)
	_root.add_child(_tech_tree_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_tech_tree_panel.add_child(v)
	var head := HBoxContainer.new()
	v.add_child(head)
	var title := HUDStyle.label("Imperial Tech Tree (T)", 22, HUDStyle.GOLD_BRIGHT, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close := Button.new()
	close.icon = load("res://assets/ui/hud/icon_close.svg") as Texture2D
	close.expand_icon = true
	close.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	close.custom_minimum_size = Vector2(30, 30)
	close.pressed.connect(func() -> void: _toggle_tech_tree())
	head.add_child(close)
	# Category tabs: each shows only its buildings' research, so the tree fits without scrolling.
	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 8)
	v.add_child(tabs)
	var groups := {"Economy": ["TC", "HS", "MI", "LC", "MC"], "Military": ["BA", "SB"]}
	var tab_btns: Dictionary = {}
	for gname in groups:
		var btn := Button.new()
		btn.text = gname
		btn.toggle_mode = true
		btn.custom_minimum_size = Vector2(130, 34)
		tabs.add_child(btn)
		tab_btns[gname] = btn
		btn.pressed.connect(func() -> void:
			for other in tab_btns:
				tab_btns[other].button_pressed = (other == gname)
			_tech_tree.set_buildings(groups[gname]))
	(tab_btns["Economy"] as Button).button_pressed = true
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	v.add_child(scroll)
	_tech_tree = HUDTechTree.new()
	scroll.add_child(_tech_tree)
	_tech_tree.setup(_game)
	_tech_tree.set_buildings(groups["Economy"])


func _toggle_tech_tree() -> void:
	if _tech_tree_panel == null:
		return
	_tech_tree_panel.visible = not _tech_tree_panel.visible
	if _tech_btn != null:
		_tech_btn.button_pressed = _tech_tree_panel.visible
	if _tech_tree_panel.visible:
		_refresh_tech_tree()


func _refresh_tech_tree() -> void:
	if _tech_tree != null:
		_tech_tree.queue_redraw()


# ---------------------------------------------------------- AI inspector ----

const RTSAIMemory := preload("res://scripts/rts/ai/rts_ai_memory.gd")

const AI_STYLE_LIST := [
	["adaptive", "Adaptive"],
	["random", "Random"],
	["balanced", "Balanced"],
	["rush", "Rush"],
	["aggressive", "Aggressive"],
	["defensive", "Defensive"],
	["turtle", "Turtle"],
	["boom", "Boom"],
]


func _build_ai_inspector() -> void:
	_ai_panel = PanelContainer.new()
	_ai_panel.visible = false
	_ai_panel.anchor_left = 0.5
	_ai_panel.anchor_right = 0.5
	_ai_panel.offset_left = -410
	_ai_panel.offset_right = 410
	_ai_panel.offset_top = 86
	_ai_panel.offset_bottom = 468
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.08, 0.07, 0.055, 0.94)
	sb.border_color = HUDStyle.GOLD
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(12)
	_ai_panel.add_theme_stylebox_override("panel", sb)
	_root.add_child(_ai_panel)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	_ai_panel.add_child(v)

	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	v.add_child(hdr)
	var title := HUDStyle.label("AI Brain Inspector (F4)  ·  Arena Telemetry", 15, HUDStyle.GOLD_BRIGHT, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	_ai_fog_btn = Button.new()
	_ai_fog_btn.custom_minimum_size = Vector2(118, 26)
	_ai_fog_btn.focus_mode = Control.FOCUS_NONE
	_ai_fog_btn.pressed.connect(func() -> void:
		if _game != null and _game.fog != null:
			_game.fog.revealed = not _game.fog.revealed
			var idx := _settings_menu.get_item_index(4)
			if idx >= 0:
				_settings_menu.set_item_checked(idx, _game.fog.revealed)
			_refresh_ai_inspector())
	hdr.add_child(_ai_fog_btn)

	var reset_mem_btn := Button.new()
	reset_mem_btn.text = "Reset Mem"
	reset_mem_btn.tooltip_text = "Clear cross-round AI learning memory (logs/ai_memory.json)"
	reset_mem_btn.custom_minimum_size = Vector2(88, 26)
	reset_mem_btn.focus_mode = Control.FOCUS_NONE
	reset_mem_btn.pressed.connect(func() -> void:
		RTSAIMemory.reset_memory()
		if _game != null:
			if _game.player_ai is RTSEnemyCommander:
				(_game.player_ai as RTSEnemyCommander)._memory_note = ""
			if _game.enemy_ai is RTSEnemyCommander:
				(_game.enemy_ai as RTSEnemyCommander)._memory_note = ""
		_refresh_ai_inspector()
		_show_toast("AI learning memory cleared", true))
	hdr.add_child(reset_mem_btn)

	var export_btn := Button.new()
	export_btn.text = "Export Log"
	export_btn.tooltip_text = "Write post-mortem telemetry & anomaly report to logs/ai_postmortem_summary.md"
	export_btn.custom_minimum_size = Vector2(96, 26)
	export_btn.focus_mode = Control.FOCUS_NONE
	export_btn.pressed.connect(func() -> void:
		if _game != null:
			if _game.ai_logger == null and _game.has_method("_ensure_ai_logger"):
				_game._ensure_ai_logger()
			if _game.ai_logger != null and _game.ai_logger.has_method("flush_summary"):
				var out_p := str(_game.ai_logger.flush_summary("manual"))
				print("AI Post-Mortem exported: ", out_p)
				_show_toast("Saved logs/ai_postmortem_summary.md", true))
	hdr.add_child(export_btn)

	var close_b := Button.new()
	close_b.icon = load("res://assets/ui/hud/icon_close.svg") as Texture2D
	close_b.expand_icon = true
	close_b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	close_b.focus_mode = Control.FOCUS_NONE
	close_b.custom_minimum_size = Vector2(28, 26)
	close_b.pressed.connect(_toggle_ai_inspector)
	hdr.add_child(close_b)

	var cols := HBoxContainer.new()
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_theme_constant_override("separation", 12)
	v.add_child(cols)

	# Left column: Player Side (Human / AI Auto-Play)
	var p_card := _inspector_card(Color(0.32, 0.65, 0.95, 0.55))
	cols.add_child(p_card)
	var pv := VBoxContainer.new()
	pv.add_theme_constant_override("separation", 6)
	pv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pv.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p_card.add_child(pv)

	var p_bar := HBoxContainer.new()
	p_bar.add_theme_constant_override("separation", 6)
	pv.add_child(p_bar)
	p_bar.add_child(HUDStyle.label("PLAYER", 13, Color(0.55, 0.85, 1.0), true))

	_ai_p_toggle_btn = Button.new()
	_ai_p_toggle_btn.focus_mode = Control.FOCUS_NONE
	_ai_p_toggle_btn.custom_minimum_size = Vector2(92, 24)
	_ai_p_toggle_btn.pressed.connect(_toggle_player_ai_runtime)
	p_bar.add_child(_ai_p_toggle_btn)

	_ai_p_style_opt = OptionButton.new()
	_ai_p_style_opt.focus_mode = Control.FOCUS_NONE
	_ai_p_style_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in AI_STYLE_LIST.size():
		_ai_p_style_opt.add_item(AI_STYLE_LIST[i][1], i)
	_ai_p_style_opt.item_selected.connect(func(idx: int) -> void:
		if idx >= 0 and idx < AI_STYLE_LIST.size():
			var st: String = AI_STYLE_LIST[idx][0]
			RTSGame.player_ai_style = st
			if _game != null and _game.player_ai != null and _game.player_ai.has_method("set_personality"):
				_game.player_ai.set_personality(st)
			_refresh_ai_inspector())
	p_bar.add_child(_ai_p_style_opt)

	_ai_p_push_btn = Button.new()
	_ai_p_push_btn.text = "Push"
	_ai_p_push_btn.tooltip_text = "Force Player AI to launch an offensive wave now"
	_ai_p_push_btn.focus_mode = Control.FOCUS_NONE
	_ai_p_push_btn.custom_minimum_size = Vector2(54, 24)
	_ai_p_push_btn.pressed.connect(func() -> void:
		if _game != null and _game.player_ai != null and _game.player_ai.has_method("launch_attack_now"):
			_game.player_ai.launch_attack_now()
			_refresh_ai_inspector())
	p_bar.add_child(_ai_p_push_btn)

	_ai_p_body = HUDStyle.label("", 12, HUDStyle.TEXT)
	_ai_p_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ai_p_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ai_p_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	pv.add_child(_ai_p_body)

	# Right column: Enemy AI
	var e_card := _inspector_card(Color(0.95, 0.35, 0.32, 0.55))
	cols.add_child(e_card)
	var ev := VBoxContainer.new()
	ev.add_theme_constant_override("separation", 6)
	ev.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ev.size_flags_vertical = Control.SIZE_EXPAND_FILL
	e_card.add_child(ev)

	var e_bar := HBoxContainer.new()
	e_bar.add_theme_constant_override("separation", 6)
	ev.add_child(e_bar)
	e_bar.add_child(HUDStyle.label("ENEMY AI", 13, Color(1.0, 0.58, 0.54), true))

	_ai_e_style_opt = OptionButton.new()
	_ai_e_style_opt.focus_mode = Control.FOCUS_NONE
	_ai_e_style_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in AI_STYLE_LIST.size():
		_ai_e_style_opt.add_item(AI_STYLE_LIST[i][1], i)
	_ai_e_style_opt.item_selected.connect(func(idx: int) -> void:
		if idx >= 0 and idx < AI_STYLE_LIST.size():
			var st: String = AI_STYLE_LIST[idx][0]
			if _game != null and _game.enemy_ai != null and _game.enemy_ai.has_method("set_personality"):
				_game.enemy_ai.set_personality(st)
			_refresh_ai_inspector())
	e_bar.add_child(_ai_e_style_opt)

	var e_push_btn := Button.new()
	e_push_btn.text = "Push"
	e_push_btn.tooltip_text = "Force Enemy AI to launch an offensive wave now"
	e_push_btn.focus_mode = Control.FOCUS_NONE
	e_push_btn.custom_minimum_size = Vector2(54, 24)
	e_push_btn.pressed.connect(func() -> void:
		if _game != null and _game.raids != null:
			_game.raids.spawn_wave_now()
			_refresh_ai_inspector())
	e_bar.add_child(e_push_btn)

	_ai_e_body = HUDStyle.label("", 12, HUDStyle.TEXT)
	_ai_e_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ai_e_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ai_e_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	ev.add_child(_ai_e_body)

	var human_side2 := _game != null and _game.local_team_id() != TeamColors.PLAYER
	if not RTSGame.is_campaign() and RTSGame.player_ai_enabled and not human_side2:
		_ai_panel.visible = true
		if _ai_btn != null:
			_ai_btn.set_pressed_no_signal(true)
		_refresh_ai_inspector()


func _inspector_card(border_col: Color) -> PanelContainer:
	var c := PanelContainer.new()
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.11, 0.095, 0.075, 0.90)
	sb.border_color = border_col
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.set_content_margin_all(8)
	c.add_theme_stylebox_override("panel", sb)
	return c


## AI-vs-AI controls (×4, ×8, AI inspector) only when the player side is AI-driven or on a
## dev map; F4 still opens the inspector anywhere outside campaigns.
func _refresh_arena_controls() -> void:
	var is_mp := _game != null and _game.is_multiplayer_match()
	var dev := _game != null and _game.map_data != null and _game.map_data.dev_tools and not is_mp
	var show := (RTSGame.player_ai_enabled and (_game == null or _game.local_team_id() == TeamColors.PLAYER) and not is_mp) or dev
	for b in _arena_btns:
		if is_instance_valid(b):
			b.visible = show
	if not show and _speed > 3:
		_set_speed(1)
	_fit_top_bar.call_deferred()


## Keeps the top-right group clear of the resource bar: when they would overlap, the Wave
## pill drops to a second row under the Age plate.
func _fit_top_bar() -> void:
	if _top_right_box == null or _resource_bar == null or _raid_plate == null:
		return
	if _raid_row2 == null:
		_raid_row2 = HBoxContainer.new()
		_raid_row2.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_raid_row2.anchor_left = 1.0
		_raid_row2.anchor_right = 1.0
		_raid_row2.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		_raid_row2.offset_right = -10
		_raid_row2.offset_top = 50
		_root.add_child(_raid_row2)
	# Start from the full layout, then give way step by step until it clears the resource bar:
	# 1. the Wave pill drops to a second row, 2. the Age plate hides its name.
	if _raid_plate.get_parent() != _top_right_box:
		_raid_plate.reparent(_top_right_box, false)
		_top_right_box.move_child(_raid_plate, 0)
	if _age_plate != null:
		_age_plate.set_compact(false)
	var bar_end := _resource_bar.get_global_rect().end.x + 8.0
	var right_edge := get_viewport().get_visible_rect().size.x - 10.0
	var fits := func() -> bool: return right_edge - _top_right_box.get_combined_minimum_size().x >= bar_end
	var row2_used := false
	if not fits.call():
		_raid_plate.reparent(_raid_row2, false)
		row2_used = _raid_plate.visible
	if not fits.call() and _age_plate != null:
		_age_plate.set_compact(true)
	if _event_feed != null:
		_event_feed.offset_top = 104 if row2_used else 64


func _toggle_ai_inspector() -> void:
	if _ai_panel == null or RTSGame.is_campaign() or (_game != null and _game.is_multiplayer_match()):
		return
	_ai_panel.visible = not _ai_panel.visible
	if _ai_btn != null:
		_ai_btn.set_pressed_no_signal(_ai_panel.visible)
	if _ai_panel.visible:
		_refresh_ai_inspector()


func _toggle_player_ai_runtime() -> void:
	if _game == null or RTSGame.is_campaign() or _game.is_multiplayer_match():
		return
	var next := not RTSGame.player_ai_enabled
	_game.set_player_ai(next)
	_refresh_arena_controls()
	if next and _game.local_team_id() == TeamColors.PLAYER and _game.fog != null and not _game.fog.revealed:
		_game.fog.revealed = true
		var f_idx := _settings_menu.get_item_index(4)
		if f_idx >= 0:
			_settings_menu.set_item_checked(f_idx, true)
	var p_idx := _settings_menu.get_item_index(10)
	if p_idx >= 0:
		_settings_menu.set_item_checked(p_idx, next)
	_show_toast("Player AI: %s" % ("ENABLED" if next else "HUMAN CONTROL"), next)
	if _ai_panel != null and _ai_panel.visible:
		_refresh_ai_inspector()


func _refresh_ai_inspector() -> void:
	if _ai_panel == null or _game == null:
		return
	if _ai_fog_btn != null and _game.fog != null:
		_ai_fog_btn.text = "Fog: Revealed" if _game.fog.revealed else "Fog: Normal"

	var p_active := RTSGame.player_ai_enabled and _game.player_ai != null
	if _ai_p_toggle_btn != null:
		_ai_p_toggle_btn.text = "AI: ON" if p_active else "AI: OFF"
	if _ai_p_push_btn != null:
		_ai_p_push_btn.disabled = not p_active
	if _ai_p_style_opt != null:
		var st_want := RTSGame.player_ai_style
		if p_active and _game.player_ai is RTSEnemyCommander:
			var p_cmd := _game.player_ai as RTSEnemyCommander
			st_want = p_cmd.requested_style_id if not p_cmd.requested_style_id.is_empty() else p_cmd.style_id
		for i in AI_STYLE_LIST.size():
			if AI_STYLE_LIST[i][0] == st_want:
				_ai_p_style_opt.select(i)
				break

	if _ai_p_body != null:
		var p_rm := _game.res_mgr_for(TeamColors.PLAYER)
		if p_active and _game.player_ai.has_method("debug_summary"):
			_ai_p_body.text = _format_commander_summary(_game.player_ai.debug_summary(), p_rm)
		else:
			var vils := _count_units_for("villager", TeamColors.PLAYER)
			var mil := maxi(0, _game.units.size() - vils)
			var age_n := p_rm.current_age if p_rm != null else 1
			var stock_txt := "F:%d  W:%d  S:%d  G:%d  J:%d" % [
				p_rm.food, p_rm.wood, p_rm.stone, p_rm.gold, p_rm.jade
			] if p_rm != null else ""
			_ai_p_body.text = "Human Manual Control (Age %s)\nVils: %d  ·  Military: %d\n%s\n\nClick 'AI: OFF' above or toggle Player AI in Menu (F10) to hand control to an AI Commander." % [
				HUDBuildingPanel.AGES[clampi(age_n - 1, 0, 4)], vils, mil, stock_txt
			]

	if _ai_e_style_opt != null and _game.enemy_ai is RTSEnemyCommander:
		var e_cmd := _game.enemy_ai as RTSEnemyCommander
		var e_st := e_cmd.requested_style_id if not e_cmd.requested_style_id.is_empty() else e_cmd.style_id
		for i in AI_STYLE_LIST.size():
			if AI_STYLE_LIST[i][0] == e_st:
				_ai_e_style_opt.select(i)
				break

	if _ai_e_body != null:
		var erm := _game.enemy_resource_manager()
		if _game.enemy_ai != null and _game.enemy_ai.has_method("debug_summary"):
			_ai_e_body.text = _format_commander_summary(_game.enemy_ai.debug_summary(), erm)
		elif _game.raids != null:
			_ai_e_body.text = "Scripted Raider Waves\nWave: %d  ·  Status: %s" % [
				_game.raids.wave, "Over" if _game.raids.over else "Active"
			]


static func _format_commander_summary(d: Dictionary, rm: ResourceManager) -> String:
	var age_i := clampi(int(d.get("age", 1)), 1, 5)
	var stock_line := ""
	if rm != null:
		stock_line = "Stock  F:%d  W:%d  S:%d  G:%d  J:%d  (Pop %d/%d)" % [
			rm.food, rm.wood, rm.stone, rm.gold, rm.jade, rm.pop_used, rm.pop_cap
		]
	var gr: Dictionary = d.get("gather_ratios", {})
	var ratio_line := "Gather  F:%d%%  W:%d%%  S:%d%%  G:%d%%" % [
		roundi(float(gr.get("food", 0.0)) * 100.0),
		roundi(float(gr.get("wood", 0.0)) * 100.0),
		roundi(float(gr.get("stone", 0.0)) * 100.0),
		roundi(float(gr.get("gold", 0.0)) * 100.0),
	]
	var aw: Dictionary = d.get("desired_army_weights", {})
	var army_line := "Mix  Inf:%d%%  Cav:%d%%  Rng:%d%%  Sge:%d%%  Mnk:%d%%" % [
		roundi(float(aw.get("infantry", 0.0)) * 100.0),
		roundi(float(aw.get("cavalry", 0.0)) * 100.0),
		roundi(float(aw.get("ranged", 0.0)) * 100.0),
		roundi(float(aw.get("siege", 0.0)) * 100.0),
		roundi(float(aw.get("monk", 0.0)) * 100.0),
	]
	var build_str := str(d.get("priority_building", ""))
	if build_str.is_empty():
		build_str = "None"
	var res_parts := PackedStringArray()
	var rc: Dictionary = d.get("reserved_cost", {})
	for k in rc.keys():
		res_parts.append("%s:%d" % [str(k).substr(0, 1).to_upper(), int(rc[k])])
	var res_txt := ", ".join(res_parts) if not res_parts.is_empty() else "—"
	var sqs: Dictionary = d.get("squads", {})
	var sq_parts := PackedStringArray()
	for m in ["defend_base", "eco_harass", "flank_attack", "siege_push"]:
		var sq: Dictionary = sqs.get(m, {})
		var short_m := "Def" if m == "defend_base" else ("Har" if m == "eco_harass" else ("Flk" if m == "flank_attack" else "Push"))
		sq_parts.append("%s:%d(%s)" % [short_m, int(sq.get("size", 0)), str(sq.get("target", "Idle"))])
	var alert_txt := " [UNDER ATTACK]" if bool(d.get("under_attack", false)) else (" [DEFEATED]" if bool(d.get("defeated", false)) else "")
	var req_st := str(d.get("requested_style_id", ""))
	var st_lbl := str(d.get("style_label", ""))
	var st_id := str(d.get("style_id", ""))
	var style_disp := "%s→%s" % [req_st.capitalize(), st_lbl] if (req_st in ["adaptive", "random"] and req_st != st_id) else st_lbl
	var piv := str(d.get("pivoted_from", ""))
	if not piv.is_empty():
		style_disp += " (from %s)" % piv.capitalize()
	var doc_lbl := str(d.get("doctrine_label", "Standard"))
	var gen_n := int(d.get("generation", 0))
	var gen_txt := " · Gen #%d" % gen_n if gen_n > 0 else ""
	var wave_txt := " · Siege Muster" if bool(d.get("siege_muster_waiting", false)) else (" · Wave: %s" % str(d.get("last_wave_archetype", "")).replace("_", " ").capitalize() if not str(d.get("last_wave_archetype", "")).is_empty() else "")
	var doc_line := "Doctrine: %s%s · AgeGuard: %d mil%s" % [doc_lbl, gen_txt, int(d.get("age_up_min_army", 5)), wave_txt]
	var mem_note := str(d.get("memory_note", ""))
	var note_line := ""
	if not mem_note.is_empty():
		if mem_note.length() > 74:
			mem_note = mem_note.substr(0, 71) + "..."
		note_line = "\nLearn: %s" % mem_note
	return "%s (%s) · Age %s · Vils %d/%d · Mil %d%s\n%s\n%s\n%s\nBuild: %s · AgeUp: %s · Reserve: %s\n%s\nSquads: %s%s" % [
		style_disp,
		str(d.get("difficulty_id", "normal")).capitalize(),
		HUDBuildingPanel.AGES[age_i - 1],
		int(d.get("villagers", 0)),
		int(d.get("target_villagers", 0)),
		int(d.get("military", 0)),
		alert_txt,
		doc_line,
		stock_line,
		ratio_line,
		build_str,
		"Yes" if bool(d.get("wants_age_up", false)) else "No",
		res_txt,
		army_line,
		" | ".join(sq_parts),
		note_line,
	]
