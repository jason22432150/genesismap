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
func linked_pact(w:Object,expected_id:String="")->Dictionary:
	for g:Dictionary in dialogue(w).groups:
		if g.get("kind")=="meeting" and g.get("agenda")=="pact" and g.get("intent_action",{}).get("actor")==1 and g.get("initiator_source")=="model":
			if expected_id.is_empty() or str(g.get("intent_id"))==expected_id:return g
	return {}
func relation_status(w:Object,a:int,b:int)->String:
	for r:Dictionary in JSON.parse_string(w.snapshot_json()).relations:
		if int(r.a)==mini(a,b) and int(r.b)==maxi(a,b):return str(r.status)
	return "neutral"
func request_count(w:Object)->int:
	var count:=0
	for p:Dictionary in status(w).profiles:count+=int(p.requests)
	return count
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
# Find two real residents whose coordinates are stable at each bounded
# request/receipt and remain within speaking range during the sequence.
# Production freshness rejects moving actors; arbitrary pairs are unsuitable.
func stable_pair(w:Object,ep:String)->Array:
	var scout=world(ep,false)
	var frames:Array=[]
	for i in range(181):
		var frame:Dictionary={}
		for r:Dictionary in JSON.parse_string(scout.snapshot_json()).entities:frame[int(r.id)]=r
		frames.append(frame)
		scout.advance_ticks(1)
	for offset in range(160):
		var frame:Dictionary=frames[offset+1]
		for id:int in frame:
			var a:Dictionary=frame[id]
			if int(a.health)<=35 or int(a.energy)<=10:continue
			var peer:=-1
			var best:=5
			for other:int in frame:
				var b:Dictionary=frame[other]
				if id==other or int(b.health)<=0:continue
				var d:=absi(int(a.x)-int(b.x))+absi(int(a.y)-int(b.y))
				if d<best or (d==best and other<peer):
					best=d
					peer=other
			if peer<0 or best>4:continue
			var fixed:=true
			var slots:=[ [id,1], [id,3], [peer,5] ]
			for slot:Array in slots:
				var before:Dictionary=frames[offset+slot[1]].get(slot[0],{})
				var after:Dictionary=frames[offset+slot[1]+1].get(slot[0],{})
				if before.is_empty() or after.is_empty() or before.x!=after.x or before.y!=after.y:
					fixed=false
			for sample in range(offset+1,offset+8):
				var left:Dictionary=frames[sample].get(id,{})
				var right:Dictionary=frames[sample].get(peer,{})
				if left.is_empty() or right.is_empty():
					fixed=false
					break
				if absi(int(left.x)-int(right.x))+absi(int(left.y)-int(right.y))>4 or int(left.health)<=35 or int(right.health)<=35 or int(left.energy)<=0 or int(right.energy)<=0:
					fixed=false
			if fixed:
				if offset>0:w.advance_ticks(offset)
				return [id,peer]
	check(false,"no stationary nearby resident pair")
	return [1,2]
func resident_profile(w:Object,ep:String,id:String,actor:int,budget:int)->void:
	check(w.set_ai_profile_with_options(id,ep,id,false,false,true).is_empty(),"resident localhost profile")
	check(w.configure_ai_agent(1,actor,id,3600,budget).is_empty(),"resident explicit assignment")
func first_resident_group(w:Object,actor:int,intent:String)->Dictionary:
	for g:Dictionary in dialogue(w).groups:
		if g.kind!="resident":continue
		for t:Dictionary in g.turns:
			if t.source=="model" and int(t.speaker_id)==actor and t.intent==intent:return g
	return {}
func exact_peer(g:Dictionary,actor:int)->int:
	for p:Dictionary in g.get("participants",[]):
		if int(p.id)!=actor:return int(p.id)
	return -1
func drain_resident(w:Object,expected:int)->void:
	# Synthetic transport replies immediately. Wait wall-clock time before
	# each next Tick so queue timing cannot invalidate otherwise sound facts.
	var end:=Time.get_ticks_msec()+6000
	while Time.get_ticks_msec()<end:
		var st:=status(w)
		var requests:=0
		for p:Dictionary in st.profiles:requests+=int(p.requests)
		if requests==expected and int(st.performance.physical_workers)==0:return
		check(w.advance_ticks(1)==1,"resident world stalled")
		await create_timer(0.18).timeout
	check(false,"resident request not completed")
