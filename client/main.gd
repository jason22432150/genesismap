extends Control
## The editor submits typed brushes to Rust; Godot owns only the camera and UI.
const AtlasView = preload("res://atlas_view.gd")
const Smoke = preload("res://editor_smoke.gd")
const EDGE := AtlasView.EDGE
const TERRAINS := ["Grassland", "Forest", "Mountain", "River", "Desert", "Snow", "Mana"]
const TERRAIN_ZH := ["草地", "森林", "山脈", "河流", "沙漠", "雪地", "魔力區域"]
const RESOURCES := ["Erase", "Food", "Wood", "Stone"]
const RESOURCE_ZH := ["清除", "食物", "木材", "石材"]
const TOOLS := ["Inspect", "Select rectangle", "Paint terrain", "Connected fill", "Raise", "Lower", "Set height", "Smooth", "Deposit"]
const TOOL_ZH := ["檢視地塊", "矩形選取", "塗繪地形", "連通填滿", "提高地勢", "降低地勢", "設定高度", "平滑地勢", "配置資源"]
const SPECIES := ["Human", "Elf", "Dwarf", "Orc"]
const SPECIES_ZH := ["人類", "精靈", "矮人", "獸人"]
const MINT := Color("#a6d5b3")
const MUTED := Color("#adc2b6")
enum Tool { INSPECT, SELECT, PAINT, FILL, RAISE, LOWER, HEIGHT, SMOOTH, DEPOSIT }
const INVALID := Vector2i(-1, -1)

var world: Object
var chinese := true
var atlas: AtlasView
var sidebar: VBoxContainer
var controls: VBoxContainer
var terrain_row: HBoxContainer
var brush_row: HBoxContainer
var height_row: HBoxContainer
var resource_row: HBoxContainer
var quantity_row: HBoxContainer
var state_label: Label
var status_label: Label
var region_label: Label
var pick_label: Label
var seed_input: LineEdit
var width_input: SpinBox
var height_input: SpinBox
var tool_select: OptionButton
var terrain_select: OptionButton
var species_select: OptionButton
var resource_select: OptionButton
var radius_input: SpinBox
var elevation_input: SpinBox
var amount_input: SpinBox
var density_input: SpinBox
var apply_button: Button
var region := Vector2i.ZERO
var selected := INVALID
var drag_start := INVALID
var selection := Rect2i()
var ui_snapshot: Dictionary
var message := ""
var archive_override := "" # Only the headless smoke uses a unique scratch slot.

func _ready() -> void:
	if not ClassDB.class_exists("GenesisWorld"):
		var error := "GenesisMap: Rust extension not loaded. Build and copy genesis-bridge (see README)."
		push_error(error)
		add_child(_label(error, 18, Color.SALMON))
		if DisplayServer.get_name() == "headless":
			get_tree().quit(2)
		return
	world = ClassDB.instantiate("GenesisWorld")
	world.begin_world(42)
	_make_layout()
	_refresh()
	_sync_world_fields()
	if "--genesis-smoke" in OS.get_cmdline_user_args():
		call_deferred("_smoke")

func _tr(zh: String, en: String) -> String:
	return zh if chinese else en

func _label(value: String, size_px := 16, tint := Color.WHITE) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", size_px)
	label.add_theme_color_override("font_color", tint)
	return label

func _button(value: String, callback: Callable, name_id := "") -> Button:
	var b := Button.new()
	b.text = value
	if not name_id.is_empty():
		b.name = name_id
	b.custom_minimum_size.y = 31
	b.pressed.connect(callback)
	return b

func _row(parent: Container) -> HBoxContainer:
	var row := HBoxContainer.new()
	parent.add_child(row)
	return row

func _section(value: String) -> void:
	sidebar.add_child(HSeparator.new())
	sidebar.add_child(_label(value, 12, MINT))

func _options(parent: Container, values: Array, name_id: String) -> OptionButton:
	var field := OptionButton.new()
	field.name = name_id
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for text: String in values:
		field.add_item(text)
	parent.add_child(field)
	return field

func _number(parent: Container, label: String, least: int, most: int, value: int, name_id: String) -> SpinBox:
	parent.add_child(_label(label, 14, MUTED))
	var field := SpinBox.new()
	field.name = name_id
	field.min_value = least
	field.max_value = most
	field.value = value
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(field)
	return field

