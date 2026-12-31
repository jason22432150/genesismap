extends SceneTree
const HUD = preload("res://hud_smoke.gd")
var app: Control
var failures: Array[String] = []
var pref := "user://workspace-layout-probe-%s.cfg" % OS.get_process_id()

func _initialize() -> void:
	call_deferred("_run")

func settle() -> void:
	for i in range(10): await process_frame

func check(ok: bool, label: String) -> void:
	if not ok: failures.append(label)

func drag(divider: Control, dx: float) -> void:
	var origin := divider.get_global_transform_with_canvas() * (divider.size * 0.5)
	var down := InputEventMouseButton.new()
	down.position = origin
	down.global_position = origin
	down.button_index = MOUSE_BUTTON_LEFT
	down.pressed = true
	root.push_input(down,true)
	await process_frame
	var motion := InputEventMouseMotion.new()
	motion.position = origin + Vector2(dx,0)
	motion.global_position = motion.position
	motion.relative = Vector2(dx,0)
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	root.push_input(motion,true)
	await process_frame
	down = down.duplicate() as InputEventMouseButton
	down.position = motion.position
	down.global_position = motion.position
	down.pressed = false
	root.push_input(down,true)
	await settle()

func spawn(dimensions := Vector2i(1920,1080)) -> void:
	app = load("res://main.tscn").instantiate()
	app.hud_preferences_override = pref
	root.add_child(app)
	await settle()
	if DisplayServer.get_name()!="headless":
		await create_timer(0.8).timeout
	root.size=dimensions
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	app.chronicle_panel.open_setup()
	await settle()

func _run() -> void:
	root.size = Vector2i(1920,1080)
	await spawn()
	var left := app.find_child("WorkspaceLeftDivider",true,false) as Control
	var selector := app.find_child("WorkspacePreset",true,false) as OptionButton
	var right := app.find_child("ObservationDivider",true,false) as Control
	check(left != null and selector != null and right != null, "missing dual splitters or workspace presets")
	check(app.hud_panel.size.x >= 370, "left pane did not widen")
	check(app.chronicle_panel.size.x >= 500, "Chronicle pane did not widen")
	if left != null and selector != null and right != null and right.visible:
		app.world_atlas.focus_tile(Vector2i(28,22),true,22.0)
		await settle()
		var pose: Array = [app.world_atlas.center,app.world_atlas.zoom]
		var old_left: float = app.hud_panel.size.x
		var old_right: float = app.chronicle_panel.size.x
		await drag(left,60)
		check(app.hud_panel.size.x > old_left+40, "left drag not applied")
		check(absf(app.chronicle_panel.size.x-old_right)<2, "left drag changed right width")
		await drag(right,-60)
		check(app.chronicle_panel.size.x > old_right+40, "right drag not applied")
		check([app.world_atlas.center,app.world_atlas.zoom]==pose, "drag moved camera")
		var custom: Vector2 = Vector2(app.hud_panel.size.x,app.chronicle_panel.size.x)
		root.size=Vector2i(1120,720)
		await settle()
		check(app.map_stage.size.x>=240 and app.map_stage.visible,"narrow desktop lost map")
		root.size=Vector2i(720,720)
		await settle()
		check(not app.map_stage.visible and app.chronicle_panel.visible and not right.visible,"compact Chronicle not exclusive")
		check(app.chronicle_panel.size.x>=330,"compact Chronicle too narrow")
		root.size=Vector2i(1920,1080)
		await settle()
		check(Vector2(app.hud_panel.size.x,app.chronicle_panel.size.x).distance_to(custom)<2,"resize lost saved widths")
		app.queue_free()
		await settle()
		await spawn()
		check(Vector2(app.hud_panel.size.x,app.chronicle_panel.size.x).distance_to(custom)<2,"restart lost custom widths")
		selector=app.find_child("WorkspacePreset",true,false) as OptionButton
		selector.select(1)
		selector.item_selected.emit(1)
		await settle()
		var map_width: float=app.map_stage.size.x
		selector.select(2)
		selector.item_selected.emit(2)
		await settle()
		check(app.map_stage.size.x<map_width-100,"presets did not change allocation")
		selector.select(0)
		selector.item_selected.emit(0)
		await settle()
		check(absf(app.hud_panel.size.x-380)<5 and absf(app.chronicle_panel.size.x-520)<5,"balanced preset widths")
		var stable: Array=[app.hud_panel.get_global_rect(),app.map_stage.get_global_rect(),app.chronicle_panel.get_global_rect()]
		for tab in ["history","people","nations","battle","wildlife","setup"]:
			app.chronicle_panel.show_tab(tab)
			await settle()
			check(stable==[app.hud_panel.get_global_rect(),app.map_stage.get_global_rect(),app.chronicle_panel.get_global_rect()],"right tab changed split: "+tab)
		if app.control_window.supported:
			selector.select(2)
			selector.item_selected.emit(2)
			await settle()
			var original_right: float=app.chronicle_panel.size.x
			app.control_window.detach()
			await settle()
			check(app.control_window.detached,"native detach failed")
			if app.control_window.detached:
				app.control_window.size=Vector2i(560,600)
				await settle()
				check(app.chronicle_panel.custom_minimum_size.x<=330,"detached Chronicle retains main workspace minimum")
				check(app.control_window.content.get_global_rect().grow(2).encloses(app.chronicle_panel.get_global_rect()),"detached Chronicle clipped")
				app.control_window.dock()
				await settle()
				check(absf(app.chronicle_panel.size.x-original_right)<3,"redock lost workspace width")
		if DisplayServer.get_name()=="headless":
			root.size=Vector2i(3840,1080)
			await settle()
			selector.select(2)
			selector.item_selected.emit(2)
			await settle()
			var large_right: float=app.chronicle_panel.size.x
			left=app.find_child("WorkspaceLeftDivider",true,false) as Control
			await drag(left,60)
			check(absf(app.chronicle_panel.size.x-large_right)<3,"large desktop left drag changed right")
			app.queue_free()
			await settle()
			await spawn(Vector2i(3840,1080))
			check(absf(app.chronicle_panel.size.x-large_right)<3,"large desktop right width did not restore")
		app.chronicle_panel.hide()
		await settle()
		check(app.map_stage.visible,"close did not restore map")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(pref))
	for failure in failures: push_error("WORKSPACE_LAYOUT_FAIL "+failure)
	if failures.is_empty(): print("GENESIS_WORKSPACE_LAYOUT_OK")
	quit(0 if failures.is_empty() else 1)
