extends RefCounted
## Regression for the visible outline on the first click, without waiting for hover or a simulation tick.
const InputProbe = preload("res://continuous_atlas_smoke.gd")
const BROAD := Vector2i(250, 256)
const CLOSE := Vector2i(461, 463)
const PAUSED := Vector2i(459, 462)
const RUNNING := Vector2i(464, 465)
const INSPECT := Vector2i(463, 461)

static func _settle(app: Control) -> void:
	await app.get_tree().process_frame
	await app.get_tree().process_frame

static func _screen(view: Control, local: Vector2) -> Vector2:
	return view.get_global_transform_with_canvas() * local

static func _motion(app: Control, at: Vector2, from: Vector2, button_mask := 0) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.relative = at - from
	event.screen_relative = at - from
	event.button_mask = button_mask
	app.get_viewport().push_input(event, true)

static func _press_sidebar(app: Control, id: String) -> void:
	var button: Control = app.find_child(id, true, false)
	if button == null or not button.is_visible_in_tree():
		return
	var parent := button.get_parent()
	while parent != null:
		if parent is ScrollContainer:
			parent.ensure_control_visible(button)
			break
		parent = parent.get_parent()
	await app.get_tree().process_frame
	InputProbe._click(app, _screen(button, button.size / 2.0))
	await app.get_tree().process_frame

static func exercise(app: Control) -> String:
	var original_world: Object = app.world
	var original_mode: int = app.mode
	var original_window := app.get_tree().root.size
	var original_wait: float = app.timeline.wait_time
	app.world = ClassDB.instantiate("GenesisWorld")
	app.get_tree().root.size = Vector2i(1366, 768)
	var failure := await _verify(app)
	app._set_paused(true)
	app.timeline.wait_time = original_wait
	app.world = original_world
	app.get_tree().root.size = original_window
	app._set_mode(original_mode)
	app._after_world_change()
	await _settle(app)
	if failure.is_empty():
		print("GENESIS_TILE_SELECTION_UI_OK")
	return failure