func _make_layout() -> void:
	var body := HBoxContainer.new()
	add_child(body)
	body.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	body.add_theme_constant_override("separation", 0)
	var panel := PanelContainer.new()
	panel.custom_minimum_size.x = 333
	body.add_child(panel)
	var box_style := StyleBoxFlat.new()
	box_style.bg_color = Color("#182824")
	for side in [SIDE_LEFT, SIDE_RIGHT]:
		box_style.set_content_margin(side, 16)
	for side in [SIDE_TOP, SIDE_BOTTOM]:
		box_style.set_content_margin(side, 13)
	panel.add_theme_stylebox_override("panel", box_style)
	var scroll := ScrollContainer.new()
	scroll.name = "ToolScroll"
	panel.add_child(scroll)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	sidebar = VBoxContainer.new()
	sidebar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sidebar.add_theme_constant_override("separation", 6)
	scroll.add_child(sidebar)

	var stage := VBoxContainer.new()
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(stage)
	var header := MarginContainer.new()
	header.add_theme_constant_override("margin_left", 14)
	stage.add_child(header)
	region_label = _label("", 15, MINT)
	region_label.custom_minimum_size.y = 40
	header.add_child(region_label)
	atlas = AtlasView.new()
	atlas.name = "MapViewport"
	atlas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.add_child(atlas)
	atlas.picked.connect(_pick)
	atlas.dragged.connect(_drag)
	atlas.released.connect(_release)
	var footer := MarginContainer.new()
	footer.add_theme_constant_override("margin_left", 14)
	footer.add_theme_constant_override("margin_top", 7)
	footer.add_theme_constant_override("margin_bottom", 8)
	stage.add_child(footer)
	var readout := VBoxContainer.new()
	footer.add_child(readout)
	pick_label = _label("", 14, MINT)
	readout.add_child(pick_label)
	status_label = _label("", 13, MUTED)
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size.y = 19
	readout.add_child(status_label)
	_build_sidebar()

