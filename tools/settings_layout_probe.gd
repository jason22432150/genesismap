extends SceneTree
var app: Control
var failures: Array[String] = []
var measured := 0
func _initialize() -> void: call_deferred("_run")
func settle() -> void:
	for i in range(12): await process_frame
func check(ok: bool, message: String) -> void:
	if not ok: failures.append(message)
func measure(node: Node, prefix: String) -> void:
	if node is Control and not node.is_visible_in_tree(): return
	if node is Label and node.get_parent() is HBoxContainer and not node.text.is_empty():
		var full_width: float = node.get_theme_font("font").get_string_size(node.text,HORIZONTAL_ALIGNMENT_LEFT,-1,node.get_theme_font_size("font_size")).x
		measured += 1
		print("FORM_LABEL ",prefix," ",node.text," rect=",node.get_global_rect()," full=",full_width)
		check(node.size.x>=full_width-1, prefix+" label collapsed: "+node.text)
		var siblings := node.get_parent().get_children()
		var index := node.get_index()
		if index+1<siblings.size() and siblings[index+1] is Control:
			var field: Control = siblings[index+1]
			check(node.get_global_rect().end.x <= field.get_global_rect().position.x+0.5, prefix+" overlapping siblings "+node.text)
			if field is LineEdit or field is SpinBox:
				check(field.size.y<=maxf(56,field.get_combined_minimum_size().y+8),prefix+" oversized field "+str(field.name)+" "+str(field.size))
	for child in node.get_children(): measure(child,prefix)
func _run() -> void:
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	var center=app.settings_center
	for dims in [Vector2i(1976,780),Vector2i(1120,720),Vector2i(720,720)]:
		root.content_scale_size=dims
		root.size=dims
		await settle()
		for large in [false,true]:
			app._set_hud_text_size(large)
			for zh in [true,false]:
				if app.chinese!=zh: app._toggle_language()
				center.open("world",app.active_section)
				await settle()
				for page in center.KEYS:
					center.select_page(page)
					if page=="ai":
						if not app.ai_panel.config_toggle.button_pressed: app.ai_panel.config_toggle.button_pressed=true
						app.ai_panel.select_workspace_page("assignment")
					await settle()
					check(center.pages[page].is_visible_in_tree(), "settings page missing: "+page)
					var count := measured
					measure(center.pages[page],str(dims)+" "+str(large)+" "+str(zh)+" "+page)
					if page=="world": check(measured-count==5, "world captions all present")
					if page=="ai": check(measured-count==2, "AI limit captions present")
					if page=="world" and dims==Vector2i(1976,780) and zh and not large and DisplayServer.get_name()!="headless" and OS.get_cmdline_user_args().size()==1:
						await RenderingServer.frame_post_draw
						check(root.get_texture().get_image().save_png(OS.get_cmdline_user_args()[0])==OK,"native world screenshot")
				center.close()
				await settle()
	if DisplayServer.get_name()!="headless":
		root.content_scale_size=Vector2i(1976,780)
		root.size=Vector2i(1976,780)
		await settle()
		app.find_child("ControlWindowToggle",true,false).pressed.emit()
		await settle()
		check(app.control_window.detached,"native control center detached")
		center.open("world",app.active_section)
		await settle()
		measure(center.pages.world,"detached world")
		check(center.visible and app.control_window.gui_disable_input,"detached settings remains modal")
		center.close()
		await settle()
		app.find_child("ControlWindowDock",true,false).pressed.emit()
		await settle()
		check(not app.control_window.detached,"native control center redocked")
		center.open("world",app.active_section)
		await settle()
		measure(center.pages.world,"redocked world")
		center.close()
		await settle()
	check(measured>=84,"all tested horizontal form captions measured")
	print("FORM_CAPTIONS_MEASURED ",measured)
	for failure in failures: print("FORM_FAIL ",failure)
	if failures.is_empty(): print("GENESIS_SETTINGS_LAYOUT_OK")
	quit(0 if failures.is_empty() else 1)
