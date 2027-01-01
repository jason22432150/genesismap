extends SceneTree
## A real main scene, real native ticks, and controlled, synthetic loopback time.
## Invoked by resident_ai_activity_probe.py; never loads or writes a player save.
const InputProbe = preload("res://continuous_atlas_smoke.gd")
const REST_TILE := Vector2i(28, 28)
const FALLBACK_TILE := Vector2i(33, 30)
const CAMP := Vector2i(21, 21)
const WOOD := Vector2i(20, 21)
const STONE := Vector2i(22, 21)
const RAW := "T25_RAW_NEVER_DISPLAY"
const THINKING := "AI 思考中"
const VALIDATED := "AI：等待執行"
const APPLIED := "AI：休息"
const FALLBACK := "AI：改用遊戲規則"

var app: Control
var world: Object
var scratch: String
var endpoint: String
var capture: String

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [2, 3] or not args[0].is_valid_int() or int(args[0]) <= 0 or int(args[0]) > 65535 \
			or not args[1].is_absolute_path() or not DirAccess.dir_exists_absolute(args[1]):
		_fail("expected one synthetic loopback port and an existing temporary directory")
		return
	if args.size() == 3:
		if DisplayServer.get_name() == "headless" or not args[2].is_absolute_path() \
				or not DirAccess.dir_exists_absolute(args[2]) or not DirAccess.get_files_at(args[2]).is_empty() \
				or not DirAccess.get_directories_at(args[2]).is_empty():
			_fail("capture requires a graphical session and an empty temporary directory")
			return
		capture = args[2]
	scratch = args[1]
	endpoint = "http://127.0.0.1:%d/v1/chat/completions" % int(args[0])
	root.size = Vector2i(1366, 768)
	app = load("res://main.tscn").instantiate()
	app.hud_preferences_override = scratch.path_join("interface.cfg")
	app.display_preferences_override = scratch.path_join("display.cfg")
	app.tutorial_preferences_override = scratch.path_join("tutorial.cfg")
	app.archive_override = scratch.path_join("never-written.sqlite")
	root.add_child(app)
	await _layout()
	var issue := await _exercise()
	if not issue.is_empty():
		_fail(issue)
		return
	print("GENESIS_RESIDENT_AI_ACTIVITY_RUNTIME_OK")
	quit(0)

