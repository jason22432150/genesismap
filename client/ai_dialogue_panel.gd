extends VBoxContainer
## Read-only presentation. Owns only the bounded native ledger's UI copy.
const Shell = preload("res://hud_shell.gd")
var app: Control
var _groups: Array=[]
var _visible_groups: Array=[]
var _turns: Array=[]
var _group_id:=""
var _turn_id:=""
var _world_id:=0
var _enabled:=false
var _category:=0
var _category_buttons:Array[Button]=[]
var _bars: HFlowContainer
var _search: LineEdit
var _source: OptionButton
var _pause: CheckButton
var _tabs: HBoxContainer
var _tab_buttons: Array[Button]=[]
var _page:=0
var _panes: HBoxContainer
var _cards: Array[PanelContainer]=[]
var _headings: Array[Label]=[]
var _list: ItemList
var _chat: ScrollContainer
var _chat_stack: VBoxContainer
var _evidence: ScrollContainer
var _evidence_stack: VBoxContainer
var _decision: Label
var _intent: Label
var _proposal: Label
var _processing: Label
var _evidence_titles: Array[Label]=[]
var _fact_card: PanelContainer
var _list_summary: Label
var _bubble_spacers: Array[Control]=[]
var _facts: Label
var _events: Label
var _empty: Label
var _chat_empty: Label
var _meeting_header: BoxContainer
var _meeting_agenda: Label
var _meeting_result: Label
var _ordinary_status: Label
var _compact:=false
var _agenda_condensed:=false
var _chat_dirty:=true
var _scroll_generation:=0
var _legacy_wire_field:=RegEx.create_from_string('(?i)(?:^|[^a-z0-9_])["\']?(?:speech_intent|speech|action|analysis|reasoning)["\']?\\s*[:：]')

func setup(owner: Control) -> void:
	app=owner
	name="DialogueViewPanel"
	size_flags_horizontal=Control.SIZE_EXPAND_FILL
	size_flags_vertical=Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation",8)
	# Independent group classification, not speech source or guessed topic.
	var category_bar:=HBoxContainer.new()
	category_bar.add_theme_constant_override("separation",6)
	add_child(category_bar)
	for i in range(3):
		var id:String=["DialogueCategoryAll","DialogueCategoryResident","DialogueCategoryMeeting"][i]
		var category:Button=app._button("",_select_category.bind(i),id)
		category.toggle_mode=true
		category.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
		category.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		category.custom_minimum_size=Vector2(90,40)
		category_bar.add_child(category)
		_category_buttons.append(category)
	_bars=HFlowContainer.new()
	_bars.add_theme_constant_override("h_separation",8)
	_bars.add_theme_constant_override("v_separation",6)
	add_child(_bars)
	_search=LineEdit.new()
	_search.name="DialogueViewSearch"
	_search.custom_minimum_size=Vector2(180,36)
	_search.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_search.max_length=180
	_search.text_changed.connect(func(_text: String): _rebuild())
	_bars.add_child(_search)
	_source=app._options(_bars,[],"DialogueViewSource")
	_source.custom_minimum_size.x=130
	_source.item_selected.connect(func(_i: int): _rebuild())
	_pause=CheckButton.new()
	_pause.name="DialogueViewPause"
	_pause.custom_minimum_size=Vector2(170,36)
	_pause.toggled.connect(func(paused: bool):
		if not paused and not _turns.is_empty():
			_scroll_chat.call_deferred(-1,_scroll_generation))
	_bars.add_child(_pause)
	_tabs=HBoxContainer.new()
	add_child(_tabs)
	for i in range(3):
		var button:Button=app._button("",_select_page.bind(i),"DialogueViewPane%d"%i)
		button.clip_text=true
		button.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		_tabs.add_child(button)
		_tab_buttons.append(button)
	_panes=HBoxContainer.new()
	_panes.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_panes.size_flags_vertical=Control.SIZE_EXPAND_FILL
	_panes.add_theme_constant_override("separation",10)
	add_child(_panes)
	for ratio in [0.78,1.48,0.98]:
		var card:=PanelContainer.new()
		card.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		card.size_flags_vertical=Control.SIZE_EXPAND_FILL
		card.size_flags_stretch_ratio=ratio
		var style:=Shell.panel_style("card")
		style.content_margin_left=12
		style.content_margin_right=12
		card.add_theme_stylebox_override("panel",style)
		_panes.add_child(card)
		_cards.append(card)
	var left:VBoxContainer=app._column(_cards[0])
	var middle:VBoxContainer=app._column(_cards[1])
	var right:VBoxContainer=app._column(_cards[2])
	for pane in [left,middle,right]:
		var heading:=_label(pane,"",16,Shell.GOLD)
		_headings.append(heading)
	_list_summary=_label(left,"",13,Shell.MUTED)
	_list=ItemList.new()
	_list.name="DialogueViewList"
	_list.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_list.size_flags_vertical=Control.SIZE_EXPAND_FILL
	_list.auto_height=false
	_list.auto_width=false
	_list.max_columns=1
	_list.fixed_column_width=140
	_list.same_column_width=true
	_list.fixed_icon_size=Vector2i(30,30)
	_list.add_theme_constant_override("v_separation",14)
	_list.add_theme_constant_override("h_separation",12)
	_list.item_selected.connect(_select_group)
	left.add_child(_list)
	_empty=_label(left,"",13,Shell.MUTED)
	# These labels stay above the scrollable public speech; native state does
	# not turn into a synthetic participant message or scroll out of view.
	_meeting_header=BoxContainer.new()
	_meeting_header.vertical=true
	_meeting_header.add_theme_constant_override("separation",4)
	middle.add_child(_meeting_header)
	_meeting_header.hide()
	_meeting_agenda=_label(_meeting_header,"",13,Shell.GOLD)
	_meeting_agenda.size_flags_stretch_ratio=0.34
	_meeting_agenda.name="DialogueMeetingAgenda"
	_meeting_agenda.hide()
	_meeting_result=_label(_meeting_header,"",14,Shell.INK)
	_meeting_result.size_flags_stretch_ratio=0.66
	_meeting_result.name="DialogueMeetingResult"
	_meeting_result.hide()
	_ordinary_status=_label(middle,"",14,Shell.GOLD)
	_ordinary_status.name="DialogueOrdinaryStatus"
	_ordinary_status.hide()
	_chat=_scroll(middle,"DialogueViewChat")
	_chat_stack=app._column(_chat)
	_chat_stack.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_chat_stack.add_theme_constant_override("separation",14)
	_chat_empty=_label(_chat_stack,"",14,Shell.MUTED)
	_evidence=_scroll(right,"DialogueViewEvidence")
	_evidence_stack=app._column(_evidence)
	_evidence_stack.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_evidence_stack.add_theme_constant_override("separation",10)
	_decision=_section()
	_intent=_section()
	_proposal=_section()
	_processing=_section()
	_facts=_section()
	_fact_card=_facts.get_parent().get_parent()
	_events=_section()
	localize()

func _tr(zh: String,en: String) -> String:return app._tr(zh,en)

func _label(parent: Container,text: String,px: int,tint: Color) -> Label:
	var label:Label=app._label(text,px,tint)
	label.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label

func _section() -> Label:
	var card:=PanelContainer.new()
	card.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	var style:=Shell.panel_style("status")
	style.bg_color=Shell.PANEL
	style.content_margin_left=12
	style.content_margin_right=12
	style.content_margin_top=8
	style.content_margin_bottom=8
	card.add_theme_stylebox_override("panel",style)
	_evidence_stack.add_child(card)
	var col:VBoxContainer=app._column(card)
	col.add_theme_constant_override("separation",3)
	_evidence_titles.append(_label(col,"",13,Shell.GOLD))
	return _label(col,"",15,Shell.INK)

func _scroll(parent: Container,id: String) -> ScrollContainer:
	var scroll:=ScrollContainer.new()
	scroll.name=id
	scroll.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus=true
	parent.add_child(scroll)
	return scroll

func _localized(row: Dictionary,prefix: String) -> String:
	return str(row.get(prefix+("_zh" if app.chinese else "_en"),""))

func _actor(kind: String,id: Variant) -> String:
	var actor_id:=int(id) if id!=null else 0
	if kind=="tribe" and actor_id>0:
		if app.ui_snapshot.get("valley") is Dictionary and actor_id in [1,2]:
			return (_tr("西谷","West") if actor_id==1 else _tr("東谷","East"))+" #%d"%actor_id
		if app.ui_snapshot.get("civilization") is Dictionary and actor_id in [1,2,3]:
			return [_tr("晨曦谷","Dawn Valley"),_tr("翠林城","Greenwood"),_tr("石脊堡","Stone Ridge")][actor_id-1]+" #%d"%actor_id
	var caption: String
	match kind:
		"tribe":caption=_tr("部落","Tribe")
		"resident":caption=_tr("居民","Resident")
		_:caption=_tr("世界","World")
	return "%s #%s"%[caption,str(int(id))] if id!=null and int(id)>0 else caption

func _source_name(raw: String) -> String:
	match raw:
		"model":return _tr("模型","Model")
		"native","local_rules":return _tr("原生","Native")
		"manual":return _tr("人工","Manual")
		_:return _tr("來源未確認","Source unconfirmed")

