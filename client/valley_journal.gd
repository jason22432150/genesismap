extends PanelContainer
## Read-only journal in a separate fixed right host. Content minima do not
## drive the map layout. Chronological records come only from Rust.
const Shell = preload("res://hud_shell.gd")
const CrisisDisplay = preload("res://valley_crisis_display.gd")
const BudgetDisplay = preload("res://ai_budget_display.gd")
const HISTORY_CAP := 12
var app: Control
var scroll: ScrollContainer
var rows: VBoxContainer
var summary: Label
var _summary_scroll: ScrollContainer
var _top_host: ScrollContainer
var _filters_host: ScrollContainer
var _body: VBoxContainer
var _top: HFlowContainer
var _filters: HFlowContainer
var _summary_layout_pending := false
var _compact_rows := false
var _row_frames: Array[PanelContainer]=[]
var _event_cards: Array[PanelContainer]=[]
var filter_key := "all"
var following := true
var wide := false
var filtered_rounds: Array[int] = []
var expanded_round := -1
var _history: Array = []
var _row_buttons: Array[Button] = []
var _row_details: Array[Label] = []
var _row_locators: Array[Button] = []
var _row_seasons: Array[Label] = []
var _row_badges: Array[Label] = []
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
var _detached := false
var _scroll_revision := 0

