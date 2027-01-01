extends SceneTree
# Customer-facing controls, no inference; uses isolated native world.
const HUD = preload("res://hud_smoke.gd")
var app: Control

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	# Headless's dummy display defaults to 64×64 with a native 1:1 UI.
	# Exercise actual accessible controls at the normal desktop test size.
	root.size = Vector2i(1120, 720)
	await process_frame
	app = load("res://main.tscn").instantiate()
	app.remembered_ai_profiles_override = "user://unlimited-test-%d.json" % OS.get_process_id()
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	if not app.chinese: app._toggle_language()
	await process_frame
	if not await HUD._press(app, "TabMore") or not await HUD._press(app, "MoreAI") or not await HUD._press(app, "AIToggle"):
		_fail("Real viewport could not navigate to advanced AI controls")
		return
	var panel = app.ai_panel
	var unlimited = app.find_child("AIUnlimitedLocal", true, false)
	if unlimited == null or unlimited.button_pressed:
		_fail("No explicit default-off unlimited toggle in advanced AI settings")
		return
	panel.profile_id.text = "unlimited-test"
	panel.endpoint.text = "http://127.0.0.1:17889/v1/chat/completions"
	panel.model.text = "fixture"
	panel.requires_key.button_pressed = false
	panel.llama_cpp_compatibility.button_pressed = true
	if not await HUD._press(app, "AIUnlimitedLocal") or not unlimited.button_pressed:
		_fail("Local keyless llama.cpp must allow explicit opt-in")
		return
	panel.model.text = "changed"
	panel.model.text_changed.emit(panel.model.text)
	if unlimited.button_pressed:
		_fail("Opt-in persisted across changed draft")
		return
	panel.llama_cpp_compatibility.button_pressed = true
	await HUD._press(app, "AIUnlimitedLocal")
	var registry = app.debug_mcp.reg
	registry.lookup()
	if registry.types.get("AIUnlimitedLocal") != "human_only" or registry.run("set", {"id":"AIUnlimitedLocal","value":true}).ok or registry.run("invoke", {"id":"AIProfileSave"}, true).ok:
		_fail("MCP could authorize or save unlimited profile")
		return
	await HUD._press(app, "AIProfileSave")
	var profiles: Array = app._read_ai_status().get("profiles", [])
	if profiles.size() != 1 or not profiles[0].get("unlimited", false) or int(profiles[0].requests) != 0:
		_fail("Native profile does not show explicitly configured unlimited mode")
		return
	if not panel.profile_status.text.contains("不限次數"):
		_fail("Profile display does not show unlimited mode")
		return
	# Saving preserves explicit consent for this exact unchanged local draft.
	if not unlimited.button_pressed:
		_fail("Saving unexpectedly clears the unlimited toggle")
		return
	await HUD._press(app, "AIProfileSave")
	profiles = app._read_ai_status().get("profiles", [])
	if not unlimited.button_pressed or not profiles[0].get("unlimited", false):
		_fail("Repeated save silently reinstates limited mode")
		return
	if registry.run("invoke", {"id":"AIProfileSave"}, true).ok:
		_fail("MCP could resave an active unlimited draft")
		return
	await HUD._press(app, "AIProfileRemember")
	profiles = app._read_ai_status().get("profiles", [])
	var remembered = load("res://local_ai_preset.gd").read_remembered(app.remembered_ai_profiles_override)
	if not unlimited.button_pressed or not profiles[0].get("unlimited", false) or remembered.status != "loaded" or remembered.profiles.size() != 1 or remembered.profiles[0].has("unlimited"):
		_fail("Remembering should retain this session consent without writing unlimited permission to disk")
		return
	await HUD._press(app, "AIUnlimitedLocal")
	await HUD._press(app, "AIProfileSave")
	profiles = app._read_ai_status().get("profiles", [])
	if unlimited.button_pressed or profiles[0].get("unlimited", false):
		_fail("Explicit opt-out does not restore finite mode")
		return
	await HUD._press(app, "AIUnlimitedLocal")
	await HUD._press(app, "AIProfileSave")
	panel.model.text = "different-after-save"
	panel.model.text_changed.emit(panel.model.text)
	profiles = app._read_ai_status().get("profiles", [])
	if unlimited.button_pressed or not profiles[0].get("unlimited", false) or int(profiles[0].requests) != 0:
		_fail("Editing saved draft must clear consent without changing saved native profile")
		return
	# A long model name may truncate the visible suffix in MCP confirmation;
	# budget authorization must therefore be an independent native-backed field.
	var very_long := "m".repeat(150)
	if not app.world.set_ai_profile_with_budget_mode("long-unlimited", "http://127.0.0.1:17889/v1/chat/completions", very_long, false, false, true, true).is_empty():
		_fail("Long model fixture could not be saved")
		return
	app._refresh_ai_profile_choices(app._read_ai_status())
	for scenario in [[app.valley_panel, "ValleyProfile0", "StartValley"], [app.chronicle_panel, "ChronicleProfile0", "StartCivilization"]]:
		var alias_index: int = scenario[0].aliases.find("long-unlimited")
		if alias_index < 0:
			_fail("Long model fixture did not reach role choices")
			return
		scenario[0].picks[0].select(alias_index)
		registry.lookup()
		var context: Dictionary = registry.consent_context("invoke", {"id":scenario[2]})
		if not context.draft.get(scenario[1] + "Unlimited", false):
			_fail("MCP approval lost explicit budget mode after truncating model")
			return
	var usage := {"profiles":[{"id":"fixture","model":"fixture","unlimited":true,"requests":104,"limited_attempts":0,"attempt_limit":null}],
		"agents":[{"id":{"kind":"tribe","id":1},"profile":"fixture","external":true,"unlimited":true,"used_attempts":104,"limited_attempts":0,"attempt_budget":1},
		{"id":{"kind":"resident","id":2},"profile":"paid","external":true,"unlimited":false,"used_attempts":8,"limited_attempts":8,"attempt_budget":8,"paused":true,"pause_reason":"session_budget"}],
		"limited_attempts":100,"attempt_limit":100,"reports":[]}
	panel.refresh(usage)
	if not panel.status.text.contains("已用 104 次") or not panel.status.text.contains("工作階段額度用盡") or not panel.status.text.contains("工作階段有限請求 100／100"):
		_fail("Usage display concealed real totals or pause cause")
		return
	app.settings_center.close()
	await process_frame
	app.ai_world_wizard.open()
	for i in range(3): app.ai_world_wizard.next.pressed.emit()
	var wizard = app.ai_world_wizard
	var wizard_opt = wizard.find_child("WizardUnlimitedLocal", true, false)
	if wizard_opt == null or wizard_opt.button_pressed:
		_fail("Wizard must have explicit default-off unlimited consent")
		return
	wizard.address.text = "https://example.invalid"
	wizard.model.text = "fixture"
	wizard.llama.button_pressed = true
	if not wizard_opt.disabled:
		_fail("Wizard incorrectly permits remote HTTPS unlimited draft")
		return
	wizard.address.text = "http://127.0.0.1:17889"
	wizard.address.text_changed.emit(wizard.address.text)
	wizard.llama.button_pressed = false
	wizard.model.text = "fixture"
	wizard.llama.button_pressed = true
	await HUD._press(app, "WizardUnlimitedLocal")
	if not wizard_opt.button_pressed:
		_fail("Wizard local opt-in not available")
		return
	registry.lookup()
	if registry.types.get("WizardUnlimitedLocal") != "human_only" or registry.run("set", {"id":"WizardUnlimitedLocal","value":true}).ok:
		_fail("MCP wizard control exposed unlimited consent")
		return
	wizard.save_button.pressed.emit()
	if not wizard_opt.button_pressed or not wizard.feedback.text.contains("不限次數"):
		_fail("Wizard saved profile without explicit unlimited feedback")
		return
	wizard.next.pressed.emit()
	wizard.role_picks[0].select(1)
	wizard.role_picks[0].item_selected.emit(1)
	wizard.role_picks[1].select(1)
	wizard.role_picks[1].item_selected.emit(1)
	wizard.next.pressed.emit()
	if not wizard.summary.text.contains("不限次數") or not wizard.summary.text.contains("有限模式"):
		_fail("Wizard summary incorrectly presents local unlimited roles as capped")
		return
	wizard.close()
	print("GENESIS_LOCAL_UNLIMITED_UI_OK")
	quit(0)

func _fail(message: String) -> void:
	push_error("UNLIMITED_UI_FAIL: " + message)
	quit(1)
