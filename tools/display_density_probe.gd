extends SceneTree
## Read-only native comparison of the game HUD. Run through the normal scene
## with an isolated GENESIS_DENSITY_PROFILE and project-native bridge.
const Game = preload("res://main.tscn")
const HUD = preload("res://hud_smoke.gd")
const VIEW_CENTER := Vector2i(29, 23)
const PICK_TILE := Vector2i(31, 24)
const WORLD_CONTROLS := [
	"Generate", "ActivateEcology", "ResidentialDemo", "EcologyDemo", "SurvivalDemo",
	"TribalDemo", "PlayableDemo",
]
const SETTINGS_CONTROLS := ["HudTextSize", "HudLargeText", "Language", "DisplayResolution", "DisplayResolutionReset"]
var app: Control
var _baseline_snapshot := ""
var _camera := []
var _initial_factor := 1.0
var _candidate := false
var _profile := ""

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	_profile = OS.get_environment("GENESIS_DENSITY_PROFILE").replace("\\", "/").simplify_path().trim_suffix("/")
	var actual_profile := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path().trim_suffix("/")
	var profile_check := _profile.to_lower() if OS.get_name() == "Windows" else _profile
	var actual_check := actual_profile.to_lower() if OS.get_name() == "Windows" else actual_profile
	if profile_check.is_empty() or not profile_check.is_absolute_path() or not actual_check.begins_with(profile_check + "/"):
		_fail("a fresh, disposable GENESIS_DENSITY_PROFILE is required")
		return
	for file: String in ["interface-preferences.cfg", "display-preferences.cfg", "tutorial-preferences.cfg", "world.sqlite3", "world-auto.sqlite3"]:
		if FileAccess.file_exists("user://" + file):
			_fail("the isolated game profile already has ordinary settings/saves")
			return
	if DisplayServer.get_name() == "headless":
		_fail("this protocol needs a native desktop window manager; no simulated mode is accepted")
		return
	_candidate = "--expect-density" in OS.get_cmdline_user_args()
	root.size = Vector2i(897, 577)
	app = Game.instantiate()
	app.hud_preferences_override = "user://density-interface-%d.cfg" % OS.get_process_id()
	app.display_preferences_override = "user://density-display-%d.cfg" % OS.get_process_id()
	app.tutorial_preferences_override = "user://density-tutorial-%d.cfg" % OS.get_process_id()
	app.archive_override = ProjectSettings.globalize_path("user://density-saves-%d.sqlite3" % OS.get_process_id())
	var ready := ConfigFile.new()
	ready.set_value("tutorial", "seen", true)
	ready.save(app.tutorial_preferences_override)
	root.add_child(app)
	if app.world == null:
		_fail("native bridge did not load")
		return
	app._set_paused(true)
	app._set_mode(app.Mode.EDITOR)
	if not app.world.begin_world_sized(41024, 72, 64) \
			or not app.world.edit_rect(7, 7, 58, 54, 0, 0, 0).ok \
			or not app.world.edit_rect(7, 7, 58, 54, 1, 2, 0).ok:
		_fail("fixture could not prepare authoritative native terrain")
		return
	app._after_world_change()
	app._set_mode(app.Mode.OBSERVER)
	# Verify the normal viewport entry, then make the camera intentional and
	# non-fitted so later UI relayout cannot be mistaken for a camera choice.
	var view_action := "DetailMap" if app.full_map else "FitDetail"
	if not await _press(view_action) or app.full_map:
		_fail("3D detail could not be opened through its actual toolbar control")
		return
	app.world_atlas.focus_tile(VIEW_CENTER, true, 18.0)
	app.world_atlas.cancel_camera_motion()
	_camera = _camera_values()
	_baseline_snapshot = app.world.snapshot_json()
	_initial_factor = root.content_scale_factor
	if _candidate and not _check_backing_scale_policy():
		_fail("simulated native backing scale was not respected")
		return

	var issue := await _measure_windowed("window-897", Vector2i(897, 577))
	if issue.is_empty():
		issue = await _measure_windowed("window-1366", Vector2i(1366, 768))
	if issue.is_empty():
		# A large but unmaximized window must not trigger managed-mode density.
		var screen := DisplayServer.screen_get_size(root.current_screen)
		var large := Vector2i(mini(screen.x - 100, 1800), mini(screen.y - 100, 970))
		issue = await _measure_windowed("large-window", large)
	if issue.is_empty():
		issue = await _measure_managed("maximized", Window.MODE_MAXIMIZED)
	if issue.is_empty():
		issue = await _measure_managed("fullscreen", Window.MODE_FULLSCREEN)
	if issue.is_empty():
		issue = await _accessibility()
	if issue.is_empty():
		issue = await _measure_windowed("return-window-897", Vector2i(897, 577))
	if not issue.is_empty():
		_fail(issue)
		return
	if FileAccess.file_exists(app._save_path()) or FileAccess.file_exists(app._auto_path()) \
			or FileAccess.file_exists(app.display_preferences_override):
		_fail("view/camera/policy testing wrote unrelated display or world preferences")
		return
	print("GENESIS_DISPLAY_DENSITY_NATIVE_OK")
	quit()

