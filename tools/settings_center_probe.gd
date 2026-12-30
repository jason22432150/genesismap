extends SceneTree
var app: Control
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func settle() -> void:
	for i in range(4):
		await process_frame

func check(condition: bool, reason: String) -> void:
	if not condition:
		failures.append(reason)

func geometry() -> Array:
	return [app.hud_panel.get_global_rect(),app.map_stage.get_global_rect(),
		app.world_atlas.get_global_rect(),app.world_atlas.center,app.world_atlas.zoom]

func click_control(id: String) -> void:
	var control := app.find_child(id,true,false) as Control
	if control == null or not control.is_visible_in_tree():
		failures.append("missing visible "+id)
		return
	var parent := control.get_parent()
	while parent != null:
		if parent is ScrollContainer:
			parent.ensure_control_visible(control)
		parent = parent.get_parent()
	await settle()
	var p := control.get_global_transform_with_canvas()* (control.size*0.5)
	for down in [true,false]:
		var event := InputEventMouseButton.new()
		event.position=p
		event.button_index=MOUSE_BUTTON_LEFT
		event.pressed=down
		root.push_input(event,true)
	await settle()

func key(code: Key, backwards := false) -> void:
	var event := InputEventKey.new()
	event.keycode=code
	event.shift_pressed=backwards
	event.pressed=true
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	event=event.duplicate()
	event.pressed=false
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await settle()

