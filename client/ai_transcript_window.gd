extends Window
## Human-only view over the native bounded, session-scoped transcript.
## No inference, tick, filesystem, save or provider control is implemented here.
const Shell = preload("res://hud_shell.gd")
const DialoguePanel = preload("res://ai_dialogue_panel.gd")
var app: Control
var supported := false
var content: Control
var _rows: Array = []
var _filtered: Array = []
var _selection := ""
var _world_id := 0
var _scope_filter: OptionButton
var _status_filter: OptionButton
var _model_filter: OptionButton
var _order_filter: OptionButton
var _list: ItemList
var _detail: VBoxContainer
var _panes: BoxContainer
var _detail_scroll: ScrollContainer
var _header_scroll: ScrollContainer
var _observation: Label
var _system: Label
var _response: Label
var _status: Label
var _summary: Label
var _system_toggle: Button
var _close: Button
var _heading: Label
var _modal_notice: Label
var _titles: Array[Label] = []
var _filter_labels: Array[Label] = []
var _scopes := ["all","tribe","resident","local"]
var _states := [""]
var _models := [""]
var _show_system := false
var _revision_key := ""
var _dialogue: VBoxContainer
var _dialogue_enabled:=false
var _dialogue_view:=false
var _dialogue_world_id:=0
var _dialogue_revision:=""
var _dialogue_button: Button
var _raw_button: Button
var _raw_filters: GridContainer

func setup(owner: Control) -> void:
	app=owner
	name="NativeAITranscriptWindow"
	hide()
	supported=DisplayServer.get_name()!="headless" and DisplayServer.has_feature(DisplayServer.FEATURE_SUBWINDOWS)
	force_native=true
	transient=false
	exclusive=false
	gui_embed_subwindows=true
	min_size=Vector2i(560,560)
	size=Vector2i(1120,800)
	preload("res://display_density.gd").configure(self)
	close_requested.connect(close)
	size_changed.connect(_resize)
	dpi_changed.connect(_resize)
	var bg:=ColorRect.new()
	bg.color=Shell.BACK
	bg.mouse_filter=Control.MOUSE_FILTER_IGNORE
	add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margin:=MarginContainer.new()
	add_child(margin)
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for edge in ["left","right","top","bottom"]: margin.add_theme_constant_override("margin_"+edge,12)
	content=margin
	var outer:=app._column(margin) as VBoxContainer
	_header_scroll=ScrollContainer.new()
	_header_scroll.name="TranscriptHeaderScroll"
	_header_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.follow_focus=true
	outer.add_child(_header_scroll)
	var top:=app._column(_header_scroll) as VBoxContainer
	top.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	var header:=app._row(top) as HBoxContainer
	_heading=app._label("",22,Shell.GOLD)
	_heading.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_heading.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	header.add_child(_heading)
	_close=app._button("",close,"AITranscriptClose")
	header.add_child(_close)
	_summary=_line(top,Shell.MUTED)
	_modal_notice=_line(top,Shell.GOLD)
	_modal_notice.hide()
	var views:=app._row(top) as HBoxContainer
	_dialogue_button=app._button("",_set_dialogue_view.bind(true),"DialogueViewConversation")
	_raw_button=app._button("",_set_dialogue_view.bind(false),"DialogueViewRaw")
	for button in [_dialogue_button,_raw_button]:
		button.size_flags_horizontal=Control.SIZE_SHRINK_BEGIN
		button.clip_text=false
		views.add_child(button)
	var filters:=GridContainer.new()
	_raw_filters=filters
	filters.columns=4
	filters.add_theme_constant_override("h_separation",8)
	top.add_child(filters)
	_scope_filter=_filter(filters)
	_model_filter=_filter(filters)
	_status_filter=_filter(filters)
	_order_filter=_filter(filters)
	# BoxContainer vertical orientation can change without reparenting the same
	# selected list and detail. No resize occurs in the main game viewport.
	_panes=BoxContainer.new()
	_panes.size_flags_vertical=Control.SIZE_EXPAND_FILL
	_panes.add_theme_constant_override("separation",10)
	outer.add_child(_panes)
	var left:=VBoxContainer.new()
	left.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	left.size_flags_vertical=Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio=0.72
	_panes.add_child(left)
	_titles.append(_line(left,Shell.GOLD))
	_list=ItemList.new()
	_list.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_list.size_flags_vertical=Control.SIZE_EXPAND_FILL
	_list.auto_height=false
	_list.auto_width=false
	_list.fixed_column_width=180
	_list.same_column_width=true
	_list.max_columns=1
	_list.item_selected.connect(_select)
	left.add_child(_list)
	_detail_scroll=ScrollContainer.new()
	_detail_scroll.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_detail_scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL
	_detail_scroll.size_flags_stretch_ratio=1.35
	_detail_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_panes.add_child(_detail_scroll)
	_detail=VBoxContainer.new()
	_detail.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_detail.add_theme_constant_override("separation",10)
	_detail_scroll.add_child(_detail)
	_status=_line(_detail,Shell.GOLD)
	_titles.append(_line(_detail,Shell.GOLD))
	_response=_line(_detail,Shell.INK)
	_system_toggle=app._button("",_toggle_system)
	_detail.add_child(_system_toggle)
	_system=_line(_detail,Shell.SOFT)
	_system.hide()
	_titles.append(_line(_detail,Shell.GOLD))
	_observation=_line(_detail,Shell.INK)
	_dialogue=DialoguePanel.new()
	outer.add_child(_dialogue)
	_dialogue.setup(app)
	_dialogue.hide()
	app.settings_center.visibility_changed.connect(sync_modal)
	app.ai_world_wizard.visibility_changed.connect(sync_modal)
	app.debug_mcp.prompt.visibility_changed.connect(sync_modal)
	localize()
	_resize()

