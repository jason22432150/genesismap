extends SceneTree
var failures: Array[String] = []
func _initialize() -> void:
	call_deferred("run")
func check(ok: bool, why: String) -> void:
	if not ok: failures.append(why)
func run() -> void:
	root.size = Vector2i(1120, 720)
	var app = load("res://main.tscn").instantiate()
	app.hud_preferences_override = "user://default-mode-fixture.cfg"
	app.archive_override = ProjectSettings.globalize_path("user://default-mode-fixture.sqlite3")
	root.add_child(app)
	for i in range(6): await process_frame
	check(app.mode == app.Mode.GOD and app.mode_select.selected == app.Mode.GOD, "default UI mode is not God")
	check(app.paused and int(app.ui_snapshot.tick) == 0, "startup must remain paused")
	check(app._read_ai_status().get("profiles", []).is_empty(), "fresh launch must not create any external profile")
	check(app.world.begin_valley_demo(), "native session did not have God mode authority")
	app._after_world_change()
	app._set_mode(app.Mode.OBSERVER)
	check(app.mode == app.Mode.OBSERVER and not app.world.begin_valley_demo(), "manual observer choice not enforced")
	app._set_mode(app.Mode.EDITOR)
	check(app.mode == app.Mode.EDITOR and app.paused, "manual editor choice not enforced")
	app._set_mode(app.Mode.GOD)
	check(app.mode == app.Mode.GOD and app.paused, "manual God mode choice must not auto-run")
	if not failures.is_empty():
		for failure in failures: push_error(failure)
		quit(1)
		return
	print("GENESIS_DEFAULT_MODE_OK")
	quit(0)
