extends Control
## The editor submits typed brushes to Rust; Godot owns only the camera and UI.
const AtlasView = preload("res://atlas_view.gd")
const WorldAtlas = preload("res://world_atlas.gd")
const ContinuousAtlasSmoke = preload("res://continuous_atlas_smoke.gd")
const ResidentModelsSmoke = preload("res://resident_models_smoke.gd")
const TileSelectionSmoke = preload("res://tile_selection_smoke.gd")
const ContextSpawnSmoke = preload("res://context_spawn_smoke.gd")
const BiomeGenerationSmoke = preload("res://biome_generation_smoke.gd")
const MapOverview = preload("res://map_overview.gd")
const OverviewSmoke = preload("res://overview_smoke.gd")
const Smoke = preload("res://editor_smoke.gd")
const TribePanel = preload("res://tribe_panel.gd")
const Footprints = preload("res://building_footprints.gd")
const EcologyView = preload("res://ecology_view.gd")
const EcologySmoke = preload("res://ecology_smoke.gd")
const FootprintSmoke = preload("res://building_footprints_smoke.gd")
const TribeSmoke = preload("res://tribe_smoke.gd")
const AIPanel = preload("res://ai_panel.gd")
const AISmoke = preload("res://ai_smoke.gd")
const CampaignPanel = preload("res://campaign_panel.gd")
const CampaignSmoke = preload("res://campaign_smoke.gd")
const ObjectModelsSmoke = preload("res://object_models_smoke.gd")
const TutorialPanel = preload("res://tutorial_panel.gd")
const TutorialSmoke = preload("res://tutorial_smoke.gd")
const TUTORIAL_PREFERENCES := "user://tutorial-preferences.cfg"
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
enum Mode { OBSERVER, EDITOR, GOD }
const SPEEDS := [1, 2, 4, 8]
const BASE_SECONDS := 0.1
enum Tool { INSPECT, SELECT, PAINT, FILL, RAISE, LOWER, HEIGHT, SMOOTH, DEPOSIT }
const INVALID := Vector2i(-1, -1)
const ADD_RESIDENT_MENU := 900
const MAP_POPULATION_LIMIT := 1000

var world: Object
var tutorial_panel: TutorialPanel
var tutorial_active := false
var _practice_previous := {}
var _tutorial_notice: Label
var tutorial_preferences_override := "" # Headless tests only.
var chinese := true
var atlas: AtlasView # Dedicated tutorial view and its fixed practice tile layout.
var world_atlas: WorldAtlas
var overview: MapOverview
var tile_context: PopupMenu
var spawn_species_menu: PopupMenu
var context_tile := INVALID
var _context_world_id := 0
var full_map := true
var full_map_button: Button
var detail_map_button: Button
var fit_detail_button: Button
var object_focus_button: Button
var buildings: Array[Dictionary] = []
var occupied_buildings: Dictionary = {}
var build_preview := Rect2i()
var build_preview_valid := false
var camera_nav: HBoxContainer
var camera_lens: HBoxContainer
var sidebar: VBoxContainer
var controls: VBoxContainer
var editor_panel: VBoxContainer
var god_panel: HBoxContainer
var time_panel: HBoxContainer
var mode_select: OptionButton
var speed_select: OptionButton
var resident_select: OptionButton
var resident_details: Label
var run_button: Button
var step_button: Button
var timeline: Timer
var tribes_panel: TribePanel
var ai_panel: AIPanel
var campaign_panel: CampaignPanel
var guard_button: CheckButton
var auto_enabled := true
var auto_interval_ticks := 300
var auto_min_ms := 20000
var auto_last_tick := 0
var auto_last_ms := 0
var auto_note: Label
var auto_notice := ""
var mode := Mode.OBSERVER
var paused := true
var speed_index := 0
var follow_id := 0
var resident_ids: Array[int] = []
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
var new_ecology_toggle: CheckButton
var activate_ecology_button: Button
var prefer_new_ecology := true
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
	world.begin_ecology_world(42, 512, 512)
	world.set_player_mode(mode)
	timeline = Timer.new()
	timeline.wait_time = BASE_SECONDS
	timeline.timeout.connect(_run_tick)
	add_child(timeline)
	var ai_poll := Timer.new()
	ai_poll.wait_time = 0.4
	ai_poll.autostart = true
	ai_poll.timeout.connect(func() -> void:
		if ai_panel != null:
			ai_panel.refresh())
	add_child(ai_poll)
	_make_layout()
	message = _tr("切到上帝模式可開啟首版沙盒；切到地圖編輯可建立自己的世界。",
		"Switch to God mode to start the playable sandbox, or Map editor to create your own world.")
	_refresh()
	_sync_world_fields()
	_reset_autosave_clock()
	if "--genesis-smoke" in OS.get_cmdline_user_args():
		call_deferred("_smoke")
	elif DisplayServer.get_name() != "headless":
		_maybe_show_launch_tutorial()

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
	header.add_theme_constant_override("margin_right", 12)
	stage.add_child(header)
	var header_row := HBoxContainer.new()
	header_row.add_theme_constant_override("separation", 7)
	header.add_child(header_row)
	region_label = _label("", 15, MINT)
	region_label.custom_minimum_size.y = 40
	region_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_row.add_child(region_label)
	detail_map_button = _button(_tr("查看細節", "View detail"), _open_map_detail, "DetailMap")
	full_map_button = _button(_tr("顯示全圖", "Show full map"), _show_full_map, "FullMap")
	fit_detail_button = _button(_tr("全覽 3D", "Fit 3D world"), _fit_world_detail, "FitDetail")
	object_focus_button = _button(_tr("近看物件", "Inspect object"), _focus_selected_object, "FocusObject")
	object_focus_button.tooltip_text = _tr("放大選取地塊上的建築或資源。", "Zoom to the selected tile's building or resource.")
	object_focus_button.hide()
	header_row.add_child(object_focus_button)
	header_row.add_child(detail_map_button)
	header_row.add_child(fit_detail_button)
	header_row.add_child(full_map_button)
	tutorial_panel = TutorialPanel.new()
	tutorial_panel.name = "TutorialPanel"
	tutorial_panel.hide()
	stage.add_child(tutorial_panel)
	tutorial_panel.setup(self)
	overview = MapOverview.new()
	overview.name = "WholeMap"
	overview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.add_child(overview)
	overview.focused.connect(_overview_pick)
	overview.detail_requested.connect(_focus_detail)
	overview.context_requested.connect(_open_tile_context)
	world_atlas = WorldAtlas.new()
	world_atlas.name = "ContinuousMap"
	world_atlas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.add_child(world_atlas)
	world_atlas.hide()
	world_atlas.picked.connect(_pick)
	world_atlas.dragged.connect(_drag)
	world_atlas.released.connect(_release)
	world_atlas.panned.connect(_detail_panned)
	world_atlas.context_requested.connect(_open_tile_context)
	atlas = AtlasView.new()
	atlas.hide()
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
	pick_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	readout.add_child(pick_label)
	status_label = _label("", 13, MUTED)
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.custom_minimum_size.y = 19
	readout.add_child(status_label)
	_make_tile_context()
	_build_sidebar()

