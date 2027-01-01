extends SceneTree
const HUD=preload("res://hud_smoke.gd")
var failures:Array[String]=[]
func _initialize():run.call_deferred()
func check(ok:bool,why:String):
	if not ok:failures.append(why)
func settle():
	for i in range(8):await process_frame
func run():
	root.size=Vector2i(1920,1080)
	var a:Dictionary={"status":"loaded","profile":"source-one","base":"http://127.0.0.1:18789","model":"fixture/a","llama":true}
	var b:Dictionary={"status":"loaded","profile":"source-two","base":"http://localhost:18790","model":"fixture/b","llama":false}
	var args:=OS.get_cmdline_user_args()
	if args.size()==2:
		a.base="http://127.0.0.1:"+args[0]
		b.base="http://localhost:"+args[1]
	var app=load("res://main.tscn").instantiate()
	app.local_ai_preset=a.duplicate()
	app.local_ai_preset.sources=[a,b]
	app.hud_preferences_override="user://multi-preset-adv.cfg"
	app.remembered_ai_profiles_override="user://multi-preset-adv.json"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	check(await HUD._press(app,"TabMore") and await HUD._press(app,"MoreAI") and await HUD._press(app,"AIToggle"),"open real advanced AI settings")
	var panel=app.ai_panel
	var selector=app.find_child("AIEnvSource",true,false) as OptionButton
	if selector==null:
		push_error("MULTI_AI_ADVANCED_FAIL missing .env source selector")
		quit(1)
		return
	check(selector.visible and selector.item_count==3,"two distinct sources and manual option visible")
	check(panel.profile_id.text=="source-one" and panel.llama_cpp_compatibility.button_pressed,"first default draft")
	check(app._read_ai_status().profiles.is_empty(),"startup saved an external profile")
	panel.unlimited_local.button_pressed=true
	check(panel.unlimited_local.button_pressed,"explicit local unlimited fixture")
	selector.select(2)
	selector.item_selected.emit(2)
	await settle()
	check(panel.profile_id.text=="source-two" and panel.endpoint.text==b.base+"/v1/chat/completions" and panel.model.text=="fixture/b","second source did not fill full independent draft")
	check(not panel.unlimited_local.button_pressed and not panel.llama_cpp_compatibility.button_pressed and not panel.tailnet_http.button_pressed and panel.credential.text.is_empty(),"source switch leaked draft consent or key")
	check(app._read_ai_status().profiles.is_empty(),"source selected automatically connected or saved")
	await HUD._press(app,"AIProfileSave")
	var profiles:Array=app._read_ai_status().profiles
	check(profiles.size()==1 and profiles[0].id=="source-two" and profiles[0].model=="fixture/b","explicit second save failed")
	selector.select(1)
	selector.item_selected.emit(1)
	await settle()
	check(panel.profile_id.text=="source-one" and panel.llama_cpp_compatibility.button_pressed and not panel.unlimited_local.button_pressed,"switch back did not isolate compatibility")
	await HUD._press(app,"AIProfileSave")
	profiles=app._read_ai_status().profiles
	check(profiles.size()==2 and profiles.any(func(p):return p.id=="source-one" and p.model=="fixture/a") and profiles.any(func(p):return p.id=="source-two" and p.model=="fixture/b"),"sources overwrote each other")
	for p:Dictionary in profiles:check(int(p.requests)==0 and not p.unlimited,"unexpected requests or persistent consent")
	# Existing aliases can originate from a remembered/manual connection.
	# A selected .env row must never silently replace that existing identity.
	check(app.world.set_ai_profile("source-one",b.base+"/v1/chat/completions","existing/manual",false).is_empty(),"existing collision fixture")
	selector.select(1)
	selector.item_selected.emit(1)
	await settle()
	await HUD._press(app,"AIProfileSave")
	profiles=app._read_ai_status().profiles
	check(profiles.any(func(p):return p.id=="source-one" and p.model=="existing/manual"),"selected source silently replaced existing profile")
	selector.select(0)
	selector.item_selected.emit(0)
	await HUD._press(app,"AIProfileSave")
	profiles=app._read_ai_status().profiles
	check(profiles.any(func(p):return p.id=="source-one" and p.model=="fixture/a"),"explicit manual edit could not replace existing alias")
	panel.model.text="manual-draft"
	panel.model.text_changed.emit(panel.model.text)
	panel.refresh()
	check(selector.selected==0 and panel.model.text=="manual-draft","manual edit lost or selector misleading")
	app.debug_mcp.reg.lookup()
	check(app.debug_mcp.reg.types.get("AIEnvSource")=="human_only" and not app.debug_mcp.reg.run("set",{"id":"AIEnvSource","value":2}).ok,"MCP could select env draft")
	for zh in [true,false]:
		if app.chinese!=zh:app._toggle_language()
		await settle()
		for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
			root.size=dims
			for px in [12,22,32]:
				app._set_hud_font_size(px)
				await settle()
				selector=app.find_child("AIEnvSource",true,false) as OptionButton
				check(selector!=null and selector.item_count==3 and selector.size.x>64 and selector.size.y>24,"source selector layout "+str([zh,dims,px]))
	for f in failures:push_error("MULTI_AI_ADVANCED_FAIL: "+f)
	if failures.is_empty():print("GENESIS_MULTI_AI_ADVANCED_OK")
	quit(0 if failures.is_empty() else 1)
