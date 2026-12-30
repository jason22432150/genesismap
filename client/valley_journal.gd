extends PanelContainer
## Read-only journal over the map. It is deliberately not a child of the
## map's layout container, so opening, filtering and scrolling cannot resize
## the world camera or its viewport. Chronological records come only from Rust.
const Shell = preload("res://hud_shell.gd")
const BudgetDisplay = preload("res://ai_budget_display.gd")
const HISTORY_CAP := 12
var app: Control
var scroll: ScrollContainer
var rows: VBoxContainer
var summary: Label
var filter_key := "all"
var following := true
var wide := false
var filtered_rounds: Array[int] = []
var expanded_round := -1
var _history: Array = []
var _row_buttons: Array[Button] = []
var _row_details: Array[Label] = []
var _filter_buttons := {}
var _title: Label
var _dock: Button
var _wide_button: Button
var _close_button: Button
var _follow_button: Button
var _latest_button: Button
var _empty: Label
var _world_key := ""
var _eligible := false
var _language := false
var _restoring_scroll := false
var _scroll_revision := 0

func setup(owner: Control) -> void:
	app = owner
	name = "ValleyJournalDockPanel"
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	add_theme_stylebox_override("panel", Shell.panel_style())
	var body: VBoxContainer = app._column(self)
	body.add_theme_constant_override("separation", 4)
	var top := HFlowContainer.new()
	top.add_theme_constant_override("h_separation", 4)
	top.add_theme_constant_override("v_separation", 3)
	body.add_child(top)
	_title = app._label("", 20, Shell.GOLD)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	top.add_child(_title)
	_dock = _button(top, "ValleyJournalDock", func(): set_wide(false))
	_wide_button = _button(top, "ValleyJournalWide", func(): set_wide(true))
	_close_button = _button(top, "ValleyJournalClose", close)
	summary = app._panel_hint(body, "")
	summary.name = "ValleyJournalSummary"
	summary.autowrap_mode = TextServer.AUTOWRAP_OFF
	summary.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var filters := HFlowContainer.new()
	filters.add_theme_constant_override("h_separation", 4)
	filters.add_theme_constant_override("v_separation", 3)
	body.add_child(filters)
	for key in ["all", "model", "local", "aid"]:
		_filter_buttons[key] = _button(filters, "ValleyJournal" + key.capitalize(), set_filter.bind(key))
	_follow_button = _button(filters, "ValleyJournalFollow", _toggle_follow)
	_latest_button = _button(filters, "ValleyJournalLatest", jump_latest)
	scroll = ScrollContainer.new()
	scroll.name = "ValleyJournalScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size.y = 60
	body.add_child(scroll)
	rows = VBoxContainer.new()
	rows.name = "ValleyJournalRows"
	rows.add_theme_constant_override("separation", 4)
	rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(rows)
	# Stable, bounded IDs for each row position. Hidden rows remain
	# registered, but never contain stale text or accept clicks.
	for i in range(HISTORY_CAP):
		var frame := PanelContainer.new()
		var compact_row := Shell.panel_style("status")
		compact_row.content_margin_top = 2
		compact_row.content_margin_bottom = 2
		frame.add_theme_stylebox_override("panel", compact_row)
		rows.add_child(frame)
		var row: VBoxContainer = app._column(frame)
		row.add_theme_constant_override("separation", 2)
		var entry := _button(row, "ValleyJournalRow%d" % i, _expand.bind(i))
		entry.alignment = HORIZONTAL_ALIGNMENT_LEFT
		entry.clip_text = true
		entry.custom_minimum_size.y = 30
		entry.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_row_buttons.append(entry)
		var detail: Label = app._panel_hint(row, "")
		detail.hide()
		_row_details.append(detail)
		frame.hide()
	_empty = app._panel_hint(body, "")
	_empty.hide()
	scroll.get_v_scroll_bar().value_changed.connect(_scroll_changed)
	scroll.gui_input.connect(_scroll_input)
	scroll.get_v_scroll_bar().gui_input.connect(_scroll_input)
	get_parent().resized.connect(_resize)
	_localize()
	_resize()
	hide()

func _tr(zh: String, en: String) -> String:
	return app._tr(zh, en)

