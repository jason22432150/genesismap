extends SceneTree
## P07-T20: real game UI and native model worker, CI-owned loopback only.
var app: Control
var failures: Array[String] = []
var transcript
const VALID_MODEL := "fixture-transcript-valid"
const INVALID_MODEL := "fixture-transcript-invalid"
const VALID_RESPONSE := '{"action":"civilization","choice":"pact"}'
const INVALID_RESPONSE := '{"action":"fixture_invalid"}'
const WITHHELD := "[withheld: not a valid public game proposal]"
const MARKER := "fixture-reasoning-must-not-leak"

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, reason: String) -> void:
	if not ok: failures.append(reason)

func settle(frames := 8) -> void:
	for i in range(frames): await process_frame

func _finish() -> void:
	for message in failures: push_error("TRANSCRIPT_WINDOW_FAIL: " + message)
	if failures.is_empty(): print("GENESIS_AI_TRANSCRIPT_WINDOW_OK")
	quit(0 if failures.is_empty() else 1)

func pointer_click(button: Control) -> void:
	var ancestor := button.get_parent()
	while ancestor != null:
		if ancestor is ScrollContainer:
			ancestor.ensure_control_visible(button)
			await settle()
		ancestor = ancestor.get_parent()
	var host := button.get_viewport()
	var at := button.get_global_transform_with_canvas() * (button.size * 0.5)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.position = at
	press.global_position = at
	press.pressed = true
	host.push_input(press, true)
	await process_frame
	press = press.duplicate() as InputEventMouseButton
	press.pressed = false
	host.push_input(press, true)
	await settle()

func geometry() -> Array:
	return [app.map_stage.get_global_rect(), app.world_atlas.get_global_rect(), app.world_atlas.center, app.world_atlas.zoom, app.paused, app.mode, app.world.get_instance_id(), app.debug_world_generation]

func native_rows() -> Array:
	var value = JSON.parse_string(app.world.ai_transcript_json())
	return value.get("rows", []) if value is Dictionary else []

func requests() -> int:
	var total := 0
	for profile in app._read_ai_status().get("profiles", []): total += int(profile.get("requests", 0))
	return total

func find_response(model: String, response: String, rows: Array) -> Dictionary:
	for row: Dictionary in rows:
		if str(row.get("model", "")) == model and str(row.get("response", "")) == response:
			return row
	return {}

func relation_status(actor: int, target: int) -> String:
	for pair: Dictionary in app.ui_snapshot.relations:
		if [int(pair.a), int(pair.b)].has(actor) and [int(pair.a), int(pair.b)].has(target):
			return str(pair.status)
	return "neutral"

func select_filter(control: OptionButton, value: String) -> bool:
	for i in range(control.item_count):
		if str(control.get_item_metadata(i)) == value:
			control.select(i)
			control.item_selected.emit(i)
			return true
	return false

func select_record(id: String) -> bool:
	for i in range(transcript._filtered.size()):
		if str(transcript._filtered[i].get("id", "")) == id:
			transcript._list.select(i)
			transcript._list.item_selected.emit(i)
			return true
	return false

func _run() -> void:
	app = load("res://main.tscn").instantiate()
	# This fixture exercises the raw monitor rather than the default dialogue tab.
	app.local_ai_preset = preload("res://local_ai_preset.gd").parse("GENESIS_AI_DIALOGUE_MODE=false\n")
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	var entry = app.find_child("AITranscriptToggle", true, false)
	transcript = app.get("ai_transcript_window")
	if entry == null or transcript == null or not app.world.has_method("ai_transcript_json") or not app.world.has_method("ai_transcript_revision"):
		check(false, "missing explicit native transcript entry and/or native read-only API")
		_finish()
		return
	await _exercise(entry)
	_finish()