func _status_name(raw: String) -> String:
	match raw:
		"pending","waiting","dispatched","queued":return _tr("待處理（未執行）","Pending (not executed)")
		"accepted":return _tr("已接受（尚未證明執行）","Accepted (execution not established)")
		"applied","executed":return _tr("已執行","Applied")
		"dispute_recorded","crisis_recorded","pledge_recorded","recorded":return _tr("已登記（未結算）","Recorded (not settled)")
		"diplomacy_proposed":return _tr("外交意向已登記（未結算）","Diplomatic intent recorded, not settled")
		"rejected":return _tr("已拒絕","Rejected")
		"cancelled","canceled":return _tr("已取消","Cancelled")
		"failed","failure","error":return _tr("失敗","Failed")
		"stale":return _tr("過期","Stale")
		"native","native_observation","local","local_rules":return _tr("原生規則觀察","Native rule observation")
		"fallback":return _tr("已回退至原生規則","Fell back to native rules")
		"paused":return _tr("已暫停","Paused")
		"outcome_untracked":return _tr("結果追蹤已結束","Outcome tracking ended")
		"":return "—"
	return raw

func _intent_name(raw: String) -> String:
	match raw:
		"invite":return _tr("邀請","Invite")
		"reason":return _tr("說明原因","State reason")
		"response","respond":return _tr("回覆立場","Respond with position")
		"clarify":return _tr("釐清條件","Clarify conditions")
		"confirm":return _tr("確認意向","Confirm intent")
		"reject":return _tr("拒絕意向","Reject intent")
		"warn":return _tr("提出警告","Issue warning")
		"confirm_escalation":return _tr("確認升級意向","Confirm escalation intent")
		"propose":return _tr("提出協議","Propose agreement")
		"defer":return _tr("延期","Defer")
		"end":return _tr("結束會議","End meeting")
		"ask_aid":return _tr("請求援助","Ask for aid")
		"offer_trade":return _tr("提出交易","Offer trade")
		"accept":return _tr("接受","Accept")
		"decline":return _tr("拒絕","Decline")
		"reassure":return _tr("安撫","Reassure")
		"caution":return _tr("提醒風險","Caution")
		"discuss":return _tr("討論","Discuss")
		"request_help":return _tr("請求協助","Request help")
		"greet":return _tr("打招呼","Greet")
		"share_news":return _tr("分享消息","Share news")
		"rest":return _tr("休息","Rest")
		"":return "—"
	return raw

# Human-readable descriptions of the exact closed native action. Raw JSON
# remains in the existing diagnostic view, not the player's conversation card.
func _meeting_topic(group:Dictionary)->String:
	match str(group.get("agenda","")):
		"trade":return _tr("貿易","Trade")
		"pact":return _tr("結盟","Alliance")
		"peace":return _tr("和平","Peace")
		"war","declare_war":return _tr("宣戰","War declaration")
		"betray":return _tr("決裂","Betrayal")
		"discussion":return _tr("交流","Discussion")
	return ""

func _commodity_name(value:String)->String:
	match value:
		"food":return _tr("糧食","Food")
		"wood":return _tr("木材","Wood")
		"stone":return _tr("石材","Stone")
		"planks":return _tr("木板","Planks")
	return ""

func _trade_terms(raw:Variant)->Dictionary:
	var parts:=str(raw).split(":")
	if parts.size()!=5 or parts[0]!="trade" or parts[1]==parts[3]:return {}
	if _commodity_name(parts[1]).is_empty() or _commodity_name(parts[3]).is_empty():return {}
	if parts[2] not in ["2","5","10"] or parts[4] not in ["2","5","10"]:return {}
	return {"offer":parts[1],"offer_count":int(parts[2]),"request":parts[3],"request_count":int(parts[4])}

func _trade_terms_text(terms:Dictionary)->String:
	return _tr("付出 %d %s；取得 %d %s","Gives %d %s; receives %d %s")%[terms.offer_count,_commodity_name(terms.offer),terms.request_count,_commodity_name(terms.request)]

func _trade_offer_number(group:Dictionary)->int:
	# Count only host-issued, distinct proposal tokens visible in actual
	# public records; never guess from prose or from the token's number.
	var offer:Variant=group.get("offer")
	if not offer is Dictionary or _trade_terms(offer.get("agreement")).is_empty():return 0
	var tokens:Array=[]
	for row in group.get("turns",[]):
		if not row is Dictionary or row.get("intent")!="propose" or _trade_terms(row.get("proposal")).is_empty():continue
		var token:Variant=row.get("proposal_token")
		if token is String and not token.is_empty() and token not in tokens:tokens.append(token)
	return tokens.size() if not tokens.is_empty() and tokens[-1]==offer.get("token") else 0

func _confirmed_trade(group:Dictionary)->Dictionary:
	if group.get("agenda")!="trade" or _has_intent_claim(group):return {}
	var offer:Variant=group.get("offer")
	if not offer is Dictionary:return {}
	var terms:=_trade_terms(offer.get("agreement"))
	if terms.is_empty():return {}
	var pair:Array=[]
	for participant in group.get("participants",[]):
		if participant is Dictionary and participant.get("kind")=="tribe":pair.append(participant.get("id"))
	if pair.size()!=2 or pair[0]==pair[1]:return {}
	for row in group.get("events",[]):
		if not row is Dictionary:continue
		var native:Variant=row.get("native_event")
		if not native is Dictionary:continue
		var kind:Variant=native.get("kind")
		if not kind is Dictionary or kind.get("type")!="economy":continue
		var event:Variant=kind.get("event")
		if not event is Dictionary or event.get("type")!="traded":continue
		if event.get("from")==event.get("to") or event.get("from") not in pair or event.get("to") not in pair or event.get("from")!=offer.get("proposer"):continue
		if event.get("offer")!=terms.offer or event.get("offer_count")!=terms.offer_count or event.get("request")!=terms.request or event.get("request_count")!=terms.request_count:continue
		return {"terms":terms,"from":event.from,"to":event.to,"tick":native.get("tick")}
	return {}

func _trade_rejection_text(group:Dictionary)->String:
	var raw:Variant=group.get("trade_rejection")
	var code:=str(raw.get("economy","")) if raw is Dictionary else str(raw)
	match code:
		"not_enough_stock":return _tr("庫存不足","Insufficient stock")
		"inventory_full":return _tr("庫存容量不足","Inventory full")
		"not_contactable","wrong_location":return _tr("無法接觸","Not contactable")
		"hostile":return _tr("敵對關係","Hostile relation")
		"cooldown":return _tr("外交冷卻尚未結束","Diplomatic cooldown active")
		"not_complementary":return _tr("資源需求不互補","Resources not complementary")
		"unknown_tribe":return _tr("部落不存在","Unknown tribe")
		"invalid_quantity":return _tr("數量無效","Invalid quantity")
		"invalid_resource","trade_same_commodity":return _tr("交易物資無效","Invalid trade commodity")
		"trade_same_party":return _tr("交易雙方相同","Same trading party")
		"missing_building":return _tr("缺少必要建築","Required building missing")
	return ""

func _proposal_name(raw: Variant) -> String:
	if raw==null or str(raw).is_empty():return "—"
	if str(raw)=="pact":return _tr("提議結盟","Propose alliance")
	if str(raw)=="peace":return _tr("提議和平","Propose peace")
	if str(raw) in ["war","declare_war"]:return _tr("宣戰意向","War declaration intent")
	if str(raw)=="betray":return _tr("決裂意向","Betrayal intent")
	if str(raw).begins_with("trade:"):
		var terms:=_trade_terms(raw)
		return _tr("無法辨識的提案","Unrecognized proposal") if terms.is_empty() else _tr("交易提案：","Trade proposal: ")+_trade_terms_text(terms)
	var value:Variant=raw if raw is Dictionary else JSON.parse_string(str(raw))
	if not value is Dictionary:return _tr("無法辨識的提案","Unrecognized proposal")
	var action:=str(value.get("action",""))
	var choice:=str(value.get("choice",""))
	match action:
		"wait":return _tr("等待，不提交新動作","Wait; submit no new action")
		"rest":return _tr("休息，恢復體力","Rest to recover energy")
		"craft":return _tr("提出製造 %d 批","Propose crafting %d batches")%int(value.get("batches",0))
		"build":
			match str(value.get("building","")):
				"settlement":return _tr("建立聚落","Build settlement")
				"warehouse":return _tr("建造倉庫","Build warehouse")
				"workshop":return _tr("建造工坊","Build workshop")
		"set_policy":
			match str(value.get("policy","")):
				"subsistence":return _tr("設定生存政策","Set subsistence policy")
				"craft":return _tr("設定製造政策","Set crafting policy")
				"territorial":return _tr("設定領土政策","Set territorial policy")
		"civilization":
			match choice:
				"trade":return _tr("交換物資","Trade resources")
				"pact":return _tr("提議結盟","Propose alliance")
				"betray":return _tr("背棄關係","Betray relation")
				"peace":return _tr("提議和平","Propose peace")
				"faith":return _tr("調整信仰與政策","Change faith and policy")
				"found_nation":return _tr("建立國家","Found nation")
				"declare_war":return _tr("宣告對立","Declare conflict")
				"defend":return _tr("採取防守立場","Adopt defensive stance")
				"withdraw":return _tr("採取撤退立場","Adopt withdrawal stance")
				"food_dispute":return _tr("提出糧食爭端","Propose food dispute")
		"social":
			match choice:
				"befriend":return _tr("建立友誼","Befriend")
				"betray":return _tr("背棄信任","Betray trust")
				"court":return _tr("尋求伴侶關係","Court")
				"care":return _tr("照顧他人","Care for someone")
				"guard":return _tr("擔任守衛","Take guard role")
				"flee":return _tr("撤離危險","Flee danger")
		"granary":
			match choice:
				"keep":return _tr("保留糧食","Keep food")
				"share":return _tr("提出分享糧食","Propose sharing food")
				"reciprocate":return _tr("提出回報糧援","Propose repaying aid")
		"crisis":
			match choice:
				"abstain":return _tr("不發起糧食衝突","Abstain from food conflict")
				"raid":return _tr("提出糧食衝突","Propose food crisis conflict")
	return _tr("無法辨識的提案","Unrecognized proposal")

