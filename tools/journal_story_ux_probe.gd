extends SceneTree
## Real native retained seasons; optional isolated native crisis settlement.
var failures: Array[String] = []
func _initialize() -> void: call_deferred("_run")
func check(ok: bool, why: String) -> void:
	if not ok: failures.append(why)
func settle() -> void:
	for i in range(6): await process_frame
func _run_models(app: Control, args: PackedStringArray) -> void:
	# The existing loopback fixture chooses share, keep and then fails; native
	# scheduling records those outcomes. No real model or remote endpoint.
	for i in range(2):
		var alias := ["granary-west","granary-east"][i] as String
		check(app.world.set_ai_profile(alias,"http://127.0.0.1:%s/v1/chat/completions"%args[i],alias,false).is_empty(),"loopback profiles")
	app._refresh()
	var panel: Control = app.valley_panel
	for i in range(2): panel.picks[i].select(panel.aliases.find(["granary-west","granary-east"][i]))
	panel.start.emit_signal("pressed")
	app.timeline.stop()
	app.chinese=true
	var pending_seen := false
	for i in range(250):
		app._run_tick()
		var view: Dictionary = app.ui_snapshot
		var journal = app.valley_journal
		var mandates: Array = view.valley.get("mandates",[])
		for mandate in mandates:
			if mandate is Dictionary:
				check(journal.summary.text.contains("已登記／未結算"),"native model pledge shown as settled")
				pending_seen=true
		if int(view.tick)>=180:
			var records: Array=view.valley.history
			check(records.size()>=3 and records[0].model and records[0].gift>0 and records[1].model and records[1].gift==0 and not records[2].model,"native model/fallback records mismatch")
			check(pending_seen,"did not observe true native pending model pledge")
			for chinese in [true,false]:
				app.chinese=chinese
				journal.refresh_sim(view,JSON.parse_string(app.world.ai_status_json()))
				check(journal._row_buttons[0].text.contains("規則" if chinese else "rule"),"native fallback source unclear")
				check(journal._row_buttons[1].text.contains("動機未知" if chinese else "Motive unknown"),"native keep motive invented")
				check(journal._row_buttons[2].text.contains("動機未知" if chinese else "Motive unknown"),"native share motive invented")
				check(journal._row_buttons[2].text.contains("獲糧%d"%int(records[0].gift) if chinese else "+%d food"%int(records[0].gift)),"native model aid impact missing")
			for why in failures: push_error("JOURNAL_STORY_FAIL "+why)
			if failures.is_empty(): print("GENESIS_JOURNAL_NATIVE_MODEL_STORY_OK")
			quit(0 if failures.is_empty() else 1)
			return
		if i%4==0: await create_timer(0.025).timeout
	push_error("JOURNAL_STORY_FAIL native loopback stalled")
	quit(1)

func _run() -> void:
	root.size = Vector2i(1120,720)
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	var args := OS.get_cmdline_user_args()
	if args.size()==2:
		await _run_models(app,args)
		return
	check(app.world.begin_valley_demo(), "native demo")
	app._after_world_change()
	for i in range(12): check(app.world.advance_ticks(60)==60,"native season")
	app._refresh()
	await settle()
	var journal = app.valley_journal
	var view: Dictionary = app.ui_snapshot.duplicate(true)
	var ai: Dictionary = JSON.parse_string(app.world.ai_status_json())
	check(journal.filtered_rounds.size()==12,"native history lost")
	for chinese in [true,false]:
		app.chinese=chinese
		journal.refresh_sim(view,ai)
		await settle()
		check(not journal.summary.text.contains("人 · 糧" if chinese else " · food"),"duplicate stock KPI in journal header")
		check(journal.summary.tooltip_text.contains("人 · 糧" if chinese else "living · food"),"full stock KPI missing from tooltip")
		for i in range(journal.filtered_rounds.size()):
			var r: Dictionary = view.valley.history[view.valley.history.size()-1-i]
			var row: String = journal._row_buttons[i].text
			check(not row.contains("→"),"collapsed record still a stock log")
			check(row.contains("規則" if chinese else "rule"),"offline policy not explained")
			check(journal._row_details[i].text.contains("→") and journal._row_buttons[i].tooltip_text.contains("→"),"stock details lost")
			if int(r.gift)>0:
				check(row.contains("獲糧%d"%int(r.gift) if chinese else "+%d food"%int(r.gift)),"actual gift impact missing")
		var model_view := view.duplicate(true)
		model_view.valley.history[-1].model=true
		journal.refresh_sim(model_view,ai)
		check(journal._row_buttons[0].text.contains("動機未知" if chinese else "Motive unknown"),"unknown model motive falsely inferred")
		var pending := view.duplicate(true)
		var current_round := floori(int(pending.tick)/60.0)+1
		pending.valley_crisis = {"round":current_round,"actor":1,"eligible":true,"reason":"available","hungry":2,"shortfall":12,"maximum_transfer":4,"tension_until":0}
		pending.valley.crisis_mandate={"round":current_round,"choice":"raid"}
		journal.refresh_sim(pending,ai)
		check(journal.summary.text.contains("未結算" if chinese else "not settled"),"pending crisis misrepresented")
		check(journal.filtered_rounds.size()==12,"pending crisis invented settled record")
		journal.refresh_sim(view,ai)
	var fixture := OS.get_environment("GENESIS_CRISIS_FIXTURE_PATH")
	if not fixture.is_empty():
		check(app.world.read_save(fixture,false).is_empty(),"native crisis fixture load")
		app._after_world_change()
		app._refresh()
		await settle()
		for chinese in [true,false]:
			app.chinese=chinese
			journal.refresh_sim(app.ui_snapshot,ai)
			var row: String=journal._row_buttons[0].text
			check(row.contains("爭糧成功" if chinese else "Raid succeeded"),"native settled outcome lost")
			check(row.contains("互信受損" if chinese else "trust strained"),"native trust impact missing")
			check(row.contains("缺糧" if chinese else "Shortage"),"native shortage condition missing")
			check(journal._row_details[0].text.contains("34:4"),"settled native stock missing")
	for why in failures: push_error("JOURNAL_STORY_FAIL "+why)
	if failures.is_empty(): print("GENESIS_JOURNAL_STORY_UX_OK")
	quit(0 if failures.is_empty() else 1)
