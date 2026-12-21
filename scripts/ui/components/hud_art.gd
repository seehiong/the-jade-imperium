extends RefCounted
class_name HUDArt
## Loads the HUD's SVG art (assets/ui/hud/) and builds StyleBoxes from it.

const DIR := "res://assets/ui/hud/"

static var _cache: Dictionary = {}


static func tex(art_name: String) -> Texture2D:
	if not _cache.has(art_name):
		_cache[art_name] = load(DIR + art_name + ".svg") as Texture2D
	return _cache[art_name]


## 9-slice StyleBox from an SVG. `slice` = texture margins (left, top, right, bottom);
## `pad` = content margins.
static func nine(art_name: String, slice: Vector4, pad: Vector4) -> StyleBoxTexture:
	var sb := StyleBoxTexture.new()
	sb.texture = tex(art_name)
	sb.texture_margin_left = slice.x
	sb.texture_margin_top = slice.y
	sb.texture_margin_right = slice.z
	sb.texture_margin_bottom = slice.w
	sb.content_margin_left = pad.x
	sb.content_margin_top = pad.y
	sb.content_margin_right = pad.z
	sb.content_margin_bottom = pad.w
	return sb


## Top-row plate pieces shared by HUDResourceBar and HUDAgePlate.
const PLATE_HEIGHT := 46.0  # shared by the resource bar, Age plate and action plate
const CAP_WIDTH := 20.0


static func plate_cap(right: bool) -> TextureRect:
	var t := TextureRect.new()
	t.texture = tex("bar_cap")
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_SCALE
	t.custom_minimum_size = Vector2(CAP_WIDTH, PLATE_HEIGHT)
	t.flip_h = right
	t.mouse_filter = Control.MOUSE_FILTER_STOP
	return t


static func plate_body() -> PanelContainer:
	var body := PanelContainer.new()
	body.custom_minimum_size = Vector2(0, PLATE_HEIGHT)
	body.add_theme_stylebox_override("panel", nine("bar_body", Vector4(0, 8, 0, 8), Vector4(2, 4, 2, 4)))
	body.mouse_filter = Control.MOUSE_FILTER_STOP
	return body


static func plate_divider() -> TextureRect:
	var d := TextureRect.new()
	d.texture = tex("bar_divider")
	d.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	d.stretch_mode = TextureRect.STRETCH_SCALE
	d.custom_minimum_size = Vector2(6, PLATE_HEIGHT - 10)
	d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return d


## Generic lacquer panel (panel_lacquer.svg, 9-slice 12 px).
static func panel(pad: Vector4 = Vector4(8, 8, 8, 8)) -> StyleBoxTexture:
	return nine("panel_lacquer", Vector4(12, 12, 12, 12), pad)


## Square gold-rimmed command button (tile_*.svg) with a centred SVG icon.
static func tile_button(icon_name: String, px: float, icon_px: float, tip: String = "") -> Button:
	var b := Button.new()
	b.custom_minimum_size = Vector2(px, px)
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = tip
	var normal := nine("tile_normal", Vector4(12, 12, 12, 12), Vector4.ZERO)
	var hover := nine("tile_hover", Vector4(12, 12, 12, 12), Vector4.ZERO)
	var pressed := nine("tile_pressed", Vector4(12, 12, 12, 12), Vector4.ZERO)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("hover_pressed", pressed)
	b.add_theme_stylebox_override("disabled", normal)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	if icon_name.is_empty():
		return b  # caller adds its own glyph
	var ic := icon(icon_name, icon_px)
	ic.set_anchors_preset(Control.PRESET_CENTER)
	ic.offset_left = -icon_px * 0.5
	ic.offset_top = -icon_px * 0.5
	ic.offset_right = icon_px * 0.5
	ic.offset_bottom = icon_px * 0.5
	ic.pivot_offset = Vector2(icon_px, icon_px) * 0.5
	b.add_child(ic)
	# Pressed: the icon sinks a pixel and dims slightly, like a carved tile.
	b.button_down.connect(func() -> void:
		ic.position.y += 1.0
		ic.modulate = Color(0.85, 0.85, 0.85))
	b.button_up.connect(func() -> void:
		ic.position.y -= 1.0
		ic.modulate = Color(1, 1, 1))
	b.mouse_entered.connect(func() -> void: ic.scale = Vector2(1.06, 1.06))
	b.mouse_exited.connect(func() -> void: ic.scale = Vector2.ONE)
	return b


static func icon(art_name: String, px: float) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = tex(art_name)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	tr.custom_minimum_size = Vector2(px, px)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr


