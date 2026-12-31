extends Window
## One native secondary viewport hosting the original live controls. The root
## keeps its normal embedded dialogs; no second simulation or model scheduler.
const Shell = preload("res://hud_shell.gd")
var app: Control
var content: Control
var detached := false
var supported := false
var page := "controls"
var _slots := {}
var _buttons := {}
var _homes: Array = []
var _toolbar_homes: Array = []
var _world_toolbar: HFlowContainer
var _controls_scroll: ScrollContainer
var _header_scroll: ScrollContainer
var _prior_hud_min := Vector2.ZERO
var _dock_button: Button
var _heading: Label
var _world_caption: Label
var _wide_layout := false
var _status: Label
var _empty_journal: Label
var _empty_chronicle: Label
var _modal_notice: Label
var _last_focus: WeakRef
var _prior_scroll := Vector2i.ZERO
var _journal_anchor := {}
var _chronicle_scroll := Vector2i.ZERO
var _last_size := Vector2i.ZERO
var _last_position := Vector2i.ZERO
var _transition := false
var _serial := 0

func setup(owner: Control) -> void:
	app = owner
	name = "NativeControlWindow"
	# Godot 4.4 permits per-window native rendering when configured while
	# hidden. Never touch the main window's gui_embed_subwindows setting.
	hide()
	supported = DisplayServer.get_name() != "headless" and DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS)
	force_native = true
	transient = false
	exclusive = false
	gui_embed_subwindows = true
	min_size = Vector2i(560, 420)
	preload("res://display_density.gd").configure(self)
	close_requested.connect(dock)
	gui_focus_changed.connect(app._track_sidebar_focus)
	size_changed.connect(_resize_controls)
	dpi_changed.connect(_resize_controls)
	var background := ColorRect.new()
	background.color = Color("#131c17")
	background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margins := MarginContainer.new()
	add_child(margins)
	margins.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for edge in ["left","right","top","bottom"]: margins.add_theme_constant_override("margin_"+edge,12)
	content = margins
	var outer := app._column(margins) as VBoxContainer
	_header_scroll=ScrollContainer.new()
	_header_scroll.name="ControlHeaderScroll"
	_header_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.follow_focus=true
	outer.add_child(_header_scroll)
	var top := PanelContainer.new()
	top.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	top.add_theme_stylebox_override("panel",Shell.panel_style("toolbar"))
	_header_scroll.add_child(top)
	var top_body := app._column(top) as VBoxContainer
	var heading_row := app._row(top_body) as HBoxContainer
	_heading = app._label("",19,Shell.GOLD)
	_heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_heading.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	heading_row.add_child(_heading)
	_dock_button = app._button("",dock,"ControlWindowDock")
	_dock_button.custom_minimum_size.y=38
	heading_row.add_child(_dock_button)
	_world_caption=app._label("",14,Shell.MUTED)
	top_body.add_child(_world_caption)
	_world_toolbar=HFlowContainer.new()
	_world_toolbar.add_theme_constant_override("h_separation",6)
	_world_toolbar.add_theme_constant_override("v_separation",4)
	top_body.add_child(_world_toolbar)
	_status = app._label("",15,app.MINT)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	top_body.add_child(_status)
	var bar := HFlowContainer.new()
	top_body.add_child(bar)
	for key in ["controls","journal","chronicle"]:
		var b: Button = app._button("", select_page.bind(key), "ControlWindow"+key.capitalize())
		b.custom_minimum_size.y = 42
		bar.add_child(b)
		_buttons[key] = b
	var panes := HBoxContainer.new()
	panes.size_flags_vertical=Control.SIZE_EXPAND_FILL
	panes.add_theme_constant_override("separation",8)
	outer.add_child(panes)
	for key in ["controls","journal","chronicle"]:
		var slot := VBoxContainer.new()
		slot.size_flags_vertical = Control.SIZE_EXPAND_FILL
		slot.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slot.size_flags_stretch_ratio = 0.85 if key=="controls" else 1.15
		panes.add_child(slot)
		_slots[key] = slot
	# Guarantee the full control column remains reachable even at the minimum
	# window height, without stealing the hand scroll or resizing the map.
	_controls_scroll=ScrollContainer.new()
	_controls_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_controls_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	_controls_scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL
	_controls_scroll.follow_focus=true
	_slots.controls.add_child(_controls_scroll)
	_empty_journal = app._panel_hint(_slots.journal, "")
	_empty_chronicle = app._panel_hint(_slots.chronicle, "")
	_modal_notice = app._panel_hint(outer, "")
	_modal_notice.hide()
	localize()
	_sync_pages()
	app.settings_center.visibility_changed.connect(sync_modal)
	app.ai_world_wizard.visibility_changed.connect(sync_modal)
	app.debug_mcp.prompt.visibility_changed.connect(sync_modal)
	content.resized.connect(_resize_controls)