func _make_tile_context() -> void:
	tile_context = PopupMenu.new()
	tile_context.name = "TileContext"
	tile_context.min_size = Vector2i(190, 0)
	add_child(tile_context)
	spawn_species_menu = PopupMenu.new()
	spawn_species_menu.name = "SpawnSpecies"
	tile_context.add_child(spawn_species_menu)
	spawn_species_menu.id_pressed.connect(_context_spawn)

func _close_tile_context() -> void:
	if is_instance_valid(spawn_species_menu):
		spawn_species_menu.hide()
	if is_instance_valid(tile_context):
		tile_context.hide()
	context_tile = INVALID
	_context_world_id = 0

func _open_tile_context(tile: Vector2i, viewport_position: Vector2) -> void:
	if tutorial_active or world.tile_info(tile.x, tile.y).is_empty():
		return
	_close_tile_context()
	var was_following := follow_id != 0
	follow_id = 0
	selected = tile
	selection = Rect2i()
	drag_start = INVALID
	if full_map or was_following:
		_refresh()
	else:
		_update_pick_overlay(tile)
		tribes_panel._action_controls()
		_update_readout()
	context_tile = tile
	_context_world_id = world.get_instance_id()
	tile_context.clear()
	spawn_species_menu.clear()
	tile_context.add_separator(_tr("地塊 (%d, %d)", "Tile (%d, %d)") % [tile.x, tile.y])
	tile_context.add_submenu_item(_tr("新增角色", "Add resident"), spawn_species_menu.name, ADD_RESIDENT_MENU)
	for i in SPECIES.size():
		spawn_species_menu.add_item((SPECIES_ZH if chinese else SPECIES)[i], i)
	var reason := _spawn_problem(tile, true)
	if not reason.is_empty():
		tile_context.set_item_disabled(1, true)
		tile_context.add_item(reason)
		tile_context.set_item_disabled(2, true)
	# An embedded menu is positioned in the parent's logical canvas units.
	# Only native windows require conversion to physical desktop coordinates.
	var host := get_window()
	var point: Vector2i
	if host.gui_embed_subwindows:
		point = Vector2i(viewport_position.round()) + Vector2i(5, 5)
		point = point.clamp(Vector2i.ZERO, (Vector2i(size) - Vector2i(245, 110)).max(Vector2i.ZERO))
	else:
		point = Vector2i((host.get_final_transform() * viewport_position).round()) + host.position + Vector2i(5, 5)
		var bounds := DisplayServer.screen_get_usable_rect(host.current_screen)
		point = point.clamp(bounds.position, (bounds.end - Vector2i(245, 110)).max(bounds.position))
	tile_context.position = point
	tile_context.reset_size()
	tile_context.popup()

func _context_spawn(code: int) -> void:
	var tile := context_tile
	var same_world: bool = _context_world_id == world.get_instance_id()
	_close_tile_context()
	if not same_world or tile == INVALID:
		return
	_spawn_at(code, tile, false)