func _exercise() -> String:
	world = app.world
	if world == null:
		return "native simulation extension was not loaded"
	if not world.has_method("ai_pacing_level") or world.ai_pacing_level() != 0:
		return "idle native world must expose pacing level zero"
	app.tutorial_panel.hide()
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_world_sized(1271, 64, 64) or not world.edit_rect(0, 0, 63, 63, 0, 0, 0).ok \
			or not world.edit_rect(0, 0, 63, 63, 1, 1, 0).ok:
		return "could not prepare an isolated flat map"
	# These independent cells let real fatigue advance without a changing
	# location invalidating the outstanding proposal. No test-only sim state.
	for tile: Vector2i in [REST_TILE, FALLBACK_TILE]:
		for offset: Vector2i in [Vector2i.LEFT, Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN]:
			if not world.edit_brush(tile.x + offset.x, tile.y + offset.y, 0, 0, 3, 0).ok:
				return "could not prepare stable resident positions"
	if not world.deposit_brush(WOOD.x, WOOD.y, 0, 2, 22, 100).ok or not world.deposit_brush(STONE.x, STONE.y, 0, 3, 22, 100).ok:
		return "could not prepare real settlement resources"
	app._after_world_change()
	app._set_mode(app.Mode.GOD)
	if not world.queue_tribe(0, 4, CAMP.x, CAMP.y) \
			or not world.queue_resident_at(3, REST_TILE.x, REST_TILE.y) \
			or not world.queue_resident_at(3, FALLBACK_TILE.x, FALLBACK_TILE.y) or not _advance():
		return "could not create the synthetic tribe and two independent residents"
	if not world.queue_tribe_harvest(1, WOOD.x, WOOD.y, 1, 12) or not world.queue_tribe_harvest(1, STONE.x, STONE.y, 2, 12) or not _advance():
		return "could not fund the tribe's legal settlement action"
	var resting_id := _id_at(REST_TILE)
	var fallback_id := _id_at(FALLBACK_TILE)
	if resting_id <= 0 or fallback_id <= 0 or resting_id == fallback_id:
		return "native fixture residents have no distinct identities"

	# App stays in its real Running state while the probe controls individual
	# native ticks. This never controls the worker thread or reports.
	if not await InputProbe._press(app, "TabResidents") or not await _pick(REST_TILE, resting_id):
		return "the real resident inspector or tile selection could not be opened"
	if not world.configure_ai_agent(1, resting_id, "local", 3600, 4).is_empty() \
			or not world.trigger_ai_agent(1, resting_id).is_empty() or not _advance():
		return "offline resident did not run its native local rules"
	if not await InputProbe._press(app, "RunPause") or app.paused:
		return "could not run the actual main scene"
	app.timeline.stop() # This fixture controls native ticks explicitly, not the actual pacing timer.
	if _agent(1, resting_id).get("thinking", true) or not _badge(resting_id).is_empty() or THINKING in _inspection():
		return "offline local rules showed fabricated AI thinking"

	# Natural Orc fatigue reaches <= 80 around age 50. The production
	# behavior engine processes Rest at the resident's 4-tick cadence.
	for _i in 70:
		var person := _person(resting_id)
		if int(person.get("energy", 100)) <= 80 and (int(app.ui_snapshot.tick) + 2 + resting_id) % 4 == 0:
			break
		if world.advance_ticks(1) != 1:
			return "native time did not run while preparing resident fatigue"
		app.ui_snapshot = JSON.parse_string(world.view_json())
	app._refresh()
	var before := _person(resting_id)
	if int(before.get("energy", 100)) > 80 or (int(app.ui_snapshot.tick) + 2 + resting_id) % 4 != 0:
		return "natural fatigue or rest cadence could not be prepared"
	if not _start(1, resting_id, "activity-rest"):
		return "real scheduler refused the important resident binding"
	app._set_mode(app.Mode.OBSERVER)
	if not _advance() or not await _phase("activity-rest", "received"):
		return "important resident's scoped provider request did not reach the loopback"
	await _layout()
	var thinking := _badge(resting_id)
	if world.ai_pacing_level() != 1:
		return "ordinary live resident request did not produce native pacing level one"
	if not _agent(1, resting_id).get("thinking", false) or thinking.get("text", "") != THINKING \
			or _thinking_ids() != [resting_id] or not _inspection_has(THINKING):
		return "real inflight resident missing thinking badge/details, or thinking spread to other residents"
	if not _safe():
		return "thinking exposed private provider state"
	if not await _capture("01-thinking"):
		return "native thinking frame capture failed"

	# The relay is still holding the response. Pausing the game hides the
	# overhead glyph, and the same active decision can reappear on Run.
	if not await InputProbe._press(app, "RunPause") or not app.paused or not _badge(resting_id).is_empty() \
			or not _agent(1, resting_id).get("thinking", false):
		return "pausing did not hide only the presentation of an active request"
	if not await InputProbe._press(app, "RunPause") or app.paused \
			or _badge(resting_id).get("text", "") != THINKING:
		return "resuming lost an otherwise active resident indication"
	app.timeline.stop()

	# Dispatch legality checks the native tick immediately after dispatch.
	# The queued reply is consumed on a separate Tick, so keep the real
	# worker pending for three more ticks and execute at the next cadence.
	for _phase_tick in 3:
		if not _advance():
			return "native simulation stopped while a real request was held"
	var held_tick := int(app.ui_snapshot.tick)
	if not await _release("activity-rest", 1, resting_id):
		return "held resident completion could not return through the real transport"
	# A physically finished request is not thinking while it waits for the next Tick.
	if world.ai_pacing_level() != 0:
		return "completed worker still slows native pacing before settlement"
	var refresh_deadline := Time.get_ticks_msec() + 1000
	while (THINKING in _inspection() or not _thinking_ids().is_empty()) and Time.get_ticks_msec() < refresh_deadline:
		await create_timer(0.02).timeout
	if THINKING in _inspection() or not _thinking_ids().is_empty() or int(app.ui_snapshot.tick) != held_tick \
			or not _report(1, resting_id, "queued").is_empty():
		return "returned worker kept thinking or queued an action before the next real tick"
	if not _advance():
		return "native simulation did not consume the real resident reply"
	var validated := _report(1, resting_id, "queued")
	if validated.is_empty() or _action(validated) != "rest" or _agent(1, resting_id).get("thinking", true):
		return "resident proposal was not validated as a typed queued Rest"
	var queued_copy := _inspection()
	if not _inspection_has(VALIDATED) or THINKING in queued_copy or _badge(resting_id).get("text", "") != VALIDATED:
		return "validated proposal did not replace the visible thinking state"
	if not await _capture("02-validated"):
		return "native queued frame capture failed"
	var validated_tick := int(app.ui_snapshot.tick)
	if not _advance():
		return "native simulation did not advance the queued Rest"
	var applied := _report(1, resting_id, "executed")
	var after := _person(resting_id)
	if applied.is_empty() or _action(applied) != "rest" or int(applied.tick) <= validated_tick \
			or str(after.get("activity", "")) != "resting" or int(after.get("energy", 0)) <= int(before.energy):
		return "authoritative Rest did not execute and increase the intended resident's energy"
	if validated.has("decision_id") and applied.get("decision_id") != validated.decision_id:
		return "validated and executed phases did not refer to the same decision"
	if not _inspection_has(APPLIED) or _inspection() == queued_copy or THINKING in _inspection() \
			or _badge(resting_id).get("text", "") != APPLIED or not _safe():
		return "inspector did not update for execution or leaked provider data"
	if not await _capture("03-executed"):
		return "native executed frame capture failed"

	app._set_mode(app.Mode.GOD)
	# The malformed-response test also needs a genuine eligible request.
	for _i in 80:
		var person := _person(fallback_id)
		if int(person.get("energy", 100)) <= 80 and int(person.get("hunger", 100)) < 70 and (int(app.ui_snapshot.tick) + 2 + fallback_id) % 4 == 0:
			break
		if not _advance():
			return "native time stopped while preparing fallback fixture"
	var fallback_before := _person(fallback_id)
	if int(fallback_before.get("energy", 100)) > 80 or int(fallback_before.get("hunger", 100)) >= 70 or (int(app.ui_snapshot.tick) + 2 + fallback_id) % 4 != 0:
		return "malformed-response fixture has no genuine available Rest"
	if not await _pick(FALLBACK_TILE, fallback_id) or not _start(1, fallback_id, "activity-rejected"):
		return "could not safely route the invalid proposal fixture"
	app._set_mode(app.Mode.OBSERVER)
	if not _advance() or not await _phase("activity-rejected", "received") or not await _release("activity-rejected", 1, fallback_id) or not _advance():
		return "invalid provider reply did not pass through the actual worker"
	if world.ai_pacing_level() != 0:
		return "rejected reply retained a native pacing reservation"
	var fallback := _report(1, fallback_id, "fallback")
	if fallback.is_empty() or not _report(1, fallback_id, "queued").is_empty() \
			or not _report(1, fallback_id, "executed").is_empty() or _agent(1, fallback_id).get("thinking", true) \
			or not _safe():
		return "malformed reply did not fail closed to local rules"
	if not _inspection_has(FALLBACK) or THINKING in _inspection() or _badge(fallback_id).get("text", "") != FALLBACK:
		return "fallback did not replace thinking with the game-rules status"
	if not await _capture("04-fallback"):
		return "native fallback frame capture failed"

	app._set_mode(app.Mode.GOD)
	app._focus_detail(CAMP)
	if not _start(0, 1, "activity-tribe"):
		return "could not bind the actual tribe agent"
	app._set_mode(app.Mode.OBSERVER)
	if not _advance() or not await _phase("activity-tribe", "received"):
		return "tribe's scoped provider request did not reach loopback"
	if world.ai_pacing_level() not in [1, 2]:
		return "eligible tribe request did not slow native pacing"
	if not _agent(0, 1).get("thinking", false) or not _thinking_ids().is_empty():
		return "a pending tribe decision fabricated thinking for its ordinary members"
	if not await _release("activity-tribe", 0, 1) or not _advance() or _report(0, 1, "wait").is_empty():
		return "real tribe decision did not conclude independently"
	if world.ai_pacing_level() != 0:
		return "settled tribe decision retained native pacing"
	for file: String in DirAccess.get_files_at(scratch):
		if file.ends_with(".sqlite") or file.ends_with(".sqlite3"):
			return "fixture unexpectedly wrote a game save"
	return "" if _safe() else "final public presentation leaked provider data"