func _button(parent: Container, id: String, callback: Callable) -> Button:
	var button: Button = app._button("", callback, id)
	button.custom_minimum_size.y = 30
	_compact_button_style(button)
	parent.add_child(button)
	return button

func _compact_button_style(button: Button, role := "default") -> void:
	# Preserve the selected text size and readable glyph height. Only reduce
	# decorative padding so large-type users still see a full journal.
	Shell.style_button(button, role)
	for state in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
		var style := button.get_theme_stylebox(state).duplicate() as StyleBox
		style.content_margin_left = 8
		style.content_margin_right = 8
		style.content_margin_top = 3
		style.content_margin_bottom = 3
		button.add_theme_stylebox_override(state, style)

func _update_count() -> void:
	_title.text = _tr("觀察手札 %d／%d", "Field notes %d / %d") % [filtered_rounds.size(), _history.size()]
	_title.tooltip_text = _tr("顯示 %d／%d 筆 · 最新在上（保留最近 12 筆）", "%d / %d records · Newest first (last 12 retained)") % [filtered_rounds.size(), _history.size()]

func _localize() -> void:
	_language = app.chinese
	_update_count()
	_dock.text = _tr("側欄", "Dock")
	_wide_button.text = _tr("展開", "Wide")
	_close_button.text = "×"
	_close_button.tooltip_text = _tr("關閉觀察手札", "Close field notes")
	_filter_buttons.all.text = _tr("全部", "All")
	_filter_buttons.model.text = _tr("模型", "Model")
	_filter_buttons.local.text = _tr("離線", "Offline")
	_filter_buttons.aid.text = _tr("援助", "Aid")
	_latest_button.text = _tr("最新", "Latest")
	_update_buttons()

func _update_buttons() -> void:
	for key in _filter_buttons:
		_compact_button_style(_filter_buttons[key], "selected" if key == filter_key else "default")
	_filter_buttons[filter_key].disabled = true
	for key in _filter_buttons:
		if key != filter_key: _filter_buttons[key].disabled = false
	_dock.disabled = not wide
	_wide_button.disabled = wide
	_follow_button.text = _tr("跟隨開", "Follow on") if following else _tr("跟隨停", "Follow off")
	_follow_button.tooltip_text = _tr("有新收成時自動回最新；向下瀏覽時暫停。", "Follow new harvests at the top; scrolling older pauses follow.")

func _resize() -> void:
	# MapStage is a plain Control, so these dimensions never feed its minimum.
	var area: Vector2 = get_parent().size
	var margin := 8.0
	var available := maxf(1.0, area.x - margin * 2)
	var preferred := clampf(area.x * 0.58, 340.0, 760.0) if not wide else available
	size = Vector2(minf(preferred, available), maxf(1.0, area.y - margin * 2))
	position = Vector2(maxf(margin, area.x - margin - size.x), margin)

func toggle() -> void:
	if not _eligible: return
	if visible:
		close()
	else:
		show()
		_resize()
		if following: jump_latest()

func close() -> void:
	hide()

func set_wide(value: bool) -> void:
	if wide == value: return
	var anchor := _capture_anchor()
	wide = value
	_update_buttons()
	_resize()
	_restore_scroll(anchor)

func set_filter(key: String) -> void:
	if not _filter_buttons.has(key) or key == filter_key: return
	filter_key = key
	expanded_round = -1
	_render_rows({})
	_update_buttons()

func _toggle_follow() -> void:
	if following:
		following = false
		_update_buttons()
	else:
		jump_latest()

func jump_latest() -> void:
	following = true
	_update_buttons()
	_restore_scroll({})

func _scroll_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN and following:
		following = false
		_update_buttons()

func _scroll_changed(value: float) -> void:
	if not _restoring_scroll and following and value > 1.0:
		following = false
		_update_buttons()

func _capture_anchor() -> Dictionary:
	if following: return {}
	var value := float(scroll.scroll_vertical)
	for i in filtered_rounds.size():
		var frame: Control = rows.get_child(i)
		if frame.position.y + frame.size.y > value:
			return {"round": filtered_rounds[i], "offset": value - frame.position.y}
	return {}

