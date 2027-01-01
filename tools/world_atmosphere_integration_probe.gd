extends SceneTree
## The real main scene and native simulation drive map lighting and HUD. Use
## an isolated HOME/project and a unique scratch SQLite slot; never user saves.
const Clock = preload("res://world_atmosphere.gd")
var app: Control
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, why: String) -> void:
	if not ok:
		failures.append(why)

func settle(frames := 8) -> void:
	for i in range(frames):
		await process_frame

func pointer_click(at: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = at
	press.global_position = at
	press.pressed = true
	root.push_input(press, true)
	await process_frame
	press = press.duplicate() as InputEventMouseButton
	press.pressed = false
	root.push_input(press, true)
	await settle()

func advance_to(goal: int) -> void:
	var current := int(app.ui_snapshot.tick)
	while current < goal:
		var hops := mini(goal - current, 100)
		var advanced: int = app.world.advance_ticks(hops)
		if advanced != hops:
			check(false, "native simulation advance")
			break
		current += advanced
	app._refresh()
	await settle()

func capture(label: String) -> void:
	var args := OS.get_cmdline_user_args()
	if DisplayServer.get_name() == "headless" or args.is_empty():
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null and not image.is_empty(), "real framebuffer capture " + label)
	if image != null and not image.is_empty():
		check(image.save_png(args[0].path_join(label + ".png")) == OK, "save capture " + label)

func white_count(at: Vector2) -> int:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var physical := Vector2(root.size) / app.size
	var point := Vector2i((at * physical).round())
	var radius := ceili(10.0 * physical.y)
	var total := 0
	for y in range(maxi(0,point.y-radius),mini(image.get_height(),point.y+radius+1)):
		for x in range(maxi(0,point.x-radius),mini(image.get_width(),point.x+radius+1)):
			var color := image.get_pixel(x,y)
			if color.r > 0.87 and color.g > 0.93 and color.b > 0.89:
				total += 1
	return total