func _fact_text(row: Dictionary) -> String:
	var fields:PackedStringArray=[]
	for spec in [
		["food_stock",_tr("存糧","Food stock")],["hunger",_tr("飢餓","Hunger")],
		["energy",_tr("體力","Energy")],["health",_tr("健康","Health")],
		["carried_food",_tr("攜帶糧食","Carried food")],["relation",_tr("關係","Relation")],
		["distance",_tr("距離","Distance")]]:
		var value:Variant=row.get(spec[0])
		if value is int or value is float:
			fields.append("%s %d"%[spec[1],int(value)])
		elif spec[0]=="relation" and value in ["neutral","allied","hostile"]:
			fields.append("%s %s"%[spec[1],{ "neutral":_tr("中立","Neutral"),"allied":_tr("同盟","Allied"),"hostile":_tr("敵對","Hostile")}[value]])
	if fields.is_empty():return ""
	return _actor(str(row.get("kind","")),row.get("id"))+" · "+", ".join(fields)

func _show_facts(value: Variant,group:Dictionary={}) -> void:
	var lines:PackedStringArray=[]
	if value is Dictionary:
		for key in ["actor","peer"]:
			var item:Variant=value.get(key)
			if not item is Dictionary:continue
			var line:=_fact_text(item)
			if not line.is_empty():lines.append(line)
	var sections:PackedStringArray=[]
	if not _intent_id(group).is_empty() and value is Dictionary and value.get("id") in _meeting_pair(group):
		var turn_facts:=_intent_party_fact_text(value)
		if not turn_facts.is_empty():sections.append(_tr("發言當時的公開數據","Public facts at the turn")+"\n"+turn_facts)
	var opening:=_intent_evidence_text(group)
	if not opening.is_empty():sections.append(opening)
	if not lines.is_empty():sections.append(_tr("真實遊戲數據，非推理","Game data, not reasoning")+"\n"+"\n".join(lines))
	_fact_card.visible=not sections.is_empty()
	_facts.text="\n\n".join(sections)

func _sync_category() -> void:
	for i in _category_buttons.size():
		var active:=i==_category
		_category_buttons[i].set_pressed_no_signal(active)
		Shell.dock_tab_style(_category_buttons[i],active)

func _select_category(index:int) -> void:
	if index<0 or index>=_category_buttons.size():return
	_category=index
	_sync_category()
	_rebuild()

func _matches_category(group:Dictionary)->bool:
	var kind:=str(group.get("kind",""))
	match _category:
		1:return kind=="resident"
		2:return kind=="meeting"
		_:return true

func localize() -> void:
	var category_captions=[_tr("全部","All"),_tr("居民","Residents"),_tr("外交會議","Diplomatic meetings")]
	var category_help=[_tr("全部對話，包括一般部落談話。","All conversations, including ordinary tribe talk."),_tr("只顯示居民對話。","Resident conversations only."),_tr("只顯示正式外交會議。","Formal diplomatic meetings only.")]
	for i in _category_buttons.size():
		_category_buttons[i].text=category_captions[i]
		_category_buttons[i].tooltip_text=category_help[i]
	_sync_category()
	var keep:=maxi(0,_source.selected)
	_source.clear()
	for caption in [_tr("全部來源","All sources"),_tr("模型","Model"),_tr("原生","Native")]:_source.add_item(caption)
	_source.select(keep)
	_search.placeholder_text=_tr("搜尋對話、角色或內容…","Search conversations, actors or speech…")
	_pause.text=_tr("暫停自動捲動","Pause auto-scroll")
	_pause.tooltip_text=_tr("新紀錄仍會更新；停止自動移動閱讀位置。","New records still update; keep the current reading position.")
	var captions=[_tr("對話清單","Conversations"),_tr("角色對話","Dialogue"),_tr("決策／證據","Decisions / evidence")]
	var titles=[_tr("選取角色","Selected actor"),_tr("意圖","Intent"),_tr("已驗證提案","Validated proposal"),_tr("實際處理狀態","Actual processing status"),_tr("當時觀察","Observations at the time"),_tr("相關世界觀察","Related world observations")]
	for i in _evidence_titles.size():_evidence_titles[i].text=titles[i]
	for i in range(3):
		_headings[i].text=captions[i]
		_tab_buttons[i].text=captions[i]
		_tab_buttons[i].tooltip_text=captions[i]
	_rebuild(true)

func resize_view(available: Vector2,text_scale: float) -> void:
	_compact=available.x<1250 or (available.x<1600 and app.hud_font_size>22)
	_tabs.visible=_compact
	for i in range(3):
		_cards[i].visible=not _compact or _page==i
		Shell.dock_tab_style(_tab_buttons[i],i==_page)
	_list.fixed_column_width=maxi(100,int(available.x*(0.92 if _compact else 0.23))-30)
	_list.add_theme_font_size_override("font_size",Shell.font_pixels(15,text_scale))
	for spacer in _bubble_spacers:
		if is_instance_valid(spacer):spacer.custom_minimum_size.x=28 if _compact else 64
	app._resize_label_tree(self,text_scale)
	var condensed:bool=available.x<900 and app.hud_font_size>22
	if condensed!=_agenda_condensed:
		_agenda_condensed=condensed
		_meeting_header.vertical=not condensed
		for group:Dictionary in _visible_groups:
			if str(group.get("id",""))==_group_id:
				_show_meeting_header(group)
				_show_ordinary_header(group)
				break

func _select_page(i: int) -> void:
	_page=clampi(i,0,2)
	for n in range(3):
		_cards[n].visible=not _compact or _page==n
		Shell.dock_tab_style(_tab_buttons[n],n==_page)

func close_popups() -> void:_source.get_popup().hide()

func set_data(data: Dictionary,world_id: int) -> void:
	if _world_id!=world_id:
		_group_id=""
		_turn_id=""
		_world_id=world_id
		_page=0
	_enabled=bool(data.get("enabled",false))
	_groups=data.get("groups",[]) if _enabled and data.get("groups") is Array else []
	_rebuild()

func clear_data() -> void:
	_category=0
	_sync_category()
	_search.clear()
	_source.select(0)
	_pause.set_pressed_no_signal(false)
	set_data({},0)

func selected_group() -> String:return _group_id
func selected_turn() -> String:return _turn_id
func evidence_text() -> String:return "\n".join(PackedStringArray([_decision.text,_intent.text,_proposal.text,_processing.text,_facts.text,_events.text]))

# Legacy resident status markers were stored as turns. They are not public
# speech and cannot supply a speaker, a source filter match or a chat bubble.
func _resident_has_public_speech(row:Dictionary) -> bool:
	var text:Variant=row.get("text_zh" if app.chinese else "text_en","")
	if not text is String or text.strip_edges().is_empty():return false
	# Old public ledgers may predate native speech validation. Never try to
	# extract prose from a malformed model envelope; diagnostics keep the receipt.
	if row.get("source")=="model" and _legacy_wire_field.search(text)!=null:return false
	if row.get("source")=="model" and str(row.get("intent","")).is_empty():
		if text in ["（模型未提供發言）","(No model speech supplied)","（模型決策未完成，沒有發言）","(Model decision did not complete; no speech)"]:return false
	return true

func _filtered_turns(group: Dictionary) -> Array:
	var result:Array=[]
	var source:=_source.selected
	for value in group.get("turns",[]):
		if not value is Dictionary:continue
		if group.get("kind")=="resident" and not _resident_has_public_speech(value):continue
		if source==1 and value.get("source")!="model":continue
		if source==2 and value.get("source")!="native":continue
		result.append(value)
	return result

func _meeting_state_name(raw: String) -> String:
	match raw:
		"queued","pending","claimed":return _tr("等待雙方現有決策完成","Waiting for existing decisions")
		"invited","inviting","awaiting_reply","waiting","awaiting_response":return _tr("等待回覆","Awaiting reply")
		"awaiting_escalation_response":return _tr("等待對方回覆警告","Awaiting response to warning")
		"awaiting_escalation_confirmation":return _tr("發起方待確認（未結算）","Initiator confirmation pending (not settled)")
		"discussing","active","discussion":return _tr("討論中","Discussing")
		"proposed","proposal","awaiting_acceptance","awaiting_confirmation":return _tr("提案待確認","Proposal awaiting acceptance")
		"accepted","agreed","pending_settlement":return _tr("雙方同意（未結算）","Agreement recorded (not settled)")
		"confirmed","settled","applied","executed":return _tr("原生已結算","Settled by native simulation")
		"declined","rejected":return _tr("拒絕","Declined")
		"native_rejected":return _tr("原生結算拒絕","Native settlement rejected")
		"deferred","defer","postponed":return _tr("延期","Deferred")
		"no_consensus","ended","expired","timeout":return _tr("未達共識","No consensus")
		"breakdown","broken","failed":return _tr("決裂","Breakdown")
		"cancelled","canceled":return _tr("已取消","Cancelled")
		_:return _tr("會議狀態未確認","Meeting status unconfirmed")

