extends SceneTree
## Real offline native history, map navigation and return. No user saves or model.
var failures: Array[String]=[]
var app: Control
func _initialize(): call_deferred("_run")
func check(ok: bool, why: String):
	if not ok: failures.append(why)
func settle():
	for i in range(8): await process_frame
func finish():
	for e in failures: push_error("EVENT_FLOW_FAIL "+e)
	if failures.is_empty(): print("GENESIS_EVENT_FLOW_OK")
	quit(0 if failures.is_empty() else 1)
func pose()->Array:
	return [app.full_map,app.world_atlas.center,app.world_atlas.zoom,app.world_atlas.turn,app.selected,app.selection,app.follow_id]
func _run() -> void:
	root.size=Vector2i(1920,1080)
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://event-flow-probe.cfg"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	app.chinese=true
	check(app.world.begin_valley_demo(),"native valley")
	app._after_world_change()
	check(app.world.advance_ticks(60)==60,"native season")
	app._refresh()
	await settle()
	var journal=app.valley_journal
	var locate=journal.find_child("ValleyJournalLocate0",true,false)
	var return_button=app.find_child("EventLocationReturn",true,false)
	check(locate!=null,"journal event locator absent")
	check(return_button!=null,"map return absent")
	if locate==null or return_button==null: finish();return
	for test_case in [[Vector2i(1920,1080),12],[Vector2i(1120,720),22],[Vector2i(720,720),32]]:
		var dimensions:Vector2i=test_case[0]
		app._set_hud_font_size(int(test_case[1]))
		root.size=dimensions
		await settle()
		journal._expand(0)
		await settle()
		check(locate.is_visible_in_tree() and not locate.disabled,"expanded locator unavailable")
		journal.scroll.ensure_control_visible(locate)
		await settle()
		check(journal.scroll.get_global_rect().grow(2).encloses(locate.get_global_rect()),"locator text not reachable at %s / %dpx"%[str(dimensions),int(test_case[1])])
		check(locate.text.contains("目前"),"current village misrepresented as event location")
		app.world_atlas.focus_tile(Vector2i(3,4),true,15.5)
		var before=pose()
		var snapshot: String=app.world.snapshot_json()
		locate.pressed.emit()
		await settle()
		var record: Dictionary=app.ui_snapshot.valley.history.back()
		var id:=int(record.donor)
		for tribe in app.ui_snapshot.tribes:
			if int(tribe.id)==id:
				check(app.selected==Vector2i(tribe.x,tribe.y),"not actual village coordinates")
		check(app.map_stage.is_visible_in_tree(),"event locator did not reveal map")
		check(return_button.is_visible_in_tree(),"return missing after location")
		return_button.pressed.emit()
		await settle()
		check(pose()==before and journal.is_visible_in_tree(),"original map pose / journal not restored")
		check(app.world.snapshot_json()==snapshot,"navigation wrote native state")
		journal._expand(0)
	# Native secondary window retains its journal and previous map pose.
	if app.control_window.supported:
		root.size=Vector2i(1120,720)
		app._set_hud_font_size(22)
		app.control_window.detach()
		app.control_window.size=Vector2i(640,480)
		app.control_window.select_page("journal")
		await settle()
		check(app.control_window.detached and journal.is_visible_in_tree(),"native detached journal not visible")
		journal._expand(0)
		await settle()
		var detached_before=pose()
		var snap:String=app.world.snapshot_json()
		locate.pressed.emit()
		await settle()
		check(return_button.is_visible_in_tree() and app.map_stage.is_visible_in_tree(),"detached locate missing map return")
		return_button.pressed.emit()
		await settle()
		check(app.control_window.detached and app.control_window.page=="journal" and pose()==detached_before,"native detached return lost page or pose")
		check(app.world.snapshot_json()==snap,"detached navigation wrote native state")
		app.control_window.dock()
		await settle()
	# New civilization: per-record locators derive scope and participant.
	check(app.world.begin_civilization_demo(),"native civilization")
	app._after_world_change()
	for i in range(5): check(app.world.advance_ticks(60)==60,"native civilization ticks")
	app._refresh()
	var chronicle=app.chronicle_panel
	chronicle.show()
	chronicle.show_tab("history")
	await settle()
	var event=chronicle.find_child("ChronicleEventLocate0",true,false)
	check(event!=null and event.is_visible_in_tree(),"event row locator missing")
	if event!=null:
		var history:Array=app.ui_snapshot.civilization.history
		check(not history.is_empty(),"native history absent")
		if not history.is_empty() and not event.disabled:
			event.grab_focus()
			await settle()
			check(event.has_focus(),"chronicle locator could not receive focus")
			chronicle.render()
			await settle()
			check(event.has_focus(),"unchanged event render stole locator focus")
			var snapshot: String=app.world.snapshot_json()
			event.pressed.emit()
			await settle()
			check(app.map_stage.is_visible_in_tree(),"civilization event not located")
			check(app.world.snapshot_json()==snapshot,"civilization navigation mutated world")
			return_button.pressed.emit()
			await settle()
	check(chronicle._story_target({"scope":"resident","actor":999999999,"target":0}).is_empty(),"absent native participant produced invented location")
	check(not app._locate_event_evidence("resident",999999999,"chronicle"),"missing native resident accepted")
	check(not app._locate_event_evidence("recorded",0,"wildlife",Vector2i(-1,3)),"out of bounds event coordinate accepted")
	# Genuine recorded wildlife coordinates: native ecosystem and hungry anglers.
	chronicle.hide()
	app._set_mode(app.Mode.EDITOR)
	check(app.world.begin_ecology_world(27,32,32),"wildlife native river")
	check(app.world.edit_rect(0,0,31,31,0,4,0).ok and app.world.edit_rect(0,15,31,15,0,3,0).ok,"native shoreline fixture")
	app._set_mode(app.Mode.GOD)
	for i in range(10): app.world.advance_ticks(100)
	var anglers:=0
	for a in JSON.parse_string(app.world.wildlife_json()).animals:
		if a.species=="fish" and anglers<8 and app.world.queue_resident_at(0,int(a.x),int(a.y)-1): anglers+=1
	check(anglers>0,"native anglers from bank")
	app._after_world_change()
	var wildlife:Dictionary={}
	for i in range(900):
		app.world.advance_ticks(1)
		wildlife=JSON.parse_string(app.world.wildlife_json())
		if not wildlife.events.is_empty(): break
	check(not wildlife.get("events",[]).is_empty(),"native wildlife record missing")
	if not wildlife.get("events",[]).is_empty():
		app._refresh()
		chronicle.show()
		chronicle.show_tab("wildlife")
		root.size=Vector2i(1120,720)
		await settle()
		var wildlife_button=chronicle.find_child("ChronicleWildlifeLocate0",true,false)
		check(wildlife_button!=null and wildlife_button.is_visible_in_tree() and not wildlife_button.disabled,"recorded location unavailable")
		if wildlife_button!=null and not wildlife_button.disabled:
			var e: Dictionary=wildlife.events.back()
			var position:=Vector2i(int(e.x),int(e.y))
			check(wildlife_button.text.contains("已記錄事發地"),"recorded site confused with current participant")
			var snap: String=app.world.snapshot_json()
			wildlife_button.pressed.emit()
			await settle()
			check(app.selected==position,"recorded coordinates not used")
			check(app.world.snapshot_json()==snap,"wildlife locate mutated native state")
			# Do not return: world replacement must invalidate this active return.
	# Generation replacement invalidates any prior return state.
	journal.close()
	check(app.world.begin_valley_demo(),"replacement valley")
	app._after_world_change()
	await settle()
	check(not return_button.is_visible_in_tree(),"stale old-world return survived")
	finish()
