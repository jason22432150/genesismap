extends SceneTree
## Actual main scene, native strategic request, real independent timer and loopback.
var app: Control
var world: Object
var scratch: String

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[0].is_valid_int() or not DirAccess.dir_exists_absolute(args[1]):
		_fail("expected isolated loopback fixture settings")
		return
	scratch = args[1]
	root.size = Vector2i(1366, 768)
	app = load("res://main.tscn").instantiate()
	app.local_ai_preset = {"status": "missing"}
	app.hud_preferences_override = scratch.path_join("interface.cfg")
	app.display_preferences_override = scratch.path_join("display.cfg")
	app.tutorial_preferences_override = scratch.path_join("tutorial.cfg")
	app.archive_override = scratch.path_join("never-written.sqlite")
	root.add_child(app)
	for _i in 3: await process_frame
	world = app.world
	var issue := await _exercise(int(args[0]))
	if not issue.is_empty():
		app._set_paused(true)
		_fail(issue)
		return
	print("GENESIS_PACING_WIRE_OK")
	quit(0)

func _exercise(port: int) -> String:
	if world == null or not world.has_method("ai_pacing_level") or world.ai_pacing_level() != 0:
		return "native idle pacing contract absent"
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	if not world.begin_civilization_demo():
		return "could not prepare genuine civilization world"
	# Use the actual native FoundNation command, not an invented strategy mask.
	if not world.request_nation(1) or world.advance_ticks(1) != 1 or JSON.parse_string(world.snapshot_json()).tribes[0].economy.nation == null:
		return "could not found a real nation for long-clock strategy"
	app._after_world_change()
	app.auto_enabled = false
	if app.speed_index != 6:
		return "new session did not default to adaptive speed"
	var settings: Dictionary = JSON.parse_string(world.ai_thinking_settings_json())
	settings.mode = "fast"
	if not world.set_ai_thinking_settings_json(JSON.stringify(load("res://ai_thinking_preferences.gd").wire(settings))).is_empty():
		return "could not set fixed Fast independently of speed"
	var endpoint := "http://127.0.0.1:%d/v1/chat/completions" % port
	if not world.set_ai_profile_with_options("pacing", endpoint, "pacing-policy", false, false, true).is_empty() or not world.configure_ai_agent(0, 1, "pacing", 3600, 1).is_empty() or not world.trigger_ai_agent(0, 1).is_empty():
		return "strategic fixture assignment refused"
	app._set_paused(false)
	var end := Time.get_ticks_msec() + 4500
	while Time.get_ticks_msec() < end and (not FileAccess.file_exists(scratch.path_join("received")) or world.ai_pacing_level() != 2 or not is_equal_approx(app.timeline.wait_time, 0.4)):
		await create_timer(0.02).timeout
	if not FileAccess.file_exists(scratch.path_join("received")) or world.ai_pacing_level() != 2 or not is_equal_approx(app.timeline.wait_time, 0.4):
		return "important strategy failed to select automatic 0.25x real timer"
	var start_tick := _tick()
	await create_timer(1.25).timeout
	var diff := _tick() - start_tick
	if diff < 2 or diff > 5 or app.paused:
		return "world paused or advanced at incorrect rate while model worked: %d ticks" % diff
	# Manual choice overrides Auto and active model without model reassignment.
	app._set_speed(5)
	if not is_equal_approx(app.timeline.wait_time, 0.2) or world.ai_pacing_level() != 2:
		return "manual 0.5x did not override live adaptive strategy pacing"
	start_tick = _tick()
	await create_timer(0.85).timeout
	if _tick() - start_tick < 2:
		return "manual 0.5x failed to advance actual world"
	app._set_speed(6)
	if not is_equal_approx(app.timeline.wait_time, 0.4):
		return "Auto did not immediately restore important 0.25x"
	var gate := FileAccess.open(scratch.path_join("release"), FileAccess.WRITE)
	if gate == null: return "failed to release real provider"
	gate.close()
	end = Time.get_ticks_msec() + 2200
	while Time.get_ticks_msec() < end and world.ai_pacing_level() != 0:
		await create_timer(0.02).timeout
	if world.ai_pacing_level() != 0 or not is_equal_approx(app.timeline.wait_time, 0.4):
		return "completed worker must exit native classification with hysteresis still active"
	end = Time.get_ticks_msec() + 3400
	while Time.get_ticks_msec() < end and not is_equal_approx(app.timeline.wait_time, 0.1):
		await create_timer(0.02).timeout
	if not is_equal_approx(app.timeline.wait_time, 0.1) or app.paused:
		return "automatic speed did not recover to 1x after completed worker"
	start_tick = _tick()
	await create_timer(0.85).timeout
	if _tick() - start_tick < 4:
		return "world did not recover to ordinary 1x simulation"
	app._set_paused(true)
	start_tick = _tick()
	await create_timer(0.3).timeout
	if _tick() != start_tick:
		return "pacing unexpectedly resumed paused simulation"
	var status: Dictionary = JSON.parse_string(world.ai_status_json())
	var count := 0
	for profile: Dictionary in status.profiles: count += int(profile.requests)
	if count != 1: return "pacing produced extra provider requests"
	return ""

func _tick() -> int:
	return int(JSON.parse_string(world.snapshot_json()).tick)

func _fail(issue: String) -> void:
	push_error("GENESIS_PACING_WIRE_FAIL: " + issue)
	quit(1)
