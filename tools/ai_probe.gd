extends SceneTree
## Public Godot entry-to-transport probe. The only endpoint is the CI-owned loopback server.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		_fail("expected loopback port")
		return
	var scene: Control = load("res://main.tscn").instantiate()
	root.add_child(scene)
	var world: Object = scene.get("world")
	var url := "http://127.0.0.1:%s/v1/chat/completions" % args[0]
	if world == null or not world.set_player_mode(2) or not world.begin_world_sized(42, 12, 12):
		_fail("could not create probe world")
		return
	var founded := false
	for x in range(12):
		for y in range(12):
			if world.terrain_code(x, y) != 3 and world.queue_tribe(0, 6, x, y):
				founded = true
				break
		if founded:
			break
	if not founded or world.advance_ticks(1) != 1:
		_fail("no legal food-free test camp")
		return
	if not world.set_ai_profile("probe-1", url, "fixture-model", false).is_empty():
		_fail("loopback profile refused")
		return
	if not world.configure_ai_agent(0, 1, "probe-1", 3600, 1).is_empty() or not world.trigger_ai_agent(0, 1).is_empty():
		_fail("could not schedule bounded test request")
		return
	# With no native action besides wait, the host must skip inference entirely.
	if world.advance_ticks(1) != 1:
		_fail("wait-only native fallback did not advance")
		return
	var empty_status: Dictionary = JSON.parse_string(world.ai_status_json())
	var skipped := false
	for report in empty_status.reports:
		skipped = skipped or report.get("reason") == "no_available_actions"
	var empty_live: Dictionary = JSON.parse_string(world.view_json())
	if not skipped or int(empty_status.profiles[0].requests) != 0 or empty_live.tribes[0].economy.settlement:
		_fail("food-free camp incorrectly dispatched or built settlement")
		return
	# Prepare a genuine legal Settlement choice. The synthetic server deliberately
	# returns Warehouse instead, which is unavailable until a Settlement exists.
	if not world.begin_tribal_demo():
		_fail("funded fixture preparation unavailable")
		return
	if not world.queue_tribe_harvest(1, 5, 7, 1, 12) or not world.queue_tribe_harvest(1, 7, 7, 2, 12) or world.advance_ticks(1) != 1:
		_fail("could not fund legal settlement action")
		return
	if not world.configure_ai_agent(0, 1, "probe-1", 3600, 1).is_empty() or not world.trigger_ai_agent(0, 1).is_empty():
		_fail("could not schedule available native action")
		return
	if not world.set_player_mode(0):
		_fail("could not select observer")
		return
	if world.configure_ai_agent(0, 1, "local", 10, 1).is_empty() or world.trigger_ai_agent(0, 1).is_empty():
		_fail("observer authorized model configuration")
		return
	for attempt in range(60):
		if world.advance_ticks(1) != 1:
			_fail("simulation cannot continue while awaiting a model")
			return
		var status_raw: String = world.ai_status_json()
		var status: Dictionary = JSON.parse_string(status_raw)
		if status_raw.contains(url) or world.snapshot_json().contains("fixture-model"):
			_fail("raw endpoint or profile leaked into public state or archive")
			return
		var rejected := false
		for report in status.reports:
			if report.outcome == "fallback" and report.get("reason") == "action_unavailable":
				rejected = true
		if rejected and int(status.profiles[0].usage_reported) == 1:
			if int(status.profiles[0].requests) != 1 or int(status.profiles[0].total_tokens) != 15 or int(status.profiles[0].transport_errors) != 0:
				_fail("mock provider token/attempt accounting")
				return
			var live: Dictionary = JSON.parse_string(world.view_json())
			if live.tribes[0].economy.warehouse:
				_fail("model built an unavailable warehouse")
				return
			print("GENESIS_AI_TRANSPORT_OK")
			quit(0)
			return
		await create_timer(0.1).timeout
	_fail("mock response did not return")

func _fail(reason: String) -> void:
	push_error("GENESIS_AI_TRANSPORT_FAIL: " + reason)
	quit(1)
