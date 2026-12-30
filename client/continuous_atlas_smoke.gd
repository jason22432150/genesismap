extends RefCounted
## Production scene mouse tests for continuous 3D navigation. No game archive is loaded or written.
const CORNERS := [Vector2i(0, 0), Vector2i(511, 0), Vector2i(0, 511), Vector2i(511, 511)]
const PALETTE_CODES := [5, 4, 6, 3]
const PALETTE_COLORS := [Color("#d7e4db"), Color("#c6aa75"), Color("#968caf"), Color("#5f9ea9")]
const FOCUS := Vector2i(472, 481)
const EDIT_TILE := Vector2i(474, 481)

static func _mouse(app: Control, point: Vector2, mouse_button: MouseButton, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.button_index = mouse_button
	event.pressed = pressed
	app.get_viewport().push_input(event, true)

static func _click(app: Control, point: Vector2) -> void:
	_mouse(app, point, MOUSE_BUTTON_LEFT, true)
	_mouse(app, point, MOUSE_BUTTON_LEFT, false)

static func _drag(app: Control, begin: Vector2, end: Vector2, button: MouseButton) -> void:
	_mouse(app, begin, button, true)
	var prior := begin
	for i in range(1, 5):
		var current := begin.lerp(end, float(i) / 4.0)
		var motion := InputEventMouseMotion.new()
		motion.position = current
		motion.relative = current - prior
		motion.screen_relative = current - prior
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT if button == MOUSE_BUTTON_LEFT else MOUSE_BUTTON_MASK_RIGHT
		app.get_viewport().push_input(motion, true)
		prior = current
	_mouse(app, end, button, false)

static func _press(app: Control, id: String) -> bool:
	var control: Control = app.find_child(id, true, false)
	if is_instance_valid(app.settings_center) and app.settings_center.visible and control != null and not app.settings_center.is_ancestor_of(control):
		await _press(app,"SettingsCenterClose")
		control=app.find_child(id,true,false)
	if control == null or not control.is_visible_in_tree():
		return false
	var ancestor:=control.get_parent()
	while ancestor!=null:
		if ancestor is ScrollContainer: ancestor.ensure_control_visible(control)
		ancestor=ancestor.get_parent()
	await app.get_tree().process_frame
	await app.get_tree().process_frame
	_click(app, control.get_global_transform_with_canvas() * (control.size / 2.0))
	await app.get_tree().process_frame
	await app.get_tree().process_frame
	if is_instance_valid(app.settings_center) and app.settings_center.visible and app.settings_center.confirm_box.visible and id not in ["SettingsConfirmAction","SettingsCancelAction"]:
		return await _press(app,"SettingsConfirmAction")
	return true

static func exercise(app: Control) -> String:
	var original_world: Object = app.world
	var original_mode: int = app.mode
	var original_window := app.get_tree().root.size
	app.world = ClassDB.instantiate("GenesisWorld")
	var failure := await _verify(app)
	app.world = original_world
	app.get_tree().root.size = original_window
	app._set_mode(original_mode)
	app._after_world_change()
	await app.get_tree().process_frame
	if failure.is_empty():
		print("GENESIS_CONTINUOUS_ATLAS_UI_OK")
	return failure

static func _verify(app: Control) -> String:
	app._set_mode(app.Mode.EDITOR)
	if not app.world.begin_world_sized(141, 512, 512):
		return "continuous atlas fixture: failed to create the world"
	for i in CORNERS.size():
		var p: Vector2i = CORNERS[i]
		var x := clampi(p.x, 3, 508)
		var y := clampi(p.y, 3, 508)
		if not app.world.edit_rect(x - 3, y - 3, x + 3, y + 3, 1, 1, 0).ok:
			return "continuous atlas fixture: failed to flatten a painted corner"
		if not app.world.edit_brush(p.x, p.y, 0, 0, PALETTE_CODES[i], 0).ok:
			return "continuous atlas fixture: failed to paint a corner"
	if not app.world.edit_rect(449, 454, 497, 504, 1, 1, 0).ok or not app.world.edit_rect(449, 454, 497, 504, 0, 0, 0).ok:
		return "continuous atlas fixture: failed to prepare a far editor area"
	app._after_world_change()
	app._set_mode(app.Mode.OBSERVER)
	var view: Control = app.world_atlas
	var stable: String = app.world.snapshot_json()
	for dimensions: Vector2i in [Vector2i(1366, 768), Vector2i(1920, 1080)]:
		app.get_tree().root.size = dimensions
		await app.get_tree().process_frame
		await app.get_tree().process_frame
		if not app.full_map and not await _press(app, "FullMap"):
			return "could not opt in to 2D to inspect native pixels"
		for i in CORNERS.size():
			var color: Color = app.overview.pixel_at(CORNERS[i])
			if not color.is_equal_approx(PALETTE_COLORS[i]):
				return "each painted terrain corner must be in the authoritative map"
		if not await _press(app, "FitDetail"):
			return "the primary 3D full-map header button is missing"
		if app.full_map or not view.visible or app.atlas.visible or view.world_size != Vector2i(512, 512):
			return "the normal detail entry did not open the continuous 512² atlas"
		if view.broad_vertices <= 0 or view.broad_vertices > 4225 or view.near_instances != 0:
			return "whole-map 3D view did not use its bounded terrain mesh"
		var projected := Rect2(Vector2.ZERO, view.size)
		for p: Vector2i in CORNERS:
			var s: Vector2 = view.screen_at(p)
			if not projected.has_point(s):
				return "painted corner %s was cropped in 3D at %s (%s outside %s)" % [str(p), str(dimensions), str(s), str(view.size)]
		var original_zoom: float = view.zoom
		var transform := view.get_global_transform_with_canvas()
		var midpoint := view.size * 0.5
		for i in range(4):
			_mouse(app, transform * midpoint, MOUSE_BUTTON_WHEEL_UP, true)
			_mouse(app, transform * midpoint, MOUSE_BUTTON_WHEEL_UP, false)
		await app.get_tree().create_timer(0.25).timeout
		if not view.zoom < original_zoom:
			return "mouse wheel did not zoom the continuous view"
		var before_pan: Vector2 = view.center
		_drag(app, transform * (view.size * Vector2(0.48, 0.48)), transform * (view.size * Vector2(0.72, 0.55)), MOUSE_BUTTON_LEFT)
		await app.get_tree().process_frame
		if view.center.distance_to(before_pan) <= 16.0:
			return "continuous drag failed to cross 16 world tiles at %s (from %s to %s)" % [str(dimensions), str(before_pan), str(view.center)]
		if not await _press(app, "FitDetail") or app.full_map or not view.visible:
			return "FitDetail did not stay in the continuous 3D view"
		await app.get_tree().create_timer(0.43).timeout
		if view.center.distance_to(Vector2(255.5, 255.5)) > 0.05:
			return "FitDetail input did not reach its handler: center %s, zoom %s at %s" % [str(view.center), str(view.zoom), str(dimensions)]
		for p: Vector2i in CORNERS:
			var after_fit: Vector2 = view.screen_at(p)
			if not Rect2(Vector2.ZERO, view.size).has_point(after_fit):
				return "refitted 3D corner %s projected at %s outside %s: zoom %s, camera %s at %s" % [str(p), str(after_fit), str(view.size), str(view.zoom), str(view.center), str(dimensions)]
		if not await _press(app, "FullMap") or not app.full_map or view.visible:
			return "the FullMap header did not return to 2D"
		if app.world.snapshot_json() != stable:
			return "camera-only changes altered the authoritative simulation"
	var original_selection: Vector2i = app.selected
	var zoom_point: Vector2 = app.overview.get_global_transform_with_canvas() * app.overview.tile_center(FOCUS)
	_mouse(app, zoom_point, MOUSE_BUTTON_WHEEL_UP, true)
	_mouse(app, zoom_point, MOUSE_BUTTON_WHEEL_UP, false)
	await app.get_tree().process_frame
	await app.get_tree().process_frame
	if app.full_map or not view.visible or app.selected != original_selection or view.center.distance_to(Vector2(FOCUS)) > 3:
		return "2D wheel did not open the continuous 3D detail near its real cursor tile"
	if view.near_instances <= 0 or view.near_instances > 2304 or not view.detail_region.has_point(EDIT_TILE):
		return "close 3D view did not switch to the bounded editable cell batch"
	var transform := view.get_global_transform_with_canvas()
	_click(app, transform * view.screen_at(EDIT_TILE))
	await app.get_tree().process_frame
	if app.selected != EDIT_TILE or app.world.snapshot_json() != stable:
		return "actual observer click did not inspect the expected tile"
	app._set_mode(app.Mode.EDITOR)
	app.tool_select.select(app.Tool.PAINT)
	app.tool_select.item_selected.emit(app.Tool.PAINT)
	app.terrain_select.select(1)
	app.radius_input.value = 0
	transform = view.get_global_transform_with_canvas()
	_click(app, transform * view.screen_at(EDIT_TILE))
	await app.get_tree().process_frame
	if app.world.terrain_code(EDIT_TILE.x, EDIT_TILE.y) != 1 or app.world.snapshot_json() == stable:
		return "close-view editor click did not paint the exact native tile"
	var edited: String = app.world.snapshot_json()
	var edit_center: Vector2 = view.center
	_drag(app, transform * (view.size * Vector2(0.48, 0.50)), transform * (view.size * Vector2(0.68, 0.55)), MOUSE_BUTTON_RIGHT)
	await app.get_tree().process_frame
	if view.center.distance_to(edit_center) < 0.2 or app.world.snapshot_json() != edited:
		return "editor RMB drag did not pan safely without an edit"
	return ""