func _build_sidebar() -> void:
	for child in sidebar.get_children():
		sidebar.remove_child(child)
		child.queue_free()
	var title := _label("GENESIS  /  MAP", 27, Color("#f3eddb"))
	title.name = "TutorialTitle"
	sidebar.add_child(title)
	var brand := _row(sidebar)
	brand.name = "TutorialBrand"
	var label := _label(_tr("製圖工作臺　P02", "Atlas workshop   P02"), 14, MINT)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	brand.add_child(label)
	brand.add_child(_button(_tr("English", "繁體中文"), _toggle_language, "Language"))
	var beginner := _button(_tr("新手教學", "Beginner tutorial"), _open_tutorial, "BeginnerTutorial")
	beginner.custom_minimum_size.y = 40
	beginner.add_theme_color_override("font_color", Color("#d1f0d1"))
	sidebar.add_child(beginner)
	_tutorial_notice = _label(_tr("目前在獨立練習世界。\n練習不會動到正式存檔。\n右側照指示操作；隨時可離開。",
		"You are in a separate practice world.\nPractice never touches game saves.\nFollow the guide on the right, or leave any time."), 15, MUTED)
	_tutorial_notice.name = "TutorialNotice"
	_tutorial_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sidebar.add_child(_tutorial_notice)
	_section(_tr("01   模式與時間", "01   MODE AND TIME"))
	var mode_names := ["觀察者", "地圖編輯", "上帝模式"] if chinese else ["Observer", "Map editor", "God mode"]
	mode_select = _options(sidebar, mode_names, "Mode")
	mode_select.select(mode)
	mode_select.item_selected.connect(_set_mode)
	time_panel = _row(sidebar)
	run_button = _button("", _toggle_run, "RunPause")
	time_panel.add_child(run_button)
	step_button = _button(_tr("步進", "Step"), _step, "Step")
	time_panel.add_child(step_button)
	speed_select = _options(time_panel, ["1×", "2×", "4×", "8×"], "Speed")
	speed_select.select(speed_index)
	speed_select.item_selected.connect(func(next: int) -> void: speed_index = next)
	campaign_panel = CampaignPanel.new()
	campaign_panel.name = "CampaignPanel"
	sidebar.add_child(campaign_panel)
	campaign_panel.setup(self)
	var probe := HBoxContainer.new()
	probe.name = "GodActions"
	god_panel = probe
	sidebar.add_child(probe)
	species_select = _options(probe, SPECIES_ZH if chinese else SPECIES, "Species")
	probe.add_child(_button(_tr("新增居民", "Spawn"), _spawn, "Spawn"))
	_section(_tr("03   居民追蹤", "03   FOLLOW RESIDENT"))
	resident_select = _options(sidebar, [_tr("不追蹤", "No follow")], "Follow")
	resident_select.item_selected.connect(_follow_choice)
	resident_details = _label("", 13, MUTED)
	resident_details.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sidebar.add_child(resident_details)
	guard_button = CheckButton.new()
	guard_button.name = "GuardDuty"
	guard_button.text = _tr("將追蹤居民設為守衛", "Assign followed resident as guard")
	guard_button.toggled.connect(_set_guard)
	sidebar.add_child(guard_button)
	resident_ids.clear()
	tribes_panel = TribePanel.new()
	tribes_panel.name = "TribesPanel"
	sidebar.add_child(tribes_panel)
	tribes_panel.setup(self)
	ai_panel = AIPanel.new()
	ai_panel.name = "AIPanel"
	sidebar.add_child(ai_panel)
	ai_panel.setup(self)
	editor_panel = VBoxContainer.new()
	sidebar.add_child(editor_panel)
	editor_panel.add_child(HSeparator.new())
	editor_panel.add_child(_label(_tr("06   地圖工具", "06   MAP TOOLS"), 12, MINT))
	tool_select = _options(editor_panel, TOOL_ZH if chinese else TOOLS, "Tool")
	tool_select.item_selected.connect(_update_tool)
	controls = VBoxContainer.new()
	editor_panel.add_child(controls)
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
	var actions := _row(editor_panel)
	apply_button = _button(_tr("套用至選取區", "Apply to selection"), _apply_selection, "ApplySelection")
	actions.add_child(apply_button)
	actions.add_child(_button(_tr("清除選取", "Clear selection"), _clear_selection, "ClearSelection"))
	var history := _row(editor_panel)
	history.add_child(_button(_tr("復原", "Undo"), _undo, "Undo"))
	history.add_child(_button(_tr("重做", "Redo"), _redo, "Redo"))
	_section(_tr("07   投影與移動", "07   CAMERA"))
	var nav := _row(sidebar)
	camera_nav = nav
	for pair in [["←", Vector2i.LEFT], ["↑", Vector2i.UP], ["↓", Vector2i.DOWN], ["→", Vector2i.RIGHT]]:
		nav.add_child(_button(pair[0], _pan.bind(pair[1])))
	var lens := _row(sidebar)
	camera_lens = lens
	lens.add_child(_button(_tr("轉向", "Rotate"), _rotate, "Rotate"))
	lens.add_child(_button("−", _detail_zoom.bind(2.0)))
	lens.add_child(_button("+", _detail_zoom.bind(-2.0)))
	var grid := CheckButton.new()
	grid.name = "Grid"
	grid.text = _tr("格線", "Grid")
	grid.button_pressed = world_atlas.show_grid
	grid.toggled.connect(func(show_lines: bool) -> void:
		world_atlas.show_grid = show_lines
		if world_atlas.visible:
			world_atlas.redraw_overlay())
	lens.add_child(grid)
	_section(_tr("08   世界與存檔", "08   WORLD AND ARCHIVE"))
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
	new_ecology_toggle = CheckButton.new()
	new_ecology_toggle.name = "NewWorldEcology"
	new_ecology_toggle.text = _tr("新世界生成自然資源", "Generate wild resources in new worlds")
	new_ecology_toggle.button_pressed = prefer_new_ecology
	new_ecology_toggle.toggled.connect(func(value: bool) -> void: prefer_new_ecology = value)
	sidebar.add_child(new_ecology_toggle)
	var generate := _button(_tr("依種子建立新世界", "Generate new world"), _reset, "Generate")
	generate.disabled = mode == Mode.OBSERVER
	sidebar.add_child(generate)
	activate_ecology_button = _button(_tr("啟用此世界的自然生態", "Enable wild resources in this world"), _enable_ecology, "ActivateEcology")
	activate_ecology_button.tooltip_text = _tr("不會移動建築、替換已配置的資源或寫入存檔。", "Does not move buildings, replace existing stockpiles, or write your save.")
	activate_ecology_button.hide()
	sidebar.add_child(activate_ecology_button)
	var ecology_demo := _button(_tr("開啟生態生活示範", "Load ecology and village demo"), _start_ecology_demo, "EcologyDemo")
	ecology_demo.tooltip_text = _tr("建立獨立示範世界，離開目前未儲存的世界；不覆寫任何存檔。", "Starts a separate demo, leaving the current unsaved world. No saved game is overwritten.")
	sidebar.add_child(ecology_demo)
	var demo := _button(_tr("開啟生存示範", "Load survival demo"), _start_demo, "SurvivalDemo")
	demo.tooltip_text = _tr("建立有居民和有限資源的新世界，不覆寫存檔。", "Create a new world with residents and finite resources, without overwriting saves.")
	sidebar.add_child(demo)
	var slots := _row(sidebar)
	slots.add_child(_button(_tr("儲存", "Save"), _save, "Save"))
	slots.add_child(_button(_tr("讀取", "Load"), _load_save.bind(false), "Load"))
	slots.add_child(_button(_tr("上一份存檔", "Previous save"), _load_save.bind(true), "Previous"))
	var auto := CheckButton.new()
	auto.name = "AutosaveEnabled"
	auto.text = _tr("自動存檔（獨立欄位）", "Autosave (separate slot)")
	auto.button_pressed = auto_enabled
	auto.toggled.connect(func(value: bool) -> void:
		auto_enabled = value
		_reset_autosave_clock())
	sidebar.add_child(auto)
	var autoslots := _row(sidebar)
	autoslots.add_child(_button(_tr("讀取自動存檔", "Load autosave"), _load_auto.bind(false), "AutoLoad"))
	autoslots.add_child(_button(_tr("上一份自動檔", "Previous auto"), _load_auto.bind(true), "AutoPrevious"))
	auto_note = _label(auto_notice, 12, MUTED)
	auto_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sidebar.add_child(auto_note)
	_sync_map_presentation()
	_set_tutorial_sidebar()
	_update_mode_controls()
	_update_tool(tool_select.selected)

func _toggle_language() -> void:
	_close_tile_context()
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
	_tutorial_sync()

func _set_mode(next: int) -> void:
	_close_tile_context()
	if tutorial_active and next == Mode.GOD:
		mode_select.select(mode)
		return
	if not world.set_player_mode(next):
		mode_select.select(mode)
		return
	mode = next
	mode_select.select(mode)
	if mode == Mode.EDITOR:
		_set_paused(true)
		follow_id = 0
	else:
		_clear_selection()
	drag_start = INVALID
	_update_mode_controls()
	message = _tr("地圖編輯時會暫停模擬。", "Map editing pauses simulation.") if mode == Mode.EDITOR else ""
	_refresh()

func _update_mode_controls() -> void:
	var editor := mode == Mode.EDITOR
	if world_atlas != null and tool_select != null:
		_sync_pointer_tool(tool_select.selected)
	editor_panel.visible = editor and not tutorial_active
	god_panel.visible = mode == Mode.GOD and not tutorial_active
	run_button.disabled = editor
	step_button.disabled = editor or not paused
	speed_select.disabled = editor
	run_button.text = _tr("執行", "Run") if paused else _tr("暫停", "Pause")
	var generate: Button = sidebar.get_node_or_null("Generate")
	if generate != null:
		generate.disabled = mode == Mode.OBSERVER or not paused
	var demo: Button = sidebar.get_node_or_null("SurvivalDemo")
	if demo != null:
		demo.disabled = mode == Mode.OBSERVER or not paused
	if activate_ecology_button != null:
		activate_ecology_button.disabled = mode == Mode.OBSERVER or not paused
	var ecology_demo: Button = sidebar.get_node_or_null("EcologyDemo")
	if ecology_demo != null:
		ecology_demo.disabled = mode == Mode.OBSERVER or not paused
	if tribes_panel != null:
		tribes_panel.demo.disabled = mode == Mode.OBSERVER or not paused
	if ai_panel != null:
		ai_panel.refresh_controls()
	if campaign_panel != null:
		campaign_panel.scenario.disabled = mode == Mode.OBSERVER or not paused

