extends VBoxContainer
const Preferences=preload("res://ai_thinking_preferences.gd")
const Shell=preload("res://hud_shell.gd")
var app: Control
var mode: OptionButton
var preset: OptionButton
var tokens: SpinBox
var timeout: SpinBox
var temperature: SpinBox
var history: SpinBox
var thinking: CheckButton
var reasoning_budget: SpinBox
var apply_button: Button
var reset_button: Button
var profile: OptionButton
var profile_mode: OptionButton
var profile_apply: Button
var actor: OptionButton
var actor_mode: OptionButton
var actor_apply: Button
var capability: Label
var probe: Button
var probe_box: VBoxContainer
var probe_prompt: Label
var probe_confirm: Button
var probe_cancel: Button
var probe_note: Label
var feedback: Label
var _settings: Dictionary={}
var _draft: Dictionary=Preferences.defaults()
var _editor_index:=0
var _loaded:=false
var _world: Object
var _profiles: Dictionary={}
var _actor_keys: Array=[]
var _probe_ticket: Dictionary={}
var _probe_busy:=false
var _probe_alias:=""
var _profile_ids: Array=[]
var _profile_labels: Dictionary={}
var _profile_binding: Dictionary={}
var _actor_bindings: Dictionary={}
var _actor_binding: Dictionary={}
var _active:=false

func _tr(zh: String,en: String) -> String: return app._tr(zh,en)
func _heading(parent: Container, zh: String,en: String) -> void:
	parent.add_child(app._label(_tr(zh,en),16,app.MINT))
func _note(parent: Container, text: String) -> Label:
	var label:Label=app._label(text,13,app.MUTED)
	label.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(label)
	return label
func _option_labels(inherit:=false) -> Array:
	var labels:Array=[_tr("自動","Auto"),_tr("快速","Fast"),_tr("平衡","Balanced"),_tr("深度","Deep")]
	if inherit: labels.push_front(_tr("繼承","Inherit"))
	return labels
func _button(parent: Container, zh: String,en: String,cb:Callable,id:String) -> Button:
	var button:Button=app._button(_tr(zh,en),cb,id)
	button.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	button.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	parent.add_child(button)
	return button
