extends RefCounted
## Text preferences must never alter the world, window resolution, input
## targets or the map's pixel-per-screen-pixel render contract.
const HUD = preload("res://hud_smoke.gd")
const POLICIES := ["auto", "compact", "standard"]
const SECTION := "interface"
const TEXT_POLICY := "text_size"


static func exercise(app: Control) -> String:
	var old: Dictionary = await _open_fixture(app)
	if old.is_empty():
		return "Typography fixture requires an isolated preferences path and no active tutorial"
	var issue := await _verify_controls(app)
	await _close_fixture(app, old)
	if issue.is_empty():
		print("GENESIS_FULLSCREEN_TYPOGRAPHY_UI_OK")
	return issue


## Run in a separate desktop process; a headless Window cannot validate its
## fullscreen mode, compositor events or native framebuffer.
static func exercise_native(app: Control) -> String:
	if DisplayServer.get_name() == "headless":
		return "Native typography fixture needs an actual desktop window"
	var old: Dictionary = await _open_fixture(app)
	if old.is_empty():
		return "Native typography fixture requires separate, disposable preferences"
	var issue := await _verify_native(app)
	await _close_fixture(app, old)
	if issue.is_empty():
		print("GENESIS_FULLSCREEN_TYPOGRAPHY_NATIVE_OK")
	return issue


static func _settle(app: Control) -> void:
	for _frame in 6:
		await app.get_tree().process_frame


static func _open_fixture(app: Control) -> Dictionary:
	if app.hud_preferences_override.is_empty() or app.tutorial_active:
		return {}
	var window := app.get_window()
	var old := {
		"hud_path": app.hud_preferences_override,
		"display_path": app.display_settings.preferences_override,
		"policy": app.hud_text_size_policy, "large": app.hud_large_text,
		"window_mode": window.mode, "window_size": window.size, "window_position": window.position,
		"paused": app.paused, "section": app.active_section, "full": app.full_map,
		"selected": app.selected, "selection": app.selection, "follow": app.follow_id,
		"message": app.message, "drag_start": app.drag_start,
		"camera_center": app.world_atlas.center, "camera_zoom": app.world_atlas.zoom,
	}
	var suffix := ".typography-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	app.hud_preferences_override = str(old.hud_path) + suffix + ".cfg"
	app.display_settings.preferences_override = str(old.hud_path) + suffix + ".display.cfg"
	app._set_paused(true)
	var dims: Vector2i = app.world.map_size()
	app._focus_detail(dims / 2)
	await _settle(app)
	await HUD._press(app, "Settings")
	await _settle(app)
	return old


static func _close_fixture(app: Control, old: Dictionary) -> void:
	var window := app.get_window()
	if window.mode != int(old.window_mode):
		window.mode = int(old.window_mode)
	if window.mode == Window.MODE_WINDOWED:
		window.size = old.window_size
		window.position = old.window_position
	# Restore policy while the scratch path is still active.
	app._set_hud_text_size_policy(str(old.policy))
	app._set_hud_text_size(bool(old.large))
	for path: String in [app.hud_preferences_override, app.display_settings.preferences_override]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
	app.hud_preferences_override = old.hud_path
	app.display_settings.preferences_override = old.display_path
	app.full_map = old.full
	app.selected = old.selected
	app.selection = old.selection
	app.follow_id = old.follow
	app.message = old.message
	app.drag_start = old.drag_start
	app.world_atlas.center = old.camera_center
	app.world_atlas.zoom = old.camera_zoom
	app._show_hud_section(str(old.section))
	app._sync_map_presentation()
	app._refresh()
	app._set_paused(bool(old.paused))
	await _settle(app)


static func _write_fixture(path: String, large: bool, policy: String = "") -> Error:
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION, "large_text", large)
	if not policy.is_empty():
		cfg.set_value(SECTION, TEXT_POLICY, policy)
	return cfg.save(path)


