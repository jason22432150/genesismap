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
		["agenda_stalled","no_consensus","議題未能推進","Agenda stalled"],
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
	# A status-only update must refresh the sticky conversation header even
	# with zero speech, or identical speech and auto-scroll held.
	var agenda=node(panel,"DialogueMeetingAgenda") as Label
	var result_header=node(panel,"DialogueMeetingResult") as Label
	check(agenda!=null and result_header!=null,"missing visible meeting agenda/result header")
	if agenda!=null and result_header!=null:
		for zh in [true,false]:
			if app.chinese!=zh:app._toggle_language()
			await settle()
			panel._select_page(1)
			var stage_rows=[
				["opening","開場","Opening"],["discussion","討論","Discussion"],
				["proposal","提案","Proposal"],["confirmation","確認","Confirmation"],
				["result","結果","Result"]
			]
			var meeting:Dictionary=pending.duplicate(true)
			# The exact native agenda wins over legacy phase aliases.
			for stage in stage_rows:
				meeting.agenda_stage=stage[0]
				meeting.meeting_state="discussing"
				panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
				await settle()
				check(agenda.is_visible_in_tree() and agenda.text.contains("【"+str(stage[1] if zh else stage[2])+"】"),"native agenda stage missing "+str([zh,stage[0]]))
				check(panel.selected_turn().is_empty(),"agenda created public speech")
			meeting.agenda_stage="result"
			meeting.meeting_state="no_consensus"
			meeting.reason="repeated_discussion"
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(result_header.is_visible_in_tree() and result_header.text.contains("會議結果" if zh else "Meeting result") and result_header.text.contains("討論無進展" if zh else "Discussion stalled"),"terminal reason not visible in conversation")
			check(not result_header.text.contains("決裂" if zh else "Breakdown"),"stalled discussion falsely presented as breakdown")
			meeting.reason="model_timeout"
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(result_header.text.contains("模型回覆逾時" if zh else "Model response timed out"),"same speech terminal result not refreshed")
			meeting.agenda_stage="discussion"
			meeting.meeting_state="discussing"
			meeting.reason="retry_invalid_response"
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(result_header.text.contains("補問中" if zh else "Retry pending") and not result_header.text.contains("會議結果" if zh else "Meeting result"),"retry incorrectly presented as terminal")
			meeting.erase("agenda_stage")
			meeting.reason=""
			meeting.meeting_state="awaiting_confirmation"
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(agenda.text.contains("【"+("確認" if zh else "Confirmation")+"】"),"legacy agenda fallback incorrect")
			meeting.agenda_stage="result"
			meeting.meeting_state="no_consensus"
			meeting.reason="repeated_discussion"
			# Confirmed result requires a typed, matching native transition.
			meeting.meeting_state="confirmed"
			meeting.reason="native_confirmed"
			meeting.offer={"agreement":"pact","peer_accepted":true}
			meeting.events=[]
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(result_header.text.contains("原生事件明細未提供" if zh else "Native event details unavailable"),"missing native event guessed agreement")
			for agreement in ["pact","peace"]:
				var from_state:="neutral" if agreement=="pact" else "hostile"
				var to_state:="allied" if agreement=="pact" else "neutral"
				meeting.events=[{"tick":42,"native_event":{"tick":42,"kind":{"type":"diplomacy","event":{"type":"changed","action":{"kind":agreement,"actor":1,"target":2},"origin":"model","from":from_state,"to":to_state}}}}]
				panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
				await settle()
				var expected_result:String=("原生已確認結盟" if zh else "Native alliance confirmed") if agreement=="pact" else ("原生已確認和平" if zh else "Native peace confirmed")
				check(result_header.text.contains(expected_result) and result_header.text.contains("#1") and result_header.text.contains("#2"),"exact native agreement and pair omitted")
				check(result_header.tooltip_text.contains("Tick 42"),"native event tick omitted")
				check(list.get_item_text(0).contains("結盟" if zh else "Alliance") if agreement=="pact" else list.get_item_text(0).contains("和平" if zh else "Peace"),"meeting list omits actual native outcome")
			meeting.events[0].native_event.kind.event.action.target=3
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(result_header.text.contains("原生事件明細未提供" if zh else "Native event details unavailable"),"wrong native pair fabricated meeting result")
			# A native rejection is distinct from a participant declining;
			# only the typed event for the exact pair can substantiate its cause.
			meeting.meeting_state="rejected"
			meeting.reason="native_rejected"
			for rejection in [
				["same_tribe","同一部落","Same tribe"],
				["unknown_tribe","部落不存在","Unknown tribe"],
				["extinct","部落已滅亡","Tribe extinct"],
				["cooldown","外交冷卻尚未結束","Diplomatic cooldown active"],
				["invalid_transition","外交條件不符","Diplomatic conditions not satisfied"],
				["relation_limit","外交關係已達上限","Relation limit reached"]
			]:
				meeting.events=[{"tick":61,"native_event":{"tick":61,"kind":{"type":"diplomacy","event":{"type":"rejected","action":{"kind":"pact","actor":1,"target":2},"origin":"model","reason":rejection[0]}}}}]
				panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
				await settle()
				var reject_text:String=rejection[1] if zh else rejection[2]
				check(result_header.text.contains(reject_text) and list.get_item_text(0).contains(reject_text) and panel.evidence_text().contains(reject_text),"typed native rejection omitted "+str([zh,rejection[0]]))
				check(result_header.text.contains("原生結算拒絕" if zh else "Native settlement rejected"),"rejection falsely reported as participant decision")
				check(not result_header.text.contains("原生已確認" if zh else "confirmed"),"rejected native event fabricated agreement")
			meeting.events[0].native_event.kind.event.action.target=3
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(result_header.text.contains("原生拒絕原因未提供" if zh else "Native rejection reason unavailable"),"mismatched native rejection reason guessed")
			meeting.events=[]
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(result_header.text.contains("原生拒絕原因未提供" if zh else "Native rejection reason unavailable"),"missing native rejection reason guessed")
			# Preflight can provide a typed native cause without a settlement event.
			meeting.native_rejection="invalid_transition"
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(result_header.text.contains("原生預檢拒絕" if zh else "Native preflight rejected") and result_header.text.contains("外交條件不符" if zh else "Diplomatic conditions not satisfied"),"typed preflight rejection mislabeled as settlement")
			meeting.meeting_state="awaiting_confirmation"
			meeting.agenda_stage="confirmation"
			meeting.reason="waiting_for_native_cooldown"
			meeting.native_rejection="cooldown"
			meeting.native_current_tick=61
			meeting.native_ready_tick=90
			meeting.native_wait_remaining_ticks=29
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(result_header.text.contains("等待外交冷卻" if zh else "Waiting for diplomatic cooldown") and not result_header.text.contains("會議結果" if zh else "Meeting result"),"native cooldown misreported as terminal")
			check(result_header.tooltip_text.contains("61") and result_header.tooltip_text.contains("90") and result_header.tooltip_text.contains("29") and panel.evidence_text().contains("61") and panel.evidence_text().contains("90") and panel.evidence_text().contains("29"),"native wait exact ticks unavailable")
			check(list.get_item_text(0).contains("等待外交冷卻" if zh else "Waiting for diplomatic cooldown") and panel.selected_turn().is_empty(),"native cooldown missing from list or fabricated speech")
			meeting.erase("native_rejection")
			meeting.erase("native_current_tick")
			meeting.erase("native_ready_tick")
			meeting.erase("native_wait_remaining_ticks")
			meeting.agenda_stage="result"
			meeting.events=[]
			meeting.erase("offer")
			meeting.meeting_state="no_consensus"
			meeting.reason="repeated_discussion"
			# Presentation never truncates authoritative speech, even beyond twelve.
			meeting.attempts_limit=48
			meeting.deadline_seconds=720
			for i in range(48):
				meeting.turns.append({"id":"long%d"%i,"source":"model","speaker_kind":"tribe","speaker_id":1+i%2,"tick":i,"text_zh":"公開發言%d"%i,"text_en":"Public speech %d"%i,"intent":"discuss","status":"recorded"})
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},123)
			await settle()
			check(node(panel,"DialogueTurn_long47")!=null and panel.selected_turn()=="long47","long meeting transcript dropped tail")
			meeting.source="model"
			var referenced:Dictionary=meeting.turns[0]
			meeting.correction={"reason":"repeated_speech","prior_turn":1,"prior_speaker_id":referenced.speaker_id,"prior_tick":referenced.tick,"prior_intent":referenced.intent,"required_task":"reply_to_invitation"}
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},124)
			await settle()
			check(result_header.tooltip_text.contains("重複第 1 輪" if zh else "Repeated turn 1") and panel.evidence_text().contains("未計為發言" if zh else "not counted as speech"),"exact correction receipt missing from result/evidence")
			meeting.correction.prior_speaker_id=999
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},125)
			await settle()
			check(not result_header.tooltip_text.contains("重複第 1 輪" if zh else "Repeated turn 1"),"unlinked correction presented as verified")
			meeting.erase("correction")
			panel.set_data({"enabled":true,"groups":[meeting.duplicate(true)]},126)
			await settle()
			check(panel.evidence_text().contains("本場派發上限：48 次 · 期限 720 秒" if zh else "Meeting dispatch limit: 48 · 720-second deadline"),"actual meeting frozen limit and deadline missing")
			for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
				win.size=dims
				for px in [12,22,32]:
					app._set_hud_font_size(px)
					win._resize()
					panel._select_page(1)
					await settle()
					var visible:=Rect2(Vector2.ZERO,win.size).grow(2)
					check(agenda.is_visible_in_tree() and visible.encloses(agenda.get_global_rect()),"agenda outside window "+str([zh,dims,px]))
					check(agenda.tooltip_text.contains("開場" if zh else "Opening") and agenda.tooltip_text.contains("結果" if zh else "Result"),"complete agenda unavailable at viewport "+str([zh,dims,px]))
					check(result_header.is_visible_in_tree() and visible.encloses(result_header.get_global_rect()),"result outside window "+str([zh,dims,px]))
					check(chat.size.y>=44 and visible.encloses(chat.get_global_rect()),"sticky agenda clips conversation "+str([zh,dims,px]))
			panel.set_data(fixture(),123)
			await settle()
			check(not agenda.is_visible_in_tree() and not result_header.is_visible_in_tree(),"resident/general conversation retained meeting header")
	# Ordinary group captions derive only from typed native outcome and lifecycle.
	var ordinary_header=node(panel,"DialogueOrdinaryStatus") as Label
	check(ordinary_header!=null,"missing ordinary conversation status in chat")
	for zh in [true,false]:
		if app.chinese!=zh:app._toggle_language()
		await settle()
		categories[1].pressed.emit()
		filter.select(0)
		filter.item_selected.emit(0)
		panel._select_page(1)
		var ordinary:Dictionary=fixture().groups[1].duplicate(true)
		ordinary.id="ordinary-outcome"
		ordinary.title_zh="居民 3 ↔ 居民 4"
		ordinary.title_en="Resident 3 ↔ Resident 4"
		ordinary.participants=[{"kind":"resident","id":3},{"kind":"resident","id":4}]
		# A word in speech/proposal alone is never proof of an outcome.
		ordinary.turns[0].text_zh="戰鬥、交易、拒絕"
		ordinary.turns[0].text_en="Fight, trade, decline"
		ordinary.turns[0].proposal=JSON.stringify({"action":"civilization","choice":"trade"})
		ordinary.conversation_state="ambient"
		for item in [
			["conversation","交談","Conversation"],["argument","爭執","Argument"],
			["decline","拒絕／分歧","Decline / disagreement"],["help","求助","Request for help"],
			["trade","交易意圖","Trade intent"],["fight","戰鬥（已觀察）","Fight (observed)"]
		]:
			ordinary.outcome_kind=item[0]
			ordinary.outcome_tick=91 if item[0]!="conversation" else null
			panel.set_data({"enabled":true,"groups":[ordinary.duplicate(true)]},123)
			await settle()
			var expected_outcome:String=item[1] if zh else item[2]
			check(list.item_count==1 and list.get_item_text(0).begins_with(expected_outcome),"typed ordinary outcome missing from title "+str([zh,item[0]]))
			check(panel.evidence_text().contains(expected_outcome),"typed ordinary outcome missing in evidence "+str([zh,item[0]]))
			if ordinary_header!=null:
				check(ordinary_header.is_visible_in_tree() and ordinary_header.text.contains(expected_outcome),"ordinary outcome omitted from chat")
			if item[0]!="fight":
				check(not list.get_item_text(0).contains("戰鬥（已觀察）" if zh else "Fight (observed)"),"speech or intent falsely labeled combat")
			if item[0] in ["argument","decline","help","trade"]:
				check(panel.evidence_text().contains("公開意圖" if zh else "Public intent"),"ordinary public intent mislabeled actual action")
			if item[0]=="fight":
				check(list.get_item_text(0).contains("91") and panel.evidence_text().contains("91"),"actual combat tick omitted")
		ordinary.outcome_kind="fight"
		ordinary.outcome_tick=null
		panel.set_data({"enabled":true,"groups":[ordinary.duplicate(true)]},123)
		await settle()
		check(not list.get_item_text(0).contains("戰鬥（已觀察）" if zh else "Fight (observed)"),"missing combat tick fabricated observed fight")
		ordinary.outcome_kind="conversation"
		ordinary.outcome_tick=null
		ordinary.turns=[]
		ordinary.conversation_state="awaiting_model"
		panel.set_data({"enabled":true,"groups":[ordinary.duplicate(true)]},123)
		await settle()
		check(list.item_count==1 and panel.selected_turn().is_empty(),"empty real waiting conversation omitted or synthesized speech")
		if list.item_count==1:
			check(list.get_item_text(0).contains("等待模型回覆" if zh else "Awaiting model reply"),"waiting model title omitted")
		check(panel.evidence_text().contains("等待模型回覆" if zh else "Awaiting model reply"),"waiting model evidence omitted")
		filter.select(1)
		filter.item_selected.emit(1)
		await settle()
		check(list.item_count==0,"empty ordinary group fabricated Model source")
		filter.select(2)
		filter.item_selected.emit(2)
		await settle()
		check(list.item_count==0 and (ordinary_header==null or not ordinary_header.is_visible_in_tree()),"empty ordinary group fabricated Native source or retained status")
		filter.select(0)
		filter.item_selected.emit(0)
		await settle()
		for lifecycle in [["awaiting_native",null,"等待原生回覆","Awaiting native reply"],["awaiting_receipt",null,"等待原生結算","Awaiting native receipt"],["closed","departed","已離開","Departed"],["closed","expired","已逾期","Expired"],["closed","superseded","已轉換交談","Switched conversations"],["closed","context_changed","處境改變","Situation changed"],["closed","urgent","緊急狀態","Urgent situation"],["closed","revoked","授權撤銷","Authorization revoked"],["closed","model_failed","模型未完成回覆","Model reply incomplete"],["closed","no_speech","未提供公開發言","No public speech"],["closed","invalid_speech","公開發言無效","Invalid public speech"],["closed","no_new_speech","沒有新的公開發言","No new public speech"],["closed","model_unavailable","模型無法回覆","Model unavailable"],["closed","not_dispatched","未派發模型請求","Model request not dispatched"],["closed","combat","戰鬥中止交談","Conversation interrupted by combat"],["closed","completed","已結束","Completed"]]:
			ordinary.conversation_state=lifecycle[0]
			ordinary.conversation_end_reason=lifecycle[1]
			panel.set_data({"enabled":true,"groups":[ordinary.duplicate(true)]},123)
			await settle()
			var expected_state:String=lifecycle[2] if zh else lifecycle[3]
			if lifecycle[0]=="closed":
				check(list.item_count==0 and panel.selected_group().is_empty(),"closed resident without any speech listed as a conversation "+str([zh,lifecycle[1]]))
				# A genuine previous utterance must survive terminal failures.
				var spoken:Dictionary=ordinary.duplicate(true)
				spoken.turns=fixture().groups[1].turns.duplicate(true)
				panel.set_data({"enabled":true,"groups":[spoken]},123)
				await settle()
				check(list.item_count==1 and list.get_item_text(0).contains(expected_state) and panel.evidence_text().contains(expected_state),"actual speech lost terminal reason "+str([zh,lifecycle[1]]))
				check(panel.selected_turn()=="b1" and node(panel,"DialogueTurn_b1")!=null,"actual resident speech lost on terminal state")
			else:
				check(list.item_count==1 and list.get_item_text(0).contains(expected_state) and panel.evidence_text().contains(expected_state),"ordinary state not visible "+str([zh,lifecycle[0],lifecycle[1]]))
				check(panel.selected_turn().is_empty(),"ordinary lifecycle manufactured speech")
		# Same residents, distinct encounters; source history without a generation stays separate.
		var first:=fixture().groups[1].duplicate(true) as Dictionary
		first.merge({"id":"resident:13:17:42","pair_id":"resident:13:17","generation":"42","conversation_state":"closed","conversation_end_reason":"departed","outcome_kind":"help","outcome_tick":13},true)
		var second:=first.duplicate(true)
		second.merge({"id":"resident:13:17:43","generation":"43","conversation_end_reason":"expired","outcome_kind":"conversation","outcome_tick":null},true)
		second.turns[0].id="later"
		var legacy:=first.duplicate(true)
		legacy.merge({"id":"resident:13:17","generation":null,"conversation_state":"ambient","conversation_end_reason":null},true)
		legacy.turns[0].id="legacy"
		legacy.turns[0].source="model"
		legacy.turns[0].text_zh="交易記錄：果子換木材。"
		legacy.turns[0].text_en="Our transaction: berries for wood."
		var stray:=legacy.turns[0].duplicate(true) as Dictionary
		stray.merge({"id":"wire-fields","source":"model","intent":"greet","text_zh":"speech_intent: betray, speech: 你好","text_en":"speech_intent: betray, speech: hello"},true)
		legacy.turns.append(stray)
		panel.set_data({"enabled":true,"groups":[first]},123)
		panel.set_data({"enabled":true,"groups":[second,first,legacy]},123)
		check(list.item_count==3 and panel.selected_group()==first.id and list.get_selected_items()==PackedInt32Array([1]),"refresh must preserve selected encounter")
		check(list.get_item_text(1).contains("42") and list.get_item_text(0).contains("43"),"same-pair encounters must have visible distinct encounter identifiers")
		check(panel.selected_turn()=="b1" and panel.evidence_text().contains("已離開" if zh else "Departed"),"later encounter replaced older outcome")
		list.item_selected.emit(0)
		check(panel.selected_group()==second.id and panel.selected_turn()=="later" and panel.evidence_text().contains("已逾期" if zh else "Expired"),"later encounter not independently selectable")
		list.item_selected.emit(2)
		check(panel.selected_group()==legacy.id and panel.selected_turn()=="legacy" and node(panel,"DialogueTurn_wire-fields")==null,"legacy conversation displayed embedded wire fields or lost genuine speech")
		# Older synthetic status bubbles must not be mistaken for a resident utterance.
		for fake_text in [["（模型未提供發言）","(No model speech supplied)"],["（模型決策未完成，沒有發言）","(Model decision did not complete; no speech)"],["",""]]:
			var missing:Dictionary=ordinary.duplicate(true)
			missing.conversation_state="closed"
			missing.conversation_end_reason="no_speech"
			missing.turns=[{"id":"fake-speech","source":"model","speaker_kind":"resident","speaker_id":4,"tick":92,"text_zh":fake_text[0],"text_en":fake_text[1],"intent":"","status":"executed"}]
			panel.set_data({"enabled":true,"groups":[missing]},123)
			await settle()
			check(list.item_count==0 and panel.selected_group().is_empty(),"legacy no-speech placeholder listed as genuine conversation "+str([zh,fake_text]))
			missing.turns.push_front(fixture().groups[1].turns[0].duplicate(true))
			panel.set_data({"enabled":true,"groups":[missing]},123)
			await settle()
			check(list.item_count==1 and panel.selected_turn()=="b1" and node(panel,"DialogueTurn_fake-speech")==null and node(panel,"DialogueTurn_b1")!=null,"legacy marker rendered as speech or suppressed authentic history")
			filter.select(1)
			filter.item_selected.emit(1)
			await settle()
			check(list.item_count==0,"legacy placeholder invented model utterance through source filter")
			filter.select(0)
			filter.item_selected.emit(0)
			await settle()
		ordinary.turns=fixture().groups[1].turns.duplicate(true)
		ordinary.outcome_kind="argument"
		ordinary.outcome_tick=91
		ordinary.conversation_state="closed"
		ordinary.conversation_end_reason="completed"
		panel.set_data({"enabled":true,"groups":[ordinary.duplicate(true)]},123)
		search.text="爭執" if zh else "Argument"
		search.text_changed.emit(search.text)
		await settle()
		check(list.item_count==1 and panel.selected_group()=="ordinary-outcome","outcome title not searchable within category")
		filter.select(1)
		filter.item_selected.emit(1)
		await settle()
		check(list.item_count==0,"outcome search escaped source filter")
		filter.select(2)
		filter.item_selected.emit(2)
		await settle()
		check(list.item_count==1,"outcome search lost native source match")
		if ordinary_header!=null:
			for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
				win.size=dims
				for px in [12,22,32]:
					app._set_hud_font_size(px)
					win._resize()
					panel._select_page(1)
					await settle()
					var visible:=Rect2(Vector2.ZERO,win.size).grow(2)
					check(ordinary_header.is_visible_in_tree() and visible.encloses(ordinary_header.get_global_rect()),"ordinary status clipped "+str([zh,dims,px]))
					check(chat.size.y>=44 and visible.encloses(chat.get_global_rect()),"ordinary status leaves no chat area "+str([zh,dims,px]))
		search.clear()
		search.text_changed.emit("")
		filter.select(0)
		filter.item_selected.emit(0)
		categories[0].pressed.emit()
	# Typed trade agenda, exact directional terms and actual economy event.
	for zh in [true,false]:
		if app.chinese!=zh:app._toggle_language()
		await settle()
		panel._select_page(1)
		var trade:Dictionary=pending.duplicate(true)
		trade.agenda="trade"
		trade.agenda_stage="proposal"
		trade.meeting_state="proposed"
		trade.offer={"agreement":"trade:wood:10:food:5","proposer":1,"trade_terms":{"offer":"wood","offer_count":10,"request":"food","request_count":5},"peer_accepted":false}
		panel.set_data({"enabled":true,"groups":[trade.duplicate(true)]},123)
		await settle()
		check(list.get_item_text(0).contains("貿易" if zh else "Trade"),"trade agenda omitted")
		trade.offer.token="22"
		trade.turns=[
			{"id":"offer-first","source":"model","speaker_kind":"tribe","speaker_id":2,"intent":"propose","proposal":"trade:food:5:wood:5","proposal_token":"11","tick":92,"status":"recorded","text_zh":"先提案","text_en":"Initial proposal"},
			{"id":"offer-counter","source":"model","speaker_kind":"tribe","speaker_id":1,"intent":"propose","proposal":"trade:wood:10:food:5","proposal_token":"22","counterproposal":true,"tick":93,"status":"recorded","text_zh":"反提案","text_en":"Counterproposal"}
		]
		panel.set_data({"enabled":true,"groups":[trade.duplicate(true)]},123)
		await settle()
		check(panel.evidence_text().contains("反提案 1" if zh else "Counterproposal 1"),"native counterproposal version omitted")
		check(panel.evidence_text().contains("10") and panel.evidence_text().contains("5") and panel.evidence_text().contains("木材" if zh else "Wood") and panel.evidence_text().contains("糧食" if zh else "Food"),"typed directional trade terms omitted")
		trade.agenda_stage="result"
		trade.meeting_state="confirmed"
		trade.reason="native_confirmed"
		trade.events=[{"tick":98,"native_event":{"tick":98,"kind":{"type":"economy","event":{"type":"traded","from":1,"to":2,"offer":"wood","offer_count":10,"request":"food","request_count":5}}}}]
		panel.set_data({"enabled":true,"groups":[trade.duplicate(true)]},123)
		await settle()
		var result_label=node(panel,"DialogueMeetingResult") as Label
		check(result_label.text.contains("貿易已結算" if zh else "Trade settled") and result_label.tooltip_text.contains("Tick 98"),"native completed trade not visible")
		trade.events[0].native_event.kind.event.to=3
		panel.set_data({"enabled":true,"groups":[trade.duplicate(true)]},123)
		await settle()
		check(not result_label.text.contains("貿易已結算" if zh else "Trade settled"),"wrong pair fabricated trade")
		trade.events=[]
		trade.meeting_state="rejected"
		trade.reason="native_rejected"
		trade.trade_rejection={"economy":"not_enough_stock"}
		panel.set_data({"enabled":true,"groups":[trade.duplicate(true)]},123)
		await settle()
		check(result_label.text.contains("庫存不足" if zh else "Insufficient stock") and panel.evidence_text().contains("庫存不足" if zh else "Insufficient stock"),"typed stock failure omitted")
	# R06: presentation consumes the bridge's explicit intent and receipt links.
	# This fixture is not a simulation result and must not infer real speech or
	# a relationship transition from the proposed topic / a generic confirmed flag.
	for zh in [true,false]:
		if app.chinese!=zh:app._toggle_language()
		await settle()
		var formal:Dictionary=pending.duplicate(true)
		formal.id="native-intent:17"
		formal.intent_id="17"
		formal.source="native"
		formal.initiator_source="model"
		formal.intent_trigger="food_dispute"
		formal.intent_action={"kind":"declare_war","actor":1,"target":2}
		formal.agenda="war"
		formal.agenda_stage="warning"
		formal.meeting_state="discussing"
		formal.intent_evidence=[
			{"id":1,"living":8,"hungry":6,"stock":{"food":3,"wood":12,"stone":5,"planks":2},"faith":"sovereignty","policy":"territorial","morale":44,"leader":10,"distance":4,"stance":"defending"},
			{"id":2,"living":11,"hungry":1,"stock":{"food":30,"wood":1,"stone":4,"planks":0},"faith":"hearth","policy":"subsistence","morale":66,"leader":20,"distance":4}
		]
		formal.intent_relation={"a":1,"b":2,"status":"neutral","cooldown_until":90}
		formal.intent_opened_tick=100
		formal.intent_deadline_tick=130
		categories[2].pressed.emit()
		filter.select(2)
		filter.item_selected.emit(2)
		panel.set_data({"enabled":true,"groups":[formal.duplicate(true)]},123)
		await settle()
		var agenda_label=node(panel,"DialogueMeetingAgenda") as Label
		var result_label=node(panel,"DialogueMeetingResult") as Label
		check(list.item_count==1 and panel.selected_group()==formal.id and panel.selected_turn().is_empty(),"pending native agenda absent under native source or invented a turn")
		check(agenda_label.tooltip_text.contains("宣戰" if zh else "War declaration") and agenda_label.tooltip_text.contains("警告" if zh else "Warning"),"fixed war agenda / initial warning missing")
		check(panel.evidence_text().contains("外交意向 #17" if zh else "Diplomatic intent #17") and panel.evidence_text().contains("糧食爭端" if zh else "Food dispute"),"typed intent and trigger missing")
		check(panel.evidence_text().contains("存糧 3" if zh else "Food stock 3") and panel.evidence_text().contains("存糧 30" if zh else "Food stock 30") and panel.evidence_text().contains("飢餓人口 6" if zh else "Hungry residents 6"),"initial bilateral evidence absent without speech")
		check(panel.evidence_text().contains("原生議程" if zh else "Native agenda") and panel.evidence_text().contains("模型發起" if zh else "Initiated by model"),"actual agenda source conflated with initiator")
		check(panel.evidence_text().contains("當時關係：中立" if zh else "Opening relation: Neutral") and panel.evidence_text().contains("90") and panel.evidence_text().contains("130") and panel.evidence_text().contains("守衛" if zh else "Defending"),"actual opening relation/cooldown/deadline and guard stance unavailable")
		search.text="糧食爭端" if zh else "Food dispute"
		search.text_changed.emit(search.text)
		await settle()
		check(list.item_count==1,"typed agenda reason is not searchable")
		search.clear()
		search.text_changed.emit("")
		filter.select(1)
		filter.item_selected.emit(1)
		await settle()
		check(list.item_count==0 and panel.selected_group().is_empty(),"native pending agenda fabricated model speech/source")
		filter.select(0)
		filter.item_selected.emit(0)
		formal.turns=[
			{"id":"warning-native","source":"native","speaker_kind":"tribe","speaker_id":1,"tick":101,"intent":"reason","status":"recorded","text_zh":"我方糧庫只有三份。","text_en":"We have three food units."},
			{"id":"answer-native","source":"native","speaker_kind":"tribe","speaker_id":2,"tick":104,"intent":"response","status":"recorded","text_zh":"我們也有需要照料的人。","text_en":"We also have people to feed."}
		]
		formal.turns[1].facts=formal.intent_evidence[1].duplicate(true)
		formal.turns[1].facts.stock.food=28
		formal.attempts_dispatched=0
		formal.attempts_limit=0
		formal.attempts_remaining=0
		formal.deadline_seconds=0
		formal.agenda_stage="response"
		panel.set_data({"enabled":true,"groups":[formal.duplicate(true)]},123)
		await settle()
		check(chat.find_child("DialogueTurn_warning-native",true,false)!=null and chat.find_child("DialogueTurn_answer-native",true,false)!=null,"real native back-and-forth omitted")
		check(panel.evidence_text().contains("回覆立場" if zh else "Respond with position"),"typed opposite party response intent missing")
		check(not result_label.text.contains("已宣戰" if zh else "War declared"),"warning/response presented as war result")
		check(panel.evidence_text().contains("發言當時的公開數據" if zh else "Public facts at the turn") and panel.evidence_text().contains("存糧 28" if zh else "Food stock 28") and panel.evidence_text().contains("存糧 30" if zh else "Food stock 30"),"native per-turn facts lost or substituted by opening snapshot")
		check(panel.evidence_text().contains("無模型派發" if zh else "no model dispatch") and not panel.evidence_text().contains("本場派發上限" if zh else "Meeting dispatch limit"),"native agenda presented as model budgeting")
		# Formal receipts must bind ID, exact directed action, topic, origin,
		# and actual from/to transition. No unsuccessful intent is causal.
		formal.agenda_stage="result"
		formal.meeting_state="confirmed"
		formal.reason="native_confirmed"
		for case in [["war","declare_war","neutral","hostile","原生已確認宣戰","Native war declaration confirmed"],["betray","betray","allied","hostile","原生已確認決裂","Native betrayal confirmed"],["pact","pact","neutral","allied","原生已確認結盟","Native alliance confirmed"],["peace","peace","hostile","neutral","原生已確認和平","Native peace confirmed"]]:
			formal.agenda=case[0]
			formal.intent_action.kind=case[1]
			for source in ["native","model"]:
				formal.source=source
				var origin: String="local_rules" if source=="native" else "model"
				var text:String=case[4] if zh else case[5]
				var receipt={"tick":111,"intent_id":"17","native_event":{"tick":111,"kind":{"type":"diplomacy","event":{"type":"changed","action":formal.intent_action.duplicate(true),"origin":origin,"from":case[2],"to":case[3]}}},"text_zh":"真實事件","text_en":"Real event"}
				formal.events=[receipt]
				panel.set_data({"enabled":true,"groups":[formal.duplicate(true)]},123)
				await settle()
				check(result_label.text.contains(text) and result_label.tooltip_text.contains("Tick 111"),"exact formal settlement result unavailable "+str([zh,case[0],source]))
				check(panel.evidence_text().contains("精確意向結算證據" if zh else "Exact-intent settlement evidence") and panel.evidence_text().contains("Tick 111"),"formal receipt shown as generic unrelated observation")
				# An invalid or absent intent ID may not downgrade a new result
				# to the legacy unordered pair check.
				for missing in [null,"",17]:
					var invalid:Dictionary=formal.duplicate(true)
					invalid.intent_id=missing
					panel.set_data({"enabled":true,"groups":[invalid]},123)
					await settle()
					check(not result_label.text.contains(text) and result_label.text.contains("結果未驗證" if zh else "Result unverified"),"invalid intent ID downgraded to legacy receipt check")
				var wrong_stage:Dictionary=formal.duplicate(true)
				wrong_stage.agenda_stage="discussion"
				wrong_stage.meeting_state="discussing"
				panel.set_data({"enabled":true,"groups":[wrong_stage]},123)
				await settle()
				check(not result_label.text.contains("結果已確認" if zh else "Result confirmed") and not result_label.text.contains(text),"active agenda falsely confirmed by premature receipt")
				check(not panel.evidence_text().contains("精確意向結算證據" if zh else "Exact-intent settlement evidence"),"active agenda claimed settlement evidence")
				var mismatches:Array=[]
				var wrong:Dictionary=receipt.duplicate(true)
				wrong.intent_id="18"
				mismatches.append(wrong)
				wrong=receipt.duplicate(true)
				wrong.native_event.kind.event.action.actor=2
				wrong.native_event.kind.event.action.target=1
				mismatches.append(wrong)
				wrong=receipt.duplicate(true)
				wrong.native_event.kind.event.origin="manual"
				mismatches.append(wrong)
				wrong=receipt.duplicate(true)
				wrong.native_event.kind.event.to=case[2]
				mismatches.append(wrong)
				wrong=receipt.duplicate(true)
				wrong.native_event.kind.event.action.kind="betray" if case[1]!="betray" else "declare_war"
				mismatches.append(wrong)
				wrong=receipt.duplicate(true)
				wrong.native_event.tick=112
				mismatches.append(wrong)
				for mismatch:Dictionary in mismatches:
					formal.events=[mismatch]
					panel.set_data({"enabled":true,"groups":[formal.duplicate(true)]},123)
					await settle()
					check(not result_label.text.contains(text) and result_label.text.contains("結果未驗證" if zh else "Result unverified"),"mismatched formal intent receipt fabricated settlement "+str([case[0],source]))
					check(not panel.evidence_text().contains("精確意向結算證據" if zh else "Exact-intent settlement evidence"),"unlinked evidence asserted causation")
		formal.source="model"
		formal.agenda="war"
		formal.intent_action.kind="declare_war"
		formal.meeting_state="rejected"
		formal.reason="native_rejected"
		formal.events=[{"tick":111,"intent_id":"17","native_event":{"tick":111,"kind":{"type":"diplomacy","event":{"type":"rejected","action":formal.intent_action.duplicate(true),"origin":"model","reason":"cooldown"}}}}]
		panel.set_data({"enabled":true,"groups":[formal.duplicate(true)]},123)
		await settle()
		check(panel.evidence_text().contains("精確意向的拒絕事件" if zh else "Exact-intent rejection event") and panel.evidence_text().contains("外交冷卻尚未結束" if zh else "Diplomatic cooldown active"),"exact rejection receipt omitted")
		formal.events[0].intent_id="18"
		panel.set_data({"enabled":true,"groups":[formal.duplicate(true)]},123)
		await settle()
		check(not panel.evidence_text().contains("精確意向的拒絕事件" if zh else "Exact-intent rejection event") and not panel.evidence_text().contains("外交冷卻尚未結束" if zh else "Diplomatic cooldown active"),"unlinked rejection falsely attributed to selected intent")
		formal.meeting_state="expired"
		formal.reason="model_timeout"
		formal.events=[]
		panel.set_data({"enabled":true,"groups":[formal.duplicate(true)]},123)
		await settle()
		check(result_label.text.contains("模型回覆逾時" if zh else "Model response timed out") and not result_label.text.contains("原生已確認宣戰" if zh else "Native war declaration confirmed"),"timeout falsely settled conflict")
		# Sticky progress for long localized labels still permits reading chat.
		for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
			win.size=dims
			for px in [12,22,32]:
				app._set_hud_font_size(px)
				win._resize()
				panel._select_page(1)
				await settle()
				var visible:=Rect2(Vector2.ZERO,win.size).grow(2)
				check(agenda_label.is_visible_in_tree() and visible.encloses(agenda_label.get_global_rect()) and result_label.is_visible_in_tree() and visible.encloses(result_label.get_global_rect()),"formal agenda offscreen "+str([zh,dims,px]))
				check(chat.size.y>=44 and visible.encloses(chat.get_global_rect()),"formal agenda obstructs real dialogue "+str([zh,dims,px]))
		categories[0].pressed.emit()
		var ambient:Dictionary=fixture()
		ambient.groups[0].source="native"
		panel.set_data(ambient,123)
		await settle()
		check(not agenda_label.is_visible_in_tree() and not panel.evidence_text().contains("外交意向" if zh else "Diplomatic intent") and panel.evidence_text().contains("不代表由本次發言造成" if zh else "Not proof of causation"),"ambient conversation inherited formal causal claim")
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
	# An ordinary validated model decision registers an intent, not a change.
	for zh in [true,false]:
		if app.chinese!=zh:app._toggle_language()
		await settle()
		var pending_raw:Dictionary=raw_fixture.merged({"id":"pending-diplomacy","status":"diplomacy_proposed","error_kind":null},true)
		win._filtered=[pending_raw]
		win._select(0)
		var pending_label:String="外交意向已登記（未結算）" if zh else "Diplomatic intent recorded, not settled"
		check(win._status.text.contains(pending_label),"ordinary model diplomacy receipt mislabeled in raw monitor")
		# Speech compliance is independent of the actual action receipt.
		for item in [["no_speech","缺少公開發言","Missing public speech"],["invalid_speech","公開發言無效","Invalid public speech"],["speech_supplied","已提供公開發言","Public speech supplied"]]:
			var resident_raw:Dictionary=raw_fixture.merged({"id":"resident-"+item[0],"actor_kind":"resident","status":"executed","error_kind":null,"dialogue_outcome":item[0],"response":"{\"action\":\"wait\"}"},true)
			win._rows=[resident_raw]
			win._update_filters()
			win._scope_filter.select(0)
			win._status_filter.select(0)
			win._model_filter.select(0)
			win._update_list()
			var speech_label:String=item[1] if zh else item[2]
			var action_label:String="已執行" if zh else "Applied"
			check(win._status.text.contains(speech_label) and win._status.text.contains(action_label),"resident action and independent speech receipt not visible "+str([zh,item[0]]))
			check(win._list.item_count==1 and win._list.get_item_text(0).contains(speech_label) and win._list.get_item_text(0).contains(action_label),"raw list obscures speech compliance or native action receipt")
			check(win._response.text=="{\"action\":\"wait\"}","raw monitor changed actual public action or rendered speech")
			resident_raw.dialogue_outcome=null
			win._filtered=[resident_raw]
			win._select(0)
			check(not win._status.text.contains(speech_label),"ordinary action-only row fabricated dialogue status")

		check(app.ai_panel._report({"outcome":"diplomacy_proposed","tick":100},"tribe",1).contains(pending_label),"ordinary diplomacy receipt mislabeled in agent status panel")
		var talk:Dictionary=fixture().groups[0].duplicate(true)
		talk.turns[1].status="diplomacy_proposed"
		panel.set_data({"enabled":true,"groups":[talk]},123)
		await settle()
		check(panel.evidence_text().contains(pending_label) and not panel.evidence_text().contains("原生已確認結盟" if zh else "Native alliance confirmed"),"ordinary intent treated as settled relationship in dialogue evidence")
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