func setup(owner: Control) -> void:
	app = owner
	name = "ValleyJournalDockPanel"
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	add_theme_stylebox_override("panel", Shell.panel_style())
	var body: VBoxContainer = app._column(self)
	_body = body
	body.add_theme_constant_override("separation", 4)
	_top_host=ScrollContainer.new()
	_top_host.name="JournalTitleScroll"
	_top_host.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_top_host.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_top_host.follow_focus=true
	body.add_child(_top_host)
	var top := HFlowContainer.new()
	top.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_top = top
	top.add_theme_constant_override("h_separation", 4)
	top.add_theme_constant_override("v_separation", 3)
	_top_host.add_child(top)
	_title = app._label("", 20, Shell.INK)
	_title.theme_type_variation = "HudHeading"
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	top.add_child(_title)
	_dock = _button(top, "ValleyJournalDock", func(): set_wide(false))
	_wide_button = _button(top, "ValleyJournalWide", func(): set_wide(true))
	_close_button = _button(top, "ValleyJournalClose", close)
	# On an unusually short/wide-split window, cap only the summary
	# viewport, not the text or the season list. Normal layouts show the
	# entire header without an extra scrollbar.
	_summary_scroll = ScrollContainer.new()
	_summary_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_summary_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_summary_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(_summary_scroll)
	summary = app._panel_hint(_summary_scroll, "")
	summary.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	summary.name = "ValleyJournalSummary"
	# Status and quota are important information, not decorative text.
	# Wrap to the actual host width (including detached/narrow layouts).
	summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	_filters_host=ScrollContainer.new()
	_filters_host.name="JournalFilterScroll"
	_filters_host.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_filters_host.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_filters_host.follow_focus=true
	body.add_child(_filters_host)
	var filters := HFlowContainer.new()
	filters.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_filters = filters
	filters.add_theme_constant_override("h_separation", 4)
	filters.add_theme_constant_override("v_separation", 3)
	_filters_host.add_child(filters)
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
		var compact_row := StyleBoxFlat.new()
		compact_row.bg_color = Color.TRANSPARENT
		compact_row.content_margin_top = 1
		compact_row.content_margin_bottom = 1
		frame.add_theme_stylebox_override("panel", compact_row)
		rows.add_child(frame)
		_row_frames.append(frame)
		var layout := HBoxContainer.new()
		layout.add_theme_constant_override("separation", 4)
		frame.add_child(layout)
		var rail := HBoxContainer.new()
		rail.name = "TimelineRail%d" % i
		rail.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rail.add_theme_constant_override("separation", 0)
		layout.add_child(rail)
		var season: Label = app._label("", 13, Shell.INK)
		season.theme_type_variation = "HudHeading"
		season.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		season.name = "TimelineSeason%d" % i
		season.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		rail.add_child(season)
		_row_seasons.append(season)
		var stem := Control.new()
		stem.size_flags_vertical = Control.SIZE_EXPAND_FILL
		stem.custom_minimum_size = Vector2(13, 12)
		stem.mouse_filter = Control.MOUSE_FILTER_IGNORE
		rail.add_child(stem)
		stem.draw.connect(func():
			var x := stem.size.x * 0.5
			stem.draw_line(Vector2(x, 10), Vector2(x, stem.size.y), Shell.FIELD_LINE.darkened(0.3), 1.5)
			stem.draw_circle(Vector2(x, 10), 4.0, Shell.GOLD))
		stem.resized.connect(stem.queue_redraw)
		var event_card := PanelContainer.new()
		event_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var event_style := StyleBoxFlat.new()
		event_style.bg_color = Shell.CARD
		event_style.set_corner_radius_all(8)
		event_style.content_margin_left = 4
		event_style.content_margin_right = 2
		event_style.content_margin_top = 2
		event_style.content_margin_bottom = 2
		event_card.add_theme_stylebox_override("panel", event_style)
		layout.add_child(event_card)
		_event_cards.append(event_card)
		var event_body := HBoxContainer.new()
		event_body.add_theme_constant_override("separation", 3)
		event_card.add_child(event_body)
		var row: VBoxContainer = app._column(event_body)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", 0)
		var badge: Label = app._label("", 13, Shell.SOFT)
		badge.name = "TimelineBadge%d" % i
		badge.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		badge.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		badge.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		event_body.add_child(badge)
		event_body.move_child(badge, 0)
		_row_badges.append(badge)
		var entry := _button(row, "ValleyJournalRow%d" % i, _expand.bind(i))
		entry.alignment = HORIZONTAL_ALIGNMENT_LEFT
		entry.add_theme_font_override("font", Shell._font(true))
		# The card is the visual surface, not a second outlined button.
		# Retain keyboard focus and the usual hover/press feedback.
		for state_name in ["normal", "hover", "pressed", "hover_pressed", "disabled"]:
			var surface := entry.get_theme_stylebox(state_name).duplicate() as StyleBoxFlat
			surface.set_border_width_all(0)
			surface.set_corner_radius_all(5)
			surface.bg_color = Color.TRANSPARENT if state_name in ["normal","disabled"] else Shell.HOVER
			entry.add_theme_stylebox_override(state_name,surface)
		# Fit the full season summary to the row's real width rather
		# than silently clipping the stock and aid details.
		entry.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		entry.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		entry.clip_text = false
		entry.custom_minimum_size.y = 30
		entry.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_row_buttons.append(entry)
		var detail: Label = app._panel_hint(row, "")
		detail.hide()
		_row_details.append(detail)
		var locate := _button(row, "ValleyJournalLocate%d" % i, _locate_season.bind(i))
		locate.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
		locate.hide()
		row.move_child(locate,detail.get_index()) # Keep the action above long numerical details.
		_row_locators.append(locate)
		frame.hide()
	_empty = app._panel_hint(body, "")
	_empty.hide()
	scroll.get_v_scroll_bar().value_changed.connect(_scroll_changed)
	scroll.gui_input.connect(_scroll_input)
	scroll.get_v_scroll_bar().gui_input.connect(_scroll_input)
	for control in [body, top, filters, _top_host, _filters_host, summary, _row_buttons[0]]:
		control.resized.connect(_queue_summary_layout)
		control.minimum_size_changed.connect(_queue_summary_layout)
	_localize()
	_queue_summary_layout()
	hide()

func _queue_summary_layout() -> void:
	if _summary_layout_pending: return
	_summary_layout_pending = true
	_layout_summary.call_deferred()

