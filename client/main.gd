extends Control
## The editor submits typed brushes to Rust; Godot owns only the camera and UI.
const AtlasView = preload("res://atlas_view.gd")
const WorldAtlas = preload("res://world_atlas.gd")
const WorldAtmosphere = preload("res://world_atmosphere.gd")
const ContinuousAtlasSmoke = preload("res://continuous_atlas_smoke.gd")
const CameraMotionSmoke = preload("res://camera_motion_smoke.gd")
const ResidentModelsSmoke = preload("res://resident_models_smoke.gd")
const ResidentMotionSmoke = preload("res://resident_motion_smoke.gd")
const TileSelectionSmoke = preload("res://tile_selection_smoke.gd")
const ContextSpawnSmoke = preload("res://context_spawn_smoke.gd")
const BiomeGenerationSmoke = preload("res://biome_generation_smoke.gd")
const MapOverview = preload("res://map_overview.gd")
const OverviewSmoke = preload("res://overview_smoke.gd")
const Smoke = preload("res://editor_smoke.gd")
const ChroniclePanel = preload("res://chronicle_panel.gd")
const BattleVisualSmoke = preload("res://battle_visual_smoke.gd")
const ChronicleSmoke = preload("res://chronicle_smoke.gd")
const ValleyPanel = preload("res://valley_panel.gd")
const ValleyJournal = preload("res://valley_journal.gd")
const ObservationLayout = preload("res://observation_layout.gd")
const HudRail = preload("res://hud_rail.gd")
const TribePanel = preload("res://tribe_panel.gd")
const Footprints = preload("res://building_footprints.gd")
const ObjectLayer = preload("res://object_layer.gd")
const EcologyView = preload("res://ecology_view.gd")
const EcologySmoke = preload("res://ecology_smoke.gd")
const ResidentialSmoke = preload("res://residential_expansion_smoke.gd")
const FootprintSmoke = preload("res://building_footprints_smoke.gd")
const TribeSmoke = preload("res://tribe_smoke.gd")
const AIPanel = preload("res://ai_panel.gd")
const AIWorldWizard = preload("res://ai_world_wizard.gd")
const LocalAIPreset = preload("res://local_ai_preset.gd")
const AIThinkingPreferences=preload("res://ai_thinking_preferences.gd")
const SimulationPacing=preload("res://simulation_pacing.gd")
const ControlWindow = preload("res://control_window.gd")
const AITranscriptWindow = preload("res://ai_transcript_window.gd")
const AISmoke = preload("res://ai_smoke.gd")
const TailnetProviderSmoke = preload("res://tailnet_provider_smoke.gd")
const CampaignPanel = preload("res://campaign_panel.gd")
const CampaignSmoke = preload("res://campaign_smoke.gd")
const ModeContinuitySmoke = preload("res://mode_continuity_smoke.gd")
const ObjectModelsSmoke = preload("res://object_models_smoke.gd")
const TutorialPanel = preload("res://tutorial_panel.gd")
const TutorialSmoke = preload("res://tutorial_smoke.gd")
const HudShell = preload("res://hud_shell.gd")
const SelectionCard = preload("res://selection_card.gd")
const DisplaySettings = preload("res://display_settings.gd")
const DisplayDensity = preload("res://display_density.gd")
const DisplayDensitySmoke = preload("res://display_density_smoke.gd")
const ResidentIndoorSmoke = preload("res://resident_indoor_smoke.gd")
const ResidentAIPresenter = preload("res://resident_ai_presenter.gd")
const ResidentAIStatus = preload("res://resident_ai_status.gd")
const ResidentAIPresentationSmoke = preload("res://resident_ai_presentation_smoke.gd")
const LlamaCppProfileSmoke = preload("res://llama_cpp_profile_smoke.gd")
const DisplaySceneSmoke = preload("res://display_scene_smoke.gd")
const FullscreenTypographySmoke = preload("res://fullscreen_typography_smoke.gd")
const HudSmoke = preload("res://hud_smoke.gd")
const SettingsCenter = preload("res://settings_center.gd")
const HUD_PREFERENCES := "user://interface-preferences.cfg"
const HUD_TEXT_POLICIES := ["auto", "compact", "standard"]
const HUD_COMPACT_TEXT := 0.875
const HUD_DEFAULT_FONT_SIZE := 22
const HUD_FONT_MIN := 12
const HUD_FONT_MAX := 32
const HUD_KEYS := ["observe", "map", "residents", "build", "tribes", "more", "settings"]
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
const MINT := HudShell.GOLD
const MUTED := HudShell.SOFT
const CREAM := HudShell.INK
enum Mode { OBSERVER, EDITOR, GOD }
const SPEEDS := SimulationPacing.RATES
const BASE_SECONDS := 0.1
enum Tool { INSPECT, SELECT, PAINT, FILL, RAISE, LOWER, HEIGHT, SMOOTH, DEPOSIT }
const INVALID := Vector2i(-1, -1)
const ADD_RESIDENT_MENU := 900
const MAP_POPULATION_LIMIT := 1000
const INSPECTOR_INSET := 280.0

var debug_mcp
var debug_world_generation := 0
var world: Object
var local_ai_preset: Dictionary = {} # Non-secret source draft; injectable only by native isolated probes.
var remembered_ai_profiles_override := "" # Isolated tests only.
var env_source_path_override := "" # Isolated tests only; never supplied by MCP.
var remembered_ai_load_note := ""
var tutorial_panel: TutorialPanel
var tutorial_active := false
var _practice_previous := {}
var _tutorial_notice: Label
var tutorial_preferences_override := "" # Headless tests only.
var chinese := true
var atlas: AtlasView # Dedicated tutorial view and its fixed practice tile layout.
var world_atlas: WorldAtlas
var world_atmosphere: WorldAtmosphere
var world_weather_status: Label
var _workspace_clock_group: VBoxContainer
var overview: MapOverview
var tile_context: PopupMenu
var spawn_species_menu: PopupMenu
var context_tile := INVALID
var _context_world_id := 0
var full_map := false # True only in the explicit north-up 2D overview.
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
var sidebar: VBoxContainer # Container for the seven mutually exclusive panes.
var hud_navigation: HudShell
var hud_navigation_host: ScrollContainer
var hud_sections := {}
var active_section := "observe"
var hud_scroll: ScrollContainer
var hud_top: HFlowContainer
var hud_panel: PanelContainer
var hud_left_group: HBoxContainer
var hud_content_stack: VBoxContainer
var workspace_kpis: Dictionary = {}
var workspace_tribes: Label
var workspace_tribe_card: PanelContainer
var _workspace_ai_summary: Label
var _workspace_ai_transcript: Button
var hud_heading: HBoxContainer
var _workspace_heading_icon: TextureRect
var hud_title: Label
var _map_toolbar_scroll: ScrollContainer
var _workspace_tools_toggle: Button
var _workspace_auxiliary: HFlowContainer
var _fixed_toolbar_scroll: ScrollContainer
var _map_canvas: Control
var hud_collapse: Button
var hud_expand: HudRail
var hud_collapsed := false
var _workspace_focus := false
var _workspace_next_action: Label
var _workspace_focus_metrics: Label
var _sidebar_scroll := Vector2i.ZERO
var _sidebar_focus: WeakRef
var _sidebar_revision := 0
var observation_layout: ObservationLayout
var control_window: ControlWindow
var control_window_toggle: Button
var ai_transcript_window: AITranscriptWindow
var ai_transcript_toggle: Button
var chronicle_toggle_button: Button
var wizard_start_button: Button
var journal_map_toggle: Button
var hud_settings: Button
var display_settings: DisplaySettings
var _window_density_queued := false
var display_preferences_override := "" # Isolated desktop probes only.
var resolution_select: OptionButton
var resolution_info: Label
var resolution_ids: Array[String] = []
var selection_card: SelectionCard
var hud_large_text := false
var hud_text_size_policy := "auto"
var hud_font_family := ""
var hud_font_size := HUD_DEFAULT_FONT_SIZE # 0 retains the chosen compact/standard policy.
var hud_font_family_select: OptionButton
var hud_font_size_select: OptionButton
var hud_font_preview: Label
var hud_text_size_select: OptionButton
var hud_text_size_note: Label
var _applied_hud_font_scale := -1.0
var _hud_measure_stamp: Array = []
var _hud_resize_stamp: Array = []
var _hud_text_settle: Timer
var _hud_preferences_saved := true
var hud_preferences_override := "" # Smoke tests use a separate temporary settings file.
var more_tabs := {}
var more_buttons := {}
var active_more := "world"
var tribe_tabs := {}
var tribe_buttons := {}
var active_tribe := "economy"
var resident_controls: VBoxContainer
var world_title_code := ""
var world_title_label: Label
var time_status_label: Label
var editor_notice: Label
var welcome_host: ScrollContainer
var map_stage: VBoxContainer
var generate_button: Button
var survival_demo_button: Button
var ecology_demo_button: Button
var residential_demo_button: Button
var controls: VBoxContainer
var editor_panel: VBoxContainer
var god_panel: HBoxContainer
var time_panel: HBoxContainer
var mode_select: OptionButton
var speed_select: OptionButton
var resident_select: OptionButton
var resident_details: Label
var _resident_ai := ResidentAIPresenter.new()
var _resident_ai_details := {}
var _resident_ai_badges := {}
var run_button: Button
var step_button: Button
var timeline: Timer
var valley_panel: ValleyPanel
var valley_journal: ValleyJournal
var chronicle_panel: ChroniclePanel
var tribes_panel: TribePanel
var ai_panel: AIPanel
var ai_world_wizard: AIWorldWizard
var settings_center: Control
var settings_advanced: VBoxContainer
var settings_general: VBoxContainer
var settings_display: VBoxContainer
var campaign_panel: CampaignPanel
var guard_button: CheckButton
var auto_enabled := true
var auto_interval_ticks := 300
var auto_min_ms := 20000
var auto_last_tick := 0
var auto_last_ms := 0
var auto_note: Label
var auto_notice := ""
const PLAYER_MODE_IDS := ["observer", "editor", "god"]
var _god_preferences_applied := false
var mode := Mode.GOD
var paused := true
var _pause_reason := "initial"
var _continue_last_world: Button
var _restore_latest_save_button: Button
var _save_slot_summary: Label
var _event_return_button: Button
var _event_return_slot: MarginContainer
var _event_view_return: Dictionary = {}
var speed_index := SimulationPacing.AUTO
var _preferred_speed_index := SimulationPacing.AUTO
var _pacing := SimulationPacing.new()
var _pacing_native_available := false
var _pacing_interval := BASE_SECONDS
# Local nonsecret preference; not part of the saved simulation or model authorization.
var _ai_performance_preset := 1
var _ai_thinking_global: Dictionary=AIThinkingPreferences.defaults()
var _ai_meeting_limit := 24
var _effective_ticks_per_callback := 1
var _performance_pref_saved := true
var follow_id := 0
var follow_camera_enabled := true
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
	mode = _read_hud_preferences() as Mode
	world = ClassDB.instantiate("GenesisWorld")
	world.begin_ecology_world(42, 512, 512)
	world.set_player_mode(mode)
	if mode == Mode.EDITOR: _pause_reason = "editor"
	timeline = Timer.new()
	timeline.wait_time = BASE_SECONDS
	timeline.one_shot=true
	timeline.timeout.connect(_on_timeline_timeout)
	add_child(timeline)
	var ai_poll := Timer.new()
	ai_poll.wait_time = 0.4
	ai_poll.autostart = true
	ai_poll.timeout.connect(_poll_ai_status)
	add_child(ai_poll)
	_reset_pacing()
	world.set_ai_performance_preset(_ai_performance_preset)
	_apply_first_god_preferences()
	_hud_text_settle = Timer.new()
	_hud_text_settle.one_shot = true
	_hud_text_settle.wait_time = 0.12
	_hud_text_settle.timeout.connect(_settle_hud_text_for_window)
	add_child(_hud_text_settle)
	var host := get_window()
	DisplayDensity.configure(host)
	host.size_changed.connect(_sync_hud_text_for_window)
	host.size_changed.connect(_sync_window_density)
	host.dpi_changed.connect(_sync_window_density)
	display_settings = DisplaySettings.new()
	if not display_preferences_override.is_empty():
		display_settings.preferences_override = display_preferences_override
	display_settings.changed.connect(_sync_resolution_ui)
	display_settings.changed.connect(_sync_window_density)
	add_child(display_settings)
	debug_mcp = preload("res://debug_mcp_server.gd").new()
	add_child(debug_mcp)
	debug_mcp.setup(self)
	_make_layout()
	_sync_window_density()
	message = _tr("第一次玩？到「更多 → 教學」練習，或點地圖開始探索。",
		"First time? Try More → Tutorial, or click the map to explore.")
	_refresh()
	_sync_world_fields()
	_reset_autosave_clock()
	if _applied_hud_font_scale < 1.0:
		# An explicitly compact launch can build the HUD before the desktop
		# has finalized dynamic font oversampling for its first canvas.
		_queue_hud_text_measurement(_hud_canvas_stamp())
	if "--genesis-smoke" in OS.get_cmdline_user_args():
		call_deferred("_smoke")
	elif DisplayServer.get_name() != "headless":
		_maybe_show_launch_tutorial()

func _tr(zh: String, en: String) -> String:
	return zh if chinese else en

func _label(value: String, size_px := 16, tint := CREAM) -> Label:
	var label := Label.new()
	label.text = value
	var base := maxi(size_px, 13)
	label.set_meta("hud_base_font_size", base)
	label.add_theme_font_size_override("font_size", _hud_font_pixels(base, _hud_text_scale()))
	label.add_theme_color_override("font_color", tint)
	return label

func _button(value: String, callback: Callable, name_id := "") -> Button:
	var b := Button.new()
	b.text = value
	if not name_id.is_empty():
		b.name = name_id
	var role:=HudShell.button_role(name_id)
	b.custom_minimum_size.y=HudShell.COMPACT_HEIGHT if role=="subtle" else HudShell.CONTROL_HEIGHT
	if role!="plain": HudShell.style_button(b,role)
	b.pressed.connect(func():
		var replacement := name_id in ["Generate","EcologyDemo","ResidentialDemo","SurvivalDemo","TribalDemo","PlayableDemo","StartValley","StartCivilization","Load","Previous","AutoLoad","AutoPrevious"]
		# MCP separately authorizes these exact actions; do not ask twice
		# after its in-game confirmation. Humans in the workspace confirm.
		if replacement and is_instance_valid(settings_center) and settings_center.visible and settings_center.is_ancestor_of(b) and debug_mcp.pending.is_empty():
			settings_center.request_action(b.text,callback)
		else:
			callback.call())
	return b

func _row(parent: Container) -> HBoxContainer:
	var row := HBoxContainer.new()
	parent.add_child(row)
	return row

func _options(parent: Container, values: Array, name_id: String) -> OptionButton:
	var field := OptionButton.new()
	if not name_id.is_empty():
		field.name = name_id
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.fit_to_longest_item = false
	field.clip_text = true
	field.custom_minimum_size.x = 72
	field.custom_minimum_size.y = HudShell.COMPACT_HEIGHT
	for text: String in values:
		field.add_item(text)
	parent.add_child(field)
	return field

func _number(parent: Container, label: String, least: int, most: int, value: int, name_id: String) -> SpinBox:
	parent.add_child(_label(label, 14, MUTED))
	var field := SpinBox.new()
	if not name_id.is_empty():
		field.name = name_id
	field.min_value = least
	field.max_value = most
	field.value = value
	field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	field.get_line_edit().custom_minimum_size.x = 42
	field.custom_minimum_size.y = HudShell.COMPACT_HEIGHT
	parent.add_child(field)
	return field

