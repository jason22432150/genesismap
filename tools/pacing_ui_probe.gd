extends SceneTree
var failures:Array[String]=[]
func _initialize()->void:_run.call_deferred()
func check(ok:bool,why:String)->void:
	if not ok:failures.append(why)
func settle()->void:
	for i in range(10):await process_frame
func _run()->void:
	root.size=Vector2i(1920,1080)
	var app=load("res://main.tscn").instantiate()
	var args:=OS.get_cmdline_user_args()
	var prefs: String="user://pacing-test.cfg" if args.is_empty() else args[0]
	app.hud_preferences_override=prefs
	app.local_ai_preset={"status":"missing"}
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	app.auto_enabled=false
	check(app.speed_select.item_count==7,"missing seven pace choices")
	if app.speed_select.item_count==7:
		if "read" in args:
			check(app.speed_index==4 and app.speed_select.selected==4 and is_equal_approx(app.timeline.wait_time,0.4),"persisted quarter preference restored")
		else:
			check(app.speed_index==6 and app.speed_select.selected==6,"default Auto")
			app._pacing.observe(2,100)
			app._pacing.observe(0,200)
			app._set_speed(6)
			check(app._pacing.rate()==0.25 and app._pacing.recovering(),"same Auto reselect cannot clear recovery")
			check(app._speed_change_may_increase(0) and not app._speed_change_may_increase(4) and not app._speed_change_may_increase(6),"Auto slowed transition approval comparison")
			app._reset_pacing()
			app._set_speed(4)
			check(app._speed_change_may_increase(6) and app._speed_change_may_increase(5),"manual quarter to Auto/half may increase")
			app._set_speed(6)
			var reference: String=""
			for index in [4,5,0,1,2,3,6]:
				check(app.world.begin_world_sized(741,64,64),"start deterministic fixture")
				app._after_world_change()
				app._set_speed(index)
				var rate:float=[1.0,2.0,4.0,8.0,0.25,0.5,1.0][index]
				check(app.speed_index==index and is_equal_approx(app.timeline.wait_time,0.1/minf(rate,1.0)),"timer plan "+str(index))
				check(app.world_atlas.resident_layer.render_diagnostics().animation_speed==rate,"resident rate clamp "+str(index))
				check(app.world_atlas.wildlife_layer.render_diagnostics().animation_speed==rate,"wildlife rate clamp "+str(index))
				check(app.world_atmosphere._animation_speed==rate,"weather rate clamp "+str(index))
				var before:int=int(app.ui_snapshot.tick)
				app._set_paused(false)
				app.timeline.stop()
				for callback in range(8/maxi(1,int(rate))):
					app._run_tick()
				check(int(app.ui_snapshot.tick)-before==8,"native batch unchanged "+str(index))
				var snapshot:String=app.world.snapshot_json()
				if reference.is_empty():reference=snapshot
				else:check(snapshot==reference,"same seed/Tick snapshot at rate "+str(index))
				app._set_paused(true)
				var tick:int=int(app.ui_snapshot.tick)
				app._run_tick()
				check(app.timeline.is_stopped() and int(app.ui_snapshot.tick)==tick,"explicit pause stays paused")
			app._set_speed(4)
			var base_tick:int=int(app.ui_snapshot.tick)
			app._set_paused(false)
			await create_timer(0.15).timeout
			check(int(app.ui_snapshot.tick)==base_tick,"quarter timer does not tick at old 0.1 second")
			var deadline:=Time.get_ticks_msec()+1000
			while int(app.ui_snapshot.tick)==base_tick and Time.get_ticks_msec()<deadline:
				await process_frame
			check(int(app.ui_snapshot.tick)>base_tick,"real quarter timer advances world")
			app._set_paused(true)
			var paused_tick:int=int(app.ui_snapshot.tick)
			await create_timer(0.45).timeout
			check(int(app.ui_snapshot.tick)==paused_tick,"pause does not catch up")
			app._set_mode(app.Mode.EDITOR)
			check(app.paused and app.timeline.is_stopped(),"editor pauses")
			app._set_mode(app.Mode.GOD)
			check(app.paused and app.timeline.is_stopped() and app.speed_index==4,"mode restores no unpause")
			check(app._enter_tutorial(),"enter independent tutorial")
			check(app.speed_index==0 and app.paused and app.timeline.is_stopped(),"tutorial independent single-step pace")
			app._leave_tutorial()
			check(app.speed_index==4 and app.paused and app.timeline.is_stopped(),"leave tutorial restores preference but never unpauses")
			var cfg:=ConfigFile.new()
			check(cfg.load(prefs)==OK and cfg.get_value("pacing","speed","")=="quarter","preference saved")
		for zh in [true,false]:
			if app.chinese!=zh:app._toggle_language()
			await settle()
			check(app.speed_select.get_item_text(6).contains("自動" if zh else "Auto"),"localized Auto")
			for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
				root.size=dims
				for px in [12,22,32]:
					app._set_hud_font_size(px)
					await settle()
					check(root.get_visible_rect().grow(2).encloses(app.speed_select.get_global_rect()),"pace selector reachable "+str([zh,dims,px]))
					check(app.time_status_label.tooltip_text.contains("0.25"),"actual rate readable tooltip "+str([zh,dims,px]))
	for why in failures:push_error("PACING_UI_FAIL "+why)
	if failures.is_empty():print("GENESIS_PACING_UI_OK")
	quit(0 if failures.is_empty() else 1)
