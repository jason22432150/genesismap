extends SceneTree
## Nonheadless evidence from the real main scene. Run once with "apply", then
## with "restart" against the same new scratch directory on a 3840×2160 display.
const EXPECTED := {"p1080": Vector2i(1920, 1080), "p1440": Vector2i(2560, 1440), "p2160": Vector2i(3840, 2160)}
const PREFERENCES := "display-fixture.cfg"

func _initialize() -> void:
	call_deferred("_run")

func _render() -> void:
	for i in 3:
		await process_frame
		await RenderingServer.frame_post_draw

func _wait_mode(app: Control, id: String, dims: Vector2i) -> bool:
	for i in 72:
		var actual := DisplayServer.window_get_size()
		if actual == dims and app.display_settings.actual_size() == dims and app.display_settings.selected_id == id:
			await _render()
			# Wait beyond the controller's settling period before a second process
			# tries to read preferences. A raw resize does not count as applied.
			await create_timer(0.25).timeout
			return DisplayServer.window_get_size() == dims and app.display_settings.selected_id == id
		await create_timer(0.055).timeout
	return false

func _click(view: Viewport, point: Vector2) -> void:
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = point
		event.pressed = pressed
		view.push_input(event, true)

func _buffer_check(app: Control, dims: Vector2i, text_size: int) -> String:
	var world_view: Control = app.world_atlas
	var render: Image = world_view.viewport.get_texture().get_image()
	var want := Vector2i((world_view.size * (Vector2(dims) / root.get_visible_rect().size)).floor())
	if render == null or render.is_empty() or render.get_size() != want or world_view.scene_pixels() != want:
		return "scene did not render the required native pixels %s" % [want]
	if app.run_button.get_theme_font_size("font_size") != text_size:
		return "an independent text preference changed with the window size"
	var tile := Vector2i(32, 31)
	_click(root, world_view.get_global_transform_with_canvas() * world_view.screen_at(tile))
	await _render()
	if app.selected != tile or world_view.displayed_point != tile:
		return "native-size world pointer projections disagree"
	print("GENESIS_DISPLAY_DRAWABLE ", dims, " 3D real pixel buffer ", render.get_size(), " logical scene ", world_view.size)
	return ""

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[0].is_absolute_path() or DisplayServer.get_name() == "headless":
		_fail("use a real 4K desktop and absolute scratch directory, with apply or restart")
		return
	var folder := args[0]
	if not DirAccess.dir_exists_absolute(folder) or not args[1] in ["apply", "restart"]:
		_fail("scratch directory or action invalid")
		return
	var setting := folder.path_join(PREFERENCES)
	if args[1] == "apply" and FileAccess.file_exists(setting):
		_fail("must use a fresh preference path")
		return
	if DisplayServer.screen_get_size() != EXPECTED.p2160:
		_fail("physical display must be 3840×2160 for this fixture")
		return
	var app: Control = load("res://main.tscn").instantiate()
	app.display_preferences_override = setting
	app.hud_preferences_override = folder.path_join("typography-fixture.cfg")
	app.tutorial_preferences_override = folder.path_join("tutorial-fixture.cfg")
	root.add_child(app)
	await _render()
	app.tutorial_panel.hide()
	# The default Auto may intentionally use compact typography in fullscreen.
	# Pin Standard for this separate render-size test and verify it survives restart.
	if args[1] == "apply":
		app._set_hud_text_size_policy("standard")
	if app.hud_text_size_policy != "standard" or app.hud_large_text:
		_fail("explicit independent standard typography was not restored")
		return
	app._set_mode(app.Mode.EDITOR)
	var world: Object = app.world
	if not world.begin_world_sized(19, 64, 64) or not world.edit_rect(20, 20, 42, 42, 0, 0, 0).ok or not world.edit_rect(20, 20, 42, 42, 1, 4, 0).ok:
		_fail("display fixture could not prepare native terrain")
		return
	app._after_world_change()
	app._set_mode(app.Mode.OBSERVER)
	app._focus_detail(Vector2i(32, 32))
	app._show_hud_section("settings")
	var before: String = world.snapshot_json()
	var font_size: int = app.run_button.get_theme_font_size("font_size")
	var choices: Array[String] = ["p2160"]
	if args[1] == "apply":
		choices = ["p1080", "p1440", "p2160"]
	for id in choices:
		if args[1] == "apply":
			var index: int = app.resolution_ids.find(id)
			if index < 0 or app.resolution_select.is_item_disabled(index):
				_fail("expected supported preset omitted: " + id)
				return
			app.resolution_select.select(index)
			app.resolution_select.item_selected.emit(index)
		var resolution: Vector2i = EXPECTED[id]
		if not await _wait_mode(app, id, resolution):
			_fail("native window did not confirm " + id + " — " + app.display_settings.status_text())
			return
		var issue := await _buffer_check(app, resolution, font_size)
		if not issue.is_empty() or before != world.snapshot_json():
			_fail(issue if not issue.is_empty() else "changed world simulation just by resizing")
			return
		if args[1] == "apply":
			var config := ConfigFile.new()
			if config.load(setting) != OK or config.get_value("display", "preset") != id:
				_fail("actual native window preference was not persisted")
				return
		if id == "p2160" and args[1] == "apply":
			var map_image: Image = app.world_atlas.viewport.get_texture().get_image()
			if map_image.save_png(folder.path_join("native-4k-scene.png")) != OK:
				_fail("could not capture the actual 3D buffer")
				return
	if args[1] == "restart":
		var reset := app.find_child("DisplayResolutionReset", true, false) as Button
		app.hud_scroll.ensure_control_visible(reset)
		await _render()
		_click(root, reset.get_global_rect().get_center())
		for i in 50:
			if app.display_settings.selected_id == "auto" and root.mode == Window.MODE_WINDOWED:
				break
			await create_timer(0.05).timeout
		if app.display_settings.selected_id != "auto" or root.mode != Window.MODE_WINDOWED or DisplayServer.window_get_size().x >= 3840:
			_fail("safe display reset failed")
			return
	print("GENESIS_DISPLAY_GPU_" + args[1].to_upper() + "_OK")
	quit(0)

func _fail(reason: String) -> void:
	push_error("GENESIS_DISPLAY_GPU_FAIL: " + reason)
	quit(1)
