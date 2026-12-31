extends SceneTree
const HUD = preload("res://hud_smoke.gd")

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, message: String) -> bool:
	if not ok:
		push_error("CHRONICLE_BATCH_FAIL: " + message)
		quit(1)
	return ok

func values(panel) -> Array:
	var result: Array = []
	for pick in panel.picks:
		result.append(panel.aliases[pick.selected])
	return result

func _run() -> void:
	root.size = Vector2i(1120, 720)
	await process_frame
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	if not check(app.world.set_ai_profile("batch-a", "http://127.0.0.1:17889/v1/chat/completions", "test-a", false).is_empty(), "fixture A profile"): return
	if not check(app.world.set_ai_profile("batch-b", "http://127.0.0.1:17889/v1/chat/completions", "test-b", false).is_empty(), "fixture B profile"): return
	var panel = app.chronicle_panel
	panel.open_setup()
	await process_frame
	var model = app.find_child("ChronicleBatchProfile", true, false)
	var scope = app.find_child("ChronicleBatchScope", true, false)
	var apply_button = app.find_child("ChronicleBatchApply", true, false)
	if not check(model != null and scope != null and apply_button != null, "batch controls missing"): return
	if not check(model.is_visible_in_tree() and scope.item_count == 3 and model.item_count == panel.aliases.size(), "profile options and three scopes"): return
	var a: int = panel.aliases.find("batch-a")
	var b: int = panel.aliases.find("batch-b")
	if not check(a > 0 and b > 0, "actual profile aliases missing"): return
	var before: Dictionary = app.ui_snapshot.duplicate(true)
	var ai_before: Dictionary = app._read_ai_status().duplicate(true)
	model.select(a)
	scope.select(0)
	if not check(await HUD._press(app, "ChronicleBatchApply"), "cannot click apply from the viewport"): return
	if not check(values(panel) == ["batch-a","batch-a","batch-a","batch-a","batch-a","batch-a"], "apply all"): return
	model.select(b)
	scope.select(1)
	apply_button.pressed.emit()
	if not check(values(panel) == ["batch-b","batch-a","batch-b","batch-a","batch-b","batch-a"], "council only"): return
	model.select(0)
	scope.select(2)
	apply_button.pressed.emit()
	if not check(values(panel) == ["batch-b","local","batch-b","local","batch-b","local"], "resident only/offline"): return
	panel.picks[3].select(a)
	if not check(values(panel)[3] == "batch-a", "individual override"): return
	var registry = app.debug_mcp.reg
	registry.lookup()
	if not check(registry.run("set", {"id":"ChronicleBatchProfile","value":a}).ok and registry.run("set", {"id":"ChronicleBatchScope","value":1}).ok, "MCP draft selections"): return
	if not check(registry.run("invoke", {"id":"ChronicleBatchApply"}).ok and values(panel) == ["batch-a","local","batch-a","batch-a","batch-a","local"], "MCP apply only draft"): return
	if not check(app.ui_snapshot == before and app._read_ai_status() == ai_before and app.paused, "batch changed world or native AI settings"): return
	# Profiles are keyed by alias, not index. Exercise rebuild and disappearance.
	var profile_data: Dictionary = app._read_ai_status().duplicate(true)
	profile_data.profiles.reverse()
	panel.refresh_profiles(profile_data)
	if not check(panel.aliases[model.selected] == "batch-a" and values(panel)[0] == "batch-a" and values(panel)[1] == "local", "profile reorder lost alias"): return
	profile_data.profiles = profile_data.profiles.filter(func(p): return p.id != "batch-a")
	panel.refresh_profiles(profile_data)
	if not check(panel.aliases[model.selected] == "local" and values(panel)[0] == "local", "removed profile did not safely reset"): return
	print("GENESIS_CHRONICLE_BATCH_PROFILE_OK")
	quit(0)
