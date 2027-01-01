extends SceneTree
const HUD=preload("res://hud_smoke.gd")
var failures: Array[String]=[]
var app: Control
func _initialize(): _run.call_deferred()
func settle():
	for i in range(12): await process_frame
func check(ok:bool, why:String):
	if not ok: failures.append(why)
func finish():
	for why in failures: push_error("WIZARD_FLOW_FAIL "+why)
	if failures.is_empty(): print("GENESIS_WIZARD_FLOW_OK")
	quit(0 if failures.is_empty() else 1)
func check_wild_food_start(label: String) -> void:
	check(app.world.ecology_enabled(), label + " must enable native wild ecology")
	var size: Vector2i = app.world.map_size()
	for y in range(size.y):
		for x in range(size.x):
			if app.world.tile_info(x,y)[2] == 1:
				check(false, label + " started with an authored food deposit")
				return
func pick_metadata(control:OptionButton, id:String)->bool:
	for i in range(control.item_count):
		if str(control.get_item_metadata(i))==id:
			control.select(i)
			control.item_selected.emit(i)
			return true
	return false
func check_reachable(wiz:Control,node:Control,context:String):
	wiz.scroll.ensure_control_visible(node)
	await settle()
	check(wiz.scroll.get_global_rect().grow(2).encloses(node.get_global_rect()),"unreachable "+context+" "+str(node.name)+" "+str([node.get_global_rect(),wiz.scroll.get_global_rect()]))

func responsive(wiz:Control):
	for chinese in [true,false]:
		if app.chinese!=chinese: app._toggle_language()
		for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
			root.size=dims
			for px in [12,22,32]:
				app._set_hud_font_size(px)
				wiz.close()
				wiz.open()
				await settle()
				var context:=str([chinese,dims,px])
				check(root.get_visible_rect().grow(2).encloses(wiz.panel.get_global_rect()),"wizard escaped viewport "+context)
				await check_reachable(wiz,wiz.quick_start,context)
				for i in range(3): wiz.next.pressed.emit()
				await settle()
				await check_reachable(wiz,wiz.existing_pick,context)
				await check_reachable(wiz,wiz.reuse_profile,context)
				wiz.next.pressed.emit()
				await settle()
				for field in [wiz.batch_scope,wiz.batch_profile,wiz.batch_apply]:
					await check_reachable(wiz,field,context)
				wiz.close()
	print("WIZARD_FLOW_RESPONSIVE_CASES 18")

