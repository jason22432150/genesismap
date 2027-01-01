extends SceneTree
## One real game run, headless for regression and graphical for screenshot evidence.
var scene: Control
var destination := ""
func _initialize() -> void:
	call_deferred("_run")

func _shot(file: String) -> void:
	if destination.is_empty():
		return
	for _frame in range(4):
		await process_frame
	await RenderingServer.frame_post_draw
	var image_data := root.get_texture().get_image()
	if image_data == null or image_data.is_empty() or image_data.save_png(destination.path_join(file)) != OK:
		_fail("Cannot save rendered frame " + file)
	else:
		print("CAPTURED ", file)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [3, 4]:
		_fail("Need three private loopback model endpoints")
		return
	if args.size() == 4:
		destination = args[3]
		if DisplayServer.get_name() == "headless":
			_fail("Screenshot requires a real display")
			return
	scene = load("res://main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	scene.tutorial_panel.skip.pressed.emit()
	scene._set_mode(scene.Mode.GOD)
	scene._set_paused(true)
	for i in range(3):
		var id := "chronicle-%d" % i
		var model := "chronicle-model-%d" % i
		var url := "http://127.0.0.1:%s/v1/chat/completions" % args[i]
		if not scene.world.set_ai_profile(id, url, model, false).is_empty():
			_fail("Could not configure test model")
			return
	scene._refresh()
	var panel: Control = scene.get("chronicle_panel")
	if not is_instance_valid(panel):
		_fail("No actual Chronicle panel")
		return
	panel.open_setup()
	panel.budget.value = 12
	# The same six profile pickers and Start button as the player uses.
	if panel.picks.size() != 6:
		_fail("Six independent playable model slots are required")
		return
	for i in range(6):
		var picker: OptionButton = panel.picks[i]
		var profile := "chronicle-model-%d" % int(i / 2.0)
		var found := false
		for row in range(picker.item_count):
			if picker.get_item_text(row).contains(profile):
				picker.select(row)
				found = true
				break
		if not found:
			_fail("Missing expected model profile " + profile)
			return
	for _frame in range(4):
		await process_frame
	panel.scroll.scroll_vertical = 0
	await _shot("01-six-model-agents.png")
	panel.start.pressed.emit()
	scene.timeline.stop()
	await process_frame
	if scene.paused or scene.mode != scene.Mode.GOD or scene.world.player_mode() != scene.Mode.GOD or scene.ui_snapshot.tribes.size() != 3:
		_fail("Start must actually create living civilization and preserve the player’s God mode")
		return
	var model_scopes := {}
	var model_actions := {}
	var local_after_error := false
	var observed_fallback := false
	var event_actions := {}
	var latest_tick := 0
	for i in range(620):
		scene._run_tick()
		latest_tick = int(scene.ui_snapshot.tick)
		for report: Dictionary in scene._read_ai_status().get("reports", []):
			if report.get("outcome") == "fallback" and int(report.get("tick",0)) >= 150:
				observed_fallback = true
		for event: Dictionary in scene.ui_snapshot.civilization.history:
			event_actions[event.action] = true
			if event.model:
				model_scopes[event.scope] = true
				model_actions[event.action] = true
			elif latest_tick >= 350 and int(event.tick) >= 350:
				local_after_error = true
		if latest_tick in [50, 200, 350, 500]:
			var tab := {50:"people", 200:"history", 350:"nations", 500:"history"}[latest_tick] as String
			panel.show_tab(tab)
			if latest_tick == 50:
				panel._locate() # exercise actual biography follow control
				var person_id := int(panel.selected_resident)
				for r: Dictionary in scene.ui_snapshot.residents:
					if int(r.id) == person_id:
						scene.world_atlas.fit_world()
						scene.world_atlas.focus_tile(Vector2i(r.x,r.y), true, 22.0)
						break
				scene.selected = scene.INVALID
				scene._update_readout()
			else:
				scene.follow_id = 0
				scene.selected = scene.INVALID
				scene._refresh()
				scene.world_atlas.fit_world()
				scene.world_atlas.focus_tile(Vector2i(30,30), true, 42.0)
			if latest_tick == 200:
				panel.model_only.button_pressed = true
				panel.render()
			elif latest_tick >= 350:
				panel.model_only.button_pressed = false
				panel.render()
			await _shot({50:"02-life-and-bonds.png", 200:"03-civilization-history.png", 350:"04-nations.png", 500:"05-living-world.png"}[latest_tick])
		if i % 2 == 0:
			await create_timer(0.02).timeout
	print("CHRONICLE verified simulation ticks=", latest_tick, " model scopes=", model_scopes, " model action kinds=", model_actions, " all observed action kinds=", event_actions)
	if latest_tick < 500 or model_scopes.size() != 2 or model_actions.size() < 3 or event_actions.size() < 5 or not local_after_error or not observed_fallback:
		_fail("Simulation did not produce sufficiently distinct real decisions, development, and fallback")
		return
	print("GENESIS_CHRONICLE_REAL_MODELS_OK")
	quit(0)

func _fail(reason: String) -> void:
	push_error("GENESIS_CHRONICLE_FAIL: " + reason)
	quit(1)