func _meeting_reason_name(raw:String) -> String:
	match raw:
		"waiting_for_participant":return _tr("等待雙方原有模型請求與原生結果","Waiting for existing model requests and native outcomes")
		"waiting_for_native_cooldown":return _tr("等待外交冷卻","Waiting for diplomatic cooldown")
		"deadline","expired":return _tr("會議期限已到","Meeting deadline elapsed")
		"no_consensus":return _tr("未達共識","No consensus")
		"model_failed":return _tr("模型未完成回覆","Model reply incomplete")
		"authorization_changed":return _tr("模型授權已改變","Model authorization changed")
		"world_conditions_changed":return _tr("原生條件已改變","Native conditions changed")
		"model_no_response":return _tr("模型未回覆","No model response")
		"model_timeout":return _tr("模型回覆逾時","Model response timed out")
		"model_response_invalid":return _tr("模型回覆不符合規格","Invalid model response")
		"retry_invalid_response":return _tr("補問中","Retry pending")
		"attempt_limit":return _tr("已達派發次數上限","Dispatch limit reached")
		"repeated_discussion":return _tr("討論無進展","Discussion stalled")
		"agenda_stalled":return _tr("議題未能推進","Agenda stalled")
		"invalid_meeting_intent","invalid_acceptor","invalid_confirmation":return _tr("無效會議回覆","Invalid meeting response")
		"participant_declined":return _tr("與會者拒絕","Participant declined")
		"participant_deferred":return _tr("與會者延期","Participant deferred")
		"participant_ended":return _tr("與會者結束會議","Participant ended meeting")
		"native_confirmed":return _tr("原生已確認結果","Result confirmed by native simulation")
		"native_rejected":return _tr("原生結算拒絕","Native settlement rejected")
		"round_limit":return _tr("已達討論輪數上限","Discussion round limit reached")
		_:return _tr("原因未確認","Reason unconfirmed")

# A correction is a host rejection receipt, not another speaker or speech.
func _meeting_correction_text(group:Dictionary)->String:
	if group.get("source")!="model" or _meeting_reason(group) not in ["retry_invalid_response","repeated_discussion","agenda_stalled","invalid_meeting_intent"]:return ""
	var correction:Variant=group.get("correction")
	if not correction is Dictionary:return ""
	var task:String=""
	match correction.get("required_task"):
		"invite":task=_tr("邀請","Invite")
		"reply_to_invitation":task=_tr("回覆邀請","Reply to invitation")
		"discuss":task=_tr("討論","Discuss")
		"propose":task=_tr("提出條款","Propose")
		"reply_to_offer":task=_tr("回覆條款","Reply to offer")
		"clarify_offer":task=_tr("澄清條款","Clarify offer")
		"confirm_offer":task=_tr("確認條款","Confirm offer")
		"warn":task=_tr("提出警告","Warn")
		"reply_to_warning":task=_tr("回覆警告","Reply to warning")
		"confirm_escalation":task=_tr("確認升級意向","Confirm escalation")
		"close_discussion":task=_tr("結束或延期討論","Close or defer discussion")
	if task.is_empty():return ""
	var detail:String=""
	match correction.get("reason"):
		"repeated_speech":
			var index:Variant=correction.get("prior_turn")
			var turns:Variant=group.get("turns")
			if not (index is int or index is float) or not is_finite(float(index)) or float(index)!=floor(float(index)) or not turns is Array or index<1 or index>turns.size():return ""
			var row:Variant=turns[int(index)-1]
			if not row is Dictionary or row.get("speaker_kind")!="tribe" or row.get("source")!="model" or row.get("speaker_id")!=correction.get("prior_speaker_id") or row.get("tick")!=correction.get("prior_tick") or row.get("intent")!=correction.get("prior_intent"):return ""
			detail=_tr("重複第 %d 輪（%s · %s），未計為發言","Repeated turn %d (%s · %s); not counted as speech")%[int(index),_actor("tribe",row.speaker_id),_intent_name(str(row.intent))]
		"invalid_stage":detail=_tr("回覆不符合會議階段","Response does not match the meeting stage")
		"invalid_intent_or_response":detail=_tr("回覆不符合允許格式","Response does not match allowed format")
	if detail.is_empty():return ""
	return detail+" · "+_tr("所需步驟：","Required step: ")+task

# Native phase is also used for lifecycle bookkeeping. A technical stop
# is not a participant's diplomatic decision, regardless of that phase.
func _meeting_reason(group:Dictionary)->String:
	var reason:Variant=group.get("reason")
	if reason==null or str(reason).is_empty():reason=group.get("meeting_reason")
	return "" if reason==null else str(reason)

# Intent identifiers come from the host ledger, not public speech. The source
# of the agenda can differ from the actor who originally proposed the action.
func _has_intent_claim(group:Dictionary)->bool:
	# Model-initiated manual/freeform legacy meetings project these keys as null.
	# A malformed new intent may not downgrade to the weaker historical check.
	return group.get("kind")=="meeting" and (group.get("source")=="native" or group.get("intent_id")!=null or group.get("intent_action")!=null or group.get("intent_trigger")!=null or group.get("intent_evidence")!=null)

func _intent_id(group:Dictionary)->String:
	var id:Variant=group.get("intent_id")
	if not id is String or id.is_empty() or id.length()>20 or id.begins_with("0"):return ""
	for ch in id:
		if ch<"0" or ch>"9":return ""
	return id

func _meeting_source(group:Dictionary)->String:
	match group.get("source"):
		"native":return _tr("原生議程","Native agenda")
		"model":return _tr("模型議程","Model agenda")
	return ""

func _initiator_name(group:Dictionary)->String:
	match group.get("initiator_source"):
		"model":return _tr("模型發起","Initiated by model")
		"native","local_rules":return _tr("原生規則發起","Initiated by native rules")
		"manual":return _tr("人工發起","Initiated manually")
	return ""

func _intent_trigger_name(group:Dictionary)->String:
	match group.get("intent_trigger"):
		"food_dispute":return _tr("糧食爭端","Food dispute")
		"civic":return _tr("部落治理議題","Tribal civic intent")
		"nation_policy":return _tr("國家政策議題","Nation policy intent")
	return ""

func _meeting_pair(group:Dictionary)->Array:
	var pair:Array=[]
	for participant in group.get("participants",[]):
		if participant is Dictionary and participant.get("kind")=="tribe":
			var id:Variant=participant.get("id")
			if (id is int or id is float) and is_finite(float(id)) and float(id)==floor(float(id)):pair.append(int(id))
	if pair.size()!=2 or pair[0]<=0 or pair[1]<=0 or pair[0]==pair[1]:return []
	pair.sort()
	return pair

func _intent_opening_text(group:Dictionary)->String:
	var lines:PackedStringArray=[]
	var relation:Variant=group.get("intent_relation")
	var pair:=_meeting_pair(group)
	if group.has("intent_relation") and relation==null:
		# The core's explicit None means no stored relation record (neutral).
		lines.append(_tr("當時關係：中立（無既有關係記錄）","Opening relation: Neutral (no existing relation record)"))
	elif relation is Dictionary and pair.size()==2 and relation.get("a")==pair[0] and relation.get("b")==pair[1]:
		var name:=_relation_name(relation.get("status"))
		if not name.is_empty():lines.append(_tr("當時關係：","Opening relation: ")+name)
		var cooldown:Variant=relation.get("cooldown_until")
		if _nonnegative_integer(cooldown):lines.append(_tr("外交冷卻至 Tick ","Diplomatic cooldown until Tick ")+str(int(cooldown)))
	for term in [["intent_opened_tick",_tr("發起 Tick ","Opened at Tick ")],["intent_deadline_tick",_tr("期限 Tick ","Deadline Tick ")]]:
		var tick:Variant=group.get(term[0])
		if _nonnegative_integer(tick):lines.append(term[1]+str(int(tick)))
	return " · ".join(lines)

func _nonnegative_integer(value:Variant)->bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value)>=0 and float(value)==floor(float(value))

func _intent_party_fact_text(party:Dictionary)->String:
	var fields:PackedStringArray=[]
	for spec in [["living",_tr("存活人口","Living residents")],["hungry",_tr("飢餓人口","Hungry residents")],["morale",_tr("士氣","Morale")],["leader",_tr("領袖 ID","Leader ID")],["distance",_tr("距離","Distance")]]:
		var number:Variant=party.get(spec[0])
		if _nonnegative_integer(number):fields.append("%s %d"%[spec[1],int(number)])
	var stock:Variant=party.get("stock")
	if stock is Dictionary:
		for commodity in ["food","wood","stone","planks"]:
			var number:Variant=stock.get(commodity)
			if _nonnegative_integer(number):fields.append("%s %d"%[_tr("存糧","Food stock") if commodity=="food" else _commodity_name(commodity),int(number)])
	var faith:=str(party.get("faith",""))
	if faith in ["hearth","exchange","sovereignty"]:
		fields.append(_tr("信仰：","Faith: ")+{"hearth":_tr("家園","Hearth"),"exchange":_tr("交流","Exchange"),"sovereignty":_tr("主權","Sovereignty")}[faith])
	var policy:=str(party.get("policy",""))
	if policy in ["subsistence","craft","territorial"]:
		fields.append(_tr("政策：","Policy: ")+{"subsistence":_tr("生存","Subsistence"),"craft":_tr("製造","Craft"),"territorial":_tr("領土","Territorial")}[policy])
	var stance:=str(party.get("stance",""))
	if stance in ["peaceful","defending","withdrawing"]:
		fields.append(_tr("立場：","Stance: ")+{"peaceful":_tr("和平","Peaceful"),"defending":_tr("守衛","Defending"),"withdrawing":_tr("撤退","Withdrawing")}[stance])
	return _actor("tribe",party.get("id"))+" · "+", ".join(fields) if not fields.is_empty() else ""

