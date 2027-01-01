extends SceneTree
## Presentation fixture only; does not represent actual simulation or model output.
var failures:Array[String]=[]
var count:=0
var app:Control
func _initialize() -> void: _run.call_deferred()
func check(ok:bool,why:String) -> void:
	count+=1
	if not ok: failures.append(why)
func settle() -> void:
	for i in range(8):await process_frame
func fixture() -> Dictionary:
	return {"enabled":true,"revision":"1","groups":[
		{"id":"alpha","title_zh":"河谷相談","title_en":"Valley talk","kind":"tribe","participants":[{"kind":"tribe","id":1},{"kind":"resident","id":2}],"turns":[
			{"id":"a1","source":"native","speaker_kind":"resident","speaker_id":2,"tick":11,"text_zh":"這裡需要食物。","text_en":"We need food.","intent":"food","proposal":"","status":"native","error":""},
			{"id":"a2","source":"model","speaker_kind":"tribe","speaker_id":1,"tick":12,"text_zh":"先去找食物。","text_en":"先去找食物。","intent":"request_help","proposal":"{\"action\":\"civilization\",\"choice\":\"trade\"}","status":"queued","error":"","facts":{"actor":{"kind":"tribe","id":1,"food_stock":8},"peer":{"kind":"resident","id":2,"hunger":72,"energy":45}}}],
			"events":[{"tick":14,"text_zh":"附近出現樹果。","text_en":"Berries appeared nearby."}]},
		{"id":"beta","title_zh":"營地談話","title_en":"Camp talk","kind":"resident","participants":[{"kind":"resident","id":3}],"turns":[{"id":"b1","source":"native","speaker_kind":"resident","speaker_id":3,"tick":13,"text_zh":"該休息了。","text_en":"Time to rest.","intent":"rest","proposal":"","status":"native","error":""}],"events":[]}]}
