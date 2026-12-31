extends SceneTree
## Real isolated GameWorld, no model inference (do not advance any tick).
var failures: Array[String] = []
func _initialize() -> void:
	call_deferred("_run")
func check(ok: bool, message: String) -> void:
	if not ok: failures.append(message)
func learning(app: Control) -> Dictionary:
	return JSON.parse_string(app.world.ai_status_json()).learning
func _run() -> void:
	root.size = Vector2i(1120, 720)
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_valley_demo(), "start isolated real Two-Valley")
	app._after_world_change()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	var endpoint := "http://127.0.0.1:9/v1/chat/completions"
	check(app.world.set_ai_profile_with_budget_mode("learning-native-fixture", endpoint, "mock-only", false, false, true, true).is_empty(), "profile must be explicitly approved local unlimited")
	check(app.world.set_ai_profile_with_budget_mode("finite-native-fixture", endpoint, "mock-only", false, false, true, false).is_empty(), "finite local fixture")
	check(app.world.configure_ai_agent(0, 1, "learning-native-fixture", 60, 8).is_empty(), "configure donor")
	check(app.world.configure_ai_agent(0, 2, "finite-native-fixture", 60, 8).is_empty(), "configure finite")
	app._refresh()
	var before: String = app.world.snapshot_json()
	var status := learning(app)
	check(status.limit == 12 and status.spent == 0 and status.reserved == 0, "real independent default budget")
	check(not status.agents[0].enabled and status.agents[0].eligible and status.agents[0].can_enable, "native opt in is required")
	check(not status.agents[1].eligible and not status.agents[1].can_enable, "finite model is not eligible")
	check(not app.world.set_ai_learning_enabled(2, true).is_empty(), "finite model refused by Rust")
	var panel = app.ai_panel
	var toggle = panel.find_child("AILearningToggle1", true, false)
	var limit_pick = panel.find_child("AILearningLimit", true, false)
	var apply_limit = panel.find_child("AILearningLimitApply", true, false)
	var rollback = panel.find_child("AILearningRollback1", true, false)
	if toggle == null or limit_pick == null or apply_limit == null or rollback == null:
		push_error("LEARNING_NATIVE_UI_MISSING")
		quit(1)
		return
	panel.refresh()
	check(not toggle.disabled and rollback.disabled, "native eligibility controls")
	toggle.button_pressed = true
	await process_frame
	check(learning(app).agents[0].enabled, "real toggle calls Rust")
	limit_pick.select(1)
	limit_pick.item_selected.emit(1)
	apply_limit.pressed.emit()
	await process_frame
	check(learning(app).limit == 24, "real limit control applied")
	check(not app.world.set_ai_learning_limit(1000).is_empty(), "unapproved cap rejected")
	check(not app.world.rollback_ai_learning(1).is_empty(), "no adopted predecessor cannot rollback")
	toggle.button_pressed = false
	await process_frame
	check(not learning(app).agents[0].enabled, "real native pause")
	app._set_mode(app.Mode.OBSERVER)
	panel.refresh()
	check(toggle.disabled and rollback.disabled and limit_pick.disabled, "observer controls read only")
	check(not app.world.set_ai_learning_enabled(1, true).is_empty(), "Rust observer enable denied")
	check(not app.world.set_ai_learning_limit(48).is_empty(), "Rust observer quota denied")
	check(not app.world.rollback_ai_learning(1).is_empty(), "Rust observer rollback denied")
	check(app.world.snapshot_json() == before, "none of the learning settings modifies native world")
	status = learning(app)
	check(status.spent == 0 and status.reserved == 0 and not status.active_worker, "no network or replay while paused")
	var native: Dictionary = JSON.parse_string(app.world.ai_status_json())
	check(int(native.limited_attempts) == 0, "normal game request budget untouched")
	for failure in failures: push_error("GENESIS_LEARNING_NATIVE_FAIL " + failure)
	if failures.is_empty(): print("GENESIS_LEARNING_NATIVE_UI_OK")
	quit(0 if failures.is_empty() else 1)
