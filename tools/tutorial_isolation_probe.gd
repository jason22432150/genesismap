extends SceneTree
## Exercise the production main scene, not an isolated copy of its save logic.
## The caller supplies a fresh absolute path in a disposable test directory.
func _initialize() -> void:
	call_deferred("_run")


func _exists_on_disk(path: String) -> bool:
	for suffix in ["", "-wal", "-shm", "-journal"]:
		if FileAccess.file_exists(path + suffix):
			return true
	return false


func _snapshot_bytes(path: String, seed: int, size: Vector2i) -> String:
	var native: Object = ClassDB.instantiate("GenesisWorld")
	if native == null or not native.set_player_mode(1) or not native.begin_world_sized(seed, size.x, size.y):
		return ""
	if not native.write_save(path).is_empty():
		return ""
	return native.snapshot_json()


func _open_slot(path: String, previous: bool, expected: String) -> bool:
	var native: Object = ClassDB.instantiate("GenesisWorld")
	return native != null and native.read_save(path, previous).is_empty() and native.snapshot_json() == expected


func _attempt_practice_io(app: Control, practice: Object) -> bool:
	var before: String = practice.snapshot_json()
	# Don't accidentally pass because this test waited fewer than 300 ticks
	# or the normal wall-time autosave delay has not elapsed.
	app.set("auto_enabled", true)
	app.set("auto_last_tick", -10000)
	app.set("auto_last_ms", -100000)
	app.call("_save")
	app.call("_maybe_autosave")
	for previous in [false, true]:
		app.call("_load_save", previous)
		app.call("_load_auto", previous)
	return app.get("world") == practice and practice.snapshot_json() == before and bool(app.get("tutorial_active"))


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].is_absolute_path():
		_fail("expected one fresh absolute scratch database path")
		return
	var manual_path: String = args[0]
	var auto_path := manual_path + ".auto.sqlite3"
	var preferences_path := manual_path + ".tutorial.cfg"
	if _exists_on_disk(manual_path) or _exists_on_disk(auto_path) or FileAccess.file_exists(preferences_path):
		_fail("refusing to touch a nonempty scratch path")
		return
	root.size = Vector2i(1120, 720)
	var app: Control = load("res://main.tscn").instantiate()
	app.set("archive_override", manual_path)
	app.set("tutorial_preferences_override", preferences_path)
	root.add_child(app)
	await process_frame
	if app.call("_save_path") != manual_path or app.call("_auto_path") != auto_path:
		_fail("production routes did not use the scratch archives")
		return
	var live: Object = app.get("world")
	app.call("_set_mode", 1)
	if live == null or not live.begin_world_sized(713, 20, 19) or not live.edit_brush(3, 3, 0, 1, 21, 0).ok:
		_fail("could not create a distinct, unsaved live world with edit history")
		return
	app.call("_after_world_change")
	app.set("selected", Vector2i(3, 3))
	app.set("region", Vector2i(2, 1))
	app.set("auto_last_tick", 64)
	app.set("auto_last_ms", 123456)
	var live_snapshot: String = live.snapshot_json()
	var live_mode: int = app.get("mode")

	if not bool(app.call("_enter_tutorial")):
		_fail("production entry did not start practice for a blank archive")
		return
	var preferences := ConfigFile.new()
	if preferences.load(preferences_path) != OK or not bool(preferences.get_value("tutorial", "seen", false)):
		_fail("tutorial preference was not written to the isolated scratch file")
		return
	var practice: Object = app.get("world")
	if not bool(app.get("tutorial_active")) or practice == null or practice == live or practice.map_size() != Vector2i(16, 16):
		_fail("tutorial must own a separate 16 × 16 native world")
		return
	var view: Dictionary = JSON.parse_string(practice.view_json())
	var food: PackedInt32Array = practice.tile_info(8, 7)
	if view.get("residents", []).is_empty() or view.get("tribes", []).size() != 1 or food.size() != 4 or food[2] != 0 or food[3] != 0:
		_fail("tutorial fixture did not include live residents, one tribe and a blank practice food tile")
		return
	if not practice.edit_brush(8, 7, 0, 4, 1, 40).ok or practice.tile_info(8, 7)[3] != 40:
		_fail("could not mutate the practice world before testing isolation")
		return
	if not _attempt_practice_io(app, practice) or _exists_on_disk(manual_path) or _exists_on_disk(auto_path):
		_fail("practice created or loaded a manual or automatic archive")
		return
	if practice.write_save(manual_path).is_empty() or practice.write_save(auto_path).is_empty() or _exists_on_disk(manual_path) or _exists_on_disk(auto_path):
		_fail("practice native bridge permitted a direct save")
		return
	app.call("_leave_tutorial")
	if bool(app.get("tutorial_active")) or app.get("world") != live or live.snapshot_json() != live_snapshot or int(app.get("mode")) != live_mode:
		_fail("leaving practice did not restore the exact unsaved live world and mode")
		return
	if app.get("selected") != Vector2i(3, 3) or app.get("region") != Vector2i(2, 1) or int(app.get("auto_last_tick")) != 64 or int(app.get("auto_last_ms")) != 123456:
		_fail("live view or automatic-save timing changed in practice")
		return
	if not live.undo_edit().ok or live.tile_info(3, 3)[1] == 21 or not live.redo_edit().ok or live.snapshot_json() != live_snapshot:
		_fail("live editor history did not survive an unsaved tutorial round trip")
		return

	var older_manual := _snapshot_bytes(manual_path, 801, Vector2i(11, 12))
	var current_manual := _snapshot_bytes(manual_path, 802, Vector2i(12, 13))
	var older_auto := _snapshot_bytes(auto_path, 901, Vector2i(13, 14))
	var current_auto := _snapshot_bytes(auto_path, 902, Vector2i(14, 15))
	if older_manual.is_empty() or current_manual.is_empty() or older_auto.is_empty() or current_auto.is_empty():
		_fail("could not seed both generations of both scratch archives")
		return
	var manual_bytes := FileAccess.get_file_as_bytes(manual_path)
	var auto_bytes := FileAccess.get_file_as_bytes(auto_path)
	if manual_bytes.is_empty() or auto_bytes.is_empty():
		_fail("scratch archives have no committed database bytes")
		return
	app.call("_set_mode", 0)
	app.call("_set_paused", false)
	if not bool(app.call("_enter_tutorial")):
		_fail("production entry did not start practice with preexisting archives")
		return
	var practice_again: Object = app.get("world")
	if practice_again == null or practice_again == practice or practice_again == live:
		_fail("reopening tutorial reuses old practice or live world")
		return
	if not _attempt_practice_io(app, practice_again):
		_fail("an archive load replaced the tutorial world")
		return
	for archive in [manual_path, auto_path]:
		for previous in [false, true]:
			if practice_again.read_save(archive, previous).is_empty():
				_fail("practice native bridge permitted a direct load")
				return
	app.call("_leave_tutorial")
	if app.get("world") != live or live.snapshot_json() != live_snapshot or int(app.get("mode")) != 0 or not bool(app.get("paused")):
		_fail("leaving did not restore the original in-memory world in a paused state")
		return
	if FileAccess.get_file_as_bytes(manual_path) != manual_bytes or FileAccess.get_file_as_bytes(auto_path) != auto_bytes:
		_fail("practice modified an existing SQLite file")
		return
	if not _open_slot(manual_path, true, older_manual) or not _open_slot(manual_path, false, current_manual) or not _open_slot(auto_path, true, older_auto) or not _open_slot(auto_path, false, current_auto):
		_fail("one of four store generations was replaced or became unreadable")
		return
	print("GENESIS_TUTORIAL_ISOLATION_OK")
	quit(0)


func _fail(reason: String) -> void:
	push_error("GENESIS_TUTORIAL_ISOLATION_FAIL: " + reason)
	quit(1)
