extends SceneTree
## Fixed UI scale, actual native subwindows and persistent font preferences.
var app: Control
var failures: Array[String]=[]
var measured := 0
func _initialize() -> void: _run.call_deferred()
func settle() -> void:
	for i in range(12): await process_frame
func check(ok: bool, why: String) -> void:
	if not ok: failures.append(why)
func window_measure(window: Window, label: Control) -> Array:
	var scale := window.get_stretch_transform().get_scale()
	return [window.get_visible_rect().size,scale,label.get_theme_font_size("font_size")*scale.y,label.size*scale]
func grow_window(window: Window,label: Control,small: Vector2i,large: Vector2i,description: String) -> void:
	window.size=small
	await settle()
	var before:=window_measure(window,label)
	var nav_before: int=app.hud_navigation._titles["observe"].get_theme_font_size("font_size")
	var size_before:=window.size
	window.size=large
	await settle()
	var after:=window_measure(window,label)
	check(app.hud_navigation._titles["observe"].get_theme_font_size("font_size")==nav_before,description+" responsive navigation changed font size")
	check(size_before!=window.size,description+" native resize did not change window size")
	check(before[1].distance_to(after[1])<0.01 and absf(before[2]-after[2])<0.2,description+" text scaled with window size "+str([before,after]))
	check(after[0].x>before[0].x and after[0].y>before[0].y,description+" larger window did not expose more logical area "+str([before,after]))
	check(after[1].distance_to(Vector2.ONE)<0.01,description+" not fixed native pixel scale")
	print("GENESIS_WINDOW_TYPOGRAPHY_MEASURE ",description," ",before," -> ",after)
	measured+=1
func choose(option: OptionButton,key: Variant) -> bool:
	for i in option.item_count:
		if option.get_item_metadata(i)==key:
			option.select(i)
			option.item_selected.emit(i)
			await settle()
			return true
	return false
