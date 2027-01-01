extends SceneTree
## Actual native bridge, isolated synthetic provider; no paid model calls.

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1:
		_fail("expected fixture port")
		return
	var scene: Control = load("res://main.tscn").instantiate()
	# This probe verifies the ordinary action-only transport contract.
	# Actual startup defaults are tested separately in ai_env_startup_probe.
	scene.local_ai_preset = preload("res://local_ai_preset.gd").parse("GENESIS_AI_DIALOGUE_MODE=false\nGENESIS_AI_LEARNING_MODE=false\n")
	root.add_child(scene)
	var world: Object = scene.get("world")
	var endpoint := "http://127.0.0.1:%s/v1/chat/completions" % args[0]
	if not world.set_player_mode(2) or not world.begin_civilization_demo():
		_fail("could not create isolated civilization world with genuine social actions")
		return
	var thinking: Dictionary = JSON.parse_string(world.ai_thinking_settings_json())
	thinking.mode = "fast"
	for preset: Dictionary in thinking.presets.values():
		for field: String in ["max_tokens", "timeout_ms", "temperature_milli", "history_limit", "reasoning_budget_tokens"]:
			preset[field] = int(preset[field])
	if not world.set_ai_thinking_settings_json(JSON.stringify(thinking)).is_empty():
		_fail("could not select explicit Fast budget")
		return
	if not world.set_ai_profile_with_budget_mode("unbounded", endpoint, "llama-unlimited", false, false, true, true).is_empty() \
			or not world.set_ai_profile_with_options("bounded", endpoint, "llama-finite", false, false, true).is_empty():
		_fail("local profile setup failed")
		return
	if world.set_ai_profile_with_budget_mode("denied", "https://example.com/v1/chat/completions", "fake", true, false, true, true).is_empty() \
			or world.set_ai_profile_with_budget_mode("denied", endpoint, "fake", true, false, true, true).is_empty() \
			or world.set_ai_profile_with_budget_mode("denied", endpoint, "fake", false, false, false, true).is_empty():
		_fail("unlimited opt-in bypassed native eligibility")
		return
	# Four independent residents exercise the original four physical slots.
	var inhabitants: Array = JSON.parse_string(world.view_json()).residents
	var actors: Array[int] = []
	for i in range(4):
		var id := int(inhabitants[i].id)
		actors.append(id)
		if not world.configure_ai_agent(1, id, "unbounded", 3600, 1).is_empty():
			_fail("unlimited assignment denied")
			return
	var finite_id := int(inhabitants[4].id)
	if not world.configure_ai_agent(1, finite_id, "bounded", 3600, 1).is_empty():
		_fail("finite assignment denied")
		return
	if not world.advance_ticks(1) == 1:
		_fail("simulation not advancing")
		return
	# 26 rounds × four actors = 104 requests, exceeding old global ceiling,
	# original per-profile cap of 40 and every actor's configured finite cap 1.
	for round in range(26):
		var done := false
		for retries in range(40):
			world.advance_ticks(1)
			var status: Dictionary = JSON.parse_string(world.ai_status_json())
			var rows := {}
			for row: Dictionary in status.profiles:
				rows[row.id] = row
			if int(rows.unbounded.requests) > (round+1)*4 or int(status.limited_attempts) > 1:
				_fail("unexpected or charged local requests")
				return
			var ready := true
			for row: Dictionary in status.agents:
				if str(row.profile) == "unbounded":
					if row.paused or not row.unlimited or int(row.limited_attempts) != 0:
						_fail("unlimited agent paused or charged")
						return
					ready = ready and int(row.used_attempts) == round+1 and not row.in_flight
			if ready and int(rows.unbounded.usage_reported) == (round+1)*4 and int(rows.bounded.usage_reported) == 1:
				done = true
				break
			await create_timer(0.025).timeout
		if not done:
			_fail("round was not completed: %d" % round)
			return
		if round < 25:
			await create_timer(0.26).timeout
			for id in actors:
				if not world.trigger_ai_agent(1, id).is_empty():
					_fail("could not request next bounded decision")
					return
		if round == 0:
			await create_timer(0.26).timeout
			world.trigger_ai_agent(1, finite_id)
	# Limited profile remains capped; status includes exact reason and totals.
	world.advance_ticks(1)
	var status: Dictionary = JSON.parse_string(world.ai_status_json())
	var finite := false
	for row: Dictionary in status.agents:
		if str(row.profile) == "bounded":
			finite = bool(row.paused) and str(row.pause_reason) == "agent_budget" and int(row.used_attempts) == 1
	var correct := false
	for row: Dictionary in status.profiles:
		if str(row.id) == "unbounded":
			correct = row.unlimited and row.attempt_limit == null and int(row.requests) == 104 and int(row.limited_attempts) == 0 and int(row.total_tokens) == 1560
	if not finite or not correct or int(status.limited_attempts) != 1 or int(status.attempt_limit) != 100:
		_fail("final usage or pause reason inconsistent")
		return
	if str(world.ai_status_json()).contains(endpoint) or world.snapshot_json().contains("llama-unlimited"):
		_fail("connection metadata leaked")
		return
	print("GENESIS_LOCAL_UNLIMITED_RUNTIME_OK")
	quit(0)

func _fail(message: String) -> void:
	push_error("UNLIMITED_RUNTIME_FAIL " + message)
	quit(1)
