extends RefCounted
## Click the same toolbar mode selector and drawer controls as the player.
## The fixture world, two SQLite stores and tutorial preference are disposable.
const HUD = preload("res://hud_smoke.gd")
const ZH_ROLES := ["觀察者", "地圖編輯", "上帝模式"]
const EN_ROLES := ["Observer", "Map editor", "God mode"]
const DEMOS := [
	["EcologyDemo", "ecology"], ["ResidentialDemo", "residential"],
	["SurvivalDemo", "survival"], ["TribalDemo", "tribal"], ["PlayableDemo", "playable"],
]


static func exercise(app: Control) -> String:
	if app.tutorial_active:
		return "mode fixture needs the ordinary world, not an existing practice"
	var directory := ProjectSettings.globalize_path("user://mode-continuity-%s-%s" % [
		OS.get_process_id(), Time.get_ticks_usec(),
	])
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return "could not create a disposable mode fixture folder"
	var old := {
		"world": app.world, "mode": app.mode, "paused": app.paused,
		"archive": app.archive_override, "tutorial_prefs": app.tutorial_preferences_override,
		"section": app.active_section, "tab": app.active_more, "tribe_tab": app.active_tribe,
		"welcome": app.tutorial_panel.visible, "full_map": app.full_map,
		"region": app.region, "selection": app.selection, "selected": app.selected,
		"follow": app.follow_id, "message": app.message, "title": app.world_title_code,
		"auto_enabled": app.auto_enabled, "interval": app.auto_interval_ticks, "min_ms": app.auto_min_ms,
		"auto_ms": app.auto_last_ms, "auto_tick": app.auto_last_tick, "auto_notice": app.auto_notice,
		"seed": app.seed_input.text, "width": app.width_input.value, "height": app.height_input.value,
	}
	app._set_paused(true)
	app.tutorial_panel.hide()
	app.archive_override = directory.path_join("manual.sqlite3")
	app.tutorial_preferences_override = directory.path_join("tutorial.cfg")
	app.auto_enabled = false

	var detached: Object = ClassDB.instantiate("GenesisWorld")
	var issue := "could not create an isolated native mode fixture"
	if detached != null and detached.set_player_mode(app.Mode.EDITOR) \
			and detached.begin_world_sized(12017, 36, 32) and detached.set_player_mode(app.mode):
		app.world = detached
		app._after_world_change()
		issue = await _exercise_world(app)
	if app.tutorial_active:
		app._leave_tutorial()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app.world = old.world
	app.archive_override = old.archive
	app.tutorial_preferences_override = old.tutorial_prefs
	# This is cleanup, not the mode transition being tested.
	app._set_mode(old.mode)
	app._after_world_change()
	app.full_map = old.full_map
	app.region = old.region
	app.selection = old.selection
	app.selected = old.selected
	app.follow_id = old.follow
	app.message = old.message
	app.world_title_code = old.title
	app.auto_enabled = old.auto_enabled
	app.auto_interval_ticks = old.interval
	app.auto_min_ms = old.min_ms
	app.auto_last_ms = old.auto_ms
	app.auto_last_tick = old.auto_tick
	app.auto_notice = old.auto_notice
	app.seed_input.text = old.seed
	app.width_input.value = old.width
	app.height_input.value = old.height
	app._show_more_tab(old.tab)
	app._show_tribe_tab(old.tribe_tab)
	app._show_hud_section(old.section)
	if old.welcome:
		app._open_tutorial()
	app._sync_map_presentation()
	app._sync_autosave_note()
	app._refresh()
	app._set_paused(old.paused)
	for file: String in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	await _settle(app)
	if issue.is_empty():
		print("GENESIS_MODE_CONTINUITY_UI_OK")
	return issue


static func _settle(app: Control) -> void:
	for i in 3:
		await app.get_tree().process_frame


static func _role(app: Control, wanted: int) -> bool:
	var picker: OptionButton = app.mode_select
	var names := ZH_ROLES if app.chinese else EN_ROLES
	return picker.is_visible_in_tree() and app.mode == wanted and picker.selected == wanted \
		and picker.text == names[wanted]


static func _choose(app: Control, wanted: int) -> bool:
	var picker: OptionButton = app.mode_select
	if picker.disabled:
		return false
	if _role(app, wanted):
		return true
	if not await HUD._press(app, "Mode"):
		return false
	var popup := picker.get_popup()
	if not popup.visible:
		return false
	if DisplayServer.get_name() == "headless":
		# The dummy display can open a real PopupMenu but not direct keyboard
		# events to it. Use OptionButton's acceptance signal, not app._set_mode.
		popup.hide()
		picker.select(wanted)
		picker.item_selected.emit(wanted)
	else:
		popup.grab_focus()
		popup.set_focused_item(wanted)
		for pressed: bool in [true, false]:
			var key := InputEventKey.new()
			key.keycode = KEY_ENTER
			key.physical_keycode = KEY_ENTER
			key.pressed = pressed
			Input.parse_input_event(key)
			await app.get_tree().process_frame
	await _settle(app)
	return not popup.visible and _role(app, wanted)