func _check_backing_scale_policy() -> bool:
	var law = load("res://display_density.gd")
	if law == null:
		return false
	var design := root.content_scale_size
	var pixels := Vector2i(1920, 1080)
	var unscaled := minf(float(pixels.x) / design.x, float(pixels.y) / design.y)
	var standard: float = law.factor_for(Window.MODE_MAXIMIZED, pixels, design, 1.0, 1.0)
	var native_125: float = law.factor_for(Window.MODE_MAXIMIZED, pixels, design, 1.0, 1.25)
	var native_150: float = law.factor_for(Window.MODE_MAXIMIZED, pixels, design, 1.0, 1.5)
	var ordinary: float = law.factor_for(Window.MODE_WINDOWED, pixels, design, 1.2, 1.5)
	var small_mode: float = law.factor_for(Window.MODE_FULLSCREEN, Vector2i(800, 600), design, 1.0, 1.0)
	if not (is_equal_approx(ordinary, 1.2) and is_equal_approx(small_mode, 1.0) \
			and 0.85 <= standard * unscaled and standard * unscaled <= 0.95 \
			and standard < native_125 and native_125 < native_150 and native_150 <= 1.0):
		return false
	print("GENESIS_DENSITY_BACKING_SCALE_OK %.3f %.3f %.3f" % [standard, native_125, native_150])
	return true

func _set_mode(mode: Window.Mode) -> bool:
	root.mode = mode
	var deadline := Time.get_ticks_msec() + 6000
	while Time.get_ticks_msec() < deadline:
		if DisplayServer.window_get_mode(root.get_window_id()) == mode:
			return true
		await process_frame
	return false

func _measure_windowed(phase: String, dimensions: Vector2i) -> String:
	if not await _set_mode(Window.MODE_WINDOWED):
		return phase + ": native window manager did not restore windowed mode"
	root.size = dimensions
	var deadline := Time.get_ticks_msec() + 5000
	while DisplayServer.window_get_size(root.get_window_id()) != dimensions \
			and Time.get_ticks_msec() < deadline:
		await process_frame
	await _settle()
	if DisplayServer.window_get_mode(root.get_window_id()) != Window.MODE_WINDOWED \
			or DisplayServer.window_get_size(root.get_window_id()) != dimensions:
		return phase + ": window geometry did not settle"
	if not is_equal_approx(root.content_scale_factor, _initial_factor):
		return phase + ": automatic density changed a normal window"
	return await _measure(phase)

func _measure_managed(phase: String, mode: Window.Mode) -> String:
	if not await _set_mode(mode):
		return phase + ": expected actual window mode was not applied"
	await _settle()
	if _candidate and root.content_scale_factor >= _initial_factor - 0.01:
		return phase + ": large window manager presentation retained the original oversized HUD"
	return await _measure(phase)

func _settle() -> void:
	await create_timer(0.40).timeout
	for i: int in 5:
		await process_frame

func _camera_values() -> Array:
	var view: Control = app.world_atlas
	return [view.center, view.zoom, view.turn, view.camera.global_transform]

