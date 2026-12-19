extends SceneTree
## Optional rendered pixel regression, outside headless CI. Use an isolated display and no player save.

const FIRST := Vector2i(254, 253)
const SECOND := Vector2i(258, 255)
const THIRD := Vector2i(298, 294)

func _initialize() -> void:
	call_deferred("_run")

func _draw() -> void:
	for i in 2:
		await process_frame
		await RenderingServer.frame_post_draw

func _event(app: Control, at: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.position = at
	event.pressed = pressed
	app.get_viewport().push_input(event, true)

func _click(app: Control, at: Vector2) -> void:
	_event(app, at, true)
	_event(app, at, false)

func _gold_count(image: Image, at: Vector2, radius: int, white := false) -> int:
	var count := 0
	var center := Vector2i(at.round())
	for y in range(maxi(0, center.y - radius), mini(image.get_height(), center.y + radius + 1)):
		for x in range(maxi(0, center.x - radius), mini(image.get_width(), center.x + radius + 1)):
			var c := image.get_pixel(x, y)
			var is_gold := c.r > 0.85 and c.g > 0.72 and c.b > 0.40 and c.b < 0.83 and c.r > c.b + 0.13
			var is_white := c.r > 0.87 and c.g > 0.93 and c.b > 0.89
			if (is_white if white else is_gold):
				count += 1
	return count

func _physical(app: Control, point: Vector2) -> Vector2:
	var logical: Vector2 = app.size
	return point * Vector2(root.size) / logical

func _physical_radius(app: Control, logical_radius: float) -> int:
	# The application Control uses logical units; the image from the actual
	# window uses physical pixels and scales the outline at larger resolutions.
	return ceili(logical_radius * float(root.size.y) / app.size.y)

func _near_count(view: Control, point: Vector2i) -> int:
	return _gold_count(view.viewport.get_texture().get_image(), view.screen_at(point), 23)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [2, 3] or DisplayServer.get_name() == "headless" or not args[0].is_absolute_path() or not DirAccess.dir_exists_absolute(args[0]) or args[1] not in ["fixed", "baseline"]:
		_fail("pass an existing fresh absolute scratch directory and fixed|baseline using a real OpenGL display")
		return
	var expect_stale := args[1] == "baseline"
	root.size = Vector2i(1920, 1080) if args.size() == 3 and args[2] == "1920x1080" else Vector2i(1366, 768)
	var app: Control = load("res://main.tscn").instantiate()
	app.tutorial_preferences_override = args[0].path_join("selection-fixture.cfg")
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_mode(app.Mode.EDITOR)
	var world: Object = app.world
	if not world.begin_world_sized(452, 512, 512) or not world.edit_rect(234, 234, 277, 277, 0, 0, 0).ok or not world.edit_rect(234, 234, 277, 277, 1, 2, 0).ok:
		_fail("cannot create isolated flat 512² world")
		return
	if not world.edit_rect(292, 288, 304, 300, 0, 0, 0).ok or not world.edit_rect(292, 288, 304, 300, 1, 2, 0).ok:
		_fail("cannot flatten the separate broad click test area")
		return
	app._after_world_change()
	app._set_mode(app.Mode.OBSERVER)
	app._focus_detail(FIRST)
	var view: Control = app.world_atlas
	view.focus_tile(FIRST, true, 15.5)
	await _draw()
	var stationary: Vector2 = view.center
	var tick := int(app.ui_snapshot.tick)
	var initial := _near_count(view, FIRST)
	var marked_second := _near_count(view, SECOND)
	_click(app, view.get_global_transform_with_canvas() * view.screen_at(SECOND))
	await _draw()
	var clicked_second := _near_count(view, SECOND)
	var remaining := _near_count(view, FIRST)
	if app.selected != SECOND or view.center != stationary or int(app.ui_snapshot.tick) != tick or initial < 4 or marked_second > 3:
		_fail("invalid baseline for stationary click or outline")
		return
	if expect_stale:
		if clicked_second > 3 or remaining < 4:
			_fail("previous preview did not exhibit expected stale border")
			return
		view.pan_world(Vector2(8, 0))
		await _draw()
		var after_pan := _near_count(view, SECOND)
		if after_pan < 4:
			_fail("previous selected border did not appear after changing region")
			return
		print("GENESIS_STALE_BORDER_REPRODUCED initial=%d stationary_new=%d stale_old=%d after_pan=%d tick=%d" % [initial, clicked_second, remaining, after_pan, tick])
		quit(0)
		return
	if clicked_second < 8 or remaining > 5:
		_fail("selected border did not move to clicked tile within two rendered frames")
		return
	print("GENESIS_VISIBLE_NEAR_SELECTION_OK initial=%d selected=%d cleared=%d tick=%d" % [initial, clicked_second, remaining, tick])
	(app.find_child("FitDetail", true, false) as Button).pressed.emit()
	await create_timer(0.46).timeout
	await _draw()
	stationary = view.center
	var map_location: Vector2 = view.get_global_transform_with_canvas() * view.screen_at(THIRD)
	var visible_before := _gold_count(root.get_texture().get_image(), _physical(app, map_location), _physical_radius(app, 10.0))
	_click(app, map_location)
	await _draw()
	var visible_after := _gold_count(root.get_texture().get_image(), _physical(app, map_location), _physical_radius(app, 10.0))
	if app.selected != THIRD or view.center != stationary or int(app.ui_snapshot.tick) != tick or visible_after < max(8, visible_before + 6):
		_fail("far click did not produce a visible stationary selection border")
		return
	print("GENESIS_VISIBLE_FAR_SELECTION_OK before=%d after=%d tick=%d" % [visible_before, visible_after, tick])
	(app.find_child("FullMap", true, false) as Button).pressed.emit()
	await _draw()
	var target := Vector2i(267, 260)
	var flat: Control = app.overview
	var coord: Vector2 = flat.get_global_transform_with_canvas() * flat.tile_center(target)
	var flat_before := _gold_count(root.get_texture().get_image(), _physical(app, coord), _physical_radius(app, 12.0), true)
	_click(app, coord)
	await _draw()
	var flat_after := _gold_count(root.get_texture().get_image(), _physical(app, coord), _physical_radius(app, 12.0), true)
	if flat.picked != target or app.selected != target or int(app.ui_snapshot.tick) != tick or flat_after < flat_before + 8:
		_fail("2D selection did not respond while stationary")
		return
	print("GENESIS_VISIBLE_2D_SELECTION_OK before=%d after=%d tick=%d" % [flat_before, flat_after, tick])
	print("GENESIS_VISIBLE_SELECTION_OK")
	quit(0)

func _fail(message: String) -> void:
	push_error("GENESIS_SELECTION_SCREEN_FAIL: " + message)
	quit(1)
