extends SceneTree
var app:Control
var failures:Array[String]=[]
func _initialize(): call_deferred("run")
func settle():
	for i in range(8): await process_frame
func check(ok:bool,text:String):
	if not ok: failures.append(text)
func run():
	root.size=Vector2i(1920,1080)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	check(app.world.begin_valley_demo(),"native valley")
	app._after_world_change()
	app._set_hud_collapsed(false,false)
	app._show_hud_section("observe")
	root.size=Vector2i(1920,1080)
	await settle()
	var rail:=app.find_child("WorkspaceNavigationRail",true,false) as Control
	var page:=app.find_child("WorkspaceActivePane",true,false) as Control
	var population:=app.find_child("WorkspacePopulation",true,false) as Label
	var tribes:=app.find_child("WorkspaceTribes",true,false) as Label
	var food:=app.find_child("WorkspaceFood",true,false) as Label
	check(rail!=null and page!=null and rail.is_visible_in_tree() and page.is_visible_in_tree(),"missing independent navigation and active pane")
	if rail!=null and page!=null:
		check(rail.get_global_rect().end.x<=page.get_global_rect().position.x+1,"rail overlaps active pane")
		check(rail.size.x<page.size.x*0.5,"rail dominates active content")
	var snapshot:Dictionary=app.ui_snapshot
	var total:=0
	for tribe:Dictionary in snapshot.tribes: total+=int(tribe.economy.stock.food)
	check(population!=null and population.text==str(snapshot.residents.size()),"population card not native")
	check(tribes!=null and tribes.text==str(snapshot.tribes.size()),"tribe card not native")
	check(food!=null and food.text==str(total),"food card not native")
	var journal_tab:=app.find_child("ObservationTabJournal",true,false) as Button
	var chronicle_tab:=app.find_child("ObservationTabChronicle",true,false) as Button
	var ai_tab:=app.find_child("ObservationTabAI",true,false) as Button
	check(journal_tab!=null and chronicle_tab!=null and ai_tab!=null,"missing observation dock tabs")
	if ai_tab!=null and journal_tab!=null and chronicle_tab!=null:
		var world_id:int=app.world.get_instance_id()
		var tick:int=int(app.ui_snapshot.tick)
		var map_rect:Rect2=app.map_stage.get_global_rect()
		var pose:Array=[app.world_atlas.center,app.world_atlas.zoom]
		ai_tab.pressed.emit()
		await settle()
		check(app.find_child("WorkspaceAIOverview",true,false).is_visible_in_tree(),"AI overview not visible")
		check(not app.valley_journal.is_visible_in_tree(),"journal overlaps AI view")
		chronicle_tab.pressed.emit()
		await settle()
		check(app.chronicle_panel.is_visible_in_tree(),"Chronicle tab did not show existing pane")
		journal_tab.pressed.emit()
		await settle()
		check(app.valley_journal.is_visible_in_tree(),"journal tab did not restore")
		check(app.world.get_instance_id()==world_id and int(app.ui_snapshot.tick)==tick,"tab changed simulation")
		check(app.map_stage.get_global_rect()==map_rect and [app.world_atlas.center,app.world_atlas.zoom]==pose,"tab changed map geometry/pose")
		root.size=Vector2i(720,720)
		await settle()
		check(not rail.visible or rail.get_parent()!=page.get_parent(),"narrow fallback should not retain wide rail")
		check(app.valley_journal.is_visible_in_tree(),"compact observation inaccessible")
		root.size=Vector2i(1920,1080)
		await settle()
		check(rail.is_visible_in_tree() and app.map_stage.is_visible_in_tree(),"wide workspace not restored")
	for f in failures: push_error("WORKSPACE_REDESIGN_FAIL "+f)
	if failures.is_empty(): print("GENESIS_WORKSPACE_REDESIGN_OK")
	quit(0 if failures.is_empty() else 1)
