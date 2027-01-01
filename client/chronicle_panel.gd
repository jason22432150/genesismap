extends PanelContainer
const BudgetDisplay = preload("res://ai_budget_display.gd")
## Read-only observer dock except explicit new-world setup. All events are native outcomes.
const Shell = preload("res://hud_shell.gd")
var app: Control
var picks: Array[OptionButton] = []
var batch_profile: OptionButton
var batch_scope: OptionButton
var batch_feedback: Label
var batch_profile_hint: Label
enum BatchScope { ALL, COUNCILS, RESIDENTS }
var aliases: Array[String] = []
var tabs := {}
var panes := {}
var start: Button
var budget: SpinBox
var residents: OptionButton
var selected_resident := 0
var resident_ids: Array[int] = []
var story: Label
var wildlife_story: Label
var _wildlife := {}
var people_story: Label
var nation_story: Label
var battle_story: Label
var dispute_story: Label
var battle_status: Label
var battle_focus: Button
var faction_rows: Dictionary = {}
var battle_rows: VBoxContainer
var battle_target := 0
var headline: Label
var model_only: CheckButton
var focus: Button
var notice: Label
var active := "history"
var scroll: ScrollContainer
var _header_scroll: ScrollContainer
var _view := {}
var _ai := {}
var _profiles := {}
var _history_cards: VBoxContainer
var _history_title: Label
var _latest_model_row: Dictionary
var _history_rows: Array[Dictionary]=[]
var _wildlife_rows: Array[Dictionary]=[]
var _memory_rows: Array[Dictionary]=[]
var _battle_event_rows: Array[Dictionary]=[]

func setup(owner: Control) -> void:
	app = owner
	name = "ChronicleDock"
	custom_minimum_size.x = 330
	add_theme_stylebox_override("panel", Shell.panel_style())
	var body: VBoxContainer = app._column(self)
	_header_scroll=ScrollContainer.new()
	_header_scroll.name="ChronicleHeaderScroll"
	_header_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.follow_focus=true
	body.add_child(_header_scroll)
	var header: VBoxContainer=app._column(_header_scroll)
	header.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	var top: HBoxContainer = app._row(header)
	var title: Label = app._label("", 23, Shell.INK)
	title.text = _tr("文明紀事", "Living chronicle")
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	top.add_child(app._button("×", hide, "CloseChronicle"))
	headline = _text(header, "", 15, Shell.GOLD)
	var bar := GridContainer.new()
	bar.columns = 2
	header.add_child(bar)
	for key in ["history", "people", "nations", "battle", "wildlife", "setup"]:
		var b: Button = app._button({"history":_tr("世界新聞","Chronicle"),"people":_tr("人物人生","Residents"),"nations":_tr("文明國家","Nations"),"battle":_tr("戰況觀察","Battles"),"wildlife":_tr("野生動物","Wildlife"),"setup":_tr("AI 開局","AI setup")}[key], show_tab.bind(key), "Chronicle" + key.capitalize())
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.add_child(b)
		tabs[key] = b
	scroll = ScrollContainer.new()
	# Content minima must not leak out into the map split.
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	scroll.follow_focus = true
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(scroll)
	var stack: VBoxContainer = app._column(scroll)
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for key in tabs:
		var pane: VBoxContainer = app._column(stack)
		pane.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panes[key] = pane
	model_only = CheckButton.new()
	model_only.name = "ChronicleModelsOnly"
	model_only.text = _tr("僅顯示 AI 模型事件","Only model outcomes")
	model_only.toggled.connect(func(_value: bool): render())
	panes.history.add_child(model_only)
	story = _text(panes.history, "", 16)
	_history_cards=app._column(panes.history)
	_latest_model_row=_make_event_row(_history_cards,"ChronicleLatestModelLocate","chronicle")
	_history_title=_text(_history_cards,"",15,Shell.GOLD)
	for i in range(12): _history_rows.append(_make_event_row(_history_cards,"ChronicleEventLocate%d"%i,"chronicle"))
	wildlife_story = _text(panes.wildlife, "", 16)
	wildlife_story.name = "WildlifeStory"
	for i in range(12): _wildlife_rows.append(_make_event_row(panes.wildlife,"ChronicleWildlifeLocate%d"%i,"wildlife"))
	residents = app._options(panes.people, [], "ChronicleResident")
	residents.item_selected.connect(_select)
	focus = app._button(_tr("定位並追蹤此居民", "Locate and follow resident"), _locate, "ChronicleFollow")
	panes.people.add_child(focus)
	people_story = _text(panes.people, "", 16)
	for i in range(7): _memory_rows.append(_make_event_row(panes.people,"ChronicleMemoryLocate%d"%i,"people"))
	nation_story = _text(panes.nations, "", 16)
	battle_status = _text(panes.battle, "", 19, Color("#f3bd82"))
	battle_focus = app._button(_tr("定位最新交鋒參與者（目前）", "Locate current participant"), focus_battle, "ChronicleBattleFocus")
	panes.battle.add_child(battle_focus)
	_text(panes.battle, _tr("地圖：上綠條＝生命；下藍條＝精力；橘圈＝近期實際交鋒命中。衣色辨識村落。", "Map: upper green bar = health; lower blue bar = energy; orange ring = recent confirmed hit. Outfit color shows faction."), 14, Shell.MUTED)
	dispute_story = _text(panes.battle, "", 16)
	dispute_story.name = "ChronicleFoodDisputes"
	battle_rows = app._column(panes.battle)
	battle_story = _text(panes.battle, "", 16)
	for i in range(10): _battle_event_rows.append(_make_event_row(panes.battle,"ChronicleBattleLocate%d"%i,"battle"))
	_text(panes.setup, _tr("建立新的三村世界。先在「更多 → AI」新增不同模型連線。每村的議會與一名代表居民可獨立選擇 AI；其餘居民仍會自主生活。", "Create a new three-village world. Add model profiles in More → AI first. Each council and one resident may use independent AI; all others live autonomously."), 16)
	_text(panes.setup, _tr("批次套用模型", "Apply model in bulk"), 18, Shell.GOLD)
	_text(panes.setup, _tr("模型", "Model"), 15, Shell.MUTED)
	batch_profile = app._options(panes.setup, [], "ChronicleBatchProfile")
	batch_profile.custom_minimum_size.y = 34
	batch_profile_hint = _text(panes.setup, "", 14, Shell.MUTED)
	_text(panes.setup, _tr("套用範圍", "Apply to"), 15, Shell.MUTED)
	batch_scope = app._options(panes.setup, [_tr("全部 6 個", "All 6 roles"), _tr("全部議會", "All councils"), _tr("全部代表居民", "All representative residents")], "ChronicleBatchScope")
	batch_scope.custom_minimum_size.y = 34
	panes.setup.add_child(app._button(_tr("套用模型", "Apply model"), _apply_batch, "ChronicleBatchApply"))
	batch_feedback = _text(panes.setup, _tr("只修改下方開局選項，不會立即啟動 AI。", "Only changes the setup choices below; does not start AI."), 14, Shell.MUTED)
	for i in range(3):
		_text(panes.setup, _village(i + 1), 18, Shell.GOLD)
		for role in [_tr("議會","Council"), _tr("代表居民","Resident")]:
			var row: HBoxContainer = app._row(panes.setup)
			var caption: Label = app._label(role, 14, Shell.MUTED)
			caption.custom_minimum_size.x = 66
			row.add_child(caption)
			var pick: OptionButton = app._options(row, [], "ChronicleProfile%d" % picks.size())
			pick.fit_to_longest_item = false
			pick.custom_minimum_size.y = 34
			pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			picks.append(pick)
	budget = SpinBox.new()
	budget.name = "ChronicleBudget"
	budget.min_value = 1
	budget.max_value = 16
	budget.value = 12
	panes.setup.add_child(_text_unparented(_tr("每位有限模式代理最多請求次數", "Maximum limited requests per agent"), 15))
	panes.setup.add_child(budget)
	_text(panes.setup, _tr("每 60 Tick 評估；有限模式每連線 40、工作階段 100 次。已確認的自架不限連線不受次數限制；無模型／逾限時繼續離線規則。", "Decision cadence: 60 ticks; limited mode 40 per profile, 100 per session. Confirmed self-hosted unlimited profiles are exempt; offline rules continue when unavailable or exhausted."), 14)
	notice = _text(panes.setup, "", 14, Shell.GOLD)
	start = app._button(_tr("建立新世界並旁觀", "Start new world and watch"), _start, "StartCivilization")
	start.tooltip_text = _tr("會離開目前未存檔世界。不覆寫任何存檔。", "Leaves the current unsaved world; never overwrites saves.")
	panes.setup.add_child(start)
	show_tab("history")
	hide()

