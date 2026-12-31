extends SceneTree
## Real Godot viewport and native view, with isolated synthetic crisis records.
var failures: Array[String] = []
func _initialize() -> void:
	call_deferred("_run")
func check(ok: bool, message: String) -> void:
	if not ok: failures.append(message)
func _run() -> void:
	root.size = Vector2i(1120,720)
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_valley_demo(), "real valley")
	app._after_world_change()
	app._refresh()
	await process_frame
	var view: Dictionary = JSON.parse_string(app.world.view_json())
	check(view.valley_crisis.reason == "no_hungry", "initial native peace")
	var journal = app.valley_journal
	var panel = app.valley_panel
	var visible_summary: String = journal.summary.tooltip_text
	check(visible_summary.contains("危機") or visible_summary.contains("crisis") or visible_summary.contains("Crisis"), "journal crisis reason")
	check(panel.story.text.contains("危機") or panel.story.text.contains("crisis") or panel.story.text.contains("Crisis"), "side crisis reason")
	var fixture_path := OS.get_environment("GENESIS_CRISIS_FIXTURE_PATH")
	if not fixture_path.is_empty():
		check(app.world.read_save(fixture_path, false).is_empty(), "load isolated native synthetic settlement")
		app._after_world_change()
		app._refresh()
		await process_frame
		view = JSON.parse_string(app.world.view_json())
		check(view.valley.crisis_history.size() == 1 and view.valley.crisis_history[0].transferred == 4, "native conserved crisis result")
		check(journal.filtered_rounds.size() == 1, "native season remains one row")
		var row: String = journal._row_buttons[0].text
		check(row.contains("爭糧成功") or row.contains("Raid succeeded"), "actual native history on journal")
		check(panel.story.text.contains("爭糧成功") or panel.story.text.contains("Raid succeeded"), "actual native history summary")
		journal._expand(0)
		check(journal._row_details[0].text.contains("34:4"), "actual before/after resources present")
	# Mixed origins are both visible; aid remains strictly voluntary.
	var display = preload("res://valley_crisis_display.gd")
	var record := {"round":1,"actor":2,"model":true,"outcome":"failed","reason":"available","stock_before":[20,0],"stock_after":[20,0],"transferred":0,"tension_until":3}
	check(display.record(app,record).contains("爭糧失敗") or display.record(app,record).contains("Raid failed"), "failed crisis wording no false transfer")
	var mixed := {"model":false,"gift":0,"crisis":record}
	journal.filter_key = "model"
	check(journal._matches(mixed), "offline donor with model crisis must appear under Model")
	journal.filter_key = "local"
	check(journal._matches(mixed), "offline donor remains under Offline")
	mixed.model = true
	record.model = false
	check(journal._matches(mixed), "model donor with offline crisis must appear under Offline")
	journal.filter_key = "aid"
	check(not journal._matches(mixed), "crisis is not a voluntary gift")
	journal.filter_key = "all"
	var original_language: bool = app.chinese
	for chinese in [true,false]:
		app.chinese = chinese
		record.outcome = "averted"
		record.reason = "no_shortage"
		check(display.record(app,record).contains("危機取消" if chinese else "Raid averted"), "averted language")
		record.outcome = "abstained"
		check(display.record(app,record).contains("不採取" if chinese else "Abstained"), "abstained language")
		var pending: Dictionary = view.duplicate(true)
		pending.valley_crisis = {"round":2,"actor":1,"eligible":true,"reason":"available","hungry":500,"shortfall":12,"maximum_transfer":4,"tension_until":0}
		pending.valley.crisis_mandate = {"round":2,"choice":"raid"}
		var text: String = display.summary(app,pending)
		check(text.contains("未結算" if chinese else "not settled"), "pending wording")
		var before: Rect2 = app.map_stage.get_global_rect()
		journal.refresh_sim(pending,JSON.parse_string(app.world.ai_status_json()))
		for n in range(3): await process_frame
		check(app.map_stage.get_global_rect() == before, "long crisis status must not resize map")
	app.chinese = original_language
	var old: Dictionary = view.duplicate(true)
	old.erase("valley_crisis")
	old.valley.erase("crisis_history")
	old.valley.erase("crisis_mandate")
	check(display.summary(app,old).is_empty(), "legacy missing fields do not invent crisis")
	for failure in failures: push_error("VALLEY_CRISIS_FAIL " + failure)
	if failures.is_empty(): print("GENESIS_VALLEY_CRISIS_UI_OK")
	quit(0 if failures.is_empty() else 1)
