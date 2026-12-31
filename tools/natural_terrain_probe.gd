extends SceneTree
## Native generation and atlas interaction. Uses fixture worlds only.
const Atlas = preload("res://world_atlas.gd")
var atlas: Control
var world: Object
var errors: Array[String] = []
func _initialize() -> void:
	call_deferred("_run")
func check(ok: bool, label: String) -> void:
	if not ok:
		errors.append(label)
func settle() -> void:
	for i in 4:
		await process_frame
func screenshot(name: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var path := OS.get_environment("GENESIS_NATURAL_CAPTURE_DIR")
	if not path.is_empty():
		var image := root.get_texture().get_image()
		check(image != null and image.get_width() > 500, "actual native screenshot")
		if image != null:
			check(image.save_png(path.path_join(name)) == OK, "save screenshot "+name)
func _run() -> void:
	root.size = Vector2i(1600,1000)
	atlas = Atlas.new()
	root.add_child(atlas)
	atlas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	atlas.show_grid = false
	await settle()
	world = ClassDB.instantiate("GenesisWorld")
	check(world != null, "native bridge")
	if world == null:
		quit(1)
		return
	check(world.begin_world_sized(1,512,512), "new natural world")
	var start: int = Time.get_ticks_usec()
	atlas.redraw(world, [])
	var first_ms := (Time.get_ticks_usec() - start) / 1000.0
	check(world.terrain_generation_code() == 2, "V3 native generator")
	var snapshot: Dictionary = JSON.parse_string(world.snapshot_json())
	check(snapshot.version == 20 and snapshot.terrain_generation == "natural_relief_v3", "snapshot identity")
	check(atlas._natural_mode and atlas._natural_marks.visible, "native natural visual mode")
	check(atlas.broad_vertices <= 65*65, "bounded broad mesh")
	check(atlas._natural_marks.tree_count() > 0 and atlas._natural_marks.tree_count() <= 900, "bounded forests")
	check(atlas._natural_marks.rock_count() > 0 and atlas._natural_marks.rock_count() <= 260, "bounded rock")
	var min_h := INF
	var max_h := -INF
	for h in atlas._heights:
		min_h = minf(min_h,h)
		max_h = maxf(max_h,h)
	check(max_h - min_h > 10.0, "actual 3D relief heights")
	print("NATURAL first terrain atlas ms=", first_ms, " heights ",min_h,"..",max_h," trees=",atlas._natural_marks.tree_count()," rocks=",atlas._natural_marks.rock_count())
	await settle()
	await screenshot("natural-full.png")
	var ridge := Vector2i(0,0)
	var high := -1000
	var valley := Vector2i(0,0)
	var low := 1000
	# Select only interior local extremes so a higher neighboring cell does
	# not legitimately occlude the target during the four rotation checks.
	for y in range(40,472,4):
		for x in range(40,472,4):
			var tile: PackedInt32Array = world.tile_info(x,y)
			if tile[1] > high:
				high = tile[1]
				ridge = Vector2i(x,y)
			if tile[1] < low and tile[0] != 3:
				low = tile[1]
				valley = Vector2i(x,y)
	atlas.focus_tile(ridge,true,120.0)
	await settle()
	await screenshot("natural-ridge.png")
	for p in [ridge,valley]:
		atlas.focus_tile(p,true,12.0)
		await settle()
		for rotation in 4:
			var point: Vector2 = atlas.screen_at(p)
			var picked: Vector2i = atlas.at_screen(point)
			check(picked == p, "rotation %s native pick %s got %s (screen %s)" % [rotation,p,picked,point])
			atlas.rotate_view()
		var pose: Dictionary = atlas.capture_view_pose()
		atlas.pan_world(Vector2(8,8))
		atlas.restore_view_pose(pose)
		check(atlas.capture_view_pose().center == Vector2(p), "preserve natural camera pose")
	check(atlas.near_instances <= 2304, "bounded near detail")
	check(world.snapshot_json() == JSON.stringify(snapshot) or JSON.parse_string(world.snapshot_json()) == snapshot, "render never mutates simulation")
	await screenshot("natural-near.png")
	# Changing into a historical curated terrain restores original renderer.
	check(world.begin_ecology_demo(), "V2 curated demo")
	atlas.redraw(world, [])
	check(world.terrain_generation_code() == 1 and not atlas._natural_mode and not atlas._natural_marks.visible, "V2 visual compatibility")
	await settle()
	if errors.is_empty():
		print("GENESIS_NATURAL_TERRAIN_UI_OK")
	else:
		for issue in errors:
			push_error(issue)
	quit(0 if errors.is_empty() else 1)
