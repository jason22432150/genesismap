extends VBoxContainer
## Public game-state projection. Orders remain subject to the native role and rules.
const ACTIONS := ["pact", "declare_war", "betray", "peace"]
const ACTIONS_ZH := ["締結同盟", "宣戰", "背叛同盟", "議和"]
const ACTIONS_EN := ["Make pact", "Declare war", "Betray pact", "Make peace"]
const MAX_EVENTS := 4

var app: Control
var scenario: Button
var actor: OptionButton
var target: OptionButton
var relation_label: Label
var activity_label: Label
var game_rules: CheckButton
var actions: VBoxContainer
var buttons: Array[Button] = []
var tribe_rows: Array = []
var ids: Array[int] = []
var selected_actor := 0
var selected_target := 0
var recent_labels := PackedStringArray()
var recent_keys: Array[String] = []
var seen_tick := -1
var requested_action := -1
var requested_actor := 0
var requested_target := 0

func setup(owner_app: Control) -> void:
	app = owner_app
	add_child(app._label(app._tr("外交與交鋒", "Diplomacy and skirmishes"), 16, app.MINT))
	scenario = app._button(app._tr("開啟首版沙盒情境", "Start playable sandbox"), _start, "PlayableDemo")
	scenario.tooltip_text = app._tr("切換到上帝模式或地圖編輯後可開始。不會覆蓋手動存檔。", "Switch to God mode or Map Editor to start. This does not overwrite manual saves.")
	add_child(scenario)
	var pair: HBoxContainer = app._row(self)
	actor = app._options(pair, [], "DiplomacyActor")
	target = app._options(pair, [], "DiplomacyTarget")
	actor.item_selected.connect(func(i: int) -> void:
		selected_actor = ids[i] if i >= 0 and i < ids.size() else 0
		_render())
	target.item_selected.connect(func(i: int) -> void:
		selected_target = ids[i] if i >= 0 and i < ids.size() else 0
		_render())
	relation_label = app._label("", 13, app.MINT)
	relation_label.name = "DiplomaticRelation"
	relation_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(relation_label)
	actions = VBoxContainer.new()
	add_child(actions)
	for row in range(2):
		var group: HBoxContainer = app._row(actions)
		for col in range(2):
			var code := row * 2 + col
			var b: Button = app._button((ACTIONS_ZH if app.chinese else ACTIONS_EN)[code],
				_order.bind(code), ["Pact", "DeclareWar", "Betray", "Peace"][code])
			buttons.append(b)
			group.add_child(b)
	game_rules = CheckButton.new()
	game_rules.name = "CombatRule"
	game_rules.text = app._tr("允許 NPC 的遊戲交鋒", "Allow NPC skirmishes")
	game_rules.tooltip_text = app._tr("上帝模式可變更規則；暫停時會推進一個 Tick，可能觸發已配置的模型決策。", "God mode changes the rule; when paused it advances one tick and may trigger configured AI decisions.")
	game_rules.toggled.connect(_rule)
	actions.add_child(game_rules)
	activity_label = app._label("", 12, app.MUTED)
	activity_label.name = "CampaignEvents"
	activity_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(activity_label)

func reset_state() -> void:
	ids.clear()
	recent_labels.clear()
	recent_keys.clear()
	actor.clear()
	target.clear()
	selected_actor = 0
	selected_target = 0
	requested_action = -1
	seen_tick = -1

func refresh() -> void:
	tribe_rows = app.ui_snapshot.get("tribes", [])
	var list: Array[int] = []
	for row: Dictionary in tribe_rows:
		list.append(int(row.id))
	if list != ids or actor.item_count == 0 or target.item_count == 0:
		ids = list
		actor.clear()
		target.clear()
		for row: Dictionary in tribe_rows:
			var title: String = "#%d %s" % [int(row.id), app._species_name(str(row.species))]
			actor.add_item(title)
			target.add_item(title)
		if ids.is_empty():
			actor.add_item(app._tr("部落 A", "Tribe A"))
			target.add_item(app._tr("部落 B", "Tribe B"))
		else:
			if not ids.has(selected_actor):
				selected_actor = ids[0]
			if not ids.has(selected_target) or selected_target == selected_actor:
				selected_target = ids[-1]
			actor.select(maxi(0, ids.find(selected_actor)))
			target.select(maxi(0, ids.find(selected_target)))
	_record_events()
	_render()

