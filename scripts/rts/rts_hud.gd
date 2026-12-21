extends CanvasLayer
class_name RTSHUD

@export var commander_path: NodePath
@export var camera_rig_path: NodePath

const LACQUER_BG := Color(0.08, 0.07, 0.06, 0.90)
const GOLD_BORDER := Color(0.76, 0.60, 0.30, 0.95)
const JADE_ACCENT := Color(0.20, 0.56, 0.42, 0.95)
const TEXT_WARM := Color(0.95, 0.90, 0.78, 1.0)

var _commander: RTSCommander
var _camera_rig: RTSCamera
var _marquee: Control
var _minimap: Control
var _pop_label: Label
var _timer_label: Label
var _sel_title: Label
var _sel_detail: Label
var _elapsed: float = 0.0
var _paused: bool = false


func _ready() -> void:
	_commander = get_node_or_null(commander_path) as RTSCommander
	_camera_rig = get_node_or_null(camera_rig_path) as RTSCamera
	if _commander != null:
		_commander.selection_changed.connect(_on_selection_changed)

	_build_marquee_overlay()
	_build_top_left_bar()
	_build_top_right_bar()
	_build_bottom_left_minimap()
	_build_bottom_center_panel()
	_build_bottom_right_banner()
	_on_selection_changed([])


func _process(delta: float) -> void:
	if not _paused:
		_elapsed += delta
	if _timer_label != null:
		var mins := int(_elapsed) / 60
		var secs := int(_elapsed) % 60
		_timer_label.text = "Imperial Age   %02d:%02d" % [mins, secs]
	if _marquee != null:
		_marquee.queue_redraw()
	if _minimap != null:
		_minimap.queue_redraw()


func _make_panel_style(border_color: Color = GOLD_BORDER) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = LACQUER_BG
	sb.border_color = border_color
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 6
	sb.content_margin_bottom = 6
	return sb


func _build_marquee_overlay() -> void:
	_marquee = _MarqueeDrawer.new()
	_marquee.commander = _commander
	_marquee.set_anchors_preset(Control.PRESET_FULL_RECT)
	_marquee.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_marquee)


func _build_top_left_bar() -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _make_panel_style())
	panel.position = Vector2(12, 10)
	add_child(panel)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 14)
	panel.add_child(hbox)

	var crest := Label.new()
	crest.text = "THE JADE IMPERIUM"
	crest.add_theme_color_override("font_color", GOLD_BORDER)
	hbox.add_child(crest)

	_pop_label = Label.new()
	_pop_label.text = "Units: 90 / 100   |   Selected: 0"
	_pop_label.add_theme_color_override("font_color", TEXT_WARM)
	hbox.add_child(_pop_label)


func _build_top_right_bar() -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _make_panel_style())
	panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	panel.offset_left = -360
	panel.offset_top = 10
	panel.offset_right = -12
	panel.offset_bottom = 48
	add_child(panel)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 8)
	panel.add_child(hbox)

	_timer_label = Label.new()
	_timer_label.text = "Imperial Age   00:00"
	_timer_label.add_theme_color_override("font_color", TEXT_WARM)
	_timer_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hbox.add_child(_timer_label)

	var pause_btn := Button.new()
	pause_btn.text = "||"
	pause_btn.pressed.connect(func() -> void:
		_paused = not _paused
		Engine.time_scale = 0.0 if _paused else 1.0
		pause_btn.text = ">" if _paused else "||"
	)
	hbox.add_child(pause_btn)

	var fast_btn := Button.new()
	fast_btn.text = "2x"
	fast_btn.pressed.connect(func() -> void:
		_paused = false
		pause_btn.text = "||"
		Engine.time_scale = 2.0 if Engine.time_scale < 1.5 else 1.0
	)
	hbox.add_child(fast_btn)

	var reset_btn := Button.new()
	reset_btn.text = "Reset"
	reset_btn.pressed.connect(func() -> void:
		Engine.time_scale = 1.0
		get_tree().reload_current_scene()
	)
	hbox.add_child(reset_btn)


func _build_bottom_left_minimap() -> void:
	var holder := PanelContainer.new()
	holder.add_theme_stylebox_override("panel", _make_panel_style(JADE_ACCENT))
	holder.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	holder.offset_left = 14
	holder.offset_top = -176
	holder.offset_right = 176
	holder.offset_bottom = -14
	add_child(holder)

	_minimap = _MinimapDrawer.new()
	_minimap.commander = _commander
	_minimap.camera_rig = _camera_rig
	_minimap.custom_minimum_size = Vector2(142, 142)
	holder.add_child(_minimap)


func _build_bottom_center_panel() -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _make_panel_style())
	panel.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	panel.offset_left = -310
	panel.offset_top = -126
	panel.offset_right = 310
	panel.offset_bottom = -12
	add_child(panel)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 14)
	panel.add_child(hbox)

	var info_box := VBoxContainer.new()
	info_box.custom_minimum_size = Vector2(230, 0)
	hbox.add_child(info_box)

	_sel_title = Label.new()
	_sel_title.add_theme_color_override("font_color", GOLD_BORDER)
	info_box.add_child(_sel_title)

	_sel_detail = Label.new()
	_sel_detail.add_theme_color_override("font_color", TEXT_WARM)
	_sel_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info_box.add_child(_sel_detail)

	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 8)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hbox.add_child(grid)

	_add_cmd_btn(grid, "Select All (Ctrl+A)", func() -> void:
		if _commander != null: _commander.select_all()
	)
	_add_cmd_btn(grid, "Infantry (30)", func() -> void:
		if _commander != null: _commander.select_by_type("infantry")
	)
	_add_cmd_btn(grid, "Ranged (30)", func() -> void:
		if _commander != null: _commander.select_by_type("ranged")
	)
	_add_cmd_btn(grid, "Cavalry (30)", func() -> void:
		if _commander != null: _commander.select_by_type("cavalry")
	)
	_add_cmd_btn(grid, "Stop (Esc Clear)", func() -> void:
		if _commander != null: _commander.stop_selected()
	)


