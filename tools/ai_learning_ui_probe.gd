extends SceneTree
## Isolated real UI, synthetic public status only; no network or live game.
var failures: Array[String] = []
func _initialize() -> void:
	call_deferred("_run")
func check(ok: bool, message: String) -> void:
	if not ok: failures.append(message)
func _run() -> void:
	root.size = Vector2i(1120, 720)
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	if not app.chinese: app._toggle_language()
	if not app.world.begin_valley_demo():
		quit(1)
		return
	app._after_world_change()
	app._refresh()
	var panel = app.ai_panel
	var note = panel.find_child("AILearningBudget", true, false)
	var toggle = panel.find_child("AILearningToggle1", true, false)
	var rollback = panel.find_child("AILearningRollback1", true, false)
	var details = panel.find_child("AILearningStatus1", true, false)
	var cap = panel.find_child("AILearningLimit", true, false)
	var apply_cap = panel.find_child("AILearningLimitApply", true, false)
	if note == null or toggle == null or rollback == null or details == null or cap == null or apply_cap == null:
		push_error("LEARNING_UI_FAIL missing self-adaptation status and human controls")
		quit(1)
		return
	var west := {"tribe":1,"profile":"local-test","model":"fixture","eligible":true,"enabled":false,"version":1,"strategy":"balanced","lesson":null,"evidence":0,"state":"disabled","can_rollback":false,"reason":""}
	var east := {"tribe":2,"profile":"paid","model":"fixture","eligible":false,"enabled":false,"version":1,"strategy":"balanced","lesson":null,"evidence":0,"state":"disabled","can_rollback":false,"reason":""}
	var state := {"agents":[],"profiles":[],"reports":[],"learning":{"limit":12,"spent":0,"reserved":0,"active_worker":false,"agents":[west,east]}}
	panel.refresh(state)
	check(not toggle.button_pressed and not toggle.disabled and rollback.disabled,"default off and explicit eligible consent only")
	check(panel.find_child("AILearningToggle2",true,false).disabled,"paid/unsupported agent can enable")
	check(not details.text.contains("穩定"),"untriggered model labeled stable")
	check(cap.selected == 0 and apply_cap.disabled,"initial budget must be native 12 without pending change")
	cap.select(1)
	cap.item_selected.emit(1)
	check(not apply_cap.disabled and note.text.contains("0／12"),"draft budget not separate from actual")
	panel.refresh(state)
	check(cap.selected == 1 and not apply_cap.disabled,"refresh discarded an explicit budget draft")
	west.enabled=true
	west.version=2
	west.strategy="cautious"
	west.lesson={"strategy":"cautious","mechanic":"spoilage","evidence_round":4}
	west.evidence=4
	west.state="promoted"
	west.can_rollback=true
	state.learning.spent=5
	panel.refresh(state)
	check(toggle.button_pressed and not rollback.disabled,"actual status not restored")
	check(not details.text.contains("已完成的隔離重播比較"),"missing comparison invented metrics")
	var old_train := {"living":[20,21],"foodless_hungry":[4,7],"food":[12,9],"food_shortfall":[8,12],"first_gift":1,"first_donor_food":11,"first_reserve_shortfall":0,"balance":1}
	var new_train := {"living":[20,21],"foodless_hungry":[2,3],"food":[16,13],"food_shortfall":[4,8],"first_gift":3,"first_donor_food":15,"first_reserve_shortfall":0,"balance":3}
	var old_holdout := {"living":[20,21],"foodless_hungry":[6,9],"food":[12,9],"food_shortfall":[8,12],"first_gift":2,"first_donor_food":14,"first_reserve_shortfall":0,"balance":1}
	var new_holdout := {"living":[20,21],"foodless_hungry":[3,5],"food":[15,13],"food_shortfall":[5,8],"first_gift":5,"first_donor_food":17,"first_reserve_shortfall":0,"balance":3}
	west.comparison={"train_round":1,"holdout_round":7,"train":[old_train,new_train],"holdout":[old_holdout,new_holdout],"promoted":true}
	panel.refresh(state)
	check(details.text.contains("已完成的隔離重播比較") and details.text.contains("採用候選") and details.text.contains("第 1 輪") and details.text.contains("第 7 輪"),"valid comparison outcome/rounds missing")
	check(details.text.contains("11→15") and details.text.contains("14→17") and details.text.contains("6→3") and details.text.contains("2→5"),"native metrics not displayed accurately")
	west.comparison.promoted=false
	panel.refresh(state)
	check(details.text.contains("保留原策略") and not details.text.contains("採用候選"),"rejected comparison reported as adopted")
	east.comparison=west.comparison.duplicate(true)
	east.state="retained"
	panel.refresh(state)
	check(panel.find_child("AILearningStatus2",true,false).text.contains("9→5"),"east comparison used west hunger metrics")
	west.comparison.holdout[1].erase("first_gift")
	panel.refresh(state)
	check(not details.text.contains("已完成的隔離重播比較"),"incomplete metrics invented a comparison")
	new_holdout.first_gift=5
	west.comparison.promoted=true
	east.erase("comparison")
	east.state="disabled"
	panel.refresh(state)
	check(details.text.contains("v2") and details.text.contains("腐敗") and note.text.contains("5／12"),"typed strategy/lesson/quota missing")
	for i in range(5): await process_frame
	var map_before: Rect2 = app.map_stage.get_global_rect()
	app.valley_journal.refresh_sim(app.ui_snapshot,state)
	for i in range(4): await process_frame
	check(app.map_stage.get_global_rect() == map_before,"learning status changed the usable map layout")
	check(app.valley_journal.summary.text.contains("v2") and app.valley_journal.summary.text.contains("自我適配"),"journal missing verified learning state")
	check(app.valley_journal.summary.text.contains("14→17") and app.valley_journal.summary.text.contains("已完成隔離重播"),"journal missing compact real holdout comparison")
	west.state="budget_exhausted"
	west.enabled=false
	state.learning.spent=12
	state.learning.limit=12
	state.learning.reserved=0
	panel.refresh(state)
	check(details.text.contains("額度") and not details.text.contains("穩定"),"budget exhaustion falsely labeled stable")
	check(toggle.disabled,"exhausted budget allows re-enabling")
	state.learning.limit=24
	state.learning.reserved=5
	panel.refresh(state)
	check(cap.selected == 1 and cap.is_item_disabled(0),"native cap change and reserved budget not honored")
	check(not toggle.disabled and not toggle.button_pressed,"raised limit cannot explicitly resume a budget-exhausted agent or auto-enabled it")
	state.learning.reserved=8
	panel.refresh(state)
	check(toggle.disabled,"remaining four attempts wrongly allowed a five-attempt evaluation")
	state.learning.reserved=5
	panel.refresh(state)
	var generation: int = app.debug_world_generation
	app.debug_world_generation += 1
	check(not panel._learning_can_control(),"stale world generation could authorize previous UI state")
	app.debug_world_generation = generation
	for code in ["consecutive_errors", "no_better_candidate", "version_limit"]:
		west.reason=code
		panel.refresh(state)
		check(details.text.contains("停止") and not details.text.contains("穩定"),"terminal cause concealed or falsely stable: " + code)
	west.reason="version_limit"
	west.can_enable=false
	panel.refresh(state)
	check(toggle.disabled and not rollback.disabled,"native can_enable false or version cap ignored; rollback incorrectly disabled")
	west.reason=""
	west.can_enable=true
	panel.refresh(state)
	check(not toggle.disabled and not toggle.button_pressed,"native can_enable did not allow explicit resume")
	app._set_mode(app.Mode.OBSERVER)
	panel.refresh(state)
	check(toggle.disabled and rollback.disabled,"observer can mutate learning")
	app.debug_mcp.reg.lookup()
	# T40 registers the existing controls explicitly as human-only; discovery
	# must not grant read/write/invoke access. Prove denial at the actual registry
	# boundary rather than relying on absence of an ID.
	for id in ["AILearningLimit","AILearningLimitApply","AILearningToggle1","AILearningRollback1","AILearningToggle2","AILearningRollback2"]:
		check(app.debug_mcp.reg.types.get(id)=="human_only","learning control lacks human-only protection: "+id)
		check(not app.debug_mcp.reg.run("get",{"id":id}).ok,"MCP read learning control: "+id)
		check(not app.debug_mcp.reg.run("set",{"id":id,"value":true}).ok,"MCP changed learning control: "+id)
		check(not app.debug_mcp.reg.run("invoke",{"id":id}).ok,"MCP dispatched learning control: "+id)
	panel.refresh({"agents":[],"profiles":[],"reports":[]})
	check(not panel.find_child("AILearningSection",true,false).visible,"legacy or absent status fabricated learning card")
	for message in failures: push_error("LEARNING_UI_FAIL " + message)
	if failures.is_empty(): print("LEARNING_UI_PASS")
	quit(0 if failures.is_empty() else 1)
