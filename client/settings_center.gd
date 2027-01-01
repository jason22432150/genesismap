extends ColorRect
## Independent settings workspace. Original controls are borrowed, not copied;
## their handlers, native state, MCP IDs and session credentials stay original.
const Shell = preload("res://hud_shell.gd")
const KEYS := ["general","display","controls","world","ai","save","advanced","help"]
var app: Control
var panel: PanelContainer
var header: Label
var subtitle: Label
var body: Container
var nav: BoxContainer
var nav_scroll: ScrollContainer
var _title_scroll: ScrollContainer
var _header_icon: TextureRect
var content_scroll: ScrollContainer
var pages: Dictionary = {}
var buttons: Dictionary = {}
var links: Dictionary = {}
var footer: Label
var close_button: Button
var confirm_box: VBoxContainer
var confirm_label: Label
var confirm_button: Button
var cancel_action: Button
var _action: Callable
var _borrowed: Array = []
var _focus_modes: Dictionary = {}
var _sizing: Array = []
var _labels: Array = []
var _return_focus: WeakRef
var page := "general"
var previous_section := ""
var switching := false
var _narrow := false
var _resize_queued := false
var _grid: Control
var _advanced: Control
var content_host: VBoxContainer
var _nav_original: Dictionary = {}
const NAV_ICONS := {"general":"settings","display":"observe","controls":"map","world":"land","ai":"residents","save":"resource","advanced":"build","help":"more"}

func setup(owner: Control) -> void:
	app=owner
	name="SettingsCenter"
	color=Color(0.025,0.045,0.033,0.88)
	mouse_filter=Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel=PanelContainer.new()
	panel.add_theme_stylebox_override("panel",Shell.panel_style())
	add_child(panel)
	var outer := app._column(panel) as VBoxContainer
	outer.add_theme_constant_override("separation",10)
	var top := app._row(outer) as HBoxContainer
	_header_icon=TextureRect.new()
	_header_icon.texture=Shell.icon_texture("settings")
	_header_icon.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
	_header_icon.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_header_icon.custom_minimum_size=Vector2(44,44)
	_header_icon.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	top.add_child(_header_icon)
	_title_scroll=ScrollContainer.new()
	_title_scroll.name="SettingsTitleScroll"
	_title_scroll.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_title_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_title_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	top.add_child(_title_scroll)
	var titles := app._column(_title_scroll) as VBoxContainer
	titles.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	header=app._label("",28,Shell.INK)
	header.add_theme_font_override("font",Shell._font(true))
	header.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	titles.add_child(header)
	subtitle=app._label("",16,Shell.MUTED)
	subtitle.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	titles.add_child(subtitle)
	close_button=app._button("",func(): close(),"SettingsCenterClose")
	close_button.custom_minimum_size=Vector2(108,42)
	close_button.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	top.add_child(close_button)
	# BoxContainer.vertical allows a single responsive layout tree; no
	# duplicated controls, only an adaptive nav column/flow.
	body=BoxContainer.new()
	body.size_flags_vertical=Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation",14)
	outer.add_child(HSeparator.new())
	outer.add_child(body)
	nav_scroll=ScrollContainer.new()
	nav_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	nav_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	nav_scroll.follow_focus=true
	body.add_child(nav_scroll)
	nav=BoxContainer.new()
	nav.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	nav.add_theme_constant_override("separation",3)
	nav_scroll.add_child(nav)
	content_scroll=ScrollContainer.new()
	content_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	content_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	content_scroll.follow_focus=true
	content_scroll.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	content_scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL
	content_host=VBoxContainer.new()
	content_host.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	content_host.size_flags_vertical=Control.SIZE_EXPAND_FILL
	body.add_child(content_host)
	content_host.add_child(content_scroll)
	var stack := app._column(content_scroll) as VBoxContainer
	stack.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	for id in KEYS:
		var p := app._column(content_host if id=="ai" else stack) as VBoxContainer
		p.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		if id=="ai":
			p.size_flags_vertical=Control.SIZE_EXPAND_FILL
			p.hide()
		pages[id]=p
	for id in ["general","display","controls","advanced"]:
		var b := app._button("",select_page.bind(id),"Settings"+id.capitalize()) as Button
		b.custom_minimum_size.y=42
		b.clip_text=true
		buttons[id]=b
		nav.add_child(b)
	var guide := app._label("",16,Shell.MUTED) as Label
	guide.name="SettingsControlsGuide"
	guide.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	pages.controls.add_child(guide)
	var wizard := app._button("",_launch_wizard,"SettingsStartWizard") as Button
	wizard.custom_minimum_size.y=42
	Shell.style_button(wizard,"plain")
	wizard.icon=Shell.icon_texture("observe")
	wizard.add_theme_constant_override("icon_max_width",22)
	wizard.clip_text=true
	wizard.alignment=HORIZONTAL_ALIGNMENT_LEFT
	wizard.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	nav.add_child(wizard)
	links.wizard=wizard
	confirm_box=app._column(outer)
	confirm_box.size_flags_vertical=Control.SIZE_EXPAND_FILL
	confirm_label=app._label("",18,Shell.GOLD)
	confirm_label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	confirm_box.add_child(confirm_label)
	var confirm_row := app._equal_row(confirm_box) as HBoxContainer
	cancel_action=app._button("",_cancel_confirm,"SettingsCancelAction")
	confirm_button=app._button("",_confirm,"SettingsConfirmAction")
	for b in [cancel_action,confirm_button]:
		b.custom_minimum_size.y=44
		confirm_row.add_child(b)
	Shell.style_button(confirm_button,"primary")
	confirm_box.hide()
	footer=app._label("",16,Shell.MUTED)
	footer.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	footer.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	footer.max_lines_visible=2
	footer.custom_minimum_size.y=46
	outer.add_child(footer)
	resized.connect(_resize)
	_relabel()
	_resize()
	hide()
	set_process(false)

