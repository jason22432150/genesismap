extends RefCounted
## Real main-scene input plus root/native framebuffer sizes. This is also run
## from the unpacked CI preview. The display-dependent preference round trip
## is verified by the nonheadless desktop probe.
const UI = preload("res://editor_smoke.gd")
const INPUT = preload("res://continuous_atlas_smoke.gd")
const TILE := Vector2i(31, 31)

static func exercise(app: Control) -> String:
	var old := {"world": app.world, "size": app.get_window().size, "mode": app.mode,
		"section": app.active_section, "paused": app.paused}
	app._set_paused(true)
	app.world = ClassDB.instantiate("GenesisWorld")
	var issue := await _verify(app)
	app.get_window().size = old.size
	app.world = old.world
	app._set_mode(old.mode)
	app._after_world_change()
	app._show_hud_section(old.section)
	app._set_paused(old.paused)
	await _settle(app)
	if issue.is_empty():
		print("GENESIS_NATIVE_DISPLAY_UI_OK")
	return issue

static func _settle(app: Control) -> void:
	for i in 5:
		await app.get_tree().process_frame

static func _verify(app: Control) -> String:
	var world: Object = app.world
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_world_sized(16, 64, 64) or not world.edit_rect(16, 16, 48, 48, 0, 0, 0).ok or not world.edit_rect(16, 16, 48, 48, 1, 3, 0).ok:
		return "could not build the display fixture"
	app._after_world_change()
	app._set_mode(app.Mode.OBSERVER)
	app._focus_detail(TILE)
	await _settle(app)
	var shot := Vector2i.ZERO
	var original: String = world.snapshot_json()
	var view: Control = app.world_atlas
	var prev_text: int = app.run_button.get_theme_font_size("font_size")
	await UI._press_visible(app, "Settings")
	if app.active_section != "settings" or not app.resolution_select.is_visible_in_tree():
		return "display settings are not accessible through the fixed Settings control"
	if DisplayServer.get_name() == "headless":
		for i in range(1, app.resolution_select.item_count):
			if not app.resolution_select.is_item_disabled(i):
				return "headless preview advertised an unsupported native display"
	if not app.resolution_info.text.contains("3D"):
		return "settings do not display the 3D buffer size"
	# Return from the modal before exercising real map picking and drag.
	await UI._press_visible(app, "SettingsCenterClose")
	for dims: Vector2i in [Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160)]:
		app.get_window().size = dims
		await _settle(app)
		var ratio: Vector2 = Vector2(dims) / app.get_window().get_visible_rect().size
		var wanted: Vector2i = Vector2i((view.size * ratio).floor())
		var actual: Vector2i = view.scene_pixels()
		var texture_size := Vector2i(view.viewport.get_texture().get_size())
		if actual != wanted or actual != texture_size or actual.x <= shot.x or actual.y <= shot.y:
			return "physical scene target did not match the actual %s window: expected %s, scene %s, texture %s" % [dims, wanted, actual, texture_size]
		if app.atlas.scene_pixels() != Vector2i(2, 2):
			return "the hidden tutorial allocated a second large framebuffer"
		var clicked: Vector2i = TILE + Vector2i(-2, 1)
		INPUT._click(app, view.get_global_transform_with_canvas() * view.screen_at(clicked))
		await app.get_tree().process_frame
		if app.selected != clicked or view.displayed_point != clicked or app.run_button.get_theme_font_size("font_size") != prev_text:
			return "picking, highlight or independent UI font failed at %s" % [dims]
		shot = actual
	var center: Vector2 = view.center
	var transform := view.get_global_transform_with_canvas()
	INPUT._drag(app, transform * (view.size * Vector2(0.38, 0.60)), transform * (view.size * Vector2(0.57, 0.62)), MOUSE_BUTTON_RIGHT)
	await _settle(app)
	if view.center.distance_to(center) <= 0.2 or not world.snapshot_json() == original:
		return "native 4K-sized target lost logical drag or altered the world"
	await UI._press_visible(app, "FullMap")
	if not app.full_map:
		return "leaving the native 3D viewport lost the overview"
	await _settle(app)
	if view.scene_pixels() != Vector2i(2, 2):
		return "hidden 3D buffers retain large textures"
	return ""
