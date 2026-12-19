extends RefCounted
## Exercise metadata-only settings and denial paths. Nothing resolves or calls
## the listed synthetic endpoints, and no real credentials are read or stored.
const HUD = preload("res://hud_smoke.gd")
const UI = preload("res://editor_smoke.gd")
const TEST_TAILNET := "http://100.64.0.1:11434/v1/chat/completions"
const TEST_LOOPBACK := "http://127.0.0.1:17888/v1/chat/completions"
const TEST_HTTPS := "https://provider.example.invalid/v1/chat/completions"
const MODEL := "fixture-model"
const DISCARDED_INPUT := "not-a-secret-fixture-value"


static func exercise(app: Control) -> String:
	if app.tutorial_active:
		return "Tailnet profile fixture requires the ordinary world"
	var previous := {
		"world": app.world, "mode": app.mode, "paused": app.paused,
		"section": app.active_section, "more": app.active_more, "tribe": app.active_tribe,
		"title": app.world_title_code, "message": app.message, "follow": app.follow_id,
		"follow_camera": app.follow_camera_enabled,
		"selection": app.selection, "selected": app.selected, "region": app.region,
		"full": app.full_map, "auto_tick": app.auto_last_tick, "auto_ms": app.auto_last_ms,
		"camera_center": app.world_atlas.center, "camera_zoom": app.world_atlas.zoom,
		"camera_turn": app.world_atlas.turn, "camera_fit": app.world_atlas._fit_mode,
		"camera_grid": app.world_atlas.show_grid,
		"seed_input": app.seed_input.text, "width_input": app.width_input.value,
		"height_input": app.height_input.value, "config_open": app.ai_panel.config_toggle.button_pressed,
	}
	var fixture: Object = ClassDB.instantiate("GenesisWorld")
	if fixture == null or not fixture.set_player_mode(app.Mode.EDITOR) \
			or not fixture.begin_world_sized(106, 32, 32) or not fixture.set_player_mode(app.mode):
		return "could not create a detached native AI settings fixture"
	app._set_paused(true)
	app.world = fixture
	app._after_world_change()
	var issue := await _test_profile_controls(app)
	app.world = previous.world
	app._set_mode(previous.mode)
	app._after_world_change()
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
	app._show_tribe_tab(previous.tribe)
	app._show_hud_section(previous.section)
	app._sync_map_presentation()
	app._refresh()
	app.world_atlas.center = previous.camera_center
	app.world_atlas.zoom = previous.camera_zoom
	app.world_atlas.turn = previous.camera_turn
	app.world_atlas._fit_mode = previous.camera_fit
	app.world_atlas.show_grid = previous.camera_grid
	app.world_atlas._pose()
	if not app.full_map:
		app.world_atlas._refresh_detail(false)
		app.world_atlas.redraw_overlay()
	app.seed_input.text = previous.seed_input
	app.width_input.value = previous.width_input
	app.height_input.value = previous.height_input
	app.ai_panel.config_toggle.set_pressed_no_signal(previous.config_open)
	app.ai_panel.refresh_controls()
	app._update_readout()
	app._set_paused(previous.paused)
	if issue.is_empty():
		print("GENESIS_TAILNET_PROFILE_UI_OK")
	return issue


static func _draft(panel: Control, id: String, url: String) -> void:
	var values := [id, url, MODEL]
	var inputs: Array[LineEdit] = [panel.profile_id, panel.endpoint, panel.model]
	for index in inputs.size():
		inputs[index].text = values[index]
		inputs[index].text_changed.emit(values[index])


static func _credential_discarded(field: LineEdit) -> bool:
	# A capped Godot 4.4 LineEdit can hold harmless empty undo entries.
	# Check every real state, including transient Undo before Redo:
	# disablement must not mask anything that could return later.
	var editable := field.editable
	field.editable = true
	var clean := field.text.is_empty()
	for direction: int in [LineEdit.MENU_UNDO, LineEdit.MENU_REDO]:
		for attempt in range(8):
			var more := field.has_undo() if direction == LineEdit.MENU_UNDO else field.has_redo()
			if not more:
				break
			field.menu_option(direction)
			clean = clean and field.text.is_empty()
		clean = clean and not (field.has_undo() if direction == LineEdit.MENU_UNDO else field.has_redo())
	field.editable = editable
	return clean


static func _profiles(world: Object) -> Dictionary:
	var state: Dictionary = JSON.parse_string(world.ai_status_json())
	var valid := {}
	for row: Dictionary in state.get("profiles", []):
		valid[str(row.id)] = row
	return valid


static func _test_profile_controls(app: Control) -> String:
	var world: Object = app.world
	var first_snapshot := str(world.snapshot_json())
	await UI._mode(app, app.Mode.OBSERVER)
	if not app.world.set_ai_profile_with_transport("blocked-observer", TEST_TAILNET, MODEL, false, true).contains("God mode"):
		return "Observer gained external profile permissions"
	await UI._mode(app, app.Mode.GOD)
	if app.active_section != "more" and not await HUD._press(app, "TabMore"):
		return "could not open More for Tailnet settings"
	if not await HUD._press(app, "MoreAI"):
		return "could not open AI tab"
	var panel: Control = app.ai_panel
	if not panel.settings_box.is_visible_in_tree() and not await HUD._press(app, "AIToggle"):
		return "could not open God-only AI settings"
	var opt_in := app.find_child("AITailnetHttp", true, false) as CheckButton
	var help := app.find_child("AITailnetWarning", true, false) as Label
	var profile_note := app.find_child("AIProfileFeedback", true, false) as Label
	var supported: bool = world.ai_tailscale_http_supported()
	if opt_in == null or not opt_in.is_visible_in_tree() or opt_in.button_pressed \
			or opt_in.disabled == supported or help == null or not help.text.contains("Windows") \
			or profile_note == null or panel._profile() != "local":
		return "Tailnet permission is not explicit, default-off, platform-aware or localized"
	if not opt_in.text.contains("Tailscale") or not panel.credential.secret:
		return "Tailnet control or legacy secret field is missing"

	# Verify the actual discarded key buffer on every target, independent
	# of native Tailnet route support. Never use a real key.
	_draft(panel, "fixture-tailnet", TEST_TAILNET)
	panel.credential.insert_text_at_caret(DISCARDED_INPUT)
	if panel.credential.text != DISCARDED_INPUT:
		return "credential discard fixture did not first insert the sample"
	panel.model.text = MODEL + "-changed"
	panel.model.text_changed.emit(panel.model.text)
	if not panel.credential.editable or not _credential_discarded(panel.credential):
		return "changing a profile let the editor recover discarded credential text"

	_draft(panel, "fixture-tailnet", TEST_TAILNET)
	if not await HUD._press(app, "AIProfileSave") or not _profiles(world).is_empty() \
			or profile_note.text != panel._tailnet_error("tailnet_opt_in_required"):
		return "unchecked Tailnet HTTP was accepted or lacked an explicit hint"
	var refused: String = world.set_ai_profile_with_transport("fixture-keyed", TEST_TAILNET, MODEL, true, true)
	if refused != "tailnet_keys_forbidden" or not _profiles(world).is_empty():
		return "native bridge accepted keyed Tailnet HTTP"
	if supported:
		panel.credential.insert_text_at_caret(DISCARDED_INPUT)
		if not await HUD._press(app, "AITailnetHttp") or not opt_in.button_pressed:
			return "explicit Tailnet opt-in did not activate"
		if panel.requires_key.button_pressed or not panel.requires_key.disabled \
				or panel.credential.editable or not panel.key_save.disabled or not panel.key_remove.disabled \
				or not _credential_discarded(panel.credential):
			return "explicit Tailnet opt-in left a key path or discarded text in undo history"
		panel.endpoint.text = TEST_TAILNET.replace(":11434", ":11555")
		panel.endpoint.text_changed.emit(panel.endpoint.text)
		if opt_in.button_pressed or not panel.requires_key.button_pressed or not panel.credential.editable:
			return "editing the URL retained consent for a different target"
		_draft(panel, "fixture-tailnet", TEST_TAILNET)
		if not await HUD._press(app, "AITailnetHttp") or not opt_in.button_pressed \
				or not await HUD._press(app, "AIProfileSave"):
			return "could not submit the explicit keyless Tailnet profile"
		var entries := _profiles(world)
		if entries.has("fixture-tailnet"):
			# Possible on a developer's machine with a verified tailnet route.
			# Saving metadata still has not contacted the synthetic peer.
			var tailnet: Dictionary = entries["fixture-tailnet"]
			if not bool(tailnet.tailscale_http) or int(tailnet.requests) != 0 or opt_in.button_pressed \
					or not str(world.set_ai_key("fixture-tailnet", DISCARDED_INPUT)).contains("tailnet_keys_forbidden") \
					or not str(world.remove_ai_key("fixture-tailnet")).contains("tailnet_keys_forbidden"):
				return "saved Tailnet profile was not keyless/isolated and metadata-only"
		elif profile_note.text != panel._tailnet_error("tailnet_route_unverified"):
			return "an unverified Windows route did not visibly block the profile"
	else:
		if await HUD._press(app, "AITailnetHttp") or opt_in.button_pressed:
			return "unsupported desktop could enable Tailnet HTTP"
		var error: String = world.set_ai_profile_with_transport("fixture-tailnet", TEST_TAILNET, MODEL, false, true)
		if error != "tailnet_unsupported" or not _profiles(world).is_empty():
			return "unsupported native platform accepted a Tailnet HTTP profile"

	# These Save buttons configure only. There is no assignment/trigger or
	# credential submission for either established transport.
	_draft(panel, "fixture-loopback", TEST_LOOPBACK)
	panel.requires_key.set_pressed_no_signal(false)
	if opt_in.button_pressed or not await HUD._press(app, "AIProfileSave") or not _profiles(world).has("fixture-loopback"):
		return "legacy loopback configuration no longer works"
	_draft(panel, "fixture-https", TEST_HTTPS)
	panel.requires_key.set_pressed_no_signal(true)
	if not await HUD._press(app, "AIProfileSave") or not _profiles(world).has("fixture-https"):
		return "legacy HTTPS configuration no longer works"
	for row: Dictionary in _profiles(world).values():
		if int(row.requests) != 0:
			return "saving profile metadata sent a model request"
	var redacted := str(world.ai_status_json())
	if redacted.contains(TEST_TAILNET) or redacted.contains(TEST_HTTPS) or redacted.contains(TEST_LOOPBACK) \
			or redacted.contains(DISCARDED_INPUT) or str(world.snapshot_json()) != first_snapshot:
		return "provider URL, discarded credential or session settings leaked into exported state"
	var fresh: Object = ClassDB.instantiate("GenesisWorld")
	if fresh == null or not _profiles(fresh).is_empty():
		return "a fresh native session imported provider metadata"
	await UI._mode(app, app.Mode.OBSERVER)
	if opt_in.is_visible_in_tree() or panel.settings_box.visible or not panel.credential.text.is_empty():
		return "Observer retained a live Tailnet or credential control"
	return ""
