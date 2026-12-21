extends Button
class_name HUDBuildCard
## Build-menu card (Village Strategy HUD concept): gold double-rimmed frame (card_*.svg), a
## picture filling the top, the name, a gold chevron ornament and the cost with painted
## resource icons. Also used for train and army cards (picture falls back to an icon).
##   var c := HUDBuildCard.create("Farm", thumb, "", {"wood": 50}, res_mgr, HUDBuildCard.State.NORMAL)

enum State { NORMAL, ACTIVE, DISABLED }

const WIDTH := 104.0
const PIC_H := 54.0


static func create(title: String, thumb: Texture2D, icon_svg: String, cost: Dictionary, res_mgr: ResourceManager,
		state: State, badge: String = "", hotkey: String = "", hp_ratio: float = -1.0) -> HUDBuildCard:
	var b := HUDBuildCard.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(maxf(WIDTH, 24.0 + cost.size() * 48.0), 0)
	var slice := Vector4(14, 14, 14, 14)
	var base: String = {State.NORMAL: "card_normal", State.ACTIVE: "card_active", State.DISABLED: "card_disabled"}[state]
	b.add_theme_stylebox_override("normal", HUDArt.nine(base, slice, Vector4.ZERO))
	b.add_theme_stylebox_override("hover", HUDArt.nine("card_active" if state == State.ACTIVE else "card_hover", slice, Vector4.ZERO))
	b.add_theme_stylebox_override("pressed", HUDArt.nine("card_active", slice, Vector4.ZERO))
	b.add_theme_stylebox_override("hover_pressed", HUDArt.nine("card_active", slice, Vector4.ZERO))
	b.add_theme_stylebox_override("disabled", HUDArt.nine("card_disabled", slice, Vector4.ZERO))
	b.add_theme_stylebox_override("focus", StyleBoxEmpty.new())

	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_FULL_RECT)
	v.offset_left = 6
	v.offset_top = 5
	v.offset_right = -6
	v.offset_bottom = -5
	v.add_theme_constant_override("separation", 1)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(v)

	var pic := PanelContainer.new()
	var ps := HUDStyle.panel(Color(0.20, 0.26, 0.17, 1.0), Color(0, 0, 0, 0.7), 1, 3, Vector4(1, 1, 1, 1))
	ps.shadow_size = 0
	pic.add_theme_stylebox_override("panel", ps)
	pic.custom_minimum_size = Vector2(0, PIC_H)
	pic.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(pic)
	if thumb != null:
		var tr := TextureRect.new()
		tr.texture = thumb
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pic.add_child(tr)
	elif not icon_svg.is_empty():
		var ic := HUDArt.icon(HUDArt.glyph_svg(icon_svg), 44)
		ic.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		pic.add_child(ic)
	if state == State.DISABLED:
		pic.modulate = Color(0.55, 0.55, 0.55, 1.0)

	var name_lbl := HUDStyle.label(title, 13, HUDStyle.TEXT if state != State.DISABLED else HUDStyle.TEXT_MUTED)
	name_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	name_lbl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_lbl.clip_text = true
	v.add_child(name_lbl)
	if hp_ratio >= 0.0:
		var bar := ProgressBar.new()
		bar.min_value = 0.0
		bar.max_value = 1.0
		bar.value = clampf(hp_ratio, 0.0, 1.0)
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 6)
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var bg := StyleBoxFlat.new()
		bg.bg_color = Color(0.05, 0.04, 0.03)
		bg.border_color = HUDStyle.GOLD_DIM
		bg.set_border_width_all(1)
		var fg := StyleBoxFlat.new()
		fg.bg_color = HUDStyle.TEXT_BAD if hp_ratio < 0.35 else HUDStyle.XP_GREEN
		bar.add_theme_stylebox_override("background", bg)
		bar.add_theme_stylebox_override("fill", fg)
		v.add_child(bar)
	elif not cost.is_empty():
		var chev := HUDArt.icon("card_chevron", 12)
		chev.custom_minimum_size = Vector2(20, 8)
		chev.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
		v.add_child(chev)
		var cr := HUDArt.cost_row(cost, res_mgr, 12, false)
		cr.alignment = BoxContainer.ALIGNMENT_CENTER
		v.add_child(cr)
	else:
		var pad := Control.new()
		pad.custom_minimum_size = Vector2(0, 14)
		v.add_child(pad)
	if not hotkey.is_empty():
		var hk := HUDArt.hotkey_badge(hotkey)
		hk.position = Vector2(5, 5)
		b.add_child(hk)
	if not badge.is_empty():
		var pill := PanelContainer.new()
		pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pill.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		pill.offset_left = -38
		pill.offset_right = -5
		pill.offset_top = 5
		pill.offset_bottom = 22
		var bsb := StyleBoxFlat.new()
		bsb.bg_color = Color(0.06, 0.05, 0.04, 0.88)
		bsb.border_color = HUDStyle.GOLD_DIM
		bsb.set_border_width_all(1)
		bsb.set_corner_radius_all(3)
		bsb.content_margin_left = 4
		bsb.content_margin_right = 4
		pill.add_theme_stylebox_override("panel", bsb)
		var bl := HUDStyle.label(badge, 11, HUDStyle.GOLD_BRIGHT, true)
		bl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		pill.add_child(bl)
		b.add_child(pill)
	return b
