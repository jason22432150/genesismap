extends SceneTree
# Actual scene geometry across all navigation routes and dynamic text.
var app: Control
var issues: Array[String] = []
var frame_changes := 0

func _initialize() -> void:
	call_deferred("_run")

func settle() -> void:
	for i in range(4):
		await process_frame

func signature() -> Array:
	var atlas = app.world_atlas
	return [app.hud_panel.get_global_rect(), app.map_stage.get_global_rect(),
		app.overview.get_global_rect(), app.overview.fit_rect(), atlas.get_global_rect(),
		atlas.center, atlas.zoom]

func check_stable(expected: Array, route: String) -> void:
	for i in range(4):
		await process_frame
		var observed := signature()
		if observed != expected:
			frame_changes += 1
			if i == 3:
				issues.append("%s: HUD %s→%s map %s→%s center/zoom %s→%s" % [
					route, expected[0], observed[0], expected[2], observed[2],
					expected.slice(5), observed.slice(5)])
	var canvas := app.get_viewport().get_visible_rect()
	for control in [app.hud_panel, app.map_stage, app.detail_map_button, app.fit_detail_button, app.full_map_button, app.find_child("StartAIWorld",true,false)]:
		if control.is_visible_in_tree() and not canvas.grow(1.0).encloses(control.get_global_rect()):
			issues.append("clipped map/HUD control "+str(control.name)+" at "+route)
	if app.chronicle_panel.visible and not canvas.grow(1.0).encloses(app.chronicle_panel.get_global_rect()):
		issues.append("clipped Chronicle dock at "+route)
	for container in [app.hud_scroll, app.chronicle_panel.scroll]:
		if not container.is_visible_in_tree(): continue
		var hbar: HScrollBar = container.get_h_scroll_bar()
		if hbar.max_value - hbar.page > 1.0 and not hbar.visible:
			issues.append("unreachable wide controls: hidden overflow scroll at "+route+" scroll="+str(container.size)+" hbar="+str([hbar.max_value,hbar.page])+" vbar="+str(container.get_v_scroll_bar().size)+" child="+str(container.get_child(0).size))
	print("LAYOUT ", route, ": sidebar=",app.hud_panel.size.x," min=",app.hud_panel.get_combined_minimum_size().x,
		" scroll=",app.hud_scroll.get_combined_minimum_size().x," sidebar-content=",app.sidebar.get_combined_minimum_size().x," map=",app.overview.size)

