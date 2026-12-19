extends RefCounted
## Tests the exact running 3D controls, at live frame time and actual camera projection.
const InputProbe = preload("res://continuous_atlas_smoke.gd")
const MAP_SIZE := Vector2i(512, 512)
const CENTER := Vector2i(342, 318)
const PICK := CENTER + Vector2i(-3, 2)
const ANCHOR := CENTER + Vector2i(4, 3)
const TOLERANCE := 1.25


static func exercise(app: Control) -> String:
	var old_world: Object = app.world
	var old_size := app.get_window().size
	var old_mode: int = app.mode
	var old_section: String = app.active_section
	var old_paused: bool = app.paused
	var old_camera: Dictionary = app.world_atlas.capture_view_pose()
	app._set_paused(true)
	app.world = ClassDB.instantiate("GenesisWorld")
	var error := await _test(app)
	app.world_atlas.cancel_camera_motion()
	app.world = old_world
	app.get_window().size = old_size
	app._set_mode(old_mode)
	app._after_world_change()
	app.world_atlas.restore_view_pose(old_camera)
	app._show_hud_section(old_section)
	app._set_paused(old_paused)
	await app.get_tree().process_frame
	if error.is_empty():
		print("GENESIS_CAMERA_MOTION_UI_OK")
	return error