func _make_layout() -> void:
	var background := ColorRect.new()
	background.color = HudShell.BACK
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margins := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margins.add_theme_constant_override("margin_" + side, 12)
	add_child(margins)
	margins.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var frame := VBoxContainer.new()
	frame.add_theme_constant_override("separation", 10)
	margins.add_child(frame)
	var toolbar := PanelContainer.new()
	toolbar.add_theme_stylebox_override("panel", HudShell.panel_style("toolbar"))
	frame.add_child(toolbar)
	# At the smallest window and largest chosen font, keep original controls
	# accessible by wrapping to another row rather than clipping them.
	var toolbar_column := _column(toolbar)
	toolbar_column.add_theme_constant_override("separation", 2)
	_fixed_toolbar_scroll=ScrollContainer.new()
	_fixed_toolbar_scroll.name="FixedToolbarScroll"
	_fixed_toolbar_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_fixed_toolbar_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_fixed_toolbar_scroll.follow_focus=true
	toolbar_column.add_child(_fixed_toolbar_scroll)
	hud_top = HFlowContainer.new()
	hud_top.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_fixed_toolbar_scroll.add_child(hud_top)
	hud_top.name = "FixedToolbar"
	hud_top.add_theme_constant_override("h_separation", 10)
	hud_top.add_theme_constant_override("v_separation", 6)
	world_weather_status = _fixed_hud_line(_label("", 14, MINT))
	world_weather_status.name = "WorldWeatherStatus"
	world_weather_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	toolbar_column.add_child(world_weather_status)
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	frame.add_child(body)

	hud_panel = PanelContainer.new()
	hud_panel.name = "LeftHud"
	hud_panel.add_theme_stylebox_override("panel", HudShell.panel_style())
	body.add_child(hud_panel)
	hud_left_group=HBoxContainer.new()
	hud_left_group.name="WorkspaceLeftGroup"
	hud_left_group.add_theme_constant_override("separation",8)
	hud_panel.add_child(hud_left_group)
	var side_stack := _column(hud_left_group)
	hud_content_stack=side_stack
	side_stack.name="WorkspaceActivePane"
	side_stack.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	side_stack.size_flags_vertical=Control.SIZE_EXPAND_FILL
	hud_heading = _row(side_stack)
	_workspace_heading_icon=_workspace_icon("stats",28)
	hud_heading.add_child(_workspace_heading_icon)
	hud_title = _label(_tr("控制面板", "Control panel"), 21)
	hud_title.name = "HudHeading"
	hud_title.theme_type_variation = "HudHeading"
	hud_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hud_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	hud_title.tooltip_text=hud_title.text
	hud_heading.add_child(hud_title)
	hud_collapse = _button("‹", func(): _set_hud_collapsed(true), "HudCollapse")
	hud_heading.add_child(hud_collapse)
	hud_expand = HudRail.new()
	side_stack.add_child(hud_expand)
	hud_expand.setup()
	hud_expand.pressed.connect(func(): _set_hud_collapsed(false))
	get_viewport().gui_focus_changed.connect(_track_sidebar_focus)
	hud_expand.hide()
	# First-run instructions must not contribute their intrinsic text minima
	# to the main split layout, particularly at custom/accessible sizes.
	welcome_host = ScrollContainer.new()
	welcome_host.name = "WelcomeDock"
	welcome_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	welcome_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	welcome_host.size_flags_stretch_ratio = 1.5
	welcome_host.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	welcome_host.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	welcome_host.follow_focus = true
	side_stack.add_child(welcome_host)
	# Categories and the current drawer share the available sidebar height.
	# With large fonts on short windows, scroll rather than expanding the
	# containing map geometry; retain all categories during welcome.
	hud_navigation_host = ScrollContainer.new()
	hud_navigation_host.name = "WorkspaceNavigationRail"
	hud_navigation_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hud_navigation_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hud_navigation_host.size_flags_stretch_ratio = 1.0
	hud_navigation_host.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	hud_navigation_host.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	hud_navigation_host.follow_focus = true
	side_stack.add_child(hud_navigation_host)
	hud_navigation = HudShell.new()
	hud_navigation.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hud_navigation_host.add_child(hud_navigation)
	hud_navigation.enter_section.connect(_on_hud_navigation)
	_workspace_focus_metrics=_label("",13,MUTED)
	_workspace_focus_metrics.name="WorkspaceFocusMetrics"
	_workspace_focus_metrics.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	_workspace_focus_metrics.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_workspace_focus_metrics.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_workspace_focus_metrics.hide()
	hud_navigation.add_child(_workspace_focus_metrics)
	_tutorial_notice = _label("", 15, MUTED)
	_tutorial_notice.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	side_stack.add_child(_tutorial_notice)
	hud_scroll = ScrollContainer.new()
	hud_scroll.name = "ToolScroll"
	hud_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# Drawers may contain arbitrarily wide text/controls. Neither their
	# intrinsic minimum width nor scrollbar visibility may resize the map.
	# Reserve both rails: AUTO can hide a 1–10px horizontal overflow when
	# the always-reserved vertical rail reduces the actual content width.
	hud_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	hud_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	hud_scroll.follow_focus = true
	side_stack.add_child(hud_scroll)
	sidebar = _column(hud_scroll)
	sidebar.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	observation_layout = ObservationLayout.new()
	body.add_child(observation_layout)
	var stage := VBoxContainer.new()
	map_stage = stage
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage.add_theme_constant_override("separation", 6)
	observation_layout.add_child(stage)
	var journal_host := Control.new()
	journal_host.name = "ValleyJournalHost"
	observation_layout.setup(stage, journal_host)
	var map_toolbar := PanelContainer.new()
	map_toolbar.add_theme_stylebox_override("panel", HudShell.panel_style("toolbar"))
	stage.add_child(map_toolbar)
	# The map toolbar wraps rather than pushing the right dock beyond the
	# window on narrow canvases with English/large-text controls.
	_map_toolbar_scroll=ScrollContainer.new()
	_map_toolbar_scroll.name="MapToolbarScroll"
	_map_toolbar_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_map_toolbar_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_map_toolbar_scroll.follow_focus=true
	map_toolbar.add_child(_map_toolbar_scroll)
	var header_row := HFlowContainer.new()
	header_row.name="WorkspaceMapCommands"
	header_row.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	header_row.add_theme_constant_override("h_separation", 5)
	header_row.add_theme_constant_override("v_separation", 4)
	_map_toolbar_scroll.add_child(header_row)
	full_map_button = _button("", _show_2d_map, "FullMap")
	detail_map_button = _button("", _open_map_detail, "DetailMap")
	fit_detail_button = _button(_tr("顯示全圖","Show full map"), _show_full_map, "FitDetail")
	# Reserve one stable location for fit/return. Changing event context must
	# not add a row to the toolbar and resize the map under the user's pointer.
	_event_return_slot=MarginContainer.new()
	_event_return_slot.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	header_row.add_child(_event_return_slot)
	_event_return_slot.add_child(fit_detail_button)
	header_row.add_child(full_map_button)
	header_row.add_child(detail_map_button)
	chronicle_toggle_button = _button(_tr("文明紀事", "Chronicle"), _toggle_chronicle, "ChronicleToggle")
	header_row.add_child(chronicle_toggle_button)
	wizard_start_button = _button(_tr("開始 AI 世界", "Start AI World"), func(): ai_world_wizard.open(), "StartAIWorld")
	HudShell.style_button(wizard_start_button, "primary")
	header_row.add_child(wizard_start_button)
	_continue_last_world=_button(_tr("存檔／繼續","Saves / continue"),_open_save_overview,"ContinueLastWorld")
	_continue_last_world.tooltip_text=_tr("查看手動及自動存檔，再確認要讀取哪一份。","Review manual and automatic saves before confirming a load.")
	header_row.add_child(_continue_last_world)
	_continue_last_world.hide()
	_event_return_button=_button(_tr("返回原處","Return to view"),_return_event_location,"EventLocationReturn")
	_event_return_button.tooltip_text=_tr("回到事件定位前的相機、選取與觀察頁面。","Restore camera, selection and observation page before locating the event.")
	_event_return_slot.add_child(_event_return_button)
	_event_return_button.hide()
	_sync_event_return_slot()
	journal_map_toggle = _button(_tr("手札", "Journal"), _toggle_journal, "ValleyJournalMapToggle")
	header_row.add_child(journal_map_toggle)
	journal_map_toggle.hide()
	control_window_toggle = _button(_tr("雙視窗", "2 windows"), func(): control_window.toggle(), "ControlWindowToggle")
	_workspace_tools_toggle=_button(_tr("視窗工具 ▾","Window tools ▾"),_toggle_workspace_tools,"WorkspaceToolsToggle")
	header_row.add_child(_workspace_tools_toggle)
	var auxiliary:=HFlowContainer.new()
	_workspace_auxiliary=auxiliary
	auxiliary.name="WorkspaceAuxiliaryCommands"
	auxiliary.add_theme_constant_override("h_separation",4)
	auxiliary.add_theme_constant_override("v_separation",2)
	auxiliary.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	header_row.add_child(auxiliary)
	auxiliary.add_child(control_window_toggle)
	ai_transcript_toggle = _button(_tr("AI 對話", "AI dialogue"), func(): ai_transcript_window.toggle(), "AITranscriptToggle")
	auxiliary.add_child(ai_transcript_toggle)
	auxiliary.hide()
	for item in header_row.get_children():
		if item is Control: item.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	for item in auxiliary.get_children():
		if item is Control: item.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	region_label = _fixed_hud_line(_label("", 14, MINT))
	region_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	region_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	region_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS

	tutorial_panel = TutorialPanel.new()
	tutorial_panel.name = "TutorialPanel"
	tutorial_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tutorial_panel.hide()
	welcome_host.add_child(tutorial_panel)
	tutorial_panel.setup(self)
	tutorial_panel.visibility_changed.connect(_sync_welcome_dock)

	# The map always keeps its own viewport geometry. Only the card's actual
	# rectangle consumes pointer input; its parent never intercepts gestures.
	var map_stack := Control.new()
	map_stack.name = "MapStage"
	_map_canvas=map_stack
	map_stack.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map_stack.custom_minimum_size = Vector2(240, 148)
	map_stack.mouse_filter = Control.MOUSE_FILTER_IGNORE
	stage.add_child(map_stack)
	overview = MapOverview.new()
	overview.name = "WholeMap"
	# Reserve a stable overview gutter so showing or hiding the selection card
	# never moves the terrain under a click or interrupts a double-click.
	overview.inspector_inset = INSPECTOR_INSET
	map_stack.add_child(overview)
	overview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overview.focused.connect(_overview_pick)
	overview.detail_requested.connect(_focus_detail)
	overview.zoom_requested.connect(_zoom_from_2d)
	overview.context_requested.connect(_open_tile_context)
	world_atlas = WorldAtlas.new()
	world_atlas.name = "ContinuousMap"
	map_stack.add_child(world_atlas)
	world_atlas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	world_atlas.hide()
	world_atlas.scene_buffer_changed.connect(_sync_resolution_status)
	world_atlas.picked.connect(_pick)
	world_atlas.dragged.connect(_drag)
	world_atlas.released.connect(_release)
	world_atlas.panned.connect(_detail_panned)
	world_atlas.camera_changed.connect(_update_camera_readout)
	world_atlas.context_requested.connect(_open_tile_context)
	atlas = AtlasView.new()
	atlas.hide()
	atlas.name = "MapViewport"
	map_stack.add_child(atlas)
	atlas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	atlas.scene_buffer_changed.connect(_sync_resolution_status)
	atlas.picked.connect(_pick)
	atlas.dragged.connect(_drag)
	atlas.released.connect(_release)
	world_atmosphere = WorldAtmosphere.new()
	world_atmosphere.name = "WorldAtmosphere"
	map_stack.add_child(world_atmosphere)
	world_atmosphere.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	selection_card = SelectionCard.new()
	map_stack.add_child(selection_card)
	selection_card.setup(_focus_selected_object, _dismiss_map_selection)
	selection_card.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	selection_card.offset_left = -INSPECTOR_INSET
	selection_card.offset_right = -12
	selection_card.offset_top = 12
	selection_card.grow_vertical = Control.GROW_DIRECTION_END
	object_focus_button = selection_card.focus_button
	HudShell.style_button(object_focus_button, "primary")
	valley_journal = ValleyJournal.new()
	journal_host.add_child(valley_journal)
	valley_journal.setup(self)
	valley_journal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	valley_journal.visibility_changed.connect(_sync_observation_layout)
	observation_layout.custom_split_selected.connect(func(): valley_journal.set_wide(false))

	var footer := PanelContainer.new()
	footer.add_theme_stylebox_override("panel", HudShell.panel_style("status"))
	stage.add_child(footer)
	var readout := _column(footer)
	readout.add_theme_constant_override("separation", 2)
	pick_label = _fixed_hud_line(_label("", 14, MINT))
	pick_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var footer_line:=_row(readout)
	pick_label.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	footer_line.add_child(pick_label)
	footer_line.add_child(region_label)
	status_label = _label("", 13, MUTED)
	status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.max_lines_visible = 2
	status_label.custom_minimum_size.y = 34
	readout.add_child(status_label)
	chronicle_panel = ChroniclePanel.new()
	observation_layout.right_frame.add_child(chronicle_panel)
	chronicle_panel.setup(self)
	_setup_workspace_observation()
	observation_layout.setup_workspace(body,hud_panel,chronicle_panel)
	var workspace_config := ConfigFile.new()
	workspace_config.load(_hud_path())
	observation_layout.restore(workspace_config)
	var stored_focus:Variant=workspace_config.get_value("workspace","focus",false)
	_workspace_focus=stored_focus is bool and stored_focus
	observation_layout.preset_selected.connect(_apply_workspace_preset)
	observation_layout.workspace_changed.connect(_save_hud_preferences)
	chronicle_panel.visibility_changed.connect(_sync_observation_layout)
	_make_tile_context()
	_build_sidebar()
	ai_world_wizard = AIWorldWizard.new()
	add_child(ai_world_wizard)
	ai_world_wizard.setup(self)
	settings_center = SettingsCenter.new()
	add_child(settings_center)
	settings_center.setup(self)
	control_window = ControlWindow.new()
	control_window.hide()
	add_child(control_window)
	control_window.setup(self)
	ai_transcript_window = AITranscriptWindow.new()
	ai_transcript_window.hide()
	add_child(ai_transcript_window)
	ai_transcript_window.setup(self)
	_sync_ai_transcript_toggle()
	_sync_control_window_toggle()
	_sync_workspace_tools_caption()
	resized.connect(_resize_hud)
	_resize_hud()

func _column(parent: Container) -> VBoxContainer:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	parent.add_child(column)
	return column

func _equal_row(parent: Container) -> HBoxContainer:
	var row := _row(parent)
	row.child_entered_tree.connect(func(child: Node) -> void:
		if child is Control:
			child.size_flags_horizontal = Control.SIZE_EXPAND_FILL)
	return row

func _panel_heading(parent: Container, value: String) -> void:
	parent.add_child(_label(value, 16, MINT))

func _panel_hint(parent: Container, value: String) -> Label:
	var label := _label(value, 14, MUTED)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label

func _clear_children(container: Node) -> void:
	for control in container.get_children():
		container.remove_child(control)
		control.queue_free()

func _sync_window_density() -> void:
	# Size, maximize/fullscreen and backing DPI may arrive in one native
	# transition. Coalesce them and never write a matching factor back.
	if _window_density_queued:
		return
	_window_density_queued = true
	_apply_window_density.call_deferred()

func _apply_window_density() -> void:
	_window_density_queued = false
	var host := get_window()
	if not is_instance_valid(host) or host.mode == Window.MODE_MINIMIZED:
		return
	# Do not write a scale derived from window dimensions or backing DPI.
	# Godot retains the actual device-pixel framebuffer on every monitor.
	_sync_resolution_status()

func _resize_hud() -> void:
	if hud_navigation == null:
		return
	_sync_sidebar()
	_sync_clock_host()
	_restyle_hud_navigation(_hud_text_scale())

func _restyle_hud_navigation(font_scale: float) -> void:
	var detached := is_instance_valid(control_window) and control_window.detached
	var compact_layout := control_window.content.size.y < 745.0 if detached else (size.y < 745.0 or size.x < 1110.0)
	hud_navigation.restyle(chinese, hud_large_text, compact_layout, control_window.font_scale() if detached else font_scale)
	if is_instance_valid(hud_expand):
		hud_expand.refresh(active_section, chinese, hud_large_text, font_scale)
		hud_collapse.tooltip_text = _tr("收合控制面板", "Collapse controls")
	if is_instance_valid(journal_map_toggle):
		journal_map_toggle.text = _tr("手札", "Journal")
	if is_instance_valid(chronicle_toggle_button): chronicle_toggle_button.text = _tr("文明紀事", "Chronicle")
	if is_instance_valid(wizard_start_button): wizard_start_button.text = _tr("開始 AI 世界", "Start AI World")
	if is_instance_valid(observation_layout):
		observation_layout.localize(chinese)
	_sync_workspace_tools_caption()
	_localize_workspace_ai()

func _hud_path() -> String:
	return HUD_PREFERENCES if hud_preferences_override.is_empty() else hud_preferences_override

func _apply_first_god_preferences() -> void:
	if mode != Mode.GOD or tutorial_active or _god_preferences_applied: return
	_god_preferences_applied = true
	if local_ai_preset.is_empty():
		var source_path := _env_source_path()
		local_ai_preset = LocalAIPreset.read_file(source_path, OS.get_name()=="macOS") if not source_path.is_empty() else {"status":"missing"}
	var startup_ai := LocalAIPreset.startup_settings(local_ai_preset)
	world.set_ai_dialogue_mode(startup_ai.dialogue_enabled)
	if world.has_method("set_ai_learning_defaults"):
		world.set_ai_learning_defaults(startup_ai.learning_enabled, startup_ai.learning_limit)
	_restore_ai_thinking_global()
	if world.has_method("set_ai_meeting_limit"): world.set_ai_meeting_limit(_ai_meeting_limit)
	_restore_remembered_ai_profiles()
	# A lower-role launch built the panel before privileged sources were read.
	if is_instance_valid(ai_panel): ai_panel.reload_env_sources()

func _read_hud_preferences() -> int:
	var role := Mode.GOD
	hud_large_text = false
	hud_text_size_policy = "auto"
	hud_font_family = ""
	hud_font_size = HUD_DEFAULT_FONT_SIZE
	_ai_performance_preset=1
	_ai_thinking_global=AIThinkingPreferences.defaults()
	_ai_meeting_limit=24
	_preferred_speed_index=SimulationPacing.AUTO
	var config := ConfigFile.new()
	if config.load(_hud_path()) == OK:
		var stored: Variant = config.get_value("interface","player_mode","god")
		var index := PLAYER_MODE_IDS.find(stored) if stored is String else -1
		if index >= 0: role = index as Mode
		_preferred_speed_index=SimulationPacing.index_for(config.get_value("pacing","speed","auto"))
		var thinking_pref:=AIThinkingPreferences.normalize(config.get_value("thinking","global",{}))
		if not thinking_pref.is_empty():_ai_thinking_global=thinking_pref
		var meeting_limit:Variant=config.get_value("meetings","max_dispatches",24)
		if typeof(meeting_limit)==TYPE_INT and meeting_limit in [12,24,36,48]:_ai_meeting_limit=int(meeting_limit)
		var perf:Variant=config.get_value("performance","ai_preset",1)
		if typeof(perf)==TYPE_INT and perf in [0,1,2]: _ai_performance_preset=int(perf)
		var large: Variant = config.get_value("interface", "large_text", false)
		hud_large_text = large if typeof(large) == TYPE_BOOL else false
		var policy: Variant = config.get_value("interface", "text_size", "auto")
		if typeof(policy) == TYPE_STRING and policy in HUD_TEXT_POLICIES:
			hud_text_size_policy = policy
		var family: Variant = config.get_value("interface","font_family","")
		if typeof(family)==TYPE_STRING and HudShell.font_family_available(family):
			hud_font_family=family
		var requested_size: Variant = config.get_value("interface","font_size",-1)
		if typeof(requested_size)==TYPE_INT and (requested_size==0 or requested_size in range(HUD_FONT_MIN,HUD_FONT_MAX+1)):
			hud_font_size=requested_size
		elif (config.has_section_key("interface","text_size") and typeof(policy)==TYPE_STRING and policy in HUD_TEXT_POLICIES) or (config.has_section_key("interface","large_text") and typeof(large)==TYPE_BOOL):
			# Old releases wrote an explicit policy/large-text preference but
			# not a numeric size. Retain that user's existing typography.
			hud_font_size=0
	speed_index=_preferred_speed_index
	HudShell.set_font_family(hud_font_family)
	return role

func _save_hud_preferences(selected_role: String = "") -> void:
	var config := ConfigFile.new()
	var err := config.load(_hud_path())
	if err not in [OK, ERR_FILE_NOT_FOUND]:
		_hud_preferences_saved = false
		_performance_pref_saved = false
		return
	if selected_role in PLAYER_MODE_IDS:
		config.set_value("interface","player_mode",selected_role)
	else:
		config.set_value("interface", "large_text", hud_large_text)
		config.set_value("interface", "text_size", hud_text_size_policy)
		config.set_value("interface","font_family",hud_font_family)
		config.set_value("interface","font_size",hud_font_size)
		config.set_value("performance","ai_preset",_ai_performance_preset)
		config.set_value("thinking","global",_ai_thinking_global)
		config.set_value("meetings","max_dispatches",_ai_meeting_limit)
		config.set_value("pacing","speed",SimulationPacing.IDS[_preferred_speed_index])
		if is_instance_valid(observation_layout):
			observation_layout.store(config)
			config.set_value("workspace","focus",_workspace_focus)
	var target := ProjectSettings.globalize_path(_hud_path())
	var temp := target + "." + str(OS.get_process_id()) + ".tmp"
	_hud_preferences_saved = config.save(temp) == OK and DirAccess.rename_absolute(temp, target) == OK
	_performance_pref_saved=_hud_preferences_saved
	if not _hud_preferences_saved and FileAccess.file_exists(temp):
		DirAccess.remove_absolute(temp)
	_sync_hud_text_settings()

func _set_hud_text_size(enabled: bool) -> void:
	if hud_large_text == enabled:
		return
	hud_large_text = enabled
	_apply_hud_text_size()
	_save_hud_preferences()

func _set_hud_text_size_policy(id: String) -> bool:
	if id not in HUD_TEXT_POLICIES:
		return false
	if hud_text_size_policy != id or hud_font_size!=0:
		# Explicitly choosing a preset switches out of custom-size mode.
		hud_text_size_policy = id
		hud_font_size=0
		if not is_equal_approx(_applied_hud_font_scale, _hud_text_scale()):
			_apply_hud_text_size()
		_save_hud_preferences()
	return true

func _set_hud_font_family(family: String) -> void:
	if family==hud_font_family or not HudShell.font_family_available(family): return
	hud_font_family=family
	HudShell.set_font_family(family)
	_apply_hud_text_size()
	_save_hud_preferences()

func _set_hud_font_size(requested_size: int) -> void:
	if requested_size==hud_font_size or (requested_size!=0 and requested_size not in range(HUD_FONT_MIN,HUD_FONT_MAX+1)): return
	hud_font_size=requested_size
	_apply_hud_text_size()
	_save_hud_preferences()

func _reset_hud_typography() -> void:
	hud_font_family=""
	hud_font_size=HUD_DEFAULT_FONT_SIZE
	hud_large_text=false
	hud_text_size_policy="auto"
	HudShell.set_font_family("")
	_apply_hud_text_size()
	_save_hud_preferences()
	var large_toggle := find_child("HudLargeText",true,false) as CheckButton
	if large_toggle!=null: large_toggle.set_pressed_no_signal(false)

func _effective_hud_text_scale(fullscreen: bool) -> float:
	if hud_font_size!=0:
		return float(hud_font_size)/15.0
	if hud_large_text:
		return 1.0 # Existing explicit accessibility enlargement always wins.
	if hud_text_size_policy == "compact" or (hud_text_size_policy == "auto" and fullscreen):
		return HUD_COMPACT_TEXT
	return 1.0

func _hud_text_scale() -> float:
	var window_mode := get_window().mode
	var fullscreen := DisplayServer.get_name() != "headless" and window_mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]
	return _effective_hud_text_scale(fullscreen)

func _hud_font_pixels(base: int, font_scale: float) -> int:
	return HudShell.font_pixels(base + (2 if hud_large_text else 0), font_scale)

func _hud_canvas_stamp() -> Array:
	var window := get_window()
	return [window.size, window.get_visible_rect().size,
		window.get_stretch_transform().get_scale(), window.mode]

func _sync_hud_text_for_window() -> void:
	if not is_instance_valid(hud_text_size_select):
		return
	var font_scale := _hud_text_scale()
	var stamp := _hud_canvas_stamp()
	# Native size can change without changing the logical 16:9 Control rect;
	# glyph metrics still change with Godot's canvas oversampling. Re-capture
	# standard minima only on a mode/size change, not on a poll or every frame.
	if not is_equal_approx(_applied_hud_font_scale, font_scale) or (font_scale < 1.0 and stamp != _hud_measure_stamp):
		_queue_hud_text_measurement(stamp)
	_sync_hud_text_settings()

func _queue_hud_text_measurement(stamp: Array) -> void:
	if _hud_text_settle.is_stopped() or stamp != _hud_resize_stamp:
		_hud_resize_stamp = stamp
		_hud_text_settle.start()

func _settle_hud_text_for_window() -> void:
	# Native fullscreen may report its mode before the compositor has
	# delivered the new canvas. Measure after the resize and one layout turn.
	var expected := _hud_resize_stamp
	await get_tree().process_frame
	var stamp := _hud_canvas_stamp()
	if stamp != expected:
		_queue_hud_text_measurement(stamp)
		return
	if _hud_text_scale() < 1.0 or _applied_hud_font_scale < 1.0:
		_apply_hud_text_size()

func _sync_hud_text_settings() -> void:
	if not is_instance_valid(hud_text_size_select) or not is_instance_valid(hud_text_size_note):
		return
	var next := maxi(0, HUD_TEXT_POLICIES.find(hud_text_size_policy))
	if hud_text_size_select.selected != next:
		hud_text_size_select.select(next)
	var note: String
	if hud_font_size!=0:
		note = _tr("自訂基準字級：%d px；放大文字仍額外加大。", "Custom base size: %d px; Larger text adds extra size.") % hud_font_size
	elif hud_large_text:
		note = _tr("放大文字優先於字級選項。", "Larger text overrides the size preset.")
	elif hud_text_size_policy == "auto":
		note = _tr("全螢幕用精簡字級，視窗用標準字級。", "Compact in fullscreen; standard in a window.")
	else:
		note = _tr("只改字級，不改解析度或地圖縮放。", "Changes text, not resolution or map zoom.")
	if not _hud_preferences_saved:
		note += "\n" + _tr("目前已套用，但無法儲存字級偏好。", "Applied, but the text preference could not be saved.")
	if hud_text_size_note.text != note:
		hud_text_size_note.text = note
	for field in [hud_font_family_select,hud_font_size_select]:
		if not is_instance_valid(field): continue
		var key: Variant=hud_font_family if field==hud_font_family_select else hud_font_size
		for i in field.item_count:
			if field.get_item_metadata(i)==key:
				field.select(i)
				break

