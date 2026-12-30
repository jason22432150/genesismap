extends SceneTree
## Isolated startup/real preference persistence, not the user's world.
var app: Control
var failures: Array[String]=[]
const MARGIN:=Vector2i(32,80)
const MINIMUM:=Vector2i(720,600)

func _initialize() -> void: _run.call_deferred()
func check(ok: bool,why: String) -> void:
	if not ok: failures.append(why)
func wait_frames(n:=12) -> void:
	for i in range(n): await process_frame
func expected_size(work: Vector2i) -> Vector2i:
	var cap:=Vector2i(maxi(1,work.x-MARGIN.x),maxi(1,work.y-MARGIN.y))
	return (work/2).max(MINIMUM).min(cap)
func size_matches(actual: Vector2i,expected: Vector2i) -> bool:
	return absi(actual.x-expected.x)<=1 and absi(actual.y-expected.y)<=1
func wait_size(expected: Vector2i,expected_mode:=Window.MODE_WINDOWED) -> bool:
	var deadline:=Time.get_ticks_msec()+5000
	while Time.get_ticks_msec()<deadline:
		if root.mode==expected_mode and size_matches(root.size,expected):
			await wait_frames()
			return size_matches(root.size,expected)
		await create_timer(0.05).timeout
	return false
func _run() -> void:
	var folder:=OS.get_environment("GENESIS_STARTUP_PROFILE").replace("\\","/").simplify_path().trim_suffix("/")
	var actual:=ProjectSettings.globalize_path("user://").replace("\\","/").simplify_path().trim_suffix("/")
	if folder.is_empty() or not folder.is_absolute_path() or not actual.to_lower().begins_with(folder.to_lower()+"/"):
		push_error("Startup display fixture requires isolated user data")
		quit(1)
		return
	var args:=OS.get_cmdline_user_args()
	var action:=args[0] if not args.is_empty() else "fresh"
	if action not in ["fresh","manual","restart","preset","legacy"]:
		push_error("Unknown startup test action")
		quit(1)
		return
	var profile_key:="manual" if action=="restart" else action
	var typography_path:="user://startup-"+profile_key+"-typography.cfg"
	var display_path:="user://startup-"+profile_key+"-display.cfg"
	if action in ["fresh","manual","legacy","preset"]:
		check(not FileAccess.file_exists(typography_path) and not FileAccess.file_exists(display_path),"fixture expected empty starting preferences")
	elif action=="restart":
		check(FileAccess.file_exists(typography_path) and FileAccess.file_exists(display_path),"restart needs prior manual preferences")
	if action=="legacy" or action=="preset":
		var cfg:=ConfigFile.new()
		if action=="legacy":
			cfg.set_value("interface","text_size","compact")
			cfg.set_value("interface","large_text",false)
		else:
			cfg.set_value("interface","font_size",17)
		cfg.save(typography_path)
		if action=="preset":
			cfg.clear()
			cfg.set_value("display","preset","p1080")
			cfg.set_value("display","auto_width",1640)
			cfg.set_value("display","auto_height",1040)
			cfg.save(display_path)
	var stored_size:=Vector2i.ZERO
	if action=="restart":
		var cfg:=ConfigFile.new()
		if cfg.load(display_path)==OK:
			stored_size=Vector2i(int(cfg.get_value("display","auto_width",0)),int(cfg.get_value("display","auto_height",0)))
		check(stored_size.x>0 and stored_size.y>0,"manual size was not persisted")
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override=typography_path
	app.display_preferences_override=display_path
	app.tutorial_preferences_override="user://startup-tutorial.cfg"
	app.archive_override=ProjectSettings.globalize_path("user://startup-isolated.sqlite3")
	var tutorial:=ConfigFile.new()
	tutorial.set_value("tutorial","seen",true)
	tutorial.save(app.tutorial_preferences_override)
	root.add_child(app)
	await wait_frames()
	app._set_paused(true)
	var native:=DisplayServer.get_name()!="headless"
	var sizing_policy=load("res://display_settings.gd")
	check(sizing_policy.default_window_size(Vector2i(1920,1080))==Vector2i(960,600),"half-screen clamp on 1080p")
	check(sizing_policy.default_window_size(Vector2i(1366,768))==Vector2i(720,600),"minimum clamp on small monitor")
	check(sizing_policy.default_window_size(Vector2i(640,480))==Vector2i(608,400),"tiny monitor upper bound must win over minimum")
	if action=="legacy":
		check(app.hud_font_size==0 and app.hud_text_size_policy=="compact" and app.run_button.get_theme_font_size("font_size")==13,"legacy compact preference was not retained")
	elif action in ["restart","preset"]:
		check(app.hud_font_size==17 and app.run_button.get_theme_font_size("font_size")==17,"saved explicit font preference changed")
	else:
		check(app.hud_font_size==22 and app.run_button.get_theme_font_size("font_size")==22 and not app.hud_large_text,"fresh default text should be 22px, not an accessibility toggle")
		check(app.hud_font_size_select.get_item_metadata(app.hud_font_size_select.selected)==22,"settings did not show default 22px")
	if native:
		var monitor: Dictionary=app.display_settings._monitor()
		var work: Rect2i=monitor.work
		if not work.has_area(): work=monitor.area
		var target:=expected_size(work.size)
		if action=="restart": target=stored_size
		var preset_plan: Dictionary=app.display_settings._plan("p1080",monitor)
		var expected_mode:=Window.MODE_WINDOWED
		if action=="preset":
			if not preset_plan.is_empty():
				target=Vector2i(1920,1080)
				if bool(preset_plan.full): expected_mode=Window.MODE_FULLSCREEN
			else: target=Vector2i(1640,1040).min(work.size-MARGIN)
		check(await wait_size(target,expected_mode),"startup window not expected size "+str([target,root.size,root.mode]))
		if action in ["fresh","manual","legacy"] and DisplayServer.get_name()!="Wayland":
			var center:=work.position+(work.size-root.size)/2
			check(root.position.distance_to(center)<8.0,"default window not centered: "+str([root.position,center]))
		check(root.get_stretch_transform().get_scale().distance_to(Vector2.ONE)<0.01,"startup re-enabled stretch")
		print("STARTUP_DISPLAY_MEASURE action=",action," screen=",monitor.size," usable=",work.size," expected=",target," actual=",root.size," font=",app.run_button.get_theme_font_size("font_size"))
		for control: Control in [app.run_button,app.step_button,app.speed_select,app.mode_select,app.hud_settings]:
			check(root.get_visible_rect().grow(1).encloses(control.get_global_rect()),"startup controls clipped: "+str(control.name))
		if action=="fresh":
			await create_timer(1.1).timeout
			check(not FileAccess.file_exists(display_path),"default launch unexpectedly persisted an automatic size")
		if action=="preset":
			if not preset_plan.is_empty():
				check(app.display_settings.selected_id=="p1080","explicit resolution preference was overwritten")
				check(app.display_settings.apply("auto"),"could not restore Auto from saved preset")
				var auto_target:=Vector2i(1640,1040).min(work.size-MARGIN)
				check(await wait_size(auto_target),"manual window size was lost when restoring Auto")
				print("STARTUP_PRESET_RESTORE ",root.size)
		if action=="manual":
			await create_timer(1.1).timeout
			app._set_hud_font_size(17)
			var manual:=Vector2i(maxi(MINIMUM.x,target.x-137),maxi(MINIMUM.y,target.y-91))
			if manual==target: manual=(target+Vector2i(40,40)).min(work.size-MARGIN)
			root.size=manual
			await wait_frames()
			await create_timer(1.3).timeout
			var cfg:=ConfigFile.new()
			check(cfg.load(display_path)==OK and cfg.get_value("display","preset","")=="auto" and cfg.get_value("display","auto_width",0)==root.size.x and cfg.get_value("display","auto_height",0)==root.size.y and size_matches(root.size,manual),"manual window size not retained")
			print("STARTUP_MANUAL_SIZE ",root.size)
	else:
		check(DisplayServer.get_name()=="headless" and not FileAccess.file_exists(display_path) or action=="restart" or action=="preset","headless should not persist display")
	if action=="fresh":
		app._set_hud_font_size(17)
		check(app.run_button.get_theme_font_size("font_size")==17,"explicit size change failed")
		app._reset_hud_typography()
		check(app.hud_font_size==22 and not app.hud_large_text and app.run_button.get_theme_font_size("font_size")==22,"reset did not restore default 22px")
	for why in failures: push_error(why)
	if failures.is_empty(): print("GENESIS_STARTUP_DEFAULTS_OK "+action)
	quit(0 if failures.is_empty() else 1)