func _layout_summary() -> void:
	_summary_layout_pending = false
	if not is_instance_valid(_body) or _body.size.y <= 0: return
	_update_count()
	# A short desktop keeps six complete large-text seasons. Reduce only
	# decorative outer padding, never the user's type size or text wrapping.
	var compact:=get_window().size.y<800
	if compact!=_compact_rows:
		_compact_rows=compact
		rows.add_theme_constant_override("separation",3 if compact else 4)
		for frame in _row_frames:
			var frame_style:=frame.get_theme_stylebox("panel").duplicate() as StyleBoxFlat
			frame_style.content_margin_top=0 if compact else 1
			frame_style.content_margin_bottom=0 if compact else 1
			frame.add_theme_stylebox_override("panel",frame_style)
		for card in _event_cards:
			var card_style:=card.get_theme_stylebox("panel").duplicate() as StyleBoxFlat
			card_style.content_margin_top=1 if compact else 2
			card_style.content_margin_bottom=1 if compact else 2
			card.add_theme_stylebox_override("panel",card_style)
	var extended: bool=app.hud_font_size>app.HUD_DEFAULT_FONT_SIZE
	for host: ScrollContainer in [_top_host,_filters_host]:
		host.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if extended else ScrollContainer.SCROLL_MODE_DISABLED
		var one_row:=0.0
		if extended:
			for child in host.get_child(0).get_children():
				if child is Control and child.visible: one_row=maxf(one_row,child.get_combined_minimum_size().y)
		host.custom_minimum_size.y=one_row
	var row_height := 60.0
	if _row_buttons[0].is_visible_in_tree():
		# Reserve at least one complete collapsed season's text, with the
		# existing surrounding Panel margins; details can still scroll.
		var first := rows.get_child(0) as PanelContainer
		row_height = maxf(row_height, maxf(_row_buttons[0].get_combined_minimum_size().y, _row_badges[0].get_combined_minimum_size().y) + first.get_theme_stylebox("panel").get_minimum_size().y + 4.0)
	var empty_height := _empty.get_combined_minimum_size().y if _empty.visible else 0.0
	var gaps := float(_body.get_theme_constant("separation")) * (4 if _empty.visible else 3)
	var available := _body.size.y - _top_host.size.y - _filters_host.size.y - empty_height - gaps - row_height
	# Prefer one full season over a fixed header viewport when large
	# text and a very short window leave less than 44px. The header
	# text remains scrollable and its tooltip remains complete.
	var header_min:=16.0
	if extended:
		var line: float=summary.get_theme_font("font").get_height(summary.get_theme_font_size("font_size"))
		var room:=_body.size.y-_top_host.size.y-_filters_host.size.y-empty_height-gaps-60.0
		header_min=minf(line,maxf(16.0,room))
	var wanted := minf(summary.get_combined_minimum_size().y, maxf(header_min, available))
	if absf(_summary_scroll.custom_minimum_size.y - wanted) > 0.5:
		_summary_scroll.custom_minimum_size.y = wanted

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
	var caption:=(_tr("手札 %d／%d","Notes %d / %d") if size.x>0 and size.x<430 else _tr("觀察手札 %d／%d","Field notes %d / %d")) % [filtered_rounds.size(),_history.size()]
	if _title.text!=caption: _title.text=caption
	_title.tooltip_text = _tr("顯示 %d／%d 筆 · 最新在上（保留最近 12 筆）", "%d / %d records · Newest first (last 12 retained)") % [filtered_rounds.size(), _history.size()]

func _localize() -> void:
	_language = app.chinese
	_update_count()
	_dock.text = _tr("並排", "Split")
	_wide_button.text = _tr("加寬", "Wide")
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
	_dock.visible = not _detached
	_wide_button.visible = not _detached
	_follow_button.text = _tr("跟隨開", "Follow on") if following else _tr("跟隨停", "Follow off")
	_follow_button.tooltip_text = _tr("有新收成時自動回最新；向下瀏覽時暫停。", "Follow new harvests at the top; scrolling older pauses follow.")

func set_detached(value: bool) -> void:
	_detached = value
	_update_buttons()

func eligible() -> bool:
	return _eligible

func toggle() -> void:
	if not _eligible: return
	if visible:
		close()
	else:
		show()
		if following: jump_latest()

func close() -> void:
	hide()

func set_wide(value: bool) -> void:
	if wide == value: return
	var anchor := _capture_anchor()
	wide = value
	_update_buttons()
	app._sync_observation_layout()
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
		"keep": return _tr("留糧自保", "Keep reserves")
		_: return _tr("未知糧約", "Unknown pledge")

func _matches(record: Dictionary) -> bool:
	var crisis: Dictionary = record.get("crisis", {})
	match filter_key:
		"model": return bool(record.model) or (not crisis.is_empty() and bool(crisis.model))
		"local": return not bool(record.model) or (not crisis.is_empty() and not bool(crisis.model))
		"aid": return int(record.gift) > 0
		_: return true