func _line(parent: Container,tint: Color) -> Label:
	var label: Label=app._label("",16,tint)
	label.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label

func _filter(parent: Container) -> OptionButton:
	var col:=VBoxContainer.new()
	col.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	parent.add_child(col)
	var title_label:=_line(col,Shell.MUTED)
	_filter_labels.append(title_label)
	var field:=OptionButton.new()
	field.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	field.fit_to_longest_item=false
	field.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	field.custom_minimum_size.y=36
	field.item_selected.connect(func(_idx: int): _update_list())
	col.add_child(field)
	return field

func _tr(zh: String,en: String) -> String:
	return app._tr(zh,en)

func _fill(field: OptionButton, labels: Array, selected: int, keys: Array = []) -> void:
	field.clear()
	for i in labels.size():
		field.add_item(str(labels[i]))
		if i<keys.size():field.set_item_metadata(i,keys[i])
	field.select(clampi(selected,0,labels.size()-1))

func _status_text(raw: String) -> String:
	match raw:
		"pending","waiting","dispatched": return _tr("等待回覆","Waiting")
		"accepted": return _tr("已接受","Accepted")
		"applied","executed": return _tr("已執行","Applied")
		"dispute_recorded": return _tr("糧食爭端已登記（未結算）","Food dispute recorded, not settled")
		"diplomacy_proposed": return _tr("外交意向已登記（未結算）","Diplomatic intent recorded, not settled")
		"crisis_recorded": return _tr("危機選擇已登記（未結算）","Crisis choice recorded, not settled")
		"pledge_recorded": return _tr("糧約已登記（未結算）","Pledge recorded, not settled")
		"queued": return _tr("已排入決策","Queued")
		"rejected": return _tr("已拒絕","Rejected")
		"cancelled","canceled": return _tr("已取消","Cancelled")
		"failed","failure","error": return _tr("失敗","Failed")
		"stale": return _tr("過期","Stale")
		"paused": return _tr("已暫停","Paused")
		"outcome_untracked": return _tr("結果追蹤已結束","Outcome tracking ended")
		"fallback","local","local_rules": return _tr("離線規則（非模型）","Offline rule (not model)")
	return raw

# Orthogonal to the native action receipt: even a missing/invalid public
# utterance can accompany an action that the simulation actually executed.
func _dialogue_outcome_text(row:Dictionary) -> String:
	if row.get("actor_kind")!="resident":return ""
	match row.get("dialogue_outcome"):
		"no_speech":return _tr("缺少公開發言","Missing public speech")
		"invalid_speech":return _tr("公開發言無效","Invalid public speech")
		"speech_supplied":return _tr("已提供公開發言","Public speech supplied")
	return ""

func _scope_text(raw: String) -> String:
	match raw:
		"tribe":return _tr("部落","Tribe")
		"resident":return _tr("居民","Resident")
		"local","fallback":return _tr("離線規則","Offline rule")
	return raw

