extends VBoxContainer
const CrisisDisplay = preload("res://valley_crisis_display.gd")
const BudgetDisplay = preload("res://ai_budget_display.gd")
## All amounts and recorded outcomes come from the native simulation.
var app: Control
var picks: Array[OptionButton] = []
var aliases: Array[String] = []
var profile_names := {}
var start: Button
var guide: Label
var story: Label

func setup(owner: Control, world_pane: Container) -> void:
	app = owner
	app._panel_heading(world_pane, app._tr("雙谷糧約", "The Two-Valley Compact"))
	guide = app._panel_hint(world_pane, app._tr("暫停並切到上帝模式。兩村各選一個模型，或先看離線版。外部連線請先在「更多 → AI」新增。", "Pause in God mode. Choose a model per village or watch offline. Add external profiles in More → AI first."))
	for side in range(2):
		var row: HBoxContainer = app._row(world_pane)
		row.add_child(app._label(_village(side + 1), 14, app.MINT))
		var pick: OptionButton = app._options(row, [], "ValleyProfile%d" % side)
		pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		picks.append(pick)
	start = app._button(app._tr("開新世界並旁觀", "Start a new world and watch"), _start, "StartValley")
	start.tooltip_text = app._tr("替換目前未儲存的世界；不覆蓋存檔。每個有限模式代理最多 8 次請求；已確認的不限自架連線不受次數限制。", "Replaces the unsaved world, not your saves. Up to 8 attempts per limited agent; confirmed unlimited self-hosted profiles are exempt.")
	world_pane.add_child(start)
	app._panel_heading(self, app._tr("雙谷糧約 · 概況", "Two-Valley overview"))
	add_child(app._button(app._tr("觀察手札", "Field notes"), func(): app.valley_journal.toggle(), "ValleyJournalToggle"))
	story = app._panel_hint(self, "")
	story.name = "ValleyJournal"
	hide()

func _village(id: int) -> String:
	return app._tr("西谷", "West") if id == 1 else app._tr("東谷", "East")

func _choice(raw: String) -> String:
	match raw:
		"share": return app._tr("分享餘糧", "Share surplus")
		"reciprocate": return app._tr("有欠才還", "Repay favours")
		"keep": return app._tr("留糧自保", "Keep reserves")
		_: return app._tr("未知糧約", "Unknown pledge")

func _start() -> void:
	if app.tutorial_active or app.mode != app.Mode.GOD or not app.paused:
		return
	var chosen: Array[String] = []
	for pick in picks:
		if pick.selected < 0 or pick.selected >= aliases.size():
			return
		chosen.append(aliases[pick.selected])
	if not app.world.begin_valley_demo():
		return
	complete_start(chosen)

func complete_start(chosen: Array[String]) -> void:
	app._after_world_change()
	var failed := false
	for i in range(2):
		var err: String = app.world.configure_ai_agent(0, i + 1, chosen[i], 60, 8)
		failed = failed or not err.is_empty()
	app.world_title_code = "valley"
	app._sync_autosave_note()
	app._set_mode(app.Mode.OBSERVER)
	app._show_hud_section("observe")
	var camps: Array = app.ui_snapshot.tribes
	var center := Vector2i(roundi((float(camps[0].x) + float(camps[1].x)) / 2.0), roundi((float(camps[0].y) + float(camps[1].y)) / 2.0))
	app.world_atlas.focus_tile(center, true, 22.0)
	app._set_paused(false)
	app.message = app._tr("代理指派未完成，未接上的村落採離線規則。", "An assignment failed; unassigned villages use offline rules.") if failed else app._tr("觀察開始。每 60 Tick 收成一次，只請收成村決定糧約；逾期採離線規則。", "Each 60-tick harvest asks only its donor; late proposals use offline rules.")
	app._update_readout()

func refresh_profiles(ai: Dictionary) -> void:
	var next: Array[String] = ["local"]
	var names := {"local": app._tr("離線規則", "Offline rules")}
	for profile: Dictionary in ai.get("profiles", []):
		var alias := str(profile.get("id", ""))
		next.append(alias)
		names[alias] = "%s · %s" % [alias, str(profile.get("model", ""))] + (" · " + BudgetDisplay.unlimited_label(app) if profile.get("unlimited", false) else "")
	if next != aliases or names != profile_names:
		for pick in picks:
			var old := aliases[pick.selected] if pick.selected >= 0 and pick.selected < aliases.size() else "local"
			pick.clear()
			for alias in next:
				pick.add_item(names[alias])
			pick.select(maxi(0, next.find(old)))
		aliases = next
		profile_names = names

func refresh_sim(view: Dictionary, ai: Dictionary) -> void:
	refresh_profiles(ai)
	var names := profile_names
	start.disabled = app.tutorial_active or app.mode != app.Mode.GOD or not app.paused
	visible = view.get("valley") is Dictionary and not app.tutorial_active
	if not visible:
		return
	var tick := int(view.tick)
	var due := 60 - tick % 60
	var valley: Dictionary = view.valley
	var lines := PackedStringArray()
	var donor := floori(tick / 60.0) % 2 + 1
	lines.append(app._tr("距下次收成 %d Tick · 輪到%s", "Next harvest in %d ticks · %s") % [due, _village(donor)])
	for side in range(2):
		var camp: Dictionary = view.tribes[side]
		var label: String = names.local
		for agent: Dictionary in ai.get("agents", []):
			if agent.id.kind == "tribe" and int(agent.id.id) == side + 1 and agent.external:
				label = str(names.get(agent.get("profile", ""), "?"))
				# The usage text already carries the exact budget-mode label.
				if agent.get("unlimited", false):
					label = label.trim_suffix(" · " + BudgetDisplay.unlimited_label(app))
				if agent.paused:
					label += app._tr("（已暫停）", " (paused)")
				elif agent.thinking:
					label += app._tr("（決策中）", " (deciding)")
				label += " · " + BudgetDisplay.agent_usage(app, agent)
		lines.append(app._tr("%s｜%d 人 · 糧 %d｜%s", "%s | %d living · food %d | %s") % [_village(side + 1), int(camp.members), int(camp.economy.stock.food), label])
	var balance := int(valley.balance)
	if balance != 0:
		lines.append(app._tr("人情帳：%s 已多給 %d 糧", "Favour ledger: %s has given %d more") % [_village(1 if balance > 0 else 2), absi(balance)])
	var crisis: String = CrisisDisplay.summary(app, view)
	if not crisis.is_empty(): lines.append(crisis)
	var records: Array = valley.get("crisis_history", [])
	if not records.is_empty(): lines.append(CrisisDisplay.record(app, records.back()))
	var adaptation: String = app.ai_panel.learning_summary(ai)
	if not adaptation.is_empty(): lines.append(adaptation)
	story.text = "\n".join(lines)