func _tr(zh: String, en: String) -> String:
	return app._tr(zh,en)

func localize() -> void:
	title = _tr("GenesisMap 控制中心", "GenesisMap Control Center")
	_heading.text = _tr("獨立控制中心", "Control center")
	_world_caption.text = _tr("世界控制 · 兩窗同步", "World controls · shared world")
	_dock_button.text = _tr("重新停駐", "Re-dock")
	_buttons.controls.text = _tr("控制", "Controls")
	_buttons.journal.text = _tr("觀察手札", "Field notes")
	_buttons.chronicle.text = _tr("文明紀事", "Chronicle")
	_empty_journal.text = _tr("目前沒有開啟雙谷觀察手札；可從主窗的手札按鈕重新開啟。", "No Two-Valley field notes open. Use Journal in the main window to reopen them.")
	_empty_chronicle.text = _tr("選擇文明紀事可開啟原本的文明記錄或 AI 開局設定。", "Open Chronicle for the original civilization history or AI setup.")
	_modal_notice.text = _tr("主窗正在確認操作；完成或取消後恢復控制。", "The main window is confirming an action. Complete or cancel it to resume controls.")

func can_detach() -> bool:
	return supported and not app.tutorial_active and not app.settings_center.visible and not app.ai_world_wizard.visible and app.debug_mcp.pending.is_empty()

func toggle() -> void:
	if detached: dock()
	else: detach()

func detach() -> void:
	if detached or _transition or not can_detach(): return
	_transition = true
	_serial += 1
	var focus := app.get_viewport().gui_get_focus_owner()
	_last_focus = weakref(focus) if _moved_control(focus) else app._sidebar_focus
	_capture_scroll()
	_homes.clear()
	_prior_hud_min=app.hud_scroll.custom_minimum_size
	for node in [app.hud_panel,app.valley_journal,app.chronicle_panel]:
		_homes.append([node,node.get_parent(),node.get_index(),node.size_flags_vertical,node.size_flags_horizontal])
	detached = true
	app._close_tile_context()
	app.observation_layout.set_journal(false,false)
	for i in _homes.size():
		var node: Control = _homes[i][0]
		node.reparent(_controls_scroll if i==0 else _slots[["controls","journal","chronicle"][i]],false)
		node.size_flags_vertical = Control.SIZE_EXPAND_FILL
		node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	app.hud_scroll.custom_minimum_size.y=maxf(_prior_hud_min.y,140.0)
	app.valley_journal.set_detached(true)
	borrow_toolbar()
	app._sync_sidebar()
	var host := app.get_window()
	var screen := clampi(host.current_screen,0,maxi(0,DisplayServer.get_screen_count()-1))
	var bounds := DisplayServer.screen_get_usable_rect(screen)
	if _last_size == Vector2i.ZERO:
		size = Vector2i(1060,820).min(bounds.size).max(min_size)
		position = bounds.position + (bounds.size-size)/2
	else:
		size = _last_size
		# Preserve a position on any currently attached monitor, otherwise
		# fall back to the primary window's usable screen.
		var visible_on_screen := false
		for screen_id in DisplayServer.get_screen_count():
			if DisplayServer.screen_get_usable_rect(screen_id).has_point(_last_position): visible_on_screen = true
		position = _last_position if visible_on_screen else bounds.position+(bounds.size-size)/2
	page = "journal" if app.valley_journal.visible else ("chronicle" if app.chronicle_panel.visible else "controls")
	var previous = _last_focus.get_ref() if _last_focus != null else null
	if is_instance_valid(previous):
		if app.hud_panel.is_ancestor_of(previous): page="controls"
		elif app.chronicle_panel.is_ancestor_of(previous): page="chronicle"
	_sync_pages()
	show()
	# Native driver may not support a separate OS window (e.g. embedding).
	if is_embedded() or get_window_id() == host.get_window_id():
		_transition = false
		supported = false
		dock()
		return
	_transition = false
	_resize_controls()
	app._sync_observation_layout()
	app._sync_control_window_toggle()
	update_status(app._read_ai_status())
	sync_modal()
	_restore_focus.call_deferred(_serial,true)

