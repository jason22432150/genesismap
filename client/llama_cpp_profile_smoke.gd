extends RefCounted
## Real Godot controls and native session metadata only. The fixture never
## submits a model request, reads a keychain entry, or writes a save.
const HUD = preload("res://hud_smoke.gd")
const UI = preload("res://editor_smoke.gd")
const LOOPBACK := "http://127.0.0.1:17889/v1/chat/completions"
const HTTPS := "https://model.example.invalid/v1/chat/completions"
const UNSAFE_HTTP := "http://203.0.113.44:17889/v1/chat/completions"
const TAILNET := "http://100.64.0.1:17889/v1/chat/completions"
const MODEL := "reasoning-fixture"


static func exercise(app: Control) -> String:
	if app.tutorial_active:
		return "llama.cpp profile fixture requires the normal world"
	var previous := {
		"world": app.world, "mode": app.mode, "paused": app.paused, "chinese": app.chinese,
		"section": app.active_section, "more": app.active_more, "tribe_tab": app.active_tribe,
		"title": app.world_title_code, "message": app.message, "follow": app.follow_id,
		"follow_camera": app.follow_camera_enabled, "selection": app.selection,
		"selected": app.selected, "region": app.region, "full": app.full_map,
		"auto_tick": app.auto_last_tick, "auto_ms": app.auto_last_ms,
		"camera": app.world_atlas.capture_view_pose(), "config": app.ai_panel.config_toggle.button_pressed,
		"seed": app.seed_input.text, "width": app.width_input.value, "height": app.height_input.value,
	}
	var fixture: Object = ClassDB.instantiate("GenesisWorld")
	if fixture == null or not fixture.set_player_mode(app.Mode.EDITOR) \
			or not fixture.begin_world_sized(281, 32, 32) or not fixture.set_player_mode(app.mode):
		return "cannot create an isolated native llama.cpp profile fixture"
	app._set_paused(true)
	app.world = fixture
	app._after_world_change()
	var error := await _test_configuration(app)
	app.world = previous.world
	app._set_mode(previous.mode)
	app._after_world_change()
	if app.chinese != previous.chinese:
		app._toggle_language()
	app.full_map = previous.full
	app.world_title_code = previous.title
	app.message = previous.message
	app.region = previous.region
	app.selection = previous.selection
	app.selected = previous.selected
	app.follow_id = previous.follow
	app.follow_camera_enabled = previous.follow_camera
	app.auto_last_tick = previous.auto_tick
	app.auto_last_ms = previous.auto_ms
	app._show_more_tab(previous.more)
	app._show_tribe_tab(previous.tribe_tab)
	app._show_hud_section(previous.section)
	app._sync_map_presentation()
	app.ai_panel.config_toggle.set_pressed_no_signal(previous.config)
	app.ai_panel.refresh_controls()
	app._refresh()
	app.seed_input.text = previous.seed
	app.width_input.value = previous.width
	app.height_input.value = previous.height
	app.world_atlas.restore_view_pose(previous.camera)
	app._set_paused(previous.paused)
	await app.get_tree().process_frame
	if error.is_empty():
		print("GENESIS_LLAMA_CPP_PROFILE_UI_OK")
	return error