func _set_paused(value: bool) -> void:
	paused = value
	if paused:
		timeline.stop()
	else:
		timeline.start()
	_update_mode_controls()

func _toggle_run() -> void:
	if not tutorial_active and mode != Mode.EDITOR:
		_set_paused(not paused)

func _run_tick() -> void:
	if tutorial_active or paused or mode == Mode.EDITOR:
		return
	if world.advance_ticks(SPEEDS[speed_index]) <= 0:
		_set_paused(true)
		message = _tr("無法繼續步進。", "Could not advance the simulation.")
	_refresh()
	_maybe_autosave()

func _sync_pointer_tool(index: int) -> void:
	if world_atlas != null:
		world_atlas.pan_on_left = mode != Mode.EDITOR or index == Tool.INSPECT

func _update_tool(index: int) -> void:
	_sync_pointer_tool(index)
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

func _sync_map_presentation() -> void:
	overview.visible = full_map and not tutorial_active
	atlas.visible = tutorial_active
	world_atlas.visible = not full_map and not tutorial_active
	if atlas.viewport != null:
		atlas.viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if atlas.visible else SubViewport.UPDATE_DISABLED
	if world_atlas.viewport != null:
		world_atlas.viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if world_atlas.visible else SubViewport.UPDATE_DISABLED
	detail_map_button.visible = not tutorial_active and full_map
	fit_detail_button.visible = world_atlas.visible
	full_map_button.visible = not tutorial_active
	detail_map_button.text = _tr("查看細節", "View detail")
	fit_detail_button.text = _tr("全覽 3D", "Fit 3D world")
	full_map_button.text = _tr("顯示全圖", "Show full map")
	if camera_nav != null:
		camera_nav.visible = world_atlas.visible
	if camera_lens != null:
		camera_lens.visible = world_atlas.visible

func _show_full_map() -> void:
	_close_tile_context()
	if tutorial_active:
		return
	full_map = true
	follow_id = 0
	drag_start = INVALID
	message = _tr("已顯示整張地圖。點格子檢視，向上滾動或雙擊查看細節。",
		"Complete map shown. Click a tile to inspect; scroll up or double-click for detail.")
	_sync_map_presentation()
	_refresh()

func _overview_pick(pos: Vector2i) -> void:
	if not full_map or tutorial_active or world.tile_info(pos.x, pos.y).is_empty():
		return
	selected = pos
	follow_id = 0
	selection = Rect2i()
	_refresh()

func _open_map_detail() -> void:
	_close_tile_context()
	if tutorial_active:
		return
	full_map = false
	_sync_map_presentation()
	_fit_world_detail()

func _fit_world_detail() -> void:
	if full_map or tutorial_active:
		return
	follow_id = 0
	drag_start = INVALID
	message = _tr("整張地圖已在 3D 視窗。按住滑鼠拖曳，滾輪縮放；「顯示全圖」回到 2D。",
		"The whole world is in 3D. Drag to pan, scroll to zoom, or use Show full map to return to 2D.")
	_refresh()
	world_atlas.fit_world()
	_update_readout()

func _focus_detail(pos: Vector2i) -> void:
	_close_tile_context()
	if tutorial_active or world.tile_info(pos.x, pos.y).is_empty():
		return
	full_map = false
	follow_id = 0
	selected = pos
	selection = Rect2i()
	drag_start = INVALID
	message = _tr("已放大這個位置。拖曳可移動到其他地方，按「全覽 3D」看整張地圖。",
		"Zoomed to this location. Drag anywhere in the world, or use Fit 3D world to see it all.")
	_sync_map_presentation()
	_refresh()
	world_atlas.focus_tile(pos)
	_update_readout()

func _region_limit() -> Vector2i:
	# Only the separate tutorial view uses a fixed practice region.
	var dimensions: Vector2i = world.map_size()
	return (dimensions - Vector2i.ONE * EDGE).max(Vector2i.ZERO)

func _detail_panned() -> void:
	if full_map or tutorial_active:
		return
	if follow_id != 0:
		follow_id = 0
		_refresh()
	else:
		_update_readout()

func _pan(direction: Vector2i) -> void:
	if full_map or tutorial_active:
		return
	follow_id = 0
	world_atlas.pan_world(Vector2(direction) * float(EDGE))
	_refresh()

func _rotate() -> void:
	if not full_map and not tutorial_active:
		world_atlas.rotate_view()
		_update_readout()

func _detail_zoom(delta: float) -> void:
	if not full_map and not tutorial_active:
		world_atlas.zoom_by(delta)
		_update_readout()

func _reset() -> void:
	if tutorial_active:
		return
	if mode == Mode.OBSERVER or not paused:
		return
	var raw := seed_input.text.strip_edges()
	var seed := raw.to_int()
	if not raw.is_valid_int() or seed < 0 or raw != str(seed):
		message = _tr("種子須為不帶前導零的非負整數（最大 9223372036854775807）。",
			"Enter a nonnegative integer seed, no leading zeroes (maximum 9223372036854775807).")
		_update_readout()
		return
	var dimensions := Vector2i(int(width_input.value), int(height_input.value))
	var created: bool = world.begin_ecology_world(seed, dimensions.x, dimensions.y) if new_ecology_toggle.button_pressed else world.begin_world_sized(seed, dimensions.x, dimensions.y)
	if not created:
		message = _tr("核心拒絕此地圖尺寸。", "The core rejected those dimensions.")
		_update_readout()
		return
	_after_world_change()
	message = _tr("已建立世界。既有存檔不受影響。", "New world. Existing saves are unchanged.")
	_update_readout()

func _enable_ecology() -> void:
	if tutorial_active or not paused or mode == Mode.OBSERVER or world.ecology_enabled():
		return
	if world.activate_ecology():
		message = _tr("已啟用自然生態。既有建築、物資和存檔不受影響。", "Wild resources enabled. Existing structures, stockpiles, and saves are unchanged.")
		_refresh()
	else:
		message = _tr("目前模式無法啟用自然生態。", "Wild resources cannot be enabled in this mode.")
		_update_readout()

func _start_ecology_demo() -> void:
	if tutorial_active or mode == Mode.OBSERVER or not paused or not world.begin_ecology_demo():
		return
	_set_mode(Mode.OBSERVER)
	_after_world_change()
	var tribes: Array = ui_snapshot.get("tribes", [])
	if not tribes.is_empty():
		var home := Vector2i(int(tribes[0].x), int(tribes[0].y))
		_focus_detail(home)
		world_atlas.focus_tile(home, true, 18.0)
	message = _tr("已開啟生態示範。按「執行」看居民採集、建屋及在工坊工作；可調高速度。", "Ecology demo ready. Press Run to watch gathering, building and work; you can speed up time.")
	_update_readout()