func setup(owner:Control) -> void:
	app=owner
	name="AIThinkingPanel"
	size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_heading(self,"思考強度","Thinking strength")
	_note(self,_tr("獨立於 AI 效能預設。控制每次推論的輸出、溫度、觀察歷史與逾時；不改併發、配額或遊戲內容。","Independent from AI performance. Controls per-request output, temperature, history and timeout; not concurrency, quotas or gameplay."))
	mode=app._options(self,_option_labels(),"AIThinkingMode")
	_note(self,_tr("自動依事件選擇快速／平衡／深度。手動可指定固定強度。","Auto selects fast, balanced or deep by event. Manual modes fix the strength."))
	preset=app._options(self,_option_labels().slice(1),"AIThinkingPreset")
	preset.item_selected.connect(_choose_preset)
	tokens=app._number(self,_tr("總輸出上限（token）","Total output cap (tokens)"),64,512,128,"AIThinkingTokens")
	timeout=app._number(self,_tr("單次逾時（秒）","Request timeout (seconds)"),5,45,12,"AIThinkingTimeout")
	timeout.step=0.001
	temperature=app._number(self,_tr("溫度（0–0.7）","Temperature (0–0.7)"),0,1,0,"AIThinkingTemperature")
	temperature.step=0.001
	temperature.max_value=0.7
	history=app._number(self,_tr("觀察歷史筆數","Observation history entries"),0,8,2,"AIThinkingHistory")
	thinking=CheckButton.new()
	thinking.name="AIThinkingEnabled"
	thinking.text=_tr("需要時使用模型思考功能","Request model thinking when supported")
	thinking.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	add_child(thinking)
	reasoning_budget=app._number(self,_tr("希望使用的推理 token 預算（支援時）","Desired reasoning token budget (if supported)"),0,384,0,"AIThinkingReasoningBudget")
	tokens.value_changed.connect(func(value:float):reasoning_budget.max_value=maxi(0,int(value)-128))
	_note(self,_tr("遊戲每次請求的總輸出上限最多 512 token，並非聊天軟體的無限制輸出。服務實際產生量可能超出，若回報超額會拒絕。推理預算僅相容且已驗證時適用。","The game requests at most 512 total output tokens, not unlimited chat output. A provider may exceed the request; reported overshoot is rejected. A reasoning budget applies only when verified compatible."))
	_note(self,_tr("僅於這個連線與模型已確認相容後啟用。未知模型使用一般推論；不會顯示模型內部推理。","Only enabled after compatibility confirmation for the exact connection and model. Unknown models use ordinary inference; private reasoning is not displayed."))
	var row:=HFlowContainer.new()
	add_child(row)
	apply_button=_button(row,"套用全域設定","Apply global settings",_apply_global,"AIThinkingApply")
	reset_button=_button(row,"恢復此強度預設","Restore this preset",_restore_preset,"AIThinkingReset")
	feedback=_note(self,"")
	_heading(self,"模型覆寫（本次工作階段）","Model override (this session)")
	profile=app._options(self,[],"AIThinkingProfile")
	profile.add_item(_tr("選擇連線","Select profile"))
	profile.set_item_metadata(0,"")
	profile.item_selected.connect(_choose_profile)
	profile_mode=app._options(self,_option_labels(true),"AIThinkingProfileMode")
	profile_apply=_button(self,"套用模型覆寫","Apply model override",_apply_profile,"AIThinkingProfileApply")
	capability=_note(self,_tr("選擇已設定連線查看實際能力。","Select a saved profile to see actual capability."))
	probe=_button(self,"測試推論／預熱","Test inference / warm up",_preview_probe,"AIThinkingProbe")
	probe_box=VBoxContainer.new()
	add_child(probe_box)
	probe_prompt=_note(probe_box,"")
	var actions:=HFlowContainer.new()
	probe_box.add_child(actions)
	probe_confirm=_button(actions,"確認送出一次測試","Confirm one test request",_confirm_probe,"AIThinkingProbeConfirm")
	probe_cancel=_button(actions,"取消","Cancel",_cancel_probe,"AIThinkingProbeCancel")
	probe_box.hide()
	probe_note=_note(self,"")
	_heading(self,"代理覆寫（本次工作階段）","Agent override (this session)")
	actor=app._options(self,[],"AIThinkingActor")
	actor.add_item(_tr("選擇代理","Select agent"))
	actor.set_item_metadata(0,{})
	actor.item_selected.connect(_choose_actor)
	actor_mode=app._options(self,_option_labels(true),"AIThinkingActorMode")
	actor_apply=_button(self,"套用代理覆寫","Apply agent override",_apply_actor,"AIThinkingActorApply")
	_note(self,_tr("優先採用代理覆寫，其次模型覆寫，再依全域設定。不會重新指派角色或自動推論。","Agent override takes precedence, then model override, then global settings. Nothing reassigns actors or automatically runs inference."))
	_load_draft(Preferences.defaults())
	_set_enabled(false)
func set_active(active:bool) -> void:
	if _active==active:return
	if _active and not active: _cancel_probe()
	_active=active
	if active:refresh(app._read_ai_status())
	else:_set_enabled(false)
func _load_draft(value: Dictionary) -> void:
	_draft=value.duplicate(true)
	mode.select(Preferences.MODES.find(_draft.mode))
	_fill_preset()
func _fill_preset() -> void:
	var row:Dictionary=_draft.presets[Preferences.PRESETS[_editor_index]]
	tokens.set_value_no_signal(row.max_tokens)
	timeout.set_value_no_signal(float(row.timeout_ms)/1000.0)
	temperature.set_value_no_signal(float(row.temperature_milli)/1000.0)
	history.set_value_no_signal(row.history_limit)
	thinking.set_pressed_no_signal(row.thinking)
	reasoning_budget.max_value=maxi(0,int(row.max_tokens)-128)
	reasoning_budget.set_value_no_signal(row.reasoning_budget_tokens)
func _store_editor() -> void:
	_draft.mode=Preferences.MODES[mode.selected]
	_draft.presets[Preferences.PRESETS[_editor_index]]={"max_tokens":int(tokens.value),"timeout_ms":roundi(timeout.value*1000.0),"temperature_milli":roundi(temperature.value*1000.0),"history_limit":int(history.value),"thinking":thinking.button_pressed,"reasoning_budget_tokens":int(reasoning_budget.value)}
func _choose_preset(index:int) -> void:
	if index<0 or index>=3:return
	_store_editor()
	_editor_index=index
	_fill_preset()
func _guard() -> bool:
	return _active and app.mode==app.Mode.GOD and not app.tutorial_active and app.debug_mcp.pending.is_empty() and not app.ai_world_wizard.visible and app.world.has_method("set_ai_thinking_settings_json")