func _apply_hud_text_size() -> void:
	var font_scale := _hud_text_scale()
	# Measure standard hit targets and fixed map-adjacent line heights before
	# making font sizes smaller. The window, camera and map viewport are untouched.
	_update_hud_text_metrics(self, false)
	if font_scale < 1.0:
		_apply_hud_fonts(1.0)
		_update_hud_text_metrics(self, true)
	_apply_hud_fonts(font_scale)
	_applied_hud_font_scale = font_scale
	_hud_measure_stamp = _hud_canvas_stamp()
	_sync_hud_text_settings()

func _apply_hud_fonts(font_scale: float) -> void:
	theme = HudShell.make_theme(hud_large_text, font_scale)
	if is_instance_valid(debug_mcp) and is_instance_valid(debug_mcp.prompt):
		debug_mcp.prompt.theme=theme
		HudShell.style_button(debug_mcp.prompt.get_ok_button(),"primary")
	selection_card.set_large(hud_large_text, font_scale)
	tutorial_panel.set_font_scale(font_scale)
	_sync_sidebar()
	_restyle_hud_navigation(font_scale)
	_resize_label_tree(self, font_scale)
	_sync_large_layout()
	_sync_event_return_slot()
	_sync_clock_host()
	if is_instance_valid(settings_center):
		settings_center.sync_typography(font_scale)
		settings_center._resize()
	if is_instance_valid(ai_world_wizard): ai_world_wizard._resize()
	if is_instance_valid(world_atlas): world_atlas.refresh_badge_typography()
	if is_instance_valid(control_window):
		control_window.localize()
		control_window._resize_controls()
		_sync_control_window_toggle()
	if is_instance_valid(ai_transcript_window):
		ai_transcript_window.localize()
		_sync_ai_transcript_toggle()

func _sync_large_layout() -> void:
	if not is_instance_valid(_map_toolbar_scroll): return
	# Above the previous 22px limit, a many-row map toolbar can otherwise
	# consume the entire short viewport. Preserve every button and font;
	# reserve one actual button row and let the other rows scroll.
	var extended:=hud_font_size>HUD_DEFAULT_FONT_SIZE
	welcome_host.size_flags_stretch_ratio=1.0 if extended else 1.5
	_fixed_toolbar_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if extended else ScrollContainer.SCROLL_MODE_DISABLED
	# Derive the row from the selected font, rather than a temporarily
	# hidden/reparented button's cached minimum during tutorial transitions.
	var selected_px:=HudShell.font_pixels(18 if hud_large_text else 15,_hud_text_scale())
	var glyph_height:=run_button.get_theme_font("font").get_height(selected_px) if is_instance_valid(run_button) else float(selected_px)
	var row_height:=maxf(38.0,ceilf(glyph_height)+16.0)
	_fixed_toolbar_scroll.custom_minimum_size.y=row_height*2.0+6.0 if extended else 0.0
	_map_toolbar_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if extended else ScrollContainer.SCROLL_MODE_DISABLED
	_map_toolbar_scroll.custom_minimum_size.y=row_height if extended else 0.0
	if is_instance_valid(_map_canvas): _map_canvas.custom_minimum_size.y=96 if extended else 148
	if is_instance_valid(chronicle_panel): chronicle_panel.set_extended_layout(extended)

func _fixed_hud_line(label: Label) -> Label:
	label.set_meta("hud_fixed_line", true)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label

func _update_hud_text_metrics(node: Control, hold: bool) -> void:
	const ORIGINAL := "hud_original_minimum"
	if hold:
		var interactive := node is BaseButton or node is LineEdit or node is TextEdit or node is SpinBox or node is ItemList
		if interactive or node.has_meta("hud_fixed_line"):
			var original := node.custom_minimum_size
			var wanted := node.get_minimum_size().max(original)
			if node is Label:
				# Preserve the standard label's fractional metrics exactly;
				# rounding before VBox layout would grow the toolbar/footer.
				wanted.x = original.x # Ellipsized readouts must not grow their column.
			node.set_meta(ORIGINAL, original)
			node.custom_minimum_size = wanted
	elif node.has_meta(ORIGINAL):
		node.custom_minimum_size = node.get_meta(ORIGINAL)
		node.remove_meta(ORIGINAL)
	for child in node.get_children():
		if child is Control:
			_update_hud_text_metrics(child, hold)

func _resize_label_tree(node: Control, font_scale: float) -> void:
	if node is Label and node.has_meta("hud_base_font_size"):
		node.add_theme_font_size_override("font_size", _hud_font_pixels(int(node.get_meta("hud_base_font_size")), font_scale))
	for child in node.get_children():
		if child is Control:
			_resize_label_tree(child, font_scale)

func _build_fixed_toolbar() -> void:
	# Language rebuild may replace labels and controls; return the old live
	# toolbar before freeing it, then borrow the newly rebuilt originals.
	if is_instance_valid(control_window) and control_window.detached: control_window.restore_toolbar()
	if hud_top.is_ancestor_of(world_weather_status):
		world_weather_status.reparent(hud_top.get_parent().get_parent(),false)
	_clear_children(hud_top)
	var brand_group := _row(hud_top)
	brand_group.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	brand_group.add_child(_workspace_icon("brand",36))
	var title_group := _row(brand_group)
	title_group.add_theme_constant_override("separation", 10)
	title_group.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var title := _fixed_hud_line(_label("GenesisMap", 23))
	title.theme_type_variation = "HudHeading"
	title_group.add_child(title)
	world_title_label = _fixed_hud_line(_label("", 14, MINT))
	world_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	world_title_label.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	title_group.add_child(world_title_label)
	time_panel = _row(hud_top)
	time_panel.add_theme_constant_override("separation", 7)
	run_button = _button("", _toggle_run, "RunPause")
	run_button.custom_minimum_size = Vector2(79, 38)
	HudShell.style_button(run_button, "primary")
	time_panel.add_child(run_button)
	step_button = _button(_tr("單步", "Step"), _step, "Step")
	step_button.custom_minimum_size = Vector2(64, 38)
	step_button.tooltip_text = _tr("暫停時推進一個模擬步數。", "Advance a single tick while paused.")
	time_panel.add_child(step_button)
	speed_select = _options(time_panel, ["0.25×", "0.5×", "1×", "2×", "4×", "8×", "16×", "32×", _tr("AI 自動","AI Auto")], "Speed")
	speed_select.custom_minimum_size = Vector2(92, 38)
	speed_select.tooltip_text = _tr("模擬速度", "Simulation speed")
	for i in range(SimulationPacing.DISPLAY_ORDER.size()):
		speed_select.set_item_id(i,SimulationPacing.DISPLAY_ORDER[i])
	speed_select.select(speed_select.get_item_index(speed_index))
	speed_select.item_selected.connect(func(i:int): _set_speed(speed_select.get_item_id(i)))
	var time_group:=_column(hud_top)
	_workspace_clock_group=time_group
	time_group.name="WorkspaceWorldClock"
	time_group.add_theme_constant_override("separation",0)
	time_group.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	world_weather_status.reparent(time_group,false)
	world_weather_status.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	world_weather_status.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	time_status_label = _fixed_hud_line(_label("", 13, MUTED))
	time_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	time_status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	time_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	time_group.add_child(time_status_label)
	mode_select = _options(hud_top, ["觀察者", "地圖編輯", "上帝模式"] if chinese else ["Observer", "Map editor", "God mode"], "Mode")
	mode_select.size_flags_horizontal = Control.SIZE_SHRINK_END
	mode_select.custom_minimum_size = Vector2(116, 38)
	mode_select.tooltip_text = _tr("玩家模式：觀察者可讀取，上帝模式可管理，地圖編輯時暫停。", "Modes: Observer reads, God manages, and Map Editor pauses time.")
	mode_select.select(mode)
	mode_select.item_selected.connect(_select_player_mode)
	hud_settings = _button(_tr("設定", "Settings"), _on_hud_navigation.bind("settings"), "Settings")
	hud_settings.custom_minimum_size = Vector2(77, 38)
	hud_top.add_child(hud_settings)
	var workspace_preset := _options(hud_top, [], "WorkspacePreset")
	workspace_preset.size_flags_horizontal=Control.SIZE_SHRINK_END
	workspace_preset.custom_minimum_size.x=132
	observation_layout.bind_selector(workspace_preset,chinese)
	_sync_clock_host()
	if is_instance_valid(control_window) and control_window.detached: control_window.borrow_toolbar()

func _sync_clock_host() -> void:
	if not is_instance_valid(_workspace_clock_group) or not is_instance_valid(world_weather_status) or not is_instance_valid(hud_top): return
	# Keep the complete day/time/weather caption readable at all font sizes.
	# A fixed breakpoint, never content or event values, selects the host.
	var inline_clock:=get_window().size.x>=1600 and hud_font_size<=HUD_DEFAULT_FONT_SIZE and not hud_large_text
	var home:Control=_workspace_clock_group if inline_clock else hud_top.get_parent().get_parent()
	if world_weather_status.get_parent()!=home:
		world_weather_status.reparent(home,false)
		if inline_clock: home.move_child(world_weather_status,0)

# Persist only bounded global preferences; authorization and overrides remain native/session-only.
func _restore_ai_thinking_global() -> void:
	if not world.has_method("ai_thinking_settings_json") or not world.has_method("set_ai_thinking_settings_json"):return
	var live:Variant=JSON.parse_string(world.ai_thinking_settings_json())
	if not live is Dictionary:return
	live.mode=_ai_thinking_global.mode
	live.presets=_ai_thinking_global.presets
	var wire:=AIThinkingPreferences.wire(live)
	if not wire.is_empty():world.set_ai_thinking_settings_json(JSON.stringify(wire))

func apply_ai_thinking_global(value:Dictionary) -> String:
	if mode!=Mode.GOD or tutorial_active or not debug_mcp.pending.is_empty() or ai_world_wizard.visible or not world.has_method("ai_thinking_settings_json") or not world.has_method("set_ai_thinking_settings_json"):return "unauthorized"
	var clean:=AIThinkingPreferences.normalize(value)
	if clean.is_empty():return "invalid_settings"
	var live:Variant=JSON.parse_string(world.ai_thinking_settings_json())
	if not live is Dictionary:return "unavailable"
	live.mode=clean.mode
	live.presets=clean.presets
	var wire:=AIThinkingPreferences.wire(live)
	if wire.is_empty():return "invalid_settings"
	var error:String=world.set_ai_thinking_settings_json(JSON.stringify(wire))
	if not error.is_empty():return error
	_ai_thinking_global=clean
	_save_hud_preferences()
	return "" if _hud_preferences_saved else "preference_write_failed"

# This is a local preference for future manual and automatic meetings.
# Native active/queued meetings retain their already captured bounds.
func apply_ai_meeting_limit(limit:int) -> String:
	if mode!=Mode.GOD or tutorial_active or not debug_mcp.pending.is_empty() or ai_world_wizard.visible or not world.has_method("set_ai_meeting_limit") or not world.has_method("ai_meeting_limit"):return "unauthorized"
	if not limit in [12,24,36,48]:return "invalid_meeting_limit"
	var previous:int=world.ai_meeting_limit()
	var previous_preference:int=_ai_meeting_limit
	if limit==previous and limit==previous_preference:return ""
	var error:String=world.set_ai_meeting_limit(limit)
	if not error.is_empty():return error
	_ai_meeting_limit=limit
	_save_hud_preferences()
	if not _hud_preferences_saved:
		_ai_meeting_limit=previous_preference
		world.set_ai_meeting_limit(previous)
		return "preference_write_failed"
	return ""

func _recommended_ai_period_ticks() -> int:
	return [120,60,30][_ai_performance_preset]

func _set_ai_performance_preset(index:int) -> bool:
	if tutorial_active or not index in [0,1,2] or not debug_mcp.pending.is_empty() or ai_world_wizard.visible: return false
	if index==_ai_performance_preset and world.ai_performance_preset()==index: return true
	var error:String=world.set_ai_performance_preset(index)
	if not error.is_empty(): return false
	_ai_performance_preset=index
	_effective_ticks_per_callback=_pacing.batch()
	_save_hud_preferences()
	_sync_resident_animation()
	_poll_ai_status()
	return true

func _pacing_running() -> bool:
	return not paused and not tutorial_active and mode!=Mode.EDITOR

func _native_pacing_level() -> int:
	_pacing_native_available=is_instance_valid(world) and world.has_method("ai_pacing_level")
	return clampi(int(world.ai_pacing_level()),0,2) if _pacing_native_available else 0

func _effective_world_speed() -> float:
	if not _pacing_running():return _pacing.rate()
	return float(_effective_ticks_per_callback)*BASE_SECONDS/_pacing_interval

func _speed_change_may_increase(next:int) -> bool:
	if next==speed_index or next<0 or next>=SPEEDS.size():return false
	var current_ceiling:float=SimulationPacing.ceiling(speed_index)
	# Compare physical ceiling and actual rate, not displayed order or multiplier.
	# This also covers a presently slowed Auto or soft-throttled manual clock.
	var target:float=SimulationPacing.ceiling(next)
	return target>current_ceiling or target>_effective_world_speed()

func _reset_pacing() -> void:
	_pacing.choose(speed_index,_native_pacing_level() if _pacing_running() and speed_index==SimulationPacing.AUTO else 0)
	_pacing_native_available=is_instance_valid(world) and world.has_method("ai_pacing_level")
	_apply_pacing_plan(true)

func _apply_pacing_plan(force:=false) -> void:
	var interval:=_pacing.interval(BASE_SECONDS)
	var changed:=not is_equal_approx(interval,_pacing_interval)
	_pacing_interval=interval
	if force or changed:
		_effective_ticks_per_callback=_pacing.batch()
		if is_instance_valid(timeline):
			# Never create an active timer just because native pacing changed.
			# Restart only the previously armed, one-shot interval.
			var armed:=not timeline.is_stopped()
			timeline.wait_time=interval
			if armed and _pacing_running():timeline.start(interval)
		_sync_resident_animation()
	_update_time_title()

func _sync_ai_pacing() -> void:
	if not _pacing_running() or speed_index!=SimulationPacing.AUTO:return
	var level:=_pacing.current_level
	var observed:=_pacing.observed_level
	_pacing.observe(_native_pacing_level(),Time.get_ticks_msec())
	if level!=_pacing.current_level or observed!=_pacing.observed_level:_apply_pacing_plan()

func _set_speed(next: int) -> void:
	if next==speed_index or next<0 or next>=SPEEDS.size():return
	speed_index=next
	_reset_pacing()
	if is_instance_valid(speed_select):speed_select.select(speed_select.get_item_index(next))
	if not tutorial_active:
		_preferred_speed_index=next
		_save_hud_preferences()
	_update_time_title()

func _pacing_reason() -> String:
	if tutorial_active:return _tr("練習單步","Practice steps")
	if mode==Mode.EDITOR:return _tr("編輯暫停","Editing paused")
	if paused:return _tr("手動暫停","Paused")
	if speed_index!=SimulationPacing.AUTO:return _tr("手動","Manual")
	if not _pacing_native_available:return _tr("節奏狀態無法讀取","Native pacing unavailable")
	if _pacing.recovering():return _tr("回升等待","Recovery hold")
	match _pacing.current_level:
		2:return _tr("AI 重要決策","Important AI request")
		1:return _tr("AI 一般決策","Ordinary AI request")
		_:return _tr("AI 無相關請求","No active AI request")

func _set_display_resolution(index: int) -> void:
	if index < 0 or index >= resolution_ids.size():
		return
	display_settings.apply(resolution_ids[index])
	_sync_resolution_ui()

func _restore_display_resolution() -> void:
	display_settings.apply("auto")
	_sync_resolution_ui()

func _sync_resolution_ui() -> void:
	_sync_hud_text_for_window()
	if not is_instance_valid(resolution_select) or not is_instance_valid(display_settings):
		return
	resolution_select.clear()
	resolution_ids.clear()
	for option: Dictionary in display_settings.options(chinese):
		var key := str(option.id)
		var label := str(option.label)
		resolution_ids.append(key)
		resolution_select.add_item(label)
		resolution_select.set_item_disabled(resolution_select.item_count - 1, not bool(option.supported))
	resolution_select.select(maxi(0, resolution_ids.find(display_settings.selected_id)))
	_sync_resolution_status()

func _sync_resolution_status() -> void:
	if not is_instance_valid(resolution_info) or not is_instance_valid(display_settings):
		return
	var scene := atlas.scene_pixels() if tutorial_active and is_instance_valid(atlas) else (world_atlas.scene_pixels() if not full_map and is_instance_valid(world_atlas) else Vector2i.ZERO)
	resolution_info.text = display_settings.status_text(chinese)
	resolution_info.text += "\n" + _tr("視窗大小不會放大介面；字級可另外調整。",
		"Resizing leaves interface scale unchanged; text size can be adjusted separately.")
	if scene.x > 2 and scene.y > 2:
		resolution_info.text += "\n" + (_tr("3D 畫布 %d × %d 像素", "3D buffer %d × %d px") % [scene.x, scene.y])
		var limited: bool = atlas.scene_budget_limited if tutorial_active else world_atlas.scene_budget_limited
		if limited:
			resolution_info.text += "\n" + _tr("超大畫面已限制 3D 畫布以節省顯示記憶體。",
				"Very large display: 3D buffer is capped to limit video memory.")

func _update_time_title() -> void:
	if not is_instance_valid(time_status_label):
		return
	var names := {
		"civilization": _tr("文明紀事", "Living chronicle"),
		"valley": _tr("雙谷糧約", "Two-Valley Compact"),
		"ecology": _tr("生態生活示範", "Ecology & village demo"),
		"residential": _tr("住宅擴建示範", "Village growth demo"),
		"survival": _tr("生存示範", "Survival demo"),
		"tribal": _tr("雙部落示範", "Two-tribe demo"),
		"playable": _tr("首版沙盒", "Playable sandbox"),
	}
	world_title_label.text = _tr("獨立練習世界", "Separate practice world") if tutorial_active else names.get(world_title_code, _tr("目前世界", "Current world"))
	world_title_label.tooltip_text = world_title_label.text
	var state := _tr("暫停中", "Paused") if paused else _tr("執行中", "Running")
	if mode == Mode.EDITOR:
		state = _tr("編輯中 • 模擬暫停", "Editing · paused")
	elif paused and _pause_reason=="wizard_cancel": state=_tr("暫停中 · 已取消開局","Paused · setup cancelled")
	elif paused and _pause_reason=="loaded": state=_tr("暫停中 · 已載入","Paused · save loaded")
	elif paused and _pause_reason=="tick_error": state=_tr("暫停中 · 步進失敗","Paused · tick failed")
	var physical_speed:=_effective_world_speed()
	var speed:=physical_speed*SimulationPacing.DISPLAY_MULTIPLIER
	if not paused:
		state=_tr("執行中","Running")+" · %s× · %s"%[str(speed),_pacing_reason()]
		if _effective_ticks_per_callback<_pacing.batch():
			state+=_tr(" · 調節 %d/%d Tick"," · throttled %d/%d ticks")%[_effective_ticks_per_callback,_pacing.batch()]
	if ui_snapshot.has("tick"):
		state += " · %s" % ui_snapshot.tick
	time_status_label.text = state
	var reason := _pause_reason_text() if paused else ""
	var pace_detail:=_tr("設定：%s · 排程倍率 %s×（目標 %s Tick/s）\n原因：%s","Mode: %s · Scheduled rate %s× (target %s ticks/s)\nReason: %s")%[_tr("AI 自動","AI Auto") if speed_index==SimulationPacing.AUTO else _tr("手動","Manual"),str(speed),str(physical_speed/BASE_SECONDS if _pacing_running() else 0.0),_pacing_reason()]
	time_status_label.tooltip_text = state + "\n" + pace_detail + ("\n" + reason if not reason.is_empty() else "")
	speed_select.tooltip_text=pace_detail
	if paused and mode != Mode.EDITOR and not tutorial_active:
		run_button.tooltip_text=_tr("繼續模擬。","Click to resume simulation.")+ ("\n"+reason if not reason.is_empty() else "")
	else:
		run_button.tooltip_text=_tr("暫停模擬。","Pause simulation.") if not paused else reason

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

func _workspace_icon(key: String, pixels: int) -> TextureRect:
	var icon:=TextureRect.new()
	icon.texture=HudShell.icon_texture(key)
	icon.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size=Vector2(pixels,pixels)
	icon.mouse_filter=Control.MOUSE_FILTER_IGNORE
	return icon

func _build_workspace_stats(parent: VBoxContainer) -> void:
	workspace_kpis.clear()
	var cards:=_row(parent)
	cards.add_theme_constant_override("separation",8)
	for key in ["population","tribes","food"]:
		var card:=PanelContainer.new()
		card.name="WorkspaceStat"+key.capitalize()
		card.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		var style:=HudShell.panel_style("card")
		style.content_margin_left=6
		style.content_margin_right=6
		style.content_margin_top=13
		style.content_margin_bottom=13
		style.set_border_width_all(0)
		card.add_theme_stylebox_override("panel",style)
		cards.add_child(card)
		var contents:=_column(card)
		var label_row:=HBoxContainer.new()
		label_row.alignment=BoxContainer.ALIGNMENT_CENTER
		label_row.add_theme_constant_override("separation",3)
		contents.add_child(label_row)
		var stat_icon:=_workspace_icon({"population":"residents","tribes":"tribes","food":"grain"}[key],18)
		label_row.add_child(stat_icon)
		var caption:=_label({"population":_tr("人口","People"),"tribes":_tr("部落","Tribes"),"food":_tr("庫存糧","Food")}[key],13,MUTED)
		caption.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
		caption.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
		caption.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		label_row.add_child(caption)
		var value:=_label("—",34,CREAM)
		value.name={"population":"WorkspacePopulation","tribes":"WorkspaceTribes","food":"WorkspaceFood"}[key]
		value.theme_type_variation="HudHeading"
		value.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
		value.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
		contents.add_child(value)
		workspace_kpis[key]=value
	var card:=PanelContainer.new()
	card.name="WorkspaceTribeCard"
	var style:=HudShell.panel_style("card")
	style.set_border_width_all(0)
	card.add_theme_stylebox_override("panel",style)
	parent.add_child(card)
	workspace_tribe_card=card
	var body:=_column(card)
	var tribe_header:=_row(body)
	tribe_header.add_child(_workspace_icon("tribes",25))
	var tribe_title:=_label(_tr("部落概況","Tribe overview"),19)
	tribe_title.theme_type_variation="HudHeading"
	tribe_header.add_child(tribe_title)
	workspace_tribes=_panel_hint(body,"")
	workspace_tribes.name="WorkspaceTribeSummary"