func _relation() -> Dictionary:
	var a := mini(selected_actor, selected_target)
	var b := maxi(selected_actor, selected_target)
	for row: Dictionary in app.ui_snapshot.get("relations", []):
		if int(row.a) == a and int(row.b) == b:
			return row
	return {"status": "neutral", "cooldown_until": 0}

func _render() -> void:
	var has_pair := ids.size() > 1 and selected_actor != selected_target
	actor.disabled = not has_pair and ids.size() < 2
	target.disabled = ids.size() < 2
	scenario.disabled = app.mode == app.Mode.OBSERVER or not app.paused
	var data := _relation()
	var state := str(data.status)
	var left := maxi(0, int(data.cooldown_until) - int(app.ui_snapshot.get("tick", 0)))
	var word := _relation_name(state)
	if has_pair:
		relation_label.text = "#%d ↔ #%d · %s" % [selected_actor, selected_target, word]
		if left > 0:
			relation_label.text += app._tr(" · 冷卻 %d Tick", " · Cooldown %d ticks") % left
	else:
		relation_label.text = app._tr("需兩個不同部落才能使用外交。", "Diplomacy needs two distinct tribes.")
	var enabled: bool = bool(app.ui_snapshot.get("combat_enabled", false))
	game_rules.set_pressed_no_signal(enabled)
	actions.visible = app.mode == app.Mode.GOD
	for code in buttons.size():
		buttons[code].disabled = not has_pair or left > 0 or requested_action >= 0 or state != ["neutral", "neutral", "allied", "hostile"][code]
	var lines := PackedStringArray([app._tr("遊戲交鋒：啟用", "NPC skirmishes: enabled") if enabled else app._tr("遊戲交鋒：暫停", "NPC skirmishes: off")])
	if recent_labels.is_empty():
		lines.append(app._tr("尚無公開的外交或交鋒紀錄。", "No public diplomacy or skirmish events yet."))
	else:
		lines.append_array(recent_labels)
	activity_label.text = "\n".join(lines)

func _start() -> void:
	if app.mode == app.Mode.OBSERVER or not app.paused or not app.world.begin_playable_ecology_demo():
		return
	app._after_world_change()
	app.world_title_code = "playable"
	app.message = app._demo_playback_message("沙盒已開啟。可先締盟或宣戰，再按執行觀察。也可切換模式製圖或追蹤居民。",
		"The sandbox is ready. Make a pact or declare war, then press Run to observe. Switch modes to edit the map or follow residents.")
	app._update_readout()

func _rule(enabled: bool) -> void:
	if app.mode != app.Mode.GOD or not app.world.set_combat_enabled(enabled):
		game_rules.set_pressed_no_signal(bool(app.ui_snapshot.get("combat_enabled", false)))
		return
	if app.paused:
		app._step()
	else:
		app.message = app._tr("規則變更已排入，下一 Tick 生效。", "Rule change queued for the next tick.")
	app._refresh()

func _order(code: int) -> void:
	if app.mode != app.Mode.GOD or requested_action >= 0:
		return
	if not app.world.queue_diplomacy(selected_actor, selected_target, code):
		app.message = app._tr("指令未排入，請核對部落與模式。", "Order not queued. Check both tribes and the active mode.")
		app._update_readout()
		return
	requested_action = code
	requested_actor = selected_actor
	requested_target = selected_target
	app.message = app._tr("外交指令已排入；等待核心判定。", "Diplomacy order queued; awaiting core validation.")
	if app.paused:
		app._step()
	_render()
	app._update_readout()