func _set_enabled(enabled:bool) -> void:
	for b:Button in [apply_button,reset_button]: b.disabled=not enabled
	for b:OptionButton in [mode,preset,profile,profile_mode,actor,actor_mode]: b.disabled=not enabled
	for s:SpinBox in [tokens,timeout,temperature,history,reasoning_budget]: s.editable=enabled
	thinking.disabled=not enabled
	profile_apply.disabled=not enabled or _profile_id().is_empty()
	actor_apply.disabled=not enabled or _actor_id().is_empty()
	probe.disabled=not enabled or _profile_id().is_empty() or _probe_busy or not app.world.has_method("begin_ai_model_reasoning_probe")
func _live() -> Dictionary:
	if not app.world.has_method("ai_thinking_settings_json"):return {}
	var value:Variant=JSON.parse_string(app.world.ai_thinking_settings_json())
	return value if value is Dictionary else {}
func refresh(state: Dictionary) -> void:
	if _world!=app.world:
		_world=app.world
		_loaded=false
		_probe_busy=false
		_probe_alias=""
		_profile_binding.clear()
		_actor_binding.clear()
		profile.select(0)
		actor.select(0)
		_cancel_probe()
		probe_note.text=""
	if _probe_busy and app.world.has_method("poll_ai_model_reasoning_probe"):
		var p:Variant=JSON.parse_string(app.world.poll_ai_model_reasoning_probe())
		if p is Dictionary and p.get("state")!="pending":
			_probe_busy=false
			var note:String=_tr("測試已回覆；思考證據：%s，耗時 %d ms。","Test replied; reasoning evidence: %s, %d ms.")%[_tr("已觀察","Observed") if p.get("reasoning_present",false) else _tr("未觀察","Not observed"),int(p.get("elapsed_ms",0))] if p.get("state")=="ok" else _probe_error(str(p.get("error","")))
			probe_note.text=_probe_alias+" · "+note
			_probe_alias=""
	_settings=_live()
	var global:=Preferences.normalize(_settings)
	if not _loaded and not global.is_empty():
		_loaded=true
		_load_draft(global)
	var chosen:=_profile_id()
	var ids:Array=[]
	var labels:Dictionary={}
	_profiles.clear()
	for entry:Dictionary in state.get("profiles",[]):
		var id:=str(entry.get("id",""))
		if id.is_empty(): continue
		ids.append(id)
		_profiles[id]=entry
		labels[id]=str(entry.get("model",""))
		if not _probe_busy and entry.get("reasoning_probe_pending",false):
			_probe_busy=true
			_probe_alias=id
	ids.sort()
	if ids!=_profile_ids or labels!=_profile_labels:
		if labels.get(chosen)!=_profile_labels.get(chosen):chosen=""
		_profile_labels=labels
		_profile_ids=ids
		profile.clear()
		profile.add_item(_tr("選擇連線","Select profile"))
		profile.set_item_metadata(0,"")
		var selected:=0
		for id:String in ids:
			profile.add_item(id+" · "+str(_profiles[id].get("model","")))
			profile.set_item_metadata(profile.item_count-1,id)
			if id==chosen:selected=profile.item_count-1
		profile.select(selected)
		if selected==0:_profile_binding.clear()
		_cancel_probe()
		_sync_override_fields()
	var actor_selected:=_actor_id()
	var actual:Array=[]
	var bindings:Dictionary={}
	for agent:Dictionary in state.get("agents",[]):
		var key:Variant=agent.get("id")
		if agent.get("external",false) and key is Dictionary and key.get("kind") in ["tribe","resident"]:
			actual.append({"kind":key.kind,"id":int(key.id)})
			bindings[str(key.kind)+":"+str(int(key.id))]={"assignment":str(agent.get("assignment_id","")),"profile":str(agent.get("profile",""))}
	if actual!=_actor_keys or bindings!=_actor_bindings:
		var selected_key:=str(actor_selected.get("kind",""))+":"+str(actor_selected.get("id",""))
		if bindings.get(selected_key)!=_actor_bindings.get(selected_key):actor_selected={}
		_actor_bindings=bindings
		_actor_keys=actual
		actor.clear()
		actor.add_item(_tr("選擇代理","Select agent"))
		actor.set_item_metadata(0,{})
		var selected:=0
		for key:Dictionary in actual:
			actor.add_item((_tr("部落","Tribe") if key.kind=="tribe" else _tr("居民","Resident"))+" #"+str(key.id))
			actor.set_item_metadata(actor.item_count-1,key)
			if key==actor_selected:selected=actor.item_count-1
		actor.select(selected)
		if selected==0:_actor_binding.clear()
		_sync_override_fields()
	_set_enabled(_guard())
	_update_capability()
