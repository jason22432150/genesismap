extends SceneTree
## Isolated native scene; actual graphical proof complements headless fallback.
var app: Control
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func settle(frames := 8) -> void:
	for i in range(frames): await process_frame

func check(ok: bool, label: String) -> void:
	if not ok: failures.append(label)

func pointer_click(button: Control) -> void:
	var viewport := button.get_viewport()
	var at := button.get_global_transform_with_canvas() * (button.size*0.5)
	var press := InputEventMouseButton.new()
	press.button_index=MOUSE_BUTTON_LEFT
	press.position=at
	press.global_position=at
	press.pressed=true
	viewport.push_input(press,true)
	await process_frame
	press=press.duplicate() as InputEventMouseButton
	press.pressed=false
	viewport.push_input(press,true)
	await settle()

func _run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	var toggle = app.find_child("ControlWindowToggle",true,false)
	if toggle == null:
		push_error("P07-T17 missing independent-window toggle")
		quit(1)
		return
	if DisplayServer.get_name() == "headless":
		check(toggle.disabled and not app.control_window.detached,"headless fallback")
		check(app.map_stage.visible and app.hud_panel.get_parent() != app.control_window.content,"fallback maintains original layout")
		_finish()
		return
	check(app.world.begin_valley_demo(),"create isolated valley")
	app._after_world_change()
	app._show_hud_section("residents")
	app.world_atlas.focus_tile(Vector2i(28,22),true,22.0)
	await settle()
	var world_id: int = app.world.get_instance_id()
	var generation: int = app.debug_world_generation
	var original_parent: Node = app.hud_panel.get_parent()
	var journal_parent: Node = app.valley_journal.get_parent()
	var original_chronicle_parent: Node = app.chronicle_panel.get_parent()
	var pose: Array = [app.world_atlas.center,app.world_atlas.zoom]
	var original_map: Rect2 = app.map_stage.get_global_rect()
	var original_embed: bool = root.gui_embed_subwindows
	var collapsed: bool = app.hud_collapsed
	var tick: int = int(app.ui_snapshot.tick)
	var panel_id: int = app.hud_panel.get_instance_id()
	var journal_id: int = app.valley_journal.get_instance_id()
	toggle.pressed.emit()
	await settle(12)
	var window = app.control_window
	check(window.detached and window.visible and not window.is_embedded() and window.get_window_id()!=root.get_window_id(),"real distinct native window")
	check(root.gui_embed_subwindows == original_embed and not window.exclusive and not window.transient,"no global embed/modality change")
	check(app.hud_panel.get_window() == window and app.valley_journal.get_window() == window and app.chronicle_panel.get_window()==window,"original control nodes moved")
	check(app.hud_panel.get_instance_id()==panel_id and app.valley_journal.get_instance_id()==journal_id,"no duplicate controls")
	check(app.map_stage.visible and app.map_stage.get_global_rect().size.x > original_map.size.x,"main map expanded")
	check(app.run_button.get_window()==window and app.step_button.get_window()==window and app.speed_select.get_window()==window and app.mode_select.get_window()==window and app.hud_settings.get_window()==window,"original world toolbar moved, not duplicated")
	var dock_button=app.find_child("ControlWindowDock",true,false)
	check(dock_button!=null and dock_button.is_visible_in_tree(),"explicit secondary re-dock affordance")
	check([app.world_atlas.center,app.world_atlas.zoom]==pose and app.world.get_instance_id()==world_id and app.debug_world_generation==generation and int(app.ui_snapshot.tick)==tick,"detach preserves world/camera/tick")
	await pointer_click(window._buttons.controls)
	check(window.page=="controls" and app.hud_scroll.is_visible_in_tree() and app.active_section=="residents","real detached native pointer selects controls")
	await pointer_click(app.hud_navigation.category_buttons.map)
	check(app.active_section=="map","real detached native pointer changes original page")
	await pointer_click(app.hud_navigation.category_buttons.residents)
	check(app.active_section=="residents","real detached native pointer restores original page")
	var registry = app.debug_mcp.reg
	registry.lookup()
	check(registry.nodes.get("TabResidents")==app.hud_navigation.category_buttons.residents and registry.types.get("WizardUnlimitedLocal")=="human_only","MCP reaches originals, protected stable")
	window.select_page("journal")
	window.size=Vector2i(1120,820)
	await settle(12)
	check(app.valley_journal.is_visible_in_tree() and app.hud_panel.is_visible_in_tree(),"wide secondary simultaneously shows controls and journal")
	var visible_controls: Rect2=app.hud_scroll.get_global_rect().intersection(window._controls_scroll.get_global_rect())
	check(visible_controls.size.y>=70.0,"wide selected-page controls remain visibly usable, not hidden by navigation")
	var map_rect: Rect2=app.map_stage.get_global_rect()
	window.size=Vector2i(630,500)
	await settle(12)
	check(app.valley_journal.is_visible_in_tree() and not app.hud_panel.is_visible_in_tree() and app.run_button.is_visible_in_tree(),"narrow secondary uses tabs but keeps original world control row")
	for i in range(6):
		app.world.advance_ticks(60)
		app._refresh()
		await settle(2)
	check(app.map_stage.get_global_rect()==map_rect and [app.world_atlas.center,app.world_atlas.zoom]==pose,"secondary resize and events never shift map")
	check(app.valley_journal.filtered_rounds.size()==6,"real journal history survives")
	app.valley_journal.set_filter("local")
	await settle()
	var filtered: Array = app.valley_journal.filtered_rounds.duplicate()
	app.settings_center.open("ai",app.active_section)
	await settle()
	check(window.gui_disable_input,"secondary input disabled during settings modal")
	registry.lookup()
	check(not registry.run("invoke",{"id":"ControlWindowControls"},true).ok,"MCP cannot operate detached page under settings modal")
	app.settings_center.close()
	await settle()
	check(not window.gui_disable_input,"modal restored secondary input")
	app.ai_world_wizard.open()
	await settle()
	check(window.gui_disable_input,"wizard blocks detached input")
	app.ai_world_wizard.close()
	await settle()
	check(not window.gui_disable_input,"wizard restores detached input")
	app.debug_mcp.prompt.popup_centered()
	await settle()
	check(window.gui_disable_input,"native confirmation protects detached controls")
	app.debug_mcp.prompt.hide()
	await settle()
	check(not window.gui_disable_input,"native confirmation close restores input")
	app._toggle_language()
	app._set_hud_text_size(true)
	await settle(12)
	window.select_page("controls")
	await settle()
	check(app.hud_scroll.is_visible_in_tree() and window.content.size.x>=300,"large English controls after language rebuild")
	registry.lookup()
	check(registry.nodes.get("TabResidents")==app.hud_navigation.category_buttons.residents,"MCP re-resolves rebuilt controls")
	check(registry.nodes.get("RunPause")==app.run_button and app.run_button.get_window()==window and app.hud_settings.get_window()==window,"language rebuild keeps unique original toolbar in secondary")
	window.select_page("journal")
	await settle()
	check(app.valley_journal.is_visible_in_tree() and app.valley_journal.filtered_rounds==filtered,"language and text setting preserves journal")
	if DisplayServer.get_screen_count()>1:
		var target_screen: int = (window.current_screen+1)%DisplayServer.get_screen_count()
		var rect: Rect2i = DisplayServer.screen_get_usable_rect(target_screen)
		window.position=rect.position+Vector2i(30,50)
		await settle(24)
		check(window.current_screen==target_screen,"native control window movable to another screen")
		print("CONTROL_WINDOW_TWO_SCREENS_OK")
	var args := OS.get_cmdline_user_args()
	if args.size()==1:
		# Capture the approved normal Chinese layout, extended to twelve real
		# offline seasons; graphics only, never a model connection.
		if not app.chinese: app._toggle_language()
		app._set_hud_text_size(false)
		window.size=Vector2i(1120,900)
		for i in range(6):
			app.world.advance_ticks(60)
			app._refresh()
			await settle(2)
		filtered=app.valley_journal.filtered_rounds.duplicate()
		check(filtered.size()==12,"capture actual 12 retained seasons")
		window.select_page("journal")
		await settle(12)
		check(app.hud_panel.is_visible_in_tree() and app.valley_journal.is_visible_in_tree(),"wide capture shows original controls and journal together")
		await RenderingServer.frame_post_draw
		var main_image := root.get_texture().get_image()
		var secondary_image = window.get_texture().get_image()
		check(not main_image.is_empty() and main_image.save_png(args[0].path_join("主視窗.png"))==OK,"capture native map framebuffer")
		check(not secondary_image.is_empty() and secondary_image.save_png(args[0].path_join("控制中心.png"))==OK,"capture native control framebuffer")
		window.size=Vector2i(800,880)
		await settle(12)
		check(not app.hud_panel.is_visible_in_tree() and app.valley_journal.is_visible_in_tree() and app.run_button.is_visible_in_tree(),"compact control page keeps toolbar and journal")
		await RenderingServer.frame_post_draw
		var compact_image = window.get_texture().get_image()
		check(not compact_image.is_empty() and compact_image.save_png(args[0].path_join("控制中心-窄版.png"))==OK,"capture compact native control framebuffer")
	window.close_requested.emit()
	await settle(12)
	check(app.run_button.get_window()==root and app.mode_select.get_window()==root and app.hud_settings.get_window()==root,"world toolbar restored once")
	check(not window.detached and not window.visible and app.hud_panel.get_parent()==original_parent and app.valley_journal.get_parent()==journal_parent and app.chronicle_panel.get_parent()==original_chronicle_parent,"native close safe redock")
	check(app.hud_collapsed==collapsed and app.valley_journal.filtered_rounds==filtered and app.world.get_instance_id()==world_id and app.debug_world_generation==generation and [app.world_atlas.center,app.world_atlas.zoom]==pose,"redock preserves original state")
	app.control_window_toggle.pressed.emit()
	await settle(12)
	check(window.detached and app.world.get_instance_id()==world_id,"reopen same window")
	var dock_control=app.find_child("ControlWindowDock",true,false)
	if dock_control!=null: await pointer_click(dock_control)
	else: window.dock()
	await settle()
	check(not window.detached,"repeat explicit redock is safe")
	_finish()

func _finish() -> void:
	for failure in failures: push_error("CONTROL_WINDOW_FAIL: " + failure)
	if failures.is_empty(): print("GENESIS_CONTROL_WINDOW_OK")
	quit(0 if failures.is_empty() else 1)