func _refresh_workspace_stats() -> void:
	if workspace_kpis.is_empty() or ui_snapshot.is_empty(): return
	var tribes: Array=ui_snapshot.get("tribes",[])
	var food:=0
	var entries:=PackedStringArray()
	for tribe: Dictionary in tribes:
		var amount:=int(tribe.get("economy",{}).get("stock",{}).get("food",0))
		food+=amount
		if entries.size()<6:
			var id:=int(tribe.get("id",0))
			var name_text:=(_tr("西谷","West") if id==1 else _tr("東谷","East")) if ui_snapshot.get("valley") is Dictionary and id in [1,2] else _tr("部落 #%d","Tribe #%d") % id
			entries.append(_tr("%s  ·  %d 人  ·  糧 %d","%s  ·  %d people  ·  food %d") % [name_text,int(tribe.get("members",0)),amount])
	if tribes.size()>entries.size(): entries.append(_tr("另有 %d 部落","%d more tribes") % (tribes.size()-entries.size()))
	if entries.is_empty(): entries.append(_tr("目前沒有部落。","No tribes yet."))
	var values:Dictionary={"population":ui_snapshot.get("residents",[]).size(),"tribes":tribes.size(),"food":food}
	if is_instance_valid(_workspace_focus_metrics):
		var compact_text:=_tr("人口\n%d\n部落\n%d\n庫存糧\n%d","People\n%d\nTribes\n%d\nFood\n%d") % [values.population,values.tribes,values.food]
		if _workspace_focus_metrics.text!=compact_text: _workspace_focus_metrics.text=compact_text
		_workspace_focus_metrics.tooltip_text=compact_text

	for key in workspace_kpis:
		var label:Label=workspace_kpis[key]
		var next:=str(values[key])
		if label.text!=next: label.text=next
		label.tooltip_text=next
	var text_value:="\n".join(entries)
	if is_instance_valid(workspace_tribes) and workspace_tribes.text!=text_value: workspace_tribes.text=text_value


func _setup_workspace_observation() -> void:
	var ai_card:=PanelContainer.new()
	ai_card.name="WorkspaceAIOverview"
	ai_card.size_flags_vertical=Control.SIZE_EXPAND_FILL
	ai_card.add_theme_stylebox_override("panel",HudShell.panel_style())
	var sc:=ScrollContainer.new()
	sc.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	sc.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO
	sc.size_flags_vertical=Control.SIZE_EXPAND_FILL
	sc.follow_focus=true
	ai_card.add_child(sc)
	var column:=_column(sc)
	column.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	var top:=_row(column)
	var heading:=_label(_tr("AI 運行狀態","AI activity"),19,MINT)
	heading.name="WorkspaceAIHeading"
	heading.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	top.add_child(heading)
	var close:=_button("×",func(): observation_layout.set_ai(false),"ObservationAIClose")
	top.add_child(close)
	_workspace_ai_summary=_panel_hint(column,"")
	_workspace_ai_summary.name="WorkspaceAIStatus"
	_workspace_ai_transcript=_button(_tr("開啟 AI 對話監控台","Open AI conversation monitor"),func(): ai_transcript_window.toggle(),"ObservationAITranscript")
	column.add_child(_workspace_ai_transcript)
	observation_layout.attach_ai(ai_card,_choose_observation_tab)


func _localize_workspace_ai() -> void:
	if not is_instance_valid(_workspace_ai_transcript): return
	_workspace_ai_transcript.text=_tr("開啟 AI 對話監控台","Open AI conversation monitor")
	var title:=observation_layout.ai_panel.find_child("WorkspaceAIHeading",true,false) as Label
	if title!=null: title.text=_tr("AI 運行狀態","AI activity")


func _refresh_workspace_ai(state: Dictionary) -> void:
	if not is_instance_valid(_workspace_ai_summary): return
	var external:=0
	var busy:=0
	var paused_count:=0
	for agent:Dictionary in state.get("agents",[]):
		if agent.get("external",false): external+=1
		if agent.get("pending",false) or agent.get("in_flight",false): busy+=1
		if agent.get("paused",false): paused_count+=1
	var message_text:=_tr("唯讀 · 實際工作階段\n\n連線 %d\n外部代理 %d\n等候／執行中 %d\n暫停 %d\n有限請求 %d／%d","Read only · current session\n\nConnections %d\nExternal agents %d\nPending / running %d\nPaused %d\nLimited requests %d / %d") % [state.get("profiles",[]).size(),external,busy,paused_count,int(state.get("limited_attempts",0)),int(state.get("attempt_limit",100))]
	var perf:Dictionary=state.get("performance",{})
	if not perf.is_empty():
		var names: Array[String]=[_tr("低配","Low"),_tr("平衡","Balanced"),_tr("高效能","High performance")]
		var index:=clampi(int(perf.get("index",1)),0,2)
		message_text+=_tr("\n\nAI 效能：%s\n保留中工作者 %d／%d","\n\nAI performance: %s\nReserved workers %d / %d") % [names[index],int(perf.get("physical_workers",0)),int(perf.get("max_in_flight",2))]
		if perf.get("draining",false): message_text+=_tr("\n等待原有請求完成，不再增加請求。","\nDraining prior requests; no additional requests.")
	if _workspace_ai_summary.text!=message_text: _workspace_ai_summary.text=message_text
	if is_instance_valid(ai_transcript_window): _workspace_ai_transcript.disabled=not ai_transcript_window.can_open() and not ai_transcript_window.visible


func _choose_observation_tab(key: String) -> void:
	if tutorial_active or (is_instance_valid(control_window) and control_window.detached) or (is_instance_valid(settings_center) and settings_center.visible) or (is_instance_valid(ai_world_wizard) and ai_world_wizard.visible): return
	match key:
		"journal":
			if not valley_journal.eligible(): return
			observation_layout.set_ai(false)
			chronicle_panel.hide()
			if not valley_journal.visible: valley_journal.toggle()
		"chronicle":
			observation_layout.set_ai(false)
			if not chronicle_panel.visible: chronicle_panel.toggle()
		"ai":
			# Preserve the native journal data and selection. No world decision.
			observation_layout.set_ai(true)
			chronicle_panel.hide()
			_refresh_workspace_ai(_read_ai_status())
	_sync_observation_layout()


func _build_sidebar() -> void:
	_clear_children(sidebar)
	_build_fixed_toolbar()
	hud_sections.clear()
	for key in HUD_KEYS:
		var pane := _column(sidebar)
		pane.name = "HudPane_" + key
		hud_sections[key] = pane

	_tutorial_notice.text = _tr("目前在獨立練習世界。練習不會動到正式存檔。依照上方指示操作；隨時可離開。",
		"You are in a separate practice world. Practice never touches game saves. Follow the guide above, or leave any time.")
	hud_title.text = _tr("控制面板", "Control panel")
	hud_title.tooltip_text=hud_title.text
	var observe_pane: VBoxContainer = hud_sections.observe
	_build_workspace_stats(observe_pane)
	state_label = _label("", 13, MUTED)
	state_label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	observe_pane.add_child(state_label)
	# The clock owns the simulation tick; don't print it a second time.
	state_label.hide()
	_workspace_next_action=_panel_hint(observe_pane, "")
	_workspace_next_action.name="WorkspaceNextAction"


	var residents_pane: VBoxContainer = hud_sections.residents
	_panel_heading(residents_pane, _tr("居民操作", "Resident actions"))
	god_panel = _row(residents_pane)
	god_panel.name = "GodActions"
	species_select = _options(god_panel, SPECIES_ZH if chinese else SPECIES, "Species")
	god_panel.add_child(_button(_tr("新增居民", "Spawn"), _spawn, "Spawn"))
	var follow_card:=PanelContainer.new()
	follow_card.name="WorkspaceFollowCard"
	follow_card.add_theme_stylebox_override("panel",HudShell.panel_style("card"))
	residents_pane.add_child(follow_card)
	# The original resident controls remain the reparentable unit shared by
	# observation and residents; use the card itself as the reparentable host.
	resident_controls = _column(follow_card)
	_panel_heading(resident_controls, _tr("居民追蹤", "Follow resident"))
	resident_select = _options(resident_controls, [_tr("不追蹤", "No follow")], "Follow")
	resident_select.allow_reselect = true # Select the same resident again to resume camera tracking.
	resident_select.item_selected.connect(_follow_choice)
	resident_details = _panel_hint(resident_controls, "")
	guard_button = CheckButton.new()
	guard_button.name = "GuardDuty"
	guard_button.text = _tr("將追蹤居民設為守衛", "Assign followed resident as guard")
	guard_button.toggled.connect(_set_guard)
	resident_controls.add_child(guard_button)
	resident_ids.clear()

	var map_pane: VBoxContainer = hud_sections.map
	_panel_heading(map_pane, _tr("視角與地形", "View and terrain"))
	editor_notice = _panel_hint(map_pane, _tr("切換到地圖編輯模式，即可使用地形工具。", "Switch to Map Editor to use terrain tools."))
	editor_panel = VBoxContainer.new()
	map_pane.add_child(editor_panel)
	_panel_heading(editor_panel, _tr("地形工具", "Terrain tools"))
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
	var actions := _column(editor_panel)
	apply_button = _button(_tr("套用至選取區", "Apply to selection"), _apply_selection, "ApplySelection")
	actions.add_child(apply_button)
	actions.add_child(_button(_tr("清除選取", "Clear selection"), _clear_selection, "ClearSelection"))
	var history := _equal_row(editor_panel)
	history.add_child(_button(_tr("復原", "Undo"), _undo, "Undo"))
	history.add_child(_button(_tr("重做", "Redo"), _redo, "Redo"))
	var nav := _row(map_pane)
	camera_nav = nav
	for pair in [["←", Vector2i.LEFT,"PanLeft"], ["↑", Vector2i.UP,"PanUp"], ["↓", Vector2i.DOWN,"PanDown"], ["→", Vector2i.RIGHT,"PanRight"]]:
		nav.add_child(_button(pair[0], _pan.bind(pair[1]),pair[2]))
	var lens := _row(map_pane)
	camera_lens = lens
	lens.add_child(_button(_tr("轉向", "Rotate"), _rotate, "Rotate"))
	lens.add_child(_button("−", _detail_zoom.bind(2.0),"ZoomOut"))
	lens.add_child(_button("+", _detail_zoom.bind(-2.0),"ZoomIn"))
	var grid := CheckButton.new()
	grid.name = "Grid"
	grid.text = _tr("格線", "Grid")
	grid.button_pressed = world_atlas.show_grid
	grid.toggled.connect(func(show_lines: bool) -> void:
		world_atlas.show_grid = show_lines
		if world_atlas.visible:
			world_atlas.redraw_overlay())
	lens.add_child(grid)


	var build_pane: VBoxContainer = hud_sections.build
	_panel_heading(build_pane, _tr("建造與占地", "Build and footprint"))
	_panel_hint(build_pane, _tr("在上帝模式選部落、建築與地圖位置，再確認施工。", "In God mode choose a tribe, a building and a tile, then confirm construction."))

	var tribe_pane: VBoxContainer = hud_sections.tribes
	tribe_tabs = {}
	tribe_buttons = {}
	_add_drawer_tabs(tribe_pane, tribe_tabs, tribe_buttons,
		[["economy", "TribeEconomy", _tr("經濟", "Economy")], ["diplomacy", "TribeDiplomacy", _tr("外交", "Diplomacy")]],
		_show_tribe_tab)
	tribes_panel = TribePanel.new()
	tribes_panel.name = "TribesPanel"
	tribe_tabs.economy.add_child(tribes_panel)
	tribes_panel.setup(self)
	campaign_panel = CampaignPanel.new()
	campaign_panel.name = "CampaignPanel"
	tribe_tabs.diplomacy.add_child(campaign_panel)
	campaign_panel.setup(self)

	var more_pane: VBoxContainer = hud_sections.more
	more_tabs = {}
	more_buttons = {}
	_add_drawer_tabs(more_pane, more_tabs, more_buttons,
		[["world", "MoreWorld", _tr("世界", "World")], ["save", "MoreSave", _tr("存檔", "Saves")],
		["ai", "MoreAI", "AI"], ["help", "MoreHelp", _tr("教學", "Tutorial")]], _on_more_tab)
	var world_pane: VBoxContainer = more_tabs.world
	_panel_heading(world_pane, _tr("世界與示範", "World and demos"))
	var seed_row := _row(world_pane)
	seed_row.add_child(_label(_tr("種子", "Seed"), 14, MUTED))
	seed_input = LineEdit.new()
	seed_input.name = "Seed"
	seed_input.max_length = 19
	seed_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	seed_row.add_child(seed_input)
	var size_row := _row(world_pane)
	width_input = _number(size_row, _tr("寬度", "Width"), 1, 4096, 512, "WorldWidth")
	height_input = _number(size_row, _tr("高度", "Height"), 1, 4096, 512, "WorldHeight")
	new_ecology_toggle = CheckButton.new()
	new_ecology_toggle.name = "NewWorldEcology"
	new_ecology_toggle.text = _tr("新世界生成自然資源", "Generate wild resources in new worlds")
	new_ecology_toggle.button_pressed = prefer_new_ecology
	new_ecology_toggle.toggled.connect(func(value: bool) -> void: prefer_new_ecology = value)
	world_pane.add_child(new_ecology_toggle)
	generate_button = _button(_tr("依種子建立新世界", "Generate new world"), _reset, "Generate")
	generate_button.disabled = mode == Mode.OBSERVER
	world_pane.add_child(generate_button)
	activate_ecology_button = _button(_tr("啟用此世界的自然生態", "Enable wild resources in this world"), _enable_ecology, "ActivateEcology")
	activate_ecology_button.tooltip_text = _tr("不會移動建築、替換已配置的資源或寫入存檔。", "Does not move buildings, replace existing stockpiles, or write your save.")
	activate_ecology_button.hide()
	world_pane.add_child(activate_ecology_button)
	ecology_demo_button = _button(_tr("開啟生態生活示範", "Load ecology and village demo"), _start_ecology_demo, "EcologyDemo")
	ecology_demo_button.tooltip_text = _tr("建立獨立示範世界，離開目前未儲存的世界；不覆寫任何存檔。", "Starts a separate demo, leaving the current unsaved world. No saved game is overwritten.")
	world_pane.add_child(ecology_demo_button)
	residential_demo_button = _button(_tr("開啟住宅擴建示範", "Load village growth demo"), _start_residential_demo, "ResidentialDemo")
	residential_demo_button.tooltip_text = _tr("從一個備有材料的營地開始，沒有預蓋住宅。會離開目前未存檔世界，示範不會自動覆寫存檔。", "Starts from a camp with supplies, but no houses. Leaves the unsaved world; the demo will not overwrite saves automatically.")
	world_pane.add_child(residential_demo_button)
	survival_demo_button = _button(_tr("開啟生存示範", "Load survival demo"), _start_demo, "SurvivalDemo")
	survival_demo_button.tooltip_text = _tr("建立有居民和有限資源的新世界，不覆寫存檔。", "Create a new world with residents and finite resources, without overwriting saves.")
	world_pane.add_child(survival_demo_button)

	world_pane.add_child(_button(_tr("開啟文明紀事", "Open living chronicle"), func():
		if is_instance_valid(settings_center) and settings_center.visible: settings_center.close()
		chronicle_panel.open_setup(), "CivilizationSetup"))
	valley_panel = ValleyPanel.new()
	observe_pane.add_child(valley_panel)
	valley_panel.setup(self, world_pane)
	tribes_panel.demo.reparent(world_pane, false)
	campaign_panel.scenario.reparent(world_pane, false)
	var save_pane: VBoxContainer = more_tabs.save
	_panel_heading(save_pane, _tr("繼續上次世界", "Continue last world"))
	_save_slot_summary=_panel_hint(save_pane,_tr("開啟此頁時顯示實際存檔。","Actual saves appear when opening this page."))
	_save_slot_summary.name="SaveSlotSummary"
	_restore_latest_save_button=_button(_tr("讀取最新存檔","Load latest save"),_request_latest_save,"RestoreLatestSave")
	HudShell.style_button(_restore_latest_save_button,"primary")
	_restore_latest_save_button.disabled=true
	save_pane.add_child(_restore_latest_save_button)
	_panel_heading(save_pane, _tr("手動與自動存檔", "Manual and automatic saves"))
	var slots := _equal_row(save_pane)
	slots.add_child(_button(_tr("儲存", "Save"), _save, "Save"))
	slots.add_child(_button(_tr("讀取", "Load"), _load_save.bind(false), "Load"))
	save_pane.add_child(_button(_tr("上一份存檔", "Previous save"), _load_save.bind(true), "Previous"))
	var auto := CheckButton.new()
	auto.name = "AutosaveEnabled"
	auto.text = _tr("自動存檔（獨立欄位）", "Autosave (separate slot)")
	auto.button_pressed = auto_enabled
	auto.toggled.connect(func(value: bool) -> void:
		auto_enabled = value
		_reset_autosave_clock())
	save_pane.add_child(auto)
	var autoslots := _column(save_pane)
	autoslots.add_child(_button(_tr("讀取自動存檔", "Load autosave"), _load_auto.bind(false), "AutoLoad"))
	autoslots.add_child(_button(_tr("上一份自動檔", "Previous auto"), _load_auto.bind(true), "AutoPrevious"))
	auto_note = _label(_autosave_status(), 12, MUTED)
	auto_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	save_pane.add_child(auto_note)

	var help_pane: VBoxContainer = more_tabs.help
	_panel_heading(help_pane, _tr("第一次玩", "First steps"))
	_panel_hint(help_pane, _tr("到獨立地圖練習，不會改動目前世界或存檔。", "Practice in a separate map without changing your world or saves."))
	var beginner := _button(_tr("開始新手教學", "Start beginner tutorial"), _open_tutorial, "BeginnerTutorial")
	beginner.custom_minimum_size.y = 40
	HudShell.style_button(beginner, "primary")
	help_pane.add_child(beginner)
	ai_panel = AIPanel.new()
	ai_panel.name = "AIPanel"
	more_tabs.ai.add_child(ai_panel)
	ai_panel.setup(self)

	var settings_root: VBoxContainer = hud_sections.settings
	settings_general = _column(settings_root)
	_panel_heading(settings_general, _tr("語言", "Language"))
	_panel_hint(settings_general, _tr("切換繁體中文與英文，不影響世界或已儲存的模型。", "Switch Traditional Chinese and English without changing your world or saved models."))
	settings_general.add_child(_button(_tr("切換到 English", "切換到繁體中文"), _toggle_language, "Language"))
	settings_display = _column(settings_root)
	var settings: VBoxContainer = settings_display
	_panel_heading(settings, _tr("介面字級", "Interface text size"))
	hud_text_size_select = _options(settings, [_tr("自動", "Auto"), _tr("精簡", "Compact"), _tr("標準", "Standard")], "HudTextSize")
	hud_text_size_select.item_selected.connect(func(index: int) -> void:
		if index >= 0 and index < HUD_TEXT_POLICIES.size():
			_set_hud_text_size_policy(HUD_TEXT_POLICIES[index]))
	hud_text_size_note = _panel_hint(settings, "")
	hud_text_size_note.name = "HudTextSizeStatus"
	var text_size := CheckButton.new()
	text_size.name = "HudLargeText"
	text_size.text = _tr("放大介面文字", "Larger UI text")
	text_size.button_pressed = hud_large_text
	text_size.toggled.connect(_set_hud_text_size)
	settings.add_child(text_size)
	_panel_heading(settings,_tr("介面字體","Interface font"))
	hud_font_family_select=_options(settings,[],"HudFontFamily")
	hud_font_family_select.add_item(_tr("系統預設（繁中優先）","System default (Traditional Chinese first)"))
	hud_font_family_select.set_item_metadata(0,"")
	for family in HudShell.font_families():
		hud_font_family_select.add_item(family)
		hud_font_family_select.set_item_metadata(hud_font_family_select.item_count-1,family)
	hud_font_family_select.item_selected.connect(func(index: int): _set_hud_font_family(str(hud_font_family_select.get_item_metadata(index))))
	_panel_heading(settings,_tr("自訂基準字級","Custom base text size"))
	hud_font_size_select=_options(settings,[],"HudFontSize")
	hud_font_size_select.add_item(_tr("依上方字級模式","Use text-size preset above"))
	hud_font_size_select.set_item_metadata(0,0)
	for font_size in range(HUD_FONT_MIN,HUD_FONT_MAX+1):
		hud_font_size_select.add_item("%d px" % font_size)
		hud_font_size_select.set_item_metadata(hud_font_size_select.item_count-1,font_size)
	hud_font_size_select.item_selected.connect(func(index: int): _set_hud_font_size(int(hud_font_size_select.get_item_metadata(index))))
	hud_font_preview=_panel_hint(settings,_tr("字體預覽：繁體中文 · GenesisMap 0123456789","Font preview: GenesisMap · 繁體中文 0123456789"))
	hud_font_preview.name="HudFontPreview"
	settings.add_child(_button(_tr("恢復預設字體與字級","Reset font and text size"),_reset_hud_typography,"HudFontReset"))
	settings.add_child(HSeparator.new())
	_panel_heading(settings, _tr("畫面解析度", "Display resolution"))
	resolution_select = _options(settings, [], "DisplayResolution")
	resolution_select.item_selected.connect(_set_display_resolution)
	resolution_info = _panel_hint(settings, "")
	resolution_info.name = "DisplayResolutionStatus"
	settings.add_child(_button(_tr("恢復自動畫面", "Restore automatic display"),
		_restore_display_resolution, "DisplayResolutionReset"))
	_panel_hint(settings, _tr("字級與解析度各自調整，不會更動遊戲存檔。",
		"Text size and resolution are independent of your saved game."))
	settings_advanced = _column(settings_root)
	_panel_heading(settings_advanced,_tr("本機 AI 查修","Local AI debugging"))
	debug_mcp.mount(settings_advanced)
	_apply_hud_text_size()
	_sync_resolution_ui()
	_show_more_tab(active_more)
	_show_tribe_tab(active_tribe)
	_show_hud_section(active_section)
	_sync_map_presentation()
	_set_tutorial_sidebar()
	_update_mode_controls()
	_update_tool(tool_select.selected)

