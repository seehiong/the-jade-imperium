extends HBoxContainer
class_name HUDBuildingPanel
## Selected-building panel (Valley Command concept): an info side (portrait, name, level and
## Age, HP, the current job with its progress, the queue) and a 3 x 3 command grid built
## from the building's "commands" in data/buildings.json, followed by empty slots.
##   var p := HUDBuildingPanel.new(); p.bind(game, res_mgr, thumbs); p.show_building(b)

signal command_hovered(cmd: String)  # "" when the pointer leaves
signal toast(text: String)
signal move_requested(b: RTSBuilding)  # pick up an unstarted foundation (RTSGameHUD starts the ghost)

const AGES := ["I", "II", "III", "IV", "V"]
const AGE_NAMES := ["Discovery", "Colonial", "Fortress", "Industrial", "Imperial"]
const TILE := 44.0
const GRID_KEYS := ["Q", "W", "E", "R", "A", "S", "D", "F", "Z", "X", "C", "V"]

var _game: RTSGame
var _res: ResourceManager
var _thumbs: HUDThumbnails
var _b: RTSBuilding

var _portrait: TextureRect
var _name: Label
var _badge: Label
var _hp_bar: ProgressBar
var _hp_label: Label
var _job_tile: PanelContainer
var _job_label: Label
var _job_bar: ProgressBar
var _queue_row: HBoxContainer
var _grid: GridContainer
var _slot_cmds: Array[String] = []
var _armed_delete: int = 0
var _tick: float = 0.0
var _cmd_sig: String = ""  # what the grid was last built from; skip rebuilds that change nothing


func _init() -> void:
	add_theme_constant_override("separation", 12)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	# ---- info side
	var info := HBoxContainer.new()
	info.add_theme_constant_override("separation", 12)
	info.custom_minimum_size = Vector2(390, 0)
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(info)
	var frame := PanelContainer.new()
	frame.add_theme_stylebox_override("panel", HUDArt.nine("card_normal", Vector4(14, 14, 14, 14), Vector4(5, 5, 5, 5)))
	frame.custom_minimum_size = Vector2(122, 122)
	frame.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_child(frame)
	_portrait = TextureRect.new()
	_portrait.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_portrait.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_child(_portrait)

	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	info.add_child(v)
	_name = HUDStyle.label("", 18, HUDStyle.TEXT, true)
	v.add_child(_name)
	_badge = HUDStyle.label("", 12, HUDStyle.GOLD_BRIGHT, true)
	v.add_child(_badge)
	var hp_row := HBoxContainer.new()
	hp_row.add_theme_constant_override("separation", 6)
	hp_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(hp_row)
	var heart := HUDArt.icon("icon_hp", 16)
	heart.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hp_row.add_child(heart)
	_hp_bar = _bar(Color(0.36, 0.78, 0.30))
	_hp_bar.custom_minimum_size = Vector2(115, 9)
	_hp_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hp_row.add_child(_hp_bar)
	_hp_label = HUDStyle.label("", 13, HUDStyle.TEXT, true)
	hp_row.add_child(_hp_label)

	var job := HBoxContainer.new()
	job.add_theme_constant_override("separation", 8)
	job.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(job)
	_job_tile = PanelContainer.new()
	_job_tile.add_theme_stylebox_override("panel", HUDArt.nine("card_normal", Vector4(14, 14, 14, 14), Vector4(3, 3, 3, 3)))
	_job_tile.custom_minimum_size = Vector2(38, 38)
	_job_tile.mouse_filter = Control.MOUSE_FILTER_IGNORE
	job.add_child(_job_tile)
	var jv := VBoxContainer.new()
	jv.add_theme_constant_override("separation", 3)
	jv.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	jv.alignment = BoxContainer.ALIGNMENT_CENTER
	jv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	job.add_child(jv)
	_job_label = HUDStyle.label("", 13, HUDStyle.TEXT)
	jv.add_child(_job_label)
	_job_bar = _bar(Color(0.25, 0.55, 0.95))
	_job_bar.custom_minimum_size = Vector2(165, 8)
	jv.add_child(_job_bar)

	_queue_row = HBoxContainer.new()
	_queue_row.add_theme_constant_override("separation", 4)
	_queue_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(_queue_row)

	# ---- standardized 4 x 2 / 4 x 3 QWER command grid (zero dead filler columns)
	var sep := ColorRect.new()
	sep.color = Color(HUDStyle.GOLD_DIM, 0.6)
	sep.custom_minimum_size = Vector2(1, 0)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(sep)
	_grid = GridContainer.new()
	_grid.columns = 4
	_grid.add_theme_constant_override("h_separation", 5)
	_grid.add_theme_constant_override("v_separation", 5)
	_grid.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	add_child(_grid)