## Category tab (tab_normal / tab_active SVGs); call set_tab_active() to switch.
static func tab_button(text: String, active: bool = false) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(104, 30)
	b.add_theme_font_override("font", HUDStyle.serif_bold())
	b.add_theme_font_size_override("font_size", 15)
	set_tab_active(b, active)
	return b


static func set_tab_active(b: Button, active: bool) -> void:
	var sb := nine("tab_active" if active else "tab_normal", Vector4(10, 10, 10, 10), Vector4(14, 3, 14, 3))
	var hov := sb if active else nine("tab_normal", Vector4(10, 10, 10, 10), Vector4(14, 3, 14, 3))
	for st in ["normal", "pressed", "hover_pressed"]:
		b.add_theme_stylebox_override(st, sb)
	b.add_theme_stylebox_override("hover", hov)
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	var col := HUDStyle.INK if active else HUDStyle.TEXT
	b.add_theme_color_override("font_color", col)
	b.add_theme_color_override("font_pressed_color", col)
	b.add_theme_color_override("font_hover_color", HUDStyle.INK if active else HUDStyle.GOLD_BRIGHT)


## Gold divider rule with diamond ends (rule_gold.svg, stretches horizontally).
static func rule() -> PanelContainer:
	var p := PanelContainer.new()
	p.custom_minimum_size = Vector2(0, 12)
	p.add_theme_stylebox_override("panel", nine("rule_gold", Vector4(16, 0, 16, 0), Vector4.ZERO))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


## Resource cost row with the painted resource icons; amounts turn red when unaffordable.
## `dark` = ink text for parchment cards.
static func cost_row(cost: Dictionary, res_mgr: ResourceManager, px: int, dark: bool) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for k in cost.keys():
		var key := str(k)
		var amount := int(cost[k])
		var ok := res_mgr == null or res_mgr.get_amount(key) >= amount
		var pair := HBoxContainer.new()
		pair.add_theme_constant_override("separation", 2)
		pair.mouse_filter = Control.MOUSE_FILTER_IGNORE
		h.add_child(pair)
		var ic := icon("icon_" + key, px + 8)
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pair.add_child(ic)
		var col := (HUDStyle.INK if ok else Color(0.70, 0.12, 0.08)) if dark else (HUDStyle.TEXT if ok else HUDStyle.TEXT_BAD)
		var lbl := HUDStyle.label(str(amount), px, col, true)
		lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pair.add_child(lbl)
	return h


## SVG for a glyph kind: unit kinds -> portrait busts, commands -> command icons.
static func glyph_svg(kind: String) -> String:
	match kind:
		"villager", "infantry", "cavalry", "scout", "ranged", "monk", "siege":
			return "icon_unit_" + kind
		"research", "upgrade", "rally", "repair", "delete", "home", "objectives", "idle", "replant", "auto_replant", "bell", "return":
			return "icon_cmd_" + kind
		"hammer":
			return "icon_cmd_repair"
		"pagoda":
			return "icon_cmd_home"
	return kind


## Compact top-left keyboard keycap badge (`Q`, `W`, `E`, ...).
static func hotkey_badge(key_text: String) -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.06, 0.05, 0.04, 0.92)
	sb.border_color = HUDStyle.GOLD_DIM
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(2)
	sb.content_margin_left = 4
	sb.content_margin_right = 4
	sb.content_margin_top = 0
	sb.content_margin_bottom = 0
	p.add_theme_stylebox_override("panel", sb)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var lbl := HUDStyle.label(key_text, 10, HUDStyle.GOLD_BRIGHT, true)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	p.add_child(lbl)
	return p


## Crisp procedural vector icon for HUD actions & army commands without SVG files.
static func vector_glyph(kind: String, px: float = 24.0) -> Control:
	var g := _VectorGlyph.new()
	g.kind = kind
	g.custom_minimum_size = Vector2(px, px)
	g.size = Vector2(px, px)
	return g


