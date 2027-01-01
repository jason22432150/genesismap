extends SceneTree
# Real Godot entry point. Caller owns an isolated temporary local fixture.
var app: Control

func _initialize() -> void:
	call_deferred("_run")

func fail(message: String) -> void:
	push_error("WIZARD_FAIL: "+message)
	quit(1)

func press_key(code: Key, shift := false, command := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = true
	event.shift_pressed = shift
	event.meta_pressed = command and OS.get_name() == "macOS"
	event.ctrl_pressed = command and OS.get_name() != "macOS"
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await process_frame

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
	start.grab_focus()
	await press_key(KEY_ENTER)
	await process_frame
	var w = app.get("ai_world_wizard")
	if w == null or not w.visible or w.step != 0 or app.world.view_json() != before:
		fail("Opening wizard must not change world")
		return
	if root.gui_get_focus_owner() != w.scenario_pick:
		fail("Modal did not move keyboard focus off the main toolbar")
		return
	for cycle in range(10):
		await press_key(KEY_TAB, cycle % 2 == 0)
		var focused := root.gui_get_focus_owner()
		if focused == null or not w.is_ancestor_of(focused) or app.world.view_json() != before:
			fail("Tab escaped modal to underlying world controls")
			return
	w.next.grab_focus()
	await press_key(KEY_ENTER)
	if w.step != 1:
		fail("Scenario flow did not advance")
		return
	w.map_pick.select(0)
	w.map_pick.item_selected.emit(0)
	w.next.pressed.emit()
	w.next.pressed.emit()
	if w.step != 3:
		fail("Map and race pages did not advance to connection")
		return
	var args := OS.get_cmdline_user_args()
	var fixture := "http://127.0.0.1:"+args[0]
	w.requires_key.button_pressed = true
	w.key.grab_focus()
	w.key.insert_text_at_caret("fake-credential-only-for-undo-test")
	w.requires_key.button_pressed = false
	w.requires_key.button_pressed = true
	w.key.grab_focus()
	for _i in range(3):
		await press_key(KEY_Z, false, true)
		if not w.key.text.is_empty():
			fail("Credential draft recovered by keyboard undo")
			return
	for _i in range(3):
		await press_key(KEY_Z, true, true)
		if not w.key.text.is_empty():
			fail("Credential draft recovered by keyboard redo")
			return
	w.requires_key.button_pressed = false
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
	if w.step != 4 or w.role_picks.size() != 2 or not w.next.disabled:
		fail("Each role needs explicit choice")
		return
	w.role_picks[0].select(2)
	w.role_picks[0].item_selected.emit(2)
	w.role_picks[1].select(1)
	w.role_picks[1].item_selected.emit(1)
	w.next.pressed.emit()
	if w.step != 5 or app.world.view_json() != before:
		fail("Summary changed world before final confirmation")
		return
	await press_key(KEY_ESCAPE)
	if w.visible or app.world.view_json() != before or root.gui_get_focus_owner() != start:
		fail("Cancel changed current world")
		return
	# Cancel a live, delayed catalog read. Changing player mode must not
	# leave the probe button disabled or expose abandoned model results.
	start.pressed.emit()
	w.next.pressed.emit()
	w.map_pick.select(0)
	w.map_pick.item_selected.emit(0)
	w.next.pressed.emit()
	w.next.pressed.emit()
	w.address.text = fixture
	w.probe_button.pressed.emit()
	if not w._busy:
		fail("Expected delayed probe")
		return
	await create_timer(0.06).timeout
	await press_key(KEY_ESCAPE)
	app._set_mode(app.Mode.OBSERVER)
	if w._busy or w.probe_button.disabled or w.visible:
		fail("Cancel left probe active")
		return
	await create_timer(0.4).timeout
	start.pressed.emit()
	if w.visible or app.mode!=app.Mode.OBSERVER:
		fail("wizard elevated observer")
		return
	app._set_mode(app.Mode.GOD)
	start.pressed.emit()
	w.next.pressed.emit()
	w.map_pick.select(0)
	w.map_pick.item_selected.emit(0)
	w.next.pressed.emit()
	w.next.pressed.emit()
	w.address.text = fixture
	w.probe_button.pressed.emit()
	if not w._busy:
		fail("Cancelled worker slot was never released")
		return
	await create_timer(0.06).timeout
	app._set_mode(app.Mode.OBSERVER)
	await process_frame
	if w.visible or w._busy or w.probe_button.disabled:
		fail("Mode change left modal or probe active")
		return
	await create_timer(0.4).timeout
	start.pressed.emit()
	if w.visible or app.mode!=app.Mode.OBSERVER:
		fail("wizard elevated observer")
		return
	app._set_mode(app.Mode.GOD)
	start.pressed.emit()
	w.next.pressed.emit()
	w.map_pick.select(0)
	w.map_pick.item_selected.emit(0)
	w.next.pressed.emit()
	w.next.pressed.emit()
	w.address.text = fixture
	w.probe_button.pressed.emit()
	for i in range(200):
		if w.catalog.item_count > 0: break
		await create_timer(0.025).timeout
	if w.catalog.item_count != 2:
		fail("Could not reprobe after authorization loss")
		return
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
	w.map_pick.select(0)
	w.map_pick.item_selected.emit(0)
	w.next.pressed.emit()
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