func dock() -> void:
	if not detached or _transition: return
	_transition = true
	_serial += 1
	_last_size = size
	_last_position = position
	var focus := gui_get_focus_owner()
	if _moved_control(focus): _last_focus = weakref(focus)
	_capture_scroll()
	_hide_popups(content)
	restore_toolbar()
	for record in _homes:
		var node: Control = record[0]
		if is_instance_valid(node) and is_instance_valid(record[1]):
			node.reparent(record[1],false)
			record[1].move_child(node,mini(record[2],record[1].get_child_count()-1))
			node.size_flags_vertical = record[3]
			node.size_flags_horizontal = record[4]
	_homes.clear()
	app.hud_scroll.custom_minimum_size=_prior_hud_min
	app.valley_journal.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	app.valley_journal.set_detached(false)
	detached = false
	hide()
	gui_disable_input = false
	_transition = false
	app._sync_sidebar()
	app._sync_observation_layout()
	app._apply_hud_fonts(app._hud_text_scale())
	app._sync_control_window_toggle()
	_restore_focus.call_deferred(_serial,false)

func _moved_control(node: Node) -> bool:
	return is_instance_valid(node) and (app.hud_panel.is_ancestor_of(node) or app.valley_journal.is_ancestor_of(node) or app.chronicle_panel.is_ancestor_of(node) or app.time_panel.is_ancestor_of(node) or node==app.mode_select or node==app.hud_settings)

func borrow_toolbar() -> void:
	if not detached or not _toolbar_homes.is_empty(): return
	# Move the original world controls exactly once. Root keeps the live title,
	# tick and pause readout, map and map tools; no duplicate command buttons.
	for node in [app.time_panel,app.mode_select,app.hud_settings]:
		_toolbar_homes.append([node,node.get_parent(),node.get_index()])
	for record in _toolbar_homes:
		record[0].reparent(_world_toolbar,false)

func restore_toolbar() -> void:
	for record in _toolbar_homes:
		if is_instance_valid(record[0]) and is_instance_valid(record[1]):
			record[0].reparent(record[1],false)
			record[1].move_child(record[0],mini(record[2],record[1].get_child_count()-1))
	_toolbar_homes.clear()

func _capture_scroll() -> void:
	_prior_scroll = Vector2i(app.hud_scroll.scroll_horizontal,app.hud_scroll.scroll_vertical)
	_chronicle_scroll = Vector2i(app.chronicle_panel.scroll.scroll_horizontal,app.chronicle_panel.scroll.scroll_vertical)
	_journal_anchor = app.valley_journal._capture_anchor()

func _restore_focus(serial: int, to_window: bool) -> void:
	await get_tree().process_frame
	if _serial != serial or detached != to_window: return
	app.hud_scroll.scroll_horizontal = _prior_scroll.x
	app.hud_scroll.scroll_vertical = _prior_scroll.y
	app.chronicle_panel.scroll.scroll_horizontal = _chronicle_scroll.x
	app.chronicle_panel.scroll.scroll_vertical = _chronicle_scroll.y
	app.valley_journal._restore_scroll(_journal_anchor)
	if _has_modal(): return
	var focus = _last_focus.get_ref() if _last_focus != null else null
	if is_instance_valid(focus) and focus.is_visible_in_tree() and focus.focus_mode != Control.FOCUS_NONE:
		focus.grab_focus()
	elif detached:
		_buttons[page].grab_focus()
	elif app.hud_collapsed:
		app.hud_expand.grab_focus()
	elif app.control_window_toggle.is_visible_in_tree():
		app.control_window_toggle.grab_focus()
	elif is_instance_valid(app._workspace_tools_toggle) and app._workspace_tools_toggle.is_visible_in_tree():
		app._workspace_tools_toggle.grab_focus()
	else:
		app.run_button.grab_focus()

