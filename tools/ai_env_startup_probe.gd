extends SceneTree

const Preset = preload("res://local_ai_preset.gd")
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	if not ok: failures.append(label)

func exercise(label: String, preset: Dictionary, dialogue: bool, learning: bool, limit: int) -> void:
	var app: Control = load("res://main.tscn").instantiate()
	app.local_ai_preset = preset
	root.add_child(app)
	await process_frame
	app.timeline.stop()
	app._set_paused(true)
	var status: Dictionary = JSON.parse_string(app.world.ai_status_json())
	var dialog: Dictionary = JSON.parse_string(app.world.ai_dialogue_json())
	check(dialog.get("enabled") == dialogue, label + " dialogue default")
	check(status.get("learning",{}).get("default_enabled") == learning and status.get("learning",{}).get("limit") == limit, label + " learning defaults")
	check(status.get("profiles",[]).is_empty() and status.get("agents",[]).is_empty(), label + " never authorize or assign a model")
	check(app.world.set_ai_dialogue_mode(not dialogue).is_empty(), label + " manual dialogue toggle")
	check(app.world.begin_valley_ecology_demo(), label + " real world replacement")
	check(JSON.parse_string(app.world.ai_dialogue_json()).enabled == not dialogue, label + " manual override carries through world replacement")
	if label == "configured": await check_mcp_boundary(app)
	app.queue_free()
	await process_frame

func check_mcp_boundary(app: Control) -> void:
	var endpoint := "http://127.0.0.1:65534/v1/chat/completions"
	check(app.world.set_ai_profile_with_budget_mode("unlimited-fixture",endpoint,"local-fixture",false,false,true,true).is_empty(),"synthetic unlimited registration")
	check(app.world.set_ai_profile_with_options("finite-fixture",endpoint,"local-fixture",false,false,true).is_empty(),"synthetic finite registration")
	app._after_world_change()
	app._refresh()
	app.settings_center.open("world", "more")
	await process_frame
	var reg = app.debug_mcp.reg
	reg.lookup()
	var valley = app.valley_panel
	valley.picks[0].select(valley.aliases.find("unlimited-fixture"))
	var result: Dictionary = reg.run("invoke",{"id":"StartValley"},true)
	check(not result.ok and str(result.get("error", "")).contains("learning"),"MCP unlimited StartValley learning rejected: " + str(result))
	valley.picks[0].select(valley.aliases.find("finite-fixture"))
	result = reg.run("invoke",{"id":"StartValley"},true)
	check(result.ok,"MCP finite StartValley remains approvable: " + str(result))
	app.settings_center.open("ai", "more")
	await process_frame
	var panel = app.ai_panel
	panel.config_toggle.button_pressed = true
	panel.select_workspace_page("assignment")
	panel.actor_type.select(0)
	panel.actor_type.item_selected.emit(0)
	panel.actors.select(panel.actor_ids.find(1))
	panel.profiles.select(panel.profile_ids.find("unlimited-fixture"))
	await process_frame
	reg.lookup()
	result = reg.run("invoke",{"id":"AIAssign"},true)
	check(not result.ok and str(result.get("error", "")).contains("learning"),"MCP unlimited valley assignment learning rejected")
	panel.profiles.select(panel.profile_ids.find("finite-fixture"))
	check(reg.run("invoke",{"id":"AIAssign"},true).ok,"MCP finite assignment remains approvable")
	panel.profiles.select(panel.profile_ids.find("unlimited-fixture"))
	check(app.world.configure_ai_agent(0,1,"unlimited-fixture",60,8).is_empty(),"human native assignment")
	check(app.world.set_ai_learning_enabled(1,false).is_empty(),"human suppression")
	check(reg.run("invoke",{"id":"AIAssign"},true).ok,"manual suppression retains prior MCP assignment authority")
	for p: Dictionary in app._read_ai_status().profiles:
		check(int(p.requests)==0,"MCP boundary fixture sent a model request")
	await process_frame

func _run() -> void:
	var source := "GENESIS_AI_PROFILE=fixture\nGENESIS_AI_BASE_URL=http://127.0.0.1:65534\nGENESIS_AI_MODEL=fixture\nGENESIS_AI_LLAMA_CPP=true\n"
	await exercise("missing", {"status":"missing"}, true, false, 12)
	await exercise("legacy", Preset.parse(source), true, false, 12)
	await exercise("settings-only", Preset.parse("GENESIS_AI_DIALOGUE_MODE=false\nGENESIS_AI_LEARNING_MODE=true\nGENESIS_AI_LEARNING_LIMIT=24\n"), false, true, 24)
	await exercise("configured", Preset.parse(source + "GENESIS_AI_DIALOGUE_MODE=true\nGENESIS_AI_LEARNING_MODE=true\nGENESIS_AI_LEARNING_LIMIT=48\n"), true, true, 48)
	await exercise("invalid", Preset.parse(source + "GENESIS_AI_LEARNING_LIMIT=99\n"), false, false, 12)
	for failure in failures: push_error("AI_ENV_STARTUP_FAIL " + failure)
	if failures.is_empty(): print("GENESIS_AI_ENV_STARTUP_OK")
	quit(0 if failures.is_empty() else 1)
