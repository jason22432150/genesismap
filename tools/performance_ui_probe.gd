extends SceneTree
## Verify the real, human-only settings control without external model calls.
var app: Control
var failures: Array[String] = []
var checks := 0
func _initialize() -> void: _run.call_deferred()
func check(ok: bool, why: String) -> void:
	checks += 1
	if not ok: failures.append(why)
func settle() -> void:
	for i in range(12): await process_frame
func state() -> Dictionary:
	var value: Variant=JSON.parse_string(app.world.ai_status_json())
	return value if value is Dictionary else {}
func _run() -> void:
	root.size=Vector2i(1920,1080)
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://performance-ui-test.cfg"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.OBSERVER)
	app.settings_center.open("ai",app.active_section)
	await settle()
	var picker:=app.find_child("AIPerformancePreset",true,false) as OptionButton
	check(picker!=null,"missing human-only AI performance selector")
	if picker==null:
		_finish()
		return
	check(picker.is_visible_in_tree() and not picker.disabled and picker.item_count==3,"observer without advanced setting cannot choose 3 modes")
	var before: String=app.world.snapshot_json()
	var initial:=state()
	check(initial.get("performance",{}).get("index",-1)==1 and picker.selected==1,"balanced default")
	for index in [0,2,1]:
		var previous:=state()
		picker.select(index)
		picker.item_selected.emit(index)
		await settle()
		var current:=state()
		var perf:Dictionary=current.get("performance",{})
		check(int(perf.get("index",-1))==index,"native preset did not update: "+str(index))
		check(int(perf.get("max_in_flight",-1))==[1,2,4][index],"wrong native cap: "+str(index))
		check(previous.get("profiles")==current.get("profiles") and previous.get("agents")==current.get("agents") and previous.get("reports")==current.get("reports"),"selection modified assignment or triggered model")
		var detail:=app.find_child("AIPerformanceDetails",true,false) as Label
		check(detail!=null and detail.is_visible_in_tree() and detail.text.contains(["1.5","3–8","8–14"][index]) and detail.text.contains(str([1,2,4][index])),"missing recommendation and native cap "+str(index))
	check(app.world.snapshot_json()==before,"selection changed world")
	var cfg:=ConfigFile.new()
	check(cfg.load("user://performance-ui-test.cfg")==OK and cfg.get_value("performance","ai_preset",-1)==1,"preference not saved")
	var feedback:=app.find_child("AIPerformanceFeedback",true,false) as Label
	app.hud_preferences_override="user://nonexistent-performance-dir/performance-ui-test.cfg"
	picker.select(2)
	picker.item_selected.emit(2)
	await settle()
	check(feedback.is_visible_in_tree() and not feedback.text.is_empty() and not app._performance_pref_saved,"saving preference to invalid path did not expose error")
	app.hud_preferences_override="user://performance-ui-test.cfg"
	app._save_hud_preferences()
	app.ai_panel.refresh()
	await settle()
	check(not feedback.is_visible_in_tree() and feedback.text.is_empty(),"stale save error after valid HUD preference save")
	app.tutorial_active=true
	picker.item_selected.emit(0)
	await settle()
	var rejected_text:=feedback.text
	app.tutorial_active=false
	app._save_hud_preferences()
	app.ai_panel.refresh()
	await settle()
	check(not rejected_text.is_empty() and feedback.is_visible_in_tree() and feedback.text==rejected_text,"successful persistence incorrectly cleared rejected-selection error")
	picker.select(1)
	picker.item_selected.emit(1)
	await settle()
	app.ai_panel.period.value=234
	picker.select(2)
	picker.item_selected.emit(2)
	await settle()
	check(int(app.ai_panel.period.value)==234,"mode selection overwrote explicit draft period")
	picker.select(1)
	picker.item_selected.emit(1)
	await settle()
	for page in ["assignment","learning","status","connection"]:
		app.ai_panel.select_workspace_page(page)
		await settle()
		check(picker.is_visible_in_tree(),"selector missing from AI tab "+page)
	app.tutorial_active=true
	app.ai_panel.refresh()
	check(picker.disabled,"tutorial selection not guarded")
	app.tutorial_active=false
	app.ai_panel.refresh()
	check(not picker.disabled,"selector did not recover after tutorial")
	for zh in [true,false]:
		if app.chinese!=zh: app._toggle_language()
		await settle()
		for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
			root.size=dims
			for px in [12,22,32]:
				app._set_hud_font_size(px)
				await settle()
				picker=app.find_child("AIPerformancePreset",true,false) as OptionButton
				var scroll=app.find_child("AIWorkspaceScroll",true,false) as ScrollContainer
				check(picker!=null and picker.is_visible_in_tree() and not picker.disabled and picker.selected==1,"selector unavailable "+str([zh,dims,px]))
				if picker==null: continue
				if scroll.is_ancestor_of(picker): scroll.ensure_control_visible(picker)
				await settle()
				check(root.get_visible_rect().grow(2).encloses(picker.get_global_rect()) and picker.size.x>=100,"selector escapes viewport "+str([zh,dims,px,picker.get_global_rect()]))
				check(scroll.size.y>48,"settings scroll unavailable "+str([zh,dims,px]))
				check(picker.get_item_text(1).contains("平衡" if zh else "Balanced"),"incorrect localization")
	_finish()
func _finish() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://performance-ui-test.cfg"))
	for why in failures: push_error("PERFORMANCE_UI_FAIL "+why)
	print("GENESIS_PERFORMANCE_UI_CHECKS ",checks," FAILURES ",failures.size())
	if failures.is_empty(): print("GENESIS_PERFORMANCE_UI_OK")
	quit(0 if failures.is_empty() else 1)
