extends PanelContainer
class_name HUDCommandColumn
## Vertical lacquer column of square gold-rimmed command buttons that sits beside the
## minimap (Village Strategy / Valley Command concepts).
##   var col := HUDCommandColumn.new()
##   col.add_command("icon_cmd_home", "Town Center (H)", _go_home)

const TILE_PX := 46.0
const ICON_PX := 34.0

var _box: VBoxContainer


func _init() -> void:
	add_theme_stylebox_override("panel", HUDArt.panel(Vector4(6, 7, 6, 7)))
	mouse_filter = Control.MOUSE_FILTER_STOP
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 6)
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)


func add_command(icon_name: String, tip: String, action: Callable, key_cap: String = "", vector_kind: String = "") -> Button:
	var b := HUDArt.tile_button(icon_name, TILE_PX, ICON_PX, tip)
	if icon_name.is_empty() and not vector_kind.is_empty():
		var vg := HUDArt.vector_glyph(vector_kind, ICON_PX * 0.72)
		vg.set_anchors_preset(Control.PRESET_CENTER)
		vg.offset_left = -ICON_PX * 0.36
		vg.offset_top = -ICON_PX * 0.36
		vg.offset_right = ICON_PX * 0.36
		vg.offset_bottom = ICON_PX * 0.36
		b.add_child(vg)
	if not key_cap.is_empty():
		var badge := HUDArt.hotkey_badge(key_cap)
		badge.position = Vector2(2, 2)
		b.add_child(badge)
	b.pressed.connect(action)
	_box.add_child(b)
	return b


## Renders or updates a top-right numeric counter badge on a command button.
func set_badge(btn: Button, count: int, alert_red: bool = true) -> void:
	if btn == null:
		return
	var pill := btn.get_node_or_null("CountBadge") as PanelContainer
	if pill == null:
		pill = PanelContainer.new()
		pill.name = "CountBadge"
		pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pill.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		pill.offset_left = -22
		pill.offset_right = -2
		pill.offset_top = 2
		pill.offset_bottom = 17
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.76, 0.16, 0.13, 0.96) if alert_red else Color(0.24, 0.18, 0.08, 0.96)
		sb.border_color = HUDStyle.GOLD_BRIGHT
		sb.set_border_width_all(1)
		sb.set_corner_radius_all(6)
		sb.content_margin_left = 4
		sb.content_margin_right = 4
		pill.add_theme_stylebox_override("panel", sb)
		var lbl := HUDStyle.label("0", 10, HUDStyle.TEXT, true)
		lbl.name = "Lbl"
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		pill.add_child(lbl)
		btn.add_child(pill)
	pill.visible = count > 0
	if count > 0:
		(pill.get_node("Lbl") as Label).text = str(count)


## Renders or updates a bottom-right ON / OFF toggle badge on a command button.
func set_toggle_badge(btn: Button, on: bool) -> void:
	if btn == null:
		return
	var lbl := btn.get_node_or_null("ToggleBadge") as Label
	if lbl == null:
		lbl = HUDStyle.label("ON", 10, Color(0.55, 0.95, 0.6), true)
		lbl.name = "ToggleBadge"
		lbl.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		lbl.offset_left = -30
		lbl.offset_top = -17
		lbl.offset_right = -4
		lbl.offset_bottom = -2
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		btn.add_child(lbl)
	lbl.text = "ON" if on else "OFF"
	lbl.add_theme_color_override("font_color", Color(0.55, 0.95, 0.6) if on else HUDStyle.TEXT_BAD)
	btn.modulate = Color(1.12, 1.06, 0.92) if on else Color(0.68, 0.68, 0.68)