func _profile_id() -> String:
	return str(profile.get_item_metadata(profile.selected)) if profile.selected>=0 and profile.item_count>0 else ""
func _actor_id() -> Dictionary:
	return actor.get_item_metadata(actor.selected) if actor.selected>=0 and actor.item_count>0 else {}
func _choose_profile(_index:int) -> void:
	_cancel_probe()
	_profile_binding=_identity(_profile_id()) if not _profile_id().is_empty() else {}
	_sync_override_fields()
func _fresh_actor_binding(key:Dictionary) -> Dictionary:
	if key.is_empty():return {}
	for entry:Dictionary in app._read_ai_status().get("agents",[]):
		var id:Variant=entry.get("id")
		if entry.get("external",false) and id is Dictionary and id.get("kind")==key.get("kind") and int(id.get("id",0))==key.get("id"):
			var assignment:Variant=entry.get("assignment_id")
			var alias:=str(entry.get("profile",""))
			if assignment==null or str(assignment).is_empty() or alias.is_empty():return {}
			return {"assignment":str(assignment),"profile":alias}
	return {}
func _choose_actor(_index:int) -> void:
	_actor_binding=_fresh_actor_binding(_actor_id())
	_sync_override_fields()
func _mode_index(value:Variant) -> int:
	return maxi(0,Preferences.MODES.find(value)+1)
func _sync_override_fields() -> void:
	profile_mode.select(_mode_index(_settings.get("profile_overrides",{}).get(_profile_id(),"inherit")))
	var selected:=_actor_id()
	var value:Variant="inherit"
	for item:Dictionary in _settings.get("agent_overrides",[]):
		if item.kind==selected.get("kind") and int(item.id)==selected.get("id"):value=item.mode
	actor_mode.select(_mode_index(value))
	_set_enabled(_guard())
	_update_capability()
func _apply_global() -> void:
	if not _guard():return
	_store_editor()
	var result:String=app.apply_ai_thinking_global(_draft)
	feedback.text=_tr("套用完成。","Applied.") if result.is_empty() else (_tr("已套用，但未能儲存偏好。","Applied, but could not save preferences.") if result=="preference_write_failed" else _tr("無法套用，保留原生設定。","Cannot apply; native settings retained."))
	_settings=_live()
	var global:=Preferences.normalize(_settings)
	if not global.is_empty():_load_draft(global)
func _restore_preset() -> void:
	if not _guard():return
	var current:=Preferences.normalize(_live())
	if current.is_empty():return
	var key:String=Preferences.PRESETS[_editor_index]
	current.presets[key]=Preferences.defaults().presets[key]
	var result:String=app.apply_ai_thinking_global(current)
	feedback.text=_tr("已恢復所選強度預設。","Selected preset restored.") if result.is_empty() else (_tr("已恢復，但未能儲存偏好。","Restored but could not save preferences.") if result=="preference_write_failed" else _tr("未能恢復預設。","Could not restore preset."))
	if result.is_empty() or result=="preference_write_failed":
		_draft.presets[key]=current.presets[key]
		_fill_preset()
func _apply_profile() -> void:
	if not _guard() or _profile_id().is_empty():return
	if _profile_binding.is_empty() or _identity(_profile_id())!=_profile_binding:
		feedback.text=_tr("模型身分已變更，請重新選擇。","Profile identity changed; select again.")
		return
	var value:=_live()
	if value.is_empty():return
	var overrides:Dictionary=value.get("profile_overrides",{})
	var id:=_profile_id()
	if profile_mode.selected==0:overrides.erase(id)
	else:overrides[id]=Preferences.MODES[profile_mode.selected-1]
	value.profile_overrides=overrides
	_apply_session(value)
func _apply_actor() -> void:
	if not _guard() or _actor_id().is_empty():return
	var selected:=_actor_id()
	if _actor_binding.is_empty() or _fresh_actor_binding(selected)!=_actor_binding:
		feedback.text=_tr("代理指派已變更，請重新選擇。","Agent assignment changed; select again.")
		return
	var value:=_live()
	if value.is_empty():return
	var key:=_actor_id()
	var overrides:Array=value.get("agent_overrides",[]).filter(func(item):return item.kind!=key.kind or int(item.id)!=key.id)
	if actor_mode.selected>0:overrides.append(key.merged({"mode":Preferences.MODES[actor_mode.selected-1]}))
	value.agent_overrides=overrides
	_apply_session(value)
