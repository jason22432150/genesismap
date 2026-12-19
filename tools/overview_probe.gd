extends SceneTree
## Regression coverage for the real app's overview/detail lifecycle.
## Only use a fresh scratch database and a scratch tutorial preference file.
const MARKER_NW := [0x48, 0x76, 0x5d, 0xff]
const MARKER_SE := [0x96, 0x8c, 0xaf, 0xff]


func _initialize() -> void:
	call_deferred("_run")


func _scratch_is_fresh(path: String) -> bool:
	for suffix in ["", "-wal", "-shm", "-journal", ".tutorial.cfg", ".auto.sqlite3"]:
		if FileAccess.file_exists(path + suffix):
			return false
	return true


func _layout_ready() -> void:
	await process_frame
	await process_frame
	await process_frame


func _fit_issue(app: Control, expected_world: Vector2i) -> String:
	var overview: Control = app.get("overview")
	var atlas: Control = app.get("atlas")
	var world: Object = app.get("world")
	if world.map_size() != expected_world or not bool(app.get("full_map")) or overview == null or atlas == null:
		return "unexpected world dimensions or full-map state"
	if not overview.is_visible_in_tree() or atlas.is_visible_in_tree():
		return "full and local view visibility disagree"
	var fitted: Rect2 = overview.call("fit_rect")
	var allocated := overview.get_global_rect()
	if fitted.size.x <= 1.0 or fitted.size.y <= 1.0:
		return "full-map fit is empty"
	var global_fit := Rect2(allocated.position + fitted.position, fitted.size)
	if not allocated.grow(0.75).encloses(global_fit) or not app.get_global_rect().grow(0.75).encloses(global_fit):
		return "terrain extends outside the allocated viewport"
	var ratio := float(expected_world.x) / float(expected_world.y)
	if absf(fitted.size.x - fitted.size.y * ratio) > maxf(ratio, 1.0) * 2.0:
		return "fit does not preserve world proportions"
	var tool_scroll := app.find_child("ToolScroll", true, false) as Control
	var chrome: Array = [tool_scroll, app.get("region_label"), app.get("pick_label"),
		app.get("status_label"), app.get("tutorial_panel")]
	for item in chrome:
		var hud := item as Control
		if hud != null and hud.is_visible_in_tree() and global_fit.intersects(hud.get_global_rect()):
			return "terrain draw is under visible HUD controls"
	return ""


