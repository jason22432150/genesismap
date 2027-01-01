extends SceneTree
const HUD=preload("res://hud_smoke.gd")
var app:Control
var failures:Array[String]=[]
func _initialize(): call_deferred("run")
func settle():
	for i in range(8): await process_frame
func check(ok:bool,why:String):
	if not ok: failures.append(why)
func run():
	root.size=Vector2i(1920,1080)
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://t44-flow-fixture.cfg"
	app.archive_override=ProjectSettings.globalize_path("user://t44-flow.sqlite3")
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_valley_demo(),"valley fixture")
	app._after_world_change()
	var original_reason:String=app._pause_reason
	var before:String=app.world.snapshot_json()
	check(await HUD._press(app,"StartAIWorld") and app.ai_world_wizard.visible,"open wizard")
	check(await HUD._press(app,"WizardCancel") and not app.ai_world_wizard.visible,"cancel wizard")
	check(app.paused and app.world.snapshot_json()==before,"cancel must stay paused and preserve current world")
	check(app._pause_reason==original_reason and not app.message.is_empty(),"cancel must retain prior pause reason and explain the outcome")
	check(app.run_button.tooltip_text.contains("繼續") or app.run_button.tooltip_text.contains("resume"),"explicit resume should be explained")
	app._set_mode(app.Mode.OBSERVER)
	app._focus_detail(Vector2i(8,8))
	var cancel_pose:Dictionary=app.world_atlas.capture_view_pose()
	var cancel_selected:Vector2i=app.selected
	check(await HUD._press(app,"StartAIWorld") and not app.ai_world_wizard.visible and not app.message.is_empty(),"observer wizard denial must be explained")
	check(app.mode==app.Mode.OBSERVER and app.selected==cancel_selected and app.world_atlas.capture_view_pose().center==cancel_pose.center and app.paused,"cancel lost original observer mode or view")
	app._set_mode(app.Mode.GOD)
	var resume=app.find_child("ContinueLastWorld",true,false) as Button
	check(resume!=null,"missing continue-last entry")
	if resume!=null:
		check(resume.visible,"stable saves entry should stay visible even with no save")
		check(await HUD._press(app,"ContinueLastWorld") and app.settings_center.visible,"empty save overview not reachable")
		var empty=app.find_child("RestoreLatestSave",true,false) as Button
		check(empty!=null and empty.disabled,"empty slot must not allow load")
		app.settings_center.close()
	check(app.world.write_save(app.archive_override).is_empty(),"manual fixture write")
	app._save()
	await settle()
	if resume!=null:
		check(resume.visible,"continue entry not shown when manual slot exists")
		check(await HUD._press(app,"ContinueLastWorld") and app.settings_center.visible and app.settings_center.page=="save","continue opens save overview")
		var summary=app.find_child("SaveSlotSummary",true,false) as Label
		check(summary!=null and (summary.text.contains("2") or summary.text.contains("16")),"real save summary absent")
		check(app.world.snapshot_json()==before,"preview changed live world")
		var latest=app.find_child("RestoreLatestSave",true,false) as Button
		check(latest!=null and not latest.disabled,"valid latest save not actionable")
		if latest!=null:
			latest.pressed.emit()
			await settle()
			check(app.settings_center.confirm_box.visible,"world replacement must prompt for confirmation")
			if app.settings_center.confirm_box.visible:
				await HUD._press(app,"SettingsCancelAction")
				check(app.world.snapshot_json()==before,"cancel load replaced live world")
				latest.pressed.emit()
				await settle()
				await HUD._press(app,"SettingsConfirmAction")
				check(app.paused and app.world.snapshot_json()==before,"loaded world must remain paused and unchanged")
				check(app.time_status_label.tooltip_text.contains("載入") or app.time_status_label.tooltip_text.contains("loaded"),"load reason absent")
	# The approved payload identity must be checked inside the actual load,
	# not just by the database's second-resolution modification timestamp.
	if app.settings_center.visible:app.settings_center.close()
	var preview:Dictionary=JSON.parse_string(app.world.save_preview_json(app.archive_override))
	check(str(preview.get("fingerprint","")).length()==64 and app.world.has_method("read_save_confirmed"),"save confirmation lacks exact payload identity")
	if app.world.has_method("read_save_confirmed"):
		var writer=ClassDB.instantiate("GenesisWorld")
		check(writer.read_save(app.archive_override,false).is_empty(),"writer could not load fixture")
		check(writer.set_player_mode(app.Mode.OBSERVER) and writer.advance_ticks(1)==1,"writer did not change fixture")
		check(writer.write_save(app.archive_override).is_empty(),"same slot different payload fixture")
		var after_preview:Dictionary=JSON.parse_string(app.world.save_preview_json(app.archive_override))
		check(after_preview.get("fingerprint")==null or after_preview.fingerprint!=preview.fingerprint,"test fixture payload did not actually change")
		check(app.world.read_save_confirmed(app.archive_override,preview.fingerprint)=="save_changed" and app.world.snapshot_json()==before,"changed save accepted against previous confirmed payload")
		check(app.world.write_save(app.archive_override).is_empty(),"restore fixture manual slot")
	# A later autosave becomes the explicit latest choice. A corrupt latest
	# slot is never silently substituted with an older file.
	if app.settings_center.visible:app.settings_center.close()
	var manual_hash:=FileAccess.get_sha256(app.archive_override)
	OS.delay_msec(1100)
	check(app.world.write_save(app._auto_path()).is_empty(),"auto fixture write")
	var auto_hash:=FileAccess.get_sha256(app._auto_path())
	await HUD._press(app,"ContinueLastWorld")
	var auto_latest=app.find_child("RestoreLatestSave",true,false) as Button
	check(auto_latest!=null and not auto_latest.disabled and (auto_latest.text.contains("自動") or auto_latest.text.contains("autosave")),"later autosave not selected")
	check(FileAccess.get_sha256(app.archive_override)==manual_hash and FileAccess.get_sha256(app._auto_path())==auto_hash,"preview modified existing saves")
	app.settings_center.close()
	OS.delay_msec(1100)
	var broken:=FileAccess.open(app._auto_path(),FileAccess.WRITE)
	broken.store_string("test fixture invalid sqlite")
	broken.close()
	await HUD._press(app,"ContinueLastWorld")
	var broken_latest=app.find_child("RestoreLatestSave",true,false) as Button
	check(broken_latest!=null and broken_latest.disabled and app.world.snapshot_json()==before,"corrupt latest did not fail visibly without replacement")
	check(FileAccess.get_sha256(app.archive_override)==manual_hash,"corrupt auto affected manual save")
	if app.settings_center.visible:app.settings_center.close()
	app._apply_workspace_preset("observe")
	if not app.valley_journal.visible: app.valley_journal.toggle()
	await settle()
	var map_canvas_before:Rect2=app._map_canvas.get_global_rect()
	var pose:Dictionary=app.world_atlas.capture_view_pose()
	var old_selected:Vector2i=app.selected
	check(app.has_method("_locate_event_evidence"),"missing event navigation helper")
	if app.has_method("_locate_event_evidence"):
		check(not app._locate_event_evidence("tribe",999999,"journal"),"unknown entity navigated")
		var tribe:Dictionary=app.ui_snapshot.tribes[0]
		check(app._locate_event_evidence("tribe",int(tribe.id),"journal"),"real entity could not be located")
		check(app.selected==Vector2i(int(tribe.x),int(tribe.y)) and app.follow_id==0,"event location selected wrong tile or began follow")
		await settle()
		check(app._map_canvas.get_global_rect().is_equal_approx(map_canvas_before),"return control changed map canvas geometry on desktop")
		check(await HUD._press(app,"EventLocationReturn"),"missing visible return action")
		check(app.selected==old_selected and app.world_atlas.capture_view_pose().center==pose.center,"return did not restore selection/camera")
		check(app.world.snapshot_json()==before,"event navigation changed simulation")
		app._locate_event_evidence("tribe",int(tribe.id),"journal")
		app._after_world_change()
		check(not app.find_child("EventLocationReturn",true,false).visible,"world generation must invalidate previous event return")
	check(app.world.begin_civilization_demo(),"civilization return fixture")
	app._after_world_change()
	app.chronicle_panel.show()
	app.chronicle_panel.show_tab("history")
	await settle()
	var civ_tribe:Dictionary=app.ui_snapshot.tribes[0]
	if app.has_method("_locate_event_evidence"):
		check(app._locate_event_evidence("tribe",int(civ_tribe.id),"chronicle"),"chronicle entity could not locate")
		app.chronicle_panel.show_tab("people")
		app._return_event_location()
		check(app.chronicle_panel.active=="history","return lost original chronicle tab")
	for why in failures:push_error("PLAYER_FLOW_FAIL "+why)
	if failures.is_empty():print("GENESIS_PLAYER_FLOW_OK")
	quit(0 if failures.is_empty() else 1)
