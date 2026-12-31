extends SceneTree
var app: Control
func _initialize() -> void:
	call_deferred("_run")
func check(ok: bool,message: String) -> bool:
	if not ok:
		push_error("OBSERVATION_TIMELINE_FAIL "+message)
		quit(1)
	return ok
func settle() -> void:
	for i in 8: await process_frame
func _run() -> void:
	root.size=Vector2i(1500,900)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	if not check(app.world.begin_valley_demo(),"native demo"):return
	app._after_world_change()
	for i in 6: app.world.advance_ticks(100)
	app._refresh()
	await settle()
	var journal=app.valley_journal
	if not check(journal.filtered_rounds.size()>0,"actual history"):return
	var frame:Control=journal.rows.get_child(0)
	var rail=frame.find_child("TimelineRail0",true,false)
	var season=frame.find_child("TimelineSeason0",true,false)
	var badge=frame.find_child("TimelineBadge0",true,false)
	if not check(rail!=null and season!=null and badge!=null,"timeline rail, actual season and badge missing"):return
	if not check(season.text.contains(str(journal.filtered_rounds[0])) and rail.get_global_rect().end.x<=journal._row_buttons[0].get_global_rect().position.x,"timeline actual season and left rail"):return
	var history:Dictionary=app.ui_snapshot.valley.history.back()
	if not check(badge.text.contains(("模型" if history.model else "離線") if app.chinese else ("Model" if history.model else "Offline")),"actual origin badge"):return
	journal._row_buttons[0].pressed.emit()
	await settle()
	if not check(journal._row_details[0].visible and journal._row_details[0].text.contains("→"),"expansion lost native details"):return
	journal.set_filter("model")
	await settle()
	if journal.filtered_rounds.is_empty() and not check(not frame.visible and badge.text.is_empty(),"filtered row retains stale badge"):return
	print("GENESIS_OBSERVATION_TIMELINE_OK")
	quit(0)