func bind(game: RTSGame, res: ResourceManager, thumbs: HUDThumbnails) -> void:
	_game = game
	_res = res
	_thumbs = thumbs
	if _res != null:
		_res.resources_changed.connect(_rebuild_commands)
	if _game != null:
		_game.auto_repair_changed.connect(func(_on: bool) -> void: _rebuild_commands())


func show_building(b: RTSBuilding) -> void:
	if _b != null and is_instance_valid(_b) and _b.queue_changed.is_connected(_on_queue_changed):
		_b.queue_changed.disconnect(_on_queue_changed)
	_b = b
	_armed_delete = 0
	_cmd_sig = ""
	if _b == null:
		return
	_b.queue_changed.connect(_on_queue_changed)
	_refresh_static()
	_rebuild_queue()
	_rebuild_commands()


func _process(delta: float) -> void:
	if _b == null or not is_instance_valid(_b) or not visible:
		return
	_hp_bar.value = float(_b.hp) / float(maxi(_b.max_hp, 1))
	var a := _b.age()
	_badge.text = "Level %d  ·  Age %s  %s" % [_b.level, AGES[a - 1], AGE_NAMES[a - 1]] + \
		(("  ·  Garrison %d / %d" % [_b.sheltered, _game.garrison_capacity(_b)]) if _game.garrison_capacity(_b) > 0
			else (("  ·  %d inside" % _b.sheltered) if _b.sheltered > 0 else ""))
	_hp_label.text = "%d / %d" % [_b.hp, _b.max_hp]
	if _b.farm != null and not _b.constructing and _b.current_job().is_empty() and _is_own_building():
		_job_bar.visible = true
		_job_bar.value = _b.farm.progress()
		_job_label.text = _b.farm.status_text() + "  ·  %d / %d farmers" % [_farmers(), _b.farm.field.max_gatherers]
		return
	if _b.constructing:
		_job_bar.visible = true
		_job_bar.value = _b.build_progress
		var n := _b.builders_now
		_job_label.text = "Under construction…  %d%%  ·  %s" % [int(_b.build_progress * 100.0),
			("%d builder%s" % [n, "" if n == 1 else "s"]) if n > 0 else "no builders — right-click with Villagers"]
		return
	if not _is_own_building():
		_job_bar.visible = false
		_job_label.text = "Enemy building"
		return
	var j := _b.current_job()
	_job_bar.visible = not j.is_empty()
	_job_bar.value = _b.progress()
	if j.is_empty():
		_job_label.text = "Rally point set — idle" if _b.rally_point != null else "Idle"
	else:
		var remain := maxf(0.0, float(j["time"]) - float(j["elapsed"]))
		_job_label.text = "%s…  %ds" % [_job_text(j), int(ceil(remain))]
	_tick += delta
	if _tick > 0.5:
		_tick = 0.0
		if _armed_delete > 0 and Time.get_ticks_msec() > _armed_delete:
			_armed_delete = 0
		_rebuild_commands()


func _is_own_building() -> bool:
	return _b != null and (_game == null or _b.team == _game.local_team_id())


# ------------------------------------------------------------------ info ----

func _refresh_static() -> void:
	_portrait.texture = _thumbs.get_thumbnail(GameData.model_path(_b.data.id, _b.level, RTSGame.team_settlement(_b.team)))
	_name.text = _b.data.display_name
	var a := _b.age()
	_badge.text = "Level %d  ·  Age %s  %s" % [_b.level, AGES[a - 1], AGE_NAMES[a - 1]]


