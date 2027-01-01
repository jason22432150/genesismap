extends SceneTree
## Drives the regular game UI with three independent loopback model profiles.
var scene: Control
var destination := ""
var panel: Control
var captured := {}
func _initialize() -> void:
	call_deferred("_run")

func _shot(filename: String) -> void:
	if destination.is_empty():
		return
	for _frame in range(3):
		await process_frame
	await RenderingServer.frame_post_draw
	var rendered := root.get_texture().get_image()
	if rendered == null or rendered.is_empty() or rendered.save_png(destination.path_join(filename)) != OK:
		_fail("Real frame could not be saved: " + filename)
	else:
		print("CAPTURED ", filename)

func _frame_once(name: String, center: Vector2i, zoom: float, report := false, require_hit := false) -> void:
	if captured.has(name):
		return
	panel.show_tab("battle")
	scene.follow_id = 0
	scene.selected = scene.INVALID
	scene._update_readout()
	scene.world_atlas.fit_world()
	scene.world_atlas.focus_tile(center, true, zoom)
	if require_hit:
		await process_frame
		var diagnostics: Dictionary = scene.world_atlas.resident_layer.render_diagnostics()
		if int(diagnostics.get("battle_hits",0)) < 1 or int(diagnostics.get("battle_bars",0)) < 2:
			return
	captured[name] = true
	if report and not destination.is_empty():
		for _frame in range(3):
			await process_frame
		panel.scroll.ensure_control_visible(panel.battle_story)
	await _shot(name)

func _resident(id: int) -> Dictionary:
	for person: Dictionary in scene.ui_snapshot.residents:
		if int(person.id) == id:
			return person
	return {}

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [3,4]:
		_fail("Three fixture ports required")
		return
	if args.size() == 4:
		destination = args[3]
		if DisplayServer.get_name() == "headless":
			_fail("Graphical screenshots need a real renderer")
			return
	scene = load("res://main.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	scene.tutorial_panel.skip.pressed.emit()
	scene._set_mode(scene.Mode.GOD)
	scene._set_paused(true)
	for i in range(3):
		var alias := "battle-%d" % i
		var model := "battle-model-%d" % i
		if not scene.world.set_ai_profile(alias,"http://127.0.0.1:%s/v1/chat/completions" % args[i],model,false).is_empty():
			_fail("Test model profile was not configured")
			return
	scene._refresh()
	panel = scene.chronicle_panel
	panel.open_setup()
	panel.budget.value = 16
	for i in range(panel.picks.size()):
		var picker: OptionButton = panel.picks[i]
		var model := "battle-model-%d" % int(i / 2.0)
		for j in range(picker.item_count):
			if picker.get_item_text(j).contains(model):
				picker.select(j)
				break
	panel.start.pressed.emit()
	scene.timeline.stop()
	await process_frame
	if scene.paused or scene.mode != scene.Mode.GOD or scene.world.player_mode() != scene.Mode.GOD:
		_fail("World does not run without player input")
		return
	var seen_battles := {}
	var model_choices := {}
	var total_hits := 0
	var battle_tick := 0
	var guard_ids := {}
	var fallback := false
	var recovered := false
	var last_hit := 0
	var hp_changed := false
	var previous_hp := {}
	var opposed_pairs := {}
	var completion_tick := 0
	for i in range(740):
		scene._run_tick()
		completion_tick = int(scene.ui_snapshot.tick)
		var chronicle: Dictionary = scene.ui_snapshot.get("civilization",{})
		if not chronicle.has("battles"):
			_fail("No native battle ledger")
			return
		for r: Dictionary in scene.ui_snapshot.residents:
			if r.get("combat_duty") == "guard":
				guard_ids[int(r.id)] = true
		for report: Dictionary in scene._read_ai_status().get("reports",[]):
			if report.get("outcome") == "fallback" and int(report.get("tick",0)) >= 100:
				fallback = true
		for event: Dictionary in chronicle.history:
			if event.model:
				model_choices[event.action] = true
			if event.action == "peace" and int(event.tick) > battle_tick and battle_tick > 0:
				var pair := "%d:%d" % [mini(int(event.actor),int(event.target)),maxi(int(event.actor),int(event.target))]
				if opposed_pairs.has(pair):
					recovered = true
		for event: Dictionary in chronicle.battles:
			var kind := str(event.kind)
			var key := "%s:%s:%s:%s" % [event.tick,event.actor,event.target,kind]
			if seen_battles.has(key):
				continue
			seen_battles[key] = kind
			if kind == "engaged":
				total_hits += int(event.amount)
				var pair := "%d:%d" % [mini(int(event.actor_tribe),int(event.target_tribe)),maxi(int(event.actor_tribe),int(event.target_tribe))]
				opposed_pairs[pair] = true
				var defender := _resident(int(event.target))
				if previous_hp.has(int(event.target)) and (defender.is_empty() or int(defender.health) < int(previous_hp[int(event.target)])):
					hp_changed = true
				if int(event.amount) > 0:
					last_hit = int(event.tick)
					if battle_tick == 0:
						battle_tick = last_hit
					var actor := _resident(int(event.actor))
					var target := _resident(int(event.target))
					if not actor.is_empty() and not target.is_empty():
						var center := Vector2i(int((float(actor.x)+float(target.x))/2.0),int((float(actor.y)+float(target.y))/2.0))
						await _frame_once("02-real-engagement.png",center,13.0,false,true)
						if captured.has("02-real-engagement.png"):
							await _frame_once("03-battle-report.png",center,13.0,true,true)
			elif kind == "approached" and not captured.has("01-guard-movement.png"):
				var actor := _resident(int(event.actor))
				if not actor.is_empty():
					await _frame_once("01-guard-movement.png",Vector2i(actor.x,actor.y),24.0)
			elif kind == "withdrew":
				var actor := _resident(int(event.actor))
				if not actor.is_empty():
					await _frame_once("04-retreat.png",Vector2i(actor.x,actor.y),16.0)
		if recovered and not captured.has("05-post-battle.png"):
			await _frame_once("05-post-battle.png",Vector2i(30,30),42.0)
		previous_hp.clear()
		for r: Dictionary in scene.ui_snapshot.residents:
			previous_hp[int(r.id)] = int(r.health)
		if i % 2 == 0:
			await create_timer(0.025).timeout
	print("BATTLE REAL ticks=",completion_tick," roles=",guard_ids.size()," verified life decreased=",hp_changed," contact damage=",total_hits," event count=",seen_battles.size()," model_choices=",model_choices," fallback=",fallback," recovery=",recovered)
	if total_hits <= 0 or not hp_changed or guard_ids.size() < 2 or not (model_choices.has("declare_war") or model_choices.has("defend")) or not fallback or completion_tick < 700:
		_fail("Missing verified opposing AI choices, real HP-changing contact, or continued offline operation")
		return
	if not captured.has("01-guard-movement.png") or not captured.has("02-real-engagement.png") or not captured.has("03-battle-report.png"):
		_fail("Missing actual movement and contact plot")
		return
	if not recovered:
		_fail("No witnessed peace after battle")
		return
	print("GENESIS_BATTLE_REAL_MODELS_OK")
	quit(0)
func _fail(reason: String) -> void:
	push_error("GENESIS_BATTLE_FAIL: " + reason)
	quit(1)