static func _test(app: Control) -> String:
	var world: Object = app.world
	if world == null:
		return "camera fixture has no native world"
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_world_sized(821, MAP_SIZE.x, MAP_SIZE.y):
		return "camera fixture could not create a world"
	if not world.edit_rect(312, 288, 371, 348, 0, 0, 0).ok or not world.edit_rect(312, 288, 371, 348, 1, 1, 0).ok:
		return "camera fixture could not prepare visible flat land"
	if not world.edit_rect(345, 319, 349, 323, 1, 18, 0).ok:
		return "camera fixture could not prepare an elevated cursor target"
	app._after_world_change()
	app._set_mode(app.Mode.OBSERVER)
	var atlas: Control = app.world_atlas
	var snapshot: String = world.snapshot_json()
	var cached: int = atlas.overview_builds
	for dimensions: Vector2i in [Vector2i(1366, 768), Vector2i(1920, 1080)]:
		app.get_window().size = dimensions
		await _layout(app)
		if app.full_map or not atlas.is_visible_in_tree() or app.overview.is_visible_in_tree() or not _fits(atlas):
			return "default view failed to include all corners in one 3D atlas at %s" % str(dimensions)
		app._focus_detail(CENTER)
		await _layout(app)
		var transform := atlas.get_global_transform_with_canvas()
		InputProbe._click(app, transform * atlas.screen_at(PICK))
		await _layout(app)
		if app.selected != PICK or atlas.displayed_point != PICK:
			return "camera test cannot pick the native terrain before animation"

		var cursor: Vector2 = atlas.screen_at(ANCHOR)
		var pixel: Vector2 = atlas.to_frame(cursor)
		var anchor: Vector3 = atlas._terrain_ray_hit(atlas.camera.project_ray_origin(pixel), atlas.camera.project_ray_normal(pixel))
		if not anchor.is_finite() or anchor.y < 2.0 or cursor.distance_to(atlas.size * 0.5) < 20.0:
			return "camera fixture did not target an off-center elevated cell"
		var start: float = atlas.zoom
		var target := start / pow(atlas.WHEEL_FACTOR, 3.0)
		for i in 3:
			_wheel(app, transform * cursor, MOUSE_BUTTON_WHEEL_UP)
		if not atlas.camera_animating() or not is_equal_approx(atlas.zoom, start):
			return "wheel did not start a smooth multi-frame pull-in"
		var count := 0
		var last := start
		var max_error := 0.0
		for i in 11:
			await app.get_tree().create_timer(0.025).timeout
			var now: float = atlas.zoom
			if now > last + 0.001:
				return "accumulated notches reversed zoom"
			if now < last - 0.001 and now > target + 0.001:
				count += 1
			last = now
			max_error = maxf(max_error, atlas.from_frame(atlas.camera.unproject_position(anchor)).distance_to(cursor))
		if count < 2 or not is_equal_approx(atlas.zoom, target) or atlas.camera_animating() or max_error > TOLERANCE:
			return "animated zoom drift/cadence at %s: %d intermediate frames, %.3f px anchor error, zoom %s → %s" % [dimensions, count, max_error, atlas.zoom, target]
		if app.selected != PICK or atlas.displayed_point != PICK:
			return "wheel zoom changed the selected tile or outline"

		var zoom_in: float = atlas.zoom
		_wheel(app, transform * cursor, MOUSE_BUTTON_WHEEL_DOWN)
		await app.get_tree().create_timer(0.055).timeout
		if atlas.zoom <= zoom_in or not atlas.camera_animating():
			return "reverse wheel did not animate zoom-out"
		var drag_from := transform * (atlas.size * Vector2(0.40, 0.58))
		var drag_to := transform * (atlas.size * Vector2(0.58, 0.61))
		var center_before: Vector2 = atlas.center
		InputProbe._drag(app, drag_from, drag_to, MOUSE_BUTTON_RIGHT)
		var drag_result: Vector2 = atlas.center
		await app.get_tree().create_timer(0.23).timeout
		if atlas.camera_animating() or atlas.center.distance_to(drag_result) > 0.02 or drag_result.distance_to(center_before) < 0.5 \
				or app.selected != PICK or app.tile_context.visible:
			return "drag did not cancel wheel without producing a click or menu"

		var near_zoom: float = atlas.zoom
		var near_center: Vector2 = atlas.center
		if not await InputProbe._press(app, "FitDetail"):
			return "primary full-map button is not available"
		if not atlas.camera_animating() or app.full_map or app.selected != PICK:
			return "full-map button switched view, snapped, or lost the original selection"
		await app.get_tree().create_timer(0.065).timeout
		if atlas.zoom <= near_zoom or atlas.center.distance_to(near_center) <= 0.05 or atlas.center.distance_to(atlas._world_middle()) < 0.05:
			return "3D fit did not progress gently between its start and finish"
		await app.get_tree().create_timer(0.38).timeout
		if app.full_map or atlas.camera_animating() or not _fits(atlas) or app.selected != PICK or atlas.displayed_point != PICK:
			return "3D pullback did not finish fitted with its original outline"
		var lod := await _lod_transition(app, atlas, dimensions)
		if not lod.is_empty():
			return lod
		if atlas.overview_builds != cached or world.snapshot_json() != snapshot or atlas.broad_vertices > 4225:
			return "camera operation rebuilt the native terrain or modified the simulation"
		atlas.fit_world()
	print("GENESIS_CAMERA_ANCHOR_MEASURED_OK")

	if not await InputProbe._press(app, "FullMap") or not app.full_map or atlas.visible:
		return "explicit 2D full-map route was lost"
	var overview: Control = app.overview
	var cursor_2d: Vector2 = overview.get_global_transform_with_canvas() * overview.tile_center(CENTER)
	_wheel(app, cursor_2d, MOUSE_BUTTON_WHEEL_UP)
	await _layout(app)
	if app.full_map or app.selected != PICK:
		return "returning to 3D from the explicit overview moved the selection"

	app._set_mode(app.Mode.GOD)
	if not world.queue_resident_at(0, CENTER.x, CENTER.y) or world.advance_ticks(1) != 1:
		return "camera fixture could not create a native follow target"
	app._refresh()
	if app.resident_ids.is_empty():
		return "camera fixture lacks follow entry"
	app.resident_select.select(1)
	app.resident_select.item_selected.emit(1)
	var id: int = app.follow_id
	var subject: Vector2i = app.selected
	var follow_cursor := atlas.get_global_transform_with_canvas() * (atlas.size * Vector2(0.46, 0.55))
	_wheel(app, follow_cursor, MOUSE_BUTTON_WHEEL_UP)
	if not await _motion_finished(app, atlas):
		return "camera wheel did not settle before inspecting the resident"
	var frame_center: Vector2 = atlas.center
	var frame_zoom: float = atlas.zoom
	var moved := false
	var live_position := subject
	for i in 40:
		if world.advance_ticks(1) != 1:
			return "camera fixture could not advance native resident"
		app._refresh()
		var person: Dictionary = app._selected_resident()
		if not person.is_empty():
			live_position = Vector2i(int(person.x), int(person.y))
			if live_position != subject:
				moved = true
				break
	await _layout(app)
	if (not moved or id <= 0 or app.follow_id != id or app.follow_camera_enabled or app.selected != subject
			or atlas.displayed_point != subject or atlas.center.distance_to(frame_center) > 0.01
			or not is_equal_approx(atlas.zoom, frame_zoom)):
		return "pointer zoom lost the resident card, changed a selection, or snapped after a moving resident tick"
	if not app.selection_card.summary_label.text.contains("%d, %d" % [live_position.x, live_position.y]):
		return "resident card is showing the frozen tile instead of the resident's current coordinates"
	var lesson := await _tutorial_roundtrip(app, atlas, world, id, subject, false)
	if not lesson.is_empty():
		return lesson
	# Also open the lesson during real wheel input. The normal view should
	# freeze at the current pose, not finish its animation behind practice.
	app._rotate()
	_wheel(app, follow_cursor, MOUSE_BUTTON_WHEEL_DOWN)
	lesson = await _tutorial_roundtrip(app, atlas, world, id, subject, true)
	if not lesson.is_empty():
		return lesson
	if not app.resident_select.allow_reselect:
		return "the same resident cannot be chosen again to resume camera tracking"
	app.resident_select.item_selected.emit(app.resident_select.selected)
	var tracking: Dictionary = app._selected_resident()
	var resumed := Vector2i(int(tracking.x), int(tracking.y))
	if not app.follow_camera_enabled or app.selected != resumed or atlas.center.distance_to(Vector2(resumed)) > 0.01:
		return "explicitly resuming follow did not track the same resident's new location"
	return ""


