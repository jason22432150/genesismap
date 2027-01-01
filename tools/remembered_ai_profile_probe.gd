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
	var restored_count := 0 if args[0] == "write" else (1 if args[0] == "restart" else 2)
	if not check(app._read_ai_status().profiles.size() == restored_count, "only previously remembered profiles restore at God mode startup"): return
	app._set_mode(app.Mode.OBSERVER)
	app._set_mode(app.Mode.GOD)
	var panel = app.ai_panel
	panel.config_toggle.button_pressed = true
	panel.refresh_controls()
	var remember = app.find_child("AIProfileRemember", true, false)
	var forget = app.find_child("AIProfileForget", true, false)
	if not check(remember != null and forget != null, "missing advanced remember and forget controls"): return
	if args[0] == "restart":
		if not check(app._read_ai_status().profiles[0].id == "fixture-a", "removed alias returned after restart"): return
		print("GENESIS_REMEMBERED_AI_RESTART_OK")
		quit(0)
		return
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
		app._show_hud_section("more")
		app._show_more_tab("ai")
		await process_frame
		var selection = app.find_child("AIProfileSelection",true,false)
		var confirm = app.find_child("AIProfileRemoveConfirm",true,false)
		var cancel = app.find_child("AIProfileRemoveCancel",true,false)
		if not check(selection != null and confirm != null and cancel != null,"missing selected-connection controls"): return
		panel.refresh()
		for i in range(selection.item_count):
			if selection.get_item_metadata(i) == "fixture-a":
				selection.select(i)
				selection.item_selected.emit(i)
		if not check(forget.disabled,".env alias not protected"): return
		for i in range(selection.item_count):
			if selection.get_item_metadata(i) == "fixture-b":
				selection.select(i)
				selection.item_selected.emit(i)
		if not check(not forget.disabled,"remembered manual alias not removable"): return
		var source_snapshot: Dictionary=app.local_ai_preset.duplicate(true)
		app.local_ai_preset={"status":"invalid"}
		if not check(app.preview_managed_ai_profile_removal("fixture-b").has("error"),"invalid .env should prevent unsafe persisted removal"): return
		app.local_ai_preset=source_snapshot
		panel.profile_id.text = "fixture-a"
		forget.pressed.emit()
		if not check(confirm.is_visible_in_tree(),"remove not awaiting confirmation"): return
		cancel.pressed.emit()
		if not check(app._read_ai_status().profiles.size() == 2,"cancel removed native alias"): return
		var storage = load("res://local_ai_preset.gd")
		var old: Dictionary={}
		for row in storage.read_remembered(args[1]).profiles:
			if row.id=="fixture-b": old=row
		var changed:=old.duplicate()
		changed.model="fixture/changed"
		forget.pressed.emit()
		if not check(storage.update_remembered(args[1],"fixture-b",changed),"change persisted row while preview open"): return
		confirm.pressed.emit()
		if not check(app._read_ai_status().profiles.size()==2 and storage.read_remembered(args[1]).profiles.has(changed),"stale memory preview changed data"): return
		if not check(storage.update_remembered(args[1],"fixture-b",old),"restore fixture row"): return
		forget.pressed.emit()
		if not check(app.world.set_ai_profile_with_budget_mode("fixture-b",old.endpoint,"fixture/native-changed",false,false,true,false).is_empty(),"mutate native profile while preview open"): return
		confirm.pressed.emit()
		if not check(app._read_ai_status().profiles.size()==2 and storage.read_remembered(args[1]).profiles.has(old),"stale native preview changed data"): return
		if not check(app.world.set_ai_profile_with_budget_mode("fixture-b",old.endpoint,old.model,false,false,true,false).is_empty(),"restore native fixture"): return
		panel.refresh()
		# A real filesystem write failure must leave the native alias intact.
		# Windows permission bits aren't portable; the other stale/atomic tests run there.
		if OS.get_name() != "Windows":
			var parent: String = args[1].get_base_dir()
			var permissions := FileAccess.get_unix_permissions(parent)
			forget.pressed.emit()
			var locked := FileAccess.set_unix_permissions(parent, FileAccess.UNIX_READ_OWNER | FileAccess.UNIX_EXECUTE_OWNER)
			if locked == OK:
				confirm.pressed.emit()
				FileAccess.set_unix_permissions(parent, permissions)
				if not check(app._read_ai_status().profiles.size()==2 and storage.read_remembered(args[1]).profiles.has(old),"failed disk write removed native alias or memory"): return
			else:
				cancel.pressed.emit()
				if not check(false, "could not establish isolated write-failure fixture"): return
		forget.pressed.emit()
		confirm.pressed.emit()
		if not check(app._read_ai_status().profiles.size() == 1 and app._read_ai_status().profiles[0].id == "fixture-a","selected alias not immediately removed"): return
		var saved: Dictionary = storage.read_remembered(args[1])
		if not check(saved.status == "loaded" and saved.profiles.size() == 1 and saved.profiles[0].id == "fixture-a", "selected alias not exclusively removed from memory"): return
		if not check(not storage.update_remembered(args[1], "nonexistent"), "forgot nonexistent ID"): return
		var invalid_path := args[1]+".invalid"
		var payload: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[1]))
		payload.version=1
		payload.profiles[0]["unlimited"] = true
		var file := FileAccess.open(invalid_path, FileAccess.WRITE)
		file.store_string(JSON.stringify(payload))
		file.close()
		var corrupted: Dictionary = storage.read_remembered(invalid_path)
		if not check(corrupted.status == "invalid", "unknown permission field not rejected"): return
		if not check(not storage.update_remembered(invalid_path, "fixture-a"), "invalid file was overwritten"): return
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
		for id in ["AIProfileRemember","AIProfileForget","AIProfileSelection","AIProfileEdit","AIProfileRemoveConfirm","AIProfileRemoveCancel","WizardRememberProfile"]:
			if not check(registry.types.get(id) == "human_only" and not registry.run("invoke", {"id":id}).ok, "persistent action exposed through MCP"): return
		print("GENESIS_REMEMBERED_AI_READ_OK")
	quit(0)