func _restore_scroll(anchor: Dictionary) -> void:
	_restoring_scroll = true
	_scroll_revision += 1
	_finish_scroll.call_deferred(_scroll_revision, anchor)

func _finish_scroll(revision: int, anchor: Dictionary) -> void:
	# VBox sorts and the scrollbar range settle on the next frame.
	await get_tree().process_frame
	if revision != _scroll_revision: return
	if following or anchor.is_empty():
		scroll.scroll_vertical = 0
	else:
		var index := filtered_rounds.find(int(anchor.round))
		# If the oldest retained record expired, keep the nearest record,
		# never snap to newest while browsing older history.
		if index < 0: index = filtered_rounds.size() - 1
		if index >= 0:
			scroll.scroll_vertical = maxi(0, roundi(rows.get_child(index).position.y + float(anchor.offset)))
	_restoring_scroll = false

func _village(id: int) -> String:
	return _tr("西谷", "West") if id == 1 else _tr("東谷", "East")

func _choice(raw: String) -> String:
	match raw:
		"share": return _tr("分享餘糧", "Share surplus")
		"reciprocate": return _tr("有欠才還", "Repay favours")
		_: return _tr("留糧自保", "Keep reserves")

func _matches(record: Dictionary) -> bool:
	match filter_key:
		"model": return bool(record.model)
		"local": return not bool(record.model)
		"aid": return int(record.gift) > 0
		_: return true

func _expand(index: int) -> void:
	if index >= filtered_rounds.size(): return
	var anchor := _capture_anchor()
	var round_id := filtered_rounds[index]
	expanded_round = -1 if expanded_round == round_id else round_id
	_render_rows(anchor)

func _render_rows(anchor: Dictionary) -> void:
	_restoring_scroll = true
	filtered_rounds.clear()
	var index := 0
	for i in range(_history.size() - 1, -1, -1):
		var r: Dictionary = _history[i]
		if not _matches(r): continue
		if index >= HISTORY_CAP: break
		var round_id := int(r.round)
		filtered_rounds.append(round_id)
		var expanded := expanded_round == round_id
		var origin := _tr("模型", "Model") if r.model else _tr("離線", "Offline")
		var arrow := "−" if expanded else "+"
		var row_text := _tr("%s 第%d季 · %s · %s · %s｜收+%d 潮−%d 援%d｜糧倉 %d:%d→%d:%d", "%s S%d · %s · %s · %s | harvest +%d spoil −%d aid %d | stocks %d:%d→%d:%d") % [arrow, round_id, _village(int(r.donor)), origin, _choice(str(r.choice)), int(r.harvest), int(r.spoiled), int(r.gift), int(r.stock_before[0]), int(r.stock_before[1]), int(r.stock_after[0]), int(r.stock_after[1])]
		_row_buttons[index].text = row_text
		_row_buttons[index].tooltip_text = row_text + "\n" + _tr("糧倉數字依西谷：東谷順序；點選展開詳情。", "Stock order is West:East. Click to expand details.")
		_row_details[index].text = _tr("決策：%s｜收成 +%d｜鄰村受潮 −%d\n援助 %d｜糧倉 %d:%d → %d:%d（西:東）", "Decision: %s | Harvest +%d | neighbour spoilage −%d\nAid %d | Stores %d:%d → %d:%d (West:East)") % [_choice(str(r.choice)), int(r.harvest), int(r.spoiled), int(r.gift), int(r.stock_before[0]), int(r.stock_before[1]), int(r.stock_after[0]), int(r.stock_after[1])]
		_row_details[index].visible = expanded
		rows.get_child(index).show()
		index += 1
	for i in range(index, HISTORY_CAP):
		_row_buttons[i].text = ""
		_row_details[i].text = ""
		_row_details[i].hide()
		rows.get_child(i).hide()
	_empty.visible = index == 0
	_empty.text = _tr("尚無符合的收成紀錄。", "No matching harvest records.")
	_update_count()
	_restore_scroll(anchor)