func _on_queue_changed(_x: RTSBuilding) -> void:
	_refresh_static()
	_rebuild_queue()
	_rebuild_commands()


func _rebuild_queue() -> void:
	for c in _queue_row.get_children():
		c.queue_free()
	for c in _job_tile.get_children():
		c.queue_free()
	if not _is_own_building():
		return
	if _b.constructing:
		_job_tile.add_child(HUDArt.icon("icon_cmd_repair", 30))
	var j := _b.current_job()
	if not j.is_empty() and not _b.constructing:
		_job_tile.add_child(_job_glyph(j, 30))
	for i in range(_b.queue.size()):
		var qj: Dictionary = _b.queue[i]
		var t := HUDArt.tile_button("", 28, 0, "%s — click to cancel (refund)" % _job_text(qj))
		t.add_child(_centered(_job_glyph(qj, 21), 21))
		var idx := i
		t.pressed.connect(func() -> void: _game.cmd_cancel_job(_b, idx))
		_queue_row.add_child(t)
	for i in range(_b.queue.size(), RTSBuilding.MAX_QUEUE):
		var e := _empty_slot()
		e.custom_minimum_size = Vector2(28, 28)
		_queue_row.add_child(e)


# -------------------------------------------------------------- commands ----

func _has_cmd(cmd: String) -> bool:
	return _b != null and _b.data.commands.has(cmd)


func trigger_slot(idx: int) -> bool:
	if not visible or _b == null or not is_instance_valid(_b) or not _is_own_building():
		return false
	if idx < 0 or idx >= _slot_cmds.size():
		return false
	_run(_slot_cmds[idx])
	return true


func _rebuild_commands() -> void:
	if _b == null or not is_instance_valid(_b):
		return
	if not _is_own_building():
		_cmd_sig = "enemy:%d" % _b.get_instance_id()
		_slot_cmds.clear()
		for c in _grid.get_children():
			c.queue_free()
		return
	var cmds: Array = []
	for cmd in _b.data.commands:
		# auto_age maps: buildings level up with the Town Center, so only the TC keeps Upgrade.
		if str(cmd) == "upgrade" and _game.upgrade_mode == "auto_age" and _b.data.id != "TC":
			continue
		cmds.append(str(cmd))
	if _game != null and _game.can_move_site(_b):
		cmds.insert(0, "move")
	# Resources tick constantly; rebuilding frees the hovered tile and drops its detail card,
	# so only rebuild when a tile would actually look different.
	var auto_g := int(_game != null and _game.auto_repair_enabled)
	var auto_b := int(_b.auto_repair)
	var sig := "%d|%d|%d|%d|%d" % [_b.get_instance_id(), _armed_delete, int(_b.farm != null and _b.farm.auto_replant), auto_g, auto_b]
	for cmd in cmds:
		sig += "|" + cmd + ":" + _block_reason(cmd) + _trade_price_text(cmd)
	if sig == _cmd_sig:
		return
	_cmd_sig = sig
	_slot_cmds.clear()
	for c in _grid.get_children():
		c.queue_free()
	for i in range(cmds.size()):
		var cmd := str(cmds[i])
		_slot_cmds.append(cmd)
		var key_cap: String = GRID_KEYS[i] if i < GRID_KEYS.size() else ""
		_grid.add_child(_command_tile(cmd, key_cap))
	var target_slots := 8 if cmds.size() <= 8 else 12
	for i in range(cmds.size(), target_slots):
		_grid.add_child(_empty_slot())