func _intent_evidence_text(group:Dictionary)->String:
	if _intent_id(group).is_empty():return ""
	var pair:=_meeting_pair(group)
	var evidence:Variant=group.get("intent_evidence")
	if pair.size()!=2 or not evidence is Array or evidence.size()!=2:return ""
	var used:Array=[]
	var lines:PackedStringArray=[]
	for party in evidence:
		if not party is Dictionary or party.get("id") not in pair or party.get("id") in used:return ""
		used.append(party.id)
		var text:=_intent_party_fact_text(party)
		if not text.is_empty():lines.append(text)
	var opening:=_intent_opening_text(group)
	if not opening.is_empty():lines.insert(0,opening)
	if lines.is_empty():return ""
	return _tr("發起意向時的雙方公開數據，非推理","Public facts at the opening of the intent, not reasoning")+"\n"+"\n".join(lines)

func _relation_name(value:Variant)->String:
	match value:
		"neutral":return _tr("中立","Neutral")
		"allied":return _tr("同盟","Allied")
		"hostile":return _tr("敵對","Hostile")
	return ""

func _settlement_name(kind:String,with_native:=false)->String:
	match kind:
		"pact":return _tr("原生已確認結盟","Native alliance confirmed") if with_native else _tr("結盟","Alliance confirmed")
		"peace":return _tr("原生已確認和平","Native peace confirmed") if with_native else _tr("和平","Peace confirmed")
		"declare_war":return _tr("原生已確認宣戰","Native war declaration confirmed") if with_native else _tr("宣戰已結算","War declared")
		"betray":return _tr("原生已確認決裂","Native betrayal confirmed") if with_native else _tr("決裂已結算","Betrayal confirmed")
	return ""

func _meeting_caption(group: Dictionary) -> String:
	if str(group.get("kind",""))!="meeting":return ""
	var reason:=_meeting_reason(group)
	var state:=_meeting_state_name(str(group.get("meeting_state","")))
	match reason:
		"model_no_response","model_timeout","model_response_invalid","invalid_meeting_intent","invalid_acceptor","invalid_confirmation","deadline","expired","attempt_limit","repeated_discussion","agenda_stalled","participant_deferred","participant_declined","waiting_for_native_cooldown","authorization_changed","world_conditions_changed","model_failed","no_consensus":
			return _meeting_reason_name(reason)
		"retry_invalid_response":
			return state+" · "+_meeting_reason_name(reason)
		"native_confirmed":
			if not _confirmed_trade(group).is_empty():return _tr("貿易已結算","Trade settled")
			var agreement:=_confirmed_native_agreement(group)
			if not agreement.is_empty():return _settlement_name(agreement.kind)
			if _has_intent_claim(group):return _tr("結果未驗證","Result unverified")
		"native_rejected":
			return _native_rejection_caption(group)
	if _has_intent_claim(group) and str(group.get("meeting_state","")) in ["confirmed","settled","applied","executed"]:
		return _tr("結果未驗證","Result unverified")
	return state

# Older in-memory fixtures lacked agenda_stage. Map only known legacy
# states; an unknown explicit stage is not a reason to invent progress.
func _meeting_stage(group:Dictionary)->String:
	var stage:=str(group.get("agenda_stage",""))
	if not stage.is_empty():return stage if stage in ["opening","discussion","proposal","warning","response","confirmation","result"] else ""
	match str(group.get("meeting_state","")):
		"queued","invited","inviting","awaiting_reply","waiting","awaiting_response":return "opening"
		"discussing","active","discussion":return "discussion"
		"proposed","proposal","awaiting_acceptance":return "proposal"
		"awaiting_confirmation","awaiting_escalation_confirmation","accepted","agreed","pending_settlement":return "confirmation"
		"awaiting_escalation_response":return "response"
		"confirmed","settled","applied","executed","declined","rejected","native_rejected","deferred","defer","postponed","no_consensus","ended","expired","timeout","breakdown","broken","failed","cancelled","canceled":return "result"
	return ""

# Both successful settlement and typed rejection require the actual
# native diplomacy event for these exact two participants. Never use speech.
func _verified_native_diplomacy(group:Dictionary,event_type:String)->Array:
	var pair:=_meeting_pair(group)
	var verified:Array=[]
	if pair.size()!=2:return verified
	var intent_id:=_intent_id(group)
	var linked:=_has_intent_claim(group)
	if linked and intent_id.is_empty():return verified
	var expected_action:Variant=group.get("intent_action")
	var expected_origin:="model"
	if linked:
		if not expected_action is Dictionary:return verified
		var agenda_kind:=str(group.get("agenda",""))
		if agenda_kind=="war":agenda_kind="declare_war"
		if agenda_kind not in ["pact","peace","declare_war","betray"] or expected_action.get("kind")!=agenda_kind:return verified
		match group.get("source"):
			"native":expected_origin="local_rules"
			"model":expected_origin="model"
			_:return verified
	for row in group.get("events",[]):
		if not row is Dictionary:continue
		if linked and row.get("intent_id")!=intent_id:continue
		var native:Variant=row.get("native_event")
		if not native is Dictionary:continue
		var kind:Variant=native.get("kind")
		if not kind is Dictionary or kind.get("type")!="diplomacy":continue
		var event:Variant=kind.get("event")
		if not event is Dictionary or event.get("type")!=event_type or event.get("origin")!=expected_origin:continue
		var action:Variant=event.get("action")
		if not action is Dictionary or action.get("kind") not in (["pact","peace","declare_war","betray"] if linked else ["pact","peace"]):continue
		var actor:Variant=action.get("actor")
		var target:Variant=action.get("target")
		if not (actor is int or actor is float) or not (target is int or target is float):continue
		if not is_finite(float(actor)) or not is_finite(float(target)) or float(actor)!=floor(float(actor)) or float(target)!=floor(float(target)):continue
		var actual:Array=[int(actor),int(target)]
		actual.sort()
		if actual!=pair:continue
		var tick:Variant=native.get("tick")
		if linked:
			if actor!=expected_action.get("actor") or target!=expected_action.get("target") or action.kind!=expected_action.get("kind"):continue
			if not (tick is int or tick is float) or not is_finite(float(tick)) or float(tick)<0 or float(tick)!=floor(float(tick)) or row.get("tick")!=tick:continue
		verified.append({"event":event,"kind":str(action.kind),"actor":int(actor),"target":int(target),"tick":tick})
	return verified

func _confirmed_native_agreement(group:Dictionary)->Dictionary:
	if _has_intent_claim(group) and (_intent_id(group).is_empty() or _meeting_stage(group)!="result" or group.get("meeting_state")!="confirmed" or _meeting_reason(group)!="native_confirmed"):return {}
	var matching:Array=[]
	for row:Dictionary in _verified_native_diplomacy(group,"changed"):
		var event:Dictionary=row.event
		if (row.kind=="pact" and event.get("from")=="neutral" and event.get("to")=="allied") or (row.kind=="peace" and event.get("from")=="hostile" and event.get("to")=="neutral") or (row.kind=="declare_war" and event.get("from")=="neutral" and event.get("to")=="hostile") or (row.kind=="betray" and event.get("from")=="allied" and event.get("to")=="hostile"):
			matching.append(row)
	return matching[0] if matching.size()==1 else {}

func _native_rejection_name(reason:String)->String:
	match reason:
		"same_tribe":return _tr("同一部落","Same tribe")
		"unknown_tribe":return _tr("部落不存在","Unknown tribe")
		"extinct":return _tr("部落已滅亡","Tribe extinct")
		"cooldown":return _tr("外交冷卻尚未結束","Diplomatic cooldown active")
		"invalid_transition":return _tr("外交條件不符","Diplomatic conditions not satisfied")
		"relation_limit":return _tr("外交關係已達上限","Relation limit reached")
	return ""

func _native_rejection_caption(group:Dictionary)->String:
	var prefix:=_tr("原生結算拒絕","Native settlement rejected")
	var unavailable:=_tr("原生拒絕原因未提供","Native rejection reason unavailable")
	if group.get("agenda")=="trade":
		var detail:=_trade_rejection_text(group)
		return _tr("原生貿易拒絕","Native trade rejected")+" · "+(detail if not detail.is_empty() else unavailable)
	var declared:Variant=group.get("native_rejection")
	var declared_name:=_native_rejection_name(str(declared))
	var verified:=_verified_native_diplomacy(group,"rejected")
	if verified.size()==1:
		var reason:=str(verified[0].event.get("reason",""))
		var title:=_native_rejection_name(reason)
		if not title.is_empty() and (declared==null or str(declared)==reason):return prefix+" · "+title
		return prefix+" · "+unavailable
	# Native preflight may terminate before attempting any settlement. It
	# exposes a typed rejection directly; never manufacture a native event.
	for row in group.get("events",[]):
		if row is Dictionary and row.get("native_event")!=null:return prefix+" · "+unavailable
	if not declared_name.is_empty():
		return _tr("原生預檢拒絕","Native preflight rejected")+" · "+declared_name
	return prefix+" · "+unavailable

