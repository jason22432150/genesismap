extends SceneTree
## Real OpenGL scene proof. Use an empty, absolute output directory. Tests
## sample actual production poses from genuine native simulator activity.
const Layer = preload("res://resident_layer.gd")
const STARTS := [Vector2i(29, 35), Vector2i(31, 33), Vector2i(33, 31), Vector2i(35, 29)]

func _initialize() -> void:
	call_deferred("_run")

func _draw() -> void:
	await process_frame
	await RenderingServer.frame_post_draw

func _settle() -> void:
	for i in 4:
		await _draw()

func _region(view: Control, position: Vector3, dimensions: Vector2i) -> Rect2i:
	var model: Vector2 = view.camera.unproject_position(position + Vector3.UP * 0.69)
	var size := dimensions.min(view.scene_pixels())
	var start := (Vector2i(model) - size / 2).clamp(Vector2i.ZERO, view.scene_pixels() - size)
	return Rect2i(start, size)

func _capture(view: Control, crop: Rect2i) -> Image:
	await _draw()
	var snapshot: Image = view.viewport.get_texture().get_image()
	var image := snapshot.get_region(crop)
	image.convert(Image.FORMAT_RGB8)
	return image

func _change_pixels(a: Image, b: Image) -> int:
	var first := a.get_data()
	var second := b.get_data()
	var changed := 0
	for k in range(0, mini(first.size(), second.size()), 3):
		if absi(int(first[k]) - second[k]) + absi(int(first[k + 1]) - second[k + 1]) + absi(int(first[k + 2]) - second[k + 2]) > 14:
			changed += 1
	return changed

func _images(layer: Node3D, view: Control, crop: Rect2i, folder: String,
		action: String, count: int, dt: float) -> Array[Image]:
	var sample: Array[Image] = []
	for frame in count:
		# Freeze native ticks during a sample; manually advance the production
		# rendering clock to reproduce the exact same animation sample cadence.
		layer.set_process(false)
		layer._process(dt)
		var image := await _capture(view, crop)
		if image.save_png(folder.path_join("%s-%03d.png" % [action, frame])) != OK:
			return []
		sample.append(image)
	return sample