func _build_sidebar() -> void:
	for child in sidebar.get_children():
		sidebar.remove_child(child)
		child.queue_free()
	sidebar.add_child(_label("GENESIS  /  MAP", 27, Color("#f3eddb")))
	var brand := _row(sidebar)
	var label := _label(_tr("製圖工作臺　P02", "Atlas workshop   P02"), 14, MINT)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brand.add_child(label)
	brand.add_child(_button(_tr("English", "繁體中文"), _toggle_language, "Language"))
	_section(_tr("01   地圖工具", "01   MAP TOOLS"))
	tool_select = _options(sidebar, TOOL_ZH if chinese else TOOLS, "Tool")
	tool_select.item_selected.connect(_update_tool)
	controls = VBoxContainer.new()
	sidebar.add_child(controls)
	terrain_row = _row(controls)
	terrain_row.add_child(_label(_tr("地形", "Terrain"), 14, MUTED))
	terrain_select = _options(terrain_row, TERRAIN_ZH if chinese else TERRAINS, "Terrain")
	brush_row = _row(controls)
	radius_input = _number(brush_row, _tr("半徑（格）", "Radius (tiles)"), 0, 16, 0, "Radius")
	height_row = _row(controls)
	elevation_input = _number(height_row, _tr("高度", "Elevation"), -32, 64, 1, "Elevation")
	resource_row = _row(controls)
	resource_row.add_child(_label(_tr("資源", "Deposit"), 14, MUTED))
	resource_select = _options(resource_row, RESOURCE_ZH if chinese else RESOURCES, "Deposit")
	resource_select.select(1)
	resource_select.item_selected.connect(func(_i: int) -> void: _update_tool(tool_select.selected))
	quantity_row = _row(controls)
	amount_input = _number(quantity_row, _tr("存量", "Amount"), 1, 1000, 100, "Amount")
	density_input = _number(quantity_row, _tr("密度%", "Density%"), 0, 100, 100, "Density")
	var actions := _row(sidebar)
	apply_button = _button(_tr("套用至選取區", "Apply to selection"), _apply_selection, "ApplySelection")
	actions.add_child(apply_button)
	actions.add_child(_button(_tr("清除選取", "Clear selection"), _clear_selection, "ClearSelection"))
	var history := _row(sidebar)
	history.add_child(_button(_tr("復原", "Undo"), _undo, "Undo"))
	history.add_child(_button(_tr("重做", "Redo"), _redo, "Redo"))
	_section(_tr("02   投影與移動", "02   CAMERA"))
	var nav := _row(sidebar)
	for pair in [["←", Vector2i.LEFT], ["↑", Vector2i.UP], ["↓", Vector2i.DOWN], ["→", Vector2i.RIGHT]]:
		nav.add_child(_button(pair[0], _pan.bind(pair[1])))
	var lens := _row(sidebar)
	lens.add_child(_button(_tr("轉向", "Rotate"), _rotate, "Rotate"))
	lens.add_child(_button("−", atlas.zoom_by.bind(2.0)))
	lens.add_child(_button("+", atlas.zoom_by.bind(-2.0)))
	var grid := CheckButton.new()
	grid.name = "Grid"
	grid.text = _tr("格線", "Grid")
	grid.button_pressed = atlas.show_grid
	grid.toggled.connect(func(show_lines: bool) -> void:
		atlas.show_grid = show_lines
		atlas.redraw_overlay())
	lens.add_child(grid)
	_section(_tr("03   世界與存檔", "03   WORLD AND ARCHIVE"))
	state_label = _label("", 15)
	sidebar.add_child(state_label)
	var seed_row := _row(sidebar)
	seed_row.add_child(_label(_tr("種子", "Seed"), 14, MUTED))
	seed_input = LineEdit.new()
	seed_input.name = "Seed"
	seed_input.max_length = 19
	seed_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_row.add_child(seed_input)
	var size_row := _row(sidebar)
	width_input = _number(size_row, _tr("寬", "W"), 1, 4096, 512, "WorldWidth")
	height_input = _number(size_row, _tr("高", "H"), 1, 4096, 512, "WorldHeight")
	sidebar.add_child(_button(_tr("依種子建立新世界", "Generate new world"), _reset, "Generate"))
	var slots := _row(sidebar)
	slots.add_child(_button(_tr("儲存", "Save"), _save, "Save"))
	slots.add_child(_button(_tr("讀取", "Load"), _load_save.bind(false), "Load"))
	slots.add_child(_button(_tr("上一份存檔", "Previous save"), _load_save.bind(true), "Previous"))
	_section(_tr("04   基礎模擬測試", "04   SIMULATION PROBE"))
	var sim := _row(sidebar)
	sim.add_child(_button(_tr("步進", "Step"), _step))
	species_select = _options(sim, SPECIES_ZH if chinese else SPECIES, "Species")
	sim.add_child(_button(_tr("新增", "Spawn"), _spawn))
	_update_tool(tool_select.selected)

func _toggle_language() -> void:
	var settings := [tool_select.selected, terrain_select.selected, resource_select.selected,
		species_select.selected, radius_input.value, elevation_input.value, amount_input.value,
		density_input.value, seed_input.text, width_input.value, height_input.value]
	chinese = not chinese
	message = ""
	_build_sidebar()
	tool_select.select(settings[0])
	terrain_select.select(settings[1])
	resource_select.select(settings[2])
	species_select.select(settings[3])
	radius_input.value = settings[4]
	elevation_input.value = settings[5]
	amount_input.value = settings[6]
	density_input.value = settings[7]
	seed_input.text = settings[8]
	width_input.value = settings[9]
	height_input.value = settings[10]
	_update_tool(tool_select.selected)
	_refresh()

func _update_tool(index: int) -> void:
	terrain_row.visible = index == Tool.PAINT or index == Tool.FILL
	resource_row.visible = index == Tool.DEPOSIT
	quantity_row.visible = index == Tool.DEPOSIT and resource_select.selected > 0
	height_row.visible = index == Tool.HEIGHT
	brush_row.visible = index >= Tool.PAINT and index != Tool.FILL
	apply_button.disabled = not selection.has_area() or index < Tool.PAINT or index == Tool.FILL
	if atlas != null and not ui_snapshot.is_empty():
		_update_readout()

func _sync_world_fields() -> void:
	seed_input.text = str(ui_snapshot.seed)
	var dimensions: Vector2i = world.map_size()
	width_input.value = dimensions.x
	height_input.value = dimensions.y

func _region_limit() -> Vector2i:
	var dimensions: Vector2i = world.map_size()
	return (dimensions - Vector2i.ONE * EDGE).max(Vector2i.ZERO)

func _pan(direction: Vector2i) -> void:
	region = (region + EDGE * direction).clamp(Vector2i.ZERO, _region_limit())
	_refresh()