func _add_drawer_tabs(parent: Container, panes: Dictionary, buttons: Dictionary,
		definitions: Array, show_tab: Callable) -> void:
	var row := _equal_row(parent)
	for definition: Array in definitions:
		var key: String = definition[0]
		var tab := _button(definition[2], show_tab.bind(key), definition[1])
		tab.clip_text = true
		tab.custom_minimum_size.x = 34
		buttons[key] = tab
		row.add_child(tab)
	for definition: Array in definitions:
		var pane := _column(parent)
		panes[definition[0]] = pane

func _select_drawer(panes: Dictionary, buttons: Dictionary, key: String) -> void:
	for name: String in panes:
		panes[name].visible = name == key
		HudShell.style_button(buttons[name], "selected" if name == key else "plain")
		buttons[name].set_pressed_no_signal(name == key)

func _on_more_tab(key: String) -> void:
	if is_instance_valid(settings_center):
		if settings_center.visible:
			settings_center.select_page(key)
		else:
			settings_center.open(key, active_section if active_section != "more" else "")
	else:
		_show_more_tab(key)

func _show_more_tab(key: String) -> void:
	if is_instance_valid(settings_center) and settings_center.visible:
		settings_center.select_page(key)
		return
	if not more_tabs.has(key):
		return
	active_more = key
	_select_drawer(more_tabs, more_buttons, key)
	hud_scroll.scroll_horizontal = 0
	hud_scroll.scroll_vertical = 0

func _show_tribe_tab(key: String) -> void:
	if not tribe_tabs.has(key):
		return
	active_tribe = key
	_select_drawer(tribe_tabs, tribe_buttons, key)
	hud_scroll.scroll_horizontal = 0
	hud_scroll.scroll_vertical = 0

func _apply_workspace_preset(key: String) -> void:
	# A layout choice changes only navigation and pane geometry, never gameplay
	# mode, simulation, active model, camera, or the existing right page.
	if tutorial_active or (is_instance_valid(settings_center) and settings_center.visible) or (is_instance_valid(ai_world_wizard) and ai_world_wizard.visible): return
	# Record the selected layout while undocked too; the secondary window
	# retains its full controls and the primary restores the preset on dock.
	_workspace_focus=key in ["map","observe"]
	if hud_collapsed: _set_hud_collapsed(false,false)
	if not _workspace_focus and active_section.is_empty(): _show_hud_section("observe")
	_sync_sidebar()

func _on_hud_navigation(key: String) -> void:
	if _workspace_focus and key not in ["settings","more"]:
		_workspace_focus=false
		_show_hud_section(key)
		_save_hud_preferences()
		return
	if is_instance_valid(settings_center) and key in ["settings","more"]:
		if settings_center.visible:
			if key == "settings": settings_center.close()
			else: settings_center.select_page(active_more)
		else:
			settings_center.open("display" if key=="settings" else active_more,active_section)
		return
	_show_hud_section("" if active_section == key else key)

func _show_hud_section(key: String) -> void:
	if is_instance_valid(settings_center) and settings_center.visible and not settings_center.switching:
		settings_center.close(false)
	if not key.is_empty() and not hud_sections.has(key):
		return
	if not is_instance_valid(resident_controls):
		return
	active_section = key
	hud_navigation.set_active(key)
	hud_expand.refresh(key, chinese, hud_large_text, _hud_text_scale())
	HudShell.style_button(hud_settings, "selected" if key == "settings" else "plain")
	for name: String in hud_sections:
		hud_sections[name].visible = name == key
	var resident_home: VBoxContainer = hud_sections.observe if key == "observe" else hud_sections.residents
	var follow_host:=resident_controls.get_parent()
	if follow_host is PanelContainer and follow_host.name=="WorkspaceFollowCard":
		if follow_host.get_parent()!=resident_home: follow_host.reparent(resident_home,false)
	elif resident_controls.get_parent()!=resident_home:
		resident_controls.reparent(resident_home,false)
	var tribe_home: VBoxContainer = hud_sections.build if key == "build" else tribe_tabs.economy
	if tribes_panel.get_parent() != tribe_home:
		tribes_panel.reparent(tribe_home, false)
	tribes_panel.set_build_panel(key == "build")
	hud_scroll.scroll_horizontal = 0
	hud_scroll.scroll_vertical = 0
	_sync_welcome_dock()

func _sync_welcome_dock() -> void:
	# The optional first-start welcome sits by the categories, never over the
	# map or in a row that takes height from it. Only actual practice needs a
	# wide instructional header next to the independent practice viewport.
	if tutorial_panel == null:
		return
	_sync_sidebar()

func _sync_sidebar() -> void:
	if not is_instance_valid(hud_expand) or not is_instance_valid(tutorial_panel):
		return
	var welcome := tutorial_panel.visible and not tutorial_active and tutorial_panel.get_parent() == welcome_host
	# Tutorial and first-run instructions are never hidden by a rail preference.
	var detached := is_instance_valid(control_window) and control_window.detached
	var narrow := hud_collapsed and not tutorial_active and not welcome and not detached
	hud_navigation.set_detached_layout(detached)
	var desktop_allocation:=not detached and get_window().size.x>=1050
	var rail_mode:=not narrow and desktop_allocation and not tutorial_active and not welcome
	var focused_rail:=_workspace_focus and rail_mode
	hud_content_stack.visible=not focused_rail
	if is_instance_valid(_workspace_focus_metrics):
		_workspace_focus_metrics.visible=focused_rail
		if focused_rail and _workspace_focus_metrics.get_index()!=hud_navigation.get_child_count()-1:
			hud_navigation.move_child(_workspace_focus_metrics,hud_navigation.get_child_count()-1)
	var rail_width:=96.0 if not chinese or hud_large_text else 82.0
	hud_navigation.set_rail_layout(rail_mode)
	var nav_home: Control=hud_left_group if rail_mode else hud_content_stack
	if hud_navigation_host.get_parent()!=nav_home:
		hud_navigation_host.reparent(nav_home,false)
		nav_home.move_child(hud_navigation_host,0 if rail_mode else welcome_host.get_index()+1)
	hud_navigation_host.custom_minimum_size.x=rail_width if rail_mode else 0
	hud_navigation_host.size_flags_horizontal=Control.SIZE_FILL if rail_mode else Control.SIZE_EXPAND_FILL
	hud_navigation_host.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED if rail_mode else ScrollContainer.SCROLL_MODE_AUTO
	var pane_min:=290.0 if hud_large_text else 272.0
	observation_layout.set_left_state(narrow or focused_rail,detached,pane_min+rail_width if desktop_allocation else pane_min,110.0 if hud_large_text or not chinese else 92.0,desktop_allocation)
	var section:=active_section if HudShell.NAV.has(active_section) else "observe"
	hud_title.text=(_tr("世界觀察","World observation") if section=="observe" else str(HudShell.NAV[section][0 if chinese else 2])) if rail_mode else _tr("控制面板","Control panel")
	hud_title.tooltip_text=hud_title.text
	_workspace_heading_icon.visible=rail_mode
	_workspace_heading_icon.texture=HudShell.icon_texture("stats" if section=="observe" else section)
	hud_heading.visible = not narrow and not focused_rail
	hud_collapse.visible = not narrow and not focused_rail and not tutorial_active and not welcome and not detached
	hud_expand.visible = narrow
	hud_navigation.visible = not narrow and not tutorial_active
	hud_navigation_host.visible = hud_navigation.visible
	welcome_host.visible = welcome
	hud_scroll.visible = not narrow and not focused_rail and not tutorial_active and not welcome and not active_section.is_empty()

func _set_hud_collapsed(value: bool, transfer_focus := true) -> void:
	if hud_collapsed == value: return
	if value: _workspace_focus=false
	if value and transfer_focus:
		_sidebar_scroll = Vector2i(hud_scroll.scroll_horizontal, hud_scroll.scroll_vertical)
		# The collapse Button already owns focus at pressed time. Keep the
		# most recent real page control, tracked on focus change.
		_track_sidebar_focus(get_viewport().gui_get_focus_owner())
	hud_collapsed = value
	_sidebar_revision += 1
	_sync_sidebar()
	hud_expand.refresh(active_section, chinese, hud_large_text, _hud_text_scale())
	if not transfer_focus: return
	if value and hud_expand.visible:
		hud_expand.grab_focus()
	elif not value:
		_restore_sidebar.call_deferred(_sidebar_revision)

func _track_sidebar_focus(focused: Control) -> void:
	if is_instance_valid(focused) and is_instance_valid(hud_panel) and hud_panel.is_ancestor_of(focused) and focused != hud_expand and focused != hud_collapse and focused.is_visible_in_tree():
		_sidebar_focus = weakref(focused)

func _restore_sidebar(revision: int) -> void:
	await get_tree().process_frame
	if revision != _sidebar_revision or hud_collapsed: return
	if is_instance_valid(settings_center) and settings_center.visible: return
	hud_scroll.scroll_horizontal = _sidebar_scroll.x
	hud_scroll.scroll_vertical = _sidebar_scroll.y
	var prior = _sidebar_focus.get_ref() if _sidebar_focus != null else null
	_sidebar_focus = null
	if is_instance_valid(prior) and prior.is_visible_in_tree() and prior.focus_mode != Control.FOCUS_NONE:
		prior.grab_focus()
	else:
		var key := active_section if HudShell.NAV.has(active_section) else "observe"
		var nav: Button = hud_navigation.category_buttons[key]
		if nav.is_visible_in_tree(): nav.grab_focus()

func _on_valley_journal_enter() -> void:
	# Only the actual new-valley transition chooses the initial rail layout.
	# Polling, editing data and switching pages never alter it.
	if get_window().size.x<1050: _set_hud_collapsed(true,false)
	observation_layout.reset_fraction()

func _sync_observation_layout() -> void:
	if not is_instance_valid(observation_layout) or not is_instance_valid(valley_journal): return
	var chapter_open := is_instance_valid(chronicle_panel) and chronicle_panel.visible
	journal_map_toggle.visible = valley_journal.eligible() and not tutorial_active
	var detached := is_instance_valid(control_window) and control_window.detached
	journal_map_toggle.disabled = chapter_open and not detached
	if tutorial_active: observation_layout.set_ai(false)
	observation_layout.set_chronicle(chapter_open and not detached)
	observation_layout.set_journal(valley_journal.visible and not chapter_open and not tutorial_active and not detached, valley_journal.wide if not detached else false)
	observation_layout.set_journal_available(valley_journal.eligible() and not tutorial_active)
	if detached: control_window.content_changed()
	_sync_valley_summary_dedup()

func _sync_valley_summary_dedup() -> void:
	if is_instance_valid(valley_panel) and is_instance_valid(valley_panel.story) and is_instance_valid(valley_journal):
		# Only hide duplicate data if its replacement is actually on screen,
		# including the active tab of a compact detached window.
		valley_panel.story.visible=not valley_journal.is_visible_in_tree()

func _toggle_chronicle() -> void:
	if is_instance_valid(control_window) and control_window.detached:
		control_window.select_page("chronicle")
		control_window.grab_focus()
	else:
		if observation_layout.ai_open: _choose_observation_tab("chronicle")
		else: chronicle_panel.toggle()

func _toggle_journal() -> void:
	if is_instance_valid(control_window) and control_window.detached:
		control_window.select_page("journal")
		control_window.grab_focus()
	else:
		if observation_layout.ai_open: _choose_observation_tab("journal")
		else: valley_journal.toggle()

func _toggle_workspace_tools() -> void:
	if not is_instance_valid(_workspace_auxiliary) or tutorial_active: return
	if is_instance_valid(ai_transcript_window) and ai_transcript_window._has_modal(): return
	_workspace_auxiliary.visible=not _workspace_auxiliary.visible
	_sync_workspace_tools_caption()
	if not _workspace_auxiliary.visible and is_instance_valid(_workspace_tools_toggle): _workspace_tools_toggle.grab_focus()

func _sync_workspace_tools_caption() -> void:
	if not is_instance_valid(_workspace_tools_toggle) or not is_instance_valid(_workspace_auxiliary): return
	_workspace_tools_toggle.text=_tr("視窗工具 ▴","Window tools ▴") if _workspace_auxiliary.visible else _tr("視窗工具 ▾","Window tools ▾")
	_workspace_tools_toggle.tooltip_text=_tr("展開或收合雙視窗與唯讀 AI 對話監控。","Show or hide independent controls and read-only AI dialogue.")
	HudShell.style_button(_workspace_tools_toggle,"selected" if _workspace_auxiliary.visible else "subtle")

func _sync_control_window_toggle() -> void:
	if not is_instance_valid(control_window_toggle) or not is_instance_valid(control_window): return
	control_window_toggle.text = _tr("停駐", "Dock") if control_window.detached else _tr("雙視窗", "2 windows")
	control_window_toggle.disabled = not control_window.detached and not control_window.can_detach()
	control_window_toggle.tooltip_text = _tr("關閉副窗並復原三欄", "Dock the control window") if control_window.detached else (_tr("以獨立原生視窗顯示控制與手札", "Open independent controls and journal") if control_window.supported else _tr("此環境不支援獨立窗；保留三欄", "Native secondary window unavailable; use split layout"))

func _sync_ai_transcript_toggle() -> void:
	if not is_instance_valid(ai_transcript_toggle) or not is_instance_valid(ai_transcript_window): return
	ai_transcript_toggle.text = _tr("AI 對話", "AI dialogue")
	ai_transcript_toggle.disabled = not ai_transcript_window.can_open() and not ai_transcript_window.visible
	ai_transcript_toggle.tooltip_text = _tr("獨立唯讀對話監控台", "Independent read-only conversation monitor") if ai_transcript_window.supported else _tr("此環境不支援獨立窗", "Native secondary window unavailable")

func _toggle_language() -> void:
	_close_tile_context()
	var reopen := is_instance_valid(settings_center) and settings_center.visible
	var old_page: String = settings_center.page if reopen else "general"
	var old_section: String = settings_center.previous_section if reopen else active_section
	var draft: Array = [ai_panel.profile_id.text,ai_panel.endpoint.text,ai_panel.model.text,ai_panel.requires_key.button_pressed]
	var had_key := not ai_panel.credential.text.is_empty()
	var had_transport_draft := ai_panel.tailnet_http.button_pressed or ai_panel.llama_cpp_compatibility.button_pressed
	if reopen: settings_center.close(false)
	var settings := [tool_select.selected, terrain_select.selected, resource_select.selected,
		species_select.selected, radius_input.value, elevation_input.value, amount_input.value,
		density_input.value, seed_input.text, width_input.value, height_input.value]
	chinese = not chinese
	if is_instance_valid(ai_transcript_window): ai_transcript_window.localize()
	_sync_ai_transcript_toggle()
	if is_instance_valid(_continue_last_world):
		_continue_last_world.text=_tr("存檔／繼續","Saves / continue")
		_continue_last_world.tooltip_text=_tr("查看手動及自動存檔，再確認要讀取哪一份。","Review manual and automatic saves before confirming a load.")
	if is_instance_valid(_event_return_button):
		_event_return_button.text=_tr("返回原處","Return to view")
		_event_return_button.tooltip_text=_tr("回到事件定位前的相機、選取與觀察頁面。","Restore camera, selection and observation page before locating the event.")
		fit_detail_button.text=_tr("顯示全圖","Show full map")
		_sync_event_return_slot()
	message = ""
	_build_sidebar()
	ai_panel.profile_id.text=draft[0]
	ai_panel.endpoint.text=draft[1]
	ai_panel.model.text=draft[2]
	ai_panel.requires_key.button_pressed=draft[3]
	if had_key: message=_tr("語言切換清除未儲存金鑰；請重新輸入。","Language change cleared the unsaved key; enter it again.")
	if had_transport_draft:
		message += _tr(" 請重新確認傳輸／相容模式草稿。"," Reconfirm transport/compatibility draft.")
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
	if reopen: settings_center.open(old_page,old_section)

# Only the live human selector writes the durable preference.
func _select_player_mode(next: int) -> void:
	if tutorial_active or not _set_mode(next): return
	_save_hud_preferences(PLAYER_MODE_IDS[next])
	if not _hud_preferences_saved:
		message = _tr("已切換模式，但偏好未儲存；下次開啟可能回到舊模式。","Mode changed for this session, but the preference could not be saved.")
		_update_readout()

func _set_mode(next: int) -> bool:
	_close_tile_context()
	if tutorial_active and next == Mode.GOD:
		mode_select.select(mode)
		return false
	if not world.set_player_mode(next):
		mode_select.select(mode)
		return false
	var changed_mode:=mode!=next
	mode = next
	if changed_mode:_reset_pacing()
	_apply_first_god_preferences()
	if mode != Mode.GOD and is_instance_valid(ai_world_wizard) and ai_world_wizard.visible:
		ai_world_wizard._cancel()
	mode_select.select(mode)
	if mode == Mode.EDITOR:
		_set_paused(true,"editor")
		follow_id = 0
	else:
		_clear_selection()
	drag_start = INVALID
	_update_mode_controls()
	message = _tr("地圖編輯時會暫停模擬。", "Map editing pauses simulation.") if mode == Mode.EDITOR else ""
	_refresh()
	return true

func _update_mode_controls() -> void:
	var editor := mode == Mode.EDITOR
	if world_atlas != null and tool_select != null:
		_sync_pointer_tool(tool_select.selected)
	editor_panel.visible = editor and not tutorial_active
	god_panel.visible = mode == Mode.GOD and not tutorial_active
	run_button.text = _tr("執行", "Run") if paused else _tr("暫停", "Pause")
	for button: Button in [generate_button, survival_demo_button, ecology_demo_button, residential_demo_button, activate_ecology_button]:
		if button != null:
			button.disabled = mode == Mode.OBSERVER or not paused
	editor_notice.visible = not editor and not tutorial_active
	mode_select.disabled = tutorial_active
	run_button.disabled = editor or tutorial_active
	step_button.disabled = editor or not paused or tutorial_active
	speed_select.disabled = editor or tutorial_active
	_update_time_title()
	if tribes_panel != null:
		tribes_panel.demo.disabled = mode == Mode.OBSERVER or not paused
	if ai_panel != null:
		ai_panel.refresh_controls()
	if is_instance_valid(chronicle_panel):
		chronicle_panel.refresh_controls()
	if is_instance_valid(valley_panel) and is_instance_valid(valley_panel.start):
		valley_panel.start.disabled = tutorial_active or mode != Mode.GOD or not paused
	if campaign_panel != null:
		campaign_panel.scenario.disabled = mode == Mode.OBSERVER or not paused

func _sync_resident_animation() -> void:
	var running := not paused and not tutorial_active and mode != Mode.EDITOR
	var effective_speed:=_effective_world_speed()
	if is_instance_valid(world_atmosphere):
		world_atmosphere.set_animation_clock(running, effective_speed, BASE_SECONDS)
	if is_instance_valid(world_atlas) and is_instance_valid(world_atlas.resident_layer):
		world_atlas.resident_layer.set_animation_clock(running and world_atlas.visible, effective_speed)
		world_atlas.wildlife_layer.set_animation_clock(running and world_atlas.visible, effective_speed)
	if is_instance_valid(atlas) and is_instance_valid(atlas.resident_layer):
		# The separate tutorial uses explicit single step/batches, not ambient clock.
		atlas.resident_layer.set_animation_clock(false, 1.0)

func _pause_reason_text() -> String:
	match _pause_reason:
		"wizard": return _tr("開局嚮導期間暫停。","Paused while setting up a world.")
		"wizard_cancel":
			if mode==Mode.EDITOR: return _tr("已取消開局嚮導，回到地圖編輯。要執行模擬，先切換觀察者。","World setup cancelled; returned to map editing. Switch to Observer to run the simulation.")
			return _tr("已取消開局嚮導，原世界保留。按「執行」繼續。","World setup cancelled; original world retained. Click Run to resume.")
		"loaded": return _tr("已載入存檔；按「執行」繼續模擬。","Save loaded; click Run to resume.")
		"world_ready": return _tr("世界已就緒；按「執行」開始。","World ready; click Run to start.")
		"tick_error": return _tr("模擬無法繼續步進，請檢查狀態。","Simulation could not advance. Check its status.")
		"editor": return _tr("地圖編輯會暫停模擬。","Map editing pauses simulation.")
		_: return _tr("模擬已暫停，按「執行」繼續。","Simulation paused; click Run to resume.")