func reciprocal_residents(ep:String)->void:
	var local=world(ep,true)
	check(local.set_ai_performance_preset(0).is_empty(),"manual-only native fixture")
	var p:=stable_pair(local,ep)
	resident_profile(local,ep,"resident-native",p[0],1)
	check(local.trigger_ai_agent(1,p[0]).is_empty(),"resident native-peer request")
	await drain_resident(local,1)
	for i in range(5):local.advance_ticks(1)
	var g:=first_resident_group(local,p[0],"request_help")
	p[1]=exact_peer(g,p[0])
	var pair_id:="resident:%d:%d"%[mini(p[0],p[1]),maxi(p[0],p[1])]
	var generation:Variant=g.get("generation")
	check(g.get("pair_id")==pair_id and generation is String and not str(generation).is_empty() and g.get("id")==pair_id+":"+str(generation),"public encounter ID must distinguish generation from pair dispatch key")
	var turns:Array=g.get("turns",[])
	var start:=-1
	for i in range(turns.size()):
		if turns[i].source=="model" and int(turns[i].speaker_id)==p[0] and turns[i].intent=="request_help":start=i;break
	check(start>=0 and start+1<turns.size(),"native peer did not answer real model speech")
	if start>=0 and start+1<turns.size():
		check(turns[start+1].source=="native" and int(turns[start+1].speaker_id)==p[1],"wrong resident or false model attribution")
		var interval:=int(turns[start+1].tick)-int(turns[start].tick)
		check(interval>=2 and interval<=4,"native response timing did not use real Tick")
	var both=world(ep,true)
	check(both.set_ai_performance_preset(0).is_empty(),"manual-only model fixture")
	p=stable_pair(both,ep)
	resident_profile(both,ep,"resident-first",p[0],2)
	resident_profile(both,ep,"resident-peer",p[1],1)
	check(both.trigger_ai_agent(1,p[0]).is_empty(),"first resident request")
	await drain_resident(both,1)
	g=first_resident_group(both,p[0],"greet")
	var actual_peer:=exact_peer(g,p[0])
	check(actual_peer==p[1],"model dispatch selected a different resident than the deterministic fixture")
	p[1]=actual_peer
	check(p[1]>=0,"first speaker has no real counterpart")
	check(both.trigger_ai_agent(1,p[0]).is_empty(),"ordinary action while waiting")
	await drain_resident(both,2)
	var ordinary:Array=[]
	for row:Dictionary in JSON.parse_string(both.ai_transcript_json()).rows:
		if row.get("profile")=="resident-first" and row.get("source")=="model":ordinary.append(row)
	# Native movement may invalidate the second ordinary action before its
	# worker returns. The important invariant is that dialogue does not
	# cancel or bypass ordinary native validation: exact response and receipt
	# still exist, either accepted or correctly rejected as stale.
	check(ordinary.size()==2,"ordinary action receipt missing")
	if ordinary.size()==2:
		var row:Dictionary=ordinary[1]
		check(row.get("response_received")==true and row.get("evaluated_tick")!=null and JSON.parse_string(str(row.get("response")))=={"action":"wait"} and ((row.get("status")=="accepted" and row.get("error_kind")==null) or (row.get("status")=="stale" and row.get("error_kind")=="stale")),"ordinary action bypassed native validation")
		print("RESIDENT_ORDINARY_ACTION_RECEIPT ",row.get("status"))

	check(both.trigger_ai_agent(1,p[1]).is_empty(),"expected peer request")
	await drain_resident(both,3)
	g=first_resident_group(both,p[0],"greet")
	turns=g.get("turns",[])
	var spoken:Array=[]
	for t:Dictionary in turns:
		if t.source=="model" and not str(t.intent).is_empty():spoken.append(t)
	check(spoken.size()==2,"expected exactly two public model turns")
	if spoken.size()==2:
		check(int(spoken[0].speaker_id)==p[0] and int(spoken[1].speaker_id)==p[1] and spoken[1].intent=="argue","peer did not genuinely reply")
		check(g.get("outcome_kind")=="argument" and int(g.get("outcome_tick",-1))==int(spoken[1].tick),"typed argument result not produced by actual speech")
func model_receipts(w:Object,profile_id:String)->Array:
	var rows:Array=[]
	for r:Dictionary in JSON.parse_string(w.ai_transcript_json()).rows:
		if r.get("profile")==profile_id and r.get("source")=="model":rows.append(r)
	return rows
