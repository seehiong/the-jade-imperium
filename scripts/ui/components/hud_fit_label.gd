extends Label
class_name HUDFitLabel
## Label that never cuts words off: it wraps, and if the text still needs more than
## `max_lines`, it steps the font down from `max_size` to `min_size`; only below that does it
## end in an ellipsis.
##   var l := HUDFitLabel.create("Renewable Food field: 350 Food per harvest", 14, 11, 2, HUDStyle.INK)

var max_size: int = 15
var min_size: int = 11
var max_lines: int = 2
var _fitting := false


static func create(p_text: String, p_max: int, p_min: int, p_lines: int, color: Color, bold: bool = false) -> HUDFitLabel:
	var l := HUDFitLabel.new()
	l.max_size = p_max
	l.min_size = p_min
	l.max_lines = p_lines
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size = Vector2(40, 0)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font", HUDStyle.serif_bold() if bold else HUDStyle.serif())
	l.add_theme_color_override("font_color", color)
	l.text = p_text
	return l


func _ready() -> void:
	resized.connect(_fit)
	_fit()


func set_text_fit(t: String) -> void:
	text = t
	_fit.call_deferred()


func _fit() -> void:
	if _fitting or size.x <= 1.0:
		return
	_fitting = true
	var font := get_theme_font("font")
	var fs := max_size
	while fs > min_size:
		var h := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, size.x, fs, -1,
			TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND).y
		if h <= font.get_height(fs) * max_lines + 0.5:
			break
		fs -= 1
	add_theme_font_size_override("font_size", fs)
	max_lines_visible = max_lines
	_fitting = false