func _build_bottom_right_banner() -> void:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _make_panel_style())
	panel.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	panel.offset_left = -92
	panel.offset_top = -126
	panel.offset_right = -14
	panel.offset_bottom = -12
	add_child(panel)

	var lbl := Label.new()
	lbl.text = "JADE\nBANNER"
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_color_override("font_color", GOLD_BORDER)
	panel.add_child(lbl)


func _add_cmd_btn(parent: Control, text: String, cb: Callable) -> void:
	var btn := Button.new()
	btn.text = text
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.size_flags_vertical = Control.SIZE_EXPAND_FILL
	btn.pressed.connect(cb)
	parent.add_child(btn)


func _on_selection_changed(selected: Array[RTSUnit]) -> void:
	var total := _commander.units.size() if _commander != null else 90
	if _pop_label != null:
		_pop_label.text = "Units: %d / 100   |   Selected: %d" % [total, selected.size()]

	if selected.is_empty():
		_sel_title.text = "No Units Selected"
		_sel_detail.text = "Left-click, double-click type, or drag to select.\nCtrl+A to select all 90. Right-click ground to move."
		return

	var inf_count := 0
	var rng_count := 0
	var cav_count := 0
	for u in selected:
		if u.unit_type == "cavalry":
			cav_count += 1
		elif u.unit_type == "ranged":
			rng_count += 1
		else:
			inf_count += 1

	if inf_count > 0 and rng_count == 0 and cav_count == 0:
		_sel_title.text = "Infantry  x%d" % inf_count
		_sel_detail.text = "Heavy Infantry  |  Speed 3.4\nRight-click ground to march in formation."
	elif rng_count > 0 and inf_count == 0 and cav_count == 0:
		_sel_title.text = "Ranged  x%d" % rng_count
		_sel_detail.text = "Gunpowder Ranged  |  Speed 3.3\nRight-click ground to march in formation."
	elif cav_count > 0 and inf_count == 0 and rng_count == 0:
		_sel_title.text = "Cavalry  x%d" % cav_count
		_sel_detail.text = "Shock Cavalry  |  Speed 5.6\nRight-click ground to ride in formation."
	else:
		_sel_title.text = "Imperial Army  x%d" % selected.size()
		_sel_detail.text = "Infantry: %d  |  Ranged: %d  |  Cavalry: %d\nRight-click ground to march in formation."


class _MarqueeDrawer extends Control:
	var commander: RTSCommander

	func _draw() -> void:
		if commander == null or not commander.is_box_selecting:
			return
		var rect := Rect2(commander.box_start, commander.box_end - commander.box_start).abs()
		if rect.size.length() < 4.0:
			return
		draw_rect(rect, Color(0.22, 0.80, 0.52, 0.18), true)
		draw_rect(rect, Color(0.78, 0.64, 0.30, 0.95), false, 2.0)


class _MinimapDrawer extends Control:
	var commander: RTSCommander
	var camera_rig: RTSCamera
	const MAP_HALF := 22.0

	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			if camera_rig != null:
				var mb := event as InputEventMouseButton
				var uv: Vector2 = (mb.position / size) - Vector2(0.5, 0.5)
				camera_rig.jump_to(uv * (MAP_HALF * 2.0))

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0.11, 0.16, 0.13, 1.0), true)
		var c := size * 0.5
		var diamond := PackedVector2Array([
			Vector2(c.x, 4),
			Vector2(size.x - 4, c.y),
			Vector2(c.x, size.y - 4),
			Vector2(4, c.y),
		])
		draw_polyline(diamond + PackedVector2Array([diamond[0]]), Color(0.76, 0.60, 0.30, 0.85), 1.5)

		if commander != null:
			for u in commander.units:
				var nx := (u.global_position.x / (MAP_HALF * 2.0)) + 0.5
				var nz := (u.global_position.z / (MAP_HALF * 2.0)) + 0.5
				var pt := Vector2(clampf(nx, 0.04, 0.96) * size.x, clampf(nz, 0.04, 0.96) * size.y)
				var col := Color(0.98, 0.86, 0.35) if u.is_selected else Color(0.32, 0.72, 0.96)
				draw_circle(pt, 3.0 if u.is_selected else 2.2, col)

		if camera_rig != null:
			var cx := (camera_rig.position.x / (MAP_HALF * 2.0)) + 0.5
			var cz := (camera_rig.position.z / (MAP_HALF * 2.0)) + 0.5
			var cam_pt := Vector2(clampf(cx, 0.05, 0.95) * size.x, clampf(cz, 0.05, 0.95) * size.y)
			draw_rect(Rect2(cam_pt - Vector2(10, 7), Vector2(20, 14)), Color(1, 1, 1, 0.75), false, 1.0)
