extends SceneTree
## Opt-in real OpenGL capture of the running map. The output directory is
## explicit and must be an empty absolute scratch directory. No saves are read.
const InputProbe = preload("res://continuous_atlas_smoke.gd")
const TARGET := Vector2i(131, 186)
const CURSOR := TARGET + Vector2i(4, 2)
var folder: String
var app: Control
var view: Control
var frames: Array[Image] = []
var samples: Array[Dictionary] = []
var start_usec := 0

func _initialize() -> void:
	_capture.call_deferred()

func _capture() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or DisplayServer.get_name() == "headless" or not args[0].is_absolute_path() or not DirAccess.dir_exists_absolute(args[0]):
		_fail("pass an empty absolute scratch directory and 1366x768 or 1920x1080 in a graphical session")
		return
	if not DirAccess.get_files_at(args[0]).is_empty() or not DirAccess.get_directories_at(args[0]).is_empty():
		_fail("scratch directory must be empty")
		return
	if args[1] not in ["1366x768", "1920x1080"]:
		_fail("unsupported capture dimensions")
		return
	folder = args[0]
	root.size = Vector2i(1366, 768) if args[1] == "1366x768" else Vector2i(1920, 1080)
	app = load("res://main.tscn").instantiate()
	app.tutorial_preferences_override = folder.path_join("no-tutorial.cfg")
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_mode(app.Mode.EDITOR)
	var world: Object = app.world
	if not world.begin_world_sized(5402, 512, 512) or not world.edit_rect(121, 176, 145, 199, 0, 0, 0).ok or not world.edit_rect(121, 176, 145, 199, 1, 2, 0).ok:
		_fail("could not prepare native landscape")
		return
	for i in 3:
		world.deposit_brush(135, 190 + i * 2, 0, i + 1, 30, 100)
	if not world.edit_rect(134, 187, 138, 190, 1, 15, 0).ok:
		_fail("could not prepare raised anchor")
		return
	app._after_world_change()
	app._set_mode(app.Mode.GOD)
	if not world.queue_tribe(1, 18, TARGET.x - 3, TARGET.y) or world.advance_ticks(1) != 1:
		_fail("could not create true native tribe")
		return
	app._set_mode(app.Mode.OBSERVER)
	app._focus_detail(TARGET)
	view = app.world_atlas
	await _frame()
	var before: String = world.snapshot_json()
	var where: Vector2 = view.get_global_transform_with_canvas() * view.screen_at(CURSOR)
	var cursor: Vector2 = view.get_global_transform_with_canvas().affine_inverse() * where
	var local_frame: Vector2 = view.to_frame(cursor)
	var ground: Vector3 = view._terrain_ray_hit(view.camera.project_ray_origin(local_frame), view.camera.project_ray_normal(local_frame))
	if not ground.is_finite():
		_fail("cannot resolve actual projected terrain")
		return
	start_usec = Time.get_ticks_usec()
	if not _still("near"):
		return
	for i in 3:
		InputProbe._mouse(app, where, MOUSE_BUTTON_WHEEL_UP, true)
		InputProbe._mouse(app, where, MOUSE_BUTTON_WHEEL_UP, false)
	var max_error := 0.0
	while view.camera_animating():
		await _frame()
		max_error = maxf(max_error, view.from_frame(view.camera.unproject_position(ground)).distance_to(cursor))
		if view.camera_animating() and frames.size() < 11 and not _still("wheel"):
			return
	if not _still("cursor-zoom"):
		return
	var header := app.find_child("FitDetail", true, false) as Button
	InputProbe._click(app, header.get_global_rect().get_center())
	while view.camera_animating():
		await _frame()
		if view.camera_animating() and frames.size() < 24 and not _still("pullback"):
			return
	if not _still("3d-full"):
		return
	if app.full_map or not view.visible or view.displayed_point != TARGET or app.selected != TARGET or world.snapshot_json() != before or max_error > 1.25:
		_fail("pullback changed the native world/selection or the wheel drifted")
		return
	if not _save(max_error):
		return
	print("GENESIS_CAMERA_GL_OK %s %d actual frames max_anchor_error=%.3f" % [args[1], frames.size(), max_error])
	quit(0)

func _frame() -> void:
	await process_frame
	await RenderingServer.frame_post_draw

func _still(label: String) -> bool:
	var image := root.get_texture().get_image()
	if image == null or image.is_empty():
		_fail("could not capture the actual framebuffer")
		return false
	var name := "%03d-%s.png" % [frames.size(), label]
	var camera_center: Vector2 = view.center
	samples.append({"name": name, "time_ms": (Time.get_ticks_usec() - start_usec) / 1000.0,
		"zoom": view.zoom, "center": [camera_center.x, camera_center.y]})
	frames.append(image)
	return true

func _save(max_error: float) -> bool:
	for i in frames.size():
		if frames[i].save_png(folder.path_join(samples[i].name)) != OK:
			_fail("could not write captured framebuffer")
			return false
	var manifest := FileAccess.open(folder.path_join("frames.json"), FileAccess.WRITE)
	if manifest == null:
		_fail("could not write frame timestamps")
		return false
	manifest.store_string(JSON.stringify({"width": frames[0].get_width(), "height": frames[0].get_height(),
		"max_anchor_error_logical_px": max_error, "frames": samples}, "\t") + "\n")
	return true

func _fail(detail: String) -> void:
	push_error("GENESIS_CAMERA_GL_FAIL: " + detail)
	quit(1)