func _visible_rows(ids: Array) -> PackedStringArray:
	var seen := PackedStringArray()
	var canvas := root.get_visible_rect()
	for id: String in ids:
		var control := app.find_child(id, true, false) as Control
		if control == null or not control.is_visible_in_tree():
			continue
		var clip := canvas
		var parent := control.get_parent()
		while parent != null:
			if parent is ScrollContainer:
				clip = clip.intersection(HUD._canvas_rect(parent))
			parent = parent.get_parent()
		if clip.grow(0.75).encloses(HUD._canvas_rect(control)):
			seen.push_back(id)
	return seen

func _native_click(logical: Vector2) -> void:
	var physical := root.get_final_transform() * logical
	for pressed: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = physical
		event.global_position = physical
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = pressed
		root.push_input(event, false)

func _press(id: String) -> bool:
	var control := app.find_child(id, true, false) as BaseButton
	if is_instance_valid(app.settings_center) and app.settings_center.visible and control!=null and not app.settings_center.is_ancestor_of(control):
		await _press("SettingsCenterClose")
		control=app.find_child(id,true,false) as BaseButton
	if control == null or control.disabled or not control.is_visible_in_tree():
		return false
	await process_frame
	var parent := control.get_parent()
	while parent != null:
		if parent is ScrollContainer:
			parent.ensure_control_visible(control)
		parent = parent.get_parent()
	await process_frame
	await process_frame
	var at := HUD._canvas_rect(control).get_center()
	if not root.get_visible_rect().has_point(at):
		return false
	_native_click(at)
	for i: int in 3:
		await process_frame
	return true

func _choose_type_size(id: String) -> bool:
	var index := ["auto", "compact", "standard"].find(id)
	if index < 0:
		return false
	var option: OptionButton = app.hud_text_size_select
	if option.selected == index and app.hud_text_size_policy == id:
		return true
	if not await _press("HudTextSize"):
		return false
	var popup := option.get_popup()
	if not popup.visible:
		return false
	popup.grab_focus()
	popup.set_focused_item(index)
	for pressed: bool in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_ENTER
		key.physical_keycode = KEY_ENTER
		key.pressed = pressed
		Input.parse_input_event(key)
		await process_frame
	await _settle()
	return not popup.visible and option.selected == index and app.hud_text_size_policy == id

func _world_drawer() -> bool:
	if app.active_section != "more" and not await _press("TabMore"):
		return false
	return await _press("MoreWorld") and app.active_section == "more" and app.active_more == "world"

func _settings_drawer() -> bool:
	return app.active_section == "settings" or await _press("Settings")