static func _pref_matches(path: String, large: bool, policy: String) -> bool:
	var cfg := ConfigFile.new()
	return cfg.load(path) == OK and cfg.get_value(SECTION, "large_text") == large \
		and cfg.get_value(SECTION, TEXT_POLICY) == policy


static func _choose(app: Control, id: String) -> bool:
	var picker := app.find_child("HudTextSize", true, false) as OptionButton
	var index := POLICIES.find(id)
	if picker == null or not picker.is_visible_in_tree() or index < 0 or index >= picker.item_count:
		return false
	if picker.selected == index and app.hud_text_size_policy == id:
		return true
	if not await HUD._press(app, "HudTextSize"):
		return false
	var popup := picker.get_popup()
	# This is a real popup and native keyboard accept. Choose a focused row
	# rather than inferring platform-specific input rectangles for PopupMenu.
	if not popup.visible:
		return false
	if DisplayServer.get_name() == "headless":
		# An opened dummy PopupMenu does not receive native subwindow events.
		# Preserve its normal acceptance route rather than calling the setter.
		popup.hide()
		picker.select(index)
		picker.item_selected.emit(index)
		await _settle(app)
		return picker.selected == index and app.hud_text_size_policy == id
	popup.grab_focus()
	popup.set_focused_item(index)
	for pressed: bool in [true, false]:
		var key := InputEventKey.new()
		key.keycode = KEY_ENTER
		key.physical_keycode = KEY_ENTER
		key.pressed = pressed
		Input.parse_input_event(key)
		await app.get_tree().process_frame
	await _settle(app)
	return not popup.visible and picker.selected == index and app.hud_text_size_policy == id


static func _font_sizes(app: Control) -> Vector3i:
	return Vector3i(app.run_button.get_theme_font_size("font_size"),
		app.time_status_label.get_theme_font_size("font_size"),
		app.selection_card.title_label.get_theme_font_size("font_size"))


static func _window_fingerprint(app: Control) -> Dictionary:
	var window := app.get_window()
	return {
		"mode": window.mode, "size": window.size, "content_size": window.content_scale_size,
		"scale": window.content_scale_factor, "scaling_mode": window.content_scale_mode,
		"aspect": window.content_scale_aspect, "resolution_policy": app.display_settings.selected_id,
	}


static func _native_pixels_match(app: Control) -> bool:
	var window := app.get_window()
	var map: Control = app.world_atlas
	var expected := Vector2i((map.size * (Vector2(window.size) / window.get_visible_rect().size)).floor())
	var buffer: Vector2i = map.scene_pixels()
	return not app.full_map and map.is_visible_in_tree() and buffer.x > 2 and buffer.y > 2 \
		and buffer == Vector2i(map.viewport.get_texture().get_size()) \
		and buffer == expected and app.atlas.scene_pixels() == Vector2i(2, 2)


static func _targets(app: Control) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for element: Control in [app.run_button, app.step_button, app.speed_select, app.mode_select]:
		out.append(element.size)
	return out


static func _targets_visible(app: Control) -> bool:
	var screen := app.get_viewport().get_visible_rect().grow(1.0)
	for element: Control in [app.run_button, app.step_button, app.speed_select, app.mode_select]:
		if not element.is_visible_in_tree() or element.size.y < 38.0 \
			or not screen.encloses(HUD._canvas_rect(element)):
			return false
	return true


static func _sized_smaller(compact: Vector3i, standard: Vector3i) -> bool:
	return compact.x < standard.x and compact.y < standard.y and compact.z < standard.z


