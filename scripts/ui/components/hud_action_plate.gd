extends HBoxContainer
class_name HUDActionPlate
## Top-right action plate: gold-rimmed tile buttons (pause, game speed, menu) on the same
## capped lacquer plate and height as HUDResourceBar and HUDAgePlate.
##   var plate := HUDActionPlate.new()
##   var pause := plate.add_action("icon_act_pause", "Pause (P)", true)

const TILE_PX := 32.0
const ICON_PX := 22.0

var _row: HBoxContainer


func _init() -> void:
	add_theme_constant_override("separation", 0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(HUDArt.plate_cap(false))
	var body := HUDArt.plate_body()
	add_child(body)
	_row = HBoxContainer.new()
	_row.add_theme_constant_override("separation", 3)
	_row.alignment = BoxContainer.ALIGNMENT_CENTER
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(_row)
	add_child(HUDArt.plate_cap(true))


## Adds a tile button. Toggle buttons show the pressed tile while on.
func add_action(icon_name: String, tip: String, toggle: bool = false) -> Button:
	var b := HUDArt.tile_button(icon_name, TILE_PX, ICON_PX, tip)
	b.toggle_mode = toggle
	b.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_row.add_child(b)
	return b


func add_divider() -> void:
	_row.add_child(HUDArt.plate_divider())