func _tr(zh: String,en: String) -> String:
	return app._tr(zh,en)

func _caption(id: String) -> String:
	return {
		"general":_tr("一般","General"),"display":_tr("顯示","Display"),
		"controls":_tr("操作","Controls"),"world":_tr("世界","World"),
		"ai":_tr("AI 模型","AI models"),"save":_tr("存檔","Saves"),
		"advanced":_tr("進階","Advanced"),"help":_tr("教學","Tutorial")
	}[id]

func _relabel() -> void:
	close_button.text=_tr("返回遊戲","Back to game")
	close_button.icon=Shell.icon_texture("close")
	close_button.add_theme_constant_override("icon_max_width",18)
	for id in buttons:
		buttons[id].text=_caption(id)
		buttons[id].tooltip_text=_caption(id)
	pages.controls.get_node("SettingsControlsGuide").text=_tr("視角與格線使用原有操作。保留地圖編輯與居民等即時工具於遊戲 HUD。","These are the original camera and grid controls. Map editing and residents remain in the game HUD.")
	links.wizard.text=_tr("六步 AI 嚮導","AI six-step setup")
	links.wizard.tooltip_text=_tr("開始 AI 世界 · 六步嚮導","Start AI World · six-step setup")
	cancel_action.text=_tr("取消操作","Cancel action")
	confirm_button.text=_tr("確認並執行","Confirm action")

func _resize() -> void:
	if not is_instance_valid(panel): return
	var wanted:=Vector2(size.x-48,size.y-48)
	var extended: bool=app.hud_font_size>app.HUD_DEFAULT_FONT_SIZE
	_title_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if extended else ScrollContainer.SCROLL_MODE_DISABLED
	subtitle.visible=not (page=="ai" and size.y<850 and extended)
	_title_scroll.custom_minimum_size.y=(72.0 if page=="ai" and size.y<850 else minf(160.0,maxf(80.0,size.y*0.24))) if extended else 0.0
	panel.size=wanted.max(Vector2(300,240))
	panel.position=(size-panel.size)*0.5
	_narrow=wanted.x<760
	_header_icon.visible=not _narrow and size.y>=720
	body.vertical=_narrow
	nav.vertical=not _narrow
	nav_scroll.custom_minimum_size.x=0 if _narrow else (216 if panel.size.x>=1400 else 180)
	nav_scroll.custom_minimum_size.y=64 if _narrow else 0
	nav_scroll.size_flags_horizontal=Control.SIZE_EXPAND_FILL if _narrow else Control.SIZE_FILL
	nav_scroll.size_flags_vertical=Control.SIZE_FILL if _narrow else Control.SIZE_EXPAND_FILL
	for b in buttons.values():
		b.custom_minimum_size.x=136 if _narrow else (190 if panel.size.x>=1400 else 154)
		b.custom_minimum_size.y=42 if _narrow or size.y<850 else 50
		b.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	links.wizard.custom_minimum_size.x=136 if _narrow else (190 if panel.size.x>=1400 else 154)
	# Keep the rail reachable if the viewport is shorter than the full nav.
	nav_scroll.queue_sort()
	body.queue_sort()
	if not _resize_queued:
		_resize_queued=true
		_settle_size.call_deferred()

