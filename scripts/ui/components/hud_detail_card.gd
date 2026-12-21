extends PanelContainer
class_name HUDDetailCard
## Parchment detail card (Village Strategy HUD, bottom right): a large picture in the gold
## double-rimmed card frame, the title with a small gold "kind" line (what this is: category,
## level, tier) over a rule and the description, then label / value rows. A row value can be
## text, any Control (e.g. a cost row) or a bar: {"bar": 0..1, "text": "1800 / 1800",
## "color": Color} for HP, amount left and other "x of y" facts. Every text fits its space
## (HUDFitLabel).
##   var c := HUDDetailCard.new()
##   c.show_info("Farm", "Irrigated paddy fields…", thumb, "", [["Cost:", cost_row]], "Economy · Build menu")

const PIC := Vector2(86, 72)
const KIND_COLOR := Color(0.55, 0.38, 0.12)
const BAR_GREEN := Color(0.36, 0.62, 0.26)

var _thumb: TextureRect
var _icon: TextureRect
var _title: HUDFitLabel
var _kind: Label
var _desc: HUDFitLabel
var _rows: GridContainer


func _init() -> void:
	var sb := HUDStyle.parchment_panel()
	sb.content_margin_left = 10
	sb.content_margin_top = 8
	sb.content_margin_right = 10
	sb.content_margin_bottom = 8
	add_theme_stylebox_override("panel", sb)
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(v)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 8)
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(top)
	# Picture in the build cards' gold frame, on a warm backing.
	var frame := PanelContainer.new()
	frame.add_theme_stylebox_override("panel", HUDArt.nine("card_normal", Vector4(14, 14, 14, 14), Vector4(5, 5, 5, 5)))
	frame.custom_minimum_size = PIC
	frame.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(frame)
	_thumb = TextureRect.new()
	_thumb.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_thumb.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(_thumb)
	_icon = HUDArt.icon("icon_unit_villager", 54)
	_icon.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	frame.add_child(_icon)

	var tv := VBoxContainer.new()
	tv.add_theme_constant_override("separation", 1)
	tv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(tv)
	_title = HUDFitLabel.create("", 16, 11, 1, HUDStyle.INK, true)
	tv.add_child(_title)
	_kind = HUDStyle.label("", 9, KIND_COLOR, true)
	_kind.uppercase = true
	_kind.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	tv.add_child(_kind)
	var rule := ColorRect.new()
	rule.color = HUDStyle.PARCHMENT_EDGE
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tv.add_child(rule)
	_desc = HUDFitLabel.create("", 11, 9, 3, HUDStyle.INK_MUTED)
	tv.add_child(_desc)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(spacer)
	_rows = GridContainer.new()
	_rows.columns = 2
	_rows.add_theme_constant_override("h_separation", 8)
	_rows.add_theme_constant_override("v_separation", 2)
	_rows.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(_rows)


## rows: [[label, value]]; value: String, Control, or {"bar", "text", "color"}.
## kind: the small gold line under the title ("Economy · Level 2 · Age I").
func show_info(title: String, desc: String, thumb: Texture2D, icon_svg: String, rows: Array, kind: String = "") -> void:
	_title.set_text_fit(title)
	_kind.text = kind
	_kind.visible = not kind.is_empty()
	_desc.set_text_fit(desc)
	_thumb.texture = thumb
	_thumb.visible = thumb != null
	_icon.visible = thumb == null
	if thumb == null and not icon_svg.is_empty():
		_icon.texture = HUDArt.tex(icon_svg)
	for c in _rows.get_children():
		c.queue_free()
	for r in rows:
		var k := HUDStyle.label(str(r[0]), 12, HUDStyle.INK, true)
		k.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_rows.add_child(k)
		var val: Control
		if r[1] is Control:
			val = r[1]
		elif r[1] is Dictionary:
			val = _bar(r[1])
		else:
			val = HUDFitLabel.create(str(r[1]), 12, 9, 2, HUDStyle.INK)
		val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_rows.add_child(val)


func _bar(d: Dictionary) -> Control:
	var b := _StatBar.new()
	b.value = float(d.get("bar", 1.0))
	b.fill = d.get("color", BAR_GREEN)
	b.warn_low = bool(d.get("warn", true))
	b.custom_minimum_size = Vector2(0, 17)
	var l := HUDStyle.label(str(d.get("text", "")), 11, Color(1, 0.97, 0.9), true)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.set_anchors_preset(Control.PRESET_FULL_RECT)
	l.add_theme_constant_override("outline_size", 3)
	l.add_theme_color_override("font_outline_color", Color(0.1, 0.07, 0.04, 0.9))
	b.add_child(l)
	return b


## Inset bar on parchment: dark well, coloured fill with a sheen, thin gold-brown rim.
class _StatBar extends Control:
	var value: float = 1.0
	var fill: Color = Color(0.36, 0.62, 0.26)
	var warn_low: bool = true

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.22, 0.17, 0.11, 0.9))
		var col := fill
		if warn_low and value < 0.35:
			col = Color(0.72, 0.22, 0.16)
		var f := Rect2(Vector2(2, 2), Vector2((size.x - 4.0) * clampf(value, 0.0, 1.0), size.y - 4.0))
		draw_rect(f, col)
		draw_rect(Rect2(f.position, Vector2(f.size.x, f.size.y * 0.42)), Color(1, 1, 1, 0.2))
		draw_rect(r, Color(0.45, 0.33, 0.18), false, 1.0)
