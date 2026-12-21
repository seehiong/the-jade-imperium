extends PanelContainer
class_name HUDResourceCell
## One resource readout in the HUDResourceBar: painted icon, amount, plus
##   GATHERED    gathered-per-minute rate (Food, Wood, Stone, Gold)
##   SPECIAL     no rate: Jade is collected (relics, treasures, trade, shipments), never
##               mined, so it has no income stream; it sits on a jade plate instead
##   POPULATION  used / cap

enum Kind { GATHERED, SPECIAL, POPULATION }

const ICON_PX := 24.0
const AMOUNT_MIN_W := 46.0  # fits MAX_RESOURCE (99999) at 14 px bold serif
const POP_MIN_W := 68.0     # fits MAX_POP (640 / 640) at 14 px bold serif
const WORKER_MIN_W := 19.0  # fits up to 3-digit worker count (640) at 10 px bold
const FLASH_UP := Color(1.45, 1.30, 0.75)
const FLASH_DOWN := Color(1.45, 0.62, 0.52)

var resource_id: String = ""
var kind: Kind = Kind.GATHERED

var _amount: Label
var _base_tip := ""
var _worker_pill: PanelContainer
var _worker_label: Label
var _worker_sb: StyleBoxFlat
var _value: int = -1
var _worker_count: int = -1
var _tween: Tween


func _init(p_id: String = "", p_kind: Kind = Kind.GATHERED, tooltip: String = "") -> void:
	resource_id = p_id
	kind = p_kind
	tooltip_text = tooltip
	mouse_filter = Control.MOUSE_FILTER_PASS
	size_flags_vertical = Control.SIZE_SHRINK_CENTER

	if kind == Kind.SPECIAL:
		add_theme_stylebox_override("panel", HUDArt.nine("cell_special", Vector4(8, 8, 8, 8), Vector4(4, 1, 6, 1)))
	else:
		var empty := StyleBoxEmpty.new()
		empty.content_margin_left = 2
		empty.content_margin_right = 3
		add_theme_stylebox_override("panel", empty)

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 3)
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(h)

	var ic := HUDArt.icon("icon_" + resource_id, ICON_PX)
	ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(ic)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", -5)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.add_child(v)

	var amount_col := HUDStyle.TEXT
	if kind == Kind.SPECIAL:
		amount_col = Color(0.72, 0.96, 0.84)
	_amount = HUDStyle.label("0", 14, amount_col, true)
	if kind == Kind.POPULATION:
		_amount.custom_minimum_size = Vector2(POP_MIN_W, 0)
		_amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	else:
		_amount.custom_minimum_size = Vector2(AMOUNT_MIN_W, 0)
		_amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	if kind == Kind.GATHERED:
		var top_row := HBoxContainer.new()
		top_row.add_theme_constant_override("separation", 3)
		top_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(top_row)
		top_row.add_child(_amount)

		_worker_pill = PanelContainer.new()
		_worker_sb = StyleBoxFlat.new()
		_worker_sb.bg_color = Color(0.06, 0.05, 0.04, 0.88)
		_worker_sb.border_color = Color(0.45, 0.36, 0.22, 0.65)
		_worker_sb.set_border_width_all(1)
		_worker_sb.set_corner_radius_all(3)
		_worker_sb.content_margin_left = 2
		_worker_sb.content_margin_right = 3
		_worker_sb.content_margin_top = 0
		_worker_sb.content_margin_bottom = 0
		_worker_pill.add_theme_stylebox_override("panel", _worker_sb)
		_worker_pill.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_worker_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		top_row.add_child(_worker_pill)

		var wh := HBoxContainer.new()
		wh.add_theme_constant_override("separation", 1)
		wh.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_worker_pill.add_child(wh)
		var wi := HUDArt.icon("icon_unit_villager", 10)
		wi.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		wh.add_child(wi)
		_worker_label = HUDStyle.label("0", 10, HUDStyle.TEXT_MUTED, true)
		_worker_label.custom_minimum_size = Vector2(WORKER_MIN_W, 0)
		_worker_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_worker_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		wh.add_child(_worker_label)

	else:
		v.add_child(_amount)


func set_amount(value: int) -> void:
	if value == _value:
		return
	if _value >= 0:
		_flash(value > _value)
	_value = value
	_amount.text = str(value)


func set_workers(count: int) -> void:
	if _worker_label == null or count == _worker_count:
		return
	_worker_count = count
	_worker_label.text = str(count)
	if count > 0:
		_worker_sb.bg_color = Color(0.08, 0.16, 0.12, 0.94)
		_worker_sb.border_color = HUDStyle.JADE
		_worker_label.add_theme_color_override("font_color", Color(0.55, 0.93, 0.76))
	else:
		_worker_sb.bg_color = Color(0.06, 0.05, 0.04, 0.72)
		_worker_sb.border_color = Color(0.35, 0.28, 0.18, 0.5)
		_worker_label.add_theme_color_override("font_color", HUDStyle.TEXT_MUTED)


## The gathering rate lives in the tooltip (one-line strip); the cell has no rate line.
func set_rate(per_min: int) -> void:
	if kind != Kind.GATHERED:
		return
	if _base_tip.is_empty():
		_base_tip = tooltip_text
	tooltip_text = "%s\nGathering: +%d per minute" % [_base_tip, per_min]


func set_population(used: int, cap: int) -> void:
	_amount.text = "%d / %d" % [used, cap]
	_amount.add_theme_color_override("font_color", HUDStyle.TEXT_BAD if used >= cap else HUDStyle.TEXT)


func _flash(up: bool) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_amount.modulate = FLASH_UP if up else FLASH_DOWN
	_tween = create_tween()
	_tween.set_ignore_time_scale(true)
	_tween.tween_property(_amount, "modulate", Color(1, 1, 1, 1), 0.6).set_trans(Tween.TRANS_SINE)
