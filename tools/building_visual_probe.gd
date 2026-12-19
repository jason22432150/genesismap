extends SceneTree
## Launch against either #20 or the visual correction with a new sandbox.
const HOME := Vector2i(25, 25)
const WOOD := Vector2i(24, 25)
const STONE := Vector2i(25, 24)
var app: Control
var folder := ""
var trial := ""


func _initialize() -> void:
	call_deferred("_run")


func _frames(n: int = 3) -> void:
	for i in n:
		await process_frame
		await RenderingServer.frame_post_draw


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[0].is_absolute_path() or args[1] not in ["legacy", "actual"] or DisplayServer.get_name() == "headless":
		return _fail("expected a real desktop plus absolute empty output folder and legacy|actual")
	folder = args[0]
	trial = args[1]
	if not DirAccess.dir_exists_absolute(folder) or FileAccess.file_exists(folder.path_join("tip.cfg")) \
			or FileAccess.file_exists(folder.path_join(trial + ".png")):
		return _fail("use an existing fresh output directory, not a previous run or any player profile")
	root.size = Vector2i(1600, 900)
	var config := ConfigFile.new()
	config.set_value("tutorial", "seen", true)
	if config.save(folder.path_join("tip.cfg")) != OK:
		return _fail("cannot configure a scratch Launch tutorial preference")
	app = load("res://main.tscn").instantiate()
	app.archive_override = folder.path_join("sandbox.sqlite3")
	app.tutorial_preferences_override = folder.path_join("tip.cfg")
	app.hud_preferences_override = folder.path_join("interface.cfg")
	app.display_preferences_override = folder.path_join("display.cfg")
	root.add_child(app)
	await _frames()
	if app.world == null:
		return _fail("no native game bridge")
	app.auto_enabled = false
	var result: Dictionary = _legacy() if trial == "legacy" else _actual()
	if result.is_empty():
		return _fail("native scene could not create the fixture")
	app._set_mode(app.Mode.OBSERVER)
	app._show_hud_section("")
	app._focus_detail(result.center)
	var atlas: Control = app.world_atlas
	atlas.focus_tile(result.center, true, float(result.zoom))
	await _frames()
	if app.full_map or not atlas.visible:
		return _fail("native 3D is not visible")
	var point: Vector2 = atlas.get_global_transform_with_canvas() * atlas.screen_at(result.inspect)
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = point
		event.pressed = down
		root.push_input(event, true)
	await _frames()
	if app.selected != result.inspect:
		# A raised roof may pick a different cell of the same real footprint.
		var selected: Dictionary = app.occupied_buildings.get(app.selected, {})
		if selected.is_empty() or not selected.rect.has_point(result.inspect):
			return _fail("native camera click did not inspect the requested same building")
	var image: Image = root.get_texture().get_image()
	if image == null or image.is_empty() or image.get_size() != Vector2i(1600, 900):
		return _fail("could not capture actual native viewport")
	if image.save_png(folder.path_join(trial + ".png")) != OK:
		return _fail("could not save real OpenGL pixels")
	var check := FileAccess.open(folder.path_join(trial + "-snapshot.json"), FileAccess.WRITE)
	if check == null:
		return _fail("could not compare native snapshots")
	check.store_string(app.world.snapshot_json())
	print("GENESIS_BUILDING_SCALE_GL_OK ", trial, " scene=", atlas.scene_pixels(),
		" camera=", atlas.center, "/", atlas.zoom, " visual=", atlas.object_layer.render_diagnostics(),
		" site=", atlas.object_layer.site_state(HOME), " selection=", app.selected)
	quit(0)


func _legacy() -> Dictionary:
	var world: Object = app.world
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_world_sized(42, 64, 64) \
			or not world.edit_rect(17, 17, 45, 45, 0, 0, 0).ok \
			or not world.edit_rect(17, 17, 45, 45, 1, 1, 0).ok:
		return {}
	for row: Array in [[HOME, 1, 200], [WOOD, 2, 22], [STONE, 3, 22]]:
		if not world.deposit_brush(row[0].x, row[0].y, 0, row[1], row[2], 100).ok:
			return {}
	app._after_world_change()
	app._set_mode(app.Mode.GOD)
	if not world.queue_tribe(0, 3, HOME.x, HOME.y):
		return {}
	var xz := [Vector2i(25, 27), Vector2i(27, 25), Vector2i(23, 25), Vector2i(26, 23)]
	for i in xz.size():
		if not world.queue_resident_at(i, xz[i].x, xz[i].y):
			return {}
	if world.advance_ticks(1) != 1:
		return {}
	var projection: Dictionary = JSON.parse_string(world.view_json())
	if projection.tribes.size() != 1:
		return {}
	var id := int(projection.tribes[0].id)
	if not world.queue_tribe_harvest(id, WOOD.x, WOOD.y, 1, 12) \
			or not world.queue_tribe_harvest(id, WOOD.x, WOOD.y, 1, 10) \
			or not world.queue_tribe_harvest(id, STONE.x, STONE.y, 2, 12) \
			or not world.queue_tribe_harvest(id, STONE.x, STONE.y, 2, 10) or world.advance_ticks(1) != 1:
		return {}
	for i in 3:
		if not world.queue_tribe_build(id, i):
			return {}
	if world.advance_ticks(1) != 1:
		return {}
	app._refresh()
	var built: Dictionary = app.ui_snapshot.tribes[0].economy
	if not built.settlement or not built.warehouse or not built.workshop or not built.get("placed", []).is_empty():
		return {}
	app.world_title_code = "legacy_visual_fixture"
	return {"center": HOME, "inspect": HOME, "zoom": 7.1}


func _actual() -> Dictionary:
	var world: Object = app.world
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_residential_demo():
		return {}
	app._set_mode(app.Mode.OBSERVER)
	app._after_world_change()
	app.world_title_code = "residential"
	for i in 50:
		if world.advance_ticks(8) != 8:
			return {}
		var state: Dictionary = JSON.parse_string(world.view_json())
		if int(state.tribes[0].get("residence_count", 0)) >= 2:
			break
	app._refresh()
	var homes: Array[Rect2i] = []
	for structure: Dictionary in app.buildings:
		if structure.kind == "residence":
			homes.push_back(structure.rect)
	if homes.size() != 2 or homes[0].intersects(homes[1]) \
			or homes[0].size != Vector2i(2, 2) or homes[1].size != Vector2i(2, 2):
		return {}
	return {"center": homes[0].merge(homes[1]).get_center(), "inspect": homes[1].end - Vector2i.ONE, "zoom": 11.9}


func _fail(reason: String) -> void:
	push_error(reason)
	quit(1)