func _detail_issue(app: Control, target: Vector2i) -> String:
	var world: Object = app.get("world")
	var overview: Control = app.get("overview")
	var atlas: Control = app.get("atlas")
	if bool(app.get("full_map")) or overview.is_visible_in_tree() or not atlas.is_visible_in_tree():
		return "focus did not switch to just the local 3D atlas"
	var origin: Vector2i = app.get("region")
	var local := target - origin
	if Vector2i(app.get("selected")) != target or not Rect2i(0, 0, 16, 16).has_point(local):
		return "selected world point falls outside its local X/Z window"
	var index := local.y * 16 + local.x
	var cells: Array = atlas.get("tile_data")
	var native_cell: PackedInt32Array = world.tile_info(target.x, target.y)
	if cells.size() != 256 or native_cell.size() != 4 or cells[index] != native_cell or atlas.call("_cell_position", index) != local:
		return "local X/Z geometry or native terrain indexing mismatched"
	return ""


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].is_absolute_path() or not _scratch_is_fresh(args[0]):
		_fail("pass a single fresh absolute scratch archive")
		return
	var database: String = args[0]
	var preferences_path := database + ".tutorial.cfg"
	root.size = Vector2i(1366, 768)
	var app: Control = load("res://main.tscn").instantiate()
	app.set("archive_override", database)
	app.set("tutorial_preferences_override", preferences_path)
	root.add_child(app)
	await _layout_ready()
	app.call("_maybe_show_launch_tutorial")
	var welcome: Control = app.get("tutorial_panel")
	var overview: Control = app.get("overview")
	for dimensions in [Vector2i(1366, 768), Vector2i(1920, 1080)]:
		root.size = dimensions
		await _layout_ready()
		var welcome_issue := _fit_issue(app, Vector2i(512, 512))
		var square: Rect2 = overview.call("fit_rect")
		if not welcome.is_visible_in_tree() or not welcome_issue.is_empty() or square.size.y < 400.0:
			_fail("fresh launch with welcome at %s must keep a usable 400+ logical pixel terrain: %s (%s)" % [dimensions, welcome_issue, square.size])
			return
	print("GENESIS_WELCOME_FIT_OK")
	welcome.hide()
	root.size = Vector2i(1366, 768)
	await _layout_ready()
	var world: Object = app.get("world")
	var initial_snapshot: String = world.snapshot_json()
	var initial_version: int = int(JSON.parse_string(initial_snapshot).version)
	var issue := _fit_issue(app, Vector2i(512, 512))
	if not issue.is_empty():
		_fail("startup 512 × 512 at 1366 × 768: " + issue)
		return
	if world.overview_size() != Vector2i(512, 512) or world.overview_pixels().size() != 512 * 512 * 4:
		_fail("512 × 512 must produce a complete one-to-one terrain image")
		return
	var first_target := Vector2i(384, 317)
	app.call("_focus_detail", first_target)
	await _layout_ready()
	issue = _detail_issue(app, first_target)
	if not issue.is_empty():
		_fail("starting world zoom-in: " + issue)
		return
	var atlas: Control = app.get("atlas")
	var old_rotation: int = atlas.get("turn")
	var old_zoom: float = atlas.get("zoom")
	app.call("_rotate")
	atlas.call("zoom_by", -2.0)
	if int(atlas.get("turn")) == old_rotation or float(atlas.get("zoom")) == old_zoom:
		_fail("local view no longer supports rotation and zoom")
		return
	app.call("_show_full_map")
	await _layout_ready()
	issue = _fit_issue(app, Vector2i(512, 512))
	if not issue.is_empty() or world.snapshot_json() != initial_snapshot:
		_fail("view-only controls changed terrain/snapshot, or full fit was not restored: " + issue)
		return

	app.call("_set_mode", 1)
	var seed_input: LineEdit = app.get("seed_input")
	var width_input: SpinBox = app.get("width_input")
	var height_input: SpinBox = app.get("height_input")
	seed_input.text = "826"
	width_input.value = 1536
	height_input.value = 768
	app.call("_reset")
	await _layout_ready()
	issue = _fit_issue(app, Vector2i(1536, 768))
	if not issue.is_empty():
		_fail("new rectangular world did not reset to fit: " + issue)
		return
	var revision_before: int = world.overview_revision()
	if not world.edit_brush(0, 0, 0, 0, 1, 0).ok or not world.edit_brush(1535, 767, 0, 0, 6, 0).ok:
		_fail("could not place exact terrain markers")
		return
	app.call("_refresh")
	var rectangular_snapshot: String = world.snapshot_json()
	if world.overview_revision() <= revision_before:
		_fail("successful terrain override did not invalidate the overview")
		return
	var sampled: Vector2i = world.overview_size()
	var pixels: PackedByteArray = world.overview_pixels()
	if sampled != Vector2i(1024, 512) or pixels.size() != sampled.x * sampled.y * 4 or pixels.slice(0, 4) != PackedByteArray(MARKER_NW) or pixels.slice(pixels.size() - 4) != PackedByteArray(MARKER_SE):
		_fail("bounded sample did not preserve both authoritative endpoint markers")
		return
	if world.snapshot_json() != rectangular_snapshot or int(JSON.parse_string(rectangular_snapshot).version) != initial_version:
		_fail("overview cache or new camera state leaked into versioned simulation data")
		return
	app.call("_save")
	if not FileAccess.file_exists(database):
		_fail("normal manual save did not create scratch archive")
		return
	app.call("_focus_detail", Vector2i(1535, 767))
	await _layout_ready()
	issue = _detail_issue(app, Vector2i(1535, 767))
	if not issue.is_empty():
		_fail("far rectangular corner could not enter native detail: " + issue)
		return
	app.call("_start_demo")
	await _layout_ready()
	issue = _fit_issue(app, Vector2i(64, 64))
	if not issue.is_empty():
		_fail("starting the survival demo did not reset to full fit: " + issue)
		return
	app.call("_focus_detail", Vector2i(42, 42))
	await _layout_ready()
	if not _detail_issue(app, Vector2i(42, 42)).is_empty():
		_fail("could not leave demo overview prior to load")
		return
	root.size = Vector2i(1920, 1080)
	app.call("_load_save", false)
	await _layout_ready()
	issue = _fit_issue(app, Vector2i(1536, 768))
	if not issue.is_empty() or world.snapshot_json() != rectangular_snapshot or world.overview_pixels() != pixels:
		_fail("load at 1920 × 1080 did not restore the exact whole world and sample: " + issue)
		return

	print("GENESIS_OVERVIEW_RESET_OK")
	quit(0)


func _fail(reason: String) -> void:
	push_error("GENESIS_OVERVIEW_RESET_FAIL: " + reason)
	quit(1)