func node(view:Node,id:String) -> Node:return view.find_child(id,true,false)
func _run() -> void:
	root.size=Vector2i(1920,1080)
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://dialogue-ui-fixture.cfg"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	var win=app.ai_transcript_window
	var panel=node(win,"DialogueViewPanel")
	check(panel!=null,"missing read-only dialogue view")
	if panel==null:_finish();return
	win.show()
	win.refresh()
	win._set_dialogue_view(true)
	panel.set_data(fixture(),123)
	await settle()
	var list=node(panel,"DialogueViewList") as ItemList
	var search=node(panel,"DialogueViewSearch") as LineEdit
	var filter=node(panel,"DialogueViewSource") as OptionButton
	var pause=node(panel,"DialogueViewPause") as CheckButton
	var chat=node(panel,"DialogueViewChat") as Control
	var evidence=node(panel,"DialogueViewEvidence") as Control
	check(list.item_count==2,"fixture groups missing")
	list.select(0)
	list.item_selected.emit(0)
	await settle()
	check(panel.selected_group()=="alpha","group selection missing")
	check(chat.find_child("DialogueTurn_a1",true,false)!=null and chat.find_child("DialogueTurn_a2",true,false)!=null,"speech turns missing")
	check(panel.selected_turn()=="a2","latest turn evidence not selected")
	check(panel.evidence_text().contains("交換物資" if app.chinese else "Trade resources") and panel.evidence_text().contains("14"),"proposal and observed event unavailable")
	check(panel.evidence_text().contains("8") and panel.evidence_text().contains("72") and panel.evidence_text().contains("45"),"native dispatch facts missing")
	check(panel.evidence_text().contains("請求協助" if app.chinese else "Request help"),"closed intent not localized")
	panel._select_turn("a1")
	var updated=fixture()
	updated.groups[0].turns[1].status="executed"
	panel.set_data(updated,123)
	await settle()
	check(panel.selected_turn()=="a1","live update lost manually selected earlier turn")
	filter.select(1)
	filter.item_selected.emit(1)
	await settle()
	check(list.item_count==1 and chat.find_child("DialogueTurn_a1",true,false)==null and chat.find_child("DialogueTurn_a2",true,false)!=null,"model filter includes native")
	filter.select(2)
	filter.item_selected.emit(2)
	await settle()
	check(list.item_count==2 and chat.find_child("DialogueTurn_a2",true,false)==null,"native filter includes model")
	filter.select(0)
	filter.item_selected.emit(0)
	search.text="Camp" if not app.chinese else "營地"
	search.text_changed.emit(search.text)
	await settle()
	check(list.item_count==1 and panel.selected_group()=="beta","search not applied")
	search.clear()
	search.text_changed.emit("")
	pause.button_pressed=true
	var newer=fixture()
	newer.revision="2"
	newer.groups[1].turns.append({"id":"b2","source":"native","speaker_kind":"resident","speaker_id":3,"tick":15,"text_zh":"找到營火。","text_en":"Found a campfire.","intent":"rest","proposal":"","status":"native","error":""})
	panel.set_data(newer,123)
	await settle()
	check(panel.selected_group()=="beta" and panel.selected_turn()=="b1" and chat.find_child("DialogueTurn_b2",true,false)!=null,"pause should keep selection while displaying newer data")
	var categories:Array[Button]=[]
	for id in ["DialogueCategoryAll","DialogueCategoryResident","DialogueCategoryMeeting"]:
		var button:=node(panel,id) as Button
		check(button!=null,"missing dialogue category "+id)
		if button!=null:categories.append(button)
	if categories.size()==3:
		var combined:=fixture()
		combined.groups[1].turns.append({"id":"bmodel","source":"model","speaker_kind":"resident","speaker_id":3,"tick":16,"text_zh":"模型居民回覆","text_en":"Resident model answer","intent":"rest","status":"recorded","facts":{"private_fixture":8}})
		combined.groups.append({"id":"pending-category","title_zh":"待開會議","title_en":"Pending conference","kind":"meeting","meeting_state":"awaiting_reply","participants":[{"kind":"tribe","id":1},{"kind":"tribe","id":2}],"turns":[],"events":[]})
		combined.groups.append({"id":"spoken-meeting","title_zh":"正在商議","title_en":"Active conference","kind":"meeting","meeting_state":"discussing","participants":[{"kind":"tribe","id":1},{"kind":"tribe","id":2}],"turns":[{"id":"m1","source":"model","speaker_kind":"tribe","speaker_id":1,"tick":17,"text_zh":"會議提案","text_en":"Meeting proposal","intent":"propose","status":"recorded"}],"events":[]})
		panel.set_data(combined,123)
		await settle()
		check(list.item_count==4 and panel.selected_group()=="beta","all category must retain all groups and selected resident")
		categories[1].pressed.emit()
		await settle()
		check(list.item_count==1 and panel.selected_group()=="beta","resident category misclassified tribe or meeting")
		filter.select(1)
		filter.item_selected.emit(1)
		await settle()
		check(list.item_count==1 and panel.selected_turn()=="bmodel" and chat.find_child("DialogueTurn_b1",true,false)==null,"resident category must intersect model source")
		search.text="Time to rest" if not app.chinese else "該休息了"
		search.text_changed.emit(search.text)
		await settle()
		check(list.item_count==0 and panel.selected_group().is_empty() and panel.selected_turn().is_empty() and not panel.evidence_text().contains("Tick 16"),"empty combined filters left stale selection/evidence")
		search.clear()
		search.text_changed.emit("")
		filter.select(0)
		filter.item_selected.emit(0)
		categories[2].grab_focus()
		await settle()
		check(categories[2].has_focus(),"meeting category not keyboard focusable")
		var event:=InputEventAction.new()
		event.action="ui_accept"
		event.pressed=true
		win.push_input(event,true)
		await process_frame
		event=event.duplicate() as InputEventAction
		event.pressed=false
		win.push_input(event,true)
		await settle()
		check(list.item_count==2 and panel.selected_group()=="pending-category" and panel.selected_turn().is_empty(),"keyboard meeting category excludes ordinary tribe or fabricates pending turn")
		check(panel.evidence_text().contains("Awaiting reply" if not app.chinese else "等待回覆"),"meeting pending state lost under category")
		filter.select(2)
		filter.item_selected.emit(2)
		await settle()
		check(list.item_count==0 and panel.selected_group().is_empty() and panel.selected_turn().is_empty() and not panel.evidence_text().contains("Awaiting reply" if not app.chinese else "等待回覆"),"native source must exclude empty/model-only meetings and clear evidence")
		filter.select(1)
		filter.item_selected.emit(1)
		search.text="spoken-meeting"
		search.text_changed.emit(search.text)
		await settle()
		check(list.item_count==1 and panel.selected_group()=="spoken-meeting" and panel.selected_turn()=="m1","meeting + model + search intersection")
		var original_language:bool=app.chinese
		app._toggle_language()
		await settle()
		check(categories[2].button_pressed and list.item_count==1 and panel.selected_group()=="spoken-meeting","language change lost meeting category/selection")
		if app.chinese!=original_language:app._toggle_language()
		await settle()
		search.clear()
		search.text_changed.emit("")
		filter.select(0)
		filter.item_selected.emit(0)
		categories[0].pressed.emit()
		panel.set_data(newer,123)
		search.text="Camp" if not app.chinese else "營地"
		search.text_changed.emit(search.text)
		await settle()
		search.clear()
		search.text_changed.emit("")
		await settle()
		var registry=app.debug_mcp.reg
		registry.lookup()
		for id in ["DialogueCategoryAll","DialogueCategoryResident","DialogueCategoryMeeting"]:
			check(not registry.types.has(id) and not registry.run("invoke",{"id":id}).ok and not registry.run("get",{"id":id}).ok,"private transcript category unexpectedly exposed through MCP")

	for zh in [true,false]:
		if app.chinese!=zh:app._toggle_language()
		await settle()
		panel.set_data(newer,123)
		if categories.size()==3:
			check(categories[0].text==("全部" if zh else "All") and categories[1].text==("居民" if zh else "Residents") and categories[2].text==("外交會議" if zh else "Diplomatic meetings"),"category bilingual captions")
		for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
			win.size=dims
			for px in [12,22,32]:
				app._set_hud_font_size(px)
				win._resize()
				await settle()
				check(panel.layout_is_usable(),"layout failed "+str([zh,dims,px]))
				var visible:=Rect2(Vector2.ZERO,win.size).grow(2)
				for widget in [win._close,win._raw_button,win._dialogue_button,search,filter,pause]+categories:
					check(widget.is_visible_in_tree() and visible.encloses(widget.get_global_rect()),"header/filter clipped "+str([widget.name,zh,dims,px,widget.get_global_rect()]))
				if panel._compact:
					panel._select_page(1)
					await settle()
					check(chat.is_visible_in_tree() and visible.encloses(chat.get_global_rect()),"compact chat unavailable")
					panel._select_page(2)
					await settle()
					check(evidence.is_visible_in_tree() and visible.encloses(evidence.get_global_rect()),"compact evidence unavailable")
					panel._select_page(0)
				check(list.item_count==2 and panel.selected_group()=="beta","resize changed selected conversation")
	if DisplayServer.get_name()!="headless" and not OS.get_cmdline_user_args().is_empty():
		if not app.chinese:app._toggle_language()
		app._set_hud_font_size(22)
		win.size=Vector2i(1920,1080)
		list.select(0)
		list.item_selected.emit(0)
		win._resize()
		await settle()
		await RenderingServer.frame_post_draw
		var shot: Image=win.get_texture().get_image()
		check(shot!=null and not shot.is_empty() and shot.save_png(OS.get_cmdline_user_args()[0])==OK,"native fixture screenshot")

	# Pending meeting must appear before anyone actually speaks; no fabricated turn.
	var pending={"id":"meeting-pending","title_zh":"外交會議","title_en":"Diplomatic meeting","kind":"meeting","meeting_state":"awaiting_reply","meeting_reason":"", "participants":[{"kind":"tribe","id":1},{"kind":"tribe","id":2}],"turns":[],"events":[]}
	for zh in [true,false]:
		if app.chinese!=zh:app._toggle_language()
		await settle()
		pause.button_pressed=false
		panel.set_data({"enabled":true,"groups":[pending]},123)
		await settle()
		check(list.item_count==1 and panel.selected_group()=="meeting-pending","pending empty meeting omitted")
		check(list.item_count==1 and list.get_item_text(0).contains("等待回覆" if zh else "Awaiting reply"),"meeting state not localized")
		check(panel.evidence_text().contains("等待回覆" if zh else "Awaiting reply"),"meeting state missing in evidence")
		check(panel.selected_turn().is_empty(),"pending meeting fabricated a turn")
	# Technical failures must never be presented as a diplomatic choice or
	# fabricated speech, even with legacy phase values. A retry stays active.
	var meeting_cases=[
		["participant_deferred","deferred","與會者延期","Participant deferred"],
		["model_no_response","deferred","模型未回覆","No model response"],
		["model_timeout","deferred","模型回覆逾時","Model response timed out"],
		["model_response_invalid","deferred","模型回覆不符合規格","Invalid model response"],
		["attempt_limit","no_consensus","已達派發次數上限","Dispatch limit reached"],
		["invalid_meeting_intent","deferred","無效會議回覆","Invalid meeting response"],
		["invalid_acceptor","broken","無效會議回覆","Invalid meeting response"],
		["invalid_confirmation","broken","無效會議回覆","Invalid meeting response"],
		["deadline","expired","會議期限已到","Meeting deadline elapsed"],
		["retry_invalid_response","discussing","補問中","Retry pending"]
	]
	for zh in [true,false]:
		if app.chinese!=zh:app._toggle_language()
		await settle()
		for item in meeting_cases:
			var row:Dictionary=pending.duplicate(true)
			row.reason=item[0]
			row.meeting_state=item[1]
			row.attempts_dispatched=1
			row.attempts_remaining=11
			panel.set_data({"enabled":true,"groups":[row]},123)
			await settle()
			var expected:String=item[2] if zh else item[3]
			var label:String=list.get_item_text(0) if list.item_count==1 else ""
			var meeting_evidence:String=panel.evidence_text()
			check(label.contains(expected),"meeting reason omitted from caption: "+str([zh,item[0]]))
			check(meeting_evidence.contains(expected),"meeting reason omitted from evidence: "+str([zh,item[0]]))
			check(panel.selected_turn().is_empty(),"technical outcome fabricated a turn")
			check(meeting_evidence.contains("模型派發：1 次 · 剩餘 11 次" if zh else "Model dispatches: 1 · 11 remaining"),"native dispatch evidence omitted")
			if item[0]!="participant_deferred":
				check(not label.contains("延期" if zh else "Deferred") and not label.contains("決裂" if zh else "Breakdown"),"technical outcome mislabeled as diplomatic choice: "+str([zh,item[0]]))
				check(not meeting_evidence.contains("延期" if zh else "Deferred") and not meeting_evidence.contains("決裂" if zh else "Breakdown"),"technical evidence mislabeled as diplomatic choice: "+str([zh,item[0]]))
			if item[0]=="retry_invalid_response":
				check(label.contains("討論中" if zh else "Discussing"),"retry hides active meeting state")
	var raw_fixture={"id":"stale-fixture","actor_kind":"tribe","actor_id":1,"tick":100,"evaluated_tick":251,"observation_age_ticks":151,"response_received":true,"status":"stale","source":"model","model":"fixture","profile":"a","latency_ms":11551,"error_kind":"stale","thinking_strength":"deep","max_output_tokens":512,"timeout_ms":45000,"reasoning_support":"unverified","thinking_enabled":false,"reasoning_budget_applied":null,"available_action_count":3}
	win._set_dialogue_view(false)
	win._filtered=[raw_fixture]
	win._select(0)
	check(win._status.text.contains("251") and win._status.text.contains("151"),"actual evaluated tick/observation age unavailable")
	check(win._status.text.contains("Model replied") or win._status.text.contains("模型已回覆"),"expired model reply not distinguished")
	check(win._status.text.contains("512") and win._status.text.contains("45000") and (win._status.text.contains("Deep") or win._status.text.contains("深度")),"actual request strength/cap/timeout missing")
	check(win._status.text.contains("Ordinary inference") or win._status.text.contains("一般推論"),"unknown capability fabricated thinking support")
	check(win._status.text.contains("expired") or win._status.text.contains("過期"),"public stale cause missing")
	var overrun:=raw_fixture.merged({"error_kind":"output_budget_exceeded","status":"rejected","completion_tokens":535,"reasoning_present":true},true)
	win._filtered=[overrun]
	win._select(0)
	check(win._status.text.contains("512") and win._status.text.contains("535") and (win._status.text.contains("exceeded") or win._status.text.contains("超過")),"reported overshoot distinct from requested cap")
	check(win._status.text.contains("presence only") or win._status.text.contains("僅存在證據"),"reasoning presence not separately shown")
	win._filtered=[{"id":"wait-fixture","actor_kind":"tribe","actor_id":1,"tick":101,"status":"local_rules","source":"local_rules","error_kind":"no_available_actions"}]
	win._select(0)
	check(win._status.text.contains("without inference") or win._status.text.contains("不發送推論"),"plural no-available-actions reason missing")
	panel.set_data({"enabled":false,"groups":[]},124)
	await settle()
	check(list.item_count==0 and panel.selected_group().is_empty(),"disabled or new world retained old conversation")
	win._set_dialogue_view(false)
	check(win._panes.visible and not panel.visible,"old raw view unavailable")
	win.close()
	_finish()
func _finish() -> void:
	for why in failures:push_error("DIALOGUE_UI_FAIL "+why)
	print("GENESIS_DIALOGUE_UI_CHECKS ",count," FAILURES ",failures.size())
	if failures.is_empty():print("GENESIS_DIALOGUE_UI_OK")
	quit(0 if failures.is_empty() else 1)