func _expand(index: int) -> void:
	if index >= filtered_rounds.size(): return
	var anchor := _capture_anchor()
	var round_id := filtered_rounds[index]
	expanded_round = -1 if expanded_round == round_id else round_id
	_render_rows(anchor)

# Use recorded choices and settled effects, never a guessed model motive.
func _council_story(r: Dictionary) -> String:
	var actor := _village(int(r.donor))
	var receiver := _village(3 - int(r.donor))
	var event: String
	var consequence: String
	var gift := int(r.gift)
	var choice := str(r.choice)
	if gift > 0:
		event = _tr("%s援助%s", "%s aided %s") % [actor, receiver]
		consequence = _tr("%s獲糧%d", "%s +%d food") % [receiver, gift]
	elif choice == "keep":
		event = _tr("%s選擇留糧", "%s kept reserves") % actor
		consequence = _tr("未轉移糧食", "No food moved")
	else:
		event = _tr("%s未贈糧", "%s gave no aid") % actor
		consequence = _tr("未轉移糧食", "No food moved")
	var reason_text: String
	if bool(r.model):
		reason_text = _tr("動機未知", "Motive unknown")
	else:
		match choice:
			"share": reason_text = _tr("分享規則", "Share rule")
			"reciprocate": reason_text = _tr("互惠規則", "Repay rule")
			"keep": reason_text = _tr("留糧規則", "Reserve rule")
			_: reason_text = _tr("規則未知", "Rule unknown")
	# The rule is known, but the record doesn't individually identify why
	# an attempted voluntary gift became zero (capacity, reserves, debt).
	return event + "\n" + reason_text + " · " + consequence

func _crisis_story(r: Dictionary) -> String:
	var actor := _village(int(r.actor))
	var event: String
	var consequence: String
	var condition := CrisisDisplay.reason(app, str(r.reason))
	match str(r.outcome):
		"success":
			event = _tr("爭糧成功", "Raid succeeded")
			consequence = _tr("獲糧%d、互信受損", "+%d food, trust strained") % int(r.transferred)
			condition = _tr("缺糧", "Shortage")
		"failed":
			event = _tr("爭糧失敗", "Raid failed")
			consequence = _tr("無轉移、互信受損", "No food moved, trust strained")
			condition = _tr("缺糧", "Shortage")
		"averted":
			event = _tr("危機取消", "Raid averted")
			consequence = _tr("未轉移糧食", "No food moved")
		"abstained":
			event = _tr("不採取危機行動", "Abstained")
			consequence = _tr("未轉移糧食", "No food moved")
			condition = _tr("動機未知", "Motive unknown") if bool(r.model) else _tr("離線決策", "Offline choice")
		_:
			event = _tr("未知危機結果", "Unknown crisis outcome")
			consequence = _tr("影響未確認", "Impact unknown")
	return actor + " " + event + "\n" + condition + " · " + consequence

# Council/crisis records identify villages, not historical coordinates.
# Prefer the recorded actor, then the other participant if still present.
func _season_target(record: Dictionary) -> int:
	var crisis: Dictionary=record.get("crisis",{})
	var actor:=int(crisis.get("actor",record.get("donor",0)))
	for id in [actor,3-actor]:
		if id not in [1,2]: continue
		for tribe: Dictionary in app.ui_snapshot.get("tribes",[]):
			if int(tribe.id)==id and tribe.has("x") and tribe.has("y"): return id
	return 0

func _locate_season(index: int) -> void:
	if index<0 or index>=filtered_rounds.size() or not _row_locators[index].is_visible_in_tree(): return
	if expanded_round!=filtered_rounds[index] or not app.has_method("_locate_event_evidence"): return
	for record: Dictionary in _history:
		if int(record.round)==expanded_round:
			var target:=_season_target(record)
			if target>0: app._locate_event_evidence("tribe",target,"journal")
			return

