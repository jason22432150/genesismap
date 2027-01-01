extends SceneTree
var failures:Array[String]=[]
func _initialize() -> void: _run.call_deferred()
func check(ok:bool,msg:String) -> void:
	if not ok: failures.append(msg)
func settle() -> void:
	for i in range(12):await process_frame
func settings(app:Control) -> Dictionary:
	return JSON.parse_string(app.world.ai_thinking_settings_json())
func _run() -> void:
	var args:=OS.get_cmdline_user_args()
	if args.size()!=3:quit(1);return
	var app=load("res://main.tscn").instantiate()
	app.local_ai_preset={"status":"missing"}
	app.hud_preferences_override=args[1]
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	if not app.world.has_method("ai_thinking_settings_json"):
		push_error("native thinking settings unavailable");quit(1);return
	var endpoint: String="http://127.0.0.1:"+args[2]+"/v1/chat/completions"
	check(app.world.set_ai_profile_with_budget_mode("thinking-fixture",endpoint,"fixture-model",false,false,true,false).is_empty(),"register isolated fixture")
	if args[0]=="read":
		var restored:=settings(app)
		check(restored.mode=="deep" and int(restored.presets.deep.max_tokens)==400 and int(restored.presets.deep.reasoning_budget_tokens)==200 and int(restored.presets.fast.max_tokens)==128,"global preference restored on restart")
		check(restored.profile_overrides.is_empty() and restored.agent_overrides.is_empty(),"session override unexpectedly persisted")
		var status: Dictionary=app._read_ai_status()
		check(status.profiles[0].get("reasoning_support")=="unverified","exact profile capability blindly reauthorized after restart")
		_finish("READ")
		return
	check(settings(app).mode=="auto","native default not auto")
	check(app.world.begin_valley_demo() and app.world.configure_ai_agent(0,1,"thinking-fixture",3600,8).is_empty(),"create live actor assignment")
	app._refresh()
	app.ai_panel.config_toggle.button_pressed=true
	app.settings_center.open("ai",app.active_section)
	app.ai_panel.select_workspace_page("thinking")
	await settle()
	var panel=app.ai_panel._thinking_panel
	check(not panel.apply_button.disabled,"native global editing unavailable")
	panel.mode.select(3)
	panel.preset.select(2)
	panel.preset.item_selected.emit(2)
	panel.tokens.value=400
	panel.reasoning_budget.value=200
	panel.apply_button.pressed.emit()
	check(settings(app).mode=="deep" and int(settings(app).presets.deep.max_tokens)==400 and int(settings(app).presets.deep.reasoning_budget_tokens)==200,"deep edit not applied")
	panel.preset.select(0)
	panel.preset.item_selected.emit(0)
	panel.tokens.value=192
	panel.apply_button.pressed.emit()
	check(int(settings(app).presets.fast.max_tokens)==192 and int(settings(app).presets.deep.max_tokens)==400,"preset edits not independent")
	panel.reset_button.pressed.emit()
	check(int(settings(app).presets.fast.max_tokens)==128 and int(settings(app).presets.deep.max_tokens)==400,"preset reset changed another preset")
	for i in range(panel.profile.item_count):
		if panel.profile.get_item_metadata(i)=="thinking-fixture":
			panel.profile.select(i)
			panel.profile.item_selected.emit(i)
	panel.profile_mode.select(2)
	panel.profile_apply.pressed.emit()
	check(settings(app).profile_overrides.get("thinking-fixture")=="fast","model override missing")
	for i in range(panel.actor.item_count):
		if panel.actor.get_item_metadata(i)=={"kind":"tribe","id":1}:
			panel.actor.select(i)
			panel.actor.item_selected.emit(i)
	panel.actor_mode.select(3)
	# Change the exact assignment without letting the 0.4s UI refresh run.
	# Old cached controls must not retarget the user's selected overwrite.
	check(app.world.configure_ai_agent(0,1,"thinking-fixture",3600,9).is_empty(),"replace same actor/profile assignment before apply")
	panel.actor_apply.pressed.emit()
	check(settings(app).agent_overrides.is_empty(),"stale cached actor binding retargeted to replacement assignment")
	panel.refresh(app._read_ai_status())
	for i in range(panel.actor.item_count):
		if panel.actor.get_item_metadata(i)=={"kind":"tribe","id":1}:
			panel.actor.select(i)
			panel.actor.item_selected.emit(i)
	panel.actor_mode.select(3)
	panel.actor_apply.pressed.emit()
	check(settings(app).agent_overrides.size()==1 and settings(app).agent_overrides[0].mode=="balanced","agent override missing")
	var before:String=app.world.snapshot_json()
	var memory:=FileAccess.get_file_as_string(args[1])
	check(not memory.contains("profile_overrides") and not memory.contains("agent_overrides") and not memory.contains(endpoint),"sensitive/session preference persisted")
	panel.probe.pressed.emit()
	check(panel.probe_box.visible,"test inference guards did not require confirmation")
	panel.probe_cancel.pressed.emit()
	check(not panel._probe_busy and not panel.probe_box.visible,"cancel triggered probe")
	panel.probe.pressed.emit()
	panel.probe_confirm.pressed.emit()
	for i in range(250):
		await create_timer(0.02).timeout
		panel.refresh(app._read_ai_status())
		if not panel._probe_busy:break
	check(not panel._probe_busy,"test probe did not finish")
	check(app._read_ai_status().profiles[0].get("reasoning_support")=="confirmed","real fixture reply did not confirm capability")
	check(not app.world.ai_status_json().contains("SYNTHETIC_PRIVATE_CANARY") and not app.world.ai_transcript_json().contains("SYNTHETIC_PRIVATE_CANARY"),"private reasoning exposed")
	check(app.world.snapshot_json()==before,"manual warmup changed world state")
	_finish("WRITE")
func _finish(mode:String)->void:
	for failure in failures:push_error("THINKING_NATIVE_FAIL "+failure)
	if failures.is_empty():print("GENESIS_THINKING_NATIVE_"+mode+"_OK")
	quit(1 if not failures.is_empty() else 0)