func localize() -> void:
	if not is_instance_valid(content):return
	title=_tr("GenesisMap AI 對話監控台","GenesisMap AI Conversation Monitor")
	_heading.text=_tr("AI 對話監控台","AI conversation monitor")
	_close.text=_tr("關閉","Close")
	_dialogue_button.text=_tr("角色對話","Character dialogue")
	_raw_button.text=_tr("原始紀錄","Raw transcript")
	_dialogue_button.tooltip_text=_dialogue_button.text
	_raw_button.tooltip_text=_raw_button.text
	_dialogue.localize()
	_set_dialogue_view(_dialogue_view,false)
	_summary.text=_tr("同一世界 · 唯讀 · 僅工作階段記憶 · 不增加模型請求","Shared world · read-only · session memory only · no extra model requests")
	_modal_notice.text=_tr("主窗正在確認操作；完成或取消後恢復操作。","Main window is awaiting confirmation; complete or cancel to resume.")
	_titles[0].text=_tr("決策回合","Decision rounds")
	_titles[1].text=_tr("公開模型回覆","Public model response")
	_titles[2].text=_tr("此次模型請求的遊戲觀察","Observation for this model request")
	var labels=[_tr("角色","Actor"),_tr("模型／連線","Model / profile"),_tr("狀態","Status"),_tr("時間排序","Time order")]
	for i in _filter_labels.size():_filter_labels[i].text=labels[i]
	_fill(_order_filter,[_tr("最新優先","Newest first"),_tr("最早優先","Oldest first")],_order_filter.selected,["newest","oldest"])
	_update_filters()
	_update_list()
	_resize()

func _toggle_system() -> void:
	_show_system=not _show_system
	_system.visible=_show_system and not _selection.is_empty()
	_system_toggle.text=_tr("收合遊戲 System Prompt","Collapse game system prompt") if _show_system else _tr("展開遊戲 System Prompt","Expand game system prompt")

func _resize() -> void:
	if not is_instance_valid(content):return
	var text_scale: float=app._effective_hud_text_scale(mode in [Window.MODE_FULLSCREEN,Window.MODE_EXCLUSIVE_FULLSCREEN])
	theme=Shell.make_theme(app.hud_large_text,text_scale)
	app._resize_label_tree(content,text_scale)
	_panes.vertical=content.size.x<896
	_list.fixed_column_width=maxi(160,int(content.size.x*(0.33 if not _panes.vertical else 0.94)))
	_list.add_theme_font_size_override("font_size",Shell.font_pixels(19 if app.hud_large_text else 15,text_scale))
	_filter_labels[0].get_parent().get_parent().columns=2 if _panes.vertical else 4
	var extended: bool=app.hud_font_size>app.HUD_DEFAULT_FONT_SIZE
	_header_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if extended and not _dialogue_view else ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if extended and not _dialogue_view else ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.custom_minimum_size.y=minf(225.0,maxf(100.0,size.y*0.38)) if extended and not _dialogue_view else 0.0
	_dialogue.resize_view(Vector2(size)-Vector2(24,24),text_scale)

func _has_modal() -> bool:
	return app.settings_center.visible or app.ai_world_wizard.visible or app.debug_mcp.prompt.visible or not app.debug_mcp.pending.is_empty()

func can_open() -> bool:
	return supported and not app.tutorial_active and not _has_modal()

func sync_modal() -> void:
	if not is_instance_valid(content):return
	var blocked:=_has_modal()
	if blocked and visible and not gui_disable_input:
		for field in [_scope_filter,_model_filter,_status_filter,_order_filter]:field.get_popup().hide()
		_dialogue.close_popups()
		app.get_window().grab_focus()
	gui_disable_input=blocked
	_modal_notice.visible=blocked
	app._sync_ai_transcript_toggle()

func toggle() -> void:
	if gui_disable_input:return
	if visible: close()
	elif can_open():
		if size.x<min_size.x or size.y<min_size.y:size=Vector2i(1120,800)
		refresh()
		show()
		_resize()
		grab_focus()
		app._sync_ai_transcript_toggle()

func close() -> void:
	hide()
	# Drop the secondary UI copy; the core retains the bounded session ledger.
	_rows.clear()
	_filtered.clear()
	_dialogue.clear_data()
	_dialogue_enabled=false
	_dialogue_world_id=0
	_dialogue_revision=""
	_set_dialogue_view(false,false)
	_list.clear()
	_selection=""
	_revision_key=""
	_show_system=false
	_update_filters()
	_show_empty()
	app._sync_ai_transcript_toggle()