func _command_tile(cmd: String, key_cap: String = "") -> Button:
	var parts := cmd.split(":")
	var kind := parts[0]
	var arg := parts[1] if parts.size() > 1 else ""
	var block := _block_reason(cmd)
	var icon_svg := ""
	match kind:
		"research": icon_svg = "" if GameData.research_icon(arg) != null else "icon_cmd_research"
		"replant": icon_svg = "icon_cmd_replant"
		"auto_replant": icon_svg = "icon_cmd_auto_replant"
		"upgrade": icon_svg = "icon_cmd_upgrade"
		"rally": icon_svg = "icon_cmd_rally"
		"repair": icon_svg = "icon_cmd_repair"
		"ungarrison": icon_svg = "icon_cmd_return"
		"delete": icon_svg = "icon_cmd_delete"
		"move": icon_svg = "icon_cmd_move"
		"trade": icon_svg = "icon_" + arg
	var b := HUDArt.tile_button(icon_svg, TILE, 32, _tooltip(cmd, block))
	if kind == "trade":
		# Buy price (Jade) on top, sell price on the bottom.
		var mk := _game.market_for(_b.team)
		var tag := HUDStyle.label("B%d" % mk.buy_price(arg), 10, Color(0.55, 0.95, 0.6), true)
		tag.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		tag.offset_left = -34
		tag.offset_top = 3
		tag.offset_right = -4
		tag.offset_bottom = 16
		tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		tag.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(tag)
		var price := HUDStyle.label("S%d" % mk.sell_price(arg), 10, Color(1.0, 0.78, 0.4), true)
		price.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		price.offset_left = -40
		price.offset_top = -17
		price.offset_right = -4
		price.offset_bottom = -3
		price.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		price.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(price)
	if kind == "trade":
		var trade_res := arg
		b.gui_input.connect(func(ev: InputEvent) -> void:
			if not _is_own_building():
				return
			if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
				var err := _game.cmd_market_trade(_b.team, "sell", trade_res)
				if not err.is_empty():
					toast.emit(err)
				_rebuild_commands()
				b.accept_event())
	if kind == "train":
		b.add_child(_centered(HUDArt.icon(HUDArt.glyph_svg(arg), 35), 35))
	elif kind == "research" and icon_svg.is_empty():
		b.add_child(_centered(_tex_icon(GameData.research_icon(arg), 36), 36))
	if not key_cap.is_empty():
		var hk := HUDArt.hotkey_badge(key_cap)
		hk.position = Vector2(2, 2)
		b.add_child(hk)
	var done := kind == "research" and _res.researched.has(arg)
	if done:
		# Finished research keeps its full colour and reads as owned without hovering.
		var gold := HUDStyle.panel(Color(0.30, 0.23, 0.09, 1.0), HUDStyle.GOLD_BRIGHT, 3, 3, Vector4(4, 4, 4, 4))
		var gold_hi := HUDStyle.panel(Color(0.38, 0.29, 0.11, 1.0), HUDStyle.GOLD_BRIGHT, 3, 3, Vector4(4, 4, 4, 4))
		for state in ["normal", "disabled"]:
			b.add_theme_stylebox_override(state, gold)
		for state in ["hover", "pressed", "hover_pressed"]:
			b.add_theme_stylebox_override(state, gold_hi)
		var badge := Control.new()
		badge.custom_minimum_size = Vector2(16, 16)
		badge.set_anchors_preset(Control.PRESET_TOP_RIGHT)
		badge.offset_left = -20
		badge.offset_top = 4
		badge.offset_right = -4
		badge.offset_bottom = 20
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		badge.draw.connect(func() -> void:
			var c := Vector2(8, 8)
			badge.draw_circle(c, 8.0, Color(0.10, 0.07, 0.03))
			badge.draw_circle(c, 6.8, HUDStyle.GOLD_BRIGHT)
			badge.draw_polyline(PackedVector2Array([c + Vector2(-3.5, 0), c + Vector2(-1, 2.8), c + Vector2(3.5, -2.8)]), Color(0.10, 0.07, 0.03), 2.0))
		b.add_child(badge)
	elif block.begins_with("In progress"):
		b.modulate = Color(1.0, 0.8, 0.45)  # busy elsewhere: amber, not grey
	elif not block.is_empty():
		b.modulate = Color(0.55, 0.55, 0.55)
	if kind == "auto_replant" and _b.farm != null:
		# ON / OFF badge on the toggle.
		var on := _b.farm.auto_replant
		var badge := HUDStyle.label("ON" if on else "OFF", 11, Color(0.55, 0.95, 0.6) if on else HUDStyle.TEXT_BAD, true)
		badge.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		badge.offset_left = -30
		badge.offset_top = -17
		badge.offset_right = -5
		badge.offset_bottom = -3
		badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		b.add_child(badge)
		if not on:
			b.modulate = Color(0.75, 0.75, 0.75)
	if kind == "repair":
		var global_on := _game != null and _game.auto_repair_enabled
		var eff_on := global_on and _b.auto_repair
		var badge_txt := "AUTO" if eff_on else "OFF"
		var badge_col := Color(0.55, 0.95, 0.6) if eff_on else (HUDStyle.TEXT_BAD if not _b.auto_repair else HUDStyle.TEXT_MUTED)
		var ar_badge := HUDStyle.label(badge_txt, 10, badge_col, true)
		ar_badge.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
		ar_badge.offset_left = -36
		ar_badge.offset_top = -17
		ar_badge.offset_right = -4
		ar_badge.offset_bottom = -3
		ar_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		ar_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		b.add_child(ar_badge)
		var target_b := _b
		b.gui_input.connect(func(ev: InputEvent) -> void:
			if not _is_own_building():
				return
			if ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_RIGHT:
				if target_b == null or not is_instance_valid(target_b):
					return
				var next_ar := not target_b.auto_repair
				var err := _game.cmd_set_building_auto_repair(target_b, next_ar)
				if not err.is_empty():
					toast.emit(err)
				else:
					toast.emit("%s auto-repair: %s" % [target_b.data.display_name, "ON" if next_ar else "OFF"])
				_rebuild_commands()
				b.accept_event())
	if kind == "delete" and _armed_delete > 0:
		b.modulate = Color(1.5, 0.75, 0.7)
	b.pressed.connect(func() -> void: _run(cmd))
	b.mouse_entered.connect(func() -> void: command_hovered.emit(cmd))
	b.mouse_exited.connect(func() -> void:
		# A tile freed by a rebuild also "exits"; keep the detail card if the pointer is still over the grid.
		if b.is_queued_for_deletion() and _grid.get_global_rect().has_point(get_viewport().get_mouse_position()):
			return
		command_hovered.emit(""))
	return b


