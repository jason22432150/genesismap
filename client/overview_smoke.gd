extends RefCounted
## Uses true viewport input at two desktop aspect ratios and real native save/load.
const UI = preload("res://editor_smoke.gd")
const CORNERS := [Vector2i(0, 0), Vector2i(511, 0), Vector2i(0, 511), Vector2i(511, 511)]
const CODES := [5, 4, 6, 3]
const COLORS := [Color("#d7e4db"), Color("#c6aa75"), Color("#968caf"), Color("#5f9ea9")]

static func _button_event(app: Control, point: Vector2, mouse_button: MouseButton,
		pressed: bool, double_click := false) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.button_index = mouse_button
	event.pressed = pressed
	event.double_click = double_click
	app.get_viewport().push_input(event, true)

static func _click(app: Control, coordinate: Vector2, double_click := false) -> void:
	_button_event(app, coordinate, MOUSE_BUTTON_LEFT, true, double_click)
	_button_event(app, coordinate, MOUSE_BUTTON_LEFT, false)

static func _press(app: Control, id: String) -> void:
	await UI._open_for(app, id)
	var button: Control = app.find_child(id, true, false)
	if button == null or not button.is_visible_in_tree():
		return
	var ancestor := button.get_parent()
	while ancestor != null:
		if ancestor is ScrollContainer:
			ancestor.ensure_control_visible(button)
			break
		ancestor = ancestor.get_parent()
	await app.get_tree().process_frame
	_click(app, button.get_global_transform_with_canvas() * (button.size / 2.0))
	await app.get_tree().process_frame

static func exercise(app: Control) -> String:
	if app.full_map or app.overview.visible or not app.world_atlas.visible:
		return "startup did not fit the same continuous 3D map"
	var original_window := app.get_tree().root.size
	var original_override: String = app.archive_override
	var original_world: Object = app.world
	var original_mode: int = app.mode
	# Hook is used only from the launch smoke with a fresh disposable fixture.
	if original_override.is_empty():
		return "whole-map smoke requires isolated storage"
	var archive := original_override + ".overview"
	app.archive_override = archive
	app.world = ClassDB.instantiate("GenesisWorld")
	var failure := await _verify(app)
	app.world = original_world
	app.archive_override = original_override
	app.get_tree().root.size = original_window
	app._set_mode(original_mode)
	app._after_world_change()
	await app.get_tree().process_frame
	for suffix in ["", "-wal", "-shm", "-journal"]:
		if FileAccess.file_exists(archive + suffix):
			DirAccess.remove_absolute(archive + suffix)
	if failure.is_empty():
		print("GENESIS_OVERVIEW_UI_OK")
	return failure

static func _verify(app: Control) -> String:
	app._set_mode(app.Mode.EDITOR)
	if not app.world.begin_world_sized(77, 512, 512):
		return "overview fixture: world generation"
	for i in CORNERS.size():
		var p: Vector2i = CORNERS[i]
		if not app.world.edit_brush(p.x, p.y, 0, 0, CODES[i], 0).ok:
			return "overview fixture: painted corner"
	if not app.world.write_save(app.archive_override).is_empty():
		return "overview fixture: save failed"
	if not app.world.begin_world_sized(78, 33, 19):
		return "overview fixture: replacement world"
	app._after_world_change()
	app._focus_detail(Vector2i(20, 7))
	await app.get_tree().process_frame
	if app.full_map or not app.world_atlas.visible:
		return "overview fixture: could not begin in detail view"
	await _press(app, "Load")
	if app.full_map or app.overview.visible or not app.world_atlas.visible or app.world.map_size() != Vector2i(512, 512):
		return "manual load did not default to the entire 512² 3D map"
	await _press(app, "FullMap")
	if not app.full_map or not app.overview.visible or app.world_atlas.visible:
		return "could not opt in to explicit 2D after loading"
	var view: Control = app.overview
	for dimensions: Vector2i in [Vector2i(1366, 768), Vector2i(1920, 1080)]:
		app.get_tree().root.size = dimensions
		await app.get_tree().process_frame
		await app.get_tree().process_frame
		var fit: Rect2 = view.fit_rect()
		if not fit.has_area() or absf(fit.size.x - fit.size.y) > 0.1 or not Rect2(Vector2.ZERO, view.size).encloses(fit):
			return "whole-map square failed to fit at %s (fit %s, control %s)" % [str(dimensions), str(fit), str(view.size)]
		var screen := view.get_global_transform_with_canvas()
		for i in CORNERS.size():
			var tile: Vector2i = CORNERS[i]
			var local: Vector2 = view.tile_center(tile)
			var current_fit: Rect2 = view.fit_rect() # A selected card can reserve its own gutter.
			if not Rect2(Vector2.ZERO, view.size).encloses(current_fit) or not current_fit.has_point(local) or view.screen_to_tile(local) != tile:
				return "corner mapping failed for %s at %s" % [str(tile), str(dimensions)]
			if not view.pixel_at(tile).is_equal_approx(COLORS[i]):
				return "painted corner missing from the native texture at %s" % str(tile)
			_click(app, screen * local)
			if app.selected != tile or view.picked != tile or not app.full_map:
				return "viewport click missed %s at %s (selected %s)" % [str(tile), str(dimensions), str(app.selected)]
		var old_selected: Vector2i = app.selected
		_click(app, screen * Vector2.ONE)
		if app.selected != old_selected:
			return "padding was incorrectly accepted as map terrain"
		var away := Vector2i(471, 487)
		var cursor: Vector2 = screen * view.tile_center(away)
		if dimensions.x == 1366:
			_button_event(app, cursor, MOUSE_BUTTON_WHEEL_UP, true)
			_button_event(app, cursor, MOUSE_BUTTON_WHEEL_UP, false)
		else:
			_click(app, cursor, true)
		await app.get_tree().process_frame
		if app.full_map or not app.world_atlas.visible or app.overview.visible or app.world_atlas.center.distance_to(Vector2(away)) > 1.0:
			return "cursor zoom did not open the correct far-away detail region at %s" % str(dimensions)
		if app.selected != (old_selected if dimensions.x == 1366 else away):
			return "wheel must preserve selection; explicit double click must select"
		await _press(app, "FullMap")
		if not app.full_map or not view.visible or app.world_atlas.visible:
			return "FullMap button did not restore overall map"
	var updates: int = view.texture_updates
	app._refresh()
	app._refresh()
	if view.texture_updates != updates:
		return "refresh unnecessarily rebuilt unchanged terrain texture"
	if not app.world.edit_brush(511, 511, 0, 0, 1, 0).ok:
		return "edit after map reload was rejected"
	app._refresh()
	if view.texture_updates != updates + 1 or not view.pixel_at(Vector2i(511, 511)).is_equal_approx(Color("#48765d")):
		return "terrain edit did not invalidate and repaint the overview"
	return ""