func _agent_summary(id: int, ai: Dictionary, compact := true) -> String:
	for agent: Dictionary in ai.get("agents", []):
		if agent.id.kind != "tribe" or int(agent.id.id) != id: continue
		if not agent.get("external", false): break
		var activity := _tr("思考中", "Deciding") if agent.get("thinking", false) else _tr("已配置", "Configured")
		if not compact:
			return str(agent.get("profile", "")) + " · " + activity + " · " + BudgetDisplay.agent_usage(app, agent)
		if agent.get("paused", false):
			activity = _tr("已暫停", "Paused")
			var reason_code := str(agent.get("pause_reason", ""))
			var reason := BudgetDisplay.reason(app, reason_code)
			if not app.chinese:
				match reason_code:
					"agent_budget": reason = "agent limit"
					"profile_budget": reason = "profile limit"
					"session_budget": reason = "session limit"
			if not reason.is_empty(): activity += ": " + reason
		var used := int(agent.get("used_attempts", 0))
		var limited := int(agent.get("limited_attempts", used))
		var limit := int(agent.get("attempt_budget", 0))
		var usage: String
		if agent.get("unlimited", false):
			usage = _tr("%d 次 · 不限次數", "%d calls · Unlimited") % used
		elif used == limited:
			usage = _tr("%d／%d 次（有限）", "%d/%d calls") % [limited, limit]
		else:
			usage = _tr("已用 %d · 有限 %d／%d", "%d used · %d/%d capped") % [used, limited, limit]
		# Keep state, quota and pause cause ahead of an arbitrary alias;
		# the full untruncated summary is also the label's tooltip.
		return activity + " · " + usage + " · " + str(agent.get("profile", ""))
	return _tr("離線規則", "Offline rules")

func refresh_sim(view: Dictionary, ai: Dictionary) -> void:
	var active: bool = view.get("valley") is Dictionary and not app.tutorial_active and view.get("tribes", []).size() >= 2
	if not active:
		if _eligible:
			_history.clear()
			_render_rows({})
		_eligible = false
		_world_key = ""
		hide()
		return
	var world_key := "%d:%d" % [app.world.get_instance_id(), app.debug_world_generation]
	var changed := world_key != _world_key
	_eligible = true
	if changed:
		_world_key = world_key
		filter_key = "all"
		following = true
		wide = false
		expanded_round = -1
		_history.clear()
		show()
		_resize()
	var language_changed: bool = _language != app.chinese
	if language_changed: _localize()
	var valley: Dictionary = view.valley
	var history: Array = valley.history
	var tick := int(view.tick)
	var donor := floori(tick / 60.0) % 2 + 1
	var balance := int(valley.balance)
	var ledger := _tr("人情帳：平衡", "Favour ledger: balanced") if balance == 0 else _tr("%s 已多給 %d 糧", "%s has given %d more") % [_village(1 if balance > 0 else 2), absi(balance)]
	var west: Dictionary = view.tribes[0]
	var east: Dictionary = view.tribes[1]
	var summary_text := _tr("下次收成 %d Tick · %s｜%s\n西谷 %d 人 · 糧 %d｜%s\n東谷 %d 人 · 糧 %d｜%s", "Harvest in %d ticks · %s | %s\nWest %d · food %d | %s\nEast %d · food %d | %s") % [60 - tick % 60, _village(donor), ledger, int(west.members), int(west.economy.stock.food), _agent_summary(1, ai), int(east.members), int(east.economy.stock.food), _agent_summary(2, ai)]
	if summary.text != summary_text:
		summary.text = summary_text
	var summary_tooltip := _tr("下次收成 %d Tick · %s｜%s\n西谷 %d 人 · 糧 %d｜%s\n東谷 %d 人 · 糧 %d｜%s", "Harvest in %d ticks · %s | %s\nWest %d living · food %d | %s\nEast %d living · food %d | %s") % [60 - tick % 60, _village(donor), ledger, int(west.members), int(west.economy.stock.food), _agent_summary(1, ai, false), int(east.members), int(east.economy.stock.food), _agent_summary(2, ai, false)]
	if summary.tooltip_text != summary_tooltip:
		summary.tooltip_text = summary_tooltip
	if changed or language_changed or history != _history:
		var anchor := _capture_anchor() if not changed else {}
		_history = history.duplicate(true)
		_render_rows(anchor)
		_update_buttons()