# Fixed action IDs keep retained history bounded and accessible. The event
# text is still native; target lookup never substitutes a guessed position.
func _make_event_row(parent: Container, id: String, source: String) -> Dictionary:
	var row:=VBoxContainer.new()
	parent.add_child(row)
	var detail:=_text(row,"",16)
	var button: Button=app._button("",_locate_event_row.bind(id,source),id)
	button.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	button.text_overrun_behavior=TextServer.OVERRUN_NO_TRIMMING
	row.add_child(button)
	row.hide()
	return {"row":row,"detail":detail,"button":button}

func _clear_event_rows(items: Array[Dictionary], from_index:=0) -> void:
	# Do not hide live rows during a periodic render: hiding a focused
	# control instantly removes its keyboard focus and can disturb scroll.
	for i in range(from_index,items.size()):
		var row: Dictionary=items[i]
		row.row.hide()
		row.button.disabled=true
		if row.button.has_meta("evidence"): row.button.remove_meta("evidence")

func _native_entity(kind: String, id: int) -> bool:
	if id<=0 or kind not in ["tribe","resident"]: return false
	for r: Dictionary in app.ui_snapshot.get("tribes" if kind=="tribe" else "residents",[]):
		if int(r.id)==id and r.has("x") and r.has("y"): return true
	return false

func _story_target(record: Dictionary) -> Dictionary:
	var scope:=str(record.get("scope",""))
	if scope not in ["tribe","resident"]: return {}
	var actor:=int(record.get("actor",0))
	var target:=int(record.get("target",0))
	if _native_entity(scope,actor): return {"kind":scope,"id":actor}
	# Succession targets a resident, not a village with coincidentally equal ID.
	var other_kind: String="resident" if str(record.get("action",""))=="succession" else scope
	if _native_entity(other_kind,target): return {"kind":other_kind,"id":target}
	return {}

func _set_event_row(row: Dictionary, detail_text: String, evidence: Dictionary, show_details:=true) -> void:
	var button: Button=row.button
	row.detail.visible=show_details
	row.detail.text=detail_text
	row.row.show()
	button.disabled=evidence.is_empty()
	if evidence.is_empty():
		button.text=_tr("無可定位的事發地或參與者","No known event site or participant")
		button.tooltip_text=_tr("原生紀事沒有座標或仍存在的參與者。","The native record lacks coordinates or a current participant.")
		if button.has_meta("evidence"): button.remove_meta("evidence")
	else:
		var kind:=str(evidence.kind)
		if kind=="recorded":
			var at: Vector2i=evidence.position
			button.text=_tr("定位已記錄事發地 %d,%d","Locate recorded event site %d,%d") % [at.x,at.y]
			button.tooltip_text=_tr("原生事件記錄的真實座標。","Exact coordinate from the native event record.")
		else:
			var id:=int(evidence.id)
			button.text=(_tr("定位目前村落：%s","Locate current village: %s") % _village(id)) if kind=="tribe" else (_tr("定位目前居民：%s","Locate current resident: %s") % _name(id))
			button.tooltip_text=_tr("定位參與者現在的位置，非事發座標。","Current participant position, not the event site.")
		button.set_meta("evidence",evidence)
	if not show_details: button.text=detail_text+"\n"+button.text
	button.set_meta("generation",app.debug_world_generation)