func _rotate() -> void:
	atlas.rotate_view()
	_update_readout()

func _reset() -> void:
	var raw := seed_input.text.strip_edges()
	var seed := raw.to_int()
	if not raw.is_valid_int() or seed < 0 or raw != str(seed):
		message = _tr("種子須為不帶前導零的非負整數（最大 9223372036854775807）。",
			"Enter a nonnegative integer seed, no leading zeroes (maximum 9223372036854775807).")
		_update_readout()
		return
	if not world.begin_world_sized(seed, int(width_input.value), int(height_input.value)):
		message = _tr("核心拒絕此地圖尺寸。", "The core rejected those dimensions.")
		_update_readout()
		return
	_after_world_change()
	message = _tr("已建立世界。既有存檔不受影響。", "New world. Existing saves are unchanged.")
	_update_readout()

func _after_world_change() -> void:
	selected = INVALID
	selection = Rect2i()
	drag_start = INVALID
	region = Vector2i.ZERO
	_update_tool(tool_select.selected)
	_refresh()
	_sync_world_fields()

func _step() -> void:
	world.advance()
	_refresh()

func _spawn() -> void:
	var previous_count: int = ui_snapshot.residents.size()
	if not world.queue_resident(species_select.selected):
		message = _tr("核心未接受指令。", "Command not accepted.")
		_update_readout()
		return
	_step()
	if ui_snapshot.residents.size() > previous_count:
		var resident: Dictionary = ui_snapshot.residents.back()
		selected = Vector2i(int(resident.x), int(resident.y))
		region = (selected - Vector2i.ONE * (EDGE >> 1)).clamp(Vector2i.ZERO, _region_limit())
		message = _tr("已移至新居民的位置。", "Centered on new resident.")
	else:
		message = _tr("核心拒絕新增居民。", "Spawn rejected by core.")
	_refresh()

func _refresh() -> void:
	ui_snapshot = JSON.parse_string(world.view_json())
	region = region.clamp(Vector2i.ZERO, _region_limit())
	atlas.point = selected
	atlas.selection = selection
	atlas.redraw(world, region, ui_snapshot.residents)
	_update_readout()

func _update_readout() -> void:
	var dimensions: Vector2i = world.map_size()
	var last := (region + Vector2i.ONE * (EDGE - 1)).min(dimensions - Vector2i.ONE)
	region_label.text = "%s   ·   X %d–%d  Y %d–%d   /   %d × %d   ·   %d°" % [
		_tr("地圖", "ATLAS"), region.x, last.x, region.y, last.y, dimensions.x, dimensions.y, atlas.turn * 90]
	state_label.text = "Tick %s   /   %s %d" % [ui_snapshot.tick, _tr("居民", "Residents"), ui_snapshot.residents.size()]
	var tile: PackedInt32Array = world.tile_info(selected.x, selected.y) if selected != INVALID else PackedInt32Array()
	if tile.size() == 4:
		var note := ""
		if tile[2] > 0:
			note = "   ·   %s %d" % [(RESOURCE_ZH if chinese else RESOURCES)[tile[2]], tile[3]]
		pick_label.text = "%d,%d   ·   %s   ·   %s %d%s" % [
			selected.x, selected.y, (TERRAIN_ZH if chinese else TERRAINS)[tile[0]],
			_tr("高度", "Elevation"), tile[1], note]
	else:
		pick_label.text = _tr("點選地塊查看。選取工具可拖曳圈出區域。", "Click a tile to inspect; drag with Select to mark a rectangle.")
	if selection.has_area():
		pick_label.text += "   /   %s %d×%d" % [
			_tr("選取", "Selection"), selection.size.x, selection.size.y]
	status_label.text = message

func _pick(pos: Vector2i) -> void:
	if pos == INVALID:
		return
	selected = pos
	match tool_select.selected:
		Tool.SELECT:
			drag_start = pos
			_drag(pos)
		Tool.INSPECT:
			atlas.point = selected
			atlas.redraw_overlay()
			_update_readout()
		_:
			_apply(pos, false)

func _drag(pos: Vector2i) -> void:
	if drag_start == INVALID or pos == INVALID:
		return
	var a := drag_start.min(pos)
	var b := drag_start.max(pos)
	selection = Rect2i(a, b - a + Vector2i.ONE)
	atlas.point = pos
	atlas.selection = selection
	atlas.redraw_overlay()
	_update_tool(tool_select.selected)