static func _verify_controls(app: Control) -> String:
	if app.active_section != "settings" or not _native_pixels_match(app):
		return "Typography settings or physical 3D scene could not be reached by real UI"
	var picker := app.find_child("HudTextSize", true, false) as OptionButton
	if picker == null or not picker.is_visible_in_tree() or picker.item_count != POLICIES.size():
		return "Settings did not expose all three text preferences"
	var labels := ["自動", "精簡", "標準"] if app.chinese else ["Auto", "Compact", "Standard"]
	for index in picker.item_count:
		if picker.get_item_text(index) != labels[index] or picker.is_item_disabled(index):
			return "Unexpected text preference label or disabled choice at %d" % index
	var world_before: String = app.world.snapshot_json()
	var window_before := _window_fingerprint(app)
	var dpi_path: String = app.display_settings.preferences_override
	var dpi_fixture := ConfigFile.new()
	dpi_fixture.set_value("display", "preset", "auto")
	if dpi_fixture.save(dpi_path) != OK:
		return "Typography fixture could not create a separate resolution config"
	var dpi_before := FileAccess.get_file_as_string(dpi_path)

	# A previous stable release wrote only this accessibility boolean.
	var path: String = app.hud_preferences_override
	if _write_fixture(path, true) != OK:
		return "Could not create a legacy large-text-only preference"
	app._read_hud_preferences()
	app._apply_hud_text_size()
	if not app.hud_large_text or app.hud_text_size_policy != "auto" \
		or not is_equal_approx(app._effective_hud_text_scale(true), 1.0):
		return "An existing large-text preference was lost in migration"
	var large: Vector3i = _font_sizes(app)
	# Toggle the actual accessibility control, exercising the previous route.
	var toggle := app.find_child("HudLargeText", true, false) as BaseButton
	if toggle == null:
		return "Legacy large-text control was removed"
	toggle.set_pressed_no_signal(true)
	if not await HUD._press(app, "HudLargeText") or app.hud_large_text:
		return "Clicking large text did not restore normal typography"

	if not await _choose(app, "standard"):
		return "Standard was not accepted through the real Settings picker"
	var standard := _font_sizes(app)
	var click_targets := _targets(app)
	var standard_pixels: Vector2i = app.world_atlas.scene_pixels()
	if not _sized_smaller(standard, large) or not _pref_matches(path, false, "standard"):
		return "Standard did not match its real font or persisted accessibility state"
	if not is_equal_approx(app._effective_hud_text_scale(false), 1.0) \
		or not is_equal_approx(app._effective_hud_text_scale(true), 1.0):
		return "Explicit Standard shrank on a fullscreen request"

	if not await _choose(app, "compact"):
		return "Compact was not accepted through the real Settings picker"
	var compact := _font_sizes(app)
	if not _sized_smaller(compact, standard) or not _pref_matches(path, false, "compact"):
		return "Compact did not reduce real toolbar/status/context fonts or persist the choice"
	if not is_equal_approx(app._effective_hud_text_scale(false), 0.875) \
		or not is_equal_approx(app._effective_hud_text_scale(true), 0.875):
		return "Explicit Compact depends on fullscreen unexpectedly"
	if _targets(app) != click_targets or not _targets_visible(app):
		return "Typography changed the size or reachability of fixed click targets"
	if _window_fingerprint(app) != window_before or not _native_pixels_match(app) \
		or app.world_atlas.scene_pixels() != standard_pixels:
		return "Text size changed window resolution, physical 3D texture size or UI scaling"

	if not await HUD._press(app, "HudLargeText") or not app.hud_large_text \
		or not _sized_smaller(compact, _font_sizes(app)) \
		or not is_equal_approx(app._effective_hud_text_scale(true), 1.0) \
		or not _pref_matches(path, true, "compact"):
		return "Large-text accessibility did not override compact without losing the preference"
	# Re-read the persisted preferences after discarding in-memory settings.
	app.hud_text_size_policy = "auto"
	app.hud_large_text = false
	app._read_hud_preferences()
	if app.hud_text_size_policy != "compact" or not app.hud_large_text:
		return "Saved compact and large-text controls did not both reload"
	if not await HUD._press(app, "HudLargeText") or app.hud_large_text:
		return "Large text could not be turned back off"
	if not await _choose(app, "auto"):
		return "Auto was not accepted through the real Settings picker"
	if not _pref_matches(path, false, "auto") or _font_sizes(app) != standard \
		or not is_equal_approx(app._effective_hud_text_scale(false), 1.0) \
		or not is_equal_approx(app._effective_hud_text_scale(true), 0.875):
		return "Auto is not Standard in a window and Compact in fullscreen"
	if _write_fixture(path, false, "future-policy") != OK:
		return "Could not create an unsupported future policy preference"
	app._read_hud_preferences()
	if app.hud_text_size_policy != "auto" or app._set_hud_text_size_policy("future-policy"):
		return "Unknown text settings did not fail closed to Auto"
	if app.world.snapshot_json() != world_before or FileAccess.get_file_as_string(dpi_path) != dpi_before:
		return "Typography modified the world or a separate resolution preference"
	return ""