func _run() -> void:
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	app._show_hud_section("observe")
	app._open_map_detail()
	app.world_atlas.focus_tile(Vector2i(32,32),true,20.0)
	await settle()
	var center = app.get("settings_center")
	if center == null:
		push_error("SETTINGS_FAIL: missing independent SettingsCenter")
		quit(1)
		return
	for dimensions in [Vector2i(1120,720),Vector2i(1920,1080)]:
		root.size=dimensions
		await settle()
		var base:=geometry()
		var view:String=app.world.view_json()
		await click_control("Settings")
		check(center.visible,"Settings did not open center")
		check(root.get_visible_rect().encloses(center.panel.get_global_rect()),"modal panel clipped outside viewport")
		var previous_selected: Vector2i=app.selected
		var previous_font := [app.hud_font_size, app.hud_large_text]
		# Choose an actual map tile beneath the dim backdrop, not a valid
		# foreground settings control. Taller terrain changes projection.
		var atlas: Control=app.world_atlas
		var map_rect: Rect2=atlas.get_global_rect()
		var panel_rect: Rect2=center.panel.get_global_rect()
		var position := Vector2.INF
		var bands: Array[Rect2] = [
			Rect2(map_rect.position,Vector2(maxf(0.0,panel_rect.position.x-map_rect.position.x),map_rect.size.y)),
			Rect2(Vector2(panel_rect.end.x,map_rect.position.y),Vector2(maxf(0.0,map_rect.end.x-panel_rect.end.x),map_rect.size.y)),
			Rect2(map_rect.position,Vector2(map_rect.size.x,maxf(0.0,panel_rect.position.y-map_rect.position.y))),
			Rect2(Vector2(map_rect.position.x,panel_rect.end.y),Vector2(map_rect.size.x,maxf(0.0,map_rect.end.y-panel_rect.end.y)))]
		for band in bands:
			if band.size.x < 2.0 or band.size.y < 2.0:
				continue
			for fraction in [0.25,0.5,0.75]:
				var candidate := band.position+band.size*Vector2(fraction,fraction)
				if map_rect.has_point(candidate) and not panel_rect.has_point(candidate):
					var tile: Vector2i=atlas.at_screen(atlas.get_global_transform_with_canvas().affine_inverse()*candidate)
					if tile.x>=0 and tile.y>=0:
						position=candidate
						break
			if position.is_finite():
				break
		check(position.is_finite(),"no actual map tile behind settings backdrop")
		if not position.is_finite():
			quit(1)
			return
		for down in [true,false]:
			var event:=InputEventMouseButton.new()
			event.position=position
			event.button_index=MOUSE_BUTTON_LEFT
			event.pressed=down
			root.push_input(event,true)
		await settle()
		check(app.selected==previous_selected,"click reached map behind settings")
		check([app.hud_font_size,app.hud_large_text]==previous_font,"backdrop click changed font settings")
		check(geometry()==base,"opening center resized map")
		for row in [
			["SettingsGeneral",["Language"]],
			["SettingsDisplay",["HudTextSize","HudLargeText","DisplayResolution","DisplayResolutionReset"]],
			["SettingsControls",["Grid","Rotate","ZoomIn","ZoomOut"]],
			["MoreWorld",["Seed","WorldWidth","WorldHeight","Generate","NewWorldEcology","EcologyDemo","ResidentialDemo","SurvivalDemo","TribalDemo","PlayableDemo","StartValley","CivilizationSetup","CombatRule"]],
			["MoreAI",["AIReports","AIToggle"]],
			["MoreSave",["Save","Load","Previous","AutoLoad","AutoPrevious","AutosaveEnabled"]],
			["SettingsAdvanced",["DebugMcpToggle","DebugMcpPair"]],
			["MoreHelp",["BeginnerTutorial"]]]:
			await click_control(row[0])
			print("SETTINGS_ROUTE ", dimensions, " ", row[0], " page=",center.page," panel=",center.panel.get_global_rect()," nav=",center.nav_scroll.get_global_rect()," button=", app.find_child(row[0],true,false).get_global_rect())
			for id in row[1]:
				var n:=app.find_child(id,true,false) as Control
				check(n!=null and n.is_visible_in_tree() and center.is_ancestor_of(n),row[0]+" inaccessible "+id)
			check(geometry()==base,row[0]+" changed map geometry")
			check(app.world.view_json()==view,row[0]+" changed world")
		await click_control("MoreWorld")
		app.seed_input.text="77"
		app.width_input.value=32
		app.height_input.value=32
		await click_control("Generate")
		check(center.confirm_box.visible and app.world.view_json()==view,"Generate bypassed explicit confirmation")
		await click_control("SettingsCancelAction")
		check(not center.confirm_box.visible and center.page=="world" and app.world.view_json()==view and app.seed_input.text=="77","Cancel changed world or lost seed draft")
		await click_control("MoreAI")
		if not app.ai_panel.config_toggle.button_pressed:
			await click_control("AIToggle")
		check(app.ai_panel.endpoint.is_visible_in_tree(),"AI common/advanced fields unreachable")
		app.ai_panel.profile_id.text="fixture-draft"
		app.ai_panel.model.text="fixture-"+"m".repeat(115)
		app.ai_panel.endpoint.text="http://127.0.0.1:65534/v1/chat/completions"
		await click_control("MoreSave")
		await click_control("MoreAI")
		check(app.ai_panel.profile_id.text=="fixture-draft" and app.ai_panel.model.text.begins_with("fixture-"),"switching categories lost unsaved draft")
		var focused := root.gui_get_focus_owner()
		for i in range(12):
			await key(KEY_TAB, i%2==0)
			focused=root.gui_get_focus_owner()
			check(focused!=null and center.is_ancestor_of(focused),"keyboard focus escaped center")
		await key(KEY_ESCAPE)
		check(not center.visible,"Escape did not close settings")
		check(root.gui_get_focus_owner()==app.hud_settings,"closing settings did not restore invoking toolbar focus")
		check(geometry()==base and app.world.view_json()==view,"closing center changed map/world")
	# Explicit language rebuild retains the nonsecret AI draft and world;
	# pairing remains disabled and no endpoint is contacted.
	await click_control("Settings")
	await click_control("SettingsGeneral")
	await click_control("Language")
	check(center.visible and center.page=="general","language rebuild lost settings page")
	await click_control("MoreAI")
	if not app.ai_panel.config_toggle.button_pressed: await click_control("AIToggle")
	check(app.ai_panel.profile_id.text=="fixture-draft","language reconstruction lost nonsecret AI draft")
	app.ai_panel.credential.text="fake-secret-only-for-settings-clearing"
	await click_control("SettingsCenterClose")
	check(app.ai_panel.credential.text.is_empty(),"closing settings retained unsaved credential")
	# True narrow logical canvas: single-column layout with horizontal nav.
	var old_scale := root.content_scale_size
	var old_size:=root.size
	root.content_scale_size=Vector2i(720,720)
	root.size=Vector2i(720,720)
	await settle()
	await click_control("Settings")
	check(center.visible and center._narrow and center.body.vertical and not center.nav.vertical,"narrow settings did not enter one-column layout")
	check(root.get_visible_rect().encloses(center.panel.get_global_rect()),"narrow dialog exceeded viewport")
	await click_control("MoreAI")
	check(center.page=="ai" and app.ai_panel.status.is_visible_in_tree(),"narrow nav could not scroll to AI")
	await click_control("SettingsCenterClose")
	root.content_scale_size=old_scale
	root.size=old_size
	await settle()
	# Explicit run-state parity: opening a settings workspace is not a pause
	# or a world reset; the user can close it and control time normally.
	app._set_paused(false)
	await click_control("Settings")
	check(center.visible and not app.paused,"opening settings silently paused running simulation")
	await click_control("SettingsCenterClose")
	check(not center.visible and not app.paused,"closing settings changed run state")
	app._set_paused(true)
	for reason in failures:
		print("SETTINGS_FAIL: ",reason)
	if not failures.is_empty():
		quit(1)
		return
	print("GENESIS_SETTINGS_CENTER_OK")
	quit()
