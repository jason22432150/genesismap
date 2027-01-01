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
	# This probe verifies the ordinary action-only transport contract.
	# Actual startup defaults are tested separately in ai_env_startup_probe.
	scene.local_ai_preset = preload("res://local_ai_preset.gd").parse("GENESIS_AI_DIALOGUE_MODE=false\nGENESIS_AI_LEARNING_MODE=false\n")
	root.add_child(scene)
	var world: Object = scene.get("world")
	var url := "http://127.0.0.1:%s/v1/chat/completions" % args[0]
	if not world.set_player_mode(2) or not world.begin_tribal_demo() or not world.set_player_mode(1):
		_fail("could not create probe world")
		return
	# Two isolated Orcs can naturally become eligible for Rest without moving
	# while a real bounded provider decision is pending.
	var tiles := [Vector2i(45, 40), Vector2i(55, 40)]
	if not world.edit_rect(40, 35, 60, 45, 0, 0, 0).ok or not world.edit_rect(40, 35, 60, 45, 1, 1, 0).ok:
		_fail("could not prepare isolated rest terrain")
		return
	for tile: Vector2i in tiles:
		for offset: Vector2i in [Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN]:
			if not world.edit_brush(tile.x + offset.x, tile.y + offset.y, 0, 0, 3, 0).ok:
				_fail("could not isolate native resident")
				return
	if not world.set_player_mode(2):
		_fail("could not authorize fixture setup")
		return
	var thinking: Dictionary = JSON.parse_string(world.ai_thinking_settings_json())
	thinking.mode = "fast"
	for preset: Dictionary in thinking.presets.values():
		for field: String in ["max_tokens", "timeout_ms", "temperature_milli", "history_limit", "reasoning_budget_tokens"]:
			preset[field] = int(preset[field])
	if not world.set_ai_thinking_settings_json(JSON.stringify(thinking)).is_empty():
		_fail("could not select explicit Fast budget")
		return
	for tile: Vector2i in tiles:
		if not world.queue_resident_at(3, tile.x, tile.y):
			_fail("could not create native resident")
			return
	if not world.queue_tribe_harvest(1, 5, 7, 1, 12) or not world.queue_tribe_harvest(1, 7, 7, 2, 12) or world.advance_ticks(1) != 1:
		_fail("could not prepare funded legal tribe action")
		return
	var resident := _id_at(world, tiles[0])
	var truncated := _id_at(world, tiles[1])
	if resident <= 0 or truncated <= 0 or resident == truncated:
		_fail("fixture has no two stable residents")
		return
	# Configure only once the native action is actually eligible. This retains
	# exact three HTTP requests, Rest/Wait/truncated outcomes and observer checks.
	for spec: Array in [[0, 1, "tribe"], [1, resident, "resident"], [1, truncated, "truncated"]]:
		if not world.set_player_mode(2):
			_fail("could not authorize configured fixture")
			return
		if spec[0] == 1 and not _prepare_rest(world, int(spec[1])):
			_fail("native fatigue or cadence unavailable")
			return
		var alias: String = "llama-" + spec[2]
		if not world.set_ai_profile_with_options(alias, url, alias, false, false, true).is_empty() \
				or not world.configure_ai_agent(spec[0], spec[1], alias, 3600, 1).is_empty() \
				or not world.trigger_ai_agent(spec[0], spec[1]).is_empty():
			_fail("cannot configure an explicitly opted-in scoped fixture")
			return
		if not world.set_player_mode(0) or world.set_ai_profile_with_options("denied", url, "never", false, false, true).is_empty():
			_fail("observer authorized model compatibility configuration")
			return
		var finished := false
		for _attempt in range(50):
			if world.advance_ticks(1) != 1:
				_fail("pending I/O blocked simulation progress")
				return
			var now: Dictionary = JSON.parse_string(world.ai_status_json())
			for row: Dictionary in now.profiles:
				if row.id == alias:
					finished = int(row.usage_reported) == 1 or row.last_error_kind == "response_truncated"
			if finished:
				break
			await create_timer(0.04).timeout
		if not finished:
			_fail("native fixture request failed to complete: " + alias)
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

func _id_at(world: Object, tile: Vector2i) -> int:
	for row: Dictionary in JSON.parse_string(world.view_json()).residents:
		if int(row.x) == tile.x and int(row.y) == tile.y:
			return int(row.id)
	return -1

func _prepare_rest(world: Object, id: int) -> bool:
	for _step in range(90):
		var projection: Dictionary = JSON.parse_string(world.view_json())
		for row: Dictionary in projection.residents:
			if int(row.id) == id and int(row.energy) <= 80 and int(row.hunger) < 70 and (int(projection.tick) + 2 + id) % 4 == 0:
				return true
		if world.advance_ticks(1) != 1:
			return false
	return false

func _fail(reason: String) -> void:
	push_error("GENESIS_LLAMA_CPP_RUNTIME_FAIL: " + reason)
	quit(1)