func _start_demo() -> void:
	if tutorial_active:
		return
	if mode == Mode.OBSERVER or not paused or not world.begin_survival_demo():
		return
	_set_mode(Mode.OBSERVER)
	_after_world_change()
	message = _tr("已開啟生存示範。選擇居民後按執行，觀察採集、進食與休息。",
		"Survival demo loaded. Follow a resident and press Run to watch gathering, eating, and resting.")
	_update_readout()

func _after_world_change() -> void:
	_close_tile_context()
	world_atlas.resident_layer.reset_residents()
	full_map = not tutorial_active
	_sync_map_presentation()
	_set_paused(true)
	tribes_panel.reset_roster()
	campaign_panel.reset_state()
	_reset_autosave_clock()
	resident_ids.clear()
	resident_select.clear()
	resident_select.add_item(_tr("不追蹤", "No follow"))
	follow_id = 0
	selected = INVALID
	selection = Rect2i()
	drag_start = INVALID
	region = Vector2i.ZERO
	_update_tool(tool_select.selected)
	_refresh()
	_sync_world_fields()
	_reset_autosave_clock()

func _step() -> void:
	if mode == Mode.EDITOR or not paused:
		return
	world.advance_ticks(1)
	_refresh()
	_maybe_autosave()

func _spawn() -> void:
	_spawn_at(species_select.selected, selected, true)

func _spawn_problem(tile: Vector2i, require_tile: bool) -> String:
	if tutorial_active or mode != Mode.GOD:
		return _tr("請切換到上帝模式。", "Switch to God mode.")
	if ui_snapshot.residents.size() >= MAP_POPULATION_LIMIT:
		return _tr("居民已達 1,000 人上限。", "Population limit reached (1,000).")
	if require_tile or tile != INVALID:
		var terrain: int = world.terrain_code(tile.x, tile.y)
		if terrain < 0:
			return _tr("請在地圖內選擇地塊。", "Choose a tile on the map.")
		if terrain == 3: # Native palette River. The bridge revalidates passability.
			return _tr("河流上無法新增角色。", "Residents cannot spawn in a river.")
	return ""

func _spawn_at(code: int, tile: Vector2i, follow_spawn: bool) -> void:
	var reason := _spawn_problem(tile, false)
	if not reason.is_empty():
		message = reason
		_update_readout()
		return
	if code < 0 or code >= SPECIES.size():
		return
	var accepted: bool = world.queue_resident(code) if tile == INVALID else world.queue_resident_at(code, tile.x, tile.y)
	if not accepted:
		message = _tr("無法新增居民：核心拒絕指令。", "Spawn rejected by the world.")
		_update_readout()
		return
	if not paused:
		message = _tr("新增指令將於下一 Tick 處理。", "Spawn queued for the next tick.")
		_update_readout()
		return
	var tick := int(ui_snapshot.tick) + 1
	if world.advance_ticks(1) != 1:
		message = _tr("新增指令仍在等待處理。", "Spawn remains queued.")
		_update_readout()
		return
	var recent: Array = JSON.parse_string(world.last_events_json())
	for event: Dictionary in recent:
		if int(event.tick) == tick and event.kind.get("type") == "spawned":
			if follow_spawn:
				follow_id = int(event.kind.id)
			if tile == INVALID or follow_spawn:
				message = _tr("已新增居民。", "Resident spawned.")
			else:
				var race: String = (SPECIES_ZH if chinese else SPECIES)[code]
				message = _tr("已在 (%d, %d) 新增%s。", "Added %s at the chosen tile (%d, %d).") % (
					[tile.x, tile.y, race] if chinese else [race, tile.x, tile.y])
			_refresh()
			return
	for event: Dictionary in recent:
		if int(event.tick) == tick and event.kind.get("type") == "rejected":
			match str(event.kind.get("reason", "")):
				"population_limit":
					message = _tr("居民已達 1,000 人上限。", "Population limit reached (1,000).")
				"impassable", "outside_map":
					message = _tr("無法新增：地塊不可站立。", "Spawn rejected: the tile is not passable.")
				_:
					message = _tr("無法新增居民：核心拒絕指令。", "Spawn rejected by the world.")
			_refresh()
			return
	message = _tr("已處理新增指令，請查看居民清單。", "Spawn command processed; check the resident list.")
	_refresh()

func _set_guard(enabled: bool) -> void:
	if mode != Mode.GOD or follow_id <= 0:
		return
	if not world.set_guard(follow_id, enabled):
		message = _tr("未排入：守衛須為部落成員。", "Not queued: guards must belong to a tribe.")
	elif paused:
		_step()
		message = _tr("核心已處理守衛指令，請查看居民職責。", "Guard order processed. Check resident duty.")
	else:
		message = _tr("守衛指令已排入下一 Tick。", "Guard order queued for the next tick.")
	_refresh()

func _follow_choice(index: int) -> void:
	follow_id = resident_ids[index - 1] if index > 0 and index <= resident_ids.size() else 0
	var entering := follow_id != 0 and full_map and not tutorial_active
	if entering:
		full_map = false
		_sync_map_presentation()
	_refresh()
	if follow_id != 0 and selected != INVALID and not tutorial_active and not full_map:
		world_atlas.focus_tile(selected, true, 15.5)
		_update_readout()

func _refresh_people() -> void:
	var ids: Array[int] = []
	var followed := {}
	for person: Dictionary in ui_snapshot.residents:
		var id := int(person.id)
		ids.append(id)
		if id == follow_id:
			followed = person
	if ids != resident_ids:
		resident_ids = ids
		resident_select.clear()
		resident_select.add_item(_tr("不追蹤", "No follow"))
		for person: Dictionary in ui_snapshot.residents:
			resident_select.add_item("#%d · %s" % [int(person.id), _species_name(str(person.species))])
	guard_button.visible = mode == Mode.GOD
	guard_button.disabled = followed.is_empty() or followed.get("tribe_id") == null
	guard_button.set_pressed_no_signal(not followed.is_empty() and followed.get("combat_duty") == "guard")
	if followed.is_empty():
		if follow_id != 0:
			message = _tr("追蹤對象已離開世界。", "That resident is no longer in this world.")
		follow_id = 0
		resident_select.select(0)
		resident_details.text = _tr("在地圖點選有居民的格子，或從清單選取。", "Click an occupied tile or choose an ID from the list.")
	else:
		resident_select.select(resident_ids.find(follow_id) + 1)
		var p := Vector2i(int(followed.x), int(followed.y))
		selected = p
		if tutorial_active:
			region = (p - Vector2i.ONE * (EDGE >> 1)).clamp(Vector2i.ZERO, _region_limit())
		var format := _tr("#%d %s · %d,%d · %s\n年齡 %d Tick｜飢餓 %d／100\n體力 %d／100｜生命 %d／100",
			"#%d %s · %d,%d · %s\nAge %d ticks | Hunger %d/100\nEnergy %d/100 | Health %d/100")
		resident_details.text = format % [follow_id, _species_name(str(followed.species)), p.x, p.y,
			_activity_name(str(followed.get("activity","idle"))), followed.age_ticks, followed.hunger,
			followed.energy, followed.health]
		resident_details.text += "\n" + (_tr("職責：守衛", "Duty: guard") if followed.get("combat_duty") == "guard" else _tr("職責：平民", "Duty: civilian"))
	atlas.focused_id = follow_id
	world_atlas.focused_id = follow_id