func _record_events() -> void:
	var tick := int(app.ui_snapshot.get("tick", 0))
	if tick == seen_tick:
		return
	seen_tick = tick
	var parsed: Variant = JSON.parse_string(app.world.last_events_json())
	if not parsed is Array:
		return
	for event: Dictionary in parsed:
		var category: Dictionary = event.get("kind", {})
		var kind := str(category.get("type", ""))
		var detail: Dictionary = category.get("event", {})
		if kind == "died" and category.get("cause") == "combat":
			detail = {"type": "casualty", "id": category.get("id", 0)}
		elif not kind in ["diplomacy", "combat"]:
			continue
		var summary := _event_text(kind, detail)
		if summary.is_empty():
			continue
		var id := "%s:%s:%s" % [str(event.get("tick", 0)), kind, JSON.stringify(detail)]
		if recent_keys.has(id):
			continue
		recent_keys.append(id)
		recent_labels.insert(0, "T%d · %s" % [int(event.get("tick", 0)), summary])
		if recent_labels.size() > MAX_EVENTS:
			recent_labels.resize(MAX_EVENTS)
		if recent_keys.size() > 64:
			recent_keys.pop_front()
		if kind == "diplomacy" and requested_action >= 0 and detail.get("origin") == "manual":
			var order: Dictionary = detail.get("action", {})
			if int(order.get("actor", 0)) == requested_actor and int(order.get("target", 0)) == requested_target and order.get("kind") == ACTIONS[requested_action]:
				app.message = (app._tr("外交已生效：", "Diplomacy applied: ") if detail.get("type") == "changed"
					else app._tr("外交遭拒：", "Diplomacy rejected: ")) + summary
				requested_action = -1
	if requested_action >= 0:
		app.message = app._tr("核心已處理外交指令，請查看目前關係與公開紀錄。",
			"Diplomacy order processed. See the current relationship and public events.")
		requested_action = -1

func _relation_name(value: String) -> String:
	return {
		"neutral": app._tr("中立", "Neutral"),
		"allied": app._tr("同盟", "Allied"),
		"hostile": app._tr("敵對", "Hostile"),
	}.get(value, app._tr("未知", "Unknown"))

func _event_text(category: String, detail: Dictionary) -> String:
	var kind := str(detail.get("type", ""))
	if category == "diplomacy":
		var order: Dictionary = detail.get("action", {})
		var code := ACTIONS.find(str(order.get("kind", "")))
		if code < 0:
			return ""
		var source: String = app._tr("模型", "Model") if detail.get("origin") == "model" else (app._tr("自主", "Local AI") if detail.get("origin") == "local_rules" else app._tr("手動", "Manual"))
		var act: String = (ACTIONS_ZH if app.chinese else ACTIONS_EN)[code]
		var prefix := "%s · #%d → #%d · %s" % [source, int(order.get("actor", 0)), int(order.get("target", 0)), act]
		if kind == "changed":
			return "%s · %s" % [prefix, _relation_name(str(detail.get("to", "")))]
		if kind == "rejected":
			var reason: String = {
				"same_tribe": app._tr("需要不同部落", "choose distinct tribes"),
				"unknown_tribe": app._tr("部落不存在", "unknown tribe"),
				"extinct": app._tr("部落已無居民", "tribe has no residents"),
				"cooldown": app._tr("冷卻未結束", "cooldown active"),
				"invalid_transition": app._tr("目前關係不允許", "relationship disallows order"),
				"relation_limit": app._tr("達關係數量上限", "relationship limit reached"),
			}.get(str(detail.get("reason", "")), app._tr("不符規則", "rules rejected order"))
			return "%s · %s" % [prefix, reason]
		return ""
	match kind:
		"engaged":
			return app._tr("NPC #%d 與 #%d 發生遊戲交鋒。", "NPC #%d and #%d had a skirmish.") % [int(detail.attacker_id), int(detail.defender_id)]
		"withdrew":
			return app._tr("NPC #%d 已撤回營地。", "NPC #%d withdrew to camp.") % int(detail.resident_id)
		"guard_assigned":
			return app._tr("已調整 NPC #%d 的守衛職責。", "NPC #%d guard duty changed.") % int(detail.resident_id)
		"enabled":
			return app._tr("遊戲交鋒規則已變更。", "Skirmish setting changed.")
		"casualty":
			return app._tr("NPC #%d 成為遊戲交鋒傷亡。", "NPC #%d was a game skirmish casualty.") % int(detail.id)
	return ""