class _VectorGlyph extends Control:
	var kind: String = ""

	func _init() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE

	func _draw() -> void:
		var s := minf(size.x, size.y)
		var c := size * 0.5
		var r := s * 0.36
		match kind:
			"attack_move":
				draw_line(c + Vector2(-r, r), c + Vector2(r, -r), Color(0.98, 0.42, 0.34), 2.4, true)
				draw_polyline(PackedVector2Array([c + Vector2(0, -r), c + Vector2(r, -r), c + Vector2(r, 0)]), Color(0.98, 0.42, 0.34), 2.4, true)
				draw_line(c + Vector2(-r * 0.6, r * 0.1), c + Vector2(-r * 0.1, r * 0.6), HUDStyle.GOLD_BRIGHT, 2.0, true)
			"attack_ground":
				draw_arc(c, r * 0.72, 0.0, TAU, 20, Color(0.98, 0.46, 0.28), 2.0, true)
				draw_arc(c, r * 0.34, 0.0, TAU, 14, HUDStyle.GOLD_BRIGHT, 1.5, true)
				draw_line(c + Vector2(-r, 0), c + Vector2(-r * 0.42, 0), Color(0.98, 0.46, 0.28), 1.8, true)
				draw_line(c + Vector2(r * 0.42, 0), c + Vector2(r, 0), Color(0.98, 0.46, 0.28), 1.8, true)
				draw_line(c + Vector2(0, -r), c + Vector2(0, -r * 0.42), Color(0.98, 0.46, 0.28), 1.8, true)
				draw_line(c + Vector2(0, r * 0.42), c + Vector2(0, r), Color(0.98, 0.46, 0.28), 1.8, true)
			"stop":
				var pts := PackedVector2Array([
					c + Vector2(-r * 0.45, -r), c + Vector2(r * 0.45, -r),
					c + Vector2(r, -r * 0.45), c + Vector2(r, r * 0.45),
					c + Vector2(r * 0.45, r), c + Vector2(-r * 0.45, r),
					c + Vector2(-r, r * 0.45), c + Vector2(-r, -r * 0.45),
				])
				draw_colored_polygon(pts, Color(0.56, 0.14, 0.12))
				pts.append(pts[0])
				draw_polyline(pts, HUDStyle.GOLD_BRIGHT, 1.5, true)
				draw_line(c + Vector2(-r * 0.4, -r * 0.4), c + Vector2(r * 0.4, r * 0.4), HUDStyle.TEXT, 2.0, true)
				draw_line(c + Vector2(r * 0.4, -r * 0.4), c + Vector2(-r * 0.4, r * 0.4), HUDStyle.TEXT, 2.0, true)
			"hold":
				var shield := PackedVector2Array([
					c + Vector2(0, -r), c + Vector2(r * 0.85, -r * 0.55),
					c + Vector2(r * 0.78, r * 0.2), c + Vector2(0, r),
					c + Vector2(-r * 0.78, r * 0.2), c + Vector2(-r * 0.85, -r * 0.55),
				])
				draw_colored_polygon(shield, Color(0.16, 0.28, 0.42))
				shield.append(shield[0])
				draw_polyline(shield, HUDStyle.GOLD_BRIGHT, 1.6, true)
				draw_line(c + Vector2(0, -r * 0.5), c + Vector2(0, r * 0.5), HUDStyle.TEXT, 2.2, true)
			"stance_aggr":
				draw_line(c + Vector2(-r, r), c + Vector2(r, -r), Color(0.98, 0.45, 0.38), 2.3, true)
				draw_line(c + Vector2(-r, -r), c + Vector2(r, r), Color(0.98, 0.45, 0.38), 2.3, true)
				draw_line(c + Vector2(-r * 0.8, r * 0.35), c + Vector2(-r * 0.35, r * 0.8), HUDStyle.GOLD_BRIGHT, 1.8, true)
				draw_line(c + Vector2(r * 0.35, r * 0.8), c + Vector2(r * 0.8, r * 0.35), HUDStyle.GOLD_BRIGHT, 1.8, true)
			"stance_def":
				var sh := PackedVector2Array([
					c + Vector2(0, -r), c + Vector2(r * 0.85, -r * 0.55),
					c + Vector2(r * 0.75, r * 0.2), c + Vector2(0, r),
					c + Vector2(-r * 0.75, r * 0.2), c + Vector2(-r * 0.85, -r * 0.55),
				])
				sh.append(sh[0])
				draw_polyline(sh, HUDStyle.GOLD_BRIGHT, 2.2, true)
			"stance_hold":
				draw_rect(Rect2(c + Vector2(-r * 0.8, r * 0.45), Vector2(r * 1.6, r * 0.35)), Color(0.49, 0.89, 0.72))
				draw_line(c + Vector2(0, -r * 0.9), c + Vector2(0, r * 0.35), Color(0.49, 0.89, 0.72), 2.2, true)
				draw_polyline(PackedVector2Array([c + Vector2(-r * 0.45, -r * 0.1), c + Vector2(0, r * 0.35), c + Vector2(r * 0.45, -r * 0.1)]), Color(0.49, 0.89, 0.72), 2.2, true)
			"heal":
				var jade := Color(0.49, 0.95, 0.68)
				draw_rect(Rect2(c + Vector2(-r * 0.25, -r * 0.85), Vector2(r * 0.5, r * 1.7)), jade)
				draw_rect(Rect2(c + Vector2(-r * 0.85, -r * 0.25), Vector2(r * 1.7, r * 0.5)), jade)
				draw_arc(c, r * 1.02, 0.0, TAU, 24, HUDStyle.GOLD_BRIGHT, 1.4, true)
			"form_line":
				for rx in [-0.65, 0.0, 0.65]:
					draw_circle(c + Vector2(r * rx, -r * 0.38), s * 0.075, HUDStyle.GOLD_BRIGHT)
					draw_circle(c + Vector2(r * rx, r * 0.38), s * 0.075, HUDStyle.GOLD)
			"stats":
				var bw := r * 0.44
				draw_rect(Rect2(c.x - r * 0.85, c.y + r * 0.05, bw, r * 0.85), Color(0.49, 0.89, 0.72))
				draw_rect(Rect2(c.x - bw * 0.5, c.y - r * 0.75, bw, r * 1.65), HUDStyle.GOLD_BRIGHT)
				draw_rect(Rect2(c.x + r * 0.4, c.y - r * 0.28, bw, r * 1.18), HUDStyle.GOLD)
			"ping":
				draw_arc(c, r * 0.82, 0.0, TAU, 24, HUDStyle.GOLD, 1.8, true)
				draw_circle(c, s * 0.09, Color(0.98, 0.42, 0.34))
				draw_line(c + Vector2(0, -r * 1.1), c + Vector2(0, -r * 0.55), HUDStyle.GOLD_BRIGHT, 1.6, true)
				draw_line(c + Vector2(0, r * 0.55), c + Vector2(0, r * 1.1), HUDStyle.GOLD_BRIGHT, 1.6, true)
			"wuxia_banner":
				draw_line(c + Vector2(-r * 0.65, -r), c + Vector2(-r * 0.65, r), HUDStyle.GOLD_BRIGHT, 2.0, true)
				var flag := PackedVector2Array([
					c + Vector2(-r * 0.55, -r * 0.9), c + Vector2(r * 0.9, -r * 0.45),
					c + Vector2(r * 0.45, 0), c + Vector2(r * 0.85, r * 0.45), c + Vector2(-r * 0.55, r * 0.25),
				])
				draw_colored_polygon(flag, HUDStyle.CINNABAR)
				flag.append(flag[0])
				draw_polyline(flag, HUDStyle.GOLD_BRIGHT, 1.2, true)
			"wuxia_mandate":
				draw_circle(c, r * 0.85, HUDStyle.JADE_DEEP)
				draw_arc(c, r * 0.85, 0.0, TAU, 24, Color(0.49, 0.89, 0.72), 1.8, true)
				var dia := PackedVector2Array([c + Vector2(0, -r * 0.48), c + Vector2(r * 0.42, 0), c + Vector2(0, r * 0.48), c + Vector2(-r * 0.42, 0)])
				draw_colored_polygon(dia, HUDStyle.GOLD_BRIGHT)
			"wuxia_sweep":
				draw_arc(c + Vector2(r * 0.2, r * 0.2), r * 0.95, deg_to_rad(205), deg_to_rad(335), 18, Color(0.49, 0.89, 0.72), 2.5, true)
				draw_arc(c + Vector2(r * 0.1, r * 0.35), r * 0.72, deg_to_rad(210), deg_to_rad(330), 14, HUDStyle.GOLD_BRIGHT, 1.8, true)
			"auto_scout":
				# Compass rose for Auto-Scout explore mode
				draw_arc(c, r * 0.88, 0.0, TAU, 24, HUDStyle.GOLD, 1.6, true)
				var north := PackedVector2Array([c + Vector2(0, -r * 0.82), c + Vector2(r * 0.24, 0), c + Vector2(-r * 0.24, 0)])
				var south := PackedVector2Array([c + Vector2(0, r * 0.82), c + Vector2(r * 0.24, 0), c + Vector2(-r * 0.24, 0)])
				draw_colored_polygon(north, Color(0.42, 0.95, 0.74))
				draw_colored_polygon(south, HUDStyle.GOLD_BRIGHT)
				draw_circle(c, s * 0.07, HUDStyle.LACQUER_LO)