func _locate_event_row(id: String, source: String) -> void:
	var button:=find_child(id,true,false) as Button
	if not is_instance_valid(button) or not button.is_visible_in_tree() or button.disabled or not button.has_meta("evidence"): return
	if int(button.get_meta("generation",-1))!=app.debug_world_generation or not app.has_method("_locate_event_evidence"): return
	var e: Dictionary=button.get_meta("evidence")
	var kind:=str(e.kind)
	if kind=="recorded":
		app._locate_event_evidence(kind,0,source,e.position)
	elif _native_entity(kind,int(e.id)):
		app._locate_event_evidence(kind,int(e.id),source)

func _text_unparented(value: String, px: int, color := Shell.INK) -> Label:
	var label: Label = app._label(value, px, color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label

func _text(parent: Container, value: String, px: int, color := Shell.INK) -> Label:
	var label := _text_unparented(value, px, color)
	parent.add_child(label)
	return label

func set_extended_layout(enabled: bool) -> void:
	if not is_instance_valid(_header_scroll): return
	_header_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if enabled else ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if enabled else ScrollContainer.SCROLL_MODE_DISABLED
	_header_scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL if enabled else Control.SIZE_FILL
	_header_scroll.custom_minimum_size.y=64 if enabled else 0

func _tr(zh: String, en: String) -> String:
	return app._tr(zh, en)

func _village(id: int) -> String:
	return _tr("晨曦谷","Dawn Valley") if id == 1 else (_tr("翠林城","Greenwood") if id == 2 else (_tr("石脊堡","Stone Ridge") if id == 3 else _tr("村落 %d", "Village %d") % id))

func _name(id: int) -> String:
	if id <= 0:
		return "—"
	# Stable display names, derived from the native identity rather than new state.
	var names := ["阿嵐","米拉","諾亞","艾洛","西婭","洛恩","凱爾","莉芙","奧林","菲亞","塔恩","妮雅"] if app.chinese else ["Aran","Mira","Noah","Elo","Sia","Lorn","Kael","Liv","Orin","Fia","Tarn","Nia"]
	return "%s #%d" % [names[(id-1) % names.size()],id]

func show_tab(key: String) -> void:
	if not panes.has(key):
		return
	active = key
	for k in panes:
		panes[k].visible = k == key
		Shell.style_button(tabs[k], "selected" if k == key else "plain")
	scroll.scroll_horizontal = 0
	scroll.scroll_vertical = 0
	render()

func open_setup() -> void:
	show()
	show_tab("setup")
	refresh_sim(app.ui_snapshot, app._read_ai_status())

func toggle() -> void:
	if visible:
		hide()
	elif _view.get("civilization") is Dictionary:
		show()
		show_tab("history")
	else:
		open_setup()

func _select(index: int) -> void:
	if index >= 0 and index < resident_ids.size():
		selected_resident = resident_ids[index]
	render()

func _locate() -> void:
	var idx: int = app.resident_ids.find(selected_resident)
	if idx >= 0:
		app._follow_choice(idx + 1)
		app._refresh()
		if app.selected != app.INVALID:
			app.world_atlas.focus_tile(app.selected, true, 15.5)

func _start() -> void:
	if app.tutorial_active or app.mode != app.Mode.GOD or not app.paused:
		return
	var chosen: Array[String] = []
	for pick in picks:
		chosen.append(aliases[pick.selected] if pick.selected >= 0 and pick.selected < aliases.size() else "local")
	if not app.world.begin_civilization_ecology_demo():
		notice.text = _tr("建立世界失敗，原世界不變。","Cannot create the world.")
		return
	complete_start(chosen, int(budget.value))

func complete_start(chosen: Array[String], attempts: int) -> void:
	app._after_world_change()
	var failed := false
	for side in range(3):
		var tribe_id := side + 1
		var council_period:int=60 if chosen[2*side]=="local" else app._recommended_ai_period_ticks()
		if not app.world.configure_ai_agent(0, tribe_id, chosen[2 * side], council_period, attempts).is_empty():
			failed = true
		for p in app.ui_snapshot.residents:
			if p.get("tribe_id") != null and int(p.tribe_id) == tribe_id:
				var resident_period:int=60 if chosen[2*side+1]=="local" else app._recommended_ai_period_ticks()
				if not app.world.configure_ai_agent(1, int(p.id), chosen[2 * side + 1], resident_period, attempts).is_empty():
					failed = true
				break
	app.world_title_code = "civilization"
	app._sync_autosave_note()
	app._set_mode(app.Mode.OBSERVER)
	app._show_hud_section("")
	app._set_paused(false)
	app.message = _tr("文明開始自主生活。部分指派失敗，將沿用離線規則。","Civilization is running. Failed assignments use offline rules.") if failed else _tr("文明已開始自主生活。","Civilization is now living autonomously.")
	app._refresh()
	show_tab("history")
	show()

func _apply_batch() -> void:
	if batch_profile.selected < 0 or batch_profile.selected >= aliases.size():
		return
	var scope := batch_scope.selected
	if scope not in [BatchScope.ALL, BatchScope.COUNCILS, BatchScope.RESIDENTS]:
		return
	var applied := 0
	for i in range(picks.size()):
		if scope == BatchScope.ALL or (scope == BatchScope.COUNCILS and i % 2 == 0) or (scope == BatchScope.RESIDENTS and i % 2 == 1):
			picks[i].select(batch_profile.selected)
			applied += 1
	batch_feedback.text = _tr("已套用至 %d 個角色；仍可個別修改。", "Applied to %d roles; individual choices remain editable.") % applied

func refresh_profiles(ai: Dictionary) -> void:
	var next: Array[String] = ["local"]
	var names := {"local": _tr("離線規則","Offline")}
	for p: Dictionary in ai.get("profiles", []):
		var alias := str(p.get("id",""))
		next.append(alias)
		names[alias] = "%s · %s" % [alias, str(p.get("model",""))] + (" · " + BudgetDisplay.unlimited_label(app) if p.get("unlimited", false) else "")
	var selectors: Array[OptionButton] = picks.duplicate()
	selectors.append(batch_profile)
	for pick in selectors:
		var before := aliases[pick.selected] if pick.selected >= 0 and pick.selected < aliases.size() else "local"
		if aliases != next or _profiles != names or pick.item_count != next.size():
			pick.clear()
			for n in next:
				pick.add_item(names[n])
			pick.select(maxi(0,next.find(before)))
	aliases = next
	_profiles = names
	var guidance: String = app.remembered_ai_load_note
	if guidance.is_empty() and next.size() == 1:
		guidance = _tr("尚無可指派模型。到「更多 → AI」儲存並記住無金鑰連線，重開後仍可選。", "No assignable model. Go to More → AI and save and remember a keyless connection for future launches.")
	batch_profile_hint.text = guidance
	batch_profile_hint.visible = not guidance.is_empty()

func refresh_sim(view: Dictionary, ai: Dictionary) -> void:
	_view = view
	_ai = ai
	refresh_profiles(ai)
	refresh_controls()
	if app.tutorial_active:
		hide()
	var ids: Array[int] = []
	if view.get("civilization") is Dictionary:
		for p in view.get("residents", []):
			ids.append(int(p.id))
	if ids != resident_ids:
		residents.clear()
		for id in ids:
			residents.add_item(_name(id))
		resident_ids = ids
		if not ids.has(selected_resident):
			selected_resident = ids[0] if not ids.is_empty() else 0
		residents.select(ids.find(selected_resident))
	if visible:
		render()

func refresh_controls() -> void:
	if not is_instance_valid(start):
		return
	start.disabled = app.tutorial_active or app.mode != app.Mode.GOD or not app.paused
	notice.text = _tr("先暫停並切換到上帝模式。", "Pause and switch to God mode first.") if start.disabled else _tr("可獨立配置各個 AI。","Choose the AI for each role.")

func _model(kind: String, id: int) -> String:
	for a in _ai.get("agents",[]):
		if a.id.kind == kind and int(a.id.id) == id and a.external:
			var detail := _tr("思考中","Deciding") if a.thinking else (_tr("已暫停","Paused") if a.paused else _tr("已連結","Configured"))
			return "%s · %s · %s" % [str(_profiles.get(str(a.get("profile","")),"?")), detail, BudgetDisplay.agent_usage(app, a)]
	return _profiles.get("local", "Offline")

func _action(code: String) -> String:
	match code:
		"food_dispute_started": return _tr("糧食爭端已登記","Food dispute recorded")
		"food_dispute_succeeded": return _tr("糧食爭端成功","Food dispute succeeded")
		"food_dispute_failed": return _tr("糧食爭端失敗","Food dispute failed")
		"food_dispute_cancelled": return _tr("糧食爭端取消","Food dispute cancelled")
		"food_dispute_expired": return _tr("糧食爭端逾期","Food dispute expired")
	if not app.chinese:
		return code.capitalize().replace("_", " ")
	return {"declare_war":"宣戰","defend":"防守","withdraw":"撤軍","guard":"擔任守衛","flee":"逃離交鋒","peaceful":"和平","defending":"防守中","withdrawing":"撤軍中","engaged":"交鋒","withdrew":"撤離","approached":"接近敵對居民","fallen":"陣亡","generous":"慷慨","ambitious":"雄心","loyal":"忠誠","pragmatic":"務實","survival":"活下去","companionship":"尋求陪伴","family":"建立家庭","prosperity":"追求繁榮","hearth":"爐火信仰","exchange":"商旅信仰","sovereignty":"主權信仰","subsistence":"生存優先","craft":"發展工藝","territorial":"領土優先","neutral":"中立","allied":"同盟","hostile":"敵對","succession":"領袖接任","befriend":"結交朋友","betray":"背叛","court":"追求伴侶","care":"照顧","trade":"交易","pact":"締結盟約","peace":"議和","faith":"信仰","found_nation":"建立國家","birth":"出生","death":"死亡","partnership":"成為伴侶","rejected":"未成功","friendship":"建立友誼"}.get(code, code)

func _event(r: Dictionary) -> String:
	var actor := int(r.get("actor",0))
	var target := int(r.get("target",0))
	var subject := _name(actor) if r.get("scope") == "resident" else _village(actor)
	var other := _name(target) if r.get("scope") == "resident" or r.get("action") == "succession" else _village(target)
	var origin := _tr("模型","Model") if r.get("model",false) else _tr("本地","Local")
	var code := str(r.get("action",""))
	var amount := int(r.get("amount",0))
	var effect := ""
	match code:
		"befriend", "court":
			effect = _tr("信任 +%d","Trust +%d") % amount
		"betray":
			effect = _tr("信任 %d；關係破裂","Trust %d; relationship harmed") % amount if r.get("scope") == "resident" else _tr("外交轉為敵對","Diplomacy became hostile")
		"care":
			effect = _tr("送出 %d 份食物","Gave %d food") % amount
		"trade":
			effect = _tr("交換雙方資源各 %d 份","Both sides exchanged %d goods") % amount
		"food_dispute_started": effect = _tr("缺糧原因；已登記／未結算，轉移 0 糧","Food shortage; recorded / not settled, 0 food transferred")
		"food_dispute_succeeded": effect = _tr("抽象爭端結算，%s → %s，實際轉移 %d 糧","Abstract dispute resolved, %s → %s, %d food actually transferred") % [other,subject,amount]
		"food_dispute_failed", "food_dispute_cancelled", "food_dispute_expired":
			effect = _tr("實際轉移 0 糧","0 food transferred")
			for record: Dictionary in _view.get("civilization",{}).get("disputes",{}).get("history",[]):
				if int(record.tick)==int(r.tick) and int(record.intent.actor)==actor and int(record.intent.target)==target:
					effect += " · " + _dispute_reason(str(record.reason))
					break
		"declare_war": effect = _tr("外交轉為敵對，可發生真實交鋒","Diplomacy turned hostile; combat can follow")
		"defend": effect = _tr("村落改為防守姿態","Village adopted defensive stance")
		"withdraw": effect = _tr("村落改為撤軍姿態","Village adopted withdrawal stance")
		"guard": effect = _tr("居民接任守衛職責","Resident accepted guard duty")
		"flee": effect = _tr("居民退出守衛職責","Resident left guard duty")
		"pact": effect = _tr("雙方建立同盟","Alliance formed")
		"peace": effect = _tr("雙方恢復中立","Neutral relations restored")
		"faith": effect = _tr("信仰轉變；國家政策可能隨之轉變","Belief changed; national policy may shift")
		"found_nation": effect = _tr("建立領土與政治制度","Nation and territory established")
		"birth": effect = _tr("新生命加入家族","A new family member was born")
		"death": effect = _tr("此人的人生結束","A life has ended")
		"succession": effect = _tr("新領袖接任","A new leader took office")
		_: effect = _tr("變化值 %d","Change %d") % amount
	if code.begins_with("food_dispute_"):
		var dispute_origin := _tr("模型","Model") if r.get("model",false) else _tr("離線","Offline")
		return _tr("時刻 %d · %s\n發起 %s｜對象 %s · %s\n%s","Tick %d · %s\nInitiator %s | Other village %s · %s\n%s") % [int(r.get("tick",0)),dispute_origin,subject,other,_action(code),effect]
	return "%s %d · %s\n%s · %s%s\n%s" % [_tr("時刻","Tick"),int(r.get("tick",0)),origin,subject,_action(code),(" → " + other) if target > 0 and target != actor else "",effect]

func refresh_wildlife(data: Dictionary) -> void:
	if data==_wildlife: return
	_wildlife=data
	if visible and active=="wildlife": _render_wildlife()

func _animal_name(species: String) -> String:
	return {"rabbit":_tr("兔","Rabbit"),"deer":_tr("鹿","Deer"),"boar":_tr("野豬","Boar"),"fish":_tr("河魚","River fish")}.get(species,_tr("動物","Animal"))

func _render_wildlife() -> void:
	var animals: Array = _wildlife.get("animals",[])
	var events: Array = _wildlife.get("events",[])
	var land:=0
	var water:=0
	var ranked: Array[Dictionary]=[]
	for animal in animals:
		if ranked.size()>=512: break
		if not animal is Dictionary or int(animal.get("health",0))<=0: continue
		if str(animal.get("species",""))=="fish": water+=1
		else: land+=1
		ranked.append(animal)
	ranked.sort_custom(func(a:Dictionary,b:Dictionary)->bool:
		var af:=str(a.get("state",""))=="fleeing"
		var bf:=str(b.get("state",""))=="fleeing"
		if af!=bf: return af
		var ah:=float(a.health)/maxf(1.0,float(a.max_health))
		var bh:=float(b.health)/maxf(1.0,float(b.max_health))
		return ah<bh if ah!=bh else int(a.id)<int(b.id))
	var lines:=PackedStringArray([_tr("野生動物｜陸生 %d · 水生 %d","Wildlife | Land %d · Water %d") % [land,water],_tr("目前個體","Current animals")])
	for i in mini(ranked.size(),8):
		var a:=ranked[i]
		var state: String={"idle":_tr("休息","Idle"),"wandering":_tr("漫遊","Wandering"),"fleeing":_tr("逃跑","Fleeing")}.get(str(a.get("state","idle")),_tr("未知","Unknown"))
		if str(a.species)=="fish" and state==_tr("漫遊","Wandering"): state=_tr("游動","Swimming")
		lines.append("%s #%d｜%s｜%d/%d" % [_animal_name(str(a.species)),int(a.id),state,int(a.health),int(a.max_health)])
	if ranked.is_empty(): lines.append(_tr("尚無野生動物。","No wildlife yet."))
	lines.append("")
	lines.append(_tr("近期狩獵與捕魚紀事","Recent hunting and fishing"))
	var event_idx:=0
	for i in range(events.size()-1,maxi(-1,events.size()-13),-1):
		var e=events[i]
		if not e is Dictionary: continue
		var fish:=str(e.get("species",""))=="fish"
		var action:=str(e.get("type",""))
		if action=="harvested":
			lines.append(_tr("Tick %d｜%s｜%s +%d","Tick %d | %s | %s +%d") % [int(e.tick),_animal_name(str(e.species)),_tr("魚類","Fish") if fish else _tr("肉類","Meat"),int(e.get("food",0))])
		elif action=="hit":
			lines.append(_tr("Tick %d｜%s｜%s（尚未產糧）","Tick %d | %s | %s (no food yet)") % [int(e.tick),_animal_name(str(e.species)),_tr("捕魚接觸","Fishing contact") if fish else _tr("狩獵接觸","Hunting contact")])
		else: continue
		var evidence: Dictionary={}
		if e.has("x") and e.has("y"):
			var at:=Vector2i(int(e.x),int(e.y))
			if at.x>=0 and at.y>=0 and at.x<int(_view.get("width",0)) and at.y<int(_view.get("height",0)):
				evidence={"kind":"recorded","position":at}
		_set_event_row(_wildlife_rows[event_idx],lines[-1],evidence,false)
		event_idx+=1
	_clear_event_rows(_wildlife_rows,event_idx)
	wildlife_story.text="\n".join(lines)

func render() -> void:
	if active=="wildlife":
		_render_wildlife()
		headline.text=_tr("原生生態與狩獵紀錄","Native wildlife and harvesting")
		return
	var civ = _view.get("civilization")
	if not civ is Dictionary:
		_history_cards.hide()
		story.show()
		_clear_event_rows(_history_rows)
		_latest_model_row.row.hide()
		_clear_event_rows(_memory_rows)
		_clear_event_rows(_battle_event_rows)
		headline.text = _tr("尚未開始文明世界","No civilization world yet")
		story.text = _tr("從 AI 開局建立世界後，就可觀察居民生活。","Start an AI world to watch its residents.")
		people_story.text = story.text
		nation_story.text = story.text
		battle_story.text = story.text
		dispute_story.text = story.text
		battle_status.text = story.text
		battle_focus.disabled = true
		return
	headline.text = _tr("Tick %d     居民 %d     村落 %d","Tick %d    People %d    Villages %d") % [int(_view.tick),_view.residents.size(),_view.tribes.size()]
	if active == "history":
		var news: Array = civ.get("history",[])
		var model_shown:=false
		_history_title.text=_tr("近期世界紀事","RECENT WORLD EVENTS")
		_history_title.visible=not model_only.button_pressed
		var lines := PackedStringArray()
		if not model_only.button_pressed:
			for i in range(news.size()-1,-1,-1):
				if news[i].get("model",false):
					lines.append(_tr("最近一個模型成果","LATEST MODEL OUTCOME") + "\n" + _event(news[i]))
					_set_event_row(_latest_model_row,lines[-1],_story_target(news[i]))
					model_shown=true
					break
			lines.append(_tr("近期世界紀事","RECENT WORLD EVENTS"))
		if not model_shown: _latest_model_row.row.hide()
		var shown := 0
		for i in range(news.size()-1,-1,-1):
			if model_only.button_pressed and not news[i].get("model",false):
				continue
			lines.append(_event(news[i]))
			_set_event_row(_history_rows[shown],lines[-1],_story_target(news[i]))
			shown += 1
			if shown >= 12:
				break
		story.text = "\n\n".join(lines) if not lines.is_empty() else _tr("居民正在生活，等待第一則紀事…","Residents are living. Waiting for their first story…")
		_clear_event_rows(_history_rows,shown)
		_history_cards.visible=shown>0
		story.visible=shown==0
	elif active == "people":
		var person := {}
		for p in _view.residents:
			if int(p.id) == selected_resident:
				person = p
				break
		if person.is_empty():
			_clear_event_rows(_memory_rows)
			people_story.text = _tr("沒有在世居民。","No living residents.")
			focus.disabled = true
			return
		focus.disabled = false
		var life: Dictionary = civ.get("people",{}).get(str(selected_resident),{})
		var lines := PackedStringArray([_name(selected_resident) + " · " + app._species_name(str(person.species)) + "\n" + app._activity_name(str(person.get("activity","idle"))), _model("resident",selected_resident), _tr("年齡 %d Tick｜生命 %d\n飢餓 %d｜精力 %d","Age %d ticks | HP %d\nHunger %d | Energy %d") % [int(person.age_ticks),int(person.health),int(person.hunger),int(person.energy)], _tr("個性：%s\n目標：%s","Temperament: %s\nGoal: %s") % [_action(str(life.get("temperament",""))),_action(str(life.get("goal","")))]])
		if life.get("partner") != null:
			lines.append(_tr("伴侶：","Partner: ") + _name(int(life.partner)))
		if life.get("parents") is Array and life.parents.size() == 2:
			lines.append(_tr("父母：","Parents: ") + _name(int(life.parents[0])) + " · " + _name(int(life.parents[1])))
		var children := PackedStringArray()
		for child_id in civ.get("people",{}):
			var parents = civ.people[child_id].get("parents")
			if parents is Array and (int(parents[0]) == selected_resident or int(parents[1]) == selected_resident):
				children.append(_name(int(child_id)))
		if not children.is_empty():
			lines.append(_tr("在世子女：","Living children: ") + ", ".join(children))
		lines.append(_tr("人際關係","RELATIONSHIPS"))
		for b in civ.get("bonds",[]):
			if int(b.a) == selected_resident or int(b.b) == selected_resident:
				lines.append("%s · %s %d" % [_name(int(b.b) if int(b.a) == selected_resident else int(b.a)), _tr("信任","Trust"),int(b.trust)])
		lines.append(_tr("人生記憶","PERSONAL MEMORIES"))
		var mem: Array = life.get("memories",[])
		for i in range(mem.size()-1,maxi(-1,mem.size()-7),-1):
			lines.append(_event(mem[i]))
			_set_event_row(_memory_rows[mem.size()-1-i],lines[-1],_story_target(mem[i]),false)
		_clear_event_rows(_memory_rows,mini(mem.size(),7))
		people_story.text = "\n\n".join(lines)
	elif active == "battle":
		_render_battle(civ)
	elif active == "nations":
		var lines := PackedStringArray()
		for t: Dictionary in _view.tribes:
			var id := int(t.id)
			var culture: Dictionary = civ.get("cultures",{}).get(str(id),{})
			var stock: Dictionary = t.economy.stock
			lines.append("%s  ·  %s" % [_village(id),app._species_name(str(t.species))])
			lines.append(_model("tribe",id))
			lines.append(_tr("人口 %d｜糧 %d｜木 %d｜石 %d","People %d | Food %d | Wood %d | Stone %d") % [int(t.members),int(stock.food),int(stock.wood),int(stock.stone)])
			if culture.get("leader") != null:
				lines.append(_tr("領袖：","Leader: ") + _name(int(culture.leader)))
			lines.append(_tr("信仰 %s｜正當性 %s","Faith %s | Legitimacy %s") % [_action(str(culture.get("faith",""))),str(culture.get("legitimacy",""))])
			if t.economy.get("nation") is Dictionary:
				lines.append(_tr("國家政策：","Nation policy: ") + _action(str(t.economy.nation.policy)))
			else:
				lines.append(_tr("尚未建國","Not yet a nation"))
			for rel in _view.get("relations",[]):
				if int(rel.a)==id or int(rel.b)==id:
					lines.append("%s · %s" % [_village(int(rel.b) if int(rel.a)==id else int(rel.a)),_action(str(rel.status))])
			lines.append("")
		nation_story.text = "\n".join(lines)

func _dispute_reason(code: String) -> String:
	match code:
		"available": return _tr("原生缺糧且有人挨餓，可選","Native food shortage and hunger; available")
		"combat_disabled": return _tr("戰鬥未開啟","Combat disabled")
		"extinct": return _tr("村落已無在世居民","A village has no living residents")
		"no_shortage": return _tr("糧食需求已解決","Food shortage resolved")
		"no_hungry": return _tr("沒有挨餓且無攜糧居民","No hungry residents without carried food")
		"no_room": return _tr("無庫容","No storage room")
		"no_target": return _tr("無合格對方餘糧","No eligible neighbour surplus")
		"busy": return _tr("已有爭端","Dispute already pending")
		"cooldown": return _tr("冷卻中","Cooldown")
		"peace": return _tr("已議和","Peace restored")
		"withdrawn": return _tr("已撤離","Withdrawn")
		"no_contact": return _tr("期限內無原生交鋒證據","No native engagement before expiry")
		"no_advantage": return _tr("原生交鋒證據未形成優勢","No advantage in native engagement evidence")
		"evidence_unavailable": return _tr("完整原生證據已無法核對","Complete native evidence no longer available")
		"resolved": return _tr("原生交鋒證據通過抽象結算","Native engagement evidence passed abstract resolution")
	return _tr("未知原因","Unknown cause")

func _render_disputes(civ: Dictionary) -> void:
	var disputes: Dictionary = civ.get("disputes", {})
	var lines := PackedStringArray([_tr("糧食爭端 · 原生遊戲抽象結算","Food disputes · abstract native game resolution")])
	var pending: Array = disputes.get("pending", [])
	for intent: Dictionary in pending:
		var who := _tr("發起 %s｜對象 %s","Initiator %s | Other village %s") % [_village(int(intent.actor)),_village(int(intent.target))]
		var origin := _tr("模型","Model") if bool(intent.model) else _tr("離線","Offline")
		lines.append(_tr("%s｜%s · 缺糧意圖已登記／未結算 · 截止T%d｜目前轉移 0 糧","%s | %s · food dispute recorded / not settled · due T%d | 0 food transferred") % [who,origin,int(intent.expires)])
		lines.append(_tr("原生交鋒證據（發起:對象）%d:%d","Native engagement evidence (initiator:other) %d:%d") % [int(intent.contacts[0]),int(intent.contacts[1])])
	lines.append(_tr("所有村落目前可用狀態","Current availability for every village"))
	for tribe: Dictionary in _view.get("tribes",[]):
		var q = tribe.get("food_dispute")
		if q is Dictionary:
			if bool(q.eligible):
				lines.append(_tr("%s：缺%d糧、%d人挨餓，可選爭端或和平交易（最多%d糧）","%s: lacks %d food, %d hungry; optional dispute or peaceful trade (max %d)") % [_village(int(tribe.id)),int(q.shortfall),int(q.foodless_hungry),int(q.maximum_transfer)])
			else:
				lines.append("%s · %s" % [_village(int(tribe.id)),_dispute_reason(str(q.reason))])
	var history: Array = disputes.get("history",[])
	for i in range(history.size()-1,maxi(-1,history.size()-5),-1):
		var r: Dictionary = history[i]
		var a := _village(int(r.intent.actor))
		var b := _village(int(r.intent.target))
		var who := _tr("發起 %s｜對象 %s","Initiator %s | Other village %s") % [a,b]
		var origin := _tr("模型","Model") if bool(r.intent.model) else _tr("離線","Offline")
		var result := _action("food_dispute_"+({"success":"succeeded","failed":"failed","cancelled":"cancelled","expired":"expired"}.get(str(r.outcome),"")))
		lines.append(_tr("T%d %s · %s｜%s｜%s","T%d %s · %s | %s | %s") % [int(r.tick),who,origin,result,_dispute_reason(str(r.reason))])
		var transfer := _tr("實際轉移 0 糧","0 food transferred")
		if int(r.transferred)>0:
			transfer = _tr("實際轉移：%s → %s，%d 糧","Actual transfer: %s → %s, %d food transferred") % [b,a,int(r.transferred)]
		lines.append(transfer+_tr("｜糧庫（%s:%s）%d:%d → %d:%d"," | stores (%s:%s) %d:%d → %d:%d") % [a,b,int(r.stock_before[0]),int(r.stock_before[1]),int(r.stock_after[0]),int(r.stock_after[1])])
	dispute_story.text="\n".join(lines)

## Persisted native battle records are the sole source for the engagement journal.
func _battle_event(r: Dictionary) -> String:
	var kind := str(r.get("kind",""))
	var actor := int(r.get("actor",0))
	var target := int(r.get("target",0))
	var a_tribe := int(r.get("actor_tribe",0))
	var t_tribe := int(r.get("target_tribe",0))
	var who := _name(actor) + (" · " + _village(a_tribe) if a_tribe > 0 else "")
	var other := _name(target) + (" · " + _village(t_tribe) if t_tribe > 0 else "")
	match kind:
		"engaged": return _tr("T%d｜%s
與 %s 交鋒 · 生命 −%d","T%d | %s
Engaged %s · HP −%d") % [int(r.tick),who,other,int(r.get("amount",0))]
		"fallen": return _tr("T%d｜%s 陣亡","T%d | %s fell") % [int(r.tick),who]
		"withdrew": return _tr("T%d｜%s 撤離交鋒","T%d | %s withdrew") % [int(r.tick),who]
		"approached": return _tr("T%d｜%s 接近交鋒區","T%d | %s approached") % [int(r.tick),who]
	return ""

func _render_battle(civ: Dictionary) -> void:
	_render_disputes(civ)
	var records: Array = civ.get("battles",[])
	var fighters := 0
	var active_ids := {}
	for p in _view.residents:
		active_ids[int(p.id)] = p
		if p.get("activity") == "fighting":
			fighters += 1
	var hostile := PackedStringArray()
	for r in _view.get("relations",[]):
		if r.status == "hostile":
			hostile.append("%s × %s" % [_village(int(r.a)),_village(int(r.b))])
	battle_status.text = _tr("交鋒中 · %d 位居民","Fighting · %d residents") % fighters if fighters > 0 else (_tr("敵對 · 尚未交戰","Hostile · no active contact") if not hostile.is_empty() else _tr("和平 · 無敵對關係","Peace · no hostilities"))
	if not hostile.is_empty():
		battle_status.text += "
" + "
".join(hostile)
	var current := {}
	for t in _view.tribes:
		var id := int(t.id)
		current[id] = true
		if not faction_rows.has(id):
			var row: HBoxContainer = app._row(battle_rows)
			var chip := ColorRect.new()
			chip.color = Color.from_hsv(fmod(float(id)*0.382,1.0),0.52,0.95)
			chip.custom_minimum_size = Vector2(8,64)
			row.add_child(chip)
			faction_rows[id] = _text(row,"",15)
		var guards := 0
		var engaged := 0
		var hp := 0
		var energy := 0
		for p in _view.residents:
			if p.get("tribe_id") != null and int(p.tribe_id) == id and p.get("combat_duty") == "guard":
				guards += 1
				hp += int(p.health)
				energy += int(p.energy)
				engaged += int(p.get("activity") == "fighting")
		var culture: Dictionary = civ.get("cultures",{}).get(str(id),{})
		var morale := int(culture.get("morale",0))
		var stance: String = _action(str(culture.get("stance","peaceful")))
		var label: Label = faction_rows[id]
		label.text = ("%s  ·  %s
" % [_village(id),stance]) + (_tr("守衛 %d · 交鋒 %d · 士氣 %d","Guards %d · Fighting %d · Morale %d") % [guards,engaged,morale])
		if guards:
			label.text += "
" + (_tr("平均生命 %d%%｜精力 %d%%","Avg HP %d%% | Energy %d%%") % [roundi(float(hp)/guards),roundi(float(energy)/guards)])
	for id in faction_rows.keys():
		if not current.has(id):
			faction_rows[id].get_parent().queue_free()
			faction_rows.erase(id)
	battle_target = 0
	var event_idx:=0
	var lines := PackedStringArray()
	var hits := 0
	var losses := 0
	for r in records:
		hits += int(r.get("kind")=="engaged")
		losses += int(r.get("kind")=="fallen")
	var news: Array = civ.get("history",[])
	for i in range(news.size()-1,-1,-1):
		if news[i].get("action") in ["declare_war","defend","withdraw","peace"]:
			lines.append(_tr("最近戰略決策","LATEST CIVIC DECISION") + "\n" + _event(news[i]))
			break
	lines.append(_tr("近期實際交鋒紀錄 · %d 次交鋒 / %d 位陣亡","Recent recorded outcomes · %d contacts / %d fallen") % [hits,losses])
	# Prefer a living participant from the newest confirmed contact; otherwise no focus.
	for i in range(records.size()-1,-1,-1):
		var r: Dictionary = records[i]
		if r.get("kind") == "engaged" and battle_target == 0:
			for id in [int(r.actor),int(r.target)]:
				if active_ids.has(id):
					battle_target = id
					break
		if r.get("kind") != "approached" and lines.size() <= 10:
			var text := _battle_event(r)
			if not text.is_empty():
				lines.append(text)
				if event_idx<_battle_event_rows.size():
					var evidence: Dictionary={}
					for id in [int(r.actor),int(r.target)]:
						if active_ids.has(id):
							evidence={"kind":"resident","id":id}
							break
					_set_event_row(_battle_event_rows[event_idx],text,evidence,false)
					event_idx+=1
	_clear_event_rows(_battle_event_rows,event_idx)
	if records.is_empty():
		lines.append(_tr("等待實際交鋒；各村的 AI 獨立決定是否宣戰、防守、撤離或議和。","Awaiting real contact; each village's AI independently decides war, defense, withdrawal or peace."))
	battle_story.text = "

".join(lines)
	battle_focus.disabled = battle_target == 0
	battle_focus.tooltip_text=_tr("定位仍在世的最新交鋒參與者目前位置（並非事發地）。","Current position of a living participant in the latest engagement, not the event site.")

func focus_battle() -> void:
	if battle_target <= 0:
		return
	if _native_entity("resident",battle_target) and app.has_method("_locate_event_evidence"):
		app._locate_event_evidence("resident",battle_target,"battle")