static func _test_configuration(app: Control) -> String:
	var world: Object = app.world
	var snapshot: String = world.snapshot_json()
	await UI._mode(app, app.Mode.OBSERVER)
	var deny: String = world.set_ai_profile_with_options("denied-llama", LOOPBACK, MODEL, false, false, true)
	if not deny.contains("God mode") or app.ai_panel.llama_cpp_compatibility.is_visible_in_tree():
		return "Observer can enable a native provider"
	await UI._mode(app, app.Mode.GOD)
	if not app.chinese:
		app._toggle_language()
	if not await _open_settings(app):
		return "cannot open the actual God-only AI settings"
	var panel: Control = app.ai_panel
	var choice := app.find_child("AILlamaCppCompatibility", true, false) as CheckButton
	var hint := app.find_child("AILlamaCppCompatibilityHelp", true, false) as Label
	if choice == null or not choice.is_visible_in_tree() or choice.disabled or choice.button_pressed \
			or choice.text != "llama.cpp 相容模式" or hint == null or hint.visible or panel._profile() != "local":
		return "traditional offline AI or the explicit default-off localized checkbox changed"

	_draft(panel, "fixture-standard", HTTPS)
	if not await HUD._press(app, "AIProfileSave"):
		return "could not submit the unchanged standard profile form"
	var ordinary: Dictionary = _profiles(world).get("fixture-standard", {})
	if ordinary.is_empty() or bool(ordinary.get("llama_cpp_compatibility", true)) or bool(ordinary.tailscale_http):
		return "the default profile unexpectedly used compatibility or Tailnet transport"

	_draft(panel, "fixture-llama", LOOPBACK)
	panel.requires_key.set_pressed_no_signal(false)
	if not await HUD._press(app, "AILlamaCppCompatibility") or not choice.button_pressed or not hint.visible:
		return "real checkbox press did not opt this draft into llama.cpp"
	if panel.requires_key.button_pressed or panel.tailnet_http.button_pressed or not panel.credential.secret:
		return "llama.cpp unexpectedly altered Tailnet or key controls"
	if not hint.text.contains("推理模型") or not hint.text.contains("逾時") or not hint.text.contains("截斷") \
			or not hint.text.contains("遊戲規則") or not hint.text.contains("不寫入"):
		return "Traditional Chinese help does not explain safe fallback and session-only scope"
	panel.model.text = MODEL + "-different"
	panel.model.text_changed.emit(panel.model.text)
	if choice.button_pressed or hint.visible:
		return "changing model incorrectly retained the previous draft's opt-in"
	_draft(panel, "fixture-llama", LOOPBACK)
	if not await HUD._press(app, "AILlamaCppCompatibility") or not choice.button_pressed \
			or not await HUD._press(app, "AIProfileSave"):
		return "could not submit explicit llama.cpp metadata"
	var llama: Dictionary = _profiles(world).get("fixture-llama", {})
	if llama.is_empty() or not bool(llama.get("llama_cpp_compatibility", false)) or bool(llama.tailscale_http) \
			or not panel.profile_status.text.contains("llama.cpp 相容模式"):
		return "the saved native session did not expose its opt-in without changing transport"

	# Neither incompatible HTTP nor the existing keyless route can be
	# relaxed by requesting the compatibility format. No hostname is read
	# or model request issued for either of these invalid configurations.
	var unauthorized: String = world.set_ai_profile_with_options("insecure-http", UNSAFE_HTTP, MODEL, false, false, true)
	var keyed: String = world.set_ai_profile_with_options("keyed-tailnet", TAILNET, MODEL, true, true, true)
	var known := _profiles(world)
	if unauthorized.is_empty() or keyed != "tailnet_keys_forbidden" \
			or known.has("insecure-http") or known.has("keyed-tailnet"):
		return "compatibility mode widened existing HTTP or Tailnet credential policy"
	var exposed: String = world.ai_status_json()
	for profile: Dictionary in known.values():
		if int(profile.requests) != 0:
			return "saving AI metadata triggered a provider request"
	if exposed.contains(LOOPBACK) or exposed.contains(HTTPS) or exposed.contains(TAILNET) \
			or world.snapshot_json() != snapshot:
		return "provider profile data was exposed or written into the native world"
	var fresh: Object = ClassDB.instantiate("GenesisWorld")
	if fresh == null or not _profiles(fresh).is_empty():
		return "a new session inherited llama.cpp connection settings"

	app._toggle_language()
	if app.chinese or not await _open_settings(app):
		return "could not reopen English AI settings"
	panel = app.ai_panel
	panel.refresh()
	choice = app.find_child("AILlamaCppCompatibility", true, false) as CheckButton
	var english := "llama.cpp compatibility mode"
	if choice == null or choice.text != english or choice.button_pressed or not panel.profile_status.text.contains(english) \
			or not choice.tooltip_text.contains("times out") or not choice.tooltip_text.contains("truncates") \
			or not choice.tooltip_text.contains("game rules"):
		return "English controls or saved-session display lost the explicit llama.cpp profile"
	if panel._llama_cpp_error("response_truncated").is_empty() or panel._llama_cpp_error("timeout").is_empty() \
			or not panel._llama_cpp_error("never-display-raw-text").is_empty():
		return "provider failures were not mapped to safe localized categories"
	await UI._mode(app, app.Mode.OBSERVER)
	if choice.is_visible_in_tree() or choice.button_pressed or not panel.credential.text.is_empty():
		return "leaving God mode did not disable the compatibility draft and credentials"
	return ""


static func _open_settings(app: Control) -> bool:
	if app.active_section != "more" and not await HUD._press(app, "TabMore"):
		return false
	if app.active_more != "ai" and not await HUD._press(app, "MoreAI"):
		return false
	if not app.ai_panel.settings_box.is_visible_in_tree() and not await HUD._press(app, "AIToggle"):
		return false
	return app.ai_panel.settings_box.is_visible_in_tree()


static func _draft(panel: Control, id: String, endpoint: String) -> void:
	var fields: Array[LineEdit] = [panel.profile_id, panel.endpoint, panel.model]
	var values := [id, endpoint, MODEL]
	for index in fields.size():
		fields[index].text = values[index]
		fields[index].text_changed.emit(values[index])


static func _profiles(world: Object) -> Dictionary:
	var state: Dictionary = JSON.parse_string(world.ai_status_json())
	var result := {}
	for entry: Dictionary in state.get("profiles", []):
		result[str(entry.id)] = entry
	return result