func _settle_size() -> void:
	await get_tree().process_frame
	_resize_queued=false
	if not is_instance_valid(panel): return
	var wanted:=Vector2(size.x-48,size.y-48).max(Vector2(300,240))
	panel.size=wanted
	panel.position=(size-panel.size)*0.5
	panel.modulate.a=1.0

func _borrow(node: Control, parent: Container) -> void:
	_borrowed.append([node,node.get_parent(),node.get_index(),node.visible,node.size_flags_vertical,node.size_flags_horizontal])
	node.reparent(parent,false)
	node.show()
	_enlarge(node)

func _enlarge(node: Node) -> void:
	if node is Control:
		if node is BaseButton or node is LineEdit or node is SpinBox:
			_sizing.append([node,node.custom_minimum_size])
			node.custom_minimum_size.y=maxf(node.custom_minimum_size.y,40)
		if node is Label:
			_labels.append([node,node.autowrap_mode,node.has_theme_font_size_override("font_size"),node.get_theme_font_size("font_size")])
			# A horizontal field caption must reserve its natural width.
			# Wrapped labels have a one-pixel minimum in Godot; the expanding
			# input consumes the row, then glyph wrapping inflates row height.
			# Only vertical prose/headings may wrap; horizontal overflow remains
			# reachable through the existing content scrollbar.
			if node.get_parent() is HBoxContainer:
				node.autowrap_mode=TextServer.AUTOWRAP_OFF
			elif not node.autowrap_mode:
				node.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
			var minimum: int=Shell.font_pixels(16,app._hud_text_scale())
			if node.get_theme_font_size("font_size") < minimum:
				node.add_theme_font_size_override("font_size",minimum)
	for child in node.get_children():
		if child is Control:
			_enlarge(child)

func sync_typography(font_scale: float) -> void:
	var minimum := Shell.font_pixels(16,font_scale)
	for record in _labels:
		var label: Label=record[0]
		if is_instance_valid(label) and label.get_theme_font_size("font_size")<minimum:
			label.add_theme_font_size_override("font_size",minimum)

func _suspend(node: Node) -> void:
	# Native popup Windows (including the MCP consent dialog) retain their
	# own input/focus boundary; never disable their confirmation controls.
	if node==self or node is Window or node is SubViewport: return
	if node is Control and node.focus_mode!=Control.FOCUS_NONE:
		var id:=node.get_instance_id()
		if not _focus_modes.has(id): _focus_modes[id]=[weakref(node),node.focus_mode]
		node.focus_mode=Control.FOCUS_NONE
	for child in node.get_children(true): _suspend(child)

func _restore_focus() -> void:
	for record in _focus_modes.values():
		var node=record[0].get_ref()
		if is_instance_valid(node): node.focus_mode=record[1]
	_focus_modes.clear()
	var previous = _return_focus.get_ref() if _return_focus!=null else null
	_return_focus=null
	if is_instance_valid(previous) and previous.is_visible_in_tree() and previous.focus_mode!=Control.FOCUS_NONE:
		previous.grab_focus()
	elif is_instance_valid(app.hud_settings) and app.hud_settings.is_visible_in_tree():
		app.hud_settings.grab_focus()

func _focusable(node: Node, result: Array[Control]) -> void:
	if node is Control and not node.is_visible_in_tree(): return
	if node is Control and node.focus_mode==Control.FOCUS_ALL and not(node is BaseButton and node.disabled) and not(node is LineEdit and not node.editable):
		result.append(node)
	for child in node.get_children(): _focusable(child,result)