static func _more(app: Control, tab: String) -> bool:
	if app.active_section != "more" and not await HUD._press(app, "TabMore"):
		return false
	if app.active_section != "more":
		return false
	var tab_id := "More" + tab.capitalize()
	return await HUD._press(app, tab_id) and app.active_more == tab


static func _tick(app: Control) -> int:
	return int(app.ui_snapshot.get("tick", -1))


static func _paused(app: Control) -> bool:
	return app.paused and app.timeline.is_stopped()


static func _exercise_world(app: Control) -> String:
	if app.active_section != "settings" and not await HUD._press(app, "Settings"):
		return "could not open Settings alongside the fixed Mode selector"
	if not await _choose(app, app.Mode.GOD):
		return "could not choose God mode from the toolbar popup"
	if not await _more(app, "world"):
		return "could not reach More → World"
	app.seed_input.text = "48623"
	app.width_input.value = 40
	app.height_input.value = 32
	if not await HUD._press(app, "Generate") or app.world.map_size() != Vector2i(40, 32) \
			or str(app.ui_snapshot.seed) != "48623" or not _role(app, app.Mode.GOD) or not _paused(app):
		return "Generate changed or desynchronized God mode, map, or paused state"
	if FileAccess.file_exists(app._save_path()) or FileAccess.file_exists(app._auto_path()):
		return "new world unexpectedly wrote a save"
	var archives_issue := await _exercise_archives(app)
	if not archives_issue.is_empty():
		return archives_issue
	var manual_path: String = app._save_path()
	var automatic_path: String = app._auto_path()
	var manual_bytes := FileAccess.get_file_as_bytes(manual_path)
	var automatic_bytes := FileAccess.get_file_as_bytes(automatic_path)
	for entry: Array in DEMOS:
		var button: String = entry[0]
		var fixture: String = entry[1]
		if not await _more(app, "world") or not await HUD._press(app, button) \
				or app.world_title_code != fixture:
			return "%s button did not load the expected demo" % button
		if not _role(app, app.Mode.GOD):
			return "%s switched toolbar mode to %s; expected the selected God mode" % [button, app.mode_select.text]
		if not _paused(app) or app.run_button.disabled or not app.world.queue_resident(0):
			return "%s retained text but lost actual God placement or run capability" % button

	if not await _choose(app, app.Mode.EDITOR) or not _paused(app):
		return "choosing Editor failed to pause the demo"
	if not await _more(app, "world") or not await HUD._press(app, "PlayableDemo") \
			or app.world_title_code != "playable":
		return "Editor could not open the playable sandbox"
	if not _role(app, app.Mode.EDITOR) or not _paused(app) or not app.run_button.disabled \
			or not app.step_button.disabled or app.world.queue_resident(0) \
			or not bool(app.world.edit_brush(2, 2, 0, 0, 0, 0).ok):
		return "playable sandbox escalated selected Editor, lost native edit, or began running"

	if not await _choose(app, app.Mode.OBSERVER) or not await _more(app, "world"):
		return "could not return to Observer and open world controls"
	for name: String in ["Generate", "EcologyDemo", "ResidentialDemo", "SurvivalDemo", "TribalDemo", "PlayableDemo"]:
		var action := app.find_child(name, true, false) as Button
		if action == null or not action.disabled or await HUD._press(app, name):
			return "Observer unexpectedly gained %s" % name
	if not await _more(app, "save") or not await HUD._press(app, "Load") or not _role(app, app.Mode.OBSERVER):
		return "loading a God-authored save promoted a selected Observer"
	var before := str(app.world.snapshot_json())
	if app.world.queue_resident(0) or app.world.begin_world_sized(4822, 16, 16) \
			or bool(app.world.edit_brush(2, 2, 0, 0, 0, 0).ok) or str(app.world.snapshot_json()) != before:
		return "native Observer mutated the restored world"

	var tutorial_issue := await _exercise_tutorial(app)
	if not tutorial_issue.is_empty():
		return tutorial_issue
	if FileAccess.get_file_as_bytes(manual_path) != manual_bytes \
			or FileAccess.get_file_as_bytes(automatic_path) != automatic_bytes:
		return "demo, Observer or practice rewrote an existing save"
	return ""


