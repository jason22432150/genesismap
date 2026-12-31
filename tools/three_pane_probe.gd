extends SceneTree
## Native UI geometry / click and pointer regression; only isolated synthetic world.
const HUD = preload("res://hud_smoke.gd")
var app: Control
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func settle() -> void:
	for i in range(8):
		await process_frame

func check(ok: bool, label: String) -> void:
	if not ok: failures.append(label)

func camera() -> Array:
	return [app.world_atlas.center, app.world_atlas.zoom]

func rectangles() -> Array:
	return [app.hud_panel.get_global_rect(), app.map_stage.get_global_rect(), app.world_atlas.get_global_rect(), app.valley_journal.get_global_rect()]

func press(id: String) -> bool:
	var result: bool = await HUD._press(app,id)
	await settle()
	check(result,"could not click "+id)
	return result

func drag_divider(divider: Control, delta: float) -> void:
	var origin: Vector2=divider.get_global_transform_with_canvas()*(divider.size*0.5)
	var scale: float=divider.get_global_transform_with_canvas().get_scale().x
	var down := InputEventMouseButton.new()
	down.position=origin
	down.global_position=origin
	down.button_index=MOUSE_BUTTON_LEFT
	down.pressed=true
	root.push_input(down,true)
	await process_frame
	for i in range(3):
		var motion := InputEventMouseMotion.new()
		motion.position=origin+Vector2(delta*scale*float(i+1)/3.0,0)
		motion.global_position=motion.position
		motion.relative=Vector2(delta*scale/3.0,0)
		motion.button_mask=MOUSE_BUTTON_MASK_LEFT
		root.push_input(motion,true)
		await process_frame
	var up := down.duplicate() as InputEventMouseButton
	up.position=origin+Vector2(delta*scale,0)
	up.global_position=up.position
	up.pressed=false
	root.push_input(up,true)
	await settle()

