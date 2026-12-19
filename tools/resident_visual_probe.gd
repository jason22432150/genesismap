extends SceneTree
## Optional real-display check. Use an existing empty output directory and existing native bridge.

const SPECIES := ["human", "elf", "dwarf", "orc"]
const PLACES := [Vector2i(25, 34), Vector2i(28, 31), Vector2i(31, 28), Vector2i(34, 25)]

func _initialize() -> void:
	call_deferred("_run")

func _draw() -> void:
	for i in 4:
		await process_frame
		await RenderingServer.frame_post_draw

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or DisplayServer.get_name() == "headless":
		_fail("pass a fresh absolute output directory and use an OpenGL display")
		return
	var dir := args[0]
	if not dir.is_absolute_path() or not DirAccess.dir_exists_absolute(dir):
		_fail("output directory must exist and use an absolute path")
		return
	if FileAccess.file_exists(dir.path_join("GenesisMap-resident-models.png")) or FileAccess.file_exists(dir.path_join("prefs-fixture.cfg")):
		_fail("use a fresh directory to protect existing outputs")
		return
	root.size = Vector2i(1366, 768)
	var app: Control = load("res://main.tscn").instantiate()
	app.tutorial_preferences_override = dir.path_join("prefs-fixture.cfg")
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_mode(app.Mode.EDITOR)
	var world: Object = app.world
	if not world.begin_world_sized(918, 64, 64) or not world.edit_rect(15, 15, 47, 47, 0, 0, 0).ok or not world.edit_rect(15, 15, 47, 47, 1, 2, 0).ok:
		_fail("could not create the local lineup fixture")
		return
	app._after_world_change()
	app._set_mode(app.Mode.GOD)
	for i in PLACES.size():
		var p: Vector2i = PLACES[i]
		if not world.queue_resident_at(i, p.x, p.y):
			_fail("native queue rejected a species")
			return
	if world.advance_ticks(1) != 1:
		_fail("native engine did not spawn residents")
		return
	app._refresh()
	if app.ui_snapshot.residents.size() != 4:
		_fail("native roster size != four")
		return
	app._focus_detail(Vector2i(30, 29))
	var view: Control = app.world_atlas
	view.focus_tile(Vector2i(30, 29), true, 15.5)
	view.show_grid = false
	view.redraw_overlay()
	var layer: Node3D = view.resident_layer
	await _draw()
	var with_models: Image = view.viewport.get_texture().get_image()
	layer.hide()
	await _draw()
	var floor_only: Image = view.viewport.get_texture().get_image()
	layer.show()
	await _draw()
	var initial: Dictionary = {}
	for i in app.ui_snapshot.residents.size():
		var person: Dictionary = app.ui_snapshot.residents[i]
		var id := int(person.id)
		var state: Dictionary = layer.state_for(id)
		if state.species != SPECIES[i] or not state.detail:
			_fail("incorrect native species mesh at normal playable zoom")
			return
		var ground: Vector3 = state.position
		var at: Vector2 = view.camera.unproject_position(ground)
		var above: Vector2 = view.camera.unproject_position(ground + Vector3.UP * 1.70)
		var roi := Rect2i(Vector2i(int(at.x) - 25, int(above.y) - 3), Vector2i(51, int(at.y - above.y) + 14))
		var count := 0
		var occupied := Rect2i()
		var colors: Dictionary = {}
		for y in range(roi.position.y, roi.end.y):
			for x in range(roi.position.x, roi.end.x):
				if not Rect2i(Vector2i.ZERO, with_models.get_size()).has_point(Vector2i(x,y)):
					continue
				var a := with_models.get_pixel(x,y)
				var b := floor_only.get_pixel(x,y)
				if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.18:
					occupied = occupied.expand(Vector2i(x,y)) if count > 0 else Rect2i(Vector2i(x,y), Vector2i.ONE)
					count += 1
					colors[a.to_html(false)] = true
		print("GENESIS_RENDERED_RESIDENT_PIXELS ", SPECIES[i], " changed ", count, " bounds ", occupied.size, " color levels ", colors.size(), " normal zoom ", view.zoom)
		if count < 150 or occupied.size.y < 23 or occupied.size.x < 12 or colors.size() < 7:
			_fail("spawn looked like a tiny/flat mark in rendered pixels")
			return
		initial[id] = ground
	root.size = Vector2i(1920, 1080)
	view.focus_tile(Vector2i(30, 29), true, 11.8)
	await _draw()
	var photo: Image = root.get_texture().get_image()
	if photo.save_png(dir.path_join("GenesisMap-resident-models.png")) != OK:
		_fail("could not save actual user-scale screenshot")
		return
	app._set_mode(app.Mode.OBSERVER)
	app.resident_select.select(1)
	app.resident_select.item_selected.emit(1)
	await _draw()
	var focused: Dictionary = layer.render_diagnostics()
	if int(focused.focused) != 1:
		_fail("selecting a named resident did not activate the gold cue")
		return
	var moved := false
	for _i in 8:
		world.advance_ticks(4)
		app._refresh()
		await create_timer(0.21).timeout
		for person: Dictionary in app.ui_snapshot.residents:
			var id := int(person.id)
			var state: Dictionary = layer.state_for(id)
			if initial.has(id) and not state.is_empty() and state.position.distance_to(initial[id]) > 0.5:
				moved = state.display_position.distance_to(state.position) < 0.02
				if moved:
					print("GENESIS_REAL_MODEL_MOVED ", id, " -> ", state.position)
					break
		if moved:
			break
	if not moved:
		_fail("could not render native movement of a resident")
		return
	print("GENESIS_REAL_RESIDENT_MODELS_OK ", layer.render_diagnostics())
	quit(0)

func _fail(message: String) -> void:
	push_error("GENESIS_REAL_RESIDENT_MODELS_FAIL: " + message)
	quit(1)