func _run():
	root.size=Vector2i(1920,1080)
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://wizard-flow-fixture.cfg"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	var original_reason:String=app._pause_reason
	var before:String=app.world.snapshot_json()
	var wiz=app.ai_world_wizard
	check(app.world.set_ai_profile("fixture-a","http://127.0.0.1:65534/v1/chat/completions","fixture-model-a",false).is_empty(),"fixture profile A failed")
	check(app.world.set_ai_profile("fixture-b","http://127.0.0.1:65534/v1/chat/completions","fixture-model-b",false).is_empty(),"fixture profile B failed")
	app.local_ai_preset={"status":"loaded","profile":"fixture-a","base":"http://127.0.0.1:65534","model":"fixture-model-a","llama":true}
	wiz.open()
	await settle()
	var quick=app.find_child("WizardQuickStart",true,false)
	check(quick is Button,"quick start missing")
	if not failures.is_empty(): finish();return
	wiz.scenario_pick.select(1)
	wiz.scenario_pick.item_selected.emit(1)
	check(await HUD._press(app,"WizardQuickStart"),"quick start pointer interaction failed")
	await settle()
	check(wiz.step==5 and wiz.role_ids==["local","local","local","local","local","local"],"quick route not explicit six-role offline")
	check(wiz.map_pick.selected==0 and app.world.snapshot_json()==before,"quick route replaced world before confirmation")
	check(await HUD._press(app,"WizardBack"),"quick back failed")
	check(wiz.step==0 and wiz.scenario==1,"quick back did not retain selected scenario")
	for i in range(3): wiz.next.pressed.emit()
	await settle()
	check(wiz.step==3,"full route connection page missing")
	var existing=app.find_child("WizardExistingProfile",true,false) as OptionButton
	var reuse=app.find_child("WizardReuseProfile",true,false) as Button
	check(existing!=null and reuse!=null,"existing profiles selection missing")
	if not failures.is_empty(): finish();return
	check(pick_metadata(existing,"fixture-a"),"actual profile A not listed")
	check(await HUD._press(app,"WizardReuseProfile"),"reuse pointer interaction failed")
	await settle()
	var source=app.find_child("WizardBatchProfile",true,false) as OptionButton
	var scope=app.find_child("WizardBatchScope",true,false) as OptionButton
	var apply=app.find_child("WizardBatchApply",true,false) as Button
	check(wiz.step==4 and source!=null and scope!=null and apply!=null,"batch assignment controls missing")
	if not failures.is_empty(): finish();return
	check(wiz.next.disabled and wiz.role_ids==["","","","","",""],"reuse silently assigned external model")
	check(str(source.get_item_metadata(source.selected))=="fixture-a","selected existing profile not carried to batch picker")
	scope.select(0)
	scope.item_selected.emit(0)
	apply.pressed.emit()
	check(wiz.role_ids==["fixture-a","fixture-a","fixture-a","fixture-a","fixture-a","fixture-a"],"batch all did not apply")
	check(pick_metadata(source,"fixture-b"),"source profile B missing")
	scope.select(2)
	scope.item_selected.emit(2)
	apply.pressed.emit()
	check(wiz.role_ids==["fixture-a","fixture-b","fixture-a","fixture-b","fixture-a","fixture-b"],"representative-only batch misapplied")
	check(pick_metadata(source,"local"),"offline source missing")
	scope.select(1)
	scope.item_selected.emit(1)
	apply.pressed.emit()
	check(wiz.role_ids==["local","fixture-b","local","fixture-b","local","fixture-b"],"council-only batch misapplied")
	check(pick_metadata(wiz.role_picks[1],"local"),"individual role override unavailable")
	check(wiz.role_ids[1]=="local" and wiz.role_ids[3]=="fixture-b","individual override changed other role")
	wiz.next.pressed.emit()
	check(wiz.step==5 and app.world.snapshot_json()==before,"batch draft changed native world")
	check(await HUD._press(app,"WizardCancel"),"cancel click failed")
	check(app.paused and app.world.snapshot_json()==before,"cancel resumed or changed world")
	check(app.get("_pause_reason")==original_reason,"explicit cancel replaced the original pause reason")
	wiz.open()
	await settle()
	wiz.scenario_pick.select(1)
	wiz.scenario_pick.item_selected.emit(1)
	wiz.find_child("WizardQuickStart",true,false).pressed.emit()
	wiz.finish.pressed.emit()
	app.timeline.stop()
	await settle()
	var state:Dictionary=app._read_ai_status()
	check(not wiz.visible and state.get("agents",[]).size()==6,"offline quick finish not native six roles")
	check(app.mode==app.Mode.GOD and app.world.player_mode()==app.Mode.GOD,"civilization quick start changed player authority")
	check_wild_food_start("Chronicle quick start")
	for a:Dictionary in state.get("agents",[]): check(str(a.get("profile_id",a.get("profile","")))== "local","quick route external assignment: "+str(a.keys()))
	app._set_paused(true)
	app.world.advance_ticks(120)
	state=app._read_ai_status()
	for p:Dictionary in state.get("profiles",[]):
		check(int(p.get("requests",-1))==0,"quick route triggered provider request")
	# Verify both original stories are supported; the selected story remains explicit.
	wiz.open()
	await settle()
	wiz.find_child("WizardQuickStart",true,false).pressed.emit()
	check(wiz.scenario==0 and wiz.role_ids==["local","local"],"Two-Valley quick role defaults incorrect")
	wiz.finish.pressed.emit()
	app.timeline.stop()
	await settle()
	check(not wiz.visible and app._read_ai_status().get("agents",[]).size()==2,"Two-Valley offline quick finish incorrect")
	check(app.mode==app.Mode.GOD and app.world.player_mode()==app.Mode.GOD,"valley quick start changed player authority")
	check_wild_food_start("Two-Valley quick start")
	app._set_paused(true)
	await responsive(wiz)
	finish()