func _layout() -> void:
	for _i in 3:
		await process_frame

func _advance() -> bool:
	if world.advance_ticks(1) != 1:
		return false
	app._refresh()
	return true

func _status() -> Dictionary:
	return JSON.parse_string(world.ai_status_json())

func _agent(code: int, id: int) -> Dictionary:
	var role := "tribe" if code == 0 else "resident"
	for row: Dictionary in _status().get("agents", []):
		if row.id.kind == role and int(row.id.id) == id:
			return row
	return {}

func _report(code: int, id: int, outcome: String) -> Dictionary:
	var role := "tribe" if code == 0 else "resident"
	var rows: Array = _status().get("reports", [])
	rows.reverse()
	for row: Dictionary in rows:
		if row.agent.kind == role and int(row.agent.id) == id and row.outcome == outcome:
			return row
	return {}

func _action(report: Dictionary) -> String:
	var value: Variant = report.get("action")
	return str(value.get("kind", "")) if value is Dictionary else ""

func _id_at(tile: Vector2i) -> int:
	for person: Dictionary in app.ui_snapshot.residents:
		if Vector2i(int(person.x), int(person.y)) == tile:
			return int(person.id)
	return 0

func _person(id: int) -> Dictionary:
	for person: Dictionary in app.ui_snapshot.residents:
		if int(person.id) == id:
			return person
	return {}