static func _verify(app: Control) -> String:
	var world: Object = app.world
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_world_sized(528, 512, 512):
		return "selection fixture failed to create the map"
	for center: Vector2i in [BROAD, CLOSE]:
		var lo := center - Vector2i.ONE * 24
		var hi := center + Vector2i.ONE * 24
		if not world.edit_rect(lo.x, lo.y, hi.x, hi.y, 1, 2, 0).ok or not world.edit_rect(lo.x, lo.y, hi.x, hi.y, 0, 0, 0).ok:
			return "selection fixture failed to prepare visible flat terrain"
	app._after_world_change()
	app._set_mode(app.Mode.OBSERVER)
	await _settle(app)
	if not await InputProbe._press(app, "FullMap"):
		return "explicit 2D tab unavailable"
	var immutable: String = world.snapshot_json()
	var first_2d := Vector2i(253, 252)
	var overview: Control = app.overview
	InputProbe._click(app, _screen(overview, overview.tile_center(first_2d)))
	await app.get_tree().process_frame
	if not app.full_map or app.selected != first_2d or overview.picked != first_2d or not _readout_contains(app, first_2d):
		return "the first 2D click did not select and display the correct cell"

	if not await InputProbe._press(app, "FitDetail"):
		return "could not enter broad 3D through Show full map"
	var atlas: Control = app.world_atlas
	if app.full_map or not atlas.visible or atlas.near_instances != 0:
		return "broad selection fixture did not reach the production whole-world 3D view"
	var before := _counts(atlas)
	InputProbe._click(app, _screen(atlas, atlas.screen_at(BROAD)))
	await app.get_tree().process_frame
	var failure := _assert_click(app, atlas, BROAD, before, "broad first click")
	if not failure.is_empty():
		return failure

	if not await InputProbe._press(app, "FullMap"):
		return "could not return to overview for near 3D"
	var zoom_cursor := _screen(overview, overview.tile_center(CLOSE))
	InputProbe._mouse(app, zoom_cursor, MOUSE_BUTTON_WHEEL_UP, true)
	InputProbe._mouse(app, zoom_cursor, MOUSE_BUTTON_WHEEL_UP, false)
	await _settle(app)
	if app.full_map or not atlas.visible or atlas.near_instances <= 0 or app.selected != BROAD:
		return "wheel zoom did not enter production near 3D"
	if not app.paused:
		return "near Observer fixture was not paused"
	var tick := int(app.ui_snapshot.tick)
	before = _counts(atlas)
	var mouse := _screen(atlas, atlas.screen_at(PAUSED))
	InputProbe._click(app, mouse)
	await app.get_tree().process_frame
	failure = _assert_click(app, atlas, PAUSED, before, "stationary paused first click")
	if not failure.is_empty():
		return failure
	if int(app.ui_snapshot.tick) != tick:
		return "paused outline should not depend on an advance"

	# The real Run button enables normal runtime state; a long interval proves
	# a click displays in that state before the next scheduled simulation tick.
	await _press_sidebar(app, "RunPause")
	if app.paused or app.timeline.is_stopped():
		return "fixture could not enter running Observer"
	# The real pacing controller sets its interval on resume; park this
	# isolated fixture after confirming that the production timer armed.
	app.timeline.stop()
	before = _counts(atlas)
	var at := _screen(atlas, atlas.screen_at(RUNNING))
	InputProbe._click(app, at)
	await app.get_tree().process_frame
	failure = _assert_click(app, atlas, RUNNING, before, "stationary running first click")
	if not failure.is_empty():
		return failure
	if int(app.ui_snapshot.tick) != tick:
		return "running-outline test must show the cell before the next tick"
	var rendered := _counts(atlas)
	_motion(app, _screen(atlas, atlas.screen_at(PAUSED)), at)
	await app.get_tree().process_frame
	if app.selected != RUNNING or atlas.displayed_point != RUNNING or _counts(atlas) != rendered:
		return "hover replaced the committed running selection"
	await _press_sidebar(app, "RunPause")
	if not app.paused:
		return "could not pause after the running selection"

	app._set_mode(app.Mode.EDITOR)
	app.tool_select.select(app.Tool.INSPECT)
	app.tool_select.item_selected.emit(app.Tool.INSPECT)
	await _settle(app)
	before = _counts(atlas)
	var origin := _screen(atlas, atlas.screen_at(INSPECT))
	var jitter := origin + Vector2(1.0, 0.0)
	InputProbe._mouse(app, origin, MOUSE_BUTTON_LEFT, true)
	_motion(app, jitter, origin, MOUSE_BUTTON_MASK_LEFT)
	InputProbe._mouse(app, jitter, MOUSE_BUTTON_LEFT, false)
	await app.get_tree().process_frame
	failure = _assert_click(app, atlas, INSPECT, before, "Editor Inspect below pan threshold")
	if not failure.is_empty():
		return failure
	var center_before: Vector2 = atlas.center
	InputProbe._drag(app, _screen(atlas, atlas.size * Vector2(0.47, 0.47)),
		_screen(atlas, atlas.size * Vector2(0.68, 0.55)), MOUSE_BUTTON_LEFT)
	await _settle(app)
	if atlas.center.distance_to(center_before) <= 0.25 or app.selected != INSPECT or atlas.displayed_point != INSPECT:
		return "Editor drag threshold did not pan while preserving the committed outline"
	if world.snapshot_json() != immutable:
		return "view clicks, hover or drag changed the native simulation"
	return ""

static func _counts(atlas: Control) -> Vector3i:
	return Vector3i(atlas.selection_draws, atlas.grid_draws, atlas.overview_builds)

static func _readout_contains(app: Control, point: Vector2i) -> bool:
	return app.pick_label.text.contains("%d,%d" % [point.x, point.y])

static func _assert_click(app: Control, atlas: Control, point: Vector2i, before: Vector3i, label: String) -> String:
	var after := _counts(atlas)
	if app.selected != point or atlas.displayed_point != point or not _readout_contains(app, point):
		return "%s did not commit/render %s (selected %s, rendered %s)" % [label, str(point), str(app.selected), str(atlas.displayed_point)]
	if after.x <= before.x or after.y != before.y or after.z != before.z:
		return "%s did not redraw only selection (counters before %s and after %s)" % [label, str(before), str(after)]
	return ""