func _input(event: InputEvent) -> void:
	if not visible or not event is InputEventKey or not event.pressed: return
	_suspend(app)
	if event.keycode==KEY_TAB:
		var options: Array[Control]=[]
		_focusable(panel,options)
		if not options.is_empty():
			var i:=options.find(get_viewport().gui_get_focus_owner())
			options[posmod(i+(-1 if event.shift_pressed else 1),options.size())].grab_focus()
		get_viewport().set_input_as_handled()
	elif event.keycode==KEY_ESCAPE and not event.echo:
		if confirm_box.visible: _cancel_confirm()
		else: close()
		get_viewport().set_input_as_handled()
	else:
		var focus:=get_viewport().gui_get_focus_owner()
		if not is_instance_valid(focus) or not is_ancestor_of(focus):
			close_button.grab_focus()
			get_viewport().set_input_as_handled()

func open(id: String, restore_section: String) -> void:
	if visible:
		select_page(id)
		return
	if app.tutorial_active or not app.debug_mcp.pending.is_empty() or app.ai_world_wizard.visible: return
	app._close_tile_context()
	previous_section=restore_section
	_return_focus=weakref(get_viewport().gui_get_focus_owner()) if get_viewport().gui_get_focus_owner()!=null else weakref(app.hud_settings)
	_relabel()
	# Move the actual original settings groups, not duplicated fields.
	_advanced=app.settings_advanced
	_borrow(_advanced,pages.advanced)
	_borrow(app.settings_general,pages.general)
	_borrow(app.settings_display,pages.display)
	_grid=app.find_child("Grid",true,false)
	for control in [app.camera_nav,app.camera_lens,_grid]:
		if is_instance_valid(control): _borrow(control,pages.controls)
	for id2 in ["world","ai","save","help"]:
		var button: Button=app.more_buttons[id2]
		_nav_original[id2]=[button.icon,button.expand_icon,button.icon_alignment,button.alignment,button.text,button.tooltip_text,button.has_theme_constant_override("icon_max_width"),button.get_theme_constant("icon_max_width")]
		_borrow(button,nav)
		buttons[id2]=button
		_borrow(app.more_tabs[id2],pages[id2])
	app.more_tabs.ai.size_flags_vertical=Control.SIZE_EXPAND_FILL
	app.ai_panel.set_workspace(true)
	_relabel()
	_borrow(app.campaign_panel.game_rules,pages.world)
	for i in range(KEYS.size()): nav.move_child(buttons[KEYS[i]],i)
	_suspend(app)
	panel.modulate.a=0.0
	show()
	body.show()
	confirm_box.hide()
	select_page(id)
	_resize()
	set_process(true)

func select_page(id: String) -> void:
	if not KEYS.has(id) or not visible: return
	if confirm_box.visible: return
	page=id
	if id=="save": app._refresh_save_overview()
	var group: String=id
	if page!="ai":
		app.ai_panel._discard_model_catalog()
		app.ai_panel._clear_credential()
	for key in pages: pages[key].visible=key==group
	content_scroll.visible=id!="ai"
	for key in buttons:
		var button: Button=buttons[key]
		button.icon=Shell.icon_texture(NAV_ICONS[key])
		button.expand_icon=true
		button.icon_alignment=HORIZONTAL_ALIGNMENT_LEFT
		button.alignment=HORIZONTAL_ALIGNMENT_LEFT
		button.add_theme_constant_override("icon_max_width",22)
		_style_workspace_nav(button,key==id)
	header.text=_tr("設定中心","Settings center")+" · "+_caption(id)
	subtitle.text=_tr("變更僅影響對應設定；遊戲時間保持原狀。","Changes affect only their settings; simulation keeps its current run state.")
	switching=true
	app.active_section="more" if id in ["world","ai","save","help"] else "settings"
	if app.active_section=="more": app.active_more=id
	app.hud_navigation.set_active(app.active_section)
	Shell.style_button(app.hud_settings,"selected" if app.active_section=="settings" else "plain")
	for key in app.hud_sections:
		if key=="settings":
			app.hud_sections[key].visible=app.active_section=="settings"
		else:
			app.hud_sections[key].visible=key==app.active_section
	# Other More panes are now modal pages; their legacy visibility may
	# differ and must be reset to the selected page.
	for key in app.more_tabs: app.more_tabs[key].visible=key==id
	switching=false
	content_scroll.scroll_horizontal=0
	content_scroll.scroll_vertical=0
	if id=="display" and is_instance_valid(app.hud_text_size_select):
		content_scroll.ensure_control_visible.call_deferred(app.hud_text_size_select)
	buttons[id].grab_focus()
	_resize()