static func _exercise_archives(app: Control) -> String:
	if not await _more(app, "save") or not await HUD._press(app, "Save"):
		return "could not save manual generation 1 from its button"
	var manual_path: String = app._save_path()
	var auto_path: String = app._auto_path()
	var manual_one := str(app.world.snapshot_json())
	var manual_bytes := FileAccess.get_file_as_bytes(manual_path)
	if manual_bytes.is_empty():
		return "manual generation 1 did not write a SQLite file"

	app.auto_enabled = true
	app.auto_interval_ticks = 1
	app.auto_min_ms = 0
	app._reset_autosave_clock()
	var first_tick := _tick(app)
	if not await HUD._press(app, "Step") or _tick(app) != first_tick + 1 \
			or not FileAccess.file_exists(auto_path) or not _role(app, app.Mode.GOD):
		return "first Step did not advance and write autosave while keeping God"
	var auto_one := str(app.world.snapshot_json())
	var auto_bytes := FileAccess.get_file_as_bytes(auto_path)
	if auto_bytes.is_empty() or FileAccess.get_file_as_bytes(manual_path) != manual_bytes:
		return "first autosave did not stay separate from manual generation 1"
	if not await HUD._press(app, "Step") or _tick(app) != first_tick + 2 \
			or FileAccess.get_file_as_bytes(auto_path) == auto_bytes:
		return "second Step did not rotate the automatic store"
	var auto_two := str(app.world.snapshot_json())
	app.auto_enabled = false
	if not await _more(app,"save") or not await HUD._press(app, "Save") or FileAccess.get_file_as_bytes(manual_path) == manual_bytes:
		return "manual generation 2 was not written"
	var manual_two := str(app.world.snapshot_json())
	manual_bytes = FileAccess.get_file_as_bytes(manual_path)
	auto_bytes = FileAccess.get_file_as_bytes(auto_path)

	if not await HUD._press(app, "RunPause") or app.paused or app.timeline.is_stopped() \
			or not app.time_status_label.text.contains(app._tr("執行中", "Running")):
		return "God Run did not start time or update the fixed status header"
	var deadline := Time.get_ticks_msec() + 1800
	while _tick(app) <= first_tick + 2 and Time.get_ticks_msec() < deadline:
		await app.get_tree().process_frame
	if _tick(app) <= first_tick + 2 or not await HUD._press(app, "RunPause") \
			or not _paused(app) or not _role(app, app.Mode.GOD) \
			or not app.time_status_label.text.contains(app._tr("暫停中", "Paused")):
		return "running and pausing switched role or failed to advance"
	for entry: Array in [
		["Previous", manual_one], ["Load", manual_two],
		["AutoPrevious", auto_one], ["AutoLoad", auto_two],
	]:
		var button: String = entry[0]
		if not await _more(app,"save") or not await HUD._press(app, button) or str(app.world.snapshot_json()) != entry[1] \
				or not _role(app, app.Mode.GOD) or not _paused(app):
			return "%s did not restore its exact generation while keeping God and paused" % button
	if FileAccess.get_file_as_bytes(manual_path) != manual_bytes \
			or FileAccess.get_file_as_bytes(auto_path) != auto_bytes:
		return "a read rewrote either registered save"
	return ""


static func _exercise_tutorial(app: Control) -> String:
	if not await _choose(app, app.Mode.GOD) or not await _more(app, "help"):
		return "could not prepare God → practice"
	var old_world: Object = app.world
	var old_snapshot := str(old_world.snapshot_json())
	var old_manual: String = app._save_path()
	if not await HUD._press(app, "BeginnerTutorial") or not await HUD._press(app, "TutorialStart") \
			or not app.tutorial_active or app.world == old_world or not _role(app, app.Mode.EDITOR) \
			or not app.mode_select.disabled or not _paused(app):
		return "practice did not open as a separate restricted Editor world"
	if app.world.set_player_mode(app.Mode.GOD) or app.world.queue_resident(0) \
			or str(app.world.write_save(old_manual)).is_empty() or str(app.world.read_save(old_manual, false)).is_empty():
		return "practice gained God or ordinary save access"
	for id: String in ["TutorialLocate", "TutorialPlaceFood", "TutorialStep"]:
		if not await HUD._press(app, id):
			return "practice workflow lost %s" % id
	if not _role(app, app.Mode.OBSERVER) or not app.mode_select.disabled:
		return "practice could not select its own temporary Observer step"
	if not await HUD._press(app, "TutorialSkip") or app.tutorial_active or app.world != old_world \
			or str(app.world.snapshot_json()) != old_snapshot or not _role(app, app.Mode.GOD) \
			or app.mode_select.disabled or not _paused(app):
		return "leaving practice did not restore the original untouched God session"
	return ""
