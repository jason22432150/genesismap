extends RefCounted
## Real main-scene layout plus deterministic policy in headless CI. Native
## desktop mode wiring is exercised separately with an actual window manager.
const Policy = preload("res://display_density.gd")
const BASE := Vector2i(1120, 720)
const SCREEN := Vector2i(2047, 1097)

static func exercise(app: Control) -> String:
	var policy := _policy()
	if not policy.is_empty():
		return policy
	var host := app.get_window()
	var saved_size := host.size
	var saved_factor: float = app.display_density_applied
	var saved_camera: Dictionary = app.world_atlas.capture_view_pose()
	var saved_paused: bool = app.paused
	var saved_full: bool = app.full_map
	var saved_section: String = app.active_section
	var saved_tile: Vector2i = app.selected
	var saved_follow: int = app.follow_id
	var saved_follow_camera: bool = app.follow_camera_enabled
	var saved_message: String = app.message
	app._set_paused(true)
	var error := await _layout_probe(app, host)
	app._set_window_density_factor(host, saved_factor)
	host.size = saved_size
	app.full_map = saved_full
	app.selected = saved_tile
	app.follow_id = saved_follow
	app.follow_camera_enabled = saved_follow_camera
	app.message = saved_message
	app._sync_map_presentation()
	app._show_hud_section(saved_section)
	app._refresh()
	app.world_atlas.restore_view_pose(saved_camera)
	app._set_paused(saved_paused)
	await _settle(app)
	if error.is_empty():
		print("GENESIS_DISPLAY_DENSITY_UI_OK")
	return error


static func _policy() -> String:
	for dimensions: Vector2i in [Vector2i(897, 577), Vector2i(1366, 768), SCREEN, Vector2i(3840, 2160)]:
		if Policy.factor_for(Window.MODE_WINDOWED, dimensions, BASE) != 1.0:
			return "density modified the normal resizable window"
	var old := minf(float(SCREEN.x) / BASE.x, float(SCREEN.y) / BASE.y)
	var actual := Policy.factor_for(Window.MODE_MAXIMIZED, SCREEN, BASE) * old
	if not is_equal_approx(actual, 0.90) or Policy.factor_for(Window.MODE_FULLSCREEN, SCREEN, BASE) != Policy.factor_for(Window.MODE_MAXIMIZED, SCREEN, BASE):
		return "roomy modes did not cap the observed 2047x1097 desktop scale"
	if Policy.factor_for(Window.MODE_MAXIMIZED, Vector2i(768, 510), BASE) != 1.0:
		return "density further shrank a small window"
	var high := Vector2i(3840, 2160)
	var hi_scale := Policy.factor_for(Window.MODE_FULLSCREEN, high, BASE) * 3.0
	var retina := Policy.factor_for(Window.MODE_FULLSCREEN, high, BASE, 1.0, 2.0) * 3.0
	if hi_scale <= actual or hi_scale >= 1.5 or not is_equal_approx(retina, 1.8):
		return "density lost bounded HiDPI allowance"
	return ""


static func _layout_probe(app: Control, host: Window) -> String:
	host.size = SCREEN
	app.full_map = false
	app.follow_camera_enabled = false
	app._show_hud_section("observe")
	app._sync_map_presentation()
	app._refresh()
	app.world_atlas.fit_world()
	await _settle(app)
	var original_rect := _measure(app, host)
	var snapshot: String = app.world.snapshot_json()
	var mode: int = app.mode
	var factor := Policy.factor_for(Window.MODE_MAXIMIZED, host.size, host.content_scale_size)
	app._set_window_density_factor(host, factor)
	await _settle(app)
	var dense := _measure(app, host)
	if host.size != SCREEN or not app._window_density_active() or dense.logical_y < original_rect.logical_y * 1.45:
		return "dense presentation did not expand logical space without resizing the native window"
	if dense.nav_pitch >= original_rect.nav_pitch * 0.70 or dense.sidebar >= original_rect.sidebar * 0.70:
		return "dense presentation left stretched navigation/sidebar chrome"
	if dense.button_height < 32.0 or dense.atlas.x <= original_rect.atlas.x or dense.atlas.y < original_rect.atlas.y:
		return "dense presentation clipped useful targets or lowered the physical map framebuffer"
	var atlas: Control = app.world_atlas
	var physical_expected: Vector2 = (atlas.size * atlas.device_pixels_per_unit()).floor()
	if Vector2(dense.atlas).distance_to(physical_expected) > 2.0:
		return "dense presentation no longer renders at actual scene device pixels"
	if app.world.snapshot_json() != snapshot or app.mode != mode:
		return "display density changed the native simulation or player mode"

	app._set_window_density_factor(host, Policy.factor_for(Window.MODE_WINDOWED, host.size, host.content_scale_size))
	await _settle(app)
	var restored := _measure(app, host)
	if app._window_density_active() or restored != original_rect:
		return "ordinary window layout was not exactly restored"
	print("GENESIS_DISPLAY_DENSITY_METRIC height=%.0f→%.0f sidebar=%.1f→%.1f nav_pitch=%.1f→%.1f 3d=%s→%s" %
		[original_rect.logical_y, dense.logical_y, original_rect.sidebar, dense.sidebar, original_rect.nav_pitch,
			dense.nav_pitch, original_rect.atlas, dense.atlas])
	return ""


static func _measure(app: Control, host: Window) -> Dictionary:
	var scaling := host.get_final_transform().get_scale()
	var first: Control = app.hud_navigation.category_buttons["observe"]
	var second: Control = app.hud_navigation.category_buttons["map"]
	return {"logical_y": host.get_visible_rect().size.y, "sidebar": app.hud_panel.size.x * scaling.x,
		"nav_pitch": (second.get_global_rect().position.y - first.get_global_rect().position.y) * scaling.y,
		"button_height": first.size.y * scaling.y, "atlas": app.world_atlas.scene_pixels()}


static func _settle(app: Control) -> void:
	for i in 5:
		await app.get_tree().process_frame