func _activity_name(raw: String) -> String:
	var keys := ["idle", "exploring", "seeking_food", "gathering", "eating", "resting", "working"]
	var zh := ["待命", "探索", "找食物", "採集", "進食", "休息", "工作"]
	var en := ["Idle", "Exploring", "Seeking food", "Gathering", "Eating", "Resting", "Working"]
	var i := keys.find(raw)
	return (zh if chinese else en)[i] if i >= 0 else raw

func _species_name(raw: String) -> String:
	var i := SPECIES.find(raw.capitalize())
	return (SPECIES_ZH if chinese else SPECIES)[i] if i >= 0 else raw

func _refresh() -> void:
	ui_snapshot = JSON.parse_string(world.view_json())
	_refresh_people()
	region = region.clamp(Vector2i.ZERO, _region_limit())
	var tribes: Array = ui_snapshot.get("tribes", [])
	buildings = Footprints.collect(tribes, world.map_size())
	occupied_buildings = Footprints.index(buildings)
	if tutorial_active:
		atlas.point = selected
		atlas.selection = selection
		atlas.redraw(world, region, ui_snapshot.residents, tribes)
	elif full_map:
		overview.chinese = chinese
		overview.redraw(world, selected, tribes, ui_snapshot.residents)
	else:
		world_atlas.redraw(world, ui_snapshot.residents, tribes, buildings, int(ui_snapshot.tick))
		world_atlas.set_selection_overlay(selected, selection)
		if follow_id != 0 and selected != INVALID and world_atlas.center.distance_squared_to(Vector2(selected)) > 0.01:
			world_atlas.focus_tile(selected, false)
	tribes_panel.redraw(tribes)
	ai_panel.refresh()
	campaign_panel.refresh()
	_update_readout()
	_tutorial_sync()

func _update_readout() -> void:
	var dimensions: Vector2i = world.map_size()
	var last := (region + Vector2i.ONE * (EDGE - 1)).min(dimensions - Vector2i.ONE)
	if tutorial_active:
		region_label.text = "%s   ·   X %d–%d  Y %d–%d   /   %d × %d   ·   %d°" % [
			_tr("練習地圖", "PRACTICE MAP"), region.x, last.x, region.y, last.y, dimensions.x, dimensions.y, atlas.turn * 90]
	elif full_map:
		region_label.text = _tr("全圖總覽 · %d × %d · 上方為北", "FULL MAP · %d × %d · NORTH UP") % [dimensions.x, dimensions.y]
	else:
		var camera_tile := Vector2i(world_atlas.center.round())
		region_label.text = _tr("3D 地圖 · %d × %d · 中心 %d,%d", "3D WORLD · %d × %d · CENTER %d,%d") % [
			dimensions.x, dimensions.y, camera_tile.x, camera_tile.y]
	state_label.text = "Tick %s   /   %s %d" % [ui_snapshot.tick, _tr("居民", "Residents"), ui_snapshot.residents.size()]
	if activate_ecology_button != null:
		activate_ecology_button.visible = not tutorial_active and not bool(ui_snapshot.get("ecology_enabled", false))
		activate_ecology_button.disabled = not paused or mode == Mode.OBSERVER
	var tile: PackedInt32Array = world.tile_info(selected.x, selected.y) if selected != INVALID else PackedInt32Array()
	var site := _selected_site_name() if tile.size() == 4 else ""
	var natural := ""
	if tile.size() == 4 and not tutorial_active and bool(ui_snapshot.get("ecology_enabled", false)):
		natural = EcologyView.describe(world.tile_ecology(selected.x, selected.y), chinese)
	_update_footprint_overlay()
	object_focus_button.visible = not tutorial_active and tile.size() == 4 and (tile[2] > 0 or not site.is_empty() or not natural.is_empty())
	if tile.size() == 4:
		var note := ""
		if tile[2] > 0:
			note = "   ·   %s %d" % [(RESOURCE_ZH if chinese else RESOURCES)[tile[2]], tile[3]]
		if not natural.is_empty():
			note += "   ·   " + natural
		if not site.is_empty():
			note += "   ·   " + site
		pick_label.text = "%d,%d   ·   %s   ·   %s %d%s" % [
			selected.x, selected.y, (TERRAIN_ZH if chinese else TERRAINS)[tile[0]],
			_tr("高度", "Elevation"), tile[1], note]
	else:
		if full_map:
			pick_label.text = _tr("點格子檢視。雙擊、向上滾動，或按「查看細節」。",
				"Click to inspect. Double-click, scroll up, or choose View detail.")
		elif not tutorial_active and not world_atlas.pan_on_left:
			pick_label.text = _tr("左鍵編輯；按住右鍵或中鍵拖曳地圖。", "Left button edits; right or middle drag pans.")
		else:
			pick_label.text = _tr("點一下看地塊，拖曳地圖，滾輪縮放。", "Click a tile, drag to pan, or scroll to zoom.")
	if selection.has_area():
		pick_label.text += "   /   %s %d×%d" % [
			_tr("選取", "Selection"), selection.size.x, selection.size.y]
	pick_label.tooltip_text = pick_label.text
	status_label.text = message

func _focus_selected_object() -> void:
	if tutorial_active or selected == INVALID:
		return
	var tile := selected
	_focus_detail(tile)
	world_atlas.focus_tile(tile, true, 6.8)
	_update_readout()

func _set_build_preview(rect: Rect2i, allowed: bool) -> void:
	build_preview = rect
	build_preview_valid = allowed
	world_atlas.inspect_models = not (tribes_panel != null and tribes_panel.is_choosing_footprint())
	_update_footprint_overlay()

func _update_footprint_overlay() -> void:
	if tutorial_active:
		return
	var item: Dictionary = occupied_buildings.get(selected, {})
	var footprint: Rect2i = item.get("rect", Rect2i())
	if full_map:
		overview.set_footprints(buildings, footprint, build_preview, build_preview_valid)
	else:
		world_atlas.set_footprints(footprint, build_preview, build_preview_valid)

