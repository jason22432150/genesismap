extends SceneTree
# Native welcome UI must stay reachable with fixed map geometry at any font.
var app: Control
var failures: Array[String]=[]
func _initialize() -> void: _run.call_deferred()
func check(ok: bool, why: String) -> void:
	if not ok: failures.append(why)
func settle() -> void:
	for i in range(10): await process_frame
func click(button: Control) -> void:
	var point:=button.get_global_transform_with_canvas()*(button.size*0.5)
	var event:=InputEventMouseButton.new()
	event.button_index=MOUSE_BUTTON_LEFT
	event.position=point
	event.global_position=point
	event.pressed=true
	root.push_input(event,true)
	await process_frame
	event=event.duplicate() as InputEventMouseButton
	event.pressed=false
	root.push_input(event,true)
	await settle()
func keyboard_activate(button: Control) -> void:
	button.grab_focus()
	await settle()
	check(button.has_focus(),"keyboard focus unreachable "+str(button.name))
	var event:=InputEventAction.new()
	event.action="ui_accept"
	event.pressed=true
	root.push_input(event,true)
	await process_frame
	event=event.duplicate() as InputEventAction
	event.pressed=false
	root.push_input(event,true)
	await settle()
func signature() -> Array:
	return [app.hud_panel.get_global_rect(),app.map_stage.get_global_rect(),app.overview.get_global_rect(),app.world_atlas.center,app.world_atlas.zoom]
func _run() -> void:
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._show_hud_section("")
	var maximum:=OS.get_cmdline_user_args().has("--max32")
	app._set_hud_font_size(32 if maximum else 22)
	if app.chinese: app._toggle_language()
	var host: Control=app.welcome_host
	var live: Object=app.world
	var snapshot: String=live.snapshot_json()
	for large in [false,true]:
		app._set_hud_text_size(large)
		for dims in [Vector2i(720,600),Vector2i(1120,720),Vector2i(1920,1080)]:
			root.size=dims
			await settle()
			var before:=signature()
			app._open_tutorial()
			await settle()
			check(signature()==before,"welcome changed map geometry "+str([large,dims]))
			check(host is ScrollContainer,"welcome is not bounded scroll area")
			if host is ScrollContainer:
				var scroll: ScrollContainer=host
				check(root.get_visible_rect().grow(1).encloses(scroll.get_global_rect()),"welcome viewport overflow "+str(dims))
				check(scroll.size.y>=40,"welcome viewport too short for a readable line "+str([dims,scroll.size]))
				for control: Control in [app.tutorial_panel.heading,app.tutorial_panel.objective,app.tutorial_panel.detail,app.tutorial_panel.start,app.tutorial_panel.skip]:
					scroll.ensure_control_visible(control)
					await settle()
					check(scroll.get_global_rect().intersection(control.get_global_rect()).has_area(),"welcome content unreachable "+str([dims,control.name]))
					if control is Button:
						check(scroll.get_global_rect().grow(1).encloses(control.get_global_rect()),"welcome action not fully reachable "+str([dims,control.name,scroll.size,control.size]))
				print("WELCOME_VIEW ",dims," large=",large," viewport=",scroll.size," content=",app.tutorial_panel.size," font=",app.tutorial_panel.start.get_theme_font_size("font_size")," scroll=",scroll.scroll_vertical)
				var navigation: ScrollContainer=app.hud_navigation.get_parent() if app.hud_navigation.get_parent() is ScrollContainer else null
				check(navigation!=null and navigation.visible,"category navigation hidden during welcome")
				if navigation!=null:
					for category: Button in app.hud_navigation.category_buttons.values():
						navigation.ensure_control_visible(category)
						await settle()
						check(navigation.get_global_rect().grow(1).encloses(category.get_global_rect()),"category not fully reachable "+str([dims,category.name]))
				# Real pointer Skip and keyboard Start, not signal-only test.
				if dims==Vector2i(720,600):
					scroll.ensure_control_visible(app.tutorial_panel.skip)
					await settle()
					await click(app.tutorial_panel.skip)
					check(not app.tutorial_panel.visible and not app.tutorial_active and app.world==live,"real pointer Skip failed")
					app._open_tutorial()
					await settle()
					scroll.ensure_control_visible(app.tutorial_panel.start)
					await settle()
					await keyboard_activate(app.tutorial_panel.start)
					check(app.tutorial_active and app.world!=live,"keyboard Start failed")
					if app.tutorial_active: app._leave_tutorial()
			app.tutorial_panel.hide()
			await settle()
			check(signature()==before,"closing welcome changed map geometry "+str([large,dims]))
			check(app.world==live and live.snapshot_json()==snapshot,"welcome/practice changed original world")
	for why in failures: print("WELCOME_FAIL ",why)
	if failures.is_empty(): print("GENESIS_MAX_FONT_WELCOME_OK" if maximum else "GENESIS_WELCOME_LAYOUT_OK")
	quit(0 if failures.is_empty() else 1)
