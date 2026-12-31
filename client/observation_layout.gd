extends HBoxContainer
## One geometry owner for the docked workspace. Content changes never choose
## widths; explicit presets, splitter drags and window resize do.
signal custom_split_selected
signal workspace_changed
signal preset_selected(key: String)
const Shell = preload("res://hud_shell.gd")
const MIN_MAP := 240.0
const MIN_JOURNAL := 330.0
const MAX_JOURNAL := 2400.0
const DIVIDER_WIDTH := 14.0
const DEFAULT_FRACTION := 0.50
const WIDE_FRACTION := 0.65
const COMPACT_WINDOW := 900
const PRESETS := ["balanced","map","observe","custom"]
var map: Control
var host: Control
var divider: Control
var right_frame: VBoxContainer
var right_tabs: HBoxContainer
var ai_panel: Control
var ai_open := false
var _journal_available := false
var _right_buttons: Dictionary = {}
var _last_tab := ""
var _chinese := true
var _rail_mode := false
var left_divider: Control
var chronicle: Control
var left: Control
var workspace: HBoxContainer
var selector: OptionButton
var preset := "balanced"
var custom_left := 0.0
var custom_right := 0.0
var _open := false
var _wide := false
var _chapter := false
var _rail := false
var _detached := false
var _left_min := 272.0
var _rail_min := 92.0
var _fraction := DEFAULT_FRACTION
var _legacy_valley := false
var _dragging: Control
var _laying_out := false

func setup(map_stage: Control, journal_host: Control) -> void:
	name = "ObservationLayout"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation",6)
	map = map_stage
	host = journal_host
	divider = _make_divider("ObservationDivider")
	add_child(divider)
	right_frame=VBoxContainer.new()
	right_frame.name="WorkspaceObservationDock"
	right_frame.add_theme_constant_override("separation",4)
	right_frame.size_flags_vertical=Control.SIZE_EXPAND_FILL
	add_child(right_frame)
	right_tabs=HBoxContainer.new()
	right_tabs.name="WorkspaceObservationTabs"
	right_tabs.add_theme_constant_override("separation",4)
	right_frame.add_child(right_tabs)
	host.size_flags_vertical=Control.SIZE_EXPAND_FILL
	host.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	right_frame.add_child(host)
	right_frame.hide()
	resized.connect(_layout)
	get_window().size_changed.connect(_layout)
	host.hide()
	divider.hide()

func attach_ai(panel: Control, callback: Callable) -> void:
	ai_panel=panel
	ai_panel.hide()
	right_frame.add_child(ai_panel)
	for key in ["journal","chronicle","ai"]:
		var button:=Button.new()
		button.name={"journal":"ObservationTabJournal","chronicle":"ObservationTabChronicle","ai":"ObservationTabAI"}[key]
		button.text={"journal":"手札","chronicle":"文明紀事","ai":"AI"}[key]
		button.clip_text=true
		button.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
		button.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		button.custom_minimum_size=Vector2(44,32)
		button.pressed.connect(callback.bind(key))
		right_tabs.add_child(button)
		_right_buttons[key]=button
	_last_tab=""
	_sync_right_tabs()
	localize(true)


func set_ai(value: bool) -> void:
	if ai_open==value: return
	ai_open=value
	_layout()


func set_journal_available(value: bool) -> void:
	_journal_available=value
	if _right_buttons.has("journal"): _right_buttons.journal.disabled=not value


func _sync_right_tabs() -> void:
	var active_key:="ai" if ai_open else ("chronicle" if _chapter else "journal")
	if active_key==_last_tab: return
	_last_tab=active_key
	for key in _right_buttons:
		Shell.dock_tab_style(_right_buttons[key],key==active_key)


func setup_workspace(body: HBoxContainer, hud: Control, chapter: Control) -> void:
	workspace = body
	left = hud
	chronicle = chapter
	left_divider = _make_divider("WorkspaceLeftDivider")
	body.add_child(left_divider)
	body.move_child(left_divider,left.get_index()+1)
	body.resized.connect(_layout)
	_layout()

func _make_divider(id: String) -> Control:
	var grip := Control.new()
	grip.name = id
	grip.custom_minimum_size.x = DIVIDER_WIDTH
	grip.mouse_filter = Control.MOUSE_FILTER_STOP
	grip.mouse_default_cursor_shape = Control.CURSOR_HSIZE
	grip.draw.connect(_draw_divider.bind(grip))
	grip.resized.connect(grip.queue_redraw)
	grip.gui_input.connect(_divider_input.bind(grip))
	grip.visibility_changed.connect(func():
		if not grip.is_visible_in_tree() and _dragging == grip:
			_finish_drag())
	return grip