static func _tutorial_roundtrip(app: Control, atlas: Control, world: Object, resident: int,
		tile: Vector2i, in_flight: bool) -> String:
	var before_lesson: Dictionary = atlas.capture_view_pose()
	if atlas.camera_animating() != in_flight or not app._enter_tutorial() or atlas.camera_animating():
		return "practice did not isolate the normal camera motion (in_flight=%s)" % in_flight
	await _layout(app)
	app._leave_tutorial()
	await _layout(app)
	if (app.world != world or app.full_map or app.follow_id != resident or app.follow_camera_enabled
			or app.selected != tile or atlas.displayed_point != tile or atlas.turn != before_lesson.turn
			or atlas.center.distance_to(before_lesson.center) > 0.01 or not is_equal_approx(atlas.zoom, before_lesson.zoom)):
		return ("tutorial did not restore 3D state: in_flight=%s world=%s 2d=%s follow=%s lock=%s tile=%s outline=%s yaw=%s center_delta=%.4f zoom_delta=%.4f"
			% [in_flight, app.world == world, app.full_map, app.follow_id == resident, app.follow_camera_enabled,
				app.selected == tile, atlas.displayed_point == tile, atlas.turn == before_lesson.turn,
				atlas.center.distance_to(before_lesson.center), absf(atlas.zoom - float(before_lesson.zoom))])
	return ""


static func _lod_transition(app: Control, atlas: Control, dimensions: Vector2i) -> String:
	atlas.focus_tile(CENTER, true, 46.0)
	await _layout(app)
	var cursor: Vector2 = atlas.screen_at(ANCHOR)
	var pointer := atlas.get_global_transform_with_canvas() * cursor
	var exact: float = atlas._surface(Vector2(ANCHOR))
	var broad: float = atlas._broad_surface(Vector2(ANCHOR))
	if absf(exact - broad) < 1.5 or not atlas.detail_region.has_point(ANCHOR):
		return "LOD fixture does not have a raised tile missed by far terrain samples"
	for button: MouseButton in [MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_UP]:
		_wheel(app, pointer, button)
		var drift := 0.0
		for i in 11:
			await app.get_tree().create_timer(0.025).timeout
			drift = maxf(drift, atlas.screen_at(ANCHOR).distance_to(cursor))
		var coarse := button == MOUSE_BUTTON_WHEEL_DOWN
		if drift > TOLERANCE or atlas.camera_animating() or atlas.detail_region.has_point(ANCHOR) == coarse 				or not is_equal_approx(atlas._surface(Vector2(ANCHOR)), broad if coarse else exact) 				or app.selected != PICK or atlas.displayed_point != PICK:
			return "visible terrain jumped across LOD at %s: coarse=%s, %.3f px" % [dimensions, coarse, drift]
	return ""


static func _fits(atlas: Control) -> bool:
	if atlas.center.distance_to(atlas._world_middle()) > 0.08:
		return false
	var bounds := Rect2(Vector2.ZERO, atlas.size)
	for corner: Vector2i in [Vector2i.ZERO, Vector2i(MAP_SIZE.x - 1, 0), Vector2i(0, MAP_SIZE.y - 1), MAP_SIZE - Vector2i.ONE]:
		if not bounds.has_point(atlas.screen_at(corner)):
			return false
	return true


static func _wheel(app: Control, pos: Vector2, button: MouseButton) -> void:
	InputProbe._mouse(app, pos, button, true)
	InputProbe._mouse(app, pos, button, false)


static func _motion_finished(app: Control, atlas: Control) -> bool:
	# Godot's SceneTree timers and the camera's monotonic clock need not
	# advance together on a headless CI host. Await the real camera state.
	var timeout := Time.get_ticks_msec() + 1500
	while atlas.camera_animating() and Time.get_ticks_msec() < timeout:
		await app.get_tree().process_frame
	return not atlas.camera_animating()


static func _layout(app: Control) -> void:
	for i in 3:
		await app.get_tree().process_frame