func _release(pos: Vector2i) -> void:
	if drag_start != INVALID:
		_drag(pos)
		drag_start = INVALID

func _clear_selection() -> void:
	selection = Rect2i()
	drag_start = INVALID
	atlas.selection = selection
	atlas.redraw_overlay()
	_update_tool(tool_select.selected)

func _apply_selection() -> void:
	if not apply_button.disabled:
		_apply(selection.position, true)

func _apply(pos: Vector2i, rect: bool) -> void:
	var mode := tool_select.selected
	var operation := 0
	var value := 0
	match mode:
		Tool.PAINT, Tool.FILL:
			value = terrain_select.selected
		Tool.HEIGHT:
			operation = 1
			value = int(elevation_input.value)
		Tool.RAISE, Tool.LOWER:
			operation = 2
			value = 1 if mode == Tool.RAISE else -1
		Tool.SMOOTH:
			operation = 3
		Tool.DEPOSIT:
			operation = 4
		_:
			return
	var a := selection.position
	var b := selection.end - Vector2i.ONE
	var radius := int(radius_input.value)
	var result: Dictionary
	if mode == Tool.FILL:
		if not selection.has_area():
			a = Vector2i.ZERO
			b = world.map_size() - Vector2i.ONE
		result = world.edit_flood(pos.x, pos.y, a.x, a.y, b.x, b.y, operation, value, 0)
	elif mode == Tool.DEPOSIT and resource_select.selected > 0:
		var resource := resource_select.selected
		var amount := int(amount_input.value)
		var density := int(density_input.value)
		if rect:
			result = world.deposit_rect(a.x, a.y, b.x, b.y, resource, amount, density)
		else:
			result = world.deposit_brush(pos.x, pos.y, radius, resource, amount, density)
	elif rect:
		result = world.edit_rect(a.x, a.y, b.x, b.y, operation, value, 0)
	else:
		result = world.edit_brush(pos.x, pos.y, radius, operation, value, 0)
	_report_edit(result)

func _report_edit(result: Dictionary) -> void:
	if result.ok:
		message = _tr("已修改 %d 格。", "Changed %d tiles.") % int(result.changed_tiles)
	else:
		message = _tr("未變更地圖：", "Map unchanged: ") + str(result.error)
	_refresh()

func _undo() -> void:
	_report_edit(world.undo_edit())

func _redo() -> void:
	_report_edit(world.redo_edit())

func _unhandled_key_input(event: InputEvent) -> void:
	if world != null and event is InputEventKey and event.pressed and not event.echo and event.is_command_or_control_pressed():
		if event.keycode == KEY_Z:
			if event.shift_pressed:
				_redo()
			else:
				_undo()
			get_viewport().set_input_as_handled()

func _save_path() -> String:
	if not archive_override.is_empty():
		return archive_override
	return ProjectSettings.globalize_path("user://world.sqlite3")

func _save() -> void:
	var error: String = world.write_save(_save_path())
	message = _tr("存檔已寫入。上一份可由「上一份存檔」讀取。", "Saved. The prior revision remains available.") if error.is_empty() else error
	_update_readout()

func _load_save(previous: bool) -> void:
	var error: String = world.read_save(_save_path(), previous)
	if error.is_empty():
		_after_world_change()
		message = _tr("已載入存檔。編輯歷史已重置。", "Loaded. Edit history was reset.")
	else:
		message = error
	_update_readout()

func _smoke() -> void:
	# The headless display defaults to 64×64; match the interactive viewport.
	get_tree().root.size = Vector2i(1120, 720)
	await get_tree().process_frame
	await get_tree().process_frame
	archive_override = ProjectSettings.globalize_path("user://smoke-%s-%s.sqlite3" % [OS.get_process_id(), Time.get_ticks_usec()])
	var failure: String = await Smoke.exercise(self)
	for suffix in ["", "-wal", "-shm", "-journal"]:
		if FileAccess.file_exists(archive_override + suffix):
			DirAccess.remove_absolute(archive_override + suffix)
	if not failure.is_empty():
		push_error("GENESIS_SMOKE_FAIL: " + failure)
		get_tree().quit(1)
	else:
		print("GENESIS_SMOKE_OK")
		get_tree().quit(0)