func _native_wait_text(group:Dictionary,compact:=false)->String:
	if _meeting_reason(group)!="waiting_for_native_cooldown":return ""
	var now:Variant=group.get("native_current_tick")
	var ready:Variant=group.get("native_ready_tick")
	var remaining:Variant=group.get("native_wait_remaining_ticks")
	for value in [now,ready,remaining]:
		if not (value is int or value is float) or not is_finite(float(value)) or float(value)<0 or float(value)!=floor(float(value)):return ""
	if compact:return _tr("剩餘 %d Tick","%d ticks remaining")%int(remaining)
	return _tr("目前 Tick %d · 可用 Tick %d · 剩餘 %d Tick","Current Tick %d · Ready Tick %d · %d ticks remaining")%[int(now),int(ready),int(remaining)]

func _show_meeting_header(group:Dictionary)->void:
	var meeting:=str(group.get("kind",""))=="meeting"
	# In compact view the selected Dialogue tab is already the heading.
	_headings[1].visible=not (meeting and _agenda_condensed)
	_meeting_header.visible=meeting
	_meeting_agenda.visible=meeting
	_meeting_result.visible=meeting
	if not meeting:
		_meeting_agenda.text=""
		_meeting_agenda.tooltip_text=""
		_meeting_result.text=""
		return
	var stage:=_meeting_stage(group)
	var keys:=["opening","discussion","proposal","confirmation","result"]
	var captions:PackedStringArray=[_tr("開場","Opening"),_tr("討論","Discussion"),_tr("提案","Proposal"),_tr("確認","Confirmation"),_tr("結果","Result")]
	if group.get("agenda") in ["war","declare_war","betray"]:
		keys=["opening","discussion","warning","response","confirmation","result"]
		captions=[_tr("開場","Opening"),_tr("討論","Discussion"),_tr("警告","Warning"),_tr("回覆","Response"),_tr("確認","Confirmation"),_tr("結果","Result")]
	var current:=keys.find(stage)
	if current>=0:captions[current]="【"+captions[current]+"】"
	var full_agenda:=" › ".join(captions) if current>=0 else _tr("會議議程未確認","Meeting agenda unconfirmed")
	var topic:=_meeting_topic(group)
	if not topic.is_empty():full_agenda=topic+" · "+full_agenda
	var source:=_meeting_source(group)
	if not source.is_empty():full_agenda=source+" · "+full_agenda
	_meeting_agenda.tooltip_text=full_agenda
	_meeting_agenda.text=("%d/%d · %s"%[current+1,keys.size(),captions[current]]) if _agenda_condensed and current>=0 else full_agenda
	var prefix:=_tr("會議結果：","Meeting result: ") if stage=="result" else _tr("會議進度：","Meeting progress: ")
	var status:=_meeting_caption(group)
	var reason:=_meeting_reason(group)
	if not reason.is_empty() and reason!="native_rejected" and not (reason=="native_confirmed" and _has_intent_claim(group) and _confirmed_native_agreement(group).is_empty()):
		var detail:=_meeting_reason_name(reason)
		if not status.contains(detail):status+=" · "+detail
	_meeting_result.text=prefix+status
	_meeting_result.tooltip_text=_meeting_result.text
	var correction_detail:=_meeting_correction_text(group)
	if not correction_detail.is_empty():_meeting_result.tooltip_text+=" · "+correction_detail
	var wait_detail:=_native_wait_text(group)
	if not wait_detail.is_empty():
		_meeting_result.text+=" · "+_native_wait_text(group,_agenda_condensed)
		_meeting_result.tooltip_text+=" · "+wait_detail
	if stage=="result" and reason=="native_confirmed":
		var trade:=_confirmed_trade(group)
		if not trade.is_empty():
			var trade_title:=_tr("貿易已結算","Trade settled")+" · #%d → #%d"%[trade.from,trade.to]
			var terms:=_trade_terms_text(trade.terms)
			_meeting_result.text=prefix+trade_title+(" · "+terms if not _agenda_condensed else "")
			_meeting_result.tooltip_text=prefix+trade_title+" · "+terms+" · Tick "+str(trade.tick)
			return
		var agreement:=_confirmed_native_agreement(group)
		if agreement.is_empty():
			_meeting_result.text=prefix+(_tr("結果未驗證 · 無精確關聯事件","Result unverified · No exact linked event") if _has_intent_claim(group) else _tr("原生已結算 · 原生事件明細未提供","Settled · Native event details unavailable"))
			_meeting_result.tooltip_text=_meeting_result.text
		else:
			var action_name:=_settlement_name(agreement.kind,true)
			var display_pair:="%s ↔ %s"%[_actor("tribe",agreement.actor),_actor("tribe",agreement.target)]
			var compact_pair:="#%d ↔ #%d"%[agreement.actor,agreement.target]
			_meeting_result.text=prefix+action_name+" · "+(compact_pair if _agenda_condensed else display_pair)
			_meeting_result.tooltip_text=prefix+action_name+" · "+display_pair
			if agreement.tick!=null:_meeting_result.tooltip_text+=" · Tick "+str(agreement.tick)


# Group outcomes are supplied by the native dialogue ledger. Public intent
# is not evidence of a fulfilled trade/help request, let alone actual combat.
func _ordinary_tick(group:Dictionary)->String:
	var tick:Variant=group.get("outcome_tick")
	if not (tick is int or tick is float) or not is_finite(float(tick)) or float(tick)<0 or float(tick)!=floor(float(tick)):return ""
	return "Tick "+str(int(tick))

func _ordinary_outcome(group:Dictionary)->String:
	if str(group.get("kind","")) not in ["resident","tribe"]:return ""
	match str(group.get("outcome_kind","")):
		"conversation":return _tr("交談","Conversation")
		"argument":return _tr("爭執","Argument")
		"decline":return _tr("拒絕／分歧","Decline / disagreement")
		"help":return _tr("求助","Request for help")
		"trade":return _tr("交易意圖","Trade intent")
		"fight":return _tr("戰鬥（已觀察）","Fight (observed)") if not _ordinary_tick(group).is_empty() else _tr("結果未確認","Outcome unconfirmed")
	return ""

func _ordinary_lifecycle(group:Dictionary)->String:
	if str(group.get("kind","")) not in ["resident","tribe"]:return ""
	match str(group.get("conversation_state","")):
		"awaiting_model":return _tr("等待模型回覆","Awaiting model reply")
		"awaiting_native":return _tr("等待原生回覆","Awaiting native reply")
		"awaiting_receipt":return _tr("等待原生結算","Awaiting native receipt")
		"closed":
			match str(group.get("conversation_end_reason","")):
				"completed":return _tr("已結束","Completed")
				"departed":return _tr("已離開","Departed")
				"expired":return _tr("已逾期","Expired")
				"superseded":return _tr("已轉換交談","Switched conversations")
				"context_changed":return _tr("處境改變","Situation changed")
				"urgent":return _tr("緊急狀態","Urgent situation")
				"revoked":return _tr("授權撤銷","Authorization revoked")
				"model_failed":return _tr("模型未完成回覆","Model reply incomplete")
				"no_speech":return _tr("未提供公開發言","No public speech")
				"invalid_speech":return _tr("公開發言無效","Invalid public speech")
				"no_new_speech":return _tr("沒有新的公開發言","No new public speech")
				"model_unavailable":return _tr("模型無法回覆","Model unavailable")
				"not_dispatched":return _tr("未派發模型請求","Model request not dispatched")
				"combat":return _tr("戰鬥中止交談","Conversation interrupted by combat")
				_:return _tr("已結束（原因未確認）","Ended (reason unconfirmed)")
	return ""

func _ordinary_summary(group:Dictionary)->String:
	var outcome:=_ordinary_outcome(group)
	var lifecycle:=_ordinary_lifecycle(group)
	if outcome.is_empty() and lifecycle.is_empty():return ""
	var tick:=_ordinary_tick(group) if str(group.get("outcome_kind","")) in ["argument","decline","help","trade","fight"] else ""
	if group.get("outcome_kind")=="conversation" and group.get("conversation_state")=="closed" and group.get("conversation_end_reason")!="completed":
		outcome=_tr("未完成","Incomplete")
	var parts:PackedStringArray=[]
	for line in [outcome,tick,lifecycle]:
		if not line.is_empty():parts.append(line)
	return " · ".join(parts)

func _group_caption(group:Dictionary)->String:
	var title:=_localized(group,"title")
	if group.get("kind")=="meeting":
		var topic:=_meeting_topic(group)
		var source:=_meeting_source(group)
		return title+(" · "+source if not source.is_empty() else "")+(" · "+topic if not topic.is_empty() else "")+" · "+_meeting_caption(group)
	# Native IDs, not list positions, survive reorder and bounded history.
	# Legacy rows have no generation; do not invent an encounter for them.
	var generation:Variant=group.get("generation")
	if group.get("kind")=="resident" and generation is String and not generation.is_empty():
		title=_tr("相遇 #","Encounter #")+generation+" · "+title
	var summary:=_ordinary_summary(group)
	return title if summary.is_empty() else summary+" · "+title

func _show_ordinary_header(group:Dictionary)->void:
	var summary:=_ordinary_summary(group)
	_ordinary_status.visible=not summary.is_empty()
	_ordinary_status.text=summary
	_ordinary_status.tooltip_text=summary
	if group.get("kind")!="meeting" and _ordinary_status.visible and _agenda_condensed:
		_headings[1].hide()

