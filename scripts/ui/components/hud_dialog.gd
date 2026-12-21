extends CanvasLayer
class_name HUDDialog
## Modal dialog in the parchment style: a title, a body and buttons. Used for the Victory and
## Defeat screens. Pauses nothing itself; the caller decides.
##   var d := HUDDialog.new(); add_child(d)
##   d.open("Objectives complete", "You may keep playing.", [["Continue playing", d.close], ["Main menu", menu]])

var _panel: PanelContainer
var _title: Label
var _body: Label
var _buttons: HFlowContainer


func _init() -> void:
	layer = 60
	visible = false
	process_mode = Node.PROCESS_MODE_ALWAYS
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.45)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(shade)
	_panel = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.09, 0.08, 0.06, 0.96)
	sb.border_color = Color(0.79, 0.63, 0.29, 1.0)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(22)
	_panel.add_theme_stylebox_override("panel", sb)
	_panel.custom_minimum_size = Vector2(620, 0)
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(_panel)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	_panel.add_child(v)
	_title = HUDStyle.label("", 30, Color(0.79, 0.63, 0.29), true)
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	v.add_child(_title)
	var rule := ColorRect.new()
	rule.color = Color(0.79, 0.63, 0.29, 0.45)
	rule.custom_minimum_size = Vector2(0, 1)
	v.add_child(rule)
	_body = HUDStyle.label("", 16, Color(0.94, 0.91, 0.84))
	_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_body.custom_minimum_size = Vector2(520, 0)
	v.add_child(_body)
	_buttons = HFlowContainer.new()
	_buttons.alignment = FlowContainer.ALIGNMENT_CENTER
	_buttons.custom_minimum_size = Vector2(560, 0)
	_buttons.add_theme_constant_override("h_separation", 10)
	_buttons.add_theme_constant_override("v_separation", 8)
	v.add_child(_buttons)


func set_title(title: String) -> void:
	if _title != null:
		_title.text = title


func set_body(body: String) -> void:
	if _body != null:
		_body.text = body


## buttons: [[label, Callable], ...] or [[label, Callable, keep_open], ...]; first is default focus.
func open(title: String, body: String, buttons: Array) -> void:
	_title.text = title
	_body.text = body
	for c in _buttons.get_children():
		c.queue_free()
	var btn_w := 136 if buttons.size() >= 4 else 170
	var first: Button = null
	for pair in buttons:
		var b := Button.new()
		b.text = str(pair[0])
		b.custom_minimum_size = Vector2(btn_w, 40)
		var b_norm := StyleBoxFlat.new()
		b_norm.bg_color = Color(0.15, 0.13, 0.10, 1.0)
		b_norm.border_color = Color(0.79, 0.63, 0.29, 0.85)
		b_norm.set_border_width_all(1)
		b_norm.set_corner_radius_all(4)
		var b_hov := b_norm.duplicate() as StyleBoxFlat
		b_hov.bg_color = Color(0.24, 0.20, 0.14, 1.0)
		b_hov.border_color = Color(0.95, 0.78, 0.36, 1.0)
		b.add_theme_stylebox_override("normal", b_norm)
		b.add_theme_stylebox_override("hover", b_hov)
		b.add_theme_stylebox_override("focus", b_hov)
		b.add_theme_color_override("font_color", Color(0.94, 0.91, 0.84))
		b.add_theme_color_override("font_hover_color", Color(0.95, 0.78, 0.36))
		var action: Callable = pair[1]
		var keep_open: bool = pair.size() >= 3 and bool(pair[2])
		b.pressed.connect(func() -> void:
			if not keep_open:
				close()
			if action.is_valid():
				action.call())
		_buttons.add_child(b)
		if first == null:
			first = b
	visible = true
	if first != null:
		first.grab_focus.call_deferred()


func close() -> void:
	visible = false