# A list item, not a boxed button. A gold edge remains a distinct shape
# cue even without colour; focus keeps the existing contrasting outline.
func _style_workspace_nav(button: Button, selected: bool) -> void:
	Shell.style_button(button,"selected" if selected else "plain")
	for state in ["normal","hover","pressed","hover_pressed","disabled"]:
		var style: StyleBoxFlat=button.get_theme_stylebox(state).duplicate()
		style.set_border_width_all(0)
		style.border_width_left=4 if selected else 0
		style.border_color=Shell.GOLD
		style.bg_color=Color("#34372B") if selected else (Shell.CLEAR if state=="normal" else Shell.CONTROL)
		style.set_corner_radius_all(4)
		button.add_theme_stylebox_override(state,style)
	for state in ["font_color","font_hover_color","font_pressed_color","font_hover_pressed_color","font_focus_color"]:
		button.add_theme_color_override(state,Shell.GOLD if selected else Shell.INK)

func _process(_delta: float) -> void:
	var note: String=app._tr("遊戲已暫停。","Simulation paused.") if app.paused else app._tr("遊戲仍在執行；返回遊戲可控制時間。","Simulation is running; return to control time.")
	if not app.message.is_empty(): note+=" · "+app.message
	if footer.text!=note: footer.text=note

func close(restore_section := true) -> void:
	if not visible: return
	_action=Callable()
	confirm_box.hide()
	body.show()
	var had_key: bool=not app.ai_panel.credential.text.is_empty()
	app.ai_panel._clear_credential()
	if had_key:
		app.message=_tr("未儲存的金鑰草稿已清除；其餘連線欄位保留。","Unsaved key draft cleared; other connection fields retained.")
	app.ai_panel.set_workspace(false)
	for id in _nav_original:
		var button: Button=buttons[id]
		var original: Array=_nav_original[id]
		button.icon=original[0]
		button.expand_icon=original[1]
		button.icon_alignment=original[2]
		button.alignment=original[3]
		button.text=original[4]
		button.tooltip_text=original[5]
		if original[6]: button.add_theme_constant_override("icon_max_width",original[7])
		else: button.remove_theme_constant_override("icon_max_width")
	_nav_original.clear()
	for record in _sizing:
		if is_instance_valid(record[0]): record[0].custom_minimum_size=record[1]
	_sizing.clear()
	for record in _labels:
		if is_instance_valid(record[0]):
			record[0].autowrap_mode=record[1]
			if record[0].has_meta("hud_base_font_size"):
				record[0].add_theme_font_size_override("font_size",app._hud_font_pixels(int(record[0].get_meta("hud_base_font_size")),app._hud_text_scale()))
			elif record[2]: record[0].add_theme_font_size_override("font_size",record[3])
			else: record[0].remove_theme_font_size_override("font_size")
	_labels.clear()
	for i in range(_borrowed.size()-1,-1,-1):
		var item: Array=_borrowed[i]
		if is_instance_valid(item[0]) and is_instance_valid(item[1]):
			item[0].reparent(item[1],false)
			item[1].move_child(item[0],mini(item[2],item[1].get_child_count()-1))
			item[0].visible=item[3]
			item[0].size_flags_vertical=item[4]
			item[0].size_flags_horizontal=item[5]
	_borrowed.clear()
	for id in ["world","ai","save","help"]: buttons.erase(id)
	hide()
	set_process(false)
	_restore_focus()
	app._apply_hud_text_size()
	if restore_section:
		app._show_more_tab(app.active_more)
		app._show_hud_section(previous_section)

func request_action(caption: String, callback: Callable) -> void:
	if not visible or confirm_box.visible: return
	_action=callback
	body.hide()
	confirm_box.show()
	confirm_label.text=_tr("確認「%s」？此操作可能替換尚未儲存的世界。現有手動存檔不會由新世界自動覆寫。","Confirm “%s”? This operation may replace the unsaved world. Starting a world does not automatically overwrite your manual save.") % caption
	cancel_action.grab_focus()

func _cancel_confirm() -> void:
	_action=Callable()
	confirm_box.hide()
	body.show()
	buttons[page].grab_focus()

func _confirm() -> void:
	if not _action.is_valid(): return
	var callback:=_action
	_action=Callable()
	close()
	callback.call()

func _launch_wizard() -> void:
	if app.mode != app.Mode.GOD:
		app.ai_world_wizard.open() # Present the reason without discarding the active settings page.
		return
	close()
	app.ai_world_wizard.open()