func _apply_session(value:Dictionary) -> void:
	var wire:=Preferences.wire(value)
	if wire.is_empty():return
	var error:String=app.world.set_ai_thinking_settings_json(JSON.stringify(wire))
	feedback.text=_tr("已套用本次工作階段。","Applied for this session.") if error.is_empty() else _tr("未能套用；模型或代理狀態可能已變更。","Could not apply; model or agent state may have changed.")
	_settings=_live()
	_sync_override_fields()
func _update_capability() -> void:
	var entry:Dictionary=_profiles.get(_profile_id(),{})
	if entry.is_empty():
		capability.text=_tr("選擇已設定連線查看實際能力。","Select a saved profile to see actual capability.")
		return
	match entry.get("reasoning_support","unverified"):
		"confirmed":capability.text=_tr("已確認此模型身分的思考能力。","Thinking support confirmed for this model identity.")
		"unconfirmed":capability.text=_tr("已測試但無法確認；使用一般推論。","Tested but not confirmed; ordinary inference is used.")
		_:capability.text=_tr("能力未確認；使用一般推論。","Capability unverified; ordinary inference is used.")
	var last:Variant=entry.get("last_inference")
	if last is Dictionary and last.get("reasoning_budget_applied")!=null:
		capability.text+="\n"+_tr("最近實際推理預算：%d token","Last applied reasoning budget: %d tokens")%int(last.reasoning_budget_applied)
	else:capability.text+="\n"+_tr("額外推理預算未驗證；仍遵守總輸出上限。","Additional reasoning budget unverified; total output cap still enforced.")
	if entry.get("reasoning_probe_pending",false):capability.text+="\n"+_tr("測試進行中。","Test pending.")
func _probe_error(code:String) -> String:
	match code:
		"timeout":return _tr("測試逾時，沒有可用回覆；不代表模型離線。","Test timed out without a usable reply; this does not establish the model is offline.")
		"unauthorized","invalid_key","credential_missing","credential_unavailable":return _tr("授權無效，測試未完成。","Authorization invalid; test did not complete.")
		"cancelled","canceled","profile_changed","profile_not_found","unknown_profile":return _tr("測試已取消或連線身分變更。","Test cancelled or profile identity changed.")
		_:return _tr("測試未完成；請檢查實際服務、容量或授權。","Test did not complete; check actual service, capacity or authorization.")
func _identity(id:String) -> Dictionary:
	if not app.world.has_method("ai_profile_remove_preview_json"):return {}
	var value:Variant=JSON.parse_string(app.world.ai_profile_remove_preview_json(id))
	return {"id":id,"revision":value.get("revision"),"model":value.get("model"),"world":app.world.get_instance_id()} if value is Dictionary and value.get("ok",false) and value.get("revision") is String and not value.revision.is_empty() else {}
func _preview_probe() -> void:
	if not _guard() or probe.disabled or not _probe_ticket.is_empty():return
	var id:=_profile_id()
	_probe_ticket=_identity(id)
	if _probe_ticket.is_empty():return
	_probe_ticket.enable_thinking=bool(_profiles[id].get("llama_cpp_compatibility",false))
	probe_prompt.text=_tr("送出一次有界測試到 %s（%s）？可能消耗模型額度，不會改變世界。%s","Send one bounded test to %s (%s)? May consume model quota; will not change the world. %s")%[id,_probe_ticket.model,_tr("嘗試確認思考能力。","Try to confirm thinking support.") if _probe_ticket.enable_thinking else _tr("一般推論測試。","Ordinary inference test.")]
	probe_box.show()
func _cancel_probe() -> void:
	_probe_ticket.clear()
	if is_instance_valid(probe_box):probe_box.hide()
func _confirm_probe() -> void:
	if not _guard() or not probe_box.is_visible_in_tree() or _probe_ticket.is_empty() or _probe_busy:return
	var ticket:=_probe_ticket.duplicate()
	_cancel_probe()
	var current:=_identity(_profile_id())
	var enabled:bool=ticket.enable_thinking
	ticket.erase("enable_thinking")
	if current!=ticket:
		probe_note.text=_tr("連線身分已變更，沒有送出測試。","Profile identity changed; no test was sent.")
		return
	var error:String=app.world.begin_ai_model_reasoning_probe(ticket.id,enabled)
	_probe_busy=error.is_empty()
	_probe_alias=ticket.id if _probe_busy else ""
	probe_note.text=_tr("測試等待中；沒有自動重試。","Test pending; no automatic retry.") if _probe_busy else _probe_error(error)
	_set_enabled(_guard())