func _ordinary_empty_visible(group:Dictionary)->bool:
	# Status-only groups have no source yet. Never imply a model/native
	# utterance merely because a request awaits its receipt. Once a resident
	# session closes without speech, it is only a decision-monitor record.
	if group.get("kind")=="resident" and group.get("conversation_state")=="closed":return false
	return _source.selected==0 and str(group.get("kind","")) in ["resident","tribe"] and group.get("turns",[]) is Array and group.get("turns",[]).is_empty() and not _ordinary_lifecycle(group).is_empty()


func _matches(group: Dictionary,turns: Array,query: String) -> bool:
	if query.is_empty():return true
	if (_group_caption(group)+" "+str(group.get("id",""))+" "+_intent_id(group)+" "+_intent_trigger_name(group)+" "+_initiator_name(group)).to_lower().contains(query):return true
	for row: Dictionary in turns:
		if (_localized(row,"text")+" "+_actor(str(row.get("speaker_kind","")),row.get("speaker_id"))+" "+str(row.get("intent",""))+" "+_intent_name(str(row.get("intent","")))+" "+str(row.get("proposal",""))).to_lower().contains(query):return true
	return false

func _rebuild(force := false) -> void:
	if not is_instance_valid(_list):return
	var list_scroll:=_list.get_v_scroll_bar().value
	_visible_groups.clear()
	_list.clear()
	var query:=_search.text.strip_edges().to_lower()
	var selected:=-1
	for value in _groups:
		if not value is Dictionary or not _matches_category(value):continue
		var id:=str(value.get("id",""))
		var turns:=_filtered_turns(value)
		var meeting:=str(value.get("kind",""))=="meeting"
		var meeting_empty:bool=meeting and value.get("turns",[]) is Array and value.get("turns",[]).is_empty()
		# Explicit source identifies pending agenda receipts without fabricating a
		# speaker. Older meeting records were model-only.
		var group_source:=str(value.get("source","model"))
		var meeting_visible:bool=meeting_empty and (_source.selected==0 or (_source.selected==1 and group_source=="model") or (_source.selected==2 and group_source=="native"))
		if id.is_empty() or (turns.is_empty() and not meeting_visible and not _ordinary_empty_visible(value)) or not _matches(value,turns,query):continue
		var pos:=_visible_groups.size()
		_visible_groups.append(value)
		var caption:=_group_caption(value)
		var residents_only:=str(value.get("kind",""))=="resident"
		_list.add_item(caption+"  ·  "+str(turns.size()),Shell.icon_texture("residents" if residents_only else "tribes",id==_group_id))
		var participants:PackedStringArray=[]
		for participant in value.get("participants",[]):
			if participant is Dictionary:
				participants.append(_actor(str(participant.get("kind","")),participant.get("id")))
		_list.set_item_tooltip(pos,caption+"\n"+", ".join(participants))
		if id==_group_id:selected=pos
	if selected<0 and not _visible_groups.is_empty():selected=0
	_list_summary.text=_tr("%d 組對話 · 點選查看發言","%d conversations · select to read")%_visible_groups.size()
	_empty.text=_tr("尚未啟用對話紀錄。請至 AI 設定開啟。","Dialogue logging is off. Enable it in AI settings.") if not _enabled else _tr("目前沒有符合條件的對話。","No conversations match the filters.")
	_empty.visible=selected<0
	_list.visible=selected>=0
	if selected<0:
		_group_id=""
		_turn_id=""
		_turns.clear()
		_show_chat(true)
		_show_meeting_header({})
		_show_ordinary_header({})
		_show_evidence({})
		return
	_list.select(selected)
	_list.get_v_scroll_bar().value=list_scroll
	_show_group(selected,force)

func _select_group(index: int) -> void:
	_show_group(index,true)
	if _compact:_select_page(1)

func _show_group(index: int,force: bool) -> void:
	if index<0 or index>=_visible_groups.size():return
	var group:Dictionary=_visible_groups[index]
	var changed:=_group_id!=str(group.get("id",""))
	var prior_turns:=_turns
	var follow_latest:=not _pause.button_pressed and (prior_turns.is_empty() or _turn_id==str(prior_turns[-1].get("id","")))
	_group_id=str(group.get("id",""))
	_turns=_filtered_turns(group)
	var found:=false
	for row:Dictionary in _turns:
		if str(row.get("id",""))==_turn_id:found=true
	if changed or not found or (follow_latest and prior_turns!=_turns):
		_turn_id=str(_turns[-1].get("id","")) if not _turns.is_empty() else ""
	if force or changed or prior_turns!=_turns or _chat_dirty:
		_show_chat(changed,follow_latest)
	_show_meeting_header(group)
	_show_ordinary_header(group)
	_show_evidence(group)

func _show_chat(group_changed: bool,follow_latest := true) -> void:
	_scroll_generation+=1
	var old_scroll:=_chat.scroll_vertical
	for child in _chat_stack.get_children():
		if child!=_chat_empty:
			_chat_stack.remove_child(child)
			child.queue_free()
	_bubble_spacers.clear()
	_chat_empty.visible=_turns.is_empty()
	_chat_empty.text=_tr("選擇左側對話，閱讀角色的公開發言。","Choose a conversation to read public in-character speech.")
	var meeting_group:=false
	var formal_group:=false
	for group:Dictionary in _visible_groups:
		if str(group.get("id",""))!=_group_id:continue
		meeting_group=str(group.get("kind",""))=="meeting"
		formal_group=meeting_group and not _intent_id(group).is_empty()
		if _turns.is_empty():
			if meeting_group:_chat_empty.text=_tr("此會議尚無公開發言。請查看決策與證據。","No public speech yet in this meeting. See decision and evidence.")
			elif not _ordinary_lifecycle(group).is_empty():_chat_empty.text=_tr("尚無公開發言；上方顯示實際狀態。","No public speech yet; actual status is shown above.")
		break
	var first_actor: String=""
	for row: Dictionary in _turns:
		var id:=str(row.get("id",""))
		var actor_key:=str(row.get("speaker_kind",""))+":"+str(row.get("speaker_id",""))
		if first_actor.is_empty():first_actor=actor_key
		var other:=actor_key!=first_actor
		var line:=HBoxContainer.new()
		line.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		line.add_theme_constant_override("separation",10)
		_chat_stack.add_child(line)
		var spacer:=Control.new()
		spacer.custom_minimum_size.x=28 if _compact else 64
		_bubble_spacers.append(spacer)
		var avatar:=PanelContainer.new()
		avatar.custom_minimum_size=Vector2(50,50)
		avatar.size_flags_vertical=Control.SIZE_SHRINK_BEGIN
		var avatar_style:=Shell.panel_style("status")
		avatar_style.bg_color=Color("#33493D") if other else Color("#3F3930")
		avatar_style.border_color=Shell.GOLD if id==_turn_id else Shell.LINE
		for side in [SIDE_LEFT,SIDE_RIGHT,SIDE_TOP,SIDE_BOTTOM]:avatar_style.set_content_margin(side,7)
		avatar.add_theme_stylebox_override("panel",avatar_style)
		var icon:=TextureRect.new()
		icon.texture=Shell.icon_texture("residents" if row.get("speaker_kind")=="resident" else "tribes",other)
		icon.custom_minimum_size=Vector2(34,34)
		icon.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		avatar.add_child(icon)
		var bubble:=VBoxContainer.new()
		bubble.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		bubble.add_theme_constant_override("separation",3)
		if other:
			line.add_child(spacer)
			line.add_child(bubble)
			line.add_child(avatar)
		else:
			line.add_child(avatar)
			line.add_child(bubble)
			line.add_child(spacer)
		var actor_text:=_actor(str(row.get("speaker_kind","")),row.get("speaker_id"))
		var header:Button=app._button(actor_text,_select_turn.bind(id))
		header.flat=true
		header.clip_text=true
		header.alignment=HORIZONTAL_ALIGNMENT_RIGHT if other else HORIZONTAL_ALIGNMENT_LEFT
		header.tooltip_text=actor_text+" · "+_tr("查看決策與證據","View decisions and evidence")
		bubble.add_child(header)
		var meta_text:="%s  ·  Tick %d"%[_source_name(str(row.get("source",""))),int(row.get("tick",0))]
		if formal_group and row.get("intent")!=null:meta_text+=" · "+_intent_name(str(row.intent))
		var meta:=_label(bubble,meta_text,13,Shell.MUTED)
		meta.horizontal_alignment=HORIZONTAL_ALIGNMENT_RIGHT if other else HORIZONTAL_ALIGNMENT_LEFT
		var card:=PanelContainer.new()
		card.name="DialogueTurn_"+id.validate_node_name()
		card.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		var style:=Shell.panel_style("card")
		style.bg_color=Color("#304238") if other else Shell.PANEL
		style.border_color=Shell.GOLD if id==_turn_id else Shell.LINE
		style.content_margin_left=14
		style.content_margin_right=14
		style.content_margin_top=10
		style.content_margin_bottom=10
		card.add_theme_stylebox_override("panel",style)
		card.mouse_filter=Control.MOUSE_FILTER_STOP
		card.tooltip_text=header.tooltip_text
		card.gui_input.connect(func(event: InputEvent):
			if event is InputEventMouseButton and event.button_index==MOUSE_BUTTON_LEFT and event.pressed:_select_turn(id))
		bubble.add_child(card)
		var speech:=_localized(row,"text")
		if speech.is_empty() and meeting_group:
			_label(card,_tr("（僅會議意圖，未提供公開發言）","(Meeting intent only; no public speech)"),14,Shell.MUTED)
		else:_label(card,speech,16,Shell.INK)
	_chat_dirty=false
	var target:=-1 if not _pause.button_pressed and (group_changed or follow_latest) else (0 if group_changed else old_scroll)
	_scroll_chat.call_deferred(target,_scroll_generation)