func assert_no_model_speech(w:Object,actor:int)->void:
	for g:Dictionary in dialogue(w).groups:
		if g.get("kind")!="resident":continue
		check(not (g.get("turns",[]).is_empty() and g.get("events",[]).is_empty()),"empty reserved/failed resident group appeared publicly")
		for t:Dictionary in g.get("turns",[]):
			check(not (t.get("source")=="model" and int(t.get("speaker_id",0))==actor),"missing public speech fabricated a model turn")
func missing_speech(ep:String)->void:
	var blank=world(ep,true)
	check(blank.set_ai_performance_preset(0).is_empty(),"missing speech fixture manual-only")
	var pair:=stable_pair(blank,ep)
	resident_profile(blank,ep,"resident-missing-first",pair[0],1)
	check(blank.trigger_ai_agent(1,pair[0]).is_empty(),"claimed resident missing-speech request")
	await drain_resident(blank,1)
	blank.advance_ticks(2)
	var rows:=model_receipts(blank,"resident-missing-first")
	check(rows.size()==1,"missing speech action receipt absent")
	if rows.size()==1:
		var receipt:Dictionary=rows[0]
		check(receipt.get("response_received")==true and receipt.get("dialogue_outcome")=="no_speech" and receipt.get("status")=="applied" and receipt.get("error_kind")==null and JSON.parse_string(str(receipt.get("response")))=={"action":"social","choice":"flee"},"legal withdrawal must apply independently of absent public speech")
	check(JSON.parse_string(blank.snapshot_json()).civilization.history.any(func(row):return row.model and row.action=="flee" and int(row.actor)==pair[0]),"missing-speech withdrawal had no real native effect")
	assert_no_model_speech(blank,pair[0])
	check(request_count(blank)==1,"missing first sentence sent retry/extra HTTP")
	var missed=world(ep,true)
	check(missed.set_ai_performance_preset(0).is_empty(),"missing reply fixture manual-only")
	pair=stable_pair(missed,ep)
	resident_profile(missed,ep,"resident-missing-opener",pair[0],2)
	resident_profile(missed,ep,"resident-missing-peer",pair[1],1)
	check(missed.trigger_ai_agent(1,pair[0]).is_empty(),"genuine opening sentence request")
	await drain_resident(missed,1)
	var g:=first_resident_group(missed,pair[0],"greet")
	check(exact_peer(g,pair[0])==pair[1],"missing-reply pair mismatch")
	check(missed.trigger_ai_agent(1,pair[0]).is_empty(),"ordinary action independent of waiting")
	await drain_resident(missed,2)
	check(missed.trigger_ai_agent(1,pair[1]).is_empty(),"expected peer request without speech")
	await drain_resident(missed,3)
	g=first_resident_group(missed,pair[0],"greet")
	var model_lines:=0
	for t:Dictionary in g.get("turns",[]):
		if t.get("source")=="model":
			model_lines+=1
			check(int(t.get("speaker_id",0))==pair[0] and t.get("text_zh")=="今天忙完了嗎？","fake peer line or earlier authentic sentence lost")
	check(model_lines==1 and g.get("conversation_end_reason")=="no_speech","existing genuine conversation must end honestly without fabricated response")
	rows=model_receipts(missed,"resident-missing-peer")
	check(rows.size()==1 and rows[0].get("dialogue_outcome")=="no_speech" and rows[0].get("status")=="accepted" and rows[0].get("response_received")==true,"legal wait with missing reply was not separately recorded")
	var opener_rows:=model_receipts(missed,"resident-missing-opener")
	check(opener_rows.size()==2 and opener_rows[0].get("dialogue_outcome")=="speech_supplied" and opener_rows[1].get("dialogue_outcome")==null,"ordinary action classified as dialogue or successful speech not recorded")
	assert_no_model_speech(missed,pair[1])
	check(not missed.ai_transcript_json().contains("今天忙完了嗎？"),"raw transcript exposed same-generation quoted speech")
	check(request_count(missed)==3,"missing peer sentence sent retry/extra HTTP")
	if failures.is_empty():print("GENESIS_RESIDENT_REAL_SPEECH_BOUNDARY_OK")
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
	check(first.size()==1 and first[0].status=="diplomacy_proposed","first proposal must remain a typed proposal before formal deliberation")
	var pact:=linked_pact(w)
	var pact_id:=str(pact.get("intent_id",""))
	var exact_target:=int(pact.get("intent_action",{}).get("target",0))
	check(not pact_id.is_empty() and exact_target==2 and pact.get("source")=="native" and pact.get("intent_trigger")=="civic","exact native Pact intent missing")
	check(pact.get("intent_action")=={"actor":1.0,"target":2.0,"kind":"pact"} and pact.get("events",[]).is_empty() and relation_status(w,1,exact_target)=="neutral","Pact changed relation before actual discussion")
	var first_receipt:Dictionary={}
	if first.size()==1:
		for row:Dictionary in JSON.parse_string(w.ai_transcript_json()).rows:
			if str(row.get("id",""))==str(first[0].id).trim_prefix("model:"):first_receipt=row
	check(first_receipt.get("status")=="diplomacy_proposed" and int(first_receipt.get("actor_id",0))==1 and first_receipt.get("response_received")==true,"exact proposal receipt not exposed")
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
	# The real East Faith action changes native stance before bilateral consent;
	# this example must honor the refusal rather than claim a Pact succeeded.
	for i in range(30):
		pact=linked_pact(w,pact_id)
		if pact.get("meeting_state") in ["confirmed","declined","cancelled","expired","rejected"]:break
		check(relation_status(w,1,exact_target)=="neutral","ambient Pact changed relation before native confirmation")
		w.advance_ticks(1)
	check(pact.get("meeting_state")=="declined" and pact.get("turns",[]).size()==4 and pact.get("turns",[])[-1].get("intent")=="reject" and pact.get("events",[]).is_empty() and relation_status(w,1,exact_target)=="neutral","actual peer refusal was not retained as a no-settlement result")
	check(request_count(w)==3,"ambient native Pact sent additional model requests")
	# Independent native Pact with no peer model or stance-changing action;
	# demonstrate an actual agreement, rather than weakening the refusal test.
	var native_world=world(ep,true)
	profile(native_world,ep,"native-pact","dialogue-native-pact",1)
	await drain(native_world,1)
	pact=linked_pact(native_world)
	pact_id=str(pact.get("intent_id",""))
	exact_target=int(pact.get("intent_action",{}).get("target",0))
	check(not pact_id.is_empty() and exact_target==2 and pact.get("events",[]).is_empty() and relation_status(native_world,1,exact_target)=="neutral","native confirmation fixture changed relation before discussion")
	for i in range(30):
		pact=linked_pact(native_world,pact_id)
		if pact.get("meeting_state")=="confirmed":break
		check(relation_status(native_world,1,exact_target)=="neutral","native relation changed before confirmation")
		check(native_world.advance_ticks(1)==1,"native Pact world stalled")
	var formal_turns:Array=pact.get("turns",[])
	var formal_events:Array=pact.get("events",[])
	check(pact.get("source")=="native" and pact.get("meeting_state")=="confirmed" and formal_turns.size()==5 and formal_events.size()==1,"formal Pact did not finish exactly one native settlement")
	if formal_turns.size()==5 and formal_events.size()==1:
		var expected_intents:=["reason","response","clarify","confirm","confirm"]
		for i in range(5):
			var t:Dictionary=formal_turns[i]
			check(t.source=="native" and int(t.speaker_id)==(1 if i%2==0 else exact_target) and t.intent==expected_intents[i] and t.facts.get("stock") is Dictionary,"formal native speaker, decision, or evidence mismatch")
			if i>0:check(int(t.tick)>int(formal_turns[i-1].tick),"native discussion did not advance across ticks")
		var result:Dictionary=formal_events[0].get("native_event",{})
		var event:Dictionary=result.get("kind",{}).get("event",{})
		check(formal_events[0].get("intent_id")==pact_id and event.get("type")=="changed" and event.get("origin")=="local_rules" and event.get("action")==pact.get("intent_action") and event.get("from")=="neutral" and event.get("to")=="allied" and int(result.get("tick",-1))>=int(formal_turns[-1].tick),"exact linked native result is false or precedes discussion")
	check(relation_status(native_world,1,exact_target)=="allied" and request_count(native_world)==1,"native settlement did not change exact relation or dispatched extra HTTP")
	print("GENESIS_DIALOGUE_NATIVE_PACT_OK intent=",pact_id," turns=",formal_turns.size()," events=",formal_events.size())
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
	await reciprocal_residents(ep)
	await missing_speech(ep)
	# Optional native capture of the actual tribe fixture (not real LLM inference).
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
