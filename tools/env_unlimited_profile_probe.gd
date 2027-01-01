extends SceneTree
## Actual startup and remembered source checks; no real services.
const Preset = preload("res://local_ai_preset.gd")
const HUD = preload("res://hud_smoke.gd")
func _initialize() -> void:
	call_deferred("_run")
func check(ok: bool, label: String) -> bool:
	if not ok:
		push_error("ENV_UNLIMITED_FAIL: " + label)
		quit(1)
	return ok
func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if not check(args.size() == 4, "mode, path, two ports"): return
	root.size = Vector2i(1120, 720)
	var app = load("res://main.tscn").instantiate()
	var a := "http://127.0.0.1:" + args[2]
	var b := "http://127.0.0.1:" + args[3]
	var second_model := "changed" if args[0] in ["changed", "changed_wizard"] else "second-model"
	var first_mode := "false" if args[0] == "disabled" else "true"
	app.local_ai_preset = Preset.parse("GENESIS_AI_PROFILE=first\nGENESIS_AI_BASE_URL=" + a + "\nGENESIS_AI_MODEL=first-model\nGENESIS_AI_LLAMA_CPP=true\nGENESIS_AI_UNLIMITED=" + first_mode + "\nGENESIS_AI_PROFILE_2=second\nGENESIS_AI_BASE_URL_2=" + b + "\nGENESIS_AI_MODEL_2=" + second_model + "\nGENESIS_AI_LLAMA_CPP_2=true\nGENESIS_AI_UNLIMITED_2=true\n")
	app.remembered_ai_profiles_override = args[1]
	root.add_child(app)
	for i in range(8): await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	var profiles: Array = app._read_ai_status().profiles
	if args[0] == "write":
		if not check(profiles.is_empty(), "flags alone cannot grant"): return
		if not check(await HUD._press(app,"TabMore") and await HUD._press(app,"MoreAI") and await HUD._press(app,"AIToggle"), "advanced panel navigation"): return
		var panel = app.ai_panel
		if not check(not panel.unlimited_local.button_pressed, "env preference is not initial consent"): return
		panel.unlimited_local.button_pressed = true
		if not check(await HUD._press(app,"AIProfileRemember"), "advanced remember button"): return
		var wizard = app.ai_world_wizard
		wizard.open()
		for i in range(3): wizard.next.pressed.emit()
		var selector = wizard.find_child("WizardEnvSource", true, false)
		selector.select(1)
		selector.item_selected.emit(1)
		if not check(not wizard.unlimited_local.button_pressed, "other source needs independent consent"): return
		wizard.unlimited_local.button_pressed = true
		wizard.find_child("WizardRememberProfile", true, false).pressed.emit()
		wizard.close()
		var stored: Dictionary = Preset.read_remembered(args[1])
		if not check(stored.profiles.size() == 2 and stored.profiles.all(func(row): return row.get("unlimited", false)), "both explicit UI grants recorded"): return
		if not check(Preset.read_remembered(args[1]).profiles.size() == 2, "both saved"): return
	elif args[0] in ["changed", "changed_wizard"]:
		if not check(profiles.size() == 1 and profiles[0].id == "first" and profiles[0].unlimited, "changed identity cannot restore old grant"): return
		if args[0] == "changed_wizard":
			var wizard = app.ai_world_wizard
			wizard.open()
			for i in range(3): wizard.next.pressed.emit()
			var selector = wizard.find_child("WizardEnvSource", true, false)
			selector.select(1)
			selector.item_selected.emit(1)
			wizard.save_button.pressed.emit()
			var stored := Preset.read_remembered(args[1])
			if not check(app._read_ai_status().profiles.size() == 2 and not stored.profiles.any(func(row): return row.id == "second"), "changed source stale remembered grant is removed; session-only save does not persist"): return
			wizard.close()
	else:
		if not check(profiles.size() == 2, "both restored"): return
		for row in profiles:
			var want: bool = args[0] != "disabled" or row.id == "second"
			if args[0] == "revoked" and row.id == "first": want = false
			if not check(bool(row.unlimited) == want and row.requests == 0, "exact budget and zero requests " + str(row.id)): return
		if args[0] == "revoke":
			if not check(await HUD._press(app,"TabMore") and await HUD._press(app,"MoreAI") and await HUD._press(app,"AIToggle"), "revoke panel navigation"): return
			var panel = app.ai_panel
			var selector = app.find_child("AIEnvSource",true,false)
			selector.select(0)
			selector.item_selected.emit(0)
			app.debug_mcp.reg.lookup()
			if not check(not app.debug_mcp.reg.run("invoke", {"id":"AIProfileSave"}, true).ok, "MCP may not modify persistent grant"): return
			if not check(not panel.unlimited_local.button_pressed and await HUD._press(app,"AIProfileSave"), "explicit finite save"): return
			var stored := Preset.read_remembered(args[1])
			if not check(stored.profiles.any(func(row): return row.id == "first" and not row.has("unlimited")), "actual finite save revoked grant"): return
		elif args[0] == "replace":
			if not check(await HUD._press(app,"TabMore") and await HUD._press(app,"MoreAI") and await HUD._press(app,"AIToggle"), "replace panel navigation"): return
			var panel = app.ai_panel
			panel.model.text = "different-model"
			panel.model.text_changed.emit(panel.model.text)
			panel.llama_cpp_compatibility.button_pressed = true
			panel.unlimited_local.button_pressed = true
			if not check(await HUD._press(app,"AIProfileSave"), "new identity session save"): return
			var stored := Preset.read_remembered(args[1])
			if not check(stored.profiles.any(func(row): return row.id == "first" and not row.has("unlimited")), "changed identity revoked old grant"): return
	print("GENESIS_ENV_UNLIMITED_" + args[0].to_upper() + "_OK")
	quit(0)