func _run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	app._show_hud_section("")
	await settle()
	# No requests: set a synthetic profile alias/ID only.
	var err: String = app.world.set_ai_profile("layout-fixture", "http://127.0.0.1:65534/v1/chat/completions", "model-" + "x".repeat(145), false)
	if not err.is_empty():
		push_error("Cannot create fixture profile: "+err)
		quit(1)
		return
	app._poll_ai_status()
	for dimensions in [Vector2i(1120, 720), Vector2i(1920, 1080)]:
		root.size = dimensions
		await settle()
		app._show_hud_section("")
		app._open_map_detail()
		app.world_atlas.focus_tile(Vector2i(32, 32), true, 20.0)
		await settle()
		var expected := signature()
		print("LAYOUT viewport=",root.get_visible_rect().size," actual=",root.size," detail zoom=",app.world_atlas.zoom)
		for route in ["observe", "map", "residents", "build", "tribes", "more", "settings", ""]:
			app._show_hud_section(route)
			await check_stable(expected, str(dimensions)+" "+route)
		app._show_hud_section("tribes")
		for route in ["economy", "diplomacy"]:
			app._show_tribe_tab(route)
			await check_stable(expected, str(dimensions)+" tribe/"+route)
		app._show_hud_section("more")
		for route in ["world", "save", "ai", "help"]:
			app._show_more_tab(route)
			await check_stable(expected, str(dimensions)+" more/"+route)
		app._show_more_tab("ai")
		app.ai_panel.config_toggle.button_pressed = true
		await check_stable(expected, str(dimensions)+" AI settings")
		var hbar: HScrollBar = app.hud_scroll.get_h_scroll_bar()
		if hbar.max_value - hbar.page > 1:
			app.hud_scroll.scroll_horizontal = roundi(hbar.max_value - hbar.page)
			await check_stable(expected, str(dimensions)+" horizontal overflow scroll")
			if app.hud_scroll.scroll_horizontal < 1:
				issues.append("overflow could not be scrolled")
		app.ai_panel.profile_status.text = "long-" + "M".repeat(600)
		app.ai_panel.profile_feedback.text = "status-" + "M".repeat(500)
		await check_stable(expected, str(dimensions)+" long AI status")
		app._poll_ai_status()
		await check_stable(expected, str(dimensions)+" AI poll")
		app.ai_panel.config_toggle.button_pressed = false
		await check_stable(expected, str(dimensions)+" AI settings collapsed")
		app._show_more_tab("world")
		await check_stable(expected, str(dimensions)+" world after horizontal scroll")
		if app.hud_scroll.scroll_horizontal != 0:
			issues.append("left horizontal scroll not reset for new page")
		app.message = "dynamic status " + "very-long status ".repeat(80)
		app._update_readout()
		await check_stable(expected, str(dimensions)+" long footer status")
		app.message = ""
		app._update_readout()
		await check_stable(expected, str(dimensions)+" short footer status")
		app.ai_world_wizard.open()
		await check_stable(expected, str(dimensions)+" wizard opened")
		for page in [1, 2, 3, 4, 5, 0]:
			app.ai_world_wizard._show_step(page)
			if page == 4:
				for pick in app.ai_world_wizard.role_picks:
					pick.select(1)
					pick.item_selected.emit(1)
			await check_stable(expected, str(dimensions)+" wizard page "+str(page))
		app.ai_world_wizard.close()
		await check_stable(expected, str(dimensions)+" wizard closed")
		app._show_hud_section("")
		await settle()
		# Right dock intentionally resizes the map once; each of its five
		# tabs must retain the split geometry and camera center afterward.
		app.chronicle_panel.open_setup()
		await settle()
		var split := signature()
		if split.slice(5) != expected.slice(5):
			issues.append("Intentional dock split moved detail camera: "+str(dimensions))
		for route in ["history", "people", "nations", "battle", "setup"]:
			app.chronicle_panel.show_tab(route)
			await check_stable(split, str(dimensions)+" chronicle/"+route)
		app.chronicle_panel.show_tab("history")
		app.chronicle_panel.story.text = "m".repeat(600)
		await check_stable(split, str(dimensions)+" chronicle long history")
		app.chronicle_panel.hide()
		await check_stable(expected, str(dimensions)+" dock closed")
	# Repeat the full navigation matrix at each width in English and larger
	# text, so translated labels or font minima cannot reintroduce reflow.
	app._toggle_language()
	app._set_hud_text_size(true)
	for dimensions in [Vector2i(1120, 720), Vector2i(1920, 1080)]:
		root.size = dimensions
		app._show_hud_section("")
		await settle()
		var expected := signature()
		for route in ["observe", "map", "residents", "build", "tribes", "more", "settings", ""]:
			app._show_hud_section(route)
			await check_stable(expected, str(dimensions)+" English-large "+route)
		app._show_hud_section("tribes")
		for route in ["economy", "diplomacy"]:
			app._show_tribe_tab(route)
			await check_stable(expected, str(dimensions)+" English-large tribe/"+route)
		app._show_hud_section("more")
		for route in ["world", "save", "ai", "help"]:
			app._show_more_tab(route)
			await check_stable(expected, str(dimensions)+" English-large more/"+route)
		app._show_more_tab("ai")
		app.ai_panel.config_toggle.button_pressed = true
		await check_stable(expected, str(dimensions)+" English-large AI settings")
		app._poll_ai_status()
		await check_stable(expected, str(dimensions)+" English-large AI poll")
		app.ai_panel.config_toggle.button_pressed = false
		await check_stable(expected, str(dimensions)+" English-large AI collapsed")
		app._open_tutorial()
		await check_stable(expected, str(dimensions)+" English-large tutorial welcome")
		app.tutorial_panel.hide()
		await check_stable(expected, str(dimensions)+" English-large welcome closed")
		app._show_hud_section("")
		await settle()
		app.chronicle_panel.open_setup()
		await settle()
		var split := signature()
		for route in ["history", "people", "nations", "battle", "setup"]:
			app.chronicle_panel.show_tab(route)
			await check_stable(split, str(dimensions)+" English-large chronicle/"+route)
		app.chronicle_panel.hide()
		await check_stable(expected, str(dimensions)+" English-large dock closed")
	for issue in issues:
		print("JITTER: ",issue)
	if not issues.is_empty() or frame_changes != 0:
		push_error("LAYOUT_FAIL: %d route changes, %d changed frame samples" % [issues.size(),frame_changes])
		quit(1)
		return
	print("GENESIS_HUD_LAYOUT_STABILITY_OK")
	quit()