func _update_locator(index: int, record: Dictionary, expanded: bool) -> void:
	var locate:=_row_locators[index]
	var target:=_season_target(record)
	var caption:=_tr("定位目前村落：%s","Locate current village: %s") % _village(target) if target>0 else _tr("無可定位的村落","No locatable village")
	if locate.text!=caption: locate.text=caption
	locate.tooltip_text=_tr("村落目前位置；原生紀事未記錄事發座標。","Current village, not an event-site coordinate.")
	locate.disabled=target==0
	locate.visible=expanded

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
		var complete_text := row_text
		var crisis: Dictionary = r.get("crisis", {})
		var crisis_text := CrisisDisplay.record(app, crisis) if not crisis.is_empty() else ""
		var council_story := _council_story(r)
		var event_story := _crisis_story(crisis) if not crisis.is_empty() else council_story
		row_text = _tr("%s 第%d季 %s", "%s S%d %s") % [arrow, round_id, event_story]
		var season := _row_seasons[index]
		season.text = str(round_id)
		season.tooltip_text = _tr("第%d季", "Season %d") % round_id
		var badge := _row_badges[index]
		badge.text = origin
		var badge_color := Color("#554773") if bool(r.model) else Color("#3B6049")
		if not crisis.is_empty():
			if bool(crisis.model) != bool(r.model):
				badge.text = _tr("混合", "Mixed")
			badge.text += "\n" + _tr("危機", "Crisis")
			badge_color = Color("#765C35")
		elif int(r.gift) > 0:
			badge.text += "\n" + _tr("援助", "Aid")
			badge_color = Color("#2C6478")
		var badge_style := StyleBoxFlat.new()
		badge_style.bg_color = badge_color
		badge_style.content_margin_left = 5
		badge_style.content_margin_right = 5
		badge_style.content_margin_top = 2
		badge_style.content_margin_bottom = 2
		badge_style.set_corner_radius_all(5)
		badge.add_theme_color_override("font_color", Shell.INK)
		badge.add_theme_stylebox_override("normal", badge_style)
		badge.tooltip_text = badge.text
		if not crisis.is_empty():
			badge.tooltip_text += "\n" + _tr("糧約：%s｜危機：%s", "Pledge: %s | Crisis: %s") % [origin,_tr("模型","Model") if bool(crisis.model) else _tr("離線","Offline")]
		if not crisis_text.is_empty():
			complete_text += "\n" + crisis_text
		_row_buttons[index].text = row_text
		_row_buttons[index].tooltip_text = event_story + "\n" + complete_text + "\n" + _tr("糧倉數字依西谷：東谷順序；點選展開詳情。", "Stock order is West:East. Click to expand details.")
		_row_details[index].text = _tr("決策：%s｜收成 +%d｜鄰村受潮 −%d\n援助 %d｜糧倉 %d:%d → %d:%d（西:東）", "Decision: %s | Harvest +%d | neighbour spoilage −%d\nAid %d | Stores %d:%d → %d:%d (West:East)") % [_choice(str(r.choice)), int(r.harvest), int(r.spoiled), int(r.gift), int(r.stock_before[0]), int(r.stock_before[1]), int(r.stock_after[0]), int(r.stock_after[1])]
		_row_details[index].text = council_story + "\n" + _tr("糧約來源：%s", "Pledge source: %s") % origin + "\n" + _row_details[index].text
		if bool(r.model):
			_row_details[index].text += "\n" + _tr("模型具體動機未記錄。", "The model's specific motive was not recorded.")
		elif int(r.gift) == 0 and str(r.choice) in ["share","reciprocate"]:
			_row_details[index].text += "\n" + _tr("本季未贈糧的具體原因未記錄。", "The exact cause of zero aid was not recorded.")
		if not crisis_text.is_empty():
			_row_details[index].text += "\n" + crisis_text + _tr("｜糧倉 %d:%d → %d:%d", " | stores %d:%d → %d:%d") % [int(crisis.stock_before[0]), int(crisis.stock_before[1]), int(crisis.stock_after[0]), int(crisis.stock_after[1])]
		if not crisis.is_empty() and bool(crisis.model):
			_row_details[index].text += "\n" + _tr("危機模型的具體動機未記錄；缺糧等為原生結算條件。", "The crisis model's motive was not recorded; shortage and other conditions are native settlement evidence.")
		_update_locator(index,r,expanded)
		_row_details[index].visible = expanded
		rows.get_child(index).show()
		index += 1
	for i in range(index, HISTORY_CAP):
		_row_buttons[i].text = ""
		_row_buttons[i].tooltip_text = ""
		_row_seasons[i].text = ""
		_row_seasons[i].tooltip_text = ""
		_row_badges[i].text = ""
		_row_badges[i].tooltip_text = ""
		_row_details[i].text = ""
		_row_details[i].hide()
		_row_locators[i].hide()
		_row_locators[i].disabled=true
		rows.get_child(i).hide()
	_empty.visible = index == 0
	_empty.text = _tr("尚無符合的收成紀錄。", "No matching harvest records.")
	_update_count()
	_queue_summary_layout()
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
		app._sync_observation_layout()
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
		app._on_valley_journal_enter()
		show()
		app._sync_observation_layout()
	var language_changed: bool = _language != app.chinese
	if language_changed: _localize()
	var valley: Dictionary = view.valley
	var history: Array = valley.history.duplicate(true)
	var crises: Array = valley.get("crisis_history", [])
	for record: Dictionary in history:
		for crisis: Dictionary in crises:
			if int(record.round) == int(crisis.round):
				record.crisis = crisis
	var tick := int(view.tick)
	var donor := floori(tick / 60.0) % 2 + 1
	var balance := int(valley.balance)
	var ledger := _tr("人情帳：平衡", "Favour ledger: balanced") if balance == 0 else _tr("%s 已多給 %d 糧", "%s has given %d more") % [_village(1 if balance > 0 else 2), absi(balance)]
	var west: Dictionary = view.tribes[0]
	var east: Dictionary = view.tribes[1]
	var summary_text := _tr("下次收成 %d Tick · %s｜%s\n西谷｜%s\n東谷｜%s", "Harvest in %d ticks · %s | %s\nWest | %s\nEast | %s") % [60 - tick % 60, _village(donor), ledger, _agent_summary(1, ai), _agent_summary(2, ai)]
	var mandates: Array = valley.get("mandates", [])
	var pending := ""
	if mandates.size() >= donor and mandates[donor - 1] is Dictionary:
		var mandate: Dictionary = mandates[donor - 1]
		if int(mandate.round) == floori(tick / 60.0) + 1:
			pending = _tr("糧約 · %s：%s 已登記／未結算", "Pledge · %s: %s recorded / not settled") % [_village(donor), _choice(str(mandate.choice))]
	if not pending.is_empty(): summary_text += "\n" + pending
	var crisis_summary: String = CrisisDisplay.summary(app, view)
	if CrisisDisplay.active(view) and not crisis_summary.is_empty(): summary_text += "\n" + crisis_summary
	var adaptation: String = app.ai_panel.learning_summary(ai)
	if not adaptation.is_empty(): summary_text += "\n" + adaptation
	if summary.text != summary_text:
		summary.text = summary_text
		_queue_summary_layout()
	var summary_tooltip := _tr("下次收成 %d Tick · %s｜%s\n西谷 %d 人 · 糧 %d｜%s\n東谷 %d 人 · 糧 %d｜%s", "Harvest in %d ticks · %s | %s\nWest %d living · food %d | %s\nEast %d living · food %d | %s") % [60 - tick % 60, _village(donor), ledger, int(west.members), int(west.economy.stock.food), _agent_summary(1, ai, false), int(east.members), int(east.economy.stock.food), _agent_summary(2, ai, false)]
	if not pending.is_empty(): summary_tooltip += "\n" + pending
	if not crisis_summary.is_empty(): summary_tooltip += "\n" + crisis_summary
	if not adaptation.is_empty(): summary_tooltip += "\n" + adaptation
	if summary.tooltip_text != summary_tooltip:
		summary.tooltip_text = summary_tooltip
	if changed or language_changed or history != _history:
		var anchor := _capture_anchor() if not changed else {}
		_history = history.duplicate(true)
		_render_rows(anchor)
		_update_buttons()
	else:
		# An unchanged retained event still may lose a current participant.
		for i in filtered_rounds.size():
			for record: Dictionary in _history:
				if int(record.round)==filtered_rounds[i]:
					_update_locator(i,record,expanded_round==filtered_rounds[i])
					break
