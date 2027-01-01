extends SceneTree
const HUD = preload("res://hud_smoke.gd")

func _initialize() -> void:
	call_deferred("_run")

func fail(message: String) -> bool:
	push_error("WORLD_SETUP_FAIL: " + message)
	quit(1)
	return false

func check(ok: bool, message: String) -> bool:
	return ok or fail(message)

func capture(name: String) -> void:
	var directory := OS.get_environment("GENESIS_WORLD_SETUP_CAPTURE")
	if directory.is_empty() or DisplayServer.get_name() == "headless": return
	for i in range(4): await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(directory.path_join(name + ".png"))

func _run() -> void:
	root.size = Vector2i(1120, 720)
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	var before: String = app.world.snapshot_json()
	var wizard = app.ai_world_wizard
	wizard.open()
	if not check(wizard.pages.size() == 6 and app.world.snapshot_json() == before, "expected six draft-only pages"): return
	if not check(app.world.has_method("begin_configured_playable_world"), "native scenario API missing"): return
	if not check(not app.world.begin_configured_playable_world(0, 2, 90, Vector2i(128, 96), PackedInt32Array([3, 1]), PackedInt32Array([13, 8])) and app.world.snapshot_json() == before, "invalid native population changed live world"): return
	if not await HUD._press(app, "WizardNext"): fail("map button was not clickable"); return
	if not check(wizard.step == 1 and wizard.map_pick.selected > 0 and wizard.map_seed.text.is_valid_int(), "map defaults missing"): return
	wizard.map_seed.text = "-1"
	wizard.map_seed.text_changed.emit("-1")
	wizard.next.pressed.emit()
	if not check(wizard.step == 1 and wizard.next.disabled, "negative seed passed"): return
	wizard.map_pick.select(3)
	wizard.map_pick.item_selected.emit(3)
	wizard.map_size.select(1)
	wizard.map_size.item_selected.emit(1)
	wizard.map_seed.text = "12345"
	wizard.map_seed.text_changed.emit("12345")
	if app.chinese: app._toggle_language()
	await process_frame
	if not check(wizard.heading.text.contains("Map") and wizard.map_pick.get_item_text(3) == "Wooded hills" and wizard.next.text == "Next" and wizard.map_seed.text == "12345" and wizard.map_size.selected == 1, "language switch must localize the map while preserving draft"): return
	app._toggle_language()
	await process_frame
	if not check(wizard.heading.text.contains("地圖") and wizard.map_pick.get_item_text(3) == "林地丘陵" and wizard.next.text == "下一步" and wizard.map_seed.text == "12345", "switch back to Traditional Chinese must preserve draft"): return
	await capture("map")
	if not await HUD._press(app, "WizardNext"): fail("race button was not clickable"); return
	if not check(wizard.step == 2 and wizard.species_picks.size() == 2, "race page missing"): return
	wizard.species_picks[0].select(3)
	wizard.population_picks[0].value = 5
	wizard.species_picks[1].select(2)
	wizard.population_picks[1].value = 11
	await capture("races")
	if not await HUD._press(app, "WizardBack"): fail("back button was not clickable"); return
	wizard.next.pressed.emit()
	if not check(wizard.map_seed.text == "12345" and wizard.population_picks[0].value == 5, "back/next discarded setup"): return
	wizard.next.pressed.emit()
	if not check(wizard.step == 3, "connection page missing"): return
	wizard.next.pressed.emit()
	if not check(wizard.step == 4 and wizard.role_picks.size() == 2 and wizard.next.disabled, "role assignments not explicit"): return
	for pick in wizard.role_picks:
		pick.select(1)
		pick.item_selected.emit(1)
	wizard.next.pressed.emit()
	if not check(wizard.step == 5 and wizard.summary.text.contains("12345") and wizard.summary.text.contains("128") and wizard.summary.text.contains("16") and app.world.snapshot_json() == before, "summary/draft snapshot incorrect"): return
	app._toggle_language()
	await process_frame
	if not check(wizard.heading.text.contains("Confirm") and wizard.summary.text.contains("West · Council") and wizard.summary.text.contains("Offline rules") and not wizard.summary.text.contains("西谷") and wizard.role_ids == ["local", "local"] and app.world.snapshot_json() == before, "confirmation must retranslate role captions and preserve assignments"): return
	app._toggle_language()
	await process_frame
	if not check(wizard.summary.text.contains("西谷 · 議會") and wizard.summary.text.contains("離線規則") and wizard.role_ids == ["local", "local"], "confirmation restore Traditional Chinese and assignments"): return
	var first_notice := wizard.pages[5].get_child(0) as Label
	if not check(first_notice != wizard.summary and (first_notice.text.contains("未儲存") or first_notice.text.contains("unsaved")) and first_notice.is_visible_in_tree(), "replacement warning must appear before scrollable summary"): return
	await capture("confirmation")
	wizard.finish.pressed.emit()
	app.timeline.stop()
	var snap: Dictionary = JSON.parse_string(app.world.snapshot_json())
	if not check(not wizard.visible and int(snap.seed) == 12345 and int(snap.width) == 128 and int(snap.height) == 96 and snap.tribes.size() == 2 and snap.entities.size() == 16, "native custom world dimensions/population incorrect"): return
	if not check(app.world.ecology_enabled(), "actual wizard route must enable wild ecology"): return
	for y in range(int(snap.height)):
		for x in range(int(snap.width)):
			if not check(app.world.tile_info(x,y)[2] != 1, "actual wizard route preplaced finite food"): return
	if not check(snap.tribes[0].species == "orc" and snap.tribes[1].species == "dwarf", "native species not reflected"): return
	if not check(app.ui_snapshot.get("valley") is Dictionary and app._read_ai_status().get("agents", []).size() == 2, "story or role IDs lost"): return
	app._set_paused(true)
	await capture("custom-world")
	var custom: String = app.world.snapshot_json()
	wizard.open()
	wizard.scenario_pick.select(1)
	wizard.scenario_pick.item_selected.emit(1)
	wizard.next.pressed.emit()
	wizard.map_pick.select(0)
	wizard.map_pick.item_selected.emit(0)
	wizard.next.pressed.emit()
	if not check(wizard.step == 2 and not wizard.villages_box.visible, "original preset allowed edits"): return
	wizard.next.pressed.emit()
	wizard.next.pressed.emit()
	if not check(wizard.role_picks.size() == 6 and wizard.next.disabled, "original Chronicle roles incorrect"): return
	for pick in wizard.role_picks:
		pick.select(1)
		pick.item_selected.emit(1)
	wizard.next.pressed.emit()
	if not check(wizard.step == 5 and wizard.summary.text.contains("971") and wizard.summary.text.contains("36") and app.world.snapshot_json() == custom, "original summary or draft invalid"): return
	wizard.close()
	if not check(app.world.snapshot_json() == custom, "cancel changed live world"): return
	print("GENESIS_WORLD_SETUP_WIZARD_OK")
	quit(0)
