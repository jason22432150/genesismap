extends RefCounted
## Real SceneTree pointer events. All paths are the invoking smoke's scratch files.
const InputProbe = preload("res://editor_smoke.gd")
const Lesson = preload("res://tutorial_panel.gd")

static func _press(app: Control, id: String) -> void:
	await InputProbe._open_for(app, id)
	var control: Control = app.find_child(id, true, false)
	if control == null:
		return
	var ancestor := control.get_parent()
	while ancestor != null:
		if ancestor is ScrollContainer:
			ancestor.ensure_control_visible(control)
			break
		ancestor = ancestor.get_parent()
	await app.get_tree().process_frame
	var point := control.get_global_rect().get_center()
	InputProbe._mouse(app, point, true)
	InputProbe._mouse(app, point, false)
	await app.get_tree().process_frame

static func exercise(app: Control) -> String:
	var live: Object = app.world
	var snapshot: String = live.snapshot_json()
	var prior_mode: int = app.mode
	var prior_tick := int(app.ui_snapshot.tick)
	var panel: PanelContainer = app.tutorial_panel
	await _press(app, "BeginnerTutorial")
	await _press(app, "TutorialSkip")
	if panel.visible or app.tutorial_active or app.world != live or live.snapshot_json() != snapshot:
		return "skipping the welcome altered the live world"
	await _press(app, "BeginnerTutorial")
	await _press(app, "TutorialStart")
	if not app.tutorial_active or app.world == live or app.mode != app.Mode.EDITOR or not app.paused:
		return "practice button did not open an isolated paused Editor world"
	if app.ui_snapshot.tribes.size() != 1 or int(app.ui_snapshot.tribes[0].x) != 7 or int(app.ui_snapshot.tribes[0].y) != 7 or panel._stock_on_tile() != 0:
		return "practice map or empty food tile does not match the lesson"
	var practice: Object = app.world
	var denied_path: String = app.archive_override + ".tutorial-denied"
	if practice.write_save(denied_path).is_empty() or FileAccess.file_exists(denied_path):
		return "practice could write an archive"
	InputProbe._click(app, Lesson.FOOD_TILE)
	if app.selected != Lesson.FOOD_TILE or panel.stage != Lesson.Stage.PLACE:
		return "projected map click did not select the practice tile"
	await _press(app, "TutorialPlaceFood")
	if panel._stock_on_tile() != Lesson.FOOD_AMOUNT or panel.stage != Lesson.Stage.STEP:
		return "Place Food did not make the typed native edit"
	var step_before := int(app.ui_snapshot.tick)
	await _press(app, "TutorialStep")
	if int(app.ui_snapshot.tick) != step_before + 1 or app.mode != app.Mode.OBSERVER:
		return "guided step changed the wrong amount or mode"
	@warning_ignore("integer_division")
	for i in range(Lesson.MAX_OBSERVE_TICKS / Lesson.OBSERVE_BATCH):
		if panel.stage == Lesson.Stage.DONE:
			break
		await _press(app, "TutorialObserve")
	if panel.stage != Lesson.Stage.DONE or panel._stock_on_tile() >= Lesson.FOOD_AMOUNT:
		return "the tutorial did not witness real native food use"
	await _press(app, "TutorialFinish")
	if app.tutorial_active or panel.visible or app.world != live or app.mode != prior_mode:
		return "Finish did not restore the exact original world and role"
	if live.snapshot_json() != snapshot or int(app.ui_snapshot.tick) != prior_tick:
		return "the original world changed during practice"
	await _press(app, "BeginnerTutorial")
	await _press(app, "TutorialStart")
	await _press(app, "TutorialLocate")
	if app.selected != Lesson.FOOD_TILE:
		return "the optional Locate button did not select the same tile"
	await _press(app, "TutorialSkip")
	if app.tutorial_active or app.world != live or live.snapshot_json() != snapshot:
		return "practice could not restart and exit safely"
	print("GENESIS_TUTORIAL_UI_OK")
	return ""
