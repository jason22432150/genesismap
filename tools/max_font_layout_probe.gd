extends SceneTree
var app: Control
var failures: Array[String]=[]
func _initialize() -> void: _run.call_deferred()
func check(ok: bool, why: String) -> void:
	if not ok: failures.append(why)
func settle() -> void:
	for i in range(10): await process_frame
func signature() -> Array:
	return [app.map_stage.get_global_rect(),app.overview.get_global_rect(),app.world_atlas.center,app.world_atlas.zoom]
func reachable(control: Control,label: String) -> void:
	if not is_instance_valid(control) or not control.is_visible_in_tree():
		failures.append(label+" not visible")
		return
	var parent:=control.get_parent()
	var scrolls: Array[ScrollContainer]=[]
	while parent!=null and not parent is Window:
		if parent is ScrollContainer: scrolls.append(parent)
		parent=parent.get_parent()
	for pane in scrolls:
		pane.ensure_control_visible(control)
		await settle()
	var viewport:=control.get_viewport().get_visible_rect()
	var rect:=control.get_global_rect()
	check(viewport.grow(2).encloses(rect),label+" outside viewport "+str([rect,viewport]))
	for pane in scrolls:
		check(pane.get_global_rect().grow(2).encloses(rect),label+" cannot scroll fully into view "+str([rect,pane.get_global_rect()]))
func _run() -> void:
	var fixture:=OS.get_environment("GENESIS_WINDOW_TYPOGRAPHY_PROFILE").replace("\\","/").simplify_path().trim_suffix("/")
	var user_path:=ProjectSettings.globalize_path("user://").replace("\\","/").simplify_path().trim_suffix("/")
	if fixture.is_empty() or not fixture.is_absolute_path() or not user_path.to_lower().begins_with(fixture.to_lower()+"/"):
		push_error("Font range probe requires isolated user data")
		quit(1)
		return
	app=load("res://main.tscn").instantiate()
	# Preserve explicit coverage of the raw transcript filter controls.
	app.local_ai_preset=preload("res://local_ai_preset.gd").parse("GENESIS_AI_DIALOGUE_MODE=false\n")
	app.archive_override=ProjectSettings.globalize_path("user://font-range-isolated-%d.sqlite3" % OS.get_process_id())
	app.hud_preferences_override="user://max-layout-profile.cfg"
	app.display_preferences_override="user://max-layout-display.cfg"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_valley_demo(),"valley fixture")
	app._after_world_change()
	app._refresh()
	app.valley_journal.close()
	app._show_hud_section("")
	app._set_hud_font_size(32)
	app._set_hud_text_size(true)
	await settle()
	var before_world: String=app.world.snapshot_json()
	var native:=DisplayServer.get_name()!="headless"
	for zh in [true,false]:
		if app.chinese!=zh: app._toggle_language()
		for dims in [Vector2i(720,600),Vector2i(1120,720),Vector2i(1920,1080)]:
			root.size=dims
			await settle()
			var before:=signature()
			check(root.get_stretch_transform().get_scale().distance_to(Vector2.ONE)<0.01,"main no scale")
			check(app.run_button.get_theme_font_size("font_size")==38,"actual Large38 font")
			for control in [app.run_button,app.step_button,app.speed_select,app.mode_select,app.hud_settings,app.fit_detail_button,app.full_map_button,app.detail_map_button,app.chronicle_toggle_button,app.wizard_start_button,app.journal_map_toggle,app.find_child("WorkspaceToolsToggle",true,false)]:
				if control.is_visible_in_tree(): await reachable(control,"main "+str([zh,dims,control.name]))
			check(signature()==before,"map toolbar scrolling shook map")
			var window_tools=app.find_child("WorkspaceToolsToggle",true,false)
			window_tools.pressed.emit()
			await settle()
			var expanded:=signature()
			for control in [app.control_window_toggle,app.ai_transcript_toggle]:
				await reachable(control,"expanded window tools "+str([zh,dims,control.name]))
			check(signature()==expanded,"expanded toolbar scrolling shook map")
			window_tools.pressed.emit()
			await settle()
			check(signature()==before,"window tools close did not restore map")

			check(root.get_visible_rect().grow(2).encloses(app.map_stage.get_global_rect()),"map stage clipped "+str([zh,dims]))
			app.settings_center.open("display",app.active_section)
			await settle()
			for control in [app.settings_center.close_button,app.hud_font_size_select]: await reachable(control,"settings "+str([zh,dims,control.name]))
			app.settings_center.close()
			await settle()
			app.ai_world_wizard.open()
			await settle()
			for page in [0,1,2,3,4,5]:
				app.ai_world_wizard._show_step(page)
				await settle()
				if page == 1:
					for field in [app.ai_world_wizard.map_pick,app.ai_world_wizard.map_size,app.ai_world_wizard.map_seed,app.ai_world_wizard.find_child("WizardMapReroll",true,false)]:
						await reachable(field,"wizard map "+str([zh,dims,field.name]))
				if page == 2:
					for field in app.ai_world_wizard.species_picks+app.ai_world_wizard.population_picks:
						await reachable(field,"wizard race "+str([zh,dims,field.name]))
				for button in [app.ai_world_wizard.cancel,app.ai_world_wizard.back,app.ai_world_wizard.next,app.ai_world_wizard.finish]:
					if button.is_visible_in_tree(): await reachable(button,"wizard "+str([zh,dims,page,button.name]))
			app.ai_world_wizard.close()
			await settle()
			check(signature()==before,"settings/wizard moved map "+str([zh,dims]))
			if native:
				app.control_window.detach()
				await settle()
				app.control_window.size=dims
				app.ai_transcript_window.toggle()
				await settle()
				app.ai_transcript_window.size=dims
				await settle()
				check(app.control_window.detached and app.ai_transcript_window.visible,"native windows open")
				for control in [app.control_window._dock_button,app.run_button,app.step_button,app.speed_select,app.mode_select]+app.control_window._buttons.values():
					await reachable(control,"control window "+str([zh,dims,control.name]))
				for control in [app.ai_transcript_window._close,app.ai_transcript_window._scope_filter,app.ai_transcript_window._model_filter,app.ai_transcript_window._status_filter,app.ai_transcript_window._order_filter]:
					await reachable(control,"transcript window "+str([zh,dims,control.name]))
				check(app.run_button.get_theme_font_size("font_size")==38,"secondary font shrank")
				for window in [app.control_window,app.ai_transcript_window]: check(window.get_stretch_transform().get_scale().distance_to(Vector2.ONE)<0.01,"secondary scaled")
				app.ai_transcript_window.close()
				app.control_window.dock()
				await settle()
				check(signature()==before,"native window open/dock changed map")
			print("MAX_LAYOUT ",zh," ",dims," native=",native)
	check(app.world.snapshot_json()==before_world,"world state changed")
	for why in failures: print("MAX_LAYOUT_FAIL ",why)
	if failures.is_empty(): print("GENESIS_MAX_FONT_LAYOUT_OK")
	quit(0 if failures.is_empty() else 1)