func _selected_site_name() -> String:
	var item: Dictionary = occupied_buildings.get(selected, {})
	if not item.is_empty():
		var rect: Rect2i = item.rect
		var kind := Footprints.KINDS.find(str(item.kind))
		var names: Array = TribePanel.BUILDINGS_ZH if chinese else TribePanel.BUILDINGS
		return "#%d %s · %d×%d" % [int(item.tribe_id), names[kind], rect.size.x, rect.size.y]
	for camp: Dictionary in ui_snapshot.get("tribes", []):
		if Vector2i(int(camp.x), int(camp.y)) != selected:
			continue
		var names := PackedStringArray()
		var economy: Dictionary = camp.get("economy", {})
		var labels: Array = TribePanel.BUILDINGS_ZH if chinese else TribePanel.BUILDINGS
		for i in 3:
			if bool(economy.get(["settlement", "warehouse", "workshop"][i], false)):
					names.append(labels[i])
		if names.is_empty():
			names.append(_tr("營地", "Camp"))
		return "#%d %s" % [int(camp.id), "／".join(names)]
	return ""

func _pick(pos: Vector2i) -> void:
	if pos == INVALID:
		return
	if tutorial_active:
		selected = pos
		follow_id = 0
		_refresh()
		return
	var was_following := follow_id != 0
	selected = pos
	follow_id = 0
	if mode != Mode.EDITOR:
		# A placement anchor or building inspection must not silently move with a resident.
		if not occupied_buildings.has(pos) and not tribes_panel.is_choosing_footprint():
			for person: Dictionary in ui_snapshot.residents:
				if Vector2i(int(person.x), int(person.y)) == pos:
					follow_id = int(person.id)
					break
		_update_pick_overlay(pos)
		if follow_id != 0 or was_following:
			_refresh()
		else:
			# A normal ground click changes UI selection, not the simulation. Do not
			# deserialize the world and rebuild resident/terrain views just to mark it.
			tribes_panel._action_controls()
			_update_readout()
		return
	match tool_select.selected:
		Tool.SELECT:
			drag_start = pos
			_drag(pos)
		Tool.INSPECT:
			_update_pick_overlay(selected)
			_update_readout()
		_:
			_apply(pos, false)

func _drag(pos: Vector2i) -> void:
	if drag_start == INVALID or pos == INVALID:
		return
	var a := drag_start.min(pos)
	var b := drag_start.max(pos)
	selection = Rect2i(a, b - a + Vector2i.ONE)
	_update_pick_overlay(pos)
	_update_tool(tool_select.selected)

func _release(pos: Vector2i) -> void:
	if drag_start != INVALID:
		_drag(pos)
		drag_start = INVALID

func _clear_selection() -> void:
	selection = Rect2i()
	drag_start = INVALID
	_update_pick_overlay(selected)
	_update_tool(tool_select.selected)

func _update_pick_overlay(highlight: Vector2i) -> void:
	if tutorial_active:
		atlas.point = highlight
		atlas.selection = selection
		atlas.redraw_overlay()
	elif world_atlas.visible:
		world_atlas.set_selection_overlay(highlight, selection)

func _apply_selection() -> void:
	if not apply_button.disabled:
		_apply(selection.position, true)

func _apply(pos: Vector2i, rect: bool) -> void:
	if mode != Mode.EDITOR:
		return
	var tool := tool_select.selected
	var operation := 0
	var value := 0
	match tool:
		Tool.PAINT, Tool.FILL:
			value = terrain_select.selected
		Tool.HEIGHT:
			operation = 1
			value = int(elevation_input.value)
		Tool.RAISE, Tool.LOWER:
			operation = 2
			value = 1 if tool == Tool.RAISE else -1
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
	if tool == Tool.FILL:
		if not selection.has_area():
			a = Vector2i.ZERO
			b = world.map_size() - Vector2i.ONE
		result = world.edit_flood(pos.x, pos.y, a.x, a.y, b.x, b.y, operation, value, 0)
	elif tool == Tool.DEPOSIT and resource_select.selected > 0:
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
	if mode == Mode.EDITOR:
		_report_edit(world.undo_edit())

func _redo() -> void:
	if mode == Mode.EDITOR:
		_report_edit(world.redo_edit())

func _unhandled_key_input(event: InputEvent) -> void:
	if tutorial_active:
		return
	if world != null and mode == Mode.EDITOR and event is InputEventKey and event.pressed and not event.echo and event.is_command_or_control_pressed():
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

func _auto_path() -> String:
	if not archive_override.is_empty():
		return archive_override + ".auto.sqlite3"
	return ProjectSettings.globalize_path("user://world-auto.sqlite3")

func _reset_autosave_clock() -> void:
	auto_last_tick = int(ui_snapshot.get("tick", 0))
	auto_last_ms = Time.get_ticks_msec()

func _maybe_autosave() -> void:
	if tutorial_active:
		return
	var tick := int(ui_snapshot.get("tick", 0))
	var now := Time.get_ticks_msec()
	if not auto_enabled or tick - auto_last_tick < auto_interval_ticks or now - auto_last_ms < auto_min_ms:
		return
	auto_last_tick = tick
	auto_last_ms = now
	var error: String = world.write_save(_auto_path())
	auto_notice = (_tr("已自動存檔 · Tick %d", "Autosaved · Tick %d") % tick) if error.is_empty() else _tr("自動存檔失敗，手動存檔不受影響。", "Autosave failed. The manual slot is unchanged.")
	auto_note.text = auto_notice

func _load_auto(previous: bool) -> void:
	if tutorial_active:
		message = _tr("練習不讀寫正式存檔。離開教學後再試。", "Practice does not read or write game saves. Leave the lesson first.")
		_update_readout()
		return
	if not FileAccess.file_exists(_auto_path()):
		message = _tr("沒有可讀取的自動存檔。", "No autosave to load.")
	else:
		var error: String = world.read_save(_auto_path(), previous)
		if error.is_empty():
			world.set_player_mode(mode)
			_after_world_change()
			message = _tr("自動存檔已載入。", "Autosave loaded.")
		else:
			message = _tr("這份自動存檔無法讀取，手動存檔不受影響。", "Could not read that autosave. The manual slot is unchanged.")
	_update_readout()

func _save() -> void:
	if tutorial_active:
		message = _tr("練習不讀寫正式存檔。離開教學後再試。", "Practice does not read or write game saves. Leave the lesson first.")
		_update_readout()
		return
	var error: String = world.write_save(_save_path())
	message = _tr("存檔已寫入。上一份可由「上一份存檔」讀取。", "Saved. The prior revision remains available.") if error.is_empty() else error
	_update_readout()

func _load_save(previous: bool) -> void:
	if tutorial_active:
		message = _tr("練習不讀寫正式存檔。離開教學後再試。", "Practice does not read or write game saves. Leave the lesson first.")
		_update_readout()
		return
	var error: String = world.read_save(_save_path(), previous)
	if error.is_empty():
		world.set_player_mode(mode)
		_after_world_change()
		message = _tr("已載入存檔。編輯歷史已重置。", "Loaded. Edit history was reset.")
	else:
		message = error
	_update_readout()

func _tutorial_preferences_path() -> String:
	return TUTORIAL_PREFERENCES if tutorial_preferences_override.is_empty() else tutorial_preferences_override