func _find_activity(app: Control, id: int, activity: String, old: Vector2i = Vector2i(-1, -1)) -> Dictionary:
	for i in 220:
		if app.world.advance_ticks(1) != 1:
			break
		var state: Dictionary = JSON.parse_string(app.world.view_json())
		for resident: Dictionary in state.residents:
			if int(resident.id) == id:
				var position := Vector2i(int(resident.x), int(resident.y))
				if (activity == str(resident.activity)) or (activity == "move" and position != old):
					return resident
	return {}

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].is_absolute_path() or DisplayServer.get_name() == "headless":
		_fail("pass a fresh absolute output directory on a real renderer")
		return
	var folder := args[0]
	if not DirAccess.dir_exists_absolute(folder) or FileAccess.file_exists(folder.path_join("close-characters.png")):
		_fail("create a new output directory first; no captures are overwritten")
		return
	root.size = Vector2i(1920, 1080)
	var app: Control = load("res://main.tscn").instantiate()
	app.display_preferences_override = folder.path_join("display-fixture.cfg")
	app.tutorial_preferences_override = folder.path_join("tutorial-fixture.cfg")
	root.add_child(app)
	await _settle()
	app.tutorial_panel.hide()
	var world: Object = app.world
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_world_sized(918, 64, 64) or not world.edit_rect(18, 18, 45, 45, 0, 0, 0).ok or not world.edit_rect(18, 18, 45, 45, 1, 2, 0).ok:
		_fail("native motion fixture could not prepare land")
		return
	app._after_world_change()
	app._set_mode(app.Mode.GOD)
	for i in STARTS.size():
		if not world.queue_resident_at(i, STARTS[i].x, STARTS[i].y):
			_fail("native queue refused a species")
			return
	if world.advance_ticks(1) != 1:
		_fail("native engine could not spawn")
		return
	app._set_mode(app.Mode.OBSERVER)
	app._focus_detail(Vector2i(32, 32))
	var view: Control = app.world_atlas
	view.focus_tile(Vector2i(32, 32), true, 11.8)
	view.show_grid = false
	view.redraw_overlay()
	await _settle()
	var layer: Node3D = view.resident_layer
	if layer.render_diagnostics().animated_characters != 4:
		_fail("lineup does not use all four actual near meshes")
		return
	var wide: Image = root.get_texture().get_image()
	wide.save_png(folder.path_join("close-characters.png"))
	var image_bounds := Rect2i(Vector2i.ZERO, view.scene_pixels())
	var lineup := await _capture(view, image_bounds)
	layer.hide()
	await _settle()
	var backdrop := await _capture(view, image_bounds)
	layer.show()
	var boxes := []
	for resident: Dictionary in app.ui_snapshot.residents:
		var id := int(resident.id)
		var state: Dictionary = layer.state_for(id)
		var rc := _region(view, state.position, Vector2i(180, 202))
		var lit := _change_pixels(lineup.get_region(rc), backdrop.get_region(rc))
		if lit < 400:
			_fail("one of the four characters did not render geometry")
			return
		var p: Vector2 = view.camera.unproject_position(Vector3(state.position) + Vector3.UP * 0.73)
		boxes.append({"species": str(resident.species), "x": p.x, "y": p.y, "pixels": lit})
	lineup.save_png(folder.path_join("lineup.png"))
	var manifest := FileAccess.open(folder.path_join("lineup.json"), FileAccess.WRITE)
	manifest.store_line(JSON.stringify(boxes))
	manifest.close()

	var id := int(app.ui_snapshot.residents[0].id)
	var origin := STARTS[0]
	var p: Vector3 = layer.state_for(id).position
	view.focus_tile(origin, true, 5.8)
	await _settle()
	var crop_size := Vector2i(650, 420)
	var area := _region(view, p, crop_size)
	app._set_paused(false)
	app.timeline.stop()
	var idle := await _images(layer, view, area, folder, "idle", 13, 1.0 / 16.0)
	app._set_paused(true)
	if idle.size() != 13 or _change_pixels(idle[0], idle[8]) < 60:
		_fail("idle character did not change across real rendered frames")
		return

	# _find_activity advances native Rust only; the next refresh turns that
	# authoritative move into presentation (heading, gait and interpolation).
	var walking := _find_activity(app, id, "move", origin)
	if walking.is_empty():
		_fail("native engine did not move the tracked human")
		return
	app._set_paused(false)
	app.timeline.stop()
	app._refresh()
	var move: Dictionary = layer.state_for(id)
	if move.pose != Layer.Motion.WALK or move.time_left <= 0.0:
		_fail("a real native move did not begin the gait")
		return
	var half: Vector3 = Vector3(move.from).lerp(move.position, 0.5)
	area = _region(view, half, crop_size)
	var walk := await _images(layer, view, area, folder, "walk", 13, 1.0 / 72.0)
	app._set_paused(true)
	if walk.size() != 13 or _change_pixels(walk[0], walk[10]) < 600:
		_fail("real native gait image did not change")
		return

	# A real, bounded edit creates an available harvest near the walker; it
	# stays out of the lineup and idle/walk captures.
	app._set_mode(app.Mode.EDITOR)
	if not world.deposit_brush(int(walking.x), int(walking.y), 3, 1, 45, 100).ok:
		_fail("could not prepare a native food source for the same character")
		return
	app._set_mode(app.Mode.OBSERVER)
	var forage := _find_activity(app, id, "gathering")
	if forage.is_empty():
		_fail("the native human did not gather food")
		return
	app._refresh() # Paused native tick = one exact authoritative snapshot.
	var gather: Dictionary = layer.state_for(id)
	if gather.activity_pose != Layer.Motion.GATHER or gather.pose != Layer.Motion.GATHER:
		_fail("real gather event did not get the gathering pose")
		return
	view.focus_tile(Vector2i(int(forage.x), int(forage.y)), true, 5.8)
	await _settle()
	area = _region(view, gather.position, crop_size)
	app._set_paused(false)
	app.timeline.stop()
	var food := await _images(layer, view, area, folder, "gather", 19, 1.0 / 24.0)
	app._set_paused(true)
	if food.size() != 19 or _change_pixels(food[0], food[9]) < 140:
		_fail("real gather pose did not move on a static tile")
		return
	var freeze1 := await _capture(view, area)
	await create_timer(0.17).timeout
	var freeze2 := await _capture(view, area)
	var freeze_delta := _change_pixels(freeze1, freeze2)
	if freeze_delta != 0:
		_fail("same paused native character produced changing pixels")
		return
	print("GENESIS_MOTION_NATIVE_GL_OK ", JSON.stringify({"lineup":boxes,
		"idle_pixels":_change_pixels(idle[0], idle[8]), "walk_pixels":_change_pixels(walk[0],walk[10]),
		"gather_pixels":_change_pixels(food[0],food[9]), "paused_pixels":freeze_delta}))
	quit(0)

func _fail(message: String) -> void:
	push_error("GENESIS_MOTION_NATIVE_GL_FAIL: " + message)
	quit(1)