func _run() -> void:
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.EDITOR)
	app._show_hud_section("map")
	root.size=Vector2i(1920,1080)
	await settle()
	for id in ["HudCollapse","HudExpand","ObservationDivider","ValleyJournalMapToggle"]:
		check(app.find_child(id,true,false)!=null,"missing three-pane control "+id)
	if not failures.is_empty():
		_finish()
		return
	var normal_width: float=app.hud_panel.size.x
	var selected: int=app.tool_select.selected
	app.world_atlas.focus_tile(Vector2i(28,22),true,22.0)
	await settle()
	var pose:=camera()
	app.tool_select.grab_focus()
	await settle()
	check(root.gui_get_focus_owner()==app.tool_select,"fixture could not focus visible tool")
	await press("HudCollapse")
	check(app.hud_panel.size.x<normal_width*0.52,"left rail not compact")
	check(app.active_section=="map","collapse lost current route")
	check(not app.hud_navigation.visible and not app.hud_scroll.visible,"collapsed rail leaked old pages")
	check(app.find_child("HudExpand",true,false).text.contains(app._tr("地圖","Map")),"rail current page name")
	check(camera()==pose,"collapse changed manual camera")
	await press("HudExpand")
	check(app.active_section=="map" and app.tool_select.selected==selected,"expand did not retain page/control state")
	check(app.hud_navigation.visible and app.hud_scroll.visible,"expand did not restore original controls")
	check(camera()==pose,"expand changed manual camera")
	check(root.gui_get_focus_owner()==app.tool_select,"expand did not restore prior focus")
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_valley_demo(),"cannot create isolated valley world")
	app._after_world_change()
	app._show_hud_section("observe")
	app.world_atlas.focus_tile(Vector2i(28,22),true,22.0)
	await settle()
	check(app.valley_journal.visible and app.map_stage.visible,"new valley desktop did not show both panes")
	check(app.hud_panel.size.x>=normal_width-5,"new desktop valley should retain expanded navigation")
	check(absf(app.valley_journal.size.x-520.0)<5,"balanced desktop journal width")
	await press("HudCollapse")
	check(app.hud_panel.size.x<normal_width*0.52,"manual valley collapse failed")
	var journal_rect: Rect2=app.valley_journal.get_global_rect()
	var map_rect: Rect2=app.map_stage.get_global_rect()
	check(journal_rect.position.x>=map_rect.end.x+1.0,"journal overlays map")
	var fraction: float=journal_rect.size.x/root.get_visible_rect().size.x
	check(fraction>=0.40 and fraction<=0.52,"default journal width not approximately 45 percent: "+str(fraction))
	pose=camera()
	var stable:=rectangles()
	for i in range(6):
		check(app.world.advance_ticks(60)==60,"native tick event")
		app._refresh()
		await settle()
	check(rectangles()==stable and camera()==pose,"world events changed dock/map geometry")
	var divider:=app.find_child("ObservationDivider",true,false) as Control
	check(divider.visible,"desktop splitter missing")
	await drag_divider(divider,90)
	check(app.valley_journal.size.x<journal_rect.size.x-50.0,"drag failed to resize journal")
	check(app.map_stage.size.x>map_rect.size.x+50.0,"drag did not expand map")
	check(camera()==pose,"manual splitter drag changed camera")
	check(not app.map_stage.get_global_rect().intersects(app.valley_journal.get_global_rect()),"drag overlapped map")
	await press("ValleyJournalWide")
	check(app.valley_journal.wide,"wide preset failed")
	await drag_divider(divider,50)
	check(not app.valley_journal.wide,"drag did not leave wide preset")
	await drag_divider(divider,9999)
	check(app.valley_journal.size.x>=330.0,"minimum journal width was bypassed")
	await drag_divider(divider,-9999)
	check(app.map_stage.size.x>=240.0,"minimum map width was bypassed")
	check(camera()==pose,"clamped splitter changed camera")
	stable=rectangles()
	await press("ValleyJournalAid")
	await press("ValleyJournalAll")
	await press("ValleyJournalLatest")
	check(rectangles()==stable and camera()==pose,"journal controls caused pane reflow")
	root.size=Vector2i(720,720)
	await settle()
	check(not divider.visible,"compact mode should not offer impossible split")
	check(app.valley_journal.is_visible_in_tree() and not app.map_stage.is_visible_in_tree(),"compact journal uses exclusive view")
	await press("ValleyJournalClose")
	check(app.map_stage.is_visible_in_tree() and not app.valley_journal.is_visible_in_tree(),"compact close did not restore map")
	await press("ValleyJournalMapToggle")
	check(app.valley_journal.is_visible_in_tree() and not app.map_stage.is_visible_in_tree(),"compact journal could not reopen")
	root.size=Vector2i(1120,720)
	await settle()
	check(app.valley_journal.is_visible_in_tree() and app.map_stage.is_visible_in_tree(),"return desktop failed to restore independent panes")
	check(not app.map_stage.get_global_rect().intersects(app.valley_journal.get_global_rect()),"1120 panels overlap")
	for large in [false,true]:
		app._set_hud_text_size(large)
		await settle()
		await press("HudExpand")
		check(app.hud_navigation.visible and app.active_section=="observe","expanded navigation unavailable")
		check(app.map_stage.is_visible_in_tree() and app.valley_journal.is_visible_in_tree(),"1120 expanded sidebar lost desktop region")
		await press("HudCollapse")
		app._toggle_language()
		await settle()
		check(app.find_child("HudExpand",true,false).text==app._tr("觀察","Observe"),"collapsed rail localization stale")
		check(not app.map_stage.get_global_rect().intersects(app.valley_journal.get_global_rect()),"localized reflow overlaps map")
	app._set_hud_text_size(false)
	if not app.chinese: app._toggle_language()
	else: app._refresh()
	await settle()
	_finish()

func _finish() -> void:
	if not failures.is_empty():
		for failure in failures: push_error("THREE_PANE_FAIL "+failure)
		quit(1)
	else:
		print("GENESIS_THREE_PANE_UI_OK")
		quit(0)
