extends SceneTree
## Reproducible native proof. Launch with --path client --script <this file>.
## Point your platform's app data variables at a disposable directory and set
## GENESIS_TYPOGRAPHY_PROFILE to that directory. The probe refuses a live profile.
const Probe = preload("res://fullscreen_typography_smoke.gd")
const Game = preload("res://main.tscn")


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var profile := OS.get_environment("GENESIS_TYPOGRAPHY_PROFILE").replace("\\", "/").simplify_path().trim_suffix("/")
	var user_data := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path().trim_suffix("/")
	if OS.get_name() == "Windows":
		profile = profile.to_lower()
		user_data = user_data.to_lower()
	if profile.is_empty() or not profile.is_absolute_path() or not user_data.begins_with(profile + "/"):
		push_error("Use a disposable user:// root under GENESIS_TYPOGRAPHY_PROFILE.")
		quit(2)
		return
	for filename: String in ["interface-preferences.cfg", "tutorial-preferences.cfg",
		"display-preferences.cfg", "world.sqlite3", "world-auto.sqlite3"]:
		if FileAccess.file_exists("user://" + filename):
			push_error("The native probe requires a fresh, disposable game profile.")
			quit(2)
			return
	root.size = Vector2i(1366, 768)
	var app: Control = Game.instantiate()
	app.hud_preferences_override = "user://typography-probe-%d.cfg" % OS.get_process_id()
	app.tutorial_preferences_override = "user://typography-tutorial-%d.cfg" % OS.get_process_id()
	root.add_child(app)
	if app.world == null:
		push_error("GenesisMap's native library is unavailable.")
		quit(1)
		return
	app.tutorial_panel.hide()
	var issue: String
	if DisplayServer.get_name() == "headless":
		issue = await Probe.exercise(app)
	else:
		issue = await Probe.exercise_native(app)
	if not issue.is_empty():
		push_error("GENESIS_TYPOGRAPHY_TEST_FAIL: " + issue)
	quit(0 if issue.is_empty() else 1)
