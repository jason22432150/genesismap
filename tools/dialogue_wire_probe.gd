extends SceneTree
var failures:Array[String]=[]
func _initialize():run.call_deferred()
func check(ok:bool,why:String):
	if not ok:failures.append(why)
func status(w:Object)->Dictionary:return JSON.parse_string(w.ai_status_json())
func dialogue(w:Object)->Dictionary:return JSON.parse_string(w.ai_dialogue_json())
func model_turns(w:Object)->Array:
	var turns:Array=[]
	for group:Dictionary in dialogue(w).groups:
		for turn:Dictionary in group.turns:
			if turn.source=="model":turns.append(turn)
	return turns
func world(endpoint:String,enabled:bool)->Object:
	var w=ClassDB.instantiate("GenesisWorld")
	check(w.set_player_mode(2) and w.begin_civilization_demo(),"real civilization fixture")
	check(w.set_ai_performance_preset(2).is_empty(),"high preset")
	var thinking:Dictionary=JSON.parse_string(w.ai_thinking_settings_json())
	thinking.mode="fast"
	check(w.set_ai_thinking_settings_json(JSON.stringify(load("res://ai_thinking_preferences.gd").wire(thinking))).is_empty(),"fixed Fast dialogue fixture")
	check(w.set_ai_dialogue_mode(enabled).is_empty(),"mode setter")
	return w
func profile(w:Object,endpoint:String,id:String,model:String,tribe:int,budget:=1)->void:
	check(w.set_ai_profile_with_options(id,endpoint,model,false,false,true).is_empty(),"keyless localhost fixture profile")
	check(w.configure_ai_agent(0,tribe,id,3600,budget).is_empty(),"native explicit assignment")
	check(w.trigger_ai_agent(0,tribe).is_empty(),"explicit trigger")
func drain(w:Object,expected:int)->void:
	var end:=Time.get_ticks_msec()+6000
	while Time.get_ticks_msec()<end:
		var st:=status(w)
		var requests:=0
		for p:Dictionary in st.profiles:requests+=int(p.requests)
		check(int(st.performance.physical_workers)<=4,"worker cap violated")
		if requests==expected and int(st.performance.physical_workers)==0:
			w.advance_ticks(2)
			return
		check(w.advance_ticks(1)==1,"world did not advance while waiting")
		await create_timer(0.025).timeout
	check(false,"request not completed")
func run():
	var args:=OS.get_cmdline_user_args()
	if args.size() not in [1,2]:push_error("missing fixture port");quit(1);return
	var ep:="http://127.0.0.1:%s/v1/chat/completions"%args[0]
	var off=world(ep,false)
	profile(off,ep,"off","dialogue-off",1)
	await drain(off,1)
	check(model_turns(off).is_empty(),"disabled mode recorded model dialogue")
	var w=world(ep,true)
	profile(w,ep,"west","dialogue-west",1,2)
	await drain(w,1)
	var first:=model_turns(w)
	check(first.size()==1 and first[0].text_zh=="我們希望先與你們合作。" and first[0].intent=="reassure", "first model speech not retained")
	check(first.size()==1 and first[0].status=="executed","actual first proposal not executed")
	profile(w,ep,"east","dialogue-east",2)
	await drain(w,2)
	var both:=model_turns(w)
	check(both.size()==2 and both[1].speaker_id==2 and both[1].text_zh=="我明白了，讓我們維持友好。", "second model did not respond")
	check(both.size()==2 and both[1].status=="executed","second proposal not executed by engine")
	check(w.trigger_ai_agent(0,1).is_empty(),"third round manual request")
	await drain(w,3)
	var three:=model_turns(w)
	check(three.size()==3 and three[2].speaker_id==1 and three[2].intent=="" and three[2].text_zh!="好，我們繼續照顧居民。","unavailable action speech must not be retained as accepted")
	# T52 refuses an action known unavailable at dispatch before native queue.
	# Exact ticket's transcript and public dialogue must agree about rejection.
	var receipt:Dictionary={}
	if three.size()==3:
		for row:Dictionary in JSON.parse_string(w.ai_transcript_json()).rows:
			if str(row.get("id",""))==str(three[2].id).trim_prefix("model:"):receipt=row
	check(three.size()==3 and three[2].status=="rejected" and three[2].error=="action_unavailable" and receipt.get("status")=="rejected" and receipt.get("error_kind")=="action_unavailable" and int(receipt.get("actor_id",0))==1,"third action must faithfully show exact unavailable dispatch rejection")
	check(three.size()==3 and three[0].get("facts") is Dictionary and three[0].facts.has("actor") and three[0].facts.has("peer"),"dispatch-time observed facts not available")
	check(not str(w.ai_transcript_json()).contains("我們希望先與你們合作。"),"raw diagnostic transcript leaks speech")
	var invalid=world(ep,true)
	profile(invalid,ep,"invalid","dialogue-invalid",1)
	await drain(invalid,1)
	check(not invalid.ai_dialogue_json().contains("https://forbidden.example"),"invalid speech leaked")
	check(model_turns(invalid).size()==1 and model_turns(invalid)[0].status=="rejected","invalid dialogue did not reject")
	var revoked=world(ep,true)
	profile(revoked,ep,"revoked","dialogue-revoked",1)
	revoked.advance_ticks(1)
	check(revoked.set_ai_dialogue_mode(false).is_empty() and revoked.set_ai_dialogue_mode(true).is_empty(),"mode reset")
	await drain(revoked,1)
	check(model_turns(revoked).is_empty(),"old in-flight dialogue reappeared after disable/re-enable")
	# Optional native capture of the actual six-request fixture (not real LLM inference).
	if args.size()==2 and DisplayServer.get_name()!="headless" and failures.is_empty():
		root.size=Vector2i(1120,720)
		var app=load("res://main.tscn").instantiate()
		app.hud_preferences_override="user://dialogue-wire-shot.cfg"
		root.add_child(app)
		for i in range(8):await process_frame
		app.tutorial_panel.hide()
		app._set_paused(true)
		app.world=w
		app._after_world_change()
		if not app.chinese:app._toggle_language()
		app._set_hud_font_size(22)
		var win=app.ai_transcript_window
		win.size=Vector2i(1920,1080)
		win.show()
		win.refresh()
		win._resize()
		for i in range(8):await process_frame
		var panel=win.find_child("DialogueViewPanel",true,false)
		var list=panel.find_child("DialogueViewList",true,false) as ItemList
		var filter=panel.find_child("DialogueViewSource",true,false) as OptionButton
		filter.select(1)
		filter.item_selected.emit(1)
		for i in range(8):await process_frame
		check(list.item_count==1 and panel.selected_group()=="tribe:1:2","live model UI did not select model conversation")
		await RenderingServer.frame_post_draw
		var shot:Image=win.get_texture().get_image()
		check(shot!=null and not shot.is_empty() and shot.save_png(args[1])==OK,"native model dialogue screenshot")
		win.close()
	for why in failures:push_error("DIALOGUE_WIRE_FAIL: "+why)
	if failures.is_empty():print("GENESIS_DIALOGUE_WIRE_OK")
	quit(0 if failures.is_empty() else 1)