func _set_dialogue_view(enabled: bool, update_size := true) -> void:
	_dialogue_view=enabled
	_dialogue.visible=enabled
	_raw_filters.visible=not enabled
	_panes.visible=not enabled
	Shell.dock_tab_style(_dialogue_button,enabled)
	Shell.dock_tab_style(_raw_button,not enabled)
	if update_size:_resize()

func _refresh_dialogue() -> void:
	if not app.world.has_method("ai_dialogue_revision") or not app.world.has_method("ai_dialogue_json"):return
	var world_id:int=app.world.get_instance_id()
	var revision:=str(app.world.ai_dialogue_revision())
	if world_id==_dialogue_world_id and revision==_dialogue_revision:return
	var value:Variant=JSON.parse_string(app.world.ai_dialogue_json())
	if not value is Dictionary:return
	var enabled:=bool(value.get("enabled",false))
	var changed:=world_id!=_dialogue_world_id or enabled!=_dialogue_enabled
	_dialogue_world_id=world_id
	_dialogue_revision=revision
	_dialogue_enabled=enabled
	_dialogue.set_data(value,world_id)
	if changed:_set_dialogue_view(enabled)

func refresh() -> void:
	if is_instance_valid(app.world):_refresh_dialogue()
	if not is_instance_valid(app.world) or not app.world.has_method("ai_transcript_json") or not app.world.has_method("ai_transcript_revision"):return
	var world_id: int=app.world.get_instance_id()
	var revision_key:=str(app.world.ai_transcript_revision())
	if world_id==_world_id and revision_key==_revision_key:return
	var raw: String=app.world.ai_transcript_json()
	var data=JSON.parse_string(raw)
	if not data is Dictionary or not data.get("rows") is Array:return
	if world_id!=_world_id:
		_selection=""
		_show_system=false
	_world_id=world_id
	_revision_key=revision_key
	_rows=data.rows
	_update_filters()
	_update_list()

func _update_filters() -> void:
	var old_state: String=_states[_status_filter.selected] if _status_filter.selected>=0 and _status_filter.selected<_states.size() else ""
	var old_model: String=_models[_model_filter.selected] if _model_filter.selected>=0 and _model_filter.selected<_models.size() else ""
	_states=[""]
	_models=[""]
	for row: Dictionary in _rows:
		var state:=str(row.get("status",""))
		var model:=_model_key(row)
		if not state.is_empty() and not _states.has(state):_states.append(state)
		if not model.is_empty() and not _models.has(model):_models.append(model)
	_states.sort()
	_models.sort()
	var old_scope: String=_scopes[_scope_filter.selected] if _scope_filter.selected>=0 and _scope_filter.selected<_scopes.size() else "all"
	_scopes=["all","tribe","resident","local"]
	var scope_labels: Array=[_tr("全部角色","All actors"),_tr("部落","Tribes"),_tr("居民","Residents"),_tr("離線規則","Offline rules")]
	for row: Dictionary in _rows:
		var kind:=str(row.get("actor_kind",""))
		var id:=int(row.get("actor_id",0))
		var key: String="%s:%d" % [kind,id]
		if id>0 and kind in ["tribe","resident"] and not _scopes.has(key):
			_scopes.append(key)
			scope_labels.append("%s #%d" % [_scope_text(kind),id])
	_fill(_scope_filter,scope_labels,_scopes.find(old_scope),_scopes)
	var sl: Array=[]
	var ml: Array=[]
	for state in _states:sl.append(_tr("全部狀態","All statuses") if state=="" else _status_text(state))
	for model in _models:ml.append(_tr("所有模型","All models") if model=="" else model)
	_fill(_status_filter,sl,_states.find(old_state),_states)
	_fill(_model_filter,ml,_models.find(old_model),_models)

func _model_key(row: Dictionary) -> String:
	var profile:=str(row.get("profile",""))
	var model:=str(row.get("model",""))
	return profile+" · "+model if not profile.is_empty() or not model.is_empty() else ""

func _is_local(row: Dictionary) -> bool:
	return str(row.get("status","")) in ["fallback","local","local_rules"] or str(row.get("source","")) in ["local","fallback","local_rules"] or str(row.get("actor_kind","")) in ["local","fallback","local_rules"]