static func _wait_native(app: Control, expected_mode: DisplayServer.WindowMode, scale: float) -> bool:
	var deadline := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < deadline:
		if DisplayServer.window_get_mode(app.get_window().get_window_id()) == expected_mode \
			and is_equal_approx(app._hud_text_scale(), scale) \
			and is_equal_approx(app._applied_hud_font_scale, scale) and _native_pixels_match(app):
			await _settle(app)
			return true
		await app.get_tree().create_timer(0.04).timeout
	return false


static func _verify_native(app: Control) -> String:
	var window := app.get_window()
	window.mode = Window.MODE_WINDOWED
	app._set_hud_text_size(false)
	app._set_hud_text_size_policy("auto")
	if not await _wait_native(app, DisplayServer.WINDOW_MODE_WINDOWED, 1.0):
		return "Native window could not settle before fullscreen verification"
	var world_before: String = app.world.snapshot_json()
	var desktop_before: Vector3i = _font_sizes(app)
	# Use the operating-system mode rather than mocking a fullscreen flag or
	# inferring it from the dimensions of a large window.
	window.mode = Window.MODE_FULLSCREEN
	if not await _wait_native(app, DisplayServer.WINDOW_MODE_FULLSCREEN, 0.875):
		return "Actual OS fullscreen did not activate automatic compact typography"
	if not _sized_smaller(_font_sizes(app), desktop_before) or not _targets_visible(app):
		return "Fullscreen Auto did not shrink real text independently of click targets"
	var full_window := _window_fingerprint(app)
	var full_pixels: Vector2i = app.world_atlas.scene_pixels()
	var click_targets := _targets(app)
	if not await _choose(app, "standard"):
		return "Fullscreen settings did not accept Standard from its opened popup"
	if _font_sizes(app) != desktop_before:
		return "Fullscreen Standard did not restore windowed font sizes: %s vs %s" % [_font_sizes(app), desktop_before]
	if _window_fingerprint(app) != full_window or not _native_pixels_match(app) \
		or app.world_atlas.scene_pixels() != full_pixels or _targets(app) != click_targets:
		return "Standard in fullscreen changed actual framebuffer/targets: %s→%s; %s→%s" % [
			full_pixels, app.world_atlas.scene_pixels(), click_targets, _targets(app)]
	if not await _choose(app, "auto") or not _sized_smaller(_font_sizes(app), desktop_before) \
		or _window_fingerprint(app) != full_window or not _native_pixels_match(app) \
		or app.world_atlas.scene_pixels() != full_pixels or _targets(app) != click_targets:
		return "Fullscreen Auto was not safely reinstated using Settings"
	if not await HUD._press(app, "HudLargeText") or not app.hud_large_text \
		or not is_equal_approx(app._hud_text_scale(), 1.0) or not _sized_smaller(desktop_before, _font_sizes(app)):
		return "Actual fullscreen ignored the large-text accessibility override"
	if not await HUD._press(app, "HudLargeText") or app.hud_large_text:
		return "Actual fullscreen could not turn large text back off"
	window.mode = Window.MODE_WINDOWED
	if not await _wait_native(app, DisplayServer.WINDOW_MODE_WINDOWED, 1.0) \
		or _font_sizes(app) != desktop_before:
		return "Returning to an ordinary window did not restore standard typography"
	if app.world.snapshot_json() != world_before:
		return "Native display/text settings mutated the world"
	return ""