func _capture_wizard_view() -> Dictionary:
	return {"generation":debug_world_generation,"paused":paused,"pause_reason":_pause_reason,"pose":world_atlas.capture_view_pose(),"full_map":full_map,"selected":selected,"selection":selection,"region":region,"follow":follow_id,"follow_camera":follow_camera_enabled}

func _note_wizard_cancelled(prior:Dictionary={}) -> void:
	if not prior.is_empty() and prior.generation==debug_world_generation and not tutorial_active:
		full_map=prior.full_map
		selected=prior.selected
		selection=prior.selection
		region=prior.region
		follow_id=0
		follow_camera_enabled=false
		_sync_map_presentation()
		_refresh()
		world_atlas.restore_view_pose(prior.pose)
		follow_id=int(prior.follow) if resident_ids.has(int(prior.follow)) else 0
		_refresh_people()
		follow_camera_enabled=prior.follow_camera
	_set_paused(true,str(prior.pause_reason) if prior.get("paused",false) else "wizard_cancel")
	message=_tr("已取消開局，原世界未變更。","Setup cancelled; the current world is unchanged.")
	_update_readout()

func _set_paused(value: bool, reason: String = "") -> void:
	var changed := paused != value
	paused = value
	if not value: _pause_reason=""
	elif not reason.is_empty(): _pause_reason=reason
	elif changed: _pause_reason="manual"
	if paused:
		timeline.stop()
		_reset_pacing()
	else:
		if changed:_reset_pacing()
		timeline.start(_pacing_interval)
	_sync_resident_animation()
	_update_mode_controls()
	if changed and is_instance_valid(world_atlas):
		_poll_ai_status(false)

func _toggle_run() -> void:
	if not tutorial_active and mode != Mode.EDITOR:
		_set_paused(not paused)

# The one-shot schedule never accumulates overdue ticks or replays time
# lost during a renderer stall. Tests may still call one explicit batch.
func _on_timeline_timeout() -> void:
	if not _pacing_running():return
	_run_tick()
	if _pacing_running():timeline.start(_pacing_interval)

func _run_tick() -> void:
	if not _pacing_running():return
	var advanced:int=world.advance_ticks_budgeted(_pacing.batch())
	if advanced<=0:
		_set_paused(true,"tick_error")
		message = _tr("無法繼續步進。", "Could not advance the simulation.")
	elif advanced!=_effective_ticks_per_callback:
		_effective_ticks_per_callback=advanced
		_sync_resident_animation()
	_sync_ai_pacing()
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
	_sync_continue_save_entry()
	overview.visible = full_map and not tutorial_active
	atlas.visible = tutorial_active
	world_atlas.visible = not full_map and not tutorial_active
	if atlas.viewport != null:
		atlas.viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if atlas.visible else SubViewport.UPDATE_DISABLED
	if world_atlas.viewport != null:
		world_atlas.viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if world_atlas.visible else SubViewport.UPDATE_DISABLED
	detail_map_button.visible = not tutorial_active and full_map
	full_map_button.visible = not tutorial_active
	detail_map_button.text = _tr("查看細節", "View detail")
	fit_detail_button.text = _tr("顯示全圖", "Show full map")
	fit_detail_button.tooltip_text = _tr("在同一個 3D 地圖拉遠到全圖。", "Pull back to the full view in the same 3D map.")
	full_map_button.text = _tr("2D 全圖", "2D overview")
	HudShell.style_button(fit_detail_button, "plain")
	_sync_event_return_slot()
	HudShell.style_button(full_map_button, "selected" if full_map else "plain")
	if camera_nav != null:
		camera_nav.visible = world_atlas.visible
	if camera_lens != null:
		camera_lens.visible = world_atlas.visible
	_sync_resident_animation()
	_sync_resolution_status()

func _show_full_map() -> void:
	_close_tile_context()
	if tutorial_active:
		return
	follow_camera_enabled = false
	drag_start = INVALID
	if full_map:
		full_map = false
		_sync_map_presentation()
		_refresh()
		world_atlas.fit_world()
	else:
		world_atlas.animate_fit()
	message = _tr("在 3D 地圖拉遠到全圖；使用滾輪以游標位置縮放。", "Pulling back to the whole 3D map. Scroll to zoom around the pointer.")
	_update_readout()

func _show_2d_map() -> void:
	_close_tile_context()
	if tutorial_active:
		return
	full_map = true
	follow_camera_enabled = false
	drag_start = INVALID
	message = _tr("2D 全圖，北朝上。點選地塊，或向上滾動進入 3D。", "North-up 2D overview. Click to inspect, or scroll up to enter 3D.")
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
	if full_map and not tutorial_active:
		if selected != INVALID:
			_zoom_from_2d(selected)
		else:
			_show_full_map()

func _zoom_from_2d(pos: Vector2i) -> void:
	_close_tile_context()
	if not full_map or tutorial_active or world.tile_info(pos.x, pos.y).is_empty():
		return
	full_map = false
	follow_camera_enabled = false
	drag_start = INVALID
	_sync_map_presentation()
	_refresh()
	world_atlas.focus_tile(pos)
	message = _tr("已開啟游標位置的 3D 視圖，原本的選取不變。", "3D detail opened at the pointer. The existing selection is unchanged.")
	_update_readout()

func _sync_event_return_slot() -> void:
	if not is_instance_valid(_event_return_slot) or not is_instance_valid(_event_return_button) or not is_instance_valid(fit_detail_button): return
	_event_return_slot.custom_minimum_size=fit_detail_button.get_combined_minimum_size().max(_event_return_button.get_combined_minimum_size())
	_event_return_slot.visible=not tutorial_active
	fit_detail_button.visible=_event_view_return.is_empty()
	_event_return_button.visible=not _event_view_return.is_empty()

func _clear_event_location() -> void:
	_event_view_return.clear()
	_sync_event_return_slot()

func _locate_event_evidence(kind:String,entity_id:int,source:String,recorded_position:Vector2i=INVALID) -> bool:
	if tutorial_active or not debug_mcp.pending.is_empty() or settings_center.visible or ai_world_wizard.visible: return false
	if not source in ["journal","chronicle","wildlife","battle","people"]: return false
	var pos:=INVALID
	if kind=="recorded" and source=="wildlife": pos=recorded_position
	elif kind in ["tribe","resident"] and entity_id>0:
		for row:Dictionary in ui_snapshot.get("tribes" if kind=="tribe" else "residents",[]):
			if int(row.get("id",0))==entity_id and row.has("x") and row.has("y"):
				pos=Vector2i(int(row.x),int(row.y))
				break
	if pos==INVALID or pos.x<0 or pos.y<0 or pos.x>=world.map_size().x or pos.y>=world.map_size().y or world.terrain_code(pos.x,pos.y)<0: return false
	if _event_view_return.is_empty():
		_event_view_return={"generation":debug_world_generation,"pose":world_atlas.capture_view_pose(),"full_map":full_map,"selected":selected,"selection":selection,"follow":follow_id,"follow_camera":follow_camera_enabled,"source":source,"active_section":active_section,"chronicle_tab":chronicle_panel.active,"detached_page":control_window.page if control_window.detached else "","right_ai":observation_layout.ai_open,"right_chronicle":chronicle_panel.visible,"right_journal":valley_journal.visible}
	if not control_window.detached and not map_stage.is_visible_in_tree():
		observation_layout.set_ai(false)
		chronicle_panel.hide()
		valley_journal.hide()
		_sync_observation_layout()
	follow_camera_enabled=false
	_focus_detail(pos)
	message=_tr("已定位事件記錄座標。","Located the recorded event position.") if kind=="recorded" else _tr("已定位參與者目前位置，非事發座標。","Located participant’s current position, not the event site.")
	_sync_event_return_slot()
	_update_readout()
	return true

func _return_event_location() -> void:
	if tutorial_active or settings_center.visible or ai_world_wizard.visible or not debug_mcp.pending.is_empty(): return
	if _event_view_return.is_empty(): return
	var saved:=_event_view_return.duplicate(true)
	_clear_event_location()
	if saved.generation!=debug_world_generation: return
	_close_tile_context()
	full_map=saved.full_map
	selected=saved.selected
	selection=saved.selection
	# Restore exact viewport first; if original tracked resident still exists,
	# original follow semantics apply on the subsequent real tick.
	follow_id=0
	follow_camera_enabled=false
	drag_start=INVALID
	_sync_map_presentation()
	_refresh()
	world_atlas.restore_view_pose(saved.pose)
	follow_id=int(saved.follow) if resident_ids.has(int(saved.follow)) else 0
	_refresh_people()
	follow_camera_enabled=saved.follow_camera
	if active_section!=saved.active_section: _show_hud_section(saved.active_section)
	if chronicle_panel.active!=saved.chronicle_tab: chronicle_panel.show_tab(saved.chronicle_tab)
	if control_window.detached and not str(saved.detached_page).is_empty(): control_window.select_page(saved.detached_page)
	elif not control_window.detached:
		observation_layout.set_ai(saved.right_ai)
		chronicle_panel.visible=saved.right_chronicle
		valley_journal.visible=saved.right_journal and valley_journal.eligible()
		_sync_observation_layout()
	message=_tr("已回到原本的觀察位置。","Returned to your original observation view.")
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
	message = _tr("已放大這個位置。拖曳可移動到其他地方，按「顯示全圖」在 3D 拉遠。",
		"Zoomed to this location. Drag anywhere, or use Show full map to pull back in 3D.")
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
	# Suspend the camera lock, not the inspected resident or selected tile.
	# A subsequent explicit follow choice lets the camera track again.
	follow_camera_enabled = false
	_update_camera_readout()

func _pan(direction: Vector2i) -> void:
	if full_map or tutorial_active:
		return
	follow_camera_enabled = false
	world_atlas.pan_world(Vector2(direction) * float(EDGE))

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
	if tutorial_active or mode == Mode.OBSERVER or not paused or not world.begin_richer_ecology_demo():
		return
	_after_world_change()
	world_title_code = "ecology"
	var tribes: Array = ui_snapshot.get("tribes", [])
	if not tribes.is_empty():
		var home := Vector2i(int(tribes[0].x), int(tribes[0].y))
		_focus_detail(home)
		world_atlas.focus_tile(home, true, 18.0)
	message = _demo_playback_message("已開啟生態示範。按「執行」看居民採集、建屋及在工坊工作；可調高速度。", "Ecology demo ready. Press Run to watch gathering, building and work; you can speed up time.")
	_update_readout()

func _start_residential_demo() -> void:
	if tutorial_active or mode == Mode.OBSERVER or not paused or not world.begin_residential_ecology_demo():
		return
	_after_world_change()
	world_title_code = "residential"
	var tribes: Array = ui_snapshot.get("tribes", [])
	if not tribes.is_empty():
		var home := Vector2i(int(tribes[0].x), int(tribes[0].y))
		_focus_detail(home)
		world_atlas.focus_tile(home, true, 14.0)
	_show_tribe_tab("economy")
	_show_hud_section("tribes")
	_sync_autosave_note()
	message = _demo_playback_message("按「執行」看部落選地加蓋住宅。「部落 → 經濟」顯示進度；本示範暫停自動存檔。", "Press Run to watch residents build. Tribes → Economy shows progress. Autosave is paused in this demo.")
	_update_readout()

func _start_demo() -> void:
	if tutorial_active:
		return
	if mode == Mode.OBSERVER or not paused or not world.begin_survival_ecology_demo():
		return
	_after_world_change()
	world_title_code = "survival"
	message = _demo_playback_message("已開啟生存示範。選擇居民後按執行，觀察採集、進食與休息。",
		"Survival demo loaded. Follow a resident and press Run to watch gathering, eating, and resting.")
	_update_readout()

func _demo_playback_message(zh: String, en: String) -> String:
	if mode == Mode.EDITOR:
		return _tr("示範已載入，仍在地圖編輯模式。要讓模擬開始，請切換到觀察者或上帝模式，再按「執行」。",
			"The demo is loaded and still in Map editor mode. Switch to Observer or God mode, then press Run.")
	return _tr(zh, en)

func _after_world_change() -> void:
	debug_world_generation += 1
	_clear_event_location()
	_close_tile_context()
	world_atlas.set_resident_ai_activity({}, false)
	# Replacing/loading simulation data retains the native session role. Only
	# an explicit mode choice (or the independent practice world) changes it.
	mode_select.select(mode)
	world_title_code = ""
	_sync_autosave_note()
	world_atlas.resident_layer.reset_residents()
	world_atlas.reset_wildlife_presentation()
	full_map = false
	follow_camera_enabled = true
	_sync_map_presentation()
	_set_paused(true,"world_ready")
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
	if not tutorial_active:
		world_atlas.fit_world()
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
				follow_camera_enabled = true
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
	follow_camera_enabled = true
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
		if follow_camera_enabled or tutorial_active:
			selected = p
		if tutorial_active:
			region = (p - Vector2i.ONE * (EDGE >> 1)).clamp(Vector2i.ZERO, _region_limit())
		resident_details.text = _resident_readout(followed)
	atlas.focused_id = follow_id
	world_atlas.focused_id = follow_id

func _resident_readout(person: Dictionary, include_ai := true) -> String:
	var format := _tr("#%d %s · %d,%d · %s\n年齡 %d Tick｜飢餓 %d／100\n體力 %d／100｜生命 %d／100",
		"#%d %s · %d,%d · %s\nAge %d ticks | Hunger %d/100\nEnergy %d/100 | Health %d/100")
	var body := format % [int(person.id), _species_name(str(person.species)), int(person.x), int(person.y),
		_activity_name(str(person.get("activity", "idle"))), int(person.age_ticks), int(person.hunger),
		int(person.energy), int(person.health)]
	var line := _resident_ai_text(int(person.id)) if include_ai else ""
	body += "\n" + (_tr("職責：守衛", "Duty: guard") if person.get("combat_duty") == "guard" else _tr("職責：平民", "Duty: civilian"))
	if not line.is_empty():
		body += "\n" + line
	return body

func _resident_ai_text(id: int) -> String:
	return ResidentAIStatus.text(_resident_ai_details.get(id, {}), chinese)

func _remembered_ai_path() -> String:
	if not remembered_ai_profiles_override.is_empty(): return remembered_ai_profiles_override
	# Isolated smoke/probe runs must never read or modify real preferences.
	if DisplayServer.get_name() == "headless" or "--script" in OS.get_cmdline_args(): return ""
	return "user://ai-local-profiles-v1.json"

# A source is a non-secret preference, never an authorization. All
# file mutation uses a fixed checkout path or isolated headless fixture.
func _env_source_path() -> String:
	if DisplayServer.get_name()=="headless" or "--script" in OS.get_cmdline_args():
		return env_source_path_override
	if not OS.has_feature("editor"):return ""
	return LocalAIPreset.checkout_env_path(ProjectSettings.globalize_path("res://"))

func _env_source_row(id:String, preset:Dictionary={}) -> Dictionary:
	for source:Dictionary in LocalAIPreset.sources(local_ai_preset if preset.is_empty() else preset):
		if source.profile==id:return source
	return {}

func _env_record_match(row: Dictionary, preset:Dictionary={}) -> Dictionary:
	var source:=_env_source_row(row.id,preset)
	if source.is_empty():return {}
	var canonical:String=world.wizard_chat_endpoint(source.base)
	var tailnet:=LocalAIPreset._valid_tailnet_draft(source.base)
	if canonical==row.endpoint and source.model==row.model and source.llama==row.llama and tailnet==row.tailnet:return source
	return {}

func _known_env_record(row:Dictionary)->bool:
	# In v2, only an exact .env grant could ever persist unlimited.
	return row.get("source","")=="env" or row.get("unlimited",false)

func _synchronized_env_rows(rows:Array,preset:Dictionary)->Array:
	if preset.get("status")!="loaded":return rows.duplicate(true)
	var result:Array=[]
	for row:Dictionary in rows:
		var source:=_env_record_match(row,preset)
		if _known_env_record(row) and source.is_empty():continue
		var updated:=row.duplicate()
		if not source.is_empty() and _known_env_record(row):
			updated.source="env"
			if not source.get("unlimited_requested",false):updated.erase("unlimited")
		result.append(updated)
	return result

func _saved_ai_records()->Dictionary:
	var path:=_remembered_ai_path()
	return LocalAIPreset.read_remembered(path) if not path.is_empty() else {"status":"missing","profiles":[]}

func _remembered_row(id:String,saved:Dictionary)->Dictionary:
	for row:Dictionary in saved.profiles:
		if row.id==id:return row.duplicate()
	return {}

# Every ordinary registration checks the current source file, not only the
# startup draft. Changed managed identities must use the human Edit workflow.
func env_registration_error(row:Dictionary, require_key:bool)->String:
	var path:=_env_source_path()
	if path.is_empty():return ""
	var snapshot:=LocalAIPreset.source_snapshot(path)
	var source:=_env_source_row(row.id)
	var current_source:=_env_source_row(row.id,snapshot.get("preset",{"status":snapshot.status}))
	if source.is_empty() and current_source.is_empty():return ""
	if snapshot.status!="loaded" or source.is_empty() or current_source!=source or LocalAIPreset.source_identity(snapshot.preset)!=LocalAIPreset.source_identity(local_ai_preset):return "env_changed"
	if require_key or _env_record_match(row).is_empty():return "env_edit_required"
	return ""

func register_managed_source(row:Dictionary,unlimited:bool,remember:bool)->String:
	var error:=env_registration_error(row,false)
	if not error.is_empty():return error
	var ticket:=preview_managed_ai_profile_removal(row.id)
	if ticket.has("error"):return "preview_changed"
	if ticket.preview.get("ok",false):return "env_edit_required"
	if remember and not ticket.memory.row.is_empty() and not _known_env_record(ticket.memory.row):return "env_edit_required"
	return confirm_managed_ai_profile_edit(ticket,row,false,unlimited,remember,false)

func remember_ai_profile(row: Dictionary, unlimited := false) -> bool:
	var path := _remembered_ai_path()
	if mode != Mode.GOD or tutorial_active or path.is_empty() or not env_registration_error(row,false).is_empty(): return false
	var record := row.duplicate()
	var source:=_env_record_match(row)
	if not source.is_empty():record.source="env"
	if unlimited and source.get("unlimited_requested", false):
		# Only persist a successful native unlimited registration.
		var confirmed := false
		for profile: Dictionary in _read_ai_status().get("profiles", []):
			if profile.id == row.id and profile.model == row.model and profile.get("unlimited", false):
				confirmed = true
				break
		if not confirmed: return false
		record["unlimited"] = true
	return LocalAIPreset.update_remembered(path, row.id, record)

func has_remembered_unlimited(id: String) -> bool:
	return bool(_remembered_row(id,_saved_ai_records()).get("unlimited",false))

func reconcile_remembered_unlimited(row: Dictionary, unlimited: bool) -> bool:
	var path:=_remembered_ai_path()
	if path.is_empty():return true
	var saved:=_saved_ai_records()
	if saved.status=="invalid":return false
	var previous:=_remembered_row(row.id,saved)
	if previous.is_empty():return true
	if unlimited and _env_record_match(row).get("unlimited_requested",false):
		var identity:=previous.duplicate()
		identity.erase("unlimited")
		identity.erase("source")
		if identity==row:return true
	return revoke_remembered_unlimited(row.id)

func revoke_remembered_unlimited(id: String) -> bool:
	var path := _remembered_ai_path()
	if mode != Mode.GOD or tutorial_active: return false
	if path.is_empty(): return true
	var saved:=_saved_ai_records()
	if saved.status=="invalid":return false
	var row:=_remembered_row(id,saved)
	if not row.get("unlimited",false):return true
	var finite:=row.duplicate()
	finite.erase("unlimited")
	return LocalAIPreset.conditional_remembered_replace(path,id,row,finite)

# Return only metadata (no endpoint/grant) to the public list. The human-only
# edit path has a separate exact keyless form view.
func ai_profile_management_metadata() -> Dictionary:
	var saved:=_saved_ai_records()
	var rows:Dictionary={}
	var editable:=not _env_source_path().is_empty()
	for source:Dictionary in LocalAIPreset.sources(local_ai_preset):
		rows[source.profile]={"source":"env","model":source.model,"unlimited":false,"source_editable":editable}
	for row:Dictionary in saved.profiles:
		var source:=_env_source_row(row.id)
		if not source.is_empty():
			# The source model is authoritative even if a stale/unknown record
			# with the same ID exists; never project its old grant onto a draft.
			rows[row.id].remembered=true
			if not _env_record_match(row).is_empty():
				rows[row.id].unlimited=bool(row.get("unlimited",false)) and source.get("unlimited_requested",false)
			continue
		rows[row.id]={"source":"stale_env" if _known_env_record(row) else "remembered","model":row.model,"unlimited":false,"remembered":true,"source_editable":true}
	return {"status":"env_invalid" if local_ai_preset.get("status")=="invalid" else saved.status,"rows":rows}

func managed_profile_edit_fields(id:String)->Dictionary:
	if mode!=Mode.GOD or tutorial_active:return {}
	var source:=_env_source_row(id)
	if not source.is_empty():
		if _env_source_path().is_empty():return {}
		return {"id":id,"endpoint":world.wizard_chat_endpoint(source.base),"model":source.model,"llama":source.llama,"tailnet":LocalAIPreset._valid_tailnet_draft(source.base)}
	var row:=_remembered_row(id,_saved_ai_records())
	if row.is_empty():return {}
	row.erase("unlimited")
	row.erase("source")
	return row