func _update_list() -> void:
	if not is_instance_valid(_list):return
	_filtered=[]
	var scope: String=_scopes[maxi(0,_scope_filter.selected)]
	var status: String=_states[maxi(0,_status_filter.selected)]
	var model: String=_models[maxi(0,_model_filter.selected)]
	for row: Dictionary in _rows:
		if scope=="local" and not _is_local(row):continue
		if scope.contains(":"):
			if scope!="%s:%d" % [str(row.get("actor_kind","")),int(row.get("actor_id",0))]:continue
		elif scope not in ["local","all"] and str(row.get("actor_kind",""))!=scope:continue
		if not status.is_empty() and str(row.get("status",""))!=status:continue
		if not model.is_empty() and _model_key(row)!=model:continue
		_filtered.append(row)
	# Native ledger guarantees oldest to newest insertion order.
	if _order_filter.selected==0:_filtered.reverse()
	var chosen:=-1
	var scroll_pos:=_list.get_v_scroll_bar().value
	_list.clear()
	for i in _filtered.size():
		var row: Dictionary=_filtered[i]
		var label: String="%s #%d · T%d · %s" % [_scope_text(str(row.get("actor_kind",""))),int(row.get("actor_id",0)),int(row.get("tick",0)),_status_text(str(row.get("status","")))]
		var speech_outcome:=_dialogue_outcome_text(row)
		if not speech_outcome.is_empty():label+=" · "+speech_outcome
		label+=" · "+str(row.get("profile",""))
		_list.add_item(label)
		_list.set_item_tooltip(i,label+"\n"+_model_key(row))
		if str(row.get("id",""))==_selection:chosen=i
	if chosen<0 and not _filtered.is_empty():chosen=0
	if chosen>=0:
		_list.select(chosen)
		_select(chosen)
		_list.get_v_scroll_bar().value=scroll_pos
	else:
		_selection=""
		_show_empty()

func _show_empty() -> void:
	_status.text=_tr("目前沒有符合條件的決策回合。","No decision rounds match the filters.")
	_observation.text=""
	_system.text=""
	_response.text=""
	_system.hide()
	_system_toggle.text=_tr("展開遊戲 System Prompt","Expand game system prompt")
	_system_toggle.disabled=true

func _value(row: Dictionary,key: String) -> String:
	var v=row.get(key)
	return "—" if v==null else str(int(v))

func _strength_text(raw:String) -> String:
	match raw:
		"fast":return _tr("快速","Fast")
		"balanced":return _tr("平衡","Balanced")
		"deep":return _tr("深度","Deep")
		_:return _tr("未記錄","Not recorded")

func _public_failure_reason(code:String) -> String:
	match code:
		"timeout":return _tr("此次請求逾時，未收到可用回覆；無法據此判定服務離線。","Request timed out without a usable reply; service offline is not established.")
		"stale","stale_proposal":return _tr("模型提案已過期：觀察或具體目標不再有效。","Model proposal expired: observation or specific target is no longer valid.")
		"action_unavailable":return _tr("此動作不在派發當時允許的清單，未執行。","Action was not allowed in the dispatch-time list; not executed.")
		"no_available_action","no_available_actions":return _tr("當時沒有可用模型行動，由原生規則處理，不發送推論。","No model action was available; native rules handled it without inference.")
		"output_budget_exceeded":return _tr("服務回報輸出 token 超過請求上限；拒絕提案。","Provider-reported output tokens exceeded the requested cap; proposal rejected.")
		"native_rejected","unauthorized":return _tr("原生引擎重新檢查後拒絕；不代表連線失敗。","Native engine rejected the action on revalidation; not a connection failure.")
	return ""