func _run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	var overlay = app.find_child("WorldAtmosphere", true, false)
	var status = app.find_child("WorldWeatherStatus", true, false)
	if overlay == null or status == null:
		check(false, "missing integrated WorldAtmosphere and WorldWeatherStatus")
		_finish()
		return
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	# The existing native world and isolated bridge determine all displayed
	# time; neither manually injecting snapshots nor calling a mock clock.
	check(app.world.begin_ecology_world(42, 96, 96), "create isolated world")
	app._after_world_change()
	app._set_mode(app.Mode.GOD)
	app.auto_enabled = false
	app.world_atlas.focus_tile(Vector2i(48,48), true, 22.0)
	await settle()
	root.size = Vector2i(1120, 760)
	await settle()
	var morning: Dictionary = overlay.frame.duplicate(true)
	check(morning.tick == 0 and morning.day == 1 and morning.minute == 360, "real opening time")
	check(status.text == Clock.describe(morning, app.chinese), "HUD actual time and local weather")
	check(overlay.get_parent() == app.world_atlas.get_parent() and overlay.get_index() < app.selection_card.get_index(), "map-only visual layer below selection HUD")
	check(overlay.mouse_filter == Control.MOUSE_FILTER_IGNORE and overlay.get_global_rect() == app.world_atlas.get_global_rect(), "no pointer interception or layout growth")
	var snapshot: String = app.world.snapshot_json()
	await create_timer(0.22).timeout
	await settle()
	check(overlay.frame == morning and app.world.snapshot_json() == snapshot, "paused time and weather stay frozen")
	app._step()
	await settle()
	check(overlay.frame.tick == 1 and int(app.ui_snapshot.tick) == 1, "single native step updates weather clock")
	app._set_speed(3)
	app._set_paused(false)
	app._run_tick()
	app._set_paused(true)
	await settle()
	check(overlay.frame.tick == 9 and int(app.ui_snapshot.tick) == 9, "8x update from native Tick")
	await advance_to(300)
	var noon: Dictionary = overlay.frame.duplicate(true)
	check(noon.minute == 720 and noon.phase == "day", "noon visual state")
	await capture("weather-day")
	var save_path := ProjectSettings.globalize_path("user://weather-probe-%d-%d.sqlite" % [OS.get_process_id(), Time.get_ticks_usec()])
	check(not FileAccess.file_exists(save_path), "fresh isolated test save")
	check(app.world.write_save(save_path).is_empty(), "save isolated noon world")
	var saved: String = app.world.snapshot_json()
	var saved_snapshot: Dictionary = JSON.parse_string(saved)
	check(not saved_snapshot.has("weather") and not saved_snapshot.has("world_atmosphere"), "weather adds no native save fields")
	print("GENESIS_WEATHER_NATIVE_SNAPSHOT_VERSION=", saved_snapshot.version)
	await advance_to(625)
	check(overlay.frame.phase == "dusk", "actual dusk state")
	await advance_to(899)
	check(app.world.queue_resident_at(0, 48, 48), "spawn a synthetic resident to inspect in night lighting")
	await advance_to(900)
	check(app.ui_snapshot.residents.size() == 1, "real resident still visible at midnight")
	var midnight: Dictionary = overlay.frame.duplicate(true)
	check(midnight.day == 2 and midnight.phase == "night" and midnight.minute == 0, "actual midnight rollover")
	check(midnight.tint.a > noon.tint.a and midnight.light_energy < noon.light_energy and midnight.light_energy >= 0.35, "day/night native visual values")
	var light: DirectionalLight3D
	for child in app.world_atlas.viewport.get_children():
		if child is DirectionalLight3D: light = child
	check(is_instance_valid(light) and is_equal_approx(light.light_energy, float(midnight.light_energy)), "3D view actual light changes")
	var shade: Color = overlay.terrain_modulate()
	var shade_uniform: Vector3 = app.world_atlas._drape.get_shader_parameter("weather_tint")
	check(shade_uniform.is_equal_approx(Vector3(shade.r,shade.g,shade.b)), "broad 3D shader receives terrain-only tint")
	var near_tile := Vector2i(48,48)
	var pose: Vector2 = app.world_atlas.center
	var near_at: Vector2 = app.world_atlas.get_global_transform_with_canvas() * app.world_atlas.screen_at(near_tile)
	var before_click: String = app.world.snapshot_json()
	await pointer_click(near_at)
	check(app.selected == near_tile and app.world_atlas.center == pose and app.world.snapshot_json() == before_click, "3D resident tile pointer through night weather layer")
	await capture("weather-night")
	app._show_2d_map()
	await settle()
	check(app.overview.visible and overlay.get_global_rect() == app.overview.get_global_rect() and overlay.frame.tick == 900, "2D shares same native clock")
	check(app.overview._weather_tint.is_equal_approx(overlay.terrain_modulate()), "2D raster receives terrain-only tint")
	var chosen := Vector2i(20,20)
	var at: Vector2 = app.overview.get_global_transform_with_canvas() * app.overview.tile_center(chosen)
	var untouched: String = app.world.snapshot_json()
	await pointer_click(at)
	check(app.selected == chosen and app.world.snapshot_json() == untouched, "2D pointer through weather layer")
	check(app.world.read_save(save_path, false).is_empty(), "read isolated prior noon world")
	app._after_world_change()
	app.world_atlas.focus_tile(Vector2i(48,48), true, 22.0)
	await settle()
	check(overlay.frame == noon and app.world.snapshot_json() == saved, "restored same weather and exact saved native state")
	app._toggle_language()
	await settle()
	check(status.text == Clock.describe(overlay.frame, app.chinese), "language switch updates weather caption")
	# Respect the newly configurable T23 maximum font at every window size.
	for font_size in [0, 22, 32]:
		app._set_hud_font_size(font_size)
		for language in range(2):
			if language == 1:
				app._toggle_language()
			for extent in [Vector2i(720,720),Vector2i(1120,760),Vector2i(1920,1080)]:
				root.size = extent
				await settle()
				var text_size: Vector2 = status.get_theme_font("font").get_string_size(status.text, HORIZONTAL_ALIGNMENT_LEFT, -1, status.get_theme_font_size("font_size"))
				check(status.is_visible_in_tree() and text_size.x <= status.size.x + 1.0 and status.get_global_rect().end.x <= root.get_visible_rect().end.x + 1.0, "weather caption fully fits " + str([extent, font_size, app.chinese]))
	app._set_hud_font_size(0)
	if not app.chinese:
		app._toggle_language()
	# Reset actual seed/time: no lingering old weather window. Find a real
	# rainy tick on the same map for an actual visual capture, not mock state.
	check(app.world.begin_ecology_world(24, 96, 96), "replace world")
	app._after_world_change()
	app.world_atlas.focus_tile(Vector2i(48,48), true, 22.0)
	await settle()
	check(overlay.frame.tick == 0 and overlay.frame.minute == 360, "reset uses new native start")
	var tile: PackedInt32Array = app.world.tile_info(48,48)
	var rain_tick := -1
	for i in range(30):
		var tick := i * 240 + 100
		var expected := Clock.sample(str(app.ui_snapshot.seed), tick, Vector2i(48,48), tile[0], tile[1])
		if expected.weather in ["rain", "thunderstorm"]:
			rain_tick = tick
			break
	check(rain_tick >= 0, "real local rainy weather exists for synthetic seed")
	if rain_tick >= 0:
		await advance_to(rain_tick)
		check(overlay.frame.weather in ["rain", "thunderstorm"], "actual rainy scene state")
		app.speed_select.select(app.speed_select.get_item_index(0))
		app.speed_select.item_selected.emit(app.speed_select.get_item_index(0))
		await capture("weather-rain")
		var rain_snapshot: String = app.world.snapshot_json()
		app._set_paused(false)
		# Keep the probe on one real authoritative tick. The actual visual node
		# advances within it through normal process frames, not simulation.
		app.timeline.stop()
		check(overlay.is_processing(), "real rain clock connected to running mode")
		await create_timer(0.026).timeout
		check(overlay.visual_subtick > 0.0 and overlay.visual_subtick <= 1.0, "live render-frame interpolation")
		await capture("weather-rain-motion")
		check(app.world.snapshot_json() == rain_snapshot and overlay.frame.tick == rain_tick, "rain motion does not advance world")
		app._set_paused(true)
		check(not overlay.is_processing() and is_zero_approx(overlay.visual_subtick), "actual pause freezes rain")
		await create_timer(0.026).timeout
		check(is_zero_approx(overlay.visual_subtick), "paused frames cannot drift")
		await capture("weather-rain-paused")

	# Exercise all six actual drawable weather pathways, using deterministic
	# seed, region and terrain. Every capture is from the live native scene.
	for kind in ["clear", "cloudy", "rain", "thunderstorm", "snow", "fog"]:
		app._set_mode(app.Mode.EDITOR)
		check(app.world.begin_world_sized(24, 96, 96), "create isolated weather type fixture " + kind)
		var paint: Dictionary = app.world.edit_rect(32,32,63,63,0,5 if kind == "snow" else 1,0)
		check(bool(paint.ok), "paint local climate fixture " + kind)
		app._after_world_change()
		app._set_mode(app.Mode.GOD)
		app.world_atlas.focus_tile(Vector2i(48,48), true, 22.0)
		await settle()
		var local_tile: PackedInt32Array = app.world.tile_info(48,48)
		var selected_tick := -1
		for i in range(48):
			var candidate := i * 240 + 100
			if kind == "thunderstorm":
				candidate += posmod(42 - candidate % 83, 83)
			var probe_state := Clock.sample(str(app.ui_snapshot.seed), candidate, Vector2i(48,48), local_tile[0], local_tile[1])
			if probe_state.weather == kind and (kind != "clear" or probe_state.phase == "day"):
				selected_tick = candidate
				break
		check(selected_tick >= 0, "deterministic region yields " + kind)
		if selected_tick >= 0:
			await advance_to(selected_tick)
			check(overlay.frame.weather == kind and status.text == Clock.describe(overlay.frame, app.chinese), "actual drawable " + kind)
			await capture("weather-type-" + kind)
			if kind == "thunderstorm":
				check(float(overlay.frame.lightning) > 0.0, "actual thunder tick generates terrain-only lightning")
				if DisplayServer.get_name() != "headless":
					app._show_2d_map()
					await settle()
					var target := Vector2i(48,48)
					var cursor: Vector2 = app.overview.get_global_transform_with_canvas() * app.overview.tile_center(target)
					var before := await white_count(cursor)
					await pointer_click(cursor)
					var after := await white_count(cursor)
					check(app.selected == target and float(overlay.frame.lightning) > 0.0 and after >= maxi(8, before + 6), "2D white selection remains legible during actual lightning flash")
					print("GENESIS_WEATHER_FLASH_SELECTION_OK before=%d after=%d" % [before, after])
	# This path was uniquely created by this probe, not a player save.
	for suffix in ["", "-wal", "-shm"]:
		if FileAccess.file_exists(save_path + suffix):
			DirAccess.remove_absolute(save_path + suffix)
	_finish()

func _finish() -> void:
	if failures.is_empty():
		print("GENESIS_WORLD_ATMOSPHERE_INTEGRATION_OK")
	else:
		for failed in failures:
			push_error(failed)
	quit(0 if failures.is_empty() else 1)