func _run() -> void:
	var fixture:=OS.get_environment("GENESIS_WINDOW_TYPOGRAPHY_PROFILE").replace("\\","/").simplify_path().trim_suffix("/")
	var user_path:=ProjectSettings.globalize_path("user://").replace("\\","/").simplify_path().trim_suffix("/")
	if fixture.is_empty() or not fixture.is_absolute_path() or not user_path.to_lower().begins_with(fixture.to_lower()+"/"):
		push_error("Window typography probe requires isolated user data")
		quit(1)
		return
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://typography-regression-%d.cfg" % OS.get_process_id()
	app.tutorial_preferences_override="user://typography-tutorial-%d.cfg" % OS.get_process_id()
	app.display_preferences_override="user://typography-display-%d.cfg" % OS.get_process_id()
	var ready:=ConfigFile.new()
	ready.set_value("tutorial","seen",true)
	ready.save(app.tutorial_preferences_override)
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_hud_text_size(false)
	app._set_hud_text_size_policy("standard")
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_valley_demo(),"isolated valley fixture")
	app._after_world_change()
	app._refresh()
	app.world_atlas.focus_tile(Vector2i(28,22),true,22.0)
	await settle()
	var before_world: String=app.world.snapshot_json()
	var camera: Array=[app.world_atlas.center,app.world_atlas.zoom]
	await grow_window(root,app.run_button,Vector2i(1120,720),Vector2i(1920,1080),"main")
	var native:=DisplayServer.get_name()!="headless"
	if native:
		app.control_window.detach()
		await settle()
		check(app.control_window.detached,"native controls")
		await grow_window(app.control_window,app.run_button,Vector2i(800,760),Vector2i(1280,1000),"controls")
		app.ai_transcript_window.toggle()
		await settle()
		check(app.ai_transcript_window.visible,"native transcript")
		await grow_window(app.ai_transcript_window,app.ai_transcript_window._heading,Vector2i(800,760),Vector2i(1280,1000),"transcript")
	var normal: int=app.run_button.get_theme_font_size("font_size")
	app.settings_center.open("display",app.active_section)
	await settle()
	var font:=app.find_child("HudFontFamily",true,false) as OptionButton
	var font_size:=app.find_child("HudFontSize",true,false) as OptionButton
	check(font!=null and font_size!=null,"font family and explicit size controls missing")
	if font!=null and font_size!=null:
		var family: String=""
		for i in range(1,font.item_count):
			if not family: family=str(font.get_item_metadata(i))
			if font.get_item_metadata(i)=="Arial": family="Arial"; break
		if not family.is_empty():
			check(await choose(font,family),"choose installed family")
			var regular: Font=app.run_button.get_theme_font("font")
			check(regular is SystemFont and (regular as SystemFont).font_names[0]==family,"chosen font did not apply to original toolbar")
			if native:
				var secondary: Font=app.ai_transcript_window._close.get_theme_font("font")
				check(secondary is SystemFont and (secondary as SystemFont).font_names[0]==family,"transcript font didn't update")
		check(await choose(font_size,20),"choose explicit size")
		check(app.run_button.get_theme_font_size("font_size")>normal,"toolbar text failed to resize")
		var updated: int=app.run_button.get_theme_font_size("font_size")
		var cfg:=ConfigFile.new()
		check(cfg.load(app.hud_preferences_override)==OK and cfg.get_value("interface","font_size",0)==20 and cfg.get_value("interface","font_family","")==family,"font preferences not persisted")
		app.settings_center.close()
		await settle()
		check(app.run_button.get_theme_font_size("font_size")==updated,"closing borrowed settings reverted text")
		app._toggle_language()
		await settle()
		check(app.run_button.get_theme_font_size("font_size")==updated,"language rebuild reverted text")
		if native:
			check(app.ai_transcript_window._list.get_theme_font_size("font_size")>=20,"transcript list uses stale size")
			app.ai_transcript_window.close()
			app.control_window.dock()
			await settle()
			check(app.run_button.get_theme_font_size("font_size")==updated,"docking reverted text")
		app._read_hud_preferences()
		app._apply_hud_text_size()
		check(app.run_button.get_theme_font_size("font_size")==updated,"reload failed")
		cfg.set_value("interface","font_family","No-such-font-GenesisMap")
		cfg.set_value("interface","font_size",999)
		cfg.save(app.hud_preferences_override)
		app._read_hud_preferences()
		app._apply_hud_text_size()
		check(app.hud_font_family=="" and app.hud_font_size==0,"invalid font preference failed to fall back")
		check(app.run_button.get_theme_font_size("font_size")==normal,"fallback font size failed")
		var fallback: Font=app.run_button.get_theme_font("font")
		if native: check(fallback.has_char("觀".unicode_at(0)) and fallback.has_char("A".unicode_at(0)),"traditional Chinese / Latin fallback missing")
		# Reviewer reproduced clipping at this valid extreme. Keep every
		# fixed control in the native viewport without reducing custom fonts.
		if app.chinese: app._toggle_language()
		app._set_hud_font_size(22)
		app._set_hud_text_size(true)
		root.size=Vector2i(720,600)
		await settle()
		for button: Control in [app.run_button,app.step_button,app.speed_select,app.mode_select,app.hud_settings]:
			check(root.get_visible_rect().grow(1).encloses(button.get_global_rect()),"max custom font main toolbar clipped: "+str(button.name))
		check(app.run_button.get_theme_font_size("font_size")>=26,"max font was silently reduced for small window")
		app.settings_center.open("display",app.active_section)
		await settle()
		check(app.settings_center.close_button.size.y<=app.settings_center.close_button.get_combined_minimum_size().y+2,"settings close expanded to header prose height")
		app.settings_center.close()
		await settle()
	check(app.world.snapshot_json()==before_world,"world snapshot changed")
	check([app.world_atlas.center,app.world_atlas.zoom]==camera,"manual camera changed")
	for reason in failures: push_error(reason)
	print("GENESIS_WINDOW_TYPOGRAPHY_MEASUREMENTS ",measured)
	if failures.is_empty(): print("GENESIS_WINDOW_TYPOGRAPHY_OK")
	quit(0 if failures.is_empty() else 1)
