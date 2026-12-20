extends SceneTree
## Runtime probe through the real native world and a CI-owned loopback server.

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
	if not world.set_player_mode(2) or not world.begin_world_sized(42, 12, 12):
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
		_fail("no legal fixture camp")
		return
	var inhabitants: Array = JSON.parse_string(world.view_json()).residents
	var resident := int(inhabitants[0].id)
	var truncated := int(inhabitants[1].id)
	for spec: Array in [[1, resident, "resident"], [0, 1, "tribe"], [1, truncated, "truncated"]]:
		var alias: String = "llama-" + spec[2]
		if not world.set_ai_profile_with_options(alias, url, alias, false, false, true).is_empty() \
				or not world.configure_ai_agent(spec[0], spec[1], alias, 3600, 1).is_empty() \
				or not world.trigger_ai_agent(spec[0], spec[1]).is_empty():
			_fail("cannot configure an explicitly opted-in scoped fixture")
			return
	if not world.set_player_mode(0) \
			or world.set_ai_profile_with_options("denied", url, "never", false, false, true).is_empty():
		_fail("observer authorized model compatibility configuration")
		return
	for i in range(100):
		if world.advance_ticks(1) != 1:
			_fail("pending I/O blocked simulation progress")
			return
		var raw: String = world.ai_status_json()
		if raw.contains(url) or raw.contains("fixture-reasoning-must-not-leak") \
				or world.snapshot_json().contains("llama-resident"):
			_fail("sensitive transport or provider data leaked into status or save")
			return
		var status: Dictionary = JSON.parse_string(raw)
		var profiles := {}
		for row: Dictionary in status.profiles:
			profiles[row.id] = row
		var rest := false
		var wait_action := false
		var fallback := false
		for report: Dictionary in status.reports:
			var actor: Dictionary = report.agent
			rest = rest or (actor.kind == "resident" and int(actor.id) == resident and report.outcome == "queued")
			wait_action = wait_action or (actor.kind == "tribe" and int(actor.id) == 1 and report.outcome == "wait")
			fallback = fallback or (actor.kind == "resident" and int(actor.id) == truncated and report.outcome == "fallback")
		if rest and wait_action and fallback:
			for row: Dictionary in profiles.values():
				if not row.llama_cpp_compatibility or row.tailscale_http or int(row.requests) != 1:
					_fail("expected one explicitly configured bounded request per profile")
					return
			if profiles["llama-resident"].last_error_kind != null or profiles["llama-tribe"].last_error_kind != null \
					or profiles["llama-truncated"].last_error_kind != "response_truncated" \
					or int(profiles["llama-truncated"].transport_errors) != 1:
				_fail("successful action and truncated response status were not separated")
				return
			print("GENESIS_LLAMA_CPP_RUNTIME_OK")
			quit(0)
			return
		await create_timer(0.07).timeout
	_fail("mock response did not reach scoped native action and fallback")

func _fail(reason: String) -> void:
	push_error("GENESIS_LLAMA_CPP_RUNTIME_FAIL: " + reason)
	quit(1)
