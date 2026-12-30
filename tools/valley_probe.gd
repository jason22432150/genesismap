extends SceneTree
## Runs the actual sidebar and native scheduler against two test-owned HTTP endpoints.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var scene: Control = load("res://main.tscn").instantiate()
	root.add_child(scene)
	scene._set_mode(scene.Mode.GOD)
	scene._set_paused(true)
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		_fail("expected two local ports")
		return
	for i in range(2):
		var alias := ["granary-west", "granary-east"][i] as String
		var url := "http://127.0.0.1:%s/v1/chat/completions" % args[i]
		if not scene.world.set_ai_profile(alias, url, alias, false).is_empty():
			_fail("could not configure mock")
			return
	scene._refresh()
	var panel: Control = scene.valley_panel
	for i in range(2):
		panel.picks[i].select(panel.aliases.find(["granary-west", "granary-east"][i]))
	panel.start.emit_signal("pressed")
	if scene.paused or scene.mode != scene.Mode.OBSERVER or not panel.visible:
		_fail("launch did not enter unattended observer mode")
		return
	scene.timeline.stop() # drive the same UI timer callback at a reproducible rate
	var west := false
	var east := false
	var offline := false
	for i in range(250):
		scene._run_tick()
		var tick := int(scene.ui_snapshot.tick)
		if tick % 60 == 0:
			var result: Dictionary = scene.ui_snapshot.valley.history.back()
			if result.round == 1:
				west = result.model and result.choice == "share" and result.gift > 0
			if result.round == 2:
				east = result.model and result.choice == "keep" and result.gift == 0
			if result.round == 3:
				offline = not result.model
			if result.round >= 3:
				if not (west and east and offline):
					_fail("expected two different model outcomes followed by native fallback: %s" % str(scene.ui_snapshot.valley.history))
					return
				if not panel.story.text.contains("granary-west") or panel.story.text.length() < 100:
					_fail("missing observer field notes")
					return
				var journal = scene.get("valley_journal")
				if journal == null:
					_fail("missing independent native history journal")
					return
				journal.set_filter("model")
				if journal.filtered_rounds != [2,1]:
					_fail("model filter lost validated synthetic provider outcomes")
					return
				journal.set_filter("local")
				if journal.filtered_rounds != [3]:
					_fail("local filter did not distinguish native fallback")
					return
				journal.set_filter("aid")
				var expected_aid: Array[int] = []
				var current_history: Array = scene.ui_snapshot.valley.history
				for q in range(current_history.size()-1,-1,-1):
					if int(current_history[q].gift)>0: expected_aid.append(int(current_history[q].round))
				if journal.filtered_rounds != expected_aid:
					_fail("aid filter did not reflect actual gifts")
					return
				journal.set_filter("all")
				print("GENESIS_VALLEY_TWO_MODEL_OBSERVER_OK")
				quit(0)
				return
		if i % 4 == 0:
			await create_timer(0.025).timeout
	_fail("scenario stalled")

func _fail(reason: String) -> void:
	push_error("GENESIS_VALLEY_FAIL: " + reason)
	quit(1)
