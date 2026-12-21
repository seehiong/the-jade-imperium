extends HBoxContainer
class_name HUDAgePlate
## Top-right Age counter (Valley Command / Village Strategy concepts): numeral emblem,
## "<Name> Age", five progress pips, and the game clock — on the same capped lacquer
## plate as HUDResourceBar.
##
## Five Ages, one per Town Center level (Age n = TC Lv n; data/buildings.json "levels").

const AGES := [
	{"name": "Discovery", "numeral": "I", "hall": "Timber Frontier Hall"},
	{"name": "Colonial", "numeral": "II", "hall": "Magistrate Courtyard"},
	{"name": "Fortress", "numeral": "III", "hall": "Imperial Pagoda Hall"},
	{"name": "Industrial", "numeral": "IV", "hall": "Grand Imperial Hall"},
	{"name": "Imperial", "numeral": "V", "hall": "Jade Citadel Palace"},
]
const NAME_COLORS := [
	Color(0.93, 0.76, 0.50), Color(0.98, 0.70, 0.58), Color(0.86, 0.90, 0.95),
	Color(0.98, 0.84, 0.56), Color(0.62, 0.95, 0.78),
]
const EMBLEM_PX := 24.0
const PIP_PX := 10.0
const NAME_MIN_W := 106.0   # fits longest Age name ("Discovery Age" / "Industrial Age")
const CLOCK_MIN_W := 56.0   # fits "00:00" and "9:59:59" without jitter

var age: int = 0

var _emblem: TextureRect
var _name: Label
var _pips: Array[TextureRect] = []
var _clock: Label
var _tween: Tween


func _init() -> void:
	add_theme_constant_override("separation", 0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	add_child(HUDArt.plate_cap(false))
	var body := HUDArt.plate_body()
	body.mouse_filter = Control.MOUSE_FILTER_PASS
	add_child(body)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 4)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(row)

	_emblem = HUDArt.icon("age_emblem_1", EMBLEM_PX)
	_emblem.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_emblem.pivot_offset = Vector2(EMBLEM_PX, EMBLEM_PX) * 0.5
	row.add_child(_emblem)

	# One line: "Colonial Age" (fixed width so Age-up never shifts the raid pill).
	_name = HUDStyle.label("", 14, HUDStyle.GOLD_BRIGHT, true)
	_name.custom_minimum_size = Vector2(NAME_MIN_W, 0)
	_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_name.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_name)

	row.add_child(HUDArt.plate_divider())
	var glass := HUDArt.icon("icon_clock", 20)
	glass.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(glass)
	_clock = HUDStyle.label("00:00", 14, HUDStyle.TEXT, true)
	_clock.custom_minimum_size = Vector2(CLOCK_MIN_W, 0)
	_clock.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_clock.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_clock)
	add_child(HUDArt.plate_cap(true))

	set_age(1, false)


## Compact: hide the Age name (the emblem and its tooltip still tell the Age) when the top
## bar is short of room.
func set_compact(on: bool) -> void:
	_name.visible = not on
	tooltip_text = _tooltip(age) if on else tooltip_text


## Follows `res_mgr`'s current_age and age_changed signal.
func bind(res_mgr: ResourceManager) -> void:
	if res_mgr == null:
		return
	set_age(res_mgr.current_age, false)
	res_mgr.age_changed.connect(func(a: int) -> void: set_age(a, true))


func set_age(p_age: int, animate: bool = true) -> void:
	var a := clampi(p_age, 1, AGES.size())
	if a == age:
		return
	age = a
	var info: Dictionary = AGES[a - 1]
	_emblem.texture = HUDArt.tex("age_emblem_%d" % a)
	_name.text = "%s Age" % info["name"]
	_name.add_theme_color_override("font_color", NAME_COLORS[a - 1])
	for i in range(_pips.size()):
		_pips[i].texture = HUDArt.tex("age_pip_on" if i < a else "age_pip_off")
	tooltip_text = _tooltip(a)
	get_child(1).tooltip_text = tooltip_text
	if animate:
		_celebrate()


static func format_time(seconds: float) -> String:
	var s := maxi(0, int(seconds))
	if s >= 3600:
		return "%dh %02dm" % [s / 3600, (s % 3600) / 60]
	return "%02d:%02d" % [s / 60, s % 60]


func set_time(seconds: float) -> void:
	_clock.text = format_time(seconds)


func _tooltip(a: int) -> String:
	var info: Dictionary = AGES[a - 1]
	var lines := [
		"Age %s — %s" % [info["numeral"], info["name"]],
		"Town Center Lv %d · %s" % [GameData.first_level(a), info["hall"]],
		"Troops up to Tier T%d" % (a * 2),
		"Progress: Age %d of %d" % [a, AGES.size()],
	]
	if a < AGES.size():
		lines.append("Next: %s Age (Town Center Lv %d)" % [AGES[a]["name"], GameData.first_level(a + 1)])
	else:
		lines.append("Final Age of the Imperium")
	return "\n".join(lines)


func _celebrate() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_emblem.scale = Vector2(1.45, 1.45)
	_name.modulate = Color(1.6, 1.5, 1.1)
	_tween = create_tween().set_parallel(true)
	_tween.set_ignore_time_scale(true)
	_tween.tween_property(_emblem, "scale", Vector2.ONE, 0.7).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_tween.tween_property(_name, "modulate", Color(1, 1, 1, 1), 1.2).set_trans(Tween.TRANS_SINE)
