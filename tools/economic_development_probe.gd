extends SceneTree
## Real native bridge and the existing bilingual tribe panel. No model calls.
var failures := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _run() -> void:
	var app: Control = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	var world: Object = app.world
	check(world.set_player_mode(2), "God mode")
	check(world.begin_ecology_world(88, 32, 24), "new ecology world")
	var state: Dictionary = JSON.parse_string(world.view_json())
	check(state.economic_development_enabled, "player world enables industry")
	check(state.economic_hazards.disease and state.economic_hazards.famine, "hazards default on")
	check(world.set_economic_hazards(false, true), "God mode can change hazards")
	state = JSON.parse_string(world.view_json())
	check(not state.economic_hazards.disease and state.economic_hazards.famine, "independent settings")
	check(world.set_player_mode(0), "observer mode")
	check(not world.set_economic_hazards(true, false), "observer cannot change hazards")
	check(world.set_player_mode(1), "editor mode")
	check(not world.set_economic_hazards(true, false), "editor cannot change hazards")
	check(world.set_player_mode(2), "restore God mode")
	check(world.begin_tribal_demo(), "legacy fixture opens")
	state = JSON.parse_string(world.view_json())
	check(not state.economic_development_enabled, "legacy scenario still unchanged")
	check(not world.set_economic_hazards(true, false), "legacy world cannot gain hazards")
	check(world.begin_configured_playable_world(1, 0, 31, Vector2i(80, 64), PackedInt32Array([0, 1, 2]), PackedInt32Array([8, 8, 8])), "new civilization configuration")
	state = JSON.parse_string(world.view_json())
	check(state.economic_development_enabled, "wizard civilization enables industry")
	for i in range(12):
		world.advance_ticks(20)
	app._refresh()
	state = JSON.parse_string(world.view_json())
	check(state.tribes.size() == 3, "three existing villages")
	check(state.tribes.any(func(t): return t.industry is Dictionary), "real native industry data")
	check(app.tribes_panel._economic_summary(state.tribes[0]).length() > 0, "existing panel renders economy data")
	if failures == 0:
		print("GENESIS_ECONOMIC_DEVELOPMENT_PASS")
	quit(0 if failures == 0 else 1)