func _block_reason(cmd: String) -> String:
	var parts := cmd.split(":")
	if _b.constructing and parts[0] != "delete" and parts[0] != "move":
		return "Under construction"
	match parts[0]:
		"train":
			var u := GameData.unit(parts[1])
			if not _res.can_afford(GameData.int_cost(u.get("cost", {}))):
				return "Not enough resources"
		"research":
			var t := GameData.tech(parts[1])
			if _res.researched.has(parts[1]):
				return "Researched"
			var busy := _game.research_queued_at(parts[1], _b.team)
			if busy != null:
				return "In progress" if busy == _b else "In progress at %s" % busy.data.display_name
			var why := _game.research_block(_b, parts[1])
			if not why.is_empty():
				return why
			if not _res.can_afford(GameData.int_cost(t.get("cost", {}))):
				return "Not enough resources"
		"upgrade":
			var why := _game.upgrade_block(_b)
			if not why.is_empty():
				return why
			if not _res.can_afford(GameData.upgrade_cost(_b.data.id, _b.level + 1)):
				return "Not enough resources"
		"replant":
			if _b.farm == null or _b.farm.state != RTSFarm.State.FALLOW:
				return "The field is not fallow"
			if not _res.can_afford(GameData.int_cost(GameData.building("FM").get("farm", {}).get("replant_cost", {}))):
				return "Not enough resources"
		"repair":
			if _b.hp >= _b.max_hp:
				return "Already at full health"
		"ungarrison":
			if _b.sheltered == 0:
				return "Nobody inside"
		"trade":
			if not _game.has_finished_market(_b.team):
				return "Needs a finished Market"
			var mk := _game.market_for(_b.team)
			if _res.jade < mk.buy_price(parts[1]) and _res.get_amount(parts[1]) < mk.lot:
				return "Not enough Jade or %s" % parts[1].capitalize()
	return ""


