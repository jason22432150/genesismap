extends RefCounted
## Actual root scene on both headless and native CI. Resizing exposes more
## logical space at fixed widget size and preserves authoritative world data.
const Policy=preload("res://display_density.gd")
static func exercise(app: Control) -> String:
	var host:=app.get_window()
	var saved_size:=host.size
	var saved_paused: bool=app.paused
	var saved_full: bool=app.full_map
	var saved_section: String=app.active_section
	var saved_pose: Dictionary=app.world_atlas.capture_view_pose()
	var saved_follow: int=app.follow_id
	var saved_follow_camera: bool=app.follow_camera_enabled
	var saved_tile: Vector2i=app.selected
	var saved_message: String=app.message
	app._set_paused(true)
	app.full_map=false
	app.follow_camera_enabled=false
	app._show_hud_section("observe")
	app._sync_map_presentation()
	app._refresh()
	app.world_atlas.fit_world()
	host.size=Vector2i(1120,720)
	await _settle(app)
	var snapshot: String=app.world.snapshot_json()
	var mode: int=app.mode
	var before:=_measure(app,host)
	host.size=Vector2i(1920,1080)
	await _settle(app)
	var after:=_measure(app,host)
	var issue:=""
	if before.scale.distance_to(Vector2.ONE)>0.01 or after.scale.distance_to(Vector2.ONE)>0.01:
		issue="window resize still scales the canvas"
	elif before.font!=after.font or after.logical.x<=before.logical.x or after.logical.y<=before.logical.y:
		issue="larger window did not expose more area at unchanged font size"
	elif after.button_height<32 or after.atlas.x<=before.atlas.x or after.atlas.y<before.atlas.y:
		issue="larger window reduced useful hit targets or native 3D framebuffer"
	else:
		var atlas: Control=app.world_atlas
		var physical_expected: Vector2=(atlas.size*atlas.device_pixels_per_unit()).floor()
		if Vector2(after.atlas).distance_to(physical_expected)>2.0: issue="3D buffer not actual device pixels"
		elif app.world.snapshot_json()!=snapshot or app.mode!=mode: issue="resize changed simulation or mode"
	host.size=Vector2i(1120,720)
	await _settle(app)
	if issue.is_empty() and _measure(app,host)!=before: issue="window layout did not restore after resize"
	host.size=saved_size
	app.full_map=saved_full
	app.follow_id=saved_follow
	app.follow_camera_enabled=saved_follow_camera
	app.selected=saved_tile
	app.message=saved_message
	app._sync_map_presentation()
	app._show_hud_section(saved_section)
	app._refresh()
	app.world_atlas.restore_view_pose(saved_pose)
	app._set_paused(saved_paused)
	await _settle(app)
	if issue.is_empty():
		print("GENESIS_DISPLAY_DENSITY_METRIC ",before," -> ",after)
		print("GENESIS_DISPLAY_DENSITY_UI_OK")
	return issue

static func _measure(app: Control,host: Window) -> Dictionary:
	var scale:=host.get_stretch_transform().get_scale()
	return {"logical":host.get_visible_rect().size,"scale":scale,"font":app.run_button.get_theme_font_size("font_size")*scale.y,"button_height":app.run_button.size.y*scale.y,"atlas":app.world_atlas.scene_pixels()}

static func _settle(app: Control) -> void:
	for i in range(8): await app.get_tree().process_frame