func _profile_remove_memory_snapshot(id: String) -> Dictionary:
	var path:=_remembered_ai_path()
	var saved:=_saved_ai_records()
	var env_path:=_env_source_path()
	var snapshot:=LocalAIPreset.source_snapshot(env_path)
	var source:=_env_source_row(id)
	var source_changed:bool=local_ai_preset.get("status")=="invalid" or snapshot.get("status")=="invalid"
	if not env_path.is_empty():
		var current:Dictionary=snapshot.get("preset",{"status":snapshot.status})
		source_changed=source_changed or current.get("status")!=local_ai_preset.get("status") or LocalAIPreset.source_identity(current)!=LocalAIPreset.source_identity(local_ai_preset)
	var locked:=not source.is_empty() and env_path.is_empty()
	return {"path":path,"status":saved.status,"row":_remembered_row(id,saved),"locked":locked,"source_changed":source_changed,"env_path":env_path,"source":source,"snapshot":snapshot}

func preview_managed_ai_profile_removal(id: String) -> Dictionary:
	if mode != Mode.GOD or tutorial_active or id.is_empty() or id == "local" or not world.has_method("ai_profile_remove_preview_json"):
		return {"error":"unavailable"}
	var memory := _profile_remove_memory_snapshot(id)
	if memory.locked or memory.source_changed: return {"error":"env_locked"}
	if memory.status == "invalid": return {"error":"memory_invalid"}
	var native: String = world.ai_profile_remove_preview_json(id)
	var preview: Variant = JSON.parse_string(native)
	if not preview is Dictionary or preview.get("id") != id: return {"error":"unavailable"}
	if not preview.get("ok",false):
		if preview.get("error") != "profile_not_found" or (memory.row.is_empty() and memory.source.is_empty()): return {"error":"unavailable"}
	return {"id":id,"native":native,"memory":memory,"world":world.get_instance_id(),"preview":preview}

# File transactions precede native exact mutation. If either write or the
# native validation fails, roll back only the exact changed records/bytes.
func _managed_profile_files(ticket:Dictionary, record:Dictionary, source_update:Dictionary)->String:
	var memory:Dictionary=ticket.memory
	var source_changed:bool=not source_update.is_empty() and source_update.raw!=memory.snapshot.raw
	if source_changed and not LocalAIPreset.conditional_source_replace(memory.env_path,memory.snapshot.raw,source_update.raw):
		return "source_write_failed"
	if memory.row!=record and not LocalAIPreset.conditional_remembered_replace(memory.path,ticket.id,memory.row,record):
		if source_changed and not LocalAIPreset.conditional_source_replace(memory.env_path,source_update.raw,memory.snapshot.raw):return "rollback_failed"
		return "memory_write_failed"
	return ""

func _rollback_profile_files(ticket:Dictionary, record:Dictionary, source_update:Dictionary)->bool:
	var memory:Dictionary=ticket.memory
	var ok:=true
	if memory.row!=record:ok=LocalAIPreset.conditional_remembered_replace(memory.path,ticket.id,record,memory.row)
	if not source_update.is_empty() and source_update.raw!=memory.snapshot.raw:
		ok=LocalAIPreset.conditional_source_replace(memory.env_path,source_update.raw,memory.snapshot.raw) and ok
	return ok

func _accept_source_update(update:Dictionary)->void:
	if not update.is_empty():
		local_ai_preset=update.preset
		if is_instance_valid(ai_panel):ai_panel.reload_env_sources()
	_poll_ai_status()

func confirm_managed_ai_profile_removal(ticket: Dictionary) -> String:
	var id:=str(ticket.get("id",""))
	var current:=preview_managed_ai_profile_removal(id)
	if current.has("error") or current!=ticket:return "preview_changed"
	var memory:Dictionary=current.memory
	var update:Dictionary={}
	if not memory.source.is_empty():
		update=LocalAIPreset.source_replacement(memory.snapshot.raw,id)
		if update.is_empty():return "source_write_failed"
	var error:=_managed_profile_files(current,{},update)
	if not error.is_empty():return error
	if not update.is_empty() and LocalAIPreset.source_snapshot(memory.env_path).get("raw")!=update.raw:
		return "preview_changed" if _rollback_profile_files(current,{},update) else "rollback_failed"
	if current.preview.get("ok",false):error=world.remove_ai_profile(id,current.native)
	elif world.ai_profile_remove_preview_json(id)!=current.native:error="preview_changed"
	if not error.is_empty():
		return "native_failed" if _rollback_profile_files(current,{},update) else "rollback_failed"
	_accept_source_update(update)
	return ""

func confirm_managed_ai_profile_edit(ticket:Dictionary,row:Dictionary,require_key:bool,unlimited:bool,remember:bool,update_source:=true)->String:
	var id:=str(ticket.get("id",""))
	var current:=preview_managed_ai_profile_removal(id)
	if current.has("error") or current!=ticket or row.get("id")!=id:return "preview_changed"
	var memory:Dictionary=current.memory
	var record:Dictionary={}
	var update:Dictionary={}
	var is_env:bool=not memory.source.is_empty()
	if (is_env or remember) and (require_key or not LocalAIPreset.valid_remembered(row)):return "invalid_profile"
	if is_env and not update_source and not env_registration_error(row,require_key).is_empty():return "preview_changed"
	if is_env and update_source:
		var source_row:=row.duplicate()
		if unlimited:source_row.unlimited=true
		update=LocalAIPreset.source_replacement(memory.snapshot.raw,id,source_row)
		if update.is_empty():return "invalid_profile"
	if not update_source and not remember and not memory.row.is_empty():
		# Session-only registration never discards an ambiguous/manual
		# remembered alias. A known exact env grant can be downgraded.
		record=memory.row.duplicate()
		if _known_env_record(record) and not unlimited:record.erase("unlimited")
	elif remember:
		record=row.duplicate()
		if is_env:
			record.source="env"
			if unlimited and (update_source or memory.source.get("unlimited_requested",false)):record.unlimited=true
	var error:=_managed_profile_files(current,record,update)
	if not error.is_empty():return error
	if is_env and ((not update_source and LocalAIPreset.source_snapshot(memory.env_path)!=memory.snapshot) or (update_source and LocalAIPreset.source_snapshot(memory.env_path).get("raw")!=update.raw)):
		return "preview_changed" if _rollback_profile_files(current,record,update) else "rollback_failed"
	error=world.replace_ai_profile_exact(id,row.endpoint,row.model,require_key,row.tailnet,row.llama,unlimited,current.native)
	if not error.is_empty():
		return error if _rollback_profile_files(current,record,update) else "rollback_failed"
	_accept_source_update(update)
	return ""

# Reload after a human requests it. Capture every affected native alias and
# the exact persisted rows before presenting confirmation. No new authorization.
func preview_env_refresh()->Dictionary:
	if mode!=Mode.GOD or tutorial_active:return {"error":"unavailable"}
	var path:=_env_source_path()
	var snapshot:=LocalAIPreset.source_snapshot(path)
	if path.is_empty() or snapshot.status=="invalid":return {"error":"env_invalid"}
	var saved:=_saved_ai_records()
	if saved.status=="invalid":return {"error":"memory_invalid"}
	var next:Dictionary=snapshot.get("preset",{"status":"missing"})
	var rows:=_synchronized_env_rows(saved.profiles,next)
	var remove:Dictionary={}
	for profile:Dictionary in _read_ai_status().get("profiles",[]):
		var id:=str(profile.id)
		var former:=_env_source_row(id)
		var record:=_remembered_row(id,saved)
		var affected:=former!=_env_source_row(id,next)
		if _known_env_record(record) and _env_record_match(record,next).is_empty():affected=true
		if affected:
			var raw:String=world.ai_profile_remove_preview_json(id)
			var preview:Variant=JSON.parse_string(raw)
			if not preview is Dictionary or not preview.get("ok",false):return {"error":"unavailable"}
			remove[id]=raw
	return {"world":world.get_instance_id(),"snapshot":snapshot,"next":next,"saved":saved,"rows":rows,"remove":remove,"prior":local_ai_preset}

func confirm_env_refresh(ticket:Dictionary)->String:
	var current:=preview_env_refresh()
	if current.has("error") or current!=ticket:return "preview_changed"
	var path:=_remembered_ai_path()
	if current.saved.profiles!=current.rows and not LocalAIPreset.conditional_remembered_rows(path,current.saved,current.rows):return "memory_write_failed"
	# Check every exact preview before revoking any alias. Native batch is
	# synchronous and no fallible operation follows its comparison.
	var error:String="preview_changed" if LocalAIPreset.source_snapshot(_env_source_path())!=current.snapshot else world.remove_ai_profiles_exact(JSON.stringify(current.remove))
	if not error.is_empty():
		if current.saved.profiles!=current.rows and not LocalAIPreset.conditional_remembered_rows(path,{"status":"loaded","profiles":current.rows},current.saved.profiles):return "rollback_failed"
		return "native_failed"
	_accept_source_update({"preset":current.next})
	return ""

func _restore_remembered_ai_profiles() -> void:
	var path := _remembered_ai_path()
	if path.is_empty(): return
	var saved := LocalAIPreset.read_remembered(path)
	remembered_ai_load_note = ""
	if saved.status == "invalid":
		remembered_ai_load_note = _tr("已記住的連線檔案無效，未載入。", "Remembered profile file is invalid; not loaded.")
		return
	var source_path:=_env_source_path()
	var current:=LocalAIPreset.source_snapshot(source_path)
	# At startup both views must agree. Missing/invalid/racing source never
	# deletes prior records; old grants remain inert and manually removable.
	var can_sync:bool=local_ai_preset.get("status")=="loaded" and (source_path.is_empty() or (current.status=="loaded" and current.preset==local_ai_preset))
	if can_sync:
		var next:=_synchronized_env_rows(saved.profiles,local_ai_preset)
		if next!=saved.profiles:
			if not source_path.is_empty() and LocalAIPreset.source_snapshot(source_path)!=current:
				can_sync=false
			elif LocalAIPreset.conditional_remembered_rows(path,saved,next):
				if not source_path.is_empty() and LocalAIPreset.source_snapshot(source_path)!=current:
					can_sync=false
					if not LocalAIPreset.conditional_remembered_rows(path,{"status":"loaded","profiles":next},saved.profiles):
						remembered_ai_load_note=_tr(".env 已變更且原記憶復原失敗；來源已阻擋。",".env changed, and memory rollback failed; source blocked.")
				saved=LocalAIPreset.read_remembered(path)
			else:
				can_sync=false
				remembered_ai_load_note=_tr("無法同步記憶設定；已阻擋不相符的來源。","Could not synchronize memory; mismatched sources are blocked.")
	var existing := {}
	for profile in _read_ai_status().get("profiles", []):
		existing[profile.id] = true
	var failed := 0
	for row: Dictionary in saved.profiles:
		if existing.has(row.id): continue
		var source:=_env_record_match(row)
		if can_sync and not source_path.is_empty() and LocalAIPreset.source_snapshot(source_path)!=current:can_sync=false
		if (_known_env_record(row) or not _env_source_row(row.id).is_empty()) and (source.is_empty() or not can_sync):
			failed+=1
			continue
		var unlimited:bool=bool(row.get("unlimited",false)) and source.get("unlimited_requested",false)
		var error: String = world.set_ai_profile_with_budget_mode(row.id, row.endpoint, row.model, false, row.tailnet, row.llama, unlimited)
		if not error.is_empty(): failed += 1
	if failed > 0:
		remembered_ai_load_note = _tr("%d 個已記住的連線未載入；請確認模型來源及 Tailscale 路由。", "%d remembered connections could not load; check the source identity and Tailscale route.") % failed

func _read_ai_status() -> Dictionary:
	var raw: Variant = JSON.parse_string(world.ai_status_json())
	return raw if raw is Dictionary else {}

func _project_resident_ai(state: Dictionary, draw_badges := true) -> bool:
	var running := not paused and not tutorial_active and mode != Mode.EDITOR
	var view := {"details": {}, "badges": {}}
	if not tutorial_active:
		view = _resident_ai.project(world.get_instance_id(), state, running, Time.get_ticks_msec())
	var changed: bool = _resident_ai_details != view.details
	_resident_ai_details = view.details
	_resident_ai_badges = view.badges
	if draw_badges:
		_draw_resident_ai_badges()
	return changed

func _draw_resident_ai_badges() -> void:
	var map_shows_activity := not paused and not tutorial_active and mode != Mode.EDITOR and not full_map
	world_atlas.set_resident_ai_activity(_resident_ai_badges, map_shows_activity)

# Refresh wall-clock worker state even on a paused world, without consuming
# a completion, changing position, or stepping simulation time.
func _poll_ai_status(refresh_panel := true) -> void:
	if not is_instance_valid(world_atlas) or not is_instance_valid(world):
		return
	# Reuse the existing 0.4s public worker-status poll for wall-clock
	# completion/recovery; native dispatch is sampled synchronously per Tick.
	_sync_ai_pacing()
	var state := _read_ai_status()
	_refresh_workspace_ai(state)
	if is_instance_valid(ai_transcript_window):
		ai_transcript_window.sync_modal()
		if ai_transcript_window.visible: ai_transcript_window.refresh()
	if is_instance_valid(control_window):
		control_window.update_status(state)
		_sync_control_window_toggle()
	if _project_resident_ai(state):
		if follow_id > 0 and not tutorial_active and is_instance_valid(resident_details):
			for person: Dictionary in ui_snapshot.get("residents", []):
				if int(person.id) == follow_id:
					resident_details.text = _resident_readout(person)
					break
		_update_readout()
	if refresh_panel and ai_panel != null:
		ai_panel.refresh(state)
		_refresh_ai_profile_choices(state)
	if is_instance_valid(valley_journal) and ui_snapshot.get("valley") is Dictionary:
		valley_journal.refresh_sim(ui_snapshot, state)

func _refresh_ai_profile_choices(state: Dictionary) -> void:
	if is_instance_valid(valley_panel):
		valley_panel.refresh_profiles(state)
	if is_instance_valid(chronicle_panel):
		chronicle_panel.refresh_profiles(state)
	if is_instance_valid(ai_world_wizard):
		ai_world_wizard.profiles_changed(state)

func _selected_resident() -> Dictionary:
	if mode == Mode.EDITOR or tribes_panel.is_choosing_footprint():
		return {}
	for entry: Dictionary in ui_snapshot.residents:
		if (follow_id > 0 and int(entry.id) == follow_id) or (follow_id == 0 and Vector2i(int(entry.x), int(entry.y)) == selected):
			return entry
	return {}

func _activity_name(raw: String) -> String:
	var keys := ["idle", "exploring", "seeking_food", "gathering", "eating", "resting", "working", "fighting", "withdrawing"]
	var zh := ["待命", "探索", "找食物", "採集", "進食", "休息", "工作", "交鋒", "撤退"]
	var en := ["Idle", "Exploring", "Seeking food", "Gathering", "Eating", "Resting", "Working", "Fighting", "Withdrawing"]
	var i := keys.find(raw)
	return (zh if chinese else en)[i] if i >= 0 else raw

func _species_name(raw: String) -> String:
	var i := SPECIES.find(raw.capitalize())
	return (SPECIES_ZH if chinese else SPECIES)[i] if i >= 0 else raw

func _refresh() -> void:
	ui_snapshot = JSON.parse_string(world.view_json())
	var wildlife: Dictionary = {}
	if world.has_method("wildlife_json"):
		var native_wildlife: Variant = JSON.parse_string(world.wildlife_json())
		if native_wildlife is Dictionary:
			wildlife = native_wildlife
	var ai_state := _read_ai_status()
	_refresh_workspace_ai(ai_state)
	if is_instance_valid(ai_transcript_window) and ai_transcript_window.visible: ai_transcript_window.refresh()
	if is_instance_valid(control_window):
		control_window.update_status(ai_state)
		_sync_control_window_toggle()
	# Update inspection first and apply badges after redraw, since the atlas
	# may still be holding nodes from a different world at this point.
	_project_resident_ai(ai_state, false)
	_refresh_people()
	region = region.clamp(Vector2i.ZERO, _region_limit())
	var tribes: Array = ui_snapshot.get("tribes", [])
	var hits := {}
	var civ = ui_snapshot.get("civilization")
	if civ is Dictionary:
		for event in civ.get("battles",[]):
			if event.get("kind") == "engaged" and int(ui_snapshot.tick)-int(event.tick) <= 8:
				hits[int(event.target)] = int(event.tick)
	world_atlas.resident_layer.set_battle_hits(hits)
	buildings = Footprints.collect(tribes, world.map_size())
	occupied_buildings = Footprints.index(buildings)
	if tutorial_active:
		atlas.point = selected
		atlas.selection = selection
		atlas.redraw(world, region, ui_snapshot.residents, tribes, int(ui_snapshot.tick))
	elif full_map:
		overview.chinese = chinese
		overview.redraw(world, selected, tribes, ui_snapshot.residents,wildlife,ui_snapshot.get("roads",[]))
	else:
		world_atlas.chinese = chinese
		world_atlas.redraw(world, ui_snapshot.residents, tribes, buildings, int(ui_snapshot.tick),wildlife,ui_snapshot.get("roads",[]))
		world_atlas.set_selection_overlay(selected, selection)
		if follow_camera_enabled and follow_id != 0 and selected != INVALID \
				and world_atlas.center.distance_squared_to(Vector2(selected)) > 0.01:
			world_atlas.focus_tile(selected, false)
	_draw_resident_ai_badges()
	tribes_panel.redraw(tribes)
	ai_panel.refresh(ai_state)
	campaign_panel.refresh()
	valley_panel.refresh_sim(ui_snapshot, ai_state)
	valley_journal.refresh_sim(ui_snapshot, ai_state)
	chronicle_panel.refresh_wildlife(wildlife)
	chronicle_panel.refresh_sim(ui_snapshot, ai_state)
	_update_readout()
	_tutorial_sync()

func _update_camera_readout() -> void:
	if not is_instance_valid(region_label) or not is_instance_valid(world):
		return
	var dimensions: Vector2i = world.map_size()
	var last := (region + Vector2i.ONE * (EDGE - 1)).min(dimensions - Vector2i.ONE)
	if tutorial_active:
		region_label.text = "%s   ·   X %d–%d  Y %d–%d   /   %d × %d   ·   %d°" % [
			_tr("練習地圖", "PRACTICE MAP"), region.x, last.x, region.y, last.y, dimensions.x, dimensions.y, atlas.turn * 90]
	elif full_map:
		region_label.text = _tr("全圖總覽 · %d × %d · 北朝上", "Full map · %d × %d · North up") % [dimensions.x, dimensions.y]
	else:
		var camera_tile := Vector2i(world_atlas.center.round())
		region_label.text = _tr("3D 地圖 · %d × %d · 中心 %d,%d", "3D WORLD · %d × %d · CENTER %d,%d") % [
			dimensions.x, dimensions.y, camera_tile.x, camera_tile.y]
	region_label.tooltip_text=region_label.text
	_sync_world_atmosphere(dimensions)

func _sync_world_atmosphere(dimensions: Vector2i) -> void:
	if not is_instance_valid(world_atmosphere) or not is_instance_valid(world_weather_status) \
			or ui_snapshot.is_empty() or dimensions.x < 1 or dimensions.y < 1:
		return
	var sample_cell: Vector2i
	if tutorial_active:
		@warning_ignore("integer_division")
		sample_cell = region + Vector2i.ONE * (EDGE / 2)
	elif full_map:
		@warning_ignore("integer_division")
		sample_cell = selected if selected != INVALID else dimensions / 2
	else:
		sample_cell = Vector2i(world_atlas.center.round())
	sample_cell = sample_cell.clamp(Vector2i.ZERO, dimensions - Vector2i.ONE)
	# A representative tile at the centre of the 32-tile weather region,
	# not every pixel of camera motion, drives its climate.
	@warning_ignore("integer_division")
	var climate_cell := ((sample_cell / WorldAtmosphere.REGION_SIDE) * WorldAtmosphere.REGION_SIDE \
		+ Vector2i.ONE * (WorldAtmosphere.REGION_SIDE / 2)).min(dimensions - Vector2i.ONE)
	var tile: PackedInt32Array = world.tile_info(climate_cell.x, climate_cell.y)
	if tile.size() < 2:
		return
	var local_state := WorldAtmosphere.sample(str(ui_snapshot.seed), int(ui_snapshot.tick), sample_cell, tile[0], tile[1])
	world_atmosphere.present(local_state)
	if tutorial_active:
		world_atmosphere.apply_lighting(atlas.viewport)
	elif full_map:
		overview.set_weather_tint(world_atmosphere.terrain_modulate())
	else:
		world_atlas.set_weather_tint(world_atmosphere.terrain_modulate())
		world_atmosphere.apply_lighting(world_atlas.viewport)
	var caption := WorldAtmosphere.describe(local_state, chinese)
	if world_weather_status.text != caption:
		world_weather_status.text = caption
	world_weather_status.tooltip_text = caption + "\n" + (_tr("目前區域天氣 · X %d，Y %d", "Local weather · X %d, Y %d") % [sample_cell.x, sample_cell.y])