func restore(config: ConfigFile) -> void:
	var mode: Variant = config.get_value("workspace","preset","balanced")
	var a: Variant = config.get_value("workspace","left",0.0)
	var b: Variant = config.get_value("workspace","right",0.0)
	if typeof(mode)==TYPE_STRING and mode in PRESETS: preset=mode
	if typeof(a) in [TYPE_FLOAT,TYPE_INT] and is_finite(float(a)) and float(a)>=272 and float(a)<=1000: custom_left=float(a)
	if typeof(b) in [TYPE_FLOAT,TYPE_INT] and is_finite(float(b)) and float(b)>=MIN_JOURNAL and float(b)<=MAX_JOURNAL: custom_right=float(b)
	if preset=="custom" and custom_left==0.0 and custom_right==0.0: preset="balanced"
	_layout()

func store(config: ConfigFile) -> void:
	config.set_value("workspace","preset",preset)
	config.set_value("workspace","left",custom_left)
	config.set_value("workspace","right",custom_right)

func bind_selector(control: OptionButton, chinese: bool) -> void:
	selector=control
	selector.allow_reselect=true
	selector.item_selected.connect(_choose)
	localize(chinese)

func _choose(index: int) -> void:
	if index<0 or index>=3: return
	preset=PRESETS[index]
	custom_left=0.0
	custom_right=0.0
	_legacy_valley=false
	var was_wide:=_wide
	_wide=false
	_sync_selector()
	if was_wide: custom_split_selected.emit()
	preset_selected.emit(preset)
	_layout()
	workspace_changed.emit()

func _sync_selector() -> void:
	if is_instance_valid(selector): selector.select(PRESETS.find(preset))

func set_left_state(rail: bool, detached: bool, minimum: float, rail_width: float, rail_mode := false) -> void:
	_rail_mode=rail_mode
	_rail=rail
	_detached=detached
	_left_min=minimum
	_rail_min=rail_width
	_layout()

func set_journal(enabled: bool, wide: bool) -> void:
	if _open==enabled and _wide==wide: return
	_open=enabled
	_wide=wide
	_layout()

func set_chronicle(enabled: bool) -> void:
	if _chapter==enabled: return
	_chapter=enabled
	_layout()

func reset_fraction() -> void:
	# A freshly created valley retains its original collapsed-rail observation
	# default unless the user already selected a different workspace.
	_fraction=DEFAULT_FRACTION
	_legacy_valley=preset=="balanced" and custom_right==0.0
	_layout()

func _min_map() -> float:
	return maxf(MIN_MAP,map.get_combined_minimum_size().x)

func _window_width() -> float:
	return float(get_window().size.x)

func _left_target(w: float) -> float:
	if preset=="custom" and custom_left>0.0: return custom_left
	var balanced:=clampf(w*0.125+140.0+(80.0 if _rail_mode else 0.0),_left_min,720.0)
	if preset=="map": return _left_min
	return balanced

func _right_target(w: float, available: float) -> float:
	if _wide and not _chapter and not ai_open: return minf(MAX_JOURNAL,available*WIDE_FRACTION)
	if preset=="custom" and custom_right>0.0: return custom_right
	if _open and not _chapter and not ai_open and _legacy_valley and _rail: return minf(MAX_JOURNAL,available*_fraction)
	if preset=="map": return MIN_JOURNAL
	if preset=="observe": return minf(MAX_JOURNAL,w*0.45)
	return clampf(w*0.20+136.0,MIN_JOURNAL,800.0)

func _available() -> float:
	if is_instance_valid(workspace):
		var reserved:=0.0 if _detached else left.custom_minimum_size.x+(DIVIDER_WIDTH if not _rail else 0.0)+float(workspace.get_theme_constant("separation"))*(1.0 if _rail else 2.0)
		return maxf(1.0,workspace.size.x-reserved-DIVIDER_WIDTH-2.0*float(get_theme_constant("separation")))
	return maxf(1.0,size.x-DIVIDER_WIDTH-2.0*float(get_theme_constant("separation")))

func _left_reserve(right_width: float) -> float:
	# At compact widths the right page replaces the map; reserve its readable
	# minimum rather than the hidden map minimum. At desktop widths preserve
	# a map and right dock simultaneously whenever possible.
	if (_open or _chapter or ai_open) and _window_width()<COMPACT_WINDOW:
		return MIN_JOURNAL+DIVIDER_WIDTH+2.0*float(workspace.get_theme_constant("separation"))
	return MIN_MAP+DIVIDER_WIDTH+48.0+(right_width+DIVIDER_WIDTH if (_open or _chapter or ai_open) else 0.0)

