extends SceneTree
const HUD=preload("res://hud_smoke.gd")
var failures: Array[String] = []
func _initialize() -> void: run.call_deferred()
func check(ok: bool, why: String) -> void:
	if not ok: failures.append(why)
func state(world: Object) -> Dictionary: return JSON.parse_string(world.ai_dialogue_json())
func run() -> void:
	var a: Object = ClassDB.instantiate("GenesisWorld")
	if not a.has_method("set_ai_dialogue_mode") or not a.has_method("ai_dialogue_json"):
		push_error("DIALOGUE_RUNTIME_FAIL: native dialogue mode unavailable")
		quit(1)
		return
	var b: Object = ClassDB.instantiate("GenesisWorld")
	for w in [a,b]:
		check(w.set_player_mode(2) and w.begin_tribal_demo(),"actual tribal fixture")
		check(not state(w).enabled and state(w).groups.is_empty(),"fresh mode is not explicitly off")
	check(a.set_ai_dialogue_mode(true).is_empty() and state(a).enabled,"enable rejected")
	for w in [a,b]: check(w.advance_ticks(72)==72,"offline simulation blocked")
	check(a.snapshot_json()==b.snapshot_json(),"dialogue changed deterministic gameplay")
	var data:=state(a)
	check(not data.groups.is_empty() and data.groups.size()<=24,"no bounded live native dialogue")
	var native_count:=0
	for group:Dictionary in data.groups:
		check(group.turns.size()<=16,"unbounded dialogue")
		for turn:Dictionary in group.turns:
			if turn.source=="native":native_count+=1
	check(native_count>=2,"native dialogue did not record multiple actual participants")
	check(JSON.parse_string(a.ai_status_json()).profiles.is_empty(),"dialogue automatically created external connection")
	check(a.set_ai_dialogue_mode(false).is_empty() and not state(a).enabled,"disable failed")
	check(a.set_ai_dialogue_mode(true).is_empty(),"re-enable failed")
	check(a.begin_valley_demo() and state(a).enabled and state(a).groups.is_empty(),"world reset retained previous dialogue")
	# Real game scene uses the human-only setting and feeds the same live native
	# ledger to the independent monitor; no fixture substitution for this test.
	root.size=Vector2i(1120,720)
	var app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://dialogue-runtime-fixture.cfg"
	app.local_ai_preset=preload("res://local_ai_preset.gd").parse("GENESIS_AI_DIALOGUE_MODE=false\n")
	root.add_child(app)
	for i in range(8):await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	check(app.world.begin_tribal_demo(),"live game tribal fixture")
	app._after_world_change()
	check(await HUD._press(app,"TabMore") and await HUD._press(app,"MoreAI"),"navigate real AI settings")
	var setting=app.find_child("AIDialogueMode",true,false) as CheckButton
	check(setting!=null and setting.is_visible_in_tree() and not setting.disabled,"dialogue setting not usable")
	if setting!=null:
		check(await HUD._press(app,"AIDialogueMode") and state(app.world).enabled,"actual toggle did not enable dialogue")
		check(JSON.parse_string(app.world.ai_status_json()).profiles.is_empty(),"UI toggle creates profile")
		app.settings_center.close()
		app.world.advance_ticks(36)
		app.ai_transcript_window.refresh()
		var dialogue_panel=app.ai_transcript_window.find_child("DialogueViewPanel",true,false)
		check(dialogue_panel!=null and dialogue_panel.visible and not state(app.world).groups.is_empty(),"live UI did not switch to dialogue data")
		var registry=app.debug_mcp.reg
		registry.lookup()
		check(registry.types.get("AIDialogueMode")=="human_only" and not registry.run("set",{"id":"AIDialogueMode","value":false}).ok,"MCP mode authorization leaked")
	for why in failures:push_error("DIALOGUE_RUNTIME_FAIL: "+why)
	if failures.is_empty():
		print("DIALOGUE_NATIVE_TURNS ",native_count)
		print("GENESIS_DIALOGUE_RUNTIME_OK")
	quit(0 if failures.is_empty() else 1)