func _update_readout() -> void:
	_update_camera_readout()
	state_label.text = _tr("模擬步數 %s", "Tick %s") % ui_snapshot.tick
	if is_instance_valid(_workspace_next_action):
		var guidance: String
		if paused and _pause_reason in ["wizard_cancel","loaded","tick_error"]:
			guidance=_pause_reason_text()
		elif follow_id!=0:
			guidance=_tr("正在追蹤居民。點選地圖中的居民可查看詳細資訊。","Following a resident. Select a resident on the map to inspect details.")
		elif selected!=INVALID:
			guidance=_tr("已選取地塊。查看地圖資訊卡，或選擇居民開始追蹤。","Tile selected. Inspect its details or choose a resident to follow.")
		else:
			guidance=_tr("下一步：點選地圖上的居民或地塊；也可按上方「開始 AI 世界」建立新世界。","Next: select a resident or tile, or choose Start AI World to create a new world.")
		if _workspace_next_action.text!=guidance: _workspace_next_action.text=guidance
	_refresh_workspace_stats()
	_update_time_title()
	if activate_ecology_button != null:
		activate_ecology_button.visible = not tutorial_active and not bool(ui_snapshot.get("ecology_enabled", false))
		activate_ecology_button.disabled = not paused or mode == Mode.OBSERVER
	var tile: PackedInt32Array = world.tile_info(selected.x, selected.y) if selected != INVALID else PackedInt32Array()
	var site := _selected_site_name() if tile.size() == 4 else ""
	var natural := ""
	if tile.size() == 4 and not tutorial_active and bool(ui_snapshot.get("ecology_enabled", false)):
		natural = EcologyView.describe(world.tile_ecology(selected.x, selected.y), chinese)
	_update_footprint_overlay()
	_update_selection_card(tile, site, natural)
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
	status_label.tooltip_text = message
	if status_label.text.is_empty():
		status_label.text = _tr("滾輪縮放　·　右鍵拖曳　·　點選地塊", "Scroll to zoom  ·  Right-drag to pan  ·  Click a tile") if not full_map and not tutorial_active else _tr("點選地塊即可查看資訊。", "Click a tile to inspect it.")

func _dismiss_map_selection() -> void:
	if tutorial_active:
		return
	_close_tile_context()
	selected = INVALID
	follow_id = 0
	_clear_selection()
	_refresh()

func _update_selection_card(tile: PackedInt32Array, site: String, natural: String) -> void:
	if tutorial_active or tile.size() != 4:
		selection_card.hide_selection()
		return
	var terrain: String = (TERRAIN_ZH if chinese else TERRAINS)[tile[0]]
	var place := _tr("座標 %d, %d", "Tile %d, %d") % [selected.x, selected.y]
	var ground := _tr("%s · 高度 %d", "%s · Elevation %d") % [terrain, tile[1]]
	var title := terrain
	var kind := "tile"
	var lines := PackedStringArray([place, ground])
	var extra := PackedStringArray()
	var footprint: Dictionary = occupied_buildings.get(selected, {})
	var focusable := tile[2] > 0 or not site.is_empty() or not natural.is_empty()
	var actor := _selected_resident()
	var person := actor if footprint.is_empty() and site.is_empty() else {}
	if not footprint.is_empty():
		var building_index := Footprints.KINDS.find(str(footprint.kind))
		var rect: Rect2i = footprint.rect
		if building_index >= 0:
			title = (TribePanel.BUILDINGS_ZH if chinese else TribePanel.BUILDINGS)[building_index]
		kind = "building"
		lines.insert(0, _tr("占地 %d × %d 格", "Footprint %d × %d") % [rect.size.x, rect.size.y])
		lines.insert(1, _tr("部落 #%d", "Tribe #%d") % int(footprint.tribe_id))
		if str(footprint.kind) == "residence":
			lines.insert(2, _tr("可供住民休息", "Provides resting space for residents"))
		extra.append(_tr("建築左上角 %d, %d", "Upper-left anchor %d, %d") % [rect.position.x, rect.position.y])
		for tribe: Dictionary in ui_snapshot.get("tribes", []):
			if int(tribe.id) == int(footprint.tribe_id):
				var stock: Dictionary = tribe.economy.stock
				extra.append(_tr("部落共用庫存：食物 %d、木材 %d、石材 %d、木板 %d",
					"Shared tribal stock: %d food, %d wood, %d stone, %d planks") % [stock.food, stock.wood, stock.stone, stock.planks])
				break
	elif not site.is_empty():
		var camp := _selected_camp()
		var facilities := _camp_facilities(camp)
		if facilities.is_empty():
			kind = "camp"
			title = _tr("部落營地", "Tribal camp")
			lines.insert(0, site)
		else:
			kind = "building"
			title = _tr("部落共用據點", "Shared tribal site")
			lines.insert(0, _tr("同一地塊 · 部落 #%d", "One tile · Tribe #%d") % int(camp.id))
			lines.insert(1, "／".join(facilities) if chinese else " / ".join(facilities))
			extra.append(_tr("設施仍共用原本的據點，沒有額外占地。", "Facilities share the original site and do not reserve additional tiles."))
			var stock: Dictionary = camp.economy.stock
			extra.append(_tr("部落共用庫存：食物 %d、木材 %d、石材 %d、木板 %d",
				"Shared tribal stock: %d food, %d wood, %d stone, %d planks") % [stock.food, stock.wood, stock.stone, stock.planks])
	elif not person.is_empty():
		kind = "resident"
		title = _tr("%s居民 #%d", "%s resident #%d") % [_species_name(str(person.species)), int(person.id)]
		lines = _resident_readout(person, false).split("\n")
		if not lines.is_empty():
			lines.remove_at(0)
		var location := Vector2i(int(person.x), int(person.y))
		var resident_place := _tr("座標 %d, %d", "Tile %d, %d") % [location.x, location.y]
		lines.insert(0, _tr("%s · %s", "%s · %s") % [resident_place, _activity_name(str(person.activity))])
		extra.append(ground if location == selected else _tr("選取地塊：%s · %s", "Selected tile: %s · %s") % [place, ground])
	elif not natural.is_empty():
		kind = "resource"
		title = natural.get_slice("：" if chinese else ":", 0)
		lines.append(natural)
	elif tile[2] > 0:
		kind = "resource"
		title = (RESOURCE_ZH if chinese else RESOURCES)[tile[2]]
	var card_ai_line := _resident_ai_text(int(person.id)) if not person.is_empty() else ""
	# Keep structure information when a followed resident is inside it.
	if person.is_empty() and not actor.is_empty() and int(actor.id) == follow_id:
		var actor_tile := Vector2i(int(actor.x), int(actor.y))
		var actor_here := actor_tile == selected
		if not footprint.is_empty():
			var structure_rect: Rect2i = footprint.rect
			actor_here = structure_rect.has_point(actor_tile)
		var ai_line := _resident_ai_text(follow_id)
		if actor_here and not ai_line.is_empty():
			card_ai_line = _tr("追蹤居民 #%d · %s", "Resident #%d · %s") % [follow_id, ai_line]
	if not card_ai_line.is_empty():
		# The compact card has four visible lines. Keep the AI status near
		# the location/structure and preserve later information in details.
		lines.insert(1, card_ai_line)
		while lines.size() > 4:
			extra.insert(0, lines[lines.size() - 1])
			lines.remove_at(lines.size() - 1)
	if tile[2] > 0:
		var quantity := _tr("%s存量 %d", "%s stock %d") % [(RESOURCE_ZH if chinese else RESOURCES)[tile[2]], tile[3]]
		if kind == "building" or kind == "camp" or kind == "resident":
			extra.append(quantity)
		else:
			lines.append(quantity)
			extra.append(_tr("這是地圖配置的固定存量，不會因自然生態而自動補滿。", "This is a placed stockpile; natural ecology does not replenish it."))
	if not natural.is_empty() and kind != "resource":
		extra.append(natural)
	if selection.has_area():
		extra.append(_tr("矩形選取 %d × %d", "Rectangle %d × %d") % [selection.size.x, selection.size.y])
	selection_card.show_selection({"kind": kind, "title": title, "summary": "\n".join(lines),
		"detail": "\n".join(extra), "can_focus": focusable,
		"selection_key": title + str(follow_id) if kind == "resident" else str(selected)}, chinese)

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
		var name: String = names[kind] if kind >= 0 else _tr("建築", "Building")
		return "#%d %s · %d×%d" % [int(item.tribe_id), name, rect.size.x, rect.size.y]
	var camp := _selected_camp()
	if camp.is_empty():
		return ""
	var facilities := _camp_facilities(camp)
	if facilities.is_empty():
		return "#%d %s" % [int(camp.id), _tr("營地", "Camp")]
	return "#%d %s" % [int(camp.id), "／".join(facilities) if chinese else " / ".join(facilities)]

func _selected_camp() -> Dictionary:
	for camp: Dictionary in ui_snapshot.get("tribes", []):
		if Vector2i(int(camp.x), int(camp.y)) == selected:
			return camp
	return {}

func _camp_facilities(camp: Dictionary) -> PackedStringArray:
	var names := PackedStringArray()
	var labels: Array = TribePanel.BUILDINGS_ZH if chinese else TribePanel.BUILDINGS
	for kind in ObjectLayer.legacy_facility_kinds(camp.get("economy", {})):
		var index := Footprints.KINDS.find(kind)
		if index >= 0:
			names.append(labels[index])
	return names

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
					follow_camera_enabled = true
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
	if is_instance_valid(settings_center) and settings_center.visible:
		get_viewport().set_input_as_handled()
		return
	if is_instance_valid(ai_world_wizard) and ai_world_wizard.visible:
		if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			ai_world_wizard.close()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		if selection_card.visible and not tile_context.visible and not spawn_species_menu.visible:
			_dismiss_map_selection()
			get_viewport().set_input_as_handled()
			return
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

func _save_slot_info(automatic: bool, preview := false) -> Dictionary:
	var path := _auto_path() if automatic else _save_path()
	var found := FileAccess.file_exists(path)
	var info := {"automatic":automatic,"found":found,"time":FileAccess.get_modified_time(path) if found else 0,"ok":false}
	if found and preview and not tutorial_active:
		var data:Variant=JSON.parse_string(world.save_preview_json(path))
		if data is Dictionary and data.get("ok",false): info.merge(data,true)
	return info

func _latest_info(preview := false) -> Dictionary:
	var manual:=_save_slot_info(false,preview)
	var automatic:=_save_slot_info(true,preview)
	# Equal file timestamps favour the explicitly made manual save.
	if automatic.found and (not manual.found or automatic.time>manual.time): return automatic
	return manual

func _sync_continue_save_entry() -> void:
	if is_instance_valid(_continue_last_world):
		_continue_last_world.visible=not tutorial_active

func _save_slot_caption(info: Dictionary) -> String:
	var label:=_tr("自動存檔","Automatic save") if info.automatic else _tr("手動存檔","Manual save")
	if not info.found: return label+" · "+_tr("尚無存檔","No save")
	var stamp:=Time.get_datetime_string_from_unix_time(int(info.time),true) if int(info.time)>0 else _tr("時間未知","Time unknown")
	# Filesystem time is UTC; mark it explicitly, never pretend it is local.
	var line:=label+" · "+stamp+" UTC"
	if not info.ok: return line+"\n"+_tr("無法讀取預覽；可嘗試另一個槽位或上一份存檔。","Preview unavailable; try another slot or its previous revision.")
	var scene: String={"valley":_tr("雙谷糧約","Two-Valley"),"civilization":_tr("文明紀事","Chronicle")}.get(info.get("scenario",""),_tr("世界","World"))
	return line+"\n"+(_tr("%s · %d × %d · Tick %s · %d 人／%d 部落","%s · %d × %d · Tick %s · %d residents / %d tribes") % [scene,int(info.width),int(info.height),str(info.tick),int(info.residents),int(info.tribes)])

func _refresh_save_overview() -> void:
	if tutorial_active or not is_instance_valid(_save_slot_summary): return
	var manual:=_save_slot_info(false,true)
	var automatic:=_save_slot_info(true,true)
	var latest:=automatic if automatic.found and (not manual.found or automatic.time>manual.time) else manual
	_save_slot_summary.text=_save_slot_caption(manual)+"\n\n"+_save_slot_caption(automatic)+"\n\n"+_tr("預覽不代表存檔已完整驗證；讀取會替換未儲存的目前世界，且保持暫停。","Preview is not full validation; loading replaces the unsaved world and stays paused.")
	_restore_latest_save_button.disabled=not latest.found or not latest.ok
	_restore_latest_save_button.text=_tr("讀取最新自動存檔","Load latest autosave") if latest.automatic and latest.found else _tr("讀取最新手動存檔","Load latest manual save") if latest.found else _tr("讀取最新存檔","Load latest save")

func _open_save_overview() -> void:
	if tutorial_active or not is_instance_valid(settings_center) or not debug_mcp.pending.is_empty() or ai_world_wizard.visible: return
	settings_center.open("save",active_section)

func _request_latest_save() -> void:
	if tutorial_active or not settings_center.visible or settings_center.page!="save" or not debug_mcp.pending.is_empty(): return
	var info:=_latest_info(true)
	if not info.found or not info.ok:
		_refresh_save_overview()
		return
	var generation:=debug_world_generation
	settings_center.request_action(_save_slot_caption(info),func():
		if tutorial_active or generation!=debug_world_generation: return
		var current:=_save_slot_info(info.automatic,false)
		if not current.found or current.time!=info.time:
			message=_tr("存檔已變更，請重新開啟存檔頁確認。","The save changed. Review the saves again before loading.")
			_update_readout()
			return
		var path:=_auto_path() if info.automatic else _save_path()
		var error:String=world.read_save_confirmed(path,str(info.fingerprint))
		if error.is_empty(): _finish_loaded(bool(info.automatic))
		elif error=="save_changed": message=_tr("存檔內容已變更，請重新開啟存檔頁確認。","The save content changed. Review the saves again before loading.")
		else: message=_tr("無法讀取所選存檔，原世界未被替換。","Could not read the selected save; current world unchanged.")
		_update_readout())

func _reset_autosave_clock() -> void:
	auto_last_tick = int(ui_snapshot.get("tick", 0))
	auto_last_ms = Time.get_ticks_msec()

func _autosave_status() -> String:
	if ui_snapshot.get("civilization") is Dictionary:
		return _tr("文明示範暫停自動存檔；手動儲存可保留記憶。", "Civilization autosave is off; save manually to keep memories.")
	if ui_snapshot.get("valley") is Dictionary:
		return _tr("雙谷示範暫停自動存檔；手動儲存可保留糧約紀錄。", "Valley autosave is off. Save manually to keep its field notes.")
	if world_title_code == "residential":
		return _tr("住宅示範已暫停自動存檔；如要保留，請自行按「儲存」。", "Autosave is paused in the housing demo. Choose Save to keep it.")
	return auto_notice

func _sync_autosave_note() -> void:
	if is_instance_valid(auto_note):
		auto_note.text = _autosave_status()

func _maybe_autosave() -> void:
	if tutorial_active or world_title_code == "residential" or ui_snapshot.get("valley") is Dictionary or ui_snapshot.get("civilization") is Dictionary:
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
	_sync_continue_save_entry()

func _finish_loaded(automatic: bool) -> void:
	_after_world_change()
	world_title_code="valley" if ui_snapshot.get("valley") is Dictionary else "civilization" if ui_snapshot.get("civilization") is Dictionary else ""
	_set_paused(true,"loaded")
	message=_tr("自動存檔已載入。","Autosave loaded.") if automatic else _tr("已載入存檔。編輯歷史已重置。","Loaded. Edit history was reset.")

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
			_finish_loaded(true)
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
	_sync_continue_save_entry()
	if is_instance_valid(settings_center) and settings_center.visible and settings_center.page=="save": _refresh_save_overview()
	_update_readout()

func _load_save(previous: bool) -> void:
	if tutorial_active:
		message = _tr("練習不讀寫正式存檔。離開教學後再試。", "Practice does not read or write game saves. Leave the lesson first.")
		_update_readout()
		return
	var error: String = world.read_save(_save_path(), previous)
	if error.is_empty():
		_finish_loaded(false)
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
		welcome_host.show()
		tutorial_panel.show_welcome()
		_sync_welcome_dock()

func _dismiss_tutorial_welcome() -> void:
	var preferences := ConfigFile.new()
	preferences.load(_tutorial_preferences_path())
	preferences.set_value("tutorial", "seen", true)
	# This preference contains one Boolean; no world or credential is written.
	preferences.save(_tutorial_preferences_path())

func _open_tutorial() -> void:
	if is_instance_valid(settings_center) and settings_center.visible: settings_center.close()
	if not tutorial_active:
		welcome_host.show()
		tutorial_panel.show_welcome()
		_sync_welcome_dock()
	else:
		_tutorial_sync()

func _set_tutorial_sidebar() -> void:
	hud_settings.visible = not tutorial_active
	_tutorial_notice.visible = tutorial_active
	_sync_welcome_dock()
	_update_time_title()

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
	if is_instance_valid(control_window) and control_window.detached: control_window.dock()
	if is_instance_valid(ai_transcript_window): ai_transcript_window.close()
	atlas.resident_layer.reset_residents()
	var practice: Object = ClassDB.instantiate("GenesisWorld")
	if practice == null or not practice.begin_tutorial() or not practice.set_player_mode(Mode.EDITOR):
		return false
	_practice_previous = {
		"world": world, "mode": mode, "paused": paused, "pause_reason": _pause_reason, "region": region, "selected": selected, "full_map": full_map,
		"selection": selection, "follow": follow_id, "follow_camera": follow_camera_enabled, "turn": atlas.turn,
		"world_view_pose": world_atlas.capture_view_pose(),
		"zoom": atlas.zoom, "grid": atlas.show_grid, "speed": speed_index,
		"auto_notice": auto_notice, "auto_tick": auto_last_tick, "auto_ms": auto_last_ms,
		"hud_section": active_section, "hud_more": active_more, "world_title": world_title_code,
		"tools": [tool_select.selected, terrain_select.selected, resource_select.selected,
			species_select.selected, radius_input.value, elevation_input.value, amount_input.value,
			density_input.value, seed_input.text, width_input.value, height_input.value],
	}
	world_atlas.cancel_camera_motion()
	_set_paused(true)
	tutorial_active = true
	tutorial_panel.reparent(map_stage, false)
	map_stage.move_child(tutorial_panel, 1)
	full_map = false
	world = practice
	mode = Mode.EDITOR
	region = Vector2i.ZERO
	selected = INVALID
	selection = Rect2i()
	drag_start = INVALID
	follow_id = 0
	speed_index = 0
	_reset_pacing()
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
	tutorial_panel.hide()
	tutorial_panel.reparent(welcome_host, false)
	full_map = _practice_previous.full_map
	world = _practice_previous.world
	mode = _practice_previous.mode
	region = _practice_previous.region
	selected = _practice_previous.selected
	selection = _practice_previous.selection
	drag_start = INVALID
	follow_id = _practice_previous.follow
	follow_camera_enabled = _practice_previous.follow_camera
	speed_index = _practice_previous.speed
	_reset_pacing()
	atlas.turn = _practice_previous.turn
	atlas.zoom = _practice_previous.zoom
	atlas.show_grid = _practice_previous.grid
	atlas._pose()
	auto_notice = _practice_previous.auto_notice
	auto_last_tick = _practice_previous.auto_tick
	auto_last_ms = _practice_previous.auto_ms
	active_section = _practice_previous.hud_section
	active_more = _practice_previous.hud_more
	world_title_code = _practice_previous.world_title
	var was_paused: bool = _practice_previous.paused
	var original_pause: String = _practice_previous.pause_reason
	var tools: Array = _practice_previous.tools
	var world_view_pose: Dictionary = _practice_previous.world_view_pose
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
	_set_paused(true,original_pause if was_paused else "manual")
	message = _tr("已回到原本的世界與玩家模式；遊戲暫停中。", "Back in your original world and player mode. The game is paused.")
	tutorial_panel.hide()
	_refresh()
	world_atlas.restore_view_pose(world_view_pose)

func _smoke() -> void:
	# The headless display defaults to 64×64; match the interactive viewport.
	get_tree().root.size = Vector2i(1120, 720)
	await get_tree().process_frame
	await get_tree().process_frame
	archive_override = ProjectSettings.globalize_path("user://smoke-%s-%s.sqlite3" % [OS.get_process_id(), Time.get_ticks_usec()])
	tutorial_preferences_override = archive_override + ".tutorial.cfg"
	hud_preferences_override = archive_override + ".hud.cfg"
	_maybe_show_launch_tutorial()
	if not tutorial_panel.visible:
		push_error("GENESIS_SMOKE_FAIL: beginner welcome missing on a fresh launch")
		get_tree().quit(1)
		return
	tutorial_panel.hide()
	var failure: String = await OverviewSmoke.exercise(self)
	if failure.is_empty():
		failure = await CameraMotionSmoke.exercise(self)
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
		failure = await ResidentialSmoke.exercise(self)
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
		failure = await TailnetProviderSmoke.exercise(self)
	if failure.is_empty():
		failure = await CampaignSmoke.exercise(self)
	if failure.is_empty():
		failure = await TutorialSmoke.exercise(self)
	if failure.is_empty():
		failure = await HudSmoke.run(self)
	if failure.is_empty():
		failure = await DisplaySceneSmoke.exercise(self)
	if failure.is_empty():
		failure = await FullscreenTypographySmoke.exercise(self)
	if failure.is_empty():
		failure = await DisplayDensitySmoke.exercise(self)
	if failure.is_empty():
		failure = await ResidentIndoorSmoke.exercise(self)
	if failure.is_empty():
		failure = ResidentAIPresentationSmoke.exercise()
	if failure.is_empty():
		failure = await LlamaCppProfileSmoke.exercise(self)
	if failure.is_empty():
		failure = await ResidentMotionSmoke.exercise(self)
	if failure.is_empty():
		failure = await ModeContinuitySmoke.exercise(self)
	if failure.is_empty():
		failure = await ChronicleSmoke.exercise(self)
	if failure.is_empty():
		failure = BattleVisualSmoke.exercise(self)
	for preferences: String in [tutorial_preferences_override, hud_preferences_override]:
		if FileAccess.file_exists(preferences):
			DirAccess.remove_absolute(preferences)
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
