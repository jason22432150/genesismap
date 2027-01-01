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
	check(app.speed_select.item_count==9,"missing nine pace choices")
	if app.speed_select.item_count==9:
		for i in range(8):
			check(app.speed_select.get_item_text(i)==["0.25×","0.5×","1×","2×","4×","8×","16×","32×"][i],"sorted speed label "+str(i))
		if "read" in args:
			check(app.speed_index==4 and app.speed_select.selected==2 and is_equal_approx(app.timeline.wait_time,0.4),"persisted quarter preference restored")
		else:
			check(app.speed_index==6 and app.speed_select.selected==8,"default Auto")
			app._pacing.observe(2,100)
			app._pacing.observe(0,200)
			app._set_speed(6)
			check(app._pacing.rate()==0.0625 and app._pacing.recovering(),"same Auto reselect cannot clear recovery")
			check(app._speed_change_may_increase(0) and app._speed_change_may_increase(4) and not app._speed_change_may_increase(7) and not app._speed_change_may_increase(6),"Auto slowed transition approval comparison")
			app._reset_pacing()
			app._set_speed(7)
			check(app._speed_change_may_increase(6) and app._speed_change_may_increase(5),"manual quarter to Auto/half may increase")
			app._set_speed(6)
			var reference: String=""
			for index in [7,8,4,5,0,1,2,3,6]:
				check(app.world.begin_world_sized(741,64,64),"start deterministic fixture")
				app._after_world_change()
				app._set_speed(index)
				var rate:float=[1.0,2.0,4.0,8.0,0.25,0.5,0.25,0.0625,0.125][index]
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
			app.speed_select.select(0)
			app.speed_select.item_selected.emit(0)
			check(app.speed_index==7 and is_equal_approx(app.timeline.wait_time,1.6),"real UI sends stable new minimum ID")
			var base_tick:int=int(app.ui_snapshot.tick)
			app._set_paused(false)
			await create_timer(0.45).timeout
			check(int(app.ui_snapshot.tick)==base_tick,"minimum timer does not tick at old 0.4 second")
			var deadline:=Time.get_ticks_msec()+3000
			while int(app.ui_snapshot.tick)==base_tick and Time.get_ticks_msec()<deadline:
				await process_frame
			check(int(app.ui_snapshot.tick)>base_tick,"real minimum timer advances world")
			app._set_paused(true)
			var paused_tick:int=int(app.ui_snapshot.tick)
			await create_timer(0.45).timeout
			check(int(app.ui_snapshot.tick)==paused_tick,"pause does not catch up")
			# Time each of the other new sub-1x/1x intervals against actual native Tick.
			for logical_id in [8,4]:
				app._set_speed(logical_id)
				var interval:float=app.timeline.wait_time
				var tick_before:int=int(app.ui_snapshot.tick)
				app._set_paused(false)
				await create_timer(interval*0.4).timeout
				check(int(app.ui_snapshot.tick)==tick_before,"fractional timer does not advance early "+str(logical_id))
				var end:=Time.get_ticks_msec()+int(interval*1000)+1500
				while int(app.ui_snapshot.tick)==tick_before and Time.get_ticks_msec()<end:await process_frame
				check(int(app.ui_snapshot.tick)>tick_before,"real fractional timer advances "+str(logical_id))
				app._set_paused(true)
			app._set_speed(3)
			check(app._pacing.batch()==8 and is_equal_approx(app.timeline.wait_time,0.1),"32x physical batch ceiling remains 8")
			var high_before:int=int(app.ui_snapshot.tick)
			app._set_paused(false)
			var high_end:=Time.get_ticks_msec()+2000
			while int(app.ui_snapshot.tick)==high_before and Time.get_ticks_msec()<high_end:await process_frame
			check(int(app.ui_snapshot.tick)>high_before and app._effective_ticks_per_callback in range(1,9),"32x real timer advances under same native soft budget")
			app._set_paused(true)
			app._set_speed(4)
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
			check(app.speed_select.get_item_text(8).contains("自動" if zh else "Auto"),"localized Auto")
			for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
				root.size=dims
				for px in [12,22,32]:
					app._set_hud_font_size(px)
					await settle()
					check(root.get_visible_rect().grow(2).encloses(app.speed_select.get_global_rect()),"pace selector reachable "+str([zh,dims,px]))
					check(app.time_status_label.tooltip_text.contains("1.0×"),"actual rate readable tooltip "+str([zh,dims,px]))
	for why in failures:push_error("PACING_UI_FAIL "+why)
	if failures.is_empty():print("GENESIS_PACING_UI_OK")
	quit(0 if failures.is_empty() else 1)
