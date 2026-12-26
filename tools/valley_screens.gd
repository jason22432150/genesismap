extends SceneTree
## QA driver only: selects real controls and saves the unmodified game framebuffer.
var destination: String
var scene: Control

func _initialize() -> void:
	call_deferred("_run")

func _shot(file: String) -> void:
	for _frame in range(3):
		await process_frame
	await RenderingServer.frame_post_draw
	var texture := root.get_texture().get_image()
	if texture == null or texture.is_empty() or texture.save_png(destination.path_join(file)) != OK:
		push_error("Failed to capture actual rendered frame: " + file)
		quit(1)
	print("CAPTURED ", file)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or DisplayServer.get_name() == "headless":
		push_error("A graphical display and two local fixture ports are required")
		quit(1)
		return
	destination = args[2]
	scene = load("res://main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	scene.tutorial_panel.skip.pressed.emit() # same Skip button as on first launch
	scene._set_mode(scene.Mode.GOD)
	scene._set_paused(true)
	for i in range(2):
		var alias := ["west", "east"][i] as String
		var model := ["granary-west", "granary-east"][i] as String
		var url := "http://127.0.0.1:%s/v1/chat/completions" % args[i]
		if not scene.world.set_ai_profile(alias, url, model, false).is_empty():
			quit(1)
			return
	scene._show_hud_section("more")
	scene._show_more_tab("world")
	scene._refresh()
	var panel: Control = scene.valley_panel
	for i in range(2):
		panel.picks[i].select(panel.aliases.find(["west", "east"][i]))
	for _frame in range(4):
		await process_frame
	scene.hud_scroll.ensure_control_visible(panel.start)
	if not scene.hud_scroll.is_visible_in_tree() or not panel.start.is_visible_in_tree():
		push_error("World setup drawer is obscured")
		quit(1)
		return
	await _shot("01-model-setup.png")
	panel.start.emit_signal("pressed")
	scene.timeline.stop() # explicit deterministic stepping of the ordinary Run timer
	for i in range(179):
		scene._run_tick()
		var tick := int(scene.ui_snapshot.tick)
		if tick == 18:
			scene._show_hud_section("residents")
			scene._follow_choice(1)
			await _shot("02-resident-life.png")
		if tick == 60 or tick == 120:
			scene._show_hud_section("observe")
			scene.follow_id = 0
			scene.world_atlas.focus_tile(Vector2i(28, 22), true, 22.0)
			for _frame in range(4):
				await process_frame
			scene.hud_scroll.ensure_control_visible(panel.story)
			if not panel.story.is_visible_in_tree() or not scene.hud_scroll.get_global_rect().intersects(panel.story.get_global_rect()):
				push_error("Field notes are not visible in the observer drawer")
				quit(1)
				return
			await _shot("03-first-harvest.png" if tick == 60 else "04-second-council.png")
		if i % 4 == 0:
			await create_timer(0.025).timeout
	print("GENESIS_VALLEY_RENDERED_PNG_OK")
	quit(0)