func select_page(key: String) -> void:
	if not detached or gui_disable_input or not _slots.has(key): return
	page = key
	if key=="journal" and app.valley_journal.eligible() and not app.valley_journal.visible: app.valley_journal.toggle()
	if key=="chronicle" and not app.chronicle_panel.visible: app.chronicle_panel.toggle()
	_sync_pages()

func _sync_pages() -> void:
	if not is_instance_valid(content): return
	# Wide independent display keeps both observation panes visible. On
	# compact windows the same original nodes switch pages, never duplicate.
	_wide_layout = size.x>=980 and content.size.x>=650.0
	var observation := _wide_layout and page in ["controls","journal"]
	_slots.controls.custom_minimum_size.x = 272.0 if observation else 0.0
	_slots.journal.custom_minimum_size.x = 330.0 if observation else 0.0
	for key in _slots:
		_slots[key].visible = page==key or (observation and key in ["controls","journal"])
		Shell.style_button(_buttons[key],"selected" if page==key else "plain")
	_empty_journal.visible = not app.valley_journal.visible
	_empty_chronicle.visible = not app.chronicle_panel.visible
	app._sync_valley_summary_dedup()

func content_changed() -> void:
	if detached and not _transition: _sync_pages()

func update_status(state: Dictionary) -> void:
	if not detached: return
	var profiles: Array = state.get("profiles",[])
	var agents: Array = state.get("agents",[])
	var external := 0
	var paused_count := 0
	for agent: Dictionary in agents:
		if agent.get("external",false): external+=1
		if agent.get("paused",false): paused_count+=1
	var value := _tr("AI · %d 個連線／%d 個外部代理／%d 個暫停 · 有限 %d/%d", "AI · %d profiles / %d external agents / %d paused · limited %d/%d") % [profiles.size(),external,paused_count,int(state.get("limited_attempts",0)),int(state.get("attempt_limit",100))]
	if _status.text != value: _status.text=value

func _has_modal() -> bool:
	return app.settings_center.visible or app.ai_world_wizard.visible or app.debug_mcp.prompt.visible or not app.debug_mcp.pending.is_empty()

func _hide_popups(node: Node) -> void:
	for child in node.get_children(true):
		if child is Popup: child.hide()
		elif not child is SubViewport: _hide_popups(child)

func sync_modal() -> void:
	app._sync_control_window_toggle()
	if not detached: return
	var block := _has_modal()
	if block and not gui_disable_input:
		_hide_popups(content)
		app.get_window().grab_focus()
	gui_disable_input = block
	_modal_notice.visible = block

func font_scale() -> float:
	return app._effective_hud_text_scale(mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN])

func _resize_controls() -> void:
	if not detached or not is_instance_valid(content): return
	theme = Shell.make_theme(app.hud_large_text,font_scale())
	app._resize_label_tree(content,font_scale())
	app._restyle_hud_navigation(font_scale())
	var extended: bool=app.hud_font_size>app.HUD_DEFAULT_FONT_SIZE
	_header_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if extended else ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if extended else ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.custom_minimum_size.y=minf(210.0,maxf(80.0,size.y*0.38)) if extended else 0.0
	_sync_pages()

func _unhandled_key_input(event: InputEvent) -> void:
	if not detached or gui_disable_input or not event is InputEventKey or not event.pressed or event.echo: return
	if app.mode == app.Mode.EDITOR and not app.tutorial_active and event.keycode == KEY_Z and event.is_command_or_control_pressed():
		if event.shift_pressed: app._redo()
		else: app._undo()
		set_input_as_handled()
