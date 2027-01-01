extends SceneTree
var failures: Array[String]=[]
func _initialize() -> void: _run.call_deferred()
func check(ok: bool,msg: String) -> void:
	if not ok: failures.append(msg)
func settle() -> void:
	for i in range(12): await process_frame
func _run() -> void:
	root.size=Vector2i(1920,1080)
	var prefs=load("res://ai_thinking_preferences.gd")
	var sample:Dictionary=prefs.defaults()
	check(prefs.normalize(sample)==sample,"default preference round trip")
	var injected:=sample.duplicate(true)
	injected.profile_overrides={"other":"deep"}
	injected.endpoint="secret-not-allowed"
	check(prefs.normalize(injected)==sample,"session and endpoint metadata must not persist")
	var bad:=sample.duplicate(true)
	bad.presets.deep.reasoning_budget_tokens=385
	check(prefs.normalize(bad).is_empty(),"reasoning budget beyond total-final reserve rejected")
	bad=sample.duplicate(true)
	bad.presets.fast.timeout_ms=4999
	check(prefs.normalize(bad).is_empty(),"out of range timeout rejected")
	var app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://thinking-settings-test.cfg"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	if "en" in OS.get_cmdline_user_args() and app.chinese: app._toggle_language()
	await settle()
	app.ai_panel.config_toggle.button_pressed=true
	app.settings_center.open("ai",app.active_section)
	await settle()
	var tab=app.find_child("AIWorkspaceThinking",true,false)
	check(is_instance_valid(tab),"missing separate thinking workspace")
	if is_instance_valid(tab):
		tab.pressed.emit()
		await settle()
		var mode=app.find_child("AIThinkingMode",true,false)
		var preset=app.find_child("AIThinkingPreset",true,false)
		var tokens=app.find_child("AIThinkingTokens",true,false)
		var timeout=app.find_child("AIThinkingTimeout",true,false)
		var temp=app.find_child("AIThinkingTemperature",true,false)
		var history=app.find_child("AIThinkingHistory",true,false)
		var enabled=app.find_child("AIThinkingEnabled",true,false)
		var reasoning=app.find_child("AIThinkingReasoningBudget",true,false)
		check(mode!=null and preset!=null and tokens!=null and timeout!=null and temp!=null and history!=null and enabled!=null and reasoning!=null,"missing bounded settings")
		if mode!=null and tokens!=null:
			check(tokens.min_value==64 and tokens.max_value==512 and timeout.min_value==5 and timeout.max_value==45 and temp.min_value==0 and temp.max_value==0.7 and history.min_value==0 and history.max_value==8,"incorrect field ranges")
			check(mode.item_count==4 and mode.selected==0,"auto default")
			preset.select(2)
			preset.item_selected.emit(2)
			check(tokens.value==512 and timeout.value==45 and is_equal_approx(temp.value,0.1) and history.value==8 and enabled.button_pressed and reasoning.value==256 and reasoning.max_value==384,"deep defaults")
			var scroll=app.find_child("AIWorkspaceScroll",true,false)
			var controls:Array=[mode,preset,tokens,timeout,temp,history,enabled,reasoning]
			for id in ["AIThinkingApply","AIThinkingReset","AIThinkingProfile","AIThinkingProfileMode","AIThinkingProfileApply","AIThinkingActor","AIThinkingActorMode","AIThinkingActorApply","AIThinkingProbe"]:
				var control=app.find_child(id,true,false)
				check(is_instance_valid(control),"missing "+id)
				if is_instance_valid(control):controls.append(control)
			for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
				root.size=dims
				for px in [12,22,32]:
					app._set_hud_font_size(px)
					await settle()
					for field in controls:
						scroll.ensure_control_visible(field)
						await settle()
						check(scroll.get_global_rect().grow(2).encloses(field.get_global_rect()),"thinking control unreachable "+str([dims,px,field.name]))
		var registry=app.debug_mcp.reg
		registry.lookup()
		for id in ["AIWorkspaceThinking","AIThinkingOpen","AIThinkingReasoningBudget","AIThinkingMode","AIThinkingPreset","AIThinkingTokens","AIThinkingTimeout","AIThinkingTemperature","AIThinkingHistory","AIThinkingEnabled","AIThinkingApply","AIThinkingReset","AIThinkingProfile","AIThinkingProfileMode","AIThinkingProfileApply","AIThinkingActor","AIThinkingActorMode","AIThinkingActorApply","AIThinkingProbe","AIThinkingProbeConfirm","AIThinkingProbeCancel"]:
			check(registry.types.get(id)=="human_only" and not registry.run("invoke",{"id":id}).ok,"human-only "+id)
	for failure in failures: push_error("THINKING_SETTINGS_FAIL "+failure)
	if failures.is_empty(): print("GENESIS_THINKING_SETTINGS_OK")
	quit(0 if failures.is_empty() else 1)