func _select(index: int) -> void:
	if index<0 or index>=_filtered.size():return
	var row: Dictionary=_filtered[index]
	var prior:=_selection
	_selection=str(row.get("id",""))
	_status.text="%s #%s  ·  Tick %d\n%s\n%s  ·  %s ms\n%s %s  /  %s %s" % [_scope_text(str(row.get("actor_kind",""))),str(int(row.get("actor_id",0))),int(row.get("tick",0)),_model_key(row),_status_text(str(row.get("status",""))),_value(row,"latency_ms"),_tr("輸入 token","Prompt tokens"),_value(row,"prompt_tokens"),_tr("輸出 token","Completion tokens"),_value(row,"completion_tokens")]
	_status.text+="  ·  "+_tr("總 token","Total tokens")+" "+_value(row,"total_tokens")
	var dialogue_outcome:=_dialogue_outcome_text(row)
	if not dialogue_outcome.is_empty():
		_status.text+="\n"+_tr("對話回覆：","Dialogue response: ")+dialogue_outcome
	if row.get("response_received",false):
		_status.text+="\n"+_tr("模型已回覆；不代表提案已採用。","Model replied; this does not mean the proposal was applied.")
	if row.get("evaluated_tick")!=null:
		_status.text+="\n"+_tr("處理 Tick：","Evaluated tick: ")+_value(row,"evaluated_tick")
		if row.get("observation_age_ticks")!=null:
			_status.text+=" · "+_tr("觀察相隔 Tick：","Observation age (ticks): ")+_value(row,"observation_age_ticks")
	if row.get("thinking_strength")!=null:
		_status.text+="\n"+_tr("實際請求強度：%s · 請求輸出上限 %s token · 逾時 %s ms","Actual request strength: %s · requested output cap %s tokens · timeout %s ms")%[_strength_text(str(row.thinking_strength)),_value(row,"max_output_tokens"),_value(row,"timeout_ms")]
		_status.text+="\n"+(_tr("已向確認相容的模型要求思考。","Requested thinking from a confirmed compatible model.") if row.get("thinking_enabled",false) else _tr("一般推論請求（未要求模型思考）。","Ordinary inference request (thinking not requested)."))
		if row.get("reasoning_present") is bool:
			_status.text+="\n"+(_tr("回覆具有獨立推理欄位（僅存在證據，未顯示內容）。","Reply contained a separate reasoning field (presence only; content not displayed).") if row.reasoning_present else _tr("回覆未顯示獨立推理欄位。","No separate reasoning field observed in the reply."))
		if row.get("reasoning_budget_applied")!=null:_status.text+=" · "+_tr("實際推理預算 %s token","Applied reasoning budget %s tokens")%_value(row,"reasoning_budget_applied")
		else:_status.text+=" · "+_tr("無已驗證推理預算","No verified reasoning budget")
		if row.get("available_action_count")!=null:_status.text+="\n"+_tr("派發時可用行動：%s","Available actions at dispatch: %s")%_value(row,"available_action_count")
		if row.get("learning_fixed",false):_status.text+=" · "+_tr("學習重播固定設定","Fixed learning replay settings")
	if row.get("error_kind")!=null:
		_status.text+="\n"+_tr("錯誤類別：","Error category: ")+str(row.error_kind)
		var why:=_public_failure_reason(str(row.error_kind))
		if not why.is_empty():_status.text+="\n"+why
	var local:=_is_local(row)
	_observation.text=_tr("離線規則：沒有送出模型觀察。","Offline rule: no model observation sent.") if local else str(row.get("observation",""))
	if not local and not bool(row.get("request_prepared",not _observation.text.is_empty())):
		_observation.text=_tr("請求尚未完成安全預檢，沒有可顯示的發送資料。","Request has not completed safe preflight; no safe transport-attempt data available.")
	if bool(row.get("observation_truncated",false)):_observation.text+="\n"+_tr("（超出記錄上限，僅顯示前段）","(Truncated at transcript limit)")
	_system.text=str(row.get("system",""))
	_system_toggle.disabled=_system.text.is_empty() or local
	_system.visible=_show_system and not _system_toggle.disabled
	_system_toggle.text=_tr("收合遊戲 System Prompt","Collapse game system prompt") if _show_system else _tr("展開遊戲 System Prompt","Expand game system prompt")
	_response.text=str(row.get("response",""))
	if _response.text=="[withheld: not a valid public game proposal]":
		_response.text=_tr("（已保護：並非有效的公開遊戲提案）","[withheld: not a valid public game proposal]")
	if _response.text.is_empty():
		_response.text=_tr("等待模型回覆或下一次模擬 Tick 處理結果。","Waiting for provider response or the next simulation tick to process it.") if str(row.get("status","")) in ["pending","waiting","dispatched"] else (_tr("離線原生規則，並非模型回覆。","Native offline rule, not a model response.") if local else _tr("沒有可顯示的公開回覆。","No public response available."))
	if prior!=_selection:_detail_scroll.scroll_vertical=0