## Jade price shown on a buy/sell tile ("" for other commands).
func _trade_price_text(cmd: String) -> String:
	var parts := cmd.split(":")
	if _game == null or _b == null or parts.size() < 2 or parts[0] != "trade":
		return ""
	var mk := _game.market_for(_b.team)
	return "%d/%d" % [mk.buy_price(parts[1]), mk.sell_price(parts[1])]


## Shift+click on a trade tile: pay with 100 of the resource you hold most of.
func _exchange_into(to: String) -> void:
	var from := ""
	var most := -1
	for r in RTSMarket.RESOURCES:
		if r != to and _res.get_amount(r) > most:
			most = _res.get_amount(r)
			from = r
	var lot := _game.market_for(_b.team).lot
	var err := _game.cmd_market_trade(_b.team, "exchange", from, to)
	if err.is_empty():
		toast.emit("Exchanged %d %s for %d %s" % [lot, from.capitalize(), lot, to.capitalize()])
	else:
		toast.emit(err)
	_rebuild_commands()


func _tooltip(cmd: String, block: String) -> String:
	var t := command_title(cmd, _b)
	var base := t if block.is_empty() else "%s\n(%s)" % [t, block]
	if cmd == "repair" and _b != null:
		var global_on := _game != null and _game.auto_repair_enabled
		var state := "On" if (global_on and _b.auto_repair) else ("Off (building)" if not _b.auto_repair else "Off (global)")
		base += "\nAuto-Repair: %s · Right-click: toggle per building · M: global toggle" % state
	return base


func _run(cmd: String) -> void:
	if not _is_own_building():
		return
	var parts := cmd.split(":")
	var err := ""
	match parts[0]:
		"train": err = _game.cmd_queue_train(_b, parts[1])
		"research": err = _game.cmd_queue_research(_b, parts[1])
		"upgrade": err = _game.cmd_queue_upgrade(_b)
		"repair": err = _game.cmd_queue_repair(_b)
		"ungarrison":
			if _b.sheltered == 0:
				err = "Nobody inside"
			else:
				err = _game.cmd_ungarrison(_b)
		"replant": err = _game.cmd_farm_replant(_b)
		"trade":
			if Input.is_key_pressed(KEY_SHIFT):
				_exchange_into(parts[1])
				return
			err = _game.cmd_market_trade(_b.team, "buy", parts[1])
			_rebuild_commands()
		"auto_replant":
			if _b.farm != null:
				var next_ar := not _b.farm.auto_replant
				err = _game.cmd_farm_auto_replant(_b, next_ar)
				if err.is_empty():
					toast.emit("Auto-replant %s" % ("on" if next_ar else "off"))
				_rebuild_commands()
		"rally":
			toast.emit("Right-click the ground to set the rally point")
			return
		"move":
			move_requested.emit(_b)
			return
			_rebuild_commands()
		"delete":
			if _is_last_town_center(_b):
				_confirm_last_tc_demolish(_b)
				return
			if _armed_delete == 0:
				_armed_delete = Time.get_ticks_msec() + 2500
				toast.emit("Click Demolish again to confirm")
				_rebuild_commands()
				return
			_armed_delete = 0
			_game.cmd_demolish(_b)
			return
	if not err.is_empty():
		toast.emit(err)


## Your only finished-or-not Town Center: losing it ends the game (rts_objectives.gd).
func _is_last_town_center(b: RTSBuilding) -> bool:
	var lt := _game.local_team_id() if _game != null else TeamColors.PLAYER
	if b == null or b.data.id != "TC" or b.team != lt:
		return false
	for x in _game.get_buildings_for(b.team):
		if x != b and x.data.id == "TC" and not x.demolishing:
			return false
	return true


## Demolishing the last Town Center loses the game: ask first, in a dialog.
func _confirm_last_tc_demolish(b: RTSBuilding) -> void:
	var dlg := ConfirmationDialog.new()
	dlg.title = "Demolish your last Town Center?"
	dlg.dialog_text = "This is your last Town Center.\nDemolishing it loses the game."
	dlg.ok_button_text = "Demolish"
	dlg.cancel_button_text = "Keep it"
	dlg.confirmed.connect(func() -> void:
		if is_instance_valid(b) and not b.demolishing:
			_game.cmd_demolish(b))
	dlg.visibility_changed.connect(func() -> void:
		if not dlg.visible:
			dlg.queue_free())
	add_child(dlg)
	dlg.popup_centered()