func _tutorial_welcome_seen() -> bool:
	var preferences := ConfigFile.new()
	return preferences.load(_tutorial_preferences_path()) == OK and bool(preferences.get_value("tutorial", "seen", false))

func _maybe_show_launch_tutorial() -> void:
	if not _tutorial_welcome_seen():
		tutorial_panel.show_welcome()

func _dismiss_tutorial_welcome() -> void:
	var preferences := ConfigFile.new()
	preferences.load(_tutorial_preferences_path())
	preferences.set_value("tutorial", "seen", true)
	# This preference contains one Boolean; no world or credential is written.
	preferences.save(_tutorial_preferences_path())

func _open_tutorial() -> void:
	if not tutorial_active:
		tutorial_panel.show_welcome()
	else:
		_tutorial_sync()

func _set_tutorial_sidebar() -> void:
	if tutorial_active:
		for child in sidebar.get_children():
			var control := child as Control
			if control != null:
				control.visible = child.name in ["TutorialTitle", "TutorialBrand", "BeginnerTutorial", "TutorialNotice"]
	else:
		_tutorial_notice.hide()

func _tutorial_sync() -> void:
	if tutorial_panel != null and tutorial_panel.visible:
		tutorial_panel.sync()

func _tutorial_locate(pos: Vector2i) -> void:
	if not tutorial_active or world.tile_info(pos.x, pos.y).is_empty():
		return
	region = Vector2i.ZERO
	selection = Rect2i()
	_pick(pos)

func _tutorial_switch_mode(next: int) -> void:
	if tutorial_active and next in [Mode.OBSERVER, Mode.EDITOR]:
		_set_mode(next)

func _enter_tutorial() -> bool:
	_close_tile_context()
	if tutorial_active:
		return false
	atlas.resident_layer.reset_residents()
	var practice: Object = ClassDB.instantiate("GenesisWorld")
	if practice == null or not practice.begin_tutorial():
		return false
	_practice_previous = {
		"world": world, "mode": mode, "region": region, "selected": selected, "full_map": full_map,
		"selection": selection, "follow": follow_id, "turn": atlas.turn,
		"zoom": atlas.zoom, "grid": atlas.show_grid, "speed": speed_index,
		"auto_notice": auto_notice, "auto_tick": auto_last_tick, "auto_ms": auto_last_ms,
		"tools": [tool_select.selected, terrain_select.selected, resource_select.selected,
			species_select.selected, radius_input.value, elevation_input.value, amount_input.value,
			density_input.value, seed_input.text, width_input.value, height_input.value],
	}
	_set_paused(true)
	tutorial_active = true
	full_map = false
	world = practice
	mode = Mode.EDITOR
	world.set_player_mode(mode)
	region = Vector2i.ZERO
	selected = INVALID
	selection = Rect2i()
	drag_start = INVALID
	follow_id = 0
	speed_index = 0
	atlas.turn = 0
	atlas.zoom = 26.0
	atlas.show_grid = true
	atlas._pose()
	_build_sidebar()
	message = ""
	_refresh()
	_sync_world_fields()
	_dismiss_tutorial_welcome()
	return true

func _leave_tutorial() -> void:
	if not tutorial_active:
		return
	timeline.stop()
	paused = true
	tutorial_active = false
	full_map = _practice_previous.full_map
	world = _practice_previous.world
	mode = _practice_previous.mode
	region = _practice_previous.region
	selected = _practice_previous.selected
	selection = _practice_previous.selection
	drag_start = INVALID
	follow_id = _practice_previous.follow
	speed_index = _practice_previous.speed
	atlas.turn = _practice_previous.turn
	atlas.zoom = _practice_previous.zoom
	atlas.show_grid = _practice_previous.grid
	atlas._pose()
	auto_notice = _practice_previous.auto_notice
	auto_last_tick = _practice_previous.auto_tick
	auto_last_ms = _practice_previous.auto_ms
	var tools: Array = _practice_previous.tools
	_practice_previous.clear()
	_build_sidebar()
	tool_select.select(tools[0])
	terrain_select.select(tools[1])
	resource_select.select(tools[2])
	species_select.select(tools[3])
	radius_input.value = tools[4]
	elevation_input.value = tools[5]
	amount_input.value = tools[6]
	density_input.value = tools[7]
	seed_input.text = tools[8]
	width_input.value = tools[9]
	height_input.value = tools[10]
	_update_tool(tool_select.selected)
	message = _tr("已回到原本的世界，遊戲暫停中。", "Back in your original world. The game is paused.")
	tutorial_panel.hide()
	_refresh()

func _smoke() -> void:
	# The headless display defaults to 64×64; match the interactive viewport.
	get_tree().root.size = Vector2i(1120, 720)
	await get_tree().process_frame
	await get_tree().process_frame
	archive_override = ProjectSettings.globalize_path("user://smoke-%s-%s.sqlite3" % [OS.get_process_id(), Time.get_ticks_usec()])
	tutorial_preferences_override = archive_override + ".tutorial.cfg"
	_maybe_show_launch_tutorial()
	if not tutorial_panel.visible:
		push_error("GENESIS_SMOKE_FAIL: beginner welcome missing on a fresh launch")
		get_tree().quit(1)
		return
	tutorial_panel.hide()
	var failure: String = await OverviewSmoke.exercise(self)
	if failure.is_empty():
		failure = await ContinuousAtlasSmoke.exercise(self)
	if failure.is_empty():
		failure = await ResidentModelsSmoke.exercise(self)
	if failure.is_empty():
		failure = await TileSelectionSmoke.exercise(self)
	if failure.is_empty():
		failure = await ContextSpawnSmoke.exercise(self)
	if failure.is_empty():
		failure = await BiomeGenerationSmoke.exercise(self)
	if failure.is_empty():
		failure = await EcologySmoke.exercise(self)
	if failure.is_empty():
		failure = await ObjectModelsSmoke.exercise(self)
	if failure.is_empty():
		failure = await FootprintSmoke.exercise(self)
	if failure.is_empty():
		failure = await Smoke.exercise(self)
	if failure.is_empty():
		failure = await Smoke.survival(self)
	if failure.is_empty():
		failure = await TribeSmoke.exercise(self)
	if failure.is_empty():
		failure = await AISmoke.exercise(self)
	if failure.is_empty():
		failure = await CampaignSmoke.exercise(self)
	if failure.is_empty():
		failure = await TutorialSmoke.exercise(self)
	if FileAccess.file_exists(tutorial_preferences_override):
		DirAccess.remove_absolute(tutorial_preferences_override)
	for archive in [archive_override, _auto_path()]:
		for suffix in ["", "-wal", "-shm", "-journal"]:
			if FileAccess.file_exists(archive + suffix):
				DirAccess.remove_absolute(archive + suffix)
	if not failure.is_empty():
		push_error("GENESIS_SMOKE_FAIL: " + failure)
		get_tree().quit(1)
	else:
		print("GENESIS_SMOKE_OK")
		get_tree().quit(0)