func _exercise(entry: Control) -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args.size() > 3 or not args[0].is_valid_int():
		check(false, "expected fixture port and temporary synthetic evidence path")
		return
	var graphical := DisplayServer.get_name() != "headless"
	check(transcript is Window and not transcript.visible, "transcript must be a closed native window by default")
	check(transcript.supported == (graphical and DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS)), "native window capability mismatch")
	if not graphical:
		check(entry.disabled, "headless native entry must be disabled")
		transcript.toggle()
		check(not transcript.visible, "unsupported headless action opened a production window")
	elif not transcript.supported:
		check(false, "graphical test has no native subwindow support")
		return
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_civilization_demo(), "cannot create synthetic civilization with real resident social actions")
	app._after_world_change()
	await settle()
	var url := "http://127.0.0.1:%s/v1/chat/completions" % args[0]
	for profile in [[VALID_MODEL, "transcript-tribe"], [INVALID_MODEL, "transcript-resident"]]:
		check(app.world.set_ai_profile(profile[1], url, profile[0], false).is_empty(), "cannot configure synthetic keyed-off fixture profile")
	var residents: Array = app.ui_snapshot.residents
	if residents.size() < 2:
		check(false, "native fixture lacks two residents")
		return
	var resident_id := int(residents[0].id)
	check(app.world.configure_ai_agent(0, 1, "transcript-tribe", 3600, 1).is_empty(), "cannot assign finite tribe fixture")
	check(app.world.configure_ai_agent(1, resident_id, "transcript-resident", 3600, 1).is_empty(), "cannot assign finite resident fixture")
	check(app.world.configure_ai_agent(1, int(residents[1].id), "local", 3600, 1).is_empty(), "cannot assign offline resident fixture")
	app._refresh()
	await settle()
	var before := geometry()
	var initial_tick := int(app.ui_snapshot.tick)
	var embed_before: bool = root.gui_embed_subwindows
	entry = app.find_child("AITranscriptToggle", true, false)
	if graphical:
		transcript.position = Vector2i(-9000, -8500)
		if not entry.is_visible_in_tree(): await pointer_click(app.find_child("WorkspaceToolsToggle",true,false))
		await pointer_click(entry)
		check(transcript.visible and not transcript.is_embedded() and transcript.get_window_id() != root.get_window_id(), "native entry did not open a distinct secondary OS window")
		check(not transcript.exclusive and not transcript.transient and root.gui_embed_subwindows == embed_before, "transcript unexpectedly modified main window embedding or blocked game")
	else:
		# The actual production toggle remains disabled. Showing the fixture
		# directly tests read-only controls and capture protection in CI.
		transcript.show()
		await settle()
	transcript.refresh()
	check(geometry() == before and int(app.ui_snapshot.tick) == initial_tick and requests() == 0, "opening the monitor changed world, time, camera or scheduled a request")
	# No manual decision trigger: actual native model scheduler on normal ticks.
	var found_valid := {}
	var found_invalid := {}
	var intent_open := {}
	for i in range(120):
		check(app.world.advance_ticks(1) == 1, "native simulation stalled")
		app._refresh()
		transcript.refresh()
		var rows := native_rows()
		found_valid = find_response(VALID_MODEL, VALID_RESPONSE, rows)
		found_invalid = find_response(INVALID_MODEL, WITHHELD, rows)
		if intent_open.is_empty() and not found_valid.is_empty():
			for event: Dictionary in JSON.parse_string(app.world.last_events_json()):
				var kind: Dictionary = event.get("kind", {})
				var action: Dictionary = kind.get("action", {})
				if kind.get("type") == "diplomatic_intent_opened" and action.get("kind") == "pact" and int(action.get("actor", -1)) == 1:
					intent_open = kind
					break
			check(found_valid.get("status") == "diplomacy_proposed", "valid response was not initially recorded as an unsettled intent")
			check(not intent_open.is_empty(), "valid response did not create an exact native diplomatic intent")
			if not intent_open.is_empty():
				check(relation_status(1, int(intent_open.action.target)) == "neutral", "model proposal prematurely changed the relationship")
		if not found_valid.is_empty() and not found_invalid.is_empty(): break
		await create_timer(0.045).timeout
	if found_valid.is_empty() or found_invalid.is_empty():
		check(false, "native transcript failed to retain actual successful response and withheld rejected record")
		return
	check(requests() == 2, "native model scheduler did not issue exactly two finite attempts")
	check(not intent_open.is_empty(), "exact model-origin intent not observed")
	check(found_valid.get("actor_kind") == "tribe" and int(found_valid.get("actor_id", -1)) == 1, "tribe transcript owner differs from actual assignment")
	check(found_invalid.get("actor_kind") == "resident" and int(found_invalid.get("actor_id", -1)) == resident_id, "resident transcript owner differs from actual assignment")
	check(str(found_valid.get("profile")) == "transcript-tribe" and str(found_invalid.get("profile")) == "transcript-resident", "transcript mixed provider aliases")
	check(found_valid.get("status") == "diplomacy_proposed" and found_invalid.get("status") == "rejected", "valid and invalid model outcomes are not distinguishable: %s/%s" % [found_valid.get("status"),found_invalid.get("status")])
	for row: Dictionary in [found_valid, found_invalid]:
		check(not str(row.get("id", "")).is_empty() and not str(row.get("system", "")).is_empty() and not str(row.get("observation", "")).is_empty(), "native requested model lacks actual prompt or observation")
		check(int(row.get("latency_ms", -1)) >= 0 and int(row.get("prompt_tokens", -1)) == 12 and int(row.get("completion_tokens", -1)) == 3, "actual native latency or token usage missing")
	var actual_rows := native_rows()
	var native_projection := JSON.stringify(actual_rows)
	check(not native_projection.contains(url) and not native_projection.contains(MARKER) and not native_projection.contains("fixture_invalid"), "transcript leaked endpoint, malformed content or hidden reasoning")
	var game_projection: String = app.world.snapshot_json() + app.world.ai_status_json()
	check(not game_projection.contains("fixture_invalid") and not game_projection.contains(MARKER) and not game_projection.contains(str(found_valid.system).left(48)), "raw conversation escaped to save or ordinary AI status")
	var evidence := FileAccess.open(args[1], FileAccess.WRITE)
	if evidence == null:
		check(false, "cannot write temporary synthetic wire-projection evidence")
	else:
		evidence.store_string(native_projection)
		evidence.close()
	# Read-only local list and selection must show actual content rather than
	# an invented summary. Filters are client-side, never trigger a request.
	transcript.refresh()
	await settle()
	check(transcript._rows.size() == actual_rows.size() and transcript._list.item_count >= 2, "list omitted retained native records")
	check(select_filter(transcript._scope_filter, "tribe"), "scope filter has no stable tribe entry")
	await settle()
	check(transcript._list.item_count == 1, "tribe scope filter did not isolate the actual tribe attempt: %s" % str(transcript._filtered.map(func(row):return [row.get("actor_kind"),row.get("actor_id"),row.get("status"),row.get("model")])))
	transcript._list.select(0)
	transcript._list.item_selected.emit(0)
	await settle()
	check(transcript._response.text.contains(VALID_RESPONSE) and not transcript._response.text.contains(INVALID_RESPONSE), "selected detail did not show actual valid response")
	check(transcript._observation.text == str(found_valid.observation) and not transcript._system.visible, "actual observation unavailable or system prompt not collapsed by default")
	if graphical: await pointer_click(transcript._system_toggle)
	else:
		transcript._system_toggle.pressed.emit()
		await settle()
	check(transcript._system.visible and transcript._system.text.contains(str(found_valid.system).left(80)), "system disclosure did not reveal the actual bounded prompt")
	if graphical: await pointer_click(transcript._system_toggle)
	else:
		transcript._system_toggle.pressed.emit()
		await settle()
	check(not transcript._system.visible, "system disclosure could not collapse")
	check(select_filter(transcript._scope_filter, "tribe:1"), "specific tribe selector metadata absent")
	await settle()
	check(transcript._list.item_count == 1 and str(transcript._filtered[0].id) == str(found_valid.id), "specific tribe selector mixed actor records")
	check(select_filter(transcript._scope_filter, "resident:" + str(resident_id)), "specific resident selector metadata absent")
	await settle()
	check(transcript._list.item_count >= 1, "specific resident selector omitted actual resident")
	for row: Dictionary in transcript._filtered:
		check(row.get("actor_kind") == "resident" and int(row.get("actor_id", 0)) == resident_id, "specific resident selector mixed actor records")
	check(select_record(str(found_invalid.id)), "specific resident selector did not retain real rejected record")
	await settle()
	check(not transcript._response.text.contains("fixture_invalid"), "specific actor selection exposed malformed output")
	check(select_filter(transcript._scope_filter, "resident"), "scope filter has no stable resident entry")
	await settle()
	var invalid_selected := false
	for i in range(transcript._list.item_count):
		transcript._list.select(i)
		transcript._list.item_selected.emit(i)
		await settle(2)
		if transcript._response.text.contains(WITHHELD) or (str(transcript._selection) == str(found_invalid.id) and not transcript._response.text.contains("fixture_invalid")):
			invalid_selected = true
			break
	check(invalid_selected, "resident scope does not expose withheld invalid result")
	check(select_filter(transcript._scope_filter, "all"), "scope filter has no stable all entry")
	await settle()
	check(transcript._list.item_count >= 2 and requests() == 2, "filter caused network request or lost attempts")
	check(select_filter(transcript._scope_filter, "local"), "scope filter has no stable offline entry")
	await settle()
	check(transcript._list.item_count >= 1, "offline decisions absent from local filter")
	for row: Dictionary in transcript._filtered:
		check(not row.get("source") == "model" and str(row.get("observation", "")).is_empty() and str(row.get("system", "")).is_empty(), "offline rule invented a model prompt")
	check(select_filter(transcript._scope_filter, "all"), "return to all scope failed")
	check(select_filter(transcript._status_filter, "rejected"), "status filter missing real rejected result")
	await settle()
	check(transcript._list.item_count == 1 and str(transcript._filtered[0].id) == str(found_invalid.id), "status filter did not isolate rejected model")
	check(select_filter(transcript._status_filter, ""), "clear status filter failed")
	check(select_filter(transcript._model_filter, "transcript-tribe · " + VALID_MODEL), "fixture model unavailable in model filter")
	await settle()
	check(transcript._list.item_count == 1 and str(transcript._filtered[0].id) == str(found_valid.id), "model filter failed")
	check(select_filter(transcript._model_filter, ""), "clear model filter failed")
	check(select_filter(transcript._order_filter, "oldest"), "oldest order option unavailable")
	await settle()
	var oldest_ids: Array = transcript._filtered.map(func(row): return str(row.id))
	check(select_filter(transcript._order_filter, "newest"), "newest order option unavailable")
	await settle()
	oldest_ids.reverse()
	check(oldest_ids == transcript._filtered.map(func(row): return str(row.id)), "time order did not reverse the real list")
	check(requests() == 2, "filter or sorting added a provider request")
	# Explicit human-only view, no MCP read-back and no screenshot while
	# sensitive transient UI is visible, even through the actual request path.
	var registry = app.debug_mcp.reg
	registry.lookup()
	var exposed_ids: Array = []
	for id in registry.types:
		if str(id).begins_with("AITranscript"): exposed_ids.append(str(id))
	exposed_ids.sort()
	check(exposed_ids == ["AITranscriptClose", "AITranscriptToggle"] and registry.types.get("AITranscriptToggle") == "button" and registry.types.get("AITranscriptClose") == "button", "MCP must expose only safe open/close monitor buttons")
	for forbidden in ["AITranscriptObservation", "AITranscriptSystem", "AITranscriptResponse", "AITranscriptRow0", "AITranscriptScope"]:
		check(not registry.run("get", {"id":forbidden}).ok, "raw native transcript content is MCP-addressable")
	var diagnostic := JSON.stringify(registry.diag({"kind":"ai"}))
	check(not diagnostic.contains("fixture_invalid") and not diagnostic.contains(str(found_valid.system).left(48)) and not diagnostic.contains(MARKER), "MCP diagnostics exposed raw request/response")
	var server = app.debug_mcp
	var old_token: String = server.token
	server.token = "fixture-only-transcript-ui-test-token"
	var capture: Dictionary = server._request({"token":server.token,"tool":"screenshot","arguments":{}})
	server.token = old_token
	check(not capture.ok and str(capture.get("error","")).contains("Protected"), "actual MCP screenshot path not blocked while transcript visible")
	app.settings_center.open("ai", app.active_section)
	await settle()
	check(transcript.gui_disable_input, "settings modal did not isolate transcript input")
	registry.lookup()
	check(not registry.run("invoke", {"id":"AITranscriptClose"}, true).ok, "MCP transcript close bypassed settings modal")
	app.settings_center.close()
	await settle()
	check(not transcript.gui_disable_input, "settings close did not restore transcript input")
	var current_geometry := geometry()
	var before_tick := int(app.ui_snapshot.tick)
	var original_title: String = transcript.title
	app._toggle_language()
	await settle(16)
	transcript.refresh()
	check(transcript.title != original_title and transcript._rows.size() == actual_rows.size(), "language change lost transcript or failed localization")
	app._toggle_language()
	await settle(16)
	check(transcript.title == original_title, "language did not restore localized title")
	if graphical:
		# Actual native viewport at both sizes, both languages, and the saved
		# accessibility font setting (the entire probe has a temporary HOME).
		var initial_large: bool = app.hud_large_text
		app._set_hud_text_size(true)
		await settle(20)
		for language in [true, false]:
			if app.chinese != language: app._toggle_language()
			await settle(20)
			check(select_filter(transcript._scope_filter, "all") or transcript._scope_filter.get_item_metadata(transcript._scope_filter.selected) == "all", "language rebuild lost actor all choice")
			check(select_record(str(found_valid.id)), "language or font change lost selected model record")
			await settle()
			var stable_size: Rect2 = app.map_stage.get_global_rect()
			for dimensions in [Vector2i(1120, 760), Vector2i(630, 500)]:
				transcript.size = dimensions.max(transcript.min_size)
				await settle(20)
				check(transcript._list.size.x > 100 and transcript._list.size.y > 40 and transcript._detail.size.x > 100 and transcript._detail_scroll.size.y > 40, "large text native controls unavailable at " + str(dimensions))
				check(app.map_stage.get_global_rect() == stable_size, "native transcript resize changed map geometry")
				check(transcript._list.item_count == actual_rows.size() and str(transcript._selection) == str(found_valid.id), "native resize lost records or selected ID")
				transcript._detail_scroll.scroll_vertical = 0
				await settle()
				check(transcript._status.is_visible_in_tree() and transcript._detail_scroll.get_global_rect().intersects(transcript._status.get_global_rect()) and transcript._status.text.contains(VALID_MODEL) and transcript._status.text.contains("12") and transcript._status.text.contains("15"), "large-text metadata not readable or omitted actual model/tokens")
				transcript._detail_scroll.ensure_control_visible(transcript._response)
				await settle()
				check(transcript._response.is_visible_in_tree() and transcript._detail_scroll.get_global_rect().intersects(transcript._response.get_global_rect()) and transcript._response.text.contains(VALID_RESPONSE), "large-text selected model response not reachable")
				print("TRANSCRIPT_NATIVE_LAYOUT large=true zh=", language, " size=", transcript.size, " records=", transcript._list.item_count)
		app._set_hud_text_size(initial_large)
		if transcript.title != original_title: app._toggle_language()
		await settle(20)
		if args.size() == 3:
			# Preserve the entire list. Highlight a real accepted decision by
			# stable record ID, not a model filter that hides other attempts.
			select_filter(transcript._scope_filter, "all")
			select_filter(transcript._model_filter, "")
			select_filter(transcript._status_filter, "")
			select_filter(transcript._order_filter, "newest")
			check(select_record(str(found_valid.id)), "screenshot cannot select actual accepted record")
			check(transcript._list.item_count == actual_rows.size(), "screenshot filtered away other retained records")
			transcript._detail_scroll.scroll_vertical = 0
			transcript.size = Vector2i(1120, 760).max(transcript.min_size)
			await settle(20)
			await RenderingServer.frame_post_draw
			var image: Image = transcript.get_texture().get_image()
			check(image != null and not image.is_empty() and image.save_png(args[2]) == OK, "could not capture actual native transcript framebuffer")
		var close_button := app.find_child("AITranscriptClose", true, false) as Control
		if close_button == null:
			check(false, "missing explicit native transcript close control")
			return
		await pointer_click(close_button)
	else:
		transcript.close()
		await settle()
	check(not transcript.visible and geometry() == current_geometry and int(app.ui_snapshot.tick) == before_tick and requests() == 2, "monitor close or language handling altered simulation or geometry")
	check(native_rows().size() == actual_rows.size(), "closing view unexpectedly deleted session records")
	var closed_revision: String = str(app.world.ai_transcript_revision())
	for _cycle in range(3):
		app._poll_ai_status()
		app._refresh()
		await settle()
	check(transcript._rows.is_empty() and transcript._filtered.is_empty() and transcript._models==[""] and transcript._states==[""] and transcript._list.item_count == 0 and transcript._selection.is_empty() and transcript._revision_key.is_empty(), "closed monitor retained or reloaded sensitive secondary UI copy")
	check(transcript._observation.text.is_empty() and transcript._system.text.is_empty() and transcript._response.text.is_empty(), "closed monitor retained raw prompt/response in labels")
	check(str(app.world.ai_transcript_revision()) == closed_revision, "read-only hidden polls changed native transcript revision")
	if graphical:
		transcript.position = Vector2i(-9000, -8500)
		entry = app.find_child("AITranscriptToggle", true, false)
		if not entry.is_visible_in_tree(): await pointer_click(app.find_child("WorkspaceToolsToggle",true,false))
		await pointer_click(entry)
	else:
		transcript.show()
		await settle()
	transcript.refresh()
	await settle()
	check(transcript.visible and transcript._rows.size() == actual_rows.size() and str(app.world.ai_transcript_revision()) == closed_revision, "reopening monitor failed to recover unchanged in-memory native transcript")
	check(select_record(str(found_valid.id)), "reopened monitor missing prior accepted record")
	await settle()
	check(transcript._response.text.contains(VALID_RESPONSE) and requests() == 2, "reopened monitor lost actual result or caused another request")
	transcript.close()
	await settle()
	# Inspect the independent native resolution only after the original privacy,
	# window, filtering and read-only lifecycle checks. Both finite profiles
	# are spent, so enabling public dialogue cannot create another model call.
	if not intent_open.is_empty():
		check(app.world.set_ai_dialogue_mode(true).is_empty(), "cannot expose the public intent history")
		var exact_id := str(int(intent_open.intent_id))
		var target := int(intent_open.action.target)
		var resolved := {}
		for _i in range(32):
			check(app.world.advance_ticks(1) == 1, "native diplomacy fallback stalled the world")
			app._refresh()
			var public_dialogue: Dictionary = JSON.parse_string(app.world.ai_dialogue_json())
			for group: Dictionary in public_dialogue.get("groups", []):
				if group.get("intent_id") == exact_id and group.get("agenda_stage") == "result":
					resolved = group
					break
			if not resolved.is_empty(): break
		check(not resolved.is_empty(), "exact pending intent never reached a genuine terminal result")
		if not resolved.is_empty():
			check(resolved.get("source") == "native" and resolved.get("initiator_source") == "model", "native deliberation falsely attributed to model or lost initiating source")
			check(resolved.get("intent_action") == intent_open.action, "native result changed the original topic or participants")
			var turns: Array = resolved.get("turns", [])
			check(turns.size() >= 4 and turns.all(func(turn): return turn.get("source") == "native"), "result lacked actual multi-turn native discussion")
			check(resolved.get("meeting_state") == "confirmed" and resolved.get("meeting_reason") == "native_confirmed", "stable synthetic pact fixture did not reach its expected native agreement")
			var receipts: Array = resolved.get("events", [])
			if resolved.get("meeting_state") == "confirmed":
				check(receipts.size() == 1, "confirmed pact must have exactly one native receipt")
				if receipts.size() == 1:
					var receipt: Dictionary = receipts[0]
					var native: Dictionary = receipt.get("native_event", {})
					var kind: Dictionary = native.get("kind", {})
					var event: Dictionary = kind.get("event", {})
					check(receipt.get("intent_id") == exact_id and receipt.get("tick") == native.get("tick") and kind.get("type") == "diplomacy" and event.get("type") == "changed" and event.get("origin") == "local_rules" and event.get("action") == intent_open.action and event.get("from") == "neutral" and event.get("to") == "allied", "native receipt was not the exact original pact")
				check(relation_status(1, target) == "allied", "confirmed native pact did not actually become an alliance")
			else:
				check(relation_status(1, target) == "neutral" and resolved.get("meeting_reason") != "native_confirmed", "unconfirmed pact changed the relationship")
			check(find_response(VALID_MODEL, VALID_RESPONSE, native_rows()).get("status") == "diplomacy_proposed", "later native discussion rewrote the model proposal as an executed decision")
		check(requests() == 2, "native fallback issued an additional model request")
	# Replacing a world clears transcript rows (profiles/limited usage may
	# retain their existing independent session semantics).
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_world_sized(271, 12, 12), "cannot replace fixture world")
	app._after_world_change()
	transcript.refresh()
	await settle()
	check(native_rows().is_empty() and transcript._rows.is_empty() and transcript._list.item_count == 0, "new world retained prior-world model conversation")
