extends SceneTree
## Isolated real startup preferences, native controls and authorization. No model calls.
var failures:Array[String]=[]
func _initialize(): run.call_deferred()
func check(ok:bool,why:String):
	if not ok:failures.append(why)
func settle():
	for i in range(8):await process_frame
func finish(tag:String):
	for why in failures:push_error("MEETING_LIMIT_FAIL "+why)
	if failures.is_empty():print("GENESIS_MEETING_LIMIT_"+tag.to_upper()+"_OK")
	quit(0 if failures.is_empty() else 1)
func run():
	var args:=OS.get_cmdline_user_args()
	if args.size()!=2:quit(1);return
	var app:Control=load("res://main.tscn").instantiate()
	app.local_ai_preset={"status":"missing"}
	app.hud_preferences_override=args[1]
	if args[0]=="invalid":
		var config:=ConfigFile.new()
		config.set_value("meetings","max_dispatches",999)
		check(config.save(args[1])==OK,"invalid fixture save")
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	if not app.world.has_method("ai_meeting_limit") or not app.world.has_method("set_ai_meeting_limit"):
		check(false,"native meeting limit unavailable")
		finish(args[0]);return
	var expected:=36 if args[0]=="read" else 24
	check(int(app.world.ai_meeting_limit())==expected,"startup native preference not validated/restored")
	if args[0]!="write":
		finish(args[0]);return
	check(app.world.set_ai_meeting_limit(999)=="invalid_meeting_limit" and int(app.world.ai_meeting_limit())==24,"invalid limit mutated native configuration")
	check(app.world.begin_civilization_demo(),"native world fixture")
	check(app.world.set_ai_dialogue_mode(true).is_empty(),"enable ambient dialogue")
	app._refresh()
	var before:String=app.world.snapshot_json()
	app.ai_panel.config_toggle.button_pressed=true
	app.settings_center.open("ai",app.active_section)
	app.ai_panel.select_workspace_page("assignment")
	await settle()
	var selector:OptionButton=app.find_child("AIMeetingLimit",true,false)
	check(is_instance_valid(selector),"human selector missing")
	if is_instance_valid(selector):
		check(not selector.disabled and selector.item_count==4,"eligible selector absent or disabled")
		check([selector.get_item_id(0),selector.get_item_id(1),selector.get_item_id(2),selector.get_item_id(3)]==[12,24,36,48],"stable bounded choices wrong")
		check(selector.get_selected_id()==24,"default mismatch")
		selector.select(2)
		selector.item_selected.emit(2)
		check(int(app.world.ai_meeting_limit())==36,"selection not applied natively")
		var saved:=ConfigFile.new()
		check(saved.load(args[1])==OK and saved.get_value("meetings","max_dispatches")==36,"selection not persisted")
		# A different path with no parent forces the actual atomic writer to
		# fail. Previous native selection and stored preference must survive.
		app.hud_preferences_override=args[1]+".missing/leaf.cfg"
		selector.select(3)
		selector.item_selected.emit(3)
		check(int(app.world.ai_meeting_limit())==36 and selector.get_selected_id()==36,"failed write did not roll back")
		app.hud_preferences_override=args[1]
		check(saved.load(args[1])==OK and saved.get_value("meetings","max_dispatches")==36,"failed write changed original preference")
	var r=app.debug_mcp.reg
	r.lookup()
	check(r.types.get("AIMeetingLimit")=="human_only" and not r.run("get",{"id":"AIMeetingLimit"}).ok and not r.run("set",{"id":"AIMeetingLimit","value":48}).ok and not r.run("invoke",{"id":"AIMeetingLimit"}).ok,"MCP may access human limit")
	for chinese in [true,false]:
		if app.chinese!=chinese:app._toggle_language()
		await settle()
		app.ai_panel.config_toggle.button_pressed=true
		app.settings_center.open("ai",app.active_section)
		app.ai_panel.select_workspace_page("assignment")
		await settle()
		selector=app.find_child("AIMeetingLimit",true,false)
		check(is_instance_valid(selector) and selector.get_selected_id()==36,"language rebuild reset setting")
		if is_instance_valid(selector):
			check(selector.get_item_text(2)==("36 次／9 分鐘" if chinese else "36 dispatches / 9 min"),"localized bounded label")
	app._set_mode(app.Mode.OBSERVER)
	check(not app.world.set_ai_meeting_limit(48).is_empty() and int(app.world.ai_meeting_limit())==36,"observer native setter authorized")
	check(app.world.snapshot_json()==before,"meeting limit modified world")
	check(int(app._read_ai_status().get("limited_attempts",0))==0,"setting created model request")
	finish(args[0])
