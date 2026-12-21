extends RefCounted
class_name HUDStyle
## Shared palette, fonts and StyleBox factories for the Jade Imperium HUD.
## Visual language: dark lacquer panels, double gold rims, parchment detail cards.

const LACQUER := Color(0.075, 0.062, 0.050, 0.94)
const LACQUER_HI := Color(0.135, 0.110, 0.082, 0.96)
const LACQUER_LO := Color(0.040, 0.034, 0.028, 0.96)
const GOLD := Color(0.80, 0.63, 0.33, 1.0)
const GOLD_BRIGHT := Color(0.98, 0.82, 0.45, 1.0)
const GOLD_DIM := Color(0.48, 0.37, 0.20, 1.0)
const JADE := Color(0.27, 0.66, 0.50, 1.0)
const JADE_DEEP := Color(0.10, 0.30, 0.23, 1.0)
const CINNABAR := Color(0.72, 0.16, 0.12, 1.0)
const TEXT := Color(0.96, 0.91, 0.80, 1.0)
const TEXT_MUTED := Color(0.66, 0.60, 0.50, 1.0)
const TEXT_BAD := Color(0.95, 0.42, 0.34, 1.0)
const XP_GREEN := Color(0.36, 0.78, 0.30, 1.0)
const PARCHMENT := Color(0.89, 0.82, 0.66, 0.98)
const PARCHMENT_EDGE := Color(0.62, 0.48, 0.28, 1.0)
const INK := Color(0.20, 0.14, 0.09, 1.0)
const INK_MUTED := Color(0.42, 0.33, 0.22, 1.0)

const SERIF_NAMES := [
	"Cinzel", "Trajan Pro", "Cormorant Garamond", "Noto Serif",
	"Georgia", "Times New Roman", "Liberation Serif", "DejaVu Serif", "serif",
]

static var _serif: Font
static var _serif_bold: Font


static func serif() -> Font:
	if _serif == null:
		var f := SystemFont.new()
		f.font_names = PackedStringArray(SERIF_NAMES)
		f.font_weight = 500
		f.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
		_serif = f
	return _serif


static func serif_bold() -> Font:
	if _serif_bold == null:
		var f := SystemFont.new()
		f.font_names = PackedStringArray(SERIF_NAMES)
		f.font_weight = 700
		f.antialiasing = TextServer.FONT_ANTIALIASING_GRAY
		_serif_bold = f
	return _serif_bold


static func panel(bg: Color = LACQUER, border: Color = GOLD, width: int = 2, radius: int = 3, pad: Vector4 = Vector4(10, 6, 10, 6)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(width)
	sb.set_corner_radius_all(radius)
	sb.content_margin_left = pad.x
	sb.content_margin_top = pad.y
	sb.content_margin_right = pad.z
	sb.content_margin_bottom = pad.w
	sb.shadow_color = Color(0, 0, 0, 0.45)
	sb.shadow_size = 4
	sb.shadow_offset = Vector2(0, 2)
	sb.anti_aliasing = true
	return sb


static func parchment_panel() -> StyleBoxFlat:
	var sb := panel(PARCHMENT, PARCHMENT_EDGE, 2, 2, Vector4(14, 12, 14, 12))
	return sb


static func label(text: String, size: int = 15, color: Color = TEXT, bold: bool = false) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_override("font", serif_bold() if bold else serif())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.55) if color.v > 0.5 else Color(0, 0, 0, 0))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


static func make_theme() -> Theme:
	var t := Theme.new()
	t.default_font = serif()
	t.default_font_size = 15

	# Default buttons: dark lacquer tile with gold rim, brightening on hover.
	var normal := panel(LACQUER_HI, GOLD_DIM, 1, 3, Vector4(10, 4, 10, 4))
	normal.shadow_size = 0
	var hover := normal.duplicate() as StyleBoxFlat
	hover.border_color = GOLD_BRIGHT
	hover.bg_color = Color(0.20, 0.16, 0.11, 0.98)
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.86, 0.66, 0.30, 1.0)
	pressed.border_color = GOLD_BRIGHT
	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = Color(0.08, 0.07, 0.06, 0.9)
	disabled.border_color = Color(0.30, 0.25, 0.18, 1.0)
	var focus := StyleBoxEmpty.new()

	t.set_stylebox("normal", "Button", normal)
	t.set_stylebox("hover", "Button", hover)
	t.set_stylebox("pressed", "Button", pressed)
	t.set_stylebox("hover_pressed", "Button", pressed)
	t.set_stylebox("disabled", "Button", disabled)
	t.set_stylebox("focus", "Button", focus)
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", GOLD_BRIGHT)
	t.set_color("font_pressed_color", "Button", INK)
	t.set_color("font_hover_pressed_color", "Button", INK)
	t.set_color("font_disabled_color", "Button", TEXT_MUTED)

	var tip := panel(LACQUER, GOLD, 1, 2, Vector4(8, 5, 8, 5))
	t.set_stylebox("panel", "TooltipPanel", tip)
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_font_size("font_size", "TooltipLabel", 13)

	var pm := panel(LACQUER, GOLD, 2, 3, Vector4(6, 6, 6, 6))
	t.set_stylebox("panel", "PopupMenu", pm)
	var pm_hover := panel(Color(0.86, 0.66, 0.30, 1.0), GOLD_BRIGHT, 0, 2, Vector4(6, 2, 6, 2))
	pm_hover.shadow_size = 0
	t.set_stylebox("hover", "PopupMenu", pm_hover)
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", INK)
	t.set_font_size("font_size", "PopupMenu", 15)
	return t


static func tab_style(active: bool) -> Dictionary:
	# Tabs: gold lacquer plate when active, recessed dark when idle.
	var base := panel(LACQUER_LO, GOLD_DIM, 1, 3, Vector4(16, 3, 16, 3))
	base.shadow_size = 0
	var on := base.duplicate() as StyleBoxFlat
	on.bg_color = Color(0.90, 0.70, 0.32, 1.0)
	on.border_color = GOLD_BRIGHT
	var hov := base.duplicate() as StyleBoxFlat
	hov.border_color = GOLD
	hov.bg_color = Color(0.16, 0.13, 0.09, 1.0)
	return {
		"normal": on if active else base,
		"hover": on if active else hov,
		"pressed": on,
		"font": INK if active else TEXT,
		"font_hover": INK if active else GOLD_BRIGHT,
	}


static func card_style(state: String) -> StyleBoxFlat:
	var sb := panel(Color(0.11, 0.09, 0.07, 0.98), GOLD_DIM, 1, 3, Vector4(4, 4, 4, 4))
	sb.shadow_size = 2
	match state:
		"hover":
			sb.border_color = GOLD_BRIGHT
			sb.set_border_width_all(2)
			sb.bg_color = Color(0.17, 0.13, 0.09, 1.0)
		"active":
			sb.border_color = GOLD_BRIGHT
			sb.set_border_width_all(3)
			sb.bg_color = Color(0.22, 0.17, 0.10, 1.0)
		"disabled":
			sb.border_color = Color(0.30, 0.24, 0.17, 1.0)
			sb.bg_color = Color(0.07, 0.06, 0.05, 0.96)
	return sb