func _layout() -> void:
	if _laying_out or not is_instance_valid(map): return
	_laying_out=true
	var w:=_window_width()
	if is_instance_valid(left):
		left_divider.visible=not _detached and not _rail
		if _detached:
			left.custom_minimum_size.x=0.0
		elif _rail:
			left.custom_minimum_size.x=_rail_min
		else:
			# Reserve a real central viewport and minimum right pane before
			# assigning larger left widths; do not erase the user's preference.
			var reserve:=_left_reserve(MIN_JOURNAL)
			var cap:=maxf(_left_min,workspace.size.x-reserve)
			left.custom_minimum_size.x=clampf(_left_target(w),_left_min,cap)
	var active:=(_open or _chapter or ai_open) and not _detached
	var available:=_available()
	var compact:=w<COMPACT_WINDOW or available<_min_map()+MIN_JOURNAL
	var split:=active and not compact
	map.visible=not (active and compact)
	divider.visible=split
	right_frame.visible=active
	right_tabs.visible=not (_open and not _chapter and not ai_open and split and get_window().size.y<800)
	right_frame.size_flags_horizontal=Control.SIZE_EXPAND_FILL if active and compact else Control.SIZE_FILL
	host.visible=_open and not _chapter and not ai_open and not _detached
	host.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	host.custom_minimum_size.x=0
	var wanted:=clampf(_right_target(w,available),MIN_JOURNAL,maxf(MIN_JOURNAL,available-_min_map())) if split else 0.0
	right_frame.custom_minimum_size.x=wanted
	if is_instance_valid(chronicle):
		chronicle.custom_minimum_size.x=0
		if not _detached and chronicle.get_parent()==right_frame:
			chronicle.size_flags_horizontal=Control.SIZE_EXPAND_FILL
			chronicle.size_flags_vertical=Control.SIZE_EXPAND_FILL
	if is_instance_valid(ai_panel): ai_panel.visible=ai_open and not _detached
	_sync_right_tabs()
	_sync_tab_captions(wanted if split else available)
	divider.queue_redraw()
	if is_instance_valid(left_divider): left_divider.queue_redraw()
	_laying_out=false

func _sync_tab_captions(width: float) -> void:
	for key in _right_buttons:
		var button:Button=_right_buttons[key]
		var full: String={"journal":"手札","chronicle":"文明紀事","ai":"AI"}[key] if _chinese else {"journal":"Notes","chronicle":"Chronicle","ai":"AI"}[key]
		var compact:bool=width>0 and width<430 and key=="chronicle"
		var next: String=("紀事" if _chinese else "History") if compact else full
		if button.text!=next: button.text=next
		button.tooltip_text=full

func localize(chinese: bool) -> void:
	_chinese=chinese
	_sync_tab_captions(right_frame.size.x)
	if is_instance_valid(divider): divider.tooltip_text="拖曳調整右側寬度" if chinese else "Drag to resize right pane"
	if is_instance_valid(left_divider): left_divider.tooltip_text="拖曳調整控制面板寬度" if chinese else "Drag to resize controls"
	if is_instance_valid(selector) and (selector.item_count!=4 or selector.get_item_text(0)!=("管理" if chinese else "Manage")):
		selector.clear()
		for label in (["管理","探索","觀察","自訂布局"] if chinese else ["Manage","Explore","Observe","Custom layout"]): selector.add_item(label)
		selector.set_item_disabled(3,true)
		selector.tooltip_text="管理：控制與資訊並排；探索：地圖優先；觀察：手札優先。拖曳分隔線可自訂。" if chinese else "Manage: controls and information; Explore: map first; Observe: notes first. Drag splitters to customize."
		_sync_selector()

func _draw_divider(grip: Control) -> void:
	var at:=grip.size*0.5
	grip.draw_line(Vector2(at.x,0),Vector2(at.x,grip.size.y),Shell.LINE,2.0)
	var handle:=Rect2(at-Vector2(6,36),Vector2(12,72))
	grip.draw_rect(handle,Shell.SELECT if _dragging==grip else Shell.CONTROL)
	grip.draw_rect(handle,Shell.SELECT_LINE,false,1.0)
	for offset in [-7.0,0.0,7.0]:
		grip.draw_line(at+Vector2(-3,offset),at+Vector2(3,offset),Shell.LIME,1.7)

func _divider_input(event: InputEvent, grip: Control) -> void:
	if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT:
		if event.pressed and grip.is_visible_in_tree(): _dragging=grip
		elif _dragging==grip: _finish_drag()
		grip.queue_redraw()
		grip.accept_event()
	elif event is InputEventMouseMotion and _dragging==grip:
		if not (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
			_finish_drag()
		else:
			var actual_right:=right_frame.size.x
			if preset!="custom":
				custom_left=left.custom_minimum_size.x if not _rail else _left_target(_window_width())
				custom_right=clampf(actual_right if (_open or _chapter or ai_open) else _right_target(_window_width(),_available()),MIN_JOURNAL,MAX_JOURNAL)
			preset="custom"
			_legacy_valley=false
			if grip==left_divider:
				var reserve:=_left_reserve(maxf(MIN_JOURNAL,actual_right))
				custom_left=clampf(left.custom_minimum_size.x+event.relative.x,_left_min,minf(1000.0,maxf(_left_min,workspace.size.x-reserve)))
			else:
				custom_right=clampf(actual_right-event.relative.x,MIN_JOURNAL,minf(MAX_JOURNAL,maxf(MIN_JOURNAL,_available()-_min_map())))
			var was_wide:=_wide
			_wide=false
			if was_wide: custom_split_selected.emit()
			_sync_selector()
			_layout()
		grip.accept_event()

func _finish_drag() -> void:
	if not is_instance_valid(_dragging): return
	var old:=_dragging
	_dragging=null
	old.queue_redraw()
	if preset=="custom": workspace_changed.emit()

func _notification(what: int) -> void:
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT or what==NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_finish_drag()
