extends SceneTree
# Real Godot entry point. Caller owns an isolated temporary local fixture.
var app: Control

func _initialize() -> void:
	call_deferred("_run")

func fail(message: String) -> void:
	push_error("WIZARD_FAIL: "+message)
	quit(1)

func _run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	var start = app.find_child("StartAIWorld", true, false)
	if start == null:
		fail("Missing Start AI World entry point")
		return
	var before = app.world.view_json()
	start.pressed.emit()
	await process_frame
	var w = app.get("ai_world_wizard")
	if w == null or not w.visible or w.step != 0 or app.world.view_json() != before:
		fail("Opening wizard must not change world")
		return
	w.next.pressed.emit()
	if w.step != 1:
		fail("Scenario flow did not advance")
		return
	var args := OS.get_cmdline_user_args()
	var fixture := "http://127.0.0.1:"+args[0]
	w.address.text = "http://192.0.2.1:8080"
	w.probe_button.pressed.emit()
	if w._busy or w.feedback.text.is_empty():
		fail("Untrusted remote HTTP did not fail before networking")
		return
	w.address.text = fixture
	w.probe_button.pressed.emit()
	for i in range(200):
		if w.catalog.item_count > 0: break
		await create_timer(0.025).timeout
	if w.catalog.item_count != 2:
		fail("Failed to discover fake localhost models")
		return
	w.catalog.select(1)
	w.catalog.item_selected.emit(1)
	w.save_button.pressed.emit()
	if not app.valley_panel.aliases.has(w.alias.text):
		fail("Valley models did not refresh before first tick")
		return
	w.next.pressed.emit()
	if w.step != 2 or w.role_picks.size() != 2 or not w.next.disabled:
		fail("Each role needs explicit choice")
		return
	w.role_picks[0].select(2)
	w.role_picks[0].item_selected.emit(2)
	w.role_picks[1].select(1)
	w.role_picks[1].item_selected.emit(1)
	w.next.pressed.emit()
	if w.step != 3 or app.world.view_json() != before:
		fail("Summary changed world before final confirmation")
		return
	w.cancel.pressed.emit()
	if w.visible or app.world.view_json() != before:
		fail("Cancel changed current world")
		return
	start.pressed.emit()
	w.next.pressed.emit()
	w.next.pressed.emit()
	for pick in w.role_picks:
		pick.select(1)
		pick.item_selected.emit(1)
	# Assign discovered model to West only. Stop synchronously after final
	# confirmation, before any 60-tick inference opportunity.
	w.role_picks[0].select(2)
	w.role_picks[0].item_selected.emit(2)
	var expected_alias: String = w.role_ids[0]
	w.next.pressed.emit()
	w.finish.pressed.emit()
	app.timeline.stop()
	if w.visible or app.ui_snapshot.tribes.size() != 2 or not app.ui_snapshot.get("valley") is Dictionary:
		fail("Explicit finish did not start valley scenario")
		return
	var assigned := false
	for agent: Dictionary in app._read_ai_status().get("agents", []):
		if str(agent.get("profile", "")) == expected_alias and bool(agent.get("external", false)):
			assigned = true
	if not assigned:
		fail("Selected external model not bound to actual game agent")
		return
	# Second scenario: all six choices mandatory, no inference before final click.
	start.pressed.emit()
	w.scenario_pick.select(1)
	w.scenario_pick.item_selected.emit(1)
	w.next.pressed.emit()
	w.next.pressed.emit()
	if w.role_picks.size() != 6 or not w.next.disabled:
		fail("Chronicle requires all six role choices")
		return
	var first_pick = w.role_picks[0]
	w.profiles_changed(app._read_ai_status())
	if w.role_picks[0] != first_pick:
		fail("Unchanged model catalog destroyed active dropdown")
		return
	for pick in w.role_picks:
		pick.select(1)
		pick.item_selected.emit(1)
	w.budget.value = 6
	var valley_before = app.world.view_json()
	w.next.pressed.emit()
	if app.world.view_json() != valley_before or not w.summary.text.contains("36"):
		fail("Chronicle summary must show population without replacing valley")
		return
	w.finish.pressed.emit()
	app.timeline.stop()
	if w.visible or app.ui_snapshot.tribes.size() != 3 or app.ui_snapshot.residents.size() != 36:
		fail("Explicit finish did not start Chronicle with 36 residents")
		return
	print("GENESIS_AI_WORLD_WIZARD_OK")
	quit()