func _scroll_chat(target: int,generation: int) -> void:
	if generation!=_scroll_generation or not is_instance_valid(_chat):return
	_chat.scroll_vertical=int(_chat.get_v_scroll_bar().max_value) if target<0 else target

func _select_turn(id: String) -> void:
	_turn_id=id
	_show_chat(false,false)
	for group:Dictionary in _visible_groups:
		if str(group.get("id",""))==_group_id:
			_show_evidence(group)
			break
	if _compact:_select_page(2)

func _show_evidence(group: Dictionary) -> void:
	var selected: Dictionary={}
	for row:Dictionary in _turns:
		if str(row.get("id",""))==_turn_id:
			selected=row
			break
	_intent.text="—"
	_proposal.text="—"
	_processing.text="—"
	_processing.add_theme_color_override("font_color",Shell.INK)
	if selected.is_empty():
		_decision.text=_tr("尚未選擇發言。","No speech selected.")
	else:
		_proposal.text=_proposal_name(selected.get("proposal"))
		var error: Variant=selected.get("error")
		var intent: Variant=selected.get("intent")
		var status:=str(selected.get("status",""))
		_decision.text=_actor(str(selected.get("speaker_kind","")),selected.get("speaker_id"))+"\n"+_source_name(str(selected.get("source","")))+" · Tick "+str(int(selected.get("tick",0)))
		_intent.text=_intent_name(str(intent)) if intent!=null else "—"
		_processing.text=_status_name(status)
		if status in ["applied","executed"]:_processing.add_theme_color_override("font_color",Shell.LIME)
		elif status in ["pending","waiting","dispatched","queued","accepted","dispute_recorded","crisis_recorded","pledge_recorded","recorded","diplomacy_proposed"]:_processing.add_theme_color_override("font_color",Shell.GOLD)
		if error!=null and not str(error).is_empty():_processing.text+="\n"+_tr("錯誤：","Error: ")+str(error)
	var ordinary:=_ordinary_summary(group)
	if not ordinary.is_empty():
		_decision.text=_tr("對話結果：","Conversation outcome: ")+ordinary+"\n"+_decision.text
		if str(group.get("outcome_kind","")) in ["argument","decline","help","trade"]:
			_processing.text+="\n"+_tr("公開意圖，未證明行動完成。","Public intent; not proof of completed action.")
		elif group.get("outcome_kind")=="fight" and not _ordinary_tick(group).is_empty():
			_processing.text+="\n"+_tr("原生實際觀察。","Native observation.")
	if str(group.get("kind",""))=="meeting":
		var correction_detail:=_meeting_correction_text(group)
		if not correction_detail.is_empty():_processing.text+="\n"+correction_detail
		_decision.text=_tr("會議狀態：","Meeting status: ")+_meeting_caption(group)+"\n"+_decision.text
		var source:=_meeting_source(group)
		var initiator:=_initiator_name(group)
		if not source.is_empty():_decision.text+="\n"+source
		if not initiator.is_empty():_decision.text+=" · "+initiator
		var intent_id:=_intent_id(group)
		if not intent_id.is_empty():
			_decision.text+="\n"+_tr("外交意向 #","Diplomatic intent #")+intent_id
			var trigger:=_intent_trigger_name(group)
			if not trigger.is_empty():_processing.text+="\n"+_tr("發起原因：","Opening trigger: ")+trigger
			var action:Variant=group.get("intent_action")
			if action is Dictionary:
				_proposal.text=_tr("外交意向（尚非結算證據）：","Diplomatic intent (not settlement evidence): ")+_proposal_name(action.get("kind"))+"\n"+_actor("tribe",action.get("actor"))+" → "+_actor("tribe",action.get("target"))
		if group.get("expected_speaker")!=null:
			_decision.text+="\n"+_tr("等待：","Awaiting: ")+_actor("tribe",group.expected_speaker)
		var offer:Variant=group.get("offer")
		if offer is Dictionary:
			_proposal.text=_proposal_name(offer.get("agreement"))
			if not _trade_terms(offer.get("agreement")).is_empty() and offer.get("proposer")!=null:
				_proposal.text=_actor("tribe",offer.proposer)+" · "+_proposal.text
				var offer_number:=_trade_offer_number(group)
				if offer_number>1:_proposal.text=_tr("反提案 %d：","Counterproposal %d: ")%(offer_number-1)+_proposal.text
				elif bool(selected.get("counterproposal",false)) and selected.get("proposal_token")==offer.get("token"):
					_proposal.text=_tr("反提案：","Counterproposal: ")+_proposal.text
				if not _trade_terms(selected.get("proposal")).is_empty() and selected.get("proposal_token")!=offer.get("token"):
					_proposal.text+="\n"+_tr("選取發言：","Selected speech: ")+_proposal_name(selected.get("proposal"))
			if bool(offer.get("peer_accepted",false)):
				_proposal.text+="\n"+(_tr("對方曾同意","Peer previously accepted") if _meeting_stage(group)=="result" else _tr("對方已同意（尚未結算）","Peer accepted (not settled)"))

		var topic:=_meeting_topic(group)
		if not topic.is_empty():_processing.text+="\n"+_tr("議題：","Agenda: ")+topic
		var settled_trade:=_confirmed_trade(group) if _meeting_reason(group)=="native_confirmed" else {}
		if not settled_trade.is_empty():_processing.text+="\n"+_tr("原生貿易已結算：","Native trade settled: ")+_actor("tribe",settled_trade.from)+" · "+_trade_terms_text(settled_trade.terms)+" · "+_actor("tribe",settled_trade.to)+" · Tick "+str(settled_trade.tick)
		var meeting_reason:=_meeting_reason(group)
		if not meeting_reason.is_empty():
			var reason_text:=_native_rejection_caption(group) if meeting_reason=="native_rejected" else _meeting_reason_name(meeting_reason)
			if meeting_reason=="native_confirmed" and _has_intent_claim(group) and _confirmed_native_agreement(group).is_empty():reason_text=_tr("結果未驗證","Result unverified")
			_processing.text+="\n"+_tr("會議原因：","Meeting reason: ")+reason_text
		var wait_detail:=_native_wait_text(group)
		if not wait_detail.is_empty():_processing.text+="\n"+wait_detail
		var dispatched:Variant=group.get("attempts_dispatched")
		var remaining:Variant=group.get("attempts_remaining")
		if group.get("source")=="native":
			_processing.text+="\n"+_tr("本場由原生規則討論，無模型派發。","Native-rule deliberation; no model dispatch.")
		elif (dispatched is int or dispatched is float) and (remaining is int or remaining is float):
			_processing.text+="\n"+_tr("模型派發：%d 次 · 剩餘 %d 次","Model dispatches: %d · %d remaining")%[int(dispatched),int(remaining)]
		var limit:Variant=group.get("attempts_limit")
		var deadline:Variant=group.get("deadline_seconds")
		if group.get("source")!="native" and (limit is int or limit is float) and (deadline is int or deadline is float):
			_processing.text+="\n"+_tr("本場派發上限：%d 次 · 期限 %d 秒","Meeting dispatch limit: %d · %d-second deadline")%[int(limit),int(deadline)]

	_show_facts(selected.get("facts"),group)
	if _has_intent_claim(group):
		var receipt:=_confirmed_native_agreement(group) if _meeting_reason(group)=="native_confirmed" and _meeting_stage(group)=="result" else {}
		if not receipt.is_empty():
			_events.text=_tr("精確意向結算證據","Exact-intent settlement evidence")+"\n"+_tr("意向 #","Intent #")+_intent_id(group)+" · Tick "+str(receipt.tick)+"\n"+_settlement_name(receipt.kind,true)+" · "+_actor("tribe",receipt.actor)+" → "+_actor("tribe",receipt.target)+"\n"+_relation_name(receipt.event.get("from"))+" → "+_relation_name(receipt.event.get("to"))
		else:
			_events.text=_tr("尚無精確關聯的結算事件；不得據此認定外交關係已改變。","No exact linked settlement event; no established change in diplomatic relations.")
			if _meeting_reason(group)=="native_rejected" and _meeting_stage(group)=="result":
				var rejected:=_verified_native_diplomacy(group,"rejected")
				if rejected.size()==1:
					var row:Dictionary=rejected[0]
					_events.text+="\n"+_tr("精確意向的拒絕事件","Exact-intent rejection event")+" · Tick "+str(row.tick)+"\n"+_native_rejection_caption(group)
		return
	_events.text=_tr("不代表由本次發言造成","Not proof of causation")
	var count:=0
	for value in group.get("events",[]):
		if value is Dictionary:
			_events.text+="\n\nT%d · %s"%[int(value.get("tick",0)),_localized(value,"text")]
			count+=1
	if count==0:_events.text+="\n"+_tr("暫無相關事件。","No related events.")

func layout_is_usable() -> bool:
	if not visible:return false
	for part in [_search,_source,_pause,_panes]+_category_buttons:
		if not part.is_visible_in_tree() or part.size.x<64 or part.size.y<22:return false
	for card in _cards:
		if card.visible and (card.size.x<90 or card.size.y<80):return false
	return true