func _pick(tile: Vector2i, id: int) -> bool:
	app._focus_detail(tile)
	await _layout()
	var atlas: Control = app.world_atlas
	InputProbe._click(app, atlas.get_global_transform_with_canvas() * atlas.screen_at(tile))
	await _layout()
	return app.follow_id == id and int(app._selected_resident().get("id", 0)) == id

func _badge(id: int) -> Dictionary:
	for row: Dictionary in app.world_atlas.resident_ai_badges():
		if int(row.id) == id and row.rect.has_area():
			return row
	return {}

func _thinking_ids() -> Array[int]:
	var ids: Array[int] = []
	for row: Dictionary in app.world_atlas.resident_ai_badges():
		if row.text == THINKING:
			ids.append(int(row.id))
	ids.sort()
	return ids

func _inspection_has(text: String) -> bool:
	var summary: Label = app.selection_card.summary_label
	var lines := summary.text.split("\n")
	# The summary visually clips at four shaped lines. A dedicated status must
	# be prominent before the long, potentially wrapped physiology text.
	var visible_copy := String(lines[0])
	if lines.size() > 1:
		visible_copy += "\n" + lines[1]
	return app.selection_card.is_visible_in_tree() and text in app.resident_details.text and text in visible_copy

func _inspection() -> String:
	return app.resident_details.text + "\n" + app.selection_card.summary_label.text + "\n" + app.selection_card.detail_label.text

func _safe() -> bool:
	var status: String = world.ai_status_json()
	var snapshot: String = world.snapshot_json()
	return RAW not in status and RAW not in snapshot and RAW not in _inspection() \
		and endpoint not in status and "activity-rest" not in snapshot

func _start(code: int, id: int, alias: String) -> bool:
	return world.set_ai_profile_with_options(alias, endpoint, alias, false, false, true).is_empty() \
		and world.configure_ai_agent(code, id, alias, 3600, 4).is_empty() \
		and world.trigger_ai_agent(code, id).is_empty()

func _phase(alias: String, phase: String) -> bool:
	var path := scratch.path_join("%s.%s" % [alias, phase])
	var deadline := Time.get_ticks_msec() + 4200
	while not FileAccess.file_exists(path) and Time.get_ticks_msec() < deadline:
		await create_timer(0.025).timeout
	return FileAccess.file_exists(path)

func _release(alias: String, code: int, id: int) -> bool:
	var gate := FileAccess.open(scratch.path_join(alias + ".release"), FileAccess.WRITE)
	if gate == null:
		return false
	gate.close()
	if not await _phase(alias, "sent"):
		return false
	# Use the native worker completion latch, which is cleared before its
	# channel send, rather than guessing how long the HTTP decode will take.
	var deadline := Time.get_ticks_msec() + 2200
	while _agent(code, id).get("thinking", false) and Time.get_ticks_msec() < deadline:
		await create_timer(0.01).timeout
	if _agent(code, id).get("thinking", false):
		return false
	await create_timer(0.03).timeout
	return true

func _capture(phase: String) -> bool:
	if capture.is_empty():
		return true
	await process_frame
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	return frame != null and not frame.is_empty() and frame.save_png(capture.path_join(phase + ".png")) == OK

func _fail(reason: String) -> void:
	push_error("GENESIS_RESIDENT_AI_ACTIVITY_RUNTIME_FAIL: " + reason)
	quit(1)
