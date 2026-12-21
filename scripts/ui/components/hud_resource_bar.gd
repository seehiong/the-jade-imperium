extends HBoxContainer
class_name HUDResourceBar
## Top-middle resource bar from the Village Strategy / Valley Command concepts:
## filigree end caps, lacquer body with a double gold rim, gold dividers between cells.
##
## Standard layout via bind(): the 4 gathered resources (Food, Wood, Stone, Gold),
## the special resource (Jade), then Population. Gathered rates are "gathered in the
## last RATE_WINDOW seconds of game time", tracked here from ResourceManager changes.
## Jade is collected, not mined, so it shows no rate.
## Custom layouts can call add_cell() directly instead of bind().

const GATHERED := ["food", "wood", "stone", "gold"]
const SPECIAL := ["jade"]
const TIPS := {
	"food": "Food — harvested from wheat fields and Farms.",
	"wood": "Wood — chopped from forests, dropped at a Lumber Camp.",
	"stone": "Stone — quarried from rock deposits.",
	"gold": "Gold — mined from gold deposits.",
	"jade": "Jade — imperial collectible (relics, treasures, trade routes, shipments); cannot be mined.\nSpent on elite troops, Age advancement and General gear.",
	"pop": "Population — used / capacity. Build Houses to raise the cap.",
}
const RATE_WINDOW := 60.0

var _row: HBoxContainer
var _cells: Dictionary = {}
var _res: ResourceManager
var _elapsed: float = 0.0
var _tick: float = 0.0
var _last: Dictionary = {}
var _gathered: Dictionary = {}
var _rates: Dictionary = {}
var _log: Array = []


func _init() -> void:
	add_theme_constant_override("separation", 0)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	add_child(HUDArt.plate_cap(false))
	var body := HUDArt.plate_body()
	add_child(body)
	_row = HBoxContainer.new()
	_row.add_theme_constant_override("separation", 2)
	_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.add_child(_row)
	add_child(HUDArt.plate_cap(true))


func add_cell(id: String, kind: HUDResourceCell.Kind, tooltip: String = "") -> HUDResourceCell:
	if _row.get_child_count() > 0:
		_row.add_child(HUDArt.plate_divider())
	var cell := HUDResourceCell.new(id, kind, tooltip if not tooltip.is_empty() else str(TIPS.get(id, "")))
	_row.add_child(cell)
	_cells[id] = cell
	return cell


func get_cell(id: String) -> HUDResourceCell:
	return _cells.get(id)


## Builds the standard layout and follows `res_mgr`.
func bind(res_mgr: ResourceManager) -> void:
	for id in GATHERED:
		add_cell(id, HUDResourceCell.Kind.GATHERED)
	for id in SPECIAL:
		add_cell(id, HUDResourceCell.Kind.SPECIAL)
	add_cell("pop", HUDResourceCell.Kind.POPULATION)
	_res = res_mgr
	if _res == null:
		return
	for id in GATHERED + SPECIAL:
		_last[id] = _res.get_amount(id)
		_gathered[id] = 0
	_res.resources_changed.connect(_on_resources_changed)
	_refresh_amounts()
	_refresh_rates()


## Total of `id` gathered (or, for Jade, collected) since bind(); spending is not subtracted.
func get_gathered(id: String) -> int:
	return int(_gathered.get(id, 0))


func get_rate(id: String) -> int:
	return int(_rates.get(id, 0))


func set_worker_counts(counts: Dictionary) -> void:
	for id in GATHERED:
		if _cells.has(id):
			(_cells[id] as HUDResourceCell).set_workers(int(counts.get(id, 0)))


func _process(delta: float) -> void:
	_elapsed += delta  # game time: frozen while paused, faster at x2/x3
	_tick += delta
	if _tick >= 1.0:
		_tick = 0.0
		_refresh_rates()


func _on_resources_changed() -> void:
	for id in GATHERED + SPECIAL:
		var now := _res.get_amount(id)
		var delta := now - int(_last.get(id, now))
		if delta > 0:
			_gathered[id] = int(_gathered.get(id, 0)) + delta
			if GATHERED.has(id):
				_log.append([_elapsed, id, delta])
		_last[id] = now
	_refresh_amounts()


func _refresh_amounts() -> void:
	for id in GATHERED + SPECIAL:
		(_cells[id] as HUDResourceCell).set_amount(_res.get_amount(id))
	(_cells["pop"] as HUDResourceCell).set_population(_res.pop_used, _res.pop_cap)


func _refresh_rates() -> void:
	var cutoff := _elapsed - RATE_WINDOW
	while not _log.is_empty() and float(_log[0][0]) < cutoff:
		_log.pop_front()
	var sums := {}
	for e in _log:
		sums[e[1]] = int(sums.get(e[1], 0)) + int(e[2])
	_rates = sums
	for id in GATHERED:
		if _cells.has(id):
			(_cells[id] as HUDResourceCell).set_rate(int(sums.get(id, 0)))