## Title used by tooltips and the detail card.
static func command_title(cmd: String, b: RTSBuilding) -> String:
	var parts := cmd.split(":")
	match parts[0]:
		"train": return "Train %s" % GameData.unit(parts[1]).get("name", parts[1])
		"research": return "Research %s" % GameData.tech(parts[1]).get("name", parts[1])
		"upgrade":
			var to := b.level + 1
			if b.data.id == "TC" and GameData.age_of_level(to) > b.age():
				return "Advance to Age %s (Level %d)" % [AGES[GameData.age_of_level(to) - 1], to]
			return "Upgrade to Level %d" % to
		"rally": return "Set Rally Point"
		"replant": return "Replant Field"
		"auto_replant": return "Auto-replant: %s" % ("On" if b.farm == null or b.farm.auto_replant else "Off")
		"repair": return "Repair"
		"ungarrison": return "Ungarrison (%d inside)" % b.sheltered
		"delete": return "Cancel construction (refund)" if b.constructing else "Demolish"
		"move": return "Move: pick a new spot (R: turn · Right-click: keep it here). A standing building rebuilds itself there in %ds at its level; an unstarted foundation just moves" % int(RTSGame.MOVE_TIME)
		"trade": return "Trade %s" % parts[1].capitalize()
	return cmd


# --------------------------------------------------------------- helpers ----

func _job_text(j: Dictionary) -> String:
	match str(j["type"]):
		"train": return "Creating %s" % GameData.unit(str(j["id"])).get("name", j["id"])
		"research": return "Researching %s" % GameData.tech(str(j["id"])).get("name", j["id"])
		"upgrade": return "Upgrading to Level %s" % j["id"]
		"repair": return "Repairing"
	return str(j["type"])


func _job_glyph(j: Dictionary, px: float) -> Control:
	match str(j["type"]):
		"train": return HUDArt.icon(HUDArt.glyph_svg(str(j["id"])), px)
		"research":
			var t := GameData.research_icon(str(j["id"]))
			return _tex_icon(t, px) if t != null else HUDArt.icon("icon_cmd_research", px)
		"upgrade": return HUDArt.icon("icon_cmd_upgrade", px)
	return HUDArt.icon("icon_cmd_repair", px)


func _centered(c: Control, px: float) -> Control:
	c.set_anchors_preset(Control.PRESET_CENTER)
	c.offset_left = -px * 0.5
	c.offset_top = -px * 0.5
	c.offset_right = px * 0.5
	c.offset_bottom = px * 0.5
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return c


func _empty_slot() -> PanelContainer:
	var p := PanelContainer.new()
	var sb := HUDArt.nine("tile_pressed", Vector4(12, 12, 12, 12), Vector4.ZERO)
	sb.modulate_color = Color(0.6, 0.6, 0.6, 0.55)
	p.add_theme_stylebox_override("panel", sb)
	p.custom_minimum_size = Vector2(TILE, TILE)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p


func _bar(fill: Color) -> ProgressBar:
	var pb := ProgressBar.new()
	pb.min_value = 0.0
	pb.max_value = 1.0
	pb.show_percentage = false
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.05, 0.04, 0.03)
	bg.border_color = HUDStyle.GOLD_DIM
	bg.set_border_width_all(1)
	bg.set_corner_radius_all(2)
	var fg := StyleBoxFlat.new()
	fg.bg_color = fill
	fg.set_corner_radius_all(2)
	pb.add_theme_stylebox_override("background", bg)
	pb.add_theme_stylebox_override("fill", fg)
	pb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return pb


## Farmers assigned to this farm (working, or walking a load to the drop-off).
func _farmers() -> int:
	var g := get_tree().get_first_node_in_group("rts_game") as RTSGame
	return int(g.gatherers_on(_b.farm.field)["assigned"]) if g != null else _b.farm.field.gatherer_count()


func _tex_icon(t: Texture2D, px: float) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = t
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	tr.custom_minimum_size = Vector2(px, px)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr
