extends SceneTree
## Two-process test: remember via actual UI; a fresh process restores only finite profiles.
func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, message: String) -> bool:
	if not ok:
		push_error("REMEMBER_PROFILE_FAIL: " + message)
		quit(1)
	return ok

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not check(args.size() == 3, "expected write/read mode, file, port"): return
	var app = load("res://main.tscn").instantiate()
	app.local_ai_preset = {"status":"loaded","profile":"fixture-a","base":"http://127.0.0.1:" + args[2],"model":"fixture/model-a","llama":true}
	if not check(app.get("remembered_ai_profiles_override") != null, "missing remember storage override"): return
	app.remembered_ai_profiles_override = args[1]
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	if not check(app.mode == app.Mode.GOD and app.mode_select.selected == app.Mode.GOD, "default God mode"): return
	var restored_count := 0 if args[0] == "write" else 2
	if not check(app._read_ai_status().profiles.size() == restored_count, "only previously remembered profiles restore at God mode startup"): return
	app._set_mode(app.Mode.OBSERVER)
	app._set_mode(app.Mode.GOD)
	var panel = app.ai_panel
	panel.config_toggle.button_pressed = true
	panel.refresh_controls()
	var remember = app.find_child("AIProfileRemember", true, false)
	var forget = app.find_child("AIProfileForget", true, false)
	if not check(remember != null and forget != null, "missing advanced remember and forget controls"): return
	if args[0] == "write":
		if not check(app._read_ai_status().profiles.is_empty(), ".env alone must not authorize"): return
		remember.pressed.emit()
		if not check(app._read_ai_status().profiles.size() == 1 and FileAccess.file_exists(args[1]), "explicit advanced save wrote preference"): return
		var wizard = app.ai_world_wizard
		wizard.open()
		for i in range(3): wizard.next.pressed.emit()
		wizard.alias.text = "fixture-b"
		wizard.model.text = "fixture/model-b"
		var remember_wizard = wizard.find_child("WizardRememberProfile", true, false)
		if not check(remember_wizard != null, "missing wizard remember control"): return
		remember_wizard.pressed.emit()
		if not check(app._read_ai_status().profiles.size() == 2, "wizard saved second profile"): return
		wizard.close()
		print("GENESIS_REMEMBERED_AI_WRITE_OK")
	else:
		var profiles: Array = app._read_ai_status().profiles
		if not check(profiles.size() == 2, "fresh process restored two profiles"): return
		for profile in profiles:
			if not check(not profile.unlimited and int(profile.requests) == 0, "restore never enables unlimited or contacts provider"): return
		var chronicle = app.chronicle_panel
		chronicle.open_setup()
		if not check(chronicle.aliases.has("fixture-a") and chronicle.aliases.has("fixture-b"), "batch dropdown missing restored aliases"): return
		chronicle.batch_profile.select(chronicle.aliases.find("fixture-a"))
		chronicle.batch_scope.select(0)
		chronicle._apply_batch()
		for pick in chronicle.picks:
			if not check(chronicle.aliases[pick.selected] == "fixture-a", "batch assignment failed"): return
		var wizard = app.ai_world_wizard
		wizard.open()
		for i in range(4): wizard.next.pressed.emit()
		if not check(wizard.available.has("fixture-a") and wizard.available.has("fixture-b"), "wizard dropdown missing saved profiles"): return
		wizard.close()
		panel.profile_id.text = "fixture-a"
		forget.pressed.emit()
		if not check(app._read_ai_status().profiles.size() == 2, "forget changed active profiles"): return
		var storage = load("res://local_ai_preset.gd")
		var saved: Dictionary = storage.read_remembered(args[1])
		if not check(saved.status == "loaded" and saved.profiles.size() == 1 and saved.profiles[0].id == "fixture-b", "forget did not delete only selected alias"): return
		if not check(not storage.update_remembered(args[1], "nonexistent"), "forgot nonexistent ID"): return
		var payload: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
		payload.profiles[0]["unlimited"] = true
		var file := FileAccess.open(args[1], FileAccess.WRITE)
		file.store_string(JSON.stringify(payload))
		file.close()
		var corrupted: Dictionary = storage.read_remembered(args[1])
		if not check(corrupted.status == "invalid", "unknown permission field not rejected"): return
		if not check(not storage.update_remembered(args[1], "fixture-b"), "invalid file was overwritten"): return
		var candidate := {"id":"safe", "endpoint":"http://127.0.0.1:18789/v1/chat/completions","model":"test","tailnet":false,"llama":true}
		if not check(storage.valid_remembered(candidate), "valid loopback"): return
		for unsafe in ["http://example.com/v1/chat/completions", "http://127.0.0.1:18789/v1/chat/completions?key=secret", "http://user@127.0.0.1/v1/chat/completions", "http://127.0.0.1:18789/\n/v1/chat/completions", "http://100.90.48.1:8080/v1/chat/completions"]:
			var bad := candidate.duplicate()
			bad.endpoint = unsafe
			if not check(not storage.valid_remembered(bad), "unsafe or unapproved endpoint accepted"): return
		candidate.endpoint = "http://100.90.48.1:8080/v1/chat/completions"
		candidate.tailnet = true
		if not check(storage.valid_remembered(candidate), "explicit canonical Tailnet preference cannot be saved"): return
		var registry = app.debug_mcp.reg
		registry.lookup()
		for id in ["AIProfileRemember","AIProfileForget","WizardRememberProfile"]:
			if not check(registry.types.get(id) == "human_only" and not registry.run("invoke", {"id":id}).ok, "persistent action exposed through MCP"): return
		print("GENESIS_REMEMBERED_AI_READ_OK")
	quit(0)