func _measure(phase: String) -> String:
	var view: Control = app.world_atlas
	var camera_before := _camera_values()
	if not await _world_drawer():
		return phase + ": world drawer cannot be clicked"
	await _settle()
	var world_rows := _visible_rows(WORLD_CONTROLS)
	var before_viewport := root.get_visible_rect().size
	var physical := Vector2(DisplayServer.window_get_size(root.get_window_id()))
	var ratio := physical / before_viewport
	var nav_left := app.find_child("TabObserve", true, false) as Button
	var nav_second := app.find_child("TabMap", true, false) as Button
	var nav_pitch: float = (nav_second.get_global_rect().position.y - nav_left.get_global_rect().position.y) * ratio.y
	var run_font: int = app.run_button.get_theme_font_size("font_size")
	var base_font: Font = app.run_button.get_theme_font("font")
	var text := TextLine.new()
	text.add_string("觀察者", base_font, run_font)
	var cjk_covered := true
	for glyph: String in ["觀", "察", "者", "執", "行"]:
		cjk_covered = cjk_covered and base_font.has_char(glyph.unicode_at(0))
	var scroll_px: float = app.hud_scroll.size.y * ratio.y
	var expected_buffer := Vector2i((view.size * ratio).floor())
	var buffer: Vector2i = view.scene_pixels()
	if buffer != expected_buffer or buffer != Vector2i(view.viewport.get_texture().get_size()) or view.scene_budget_limited:
		return "%s: logical %s was not rendered natively (%s vs %s)" % [phase, view.size, buffer, expected_buffer]
	if app._set_hud_text_size_policy("auto") != true or not await _settings_drawer():
		return phase + ": fixed Settings stopped accepting HUD input"
	await _settle()
	var settings_rows := _visible_rows(SETTINGS_CONTROLS)
	var output := {
		"phase": phase, "window_px": [roundi(physical.x), roundi(physical.y)],
		"logical": [before_viewport.x, before_viewport.y], "factor": root.content_scale_factor,
		"os_dpi": DisplayServer.screen_get_dpi(root.current_screen),
		"os_scale": DisplayServer.screen_get_scale(), "sidebar_px": app.hud_panel.size.x * ratio.x,
		"nav_pitch_px": nav_pitch, "run_font_nominal_px": run_font * ratio.y,
		"cjk_text_px": [text.get_size().x * ratio.x, text.get_size().y * ratio.y],
		"cjk_coverage": cjk_covered, "scroll_px": scroll_px,
		"world_rows": world_rows, "settings_rows": settings_rows,
		"buffer": [buffer.x, buffer.y],
		"run_target_px": [app.run_button.size.x * ratio.x, app.run_button.size.y * ratio.y],
	}
	if cjk_covered and minf(text.get_size().y * ratio.y, run_font * ratio.y) < 11.0:
		return phase + ": Traditional Chinese became too small"
	if OS.get_environment("GENESIS_DENSITY_REQUIRE_CJK") == "1" and not cjk_covered:
		return phase + ": selected font does not cover the Traditional Chinese test labels"
	if not await _check_native_pick():
		return phase + ": camera or click-to-tile broke after relayout"
	if camera_before != _camera or _camera_values() != _camera or app.world.snapshot_json() != _baseline_snapshot:
		return phase + ": density changed camera or simulation data"
	print("GENESIS_DENSITY_SAMPLE " + JSON.stringify(output))
	return ""

func _check_native_pick() -> bool:
	var view: Control = app.world_atlas
	var p: Vector2 = view.get_global_transform_with_canvas() * view.screen_at(PICK_TILE)
	if not HUD._canvas_rect(view).has_point(p):
		return false
	_native_click(p)
	await process_frame
	await process_frame
	return app.selected == PICK_TILE and view.displayed_point == PICK_TILE

func _accessibility() -> String:
	if not await _settings_drawer():
		return "could not reach actual interface text preferences"
	var mode_before := root.mode
	var factor_before := root.content_scale_factor
	var window_before := root.size
	if not await _choose_type_size("standard"):
		return "explicit Standard unavailable via native PopupMenu"
	var standard: int = app.run_button.get_theme_font_size("font_size")
	if not await _choose_type_size("compact"):
		return "explicit Compact unavailable via native PopupMenu"
	var compact: int = app.run_button.get_theme_font_size("font_size")
	if compact >= standard or not await _press("HudLargeText"):
		return "accessibility control did not accept input"
	var large: int = app.run_button.get_theme_font_size("font_size")
	var prefs := ConfigFile.new()
	if large <= standard or not app.hud_large_text or prefs.load(app.hud_preferences_override) != OK \
			or prefs.get_value("interface", "large_text", false) != true \
			or prefs.get_value("interface", "text_size", "") != "compact":
		return "manual large text no longer overrides or persists alongside compact"
	if root.mode != mode_before or root.size != window_before or not is_equal_approx(root.content_scale_factor, factor_before) \
			or _camera_values() != _camera or app.world.snapshot_json() != _baseline_snapshot:
		return "accessibility choices modified native resolution, camera or world"
	if not await _press("HudLargeText") or not await _choose_type_size("auto"):
		return "could not return the disposable profile to default text options"
	print("GENESIS_DENSITY_ACCESSIBILITY_OK standard=%d compact=%d large=%d" % [standard, compact, large])
	return ""

func _fail(reason: String) -> void:
	printerr("GENESIS_DISPLAY_DENSITY_TEST_FAIL: " + reason)
	quit(1)
