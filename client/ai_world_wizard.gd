extends ColorRect
## Explicit human-only setup. Existing game profile and simulation rules remain authoritative.
const BudgetDisplay = preload("res://ai_budget_display.gd")
const Shell = preload("res://hud_shell.gd")
const LocalAIPreset = preload("res://local_ai_preset.gd")
var app: Control
var step := 0
var scenario := 0
var pages: Array[VBoxContainer] = []
var panel: PanelContainer
var scroll: ScrollContainer
var heading: Label
var feedback: Label
var preset_hint: Label
var env_source: OptionButton
var _env_source_label: Label
var _env_sources: Array[Dictionary]=[]
var _preset_roles_id := ""
var summary: Label
var scenario_pick: OptionButton
var quick_start: Button
var _quick_offline := false
var existing_pick: OptionButton
var existing_note: Label
var reuse_profile: Button
var _existing_options: Dictionary = {}
var batch_scope: OptionButton
var batch_profile: OptionButton
var batch_apply: Button
var batch_feedback: Label
var _batch_source_id := ""
var _batch_scope_id := 0
var _batch_applied := 0
const SCENARIO_STEP := 0
const MAP_STEP := 1
const VILLAGE_STEP := 2
const CONNECTION_STEP := 3
const ASSIGNMENT_STEP := 4
const CONFIRM_STEP := 5
var map_pick: OptionButton
var map_size: OptionButton
var map_seed: LineEdit
var map_custom: VBoxContainer
var map_note: Label
var seed_feedback: Label
var villages_box: VBoxContainer
var village_note: Label
var species_picks: Array[OptionButton] = []
var population_picks: Array[SpinBox] = []
var finish_feedback: Label
var alias: LineEdit
var address: LineEdit
var model: LineEdit
var key: LineEdit
var requires_key: CheckButton
var tailnet: CheckButton
var llama: CheckButton
var unlimited_local: CheckButton
var _unlimited_identity: Array = []
var catalog: OptionButton
var probe_button: Button
var save_button: Button
var endpoint_label: Label
var roles_box: VBoxContainer
var role_picks: Array[OptionButton] = []
var role_ids: Array[String] = []
var available := {}
var role_caption: Array[String] = []
var budget: SpinBox
var next: Button
var back: Button
var cancel: Button
var finish: Button
var _draft_rev := 0
var _probe_rev := -1
var _busy := false
var _probe_world: Object
var _tested_models: Array = []
var _created_id := ""
var _created_endpoint := ""
var _created_model := ""
var _key_needed := false
var _active_generation := 0
var _outside_focus := {}
var _return_focus: WeakRef
var _cancel_view: Dictionary = {}
var _interface_chinese := true
var _translations: Dictionary = {}
var unlimited_hint: Label

# A full-screen mouse shield alone does not isolate keyboard focus. Save
# the underlying focus modes and suspend them while setup is visible.
func _suspend_outside_focus(node: Node) -> void:
	if node == self:
		return
	if node is Control and node.focus_mode != Control.FOCUS_NONE:
		var id := node.get_instance_id()
		if not _outside_focus.has(id):
			_outside_focus[id] = [weakref(node), node.focus_mode]
		node.focus_mode = Control.FOCUS_NONE
	for child in node.get_children(true):
		_suspend_outside_focus(child)

func _restore_outside_focus() -> void:
	for record in _outside_focus.values():
		var node = record[0].get_ref()
		if is_instance_valid(node):
			node.focus_mode = record[1]
	_outside_focus.clear()
	var previous = _return_focus.get_ref() if _return_focus != null else null
	_return_focus = null
	if is_instance_valid(previous) and previous.is_visible_in_tree() and previous.focus_mode != Control.FOCUS_NONE:
		previous.grab_focus()

func _focusable_controls(node: Node, results: Array[Control]) -> void:
	if node is Control and not node.is_visible_in_tree():
		return
	if node is Control and node.focus_mode == Control.FOCUS_ALL and not (node is BaseButton and node.disabled) and not (node is LineEdit and not node.editable):
		results.append(node)
	for child in node.get_children():
		_focusable_controls(child, results)

func _focus_step() -> void:
	var controls: Array[Control] = []
	_focusable_controls(pages[step], controls)
	if not controls.is_empty():
		controls[0].grab_focus()
	elif step == CONFIRM_STEP:
		# Final confirmation is never focused by default.
		back.grab_focus()
	else:
		next.grab_focus()

func _input(event: InputEvent) -> void:
	if not visible or not event is InputEventKey or not event.pressed:
		return
	# Catch any controls rebuilt while the scene was paused, before GUI
	# keyboard handling and without traversing the scene every frame.
	_suspend_outside_focus(app)
	if event.keycode == KEY_TAB:
		var controls: Array[Control] = []
		_focusable_controls(pages[step], controls)
		for button in [cancel, back, next, finish]:
			if button.is_visible_in_tree() and not button.disabled:
				controls.append(button)
		if not controls.is_empty():
			var i := controls.find(get_viewport().gui_get_focus_owner())
			var direction := -1 if event.shift_pressed else 1
			controls[posmod(i+direction, controls.size())].grab_focus()
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_ESCAPE and not event.echo:
		_cancel()
		get_viewport().set_input_as_handled()
	else:
		var focus := get_viewport().gui_get_focus_owner()
		if not is_instance_valid(focus) or not is_ancestor_of(focus):
			_focus_step()
			get_viewport().set_input_as_handled()


func setup(owner: Control) -> void:
	app = owner
	_interface_chinese = app.chinese
	name = "AIWorldWizard"
	color = Color(0.02, 0.04, 0.03, 0.92)
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel = PanelContainer.new()
	panel.add_theme_stylebox_override("panel", Shell.panel_style())
	add_child(panel)
	var body := app._column(panel) as VBoxContainer
	heading = app._label("", 24, Shell.GOLD)
	heading.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	body.add_child(heading)
	scroll = ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(scroll)
	var stack := app._column(scroll) as VBoxContainer
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in range(6):
		var page := app._column(stack) as VBoxContainer
		page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pages.append(page)
	_build_scenarios()
	_build_map()
	_build_villages()
	_build_connections()
	roles_box = app._column(pages[ASSIGNMENT_STEP])
	_hint(pages[ASSIGNMENT_STEP], _tr("每個角色必須選定一個已設定模型或離線規則；其他居民仍會自主生活。", "Assign every role a configured model or offline rules. Everyone else lives autonomously."))
	_hint(pages[CONFIRM_STEP], _tr("⚠ 開始會替換目前未儲存的世界，不覆寫現有手動或自動存檔。兩種情境均暫停自動存檔，如要保留請手動儲存。", "Starting replaces the current unsaved world, not existing saves. Autosave is disabled for both scenarios; save manually to keep the new world."))
	finish_feedback = _hint(pages[CONFIRM_STEP], "")
	finish_feedback.hide()
	summary = _hint(pages[CONFIRM_STEP], "")
	var controls := HFlowContainer.new()
	body.add_child(controls)
	cancel = app._button(_tr("取消", "Cancel"), _cancel)
	cancel.name = "WizardCancel"
	back = app._button(_tr("上一步", "Back"), _back)
	back.name = "WizardBack"
	next = app._button(_tr("下一步", "Next"), _next)
	next.name = "WizardNext"
	finish = app._button(_tr("開始觀察", "Start watching"), _finish)
	finish.name = "WizardFinish"
	for b in [cancel, back, next, finish]:
		controls.add_child(b)
	finish.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	next.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Shell.style_button(finish, "primary")
	Shell.style_button(next, "primary")
	resized.connect(_resize)
	_resize()
	hide()
	set_process(false)

func _tr(zh: String, en: String) -> String:
	# Remember only hard-coded translations, not field values, provider model
	# names or credentials. Existing controls retain the draft on language change.
	_translations[zh] = [zh, en]
	_translations[en] = [zh, en]
	return app._tr(zh, en)

func _translated_label(value: String) -> String:
	if not _translations.has(value): return value
	return str(_translations[value][0 if app.chinese else 1])

func _translate_controls(node: Node) -> void:
	if node is OptionButton:
		# The catalog and role list may contain arbitrary model identifiers;
		# never translate those. Role captions are rebuilt from role IDs.
		if node not in [catalog,existing_pick,batch_profile,env_source] and not role_picks.has(node):
			for i in range(node.item_count):
				node.set_item_text(i, _translated_label(node.get_item_text(i)))
	elif node is Label or node is Button:
		node.text = _translated_label(node.text)
	for child in node.get_children():
		_translate_controls(child)

func _localize() -> void:
	if app.chinese == _interface_chinese: return
	_interface_chinese = app.chinese
	var old_preset := preset_hint.text
	var preset_status := feedback.text == old_preset and not old_preset.is_empty()
	_translate_controls(panel)
	unlimited_local.tooltip_text = BudgetDisplay.consent(app)
	unlimited_hint.text = BudgetDisplay.consent(app)
	preset_hint.text = LocalAIPreset.hint(app, app.local_ai_preset)
	preset_hint.visible = not preset_hint.text.is_empty()
	if preset_status: feedback.text = preset_hint.text
	var endpoint: String = app.world.wizard_chat_endpoint(address.text)
	endpoint_label.text = _tr("完整端點：", "Endpoint: ") + (endpoint if not endpoint.is_empty() else "—")
	_refresh_map_draft()
	# Dynamic pages derive captions from their preserved IDs/draft rather
	# than translating user-entered values or clearing an active probe.
	if visible:
		if step == CONNECTION_STEP: _refresh_existing_profiles(true)
		if step == CONFIRM_STEP:
			role_caption = _role_names()
			available = {"local":_tr("離線規則","Offline rules")} if _quick_offline else _profile_options(app._read_ai_status())
		_show_step(step)

func _hint(parent: Container, text: String) -> Label:
	var label := app._panel_hint(parent, text) as Label
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label

func _field(parent: Container, text: String, limit: int) -> LineEdit:
	_hint(parent, text)
	var entry := LineEdit.new()
	entry.max_length = limit
	entry.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	entry.custom_minimum_size.y = 36
	parent.add_child(entry)
	return entry

func _check(parent: Container, caption: String) -> CheckButton:
	var button := CheckButton.new()
	button.text = caption
	button.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(button)
	return button

func _resize() -> void:
	var extended: bool=app.hud_font_size>app.HUD_DEFAULT_FONT_SIZE
	scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if extended else ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus=true
	var dims := Vector2(minf(780.0, size.x - 32.0), minf(720.0, size.y - 32.0))
	panel.size = dims.max(Vector2(240, 200))
	panel.position = (size - panel.size) * 0.5

func _build_scenarios() -> void:
	_hint(pages[0], _tr("先選你想觀察的故事。完成六步以前，不建立或替換世界。", "Choose the story to observe. No world is created or replaced until the final step."))
	scenario_pick = app._options(pages[0], [_tr("雙谷糧約 · 2 村 / 2 代理", "Two-Valley · 2 villages / 2 agents"), _tr("文明紀事 · 3 村 / 6 代理", "Living Chronicle · 3 villages / 6 agents")], "WizardScenario")
	quick_start = app._button(_tr("快速離線開局", "Quick offline start"), _quick_start, "WizardQuickStart")
	quick_start.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	Shell.style_button(quick_start,"primary")
	quick_start.tooltip_text=_tr("使用所選情境的原始示範，所有角色離線，不使用已存連線；仍需最後確認。","Use the selected scenario's original demo; all roles are offline, no saved connections used. Final confirmation is still required.")
	pages[0].add_child(quick_start)
	_hint(pages[0], _tr("快速開局：固定地圖與角色、全部離線；不使用既有模型。進階設定請按下一步。","Quick start uses fixed terrain and roles, all offline; no configured models are used. Choose Next for advanced setup."))
	_hint(pages[0], _tr("雙谷糧約：觀察兩村的糧食壓力、合作與人情帳。", "Two-Valley: observe food scarcity, aid and obligations."))
	_hint(pages[0], _tr("文明紀事：觀察議會、個別人物、家庭、信仰、外交與實際奇幻事件。", "Chronicle: observe councils, residents, families, beliefs, diplomacy and fictional events."))
	scenario_pick.item_selected.connect(func(index: int):
		if scenario != index:
			scenario = index
			role_ids.clear()
			_reset_scenario_draft())

func _quick_start() -> void:
	if not _allowed() or step!=SCENARIO_STEP: return
	_quick_offline=true
	map_pick.select(0)
	_refresh_map_draft()
	role_caption=_role_names()
	available={"local": _tr("離線規則","Offline rules")}
	role_ids.clear()
	for i in range(role_caption.size()): role_ids.append("local")
	_show_step(CONFIRM_STEP)

func _map_names() -> Array[String]:
	return [_tr("原始示範（固定地圖與角色）", "Original demo (fixed map and residents)"), _tr("開闊平原", "Open plain"), _tr("河谷", "River valley"), _tr("林地丘陵", "Wooded hills")]

func _base_size() -> Vector2i:
	return Vector2i(64, 48) if scenario == 0 else Vector2i(80, 64)

func _original_seed() -> int:
	return 81 if scenario == 0 else 971

func _map_dimensions() -> Vector2i:
	return [_base_size(), Vector2i(128, 96), Vector2i(256, 192)][map_size.selected]

func _roll_seed() -> void:
	map_seed.text = str(randi())
	_refresh_map_draft()

func _seed_valid() -> bool:
	var raw := map_seed.text.strip_edges()
	return raw.is_valid_int() and raw.to_int() >= 0 and raw == str(raw.to_int())

func _valid_map() -> bool:
	return map_pick.selected == 0 or (map_pick.selected in [1, 2, 3] and map_size.selected in [0, 1, 2] and _seed_valid())

func _refresh_map_draft() -> void:
	var original := map_pick.selected == 0
	map_custom.visible = not original
	var base := _base_size()
	map_note.text = _tr("原始示範：%d × %d，種子 %d。保留固定種族、人口和故事背景。", "Original demo: %d × %d, seed %d. Fixed races, populations and story.") % [base.x, base.y, _original_seed()] if original else _tr("每次開啟嚮導預填隨機種子。相同地圖設定和種子可重現世界。", "A fresh seed is generated when opening the wizard. Identical settings and seed reproduce the world.")
	var bad_seed:=not original and not _seed_valid()
	Shell.style_field_error(map_seed,bad_seed)
	Shell.feedback_color(seed_feedback,"error" if bad_seed else "neutral")
	seed_feedback.text = "" if not bad_seed else _tr("請輸入 0–9223372036854775807 的整數，不可有前導零。", "Use an integer 0–9223372036854775807, without leading zeroes.")
	if step == MAP_STEP and is_instance_valid(next): next.disabled = not _valid_map()
	if is_instance_valid(village_note): _refresh_villages()

func _build_map() -> void:
	var page := pages[MAP_STEP]
	_hint(page, _tr("選擇真正影響世界的地形。原始示範可重現之前的固定故事。", "Choose the actual world terrain. Original demo reproduces the previous fixed story."))
	map_pick = app._options(page, _map_names(), "WizardMapPreset")
	map_note = _hint(page, "")
	map_custom = app._column(page)
	_hint(map_custom, _tr("尺寸", "Map size"))
	map_size = app._options(map_custom, ["", "128 × 96", "256 × 192"], "WizardMapSize")
	map_seed = _field(map_custom, _tr("世界種子（相同種子可重現）", "World seed (reproducible)"), 19)
	map_seed.name = "WizardMapSeed"
	var roll := app._button(_tr("重新隨機種子", "Roll a new seed"), _roll_seed, "WizardMapReroll") as Button
	map_custom.add_child(roll)
	seed_feedback = _hint(map_custom, "")
	map_pick.item_selected.connect(func(_index: int): _refresh_map_draft())
	map_size.item_selected.connect(func(_index: int): _refresh_map_draft())
	map_seed.text_changed.connect(func(_value: String): _refresh_map_draft())

func _village_names() -> Array[String]:
	if scenario == 0:
		return [_tr("西谷", "West"), _tr("東谷", "East")]
	return [_tr("晨曦谷", "Dawn Valley"), _tr("翠林城", "Greenwood"), _tr("石脊堡", "Stone Ridge")]

func _species_names() -> Array[String]:
	return [_tr("人類", "Human"), _tr("精靈", "Elf"), _tr("矮人", "Dwarf"), _tr("獸人", "Orc")]

func _build_villages() -> void:
	var page := pages[VILLAGE_STEP]
	_hint(page, _tr("每村種族影響真實生存與生命週期。人口越多，糧食壓力也可能越大。", "Each race has real survival and lifetime differences. More residents can increase food pressure."))
	village_note = _hint(page, "")
	villages_box = app._column(page)

func _rebuild_village_draft() -> void:
	app._clear_children(villages_box)
	species_picks.clear()
	population_picks.clear()
	var names := _village_names()
	for i in range(names.size()):
		_hint(villages_box, names[i])
		var pick := app._options(villages_box, _species_names(), "WizardVillageSpecies%d" % i) as OptionButton
		pick.select(i)
		species_picks.append(pick)
		population_picks.append(app._number(villages_box, _tr("初始居民數", "Initial residents"), 4 if scenario == 0 else 6, 12 if scenario == 0 else 24, 8 if scenario == 0 else 12, "WizardVillagePopulation%d" % i))

func _refresh_villages() -> void:
	var original := map_pick.selected == 0
	villages_box.visible = not original
	village_note.text = _tr("原始示範使用固定角色：", "Original demo uses fixed residents:") + "\n" + _village_summary() if original else _tr("調整每村的種族與初始人口；模型分配於稍後設定。", "Choose each village's race and initial population; model assignments come later.")

func _reset_scenario_draft() -> void:
	var base := _base_size()
	map_size.set_item_text(0, "%d × %d" % [base.x, base.y])
	map_size.select(0)
	map_pick.select(2 if scenario == 0 else 3)
	_rebuild_village_draft()
	_refresh_map_draft()

func _village_summary() -> String:
	var lines := PackedStringArray()
	var names := _village_names()
	var races := _species_names()
	var total := 0
	for i in range(names.size()):
		var fixed := map_pick.selected == 0
		var race := i if fixed else species_picks[i].selected
		var count := (8 if scenario == 0 else 12) if fixed else int(population_picks[i].value)
		total += count
		lines.append(_tr("%s：%s，%d 人", "%s: %s, %d residents") % [names[i], races[race], count])
	lines.append(_tr("總人口：%d 人", "Total population: %d") % total)
	return "\n".join(lines)

func _build_connections() -> void:
	var page := pages[CONNECTION_STEP]
	_hint(page, _tr("已有連線或想完全離線？直接下一步即可。新增請先填服務位址，主動測試清單或手填模型。", "Already configured or prefer offline? Continue. To add a connection, enter its base, explicitly read the catalog or type a model."))
	_hint(page, _tr("已設定的連線（不代表推論成功）","Configured connections (inference not verified)"))
	existing_pick=app._options(page,[],"WizardExistingProfile")
	existing_note=_hint(page,"")
	reuse_profile=app._button(_tr("選此連線並前往分配","Use connection and assign roles"),_reuse_connection,"WizardReuseProfile")
	reuse_profile.disabled=true
	page.add_child(reuse_profile)
	existing_pick.item_selected.connect(func(_i:int): _update_existing_selection())
	page.add_child(HSeparator.new())
	_hint(page,_tr("新增連線","Add a connection"))
	preset_hint = _hint(page, "")
	_env_source_label=_hint(page,_tr("選擇 .env 模型來源（只填草稿）","Select .env model source (draft only)"))
	env_source=app._options(page,[],"WizardEnvSource")
	env_source.clip_text=true
	env_source.fit_to_longest_item=false
	env_source.item_selected.connect(_select_env_source)
	_env_source_label.hide()
	env_source.hide()
	alias = _field(page, _tr("連線名稱（英數、-、_）", "Connection alias"), 32)
	alias.name = "WizardAlias"
	address = _field(page, _tr("服務位址（本機 URL 或 Tailscale IP:port）", "Service base (local URL or Tailnet IP:port)"), 384)
	address.name = "WizardAddress"
	endpoint_label = _hint(page, "")
	requires_key = _check(page, _tr("此服務需要 API Key", "API key required"))
	requires_key.name = "WizardRequiresKey"
	tailnet = _check(page, _tr("允許 Tailscale HTTP（Windows／macOS，僅此連線）", "Allow Tailscale HTTP (Windows/macOS, this connection only)"))
	tailnet.name = "WizardTailnet"
	llama = _check(page, _tr("llama.cpp 相容模式", "llama.cpp compatibility"))
	llama.name = "WizardLlama"
	key = _field(page, _tr("API Key（不顯示；僅主動測試或儲存時使用）", "API key (hidden; only used when explicitly testing or saving)"), 1024)
	key.name = "WizardKey"
	key.secret = true
	key.context_menu_enabled = false
	key.editable = false
	_hint(page, _tr("Linux 或未能驗證通道的裝置：遠端 HTTP 請自行用 SSH 轉送到 127.0.0.1（如 ssh -N -L 8081:127.0.0.1:8080 使用者@主機），再填 http://127.0.0.1:8081；或使用需要 API Key 的遠端 HTTPS。程式不會自行建立隧道。", "Linux or devices without a verified tunnel: for remote HTTP, manually forward via SSH (e.g. ssh -N -L 8081:127.0.0.1:8080 user@host), then enter http://127.0.0.1:8081; or remote HTTPS with API key. No automatic SSH tunnel."))
	probe_button = app._button(_tr("測試 API／讀取模型清單（不推論）", "Test API / list models (no inference)"), _probe)
	probe_button.name = "WizardProbe"
	page.add_child(probe_button)
	catalog = app._options(page, [], "")
	catalog.name = "WizardCatalog"
	catalog.item_selected.connect(func(i: int):
		if i >= 0 and i < catalog.item_count:
			model.text = catalog.get_item_text(i)
			Shell.style_field_error(model,false)
			_reset_unlimited()
			_refresh_unlimited())
	model = _field(page, _tr("模型名稱（可手填）", "Model name (manual fallback)"), 160)
	model.name = "WizardModel"
	unlimited_local = _check(page, _tr("自架 llama.cpp：不限次數", "Self-hosted llama.cpp: unlimited attempts"))
	unlimited_local.name = "WizardUnlimitedLocal"
	unlimited_local.tooltip_text = BudgetDisplay.consent(app)
	unlimited_hint = _hint(page, BudgetDisplay.consent(app))
	unlimited_local.toggled.connect(_toggle_unlimited)
	llama.toggled.connect(func(_enabled: bool):
		_reset_unlimited()
		_refresh_unlimited())
	model.text_changed.connect(func(_text: String):
		Shell.style_field_error(model,false)
		_reset_unlimited()
		_refresh_unlimited())
	save_button = app._button(_tr("儲存此連線（本次工作階段）", "Save connection for this session"), _save)
	save_button.name = "WizardSaveProfile"
	Shell.style_button(save_button,"primary")
	page.add_child(save_button)
	page.add_child(app._button(_tr("儲存並記住無金鑰連線", "Save and remember keyless connection"), func(): _save(true), "WizardRememberProfile"))
	_hint(page, _tr("記住後重開仍可選；相符 .env 的不限次數許可可永久記住。", "Remembered connections return after restart; matching .env unlimited consent can be remembered."))
	feedback = _hint(page, "")
	for control in page.get_children():
		if control is Button and not control is OptionButton:
			control.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	for field: LineEdit in [alias, address]:
		field.text_changed.connect(func(_text: String):
			tailnet.set_pressed_no_signal(false)
			_clear_key()
			_changed())
	key.text_changed.connect(func(_text: String): _changed())
	requires_key.toggled.connect(func(enabled: bool):
		if enabled: tailnet.set_pressed_no_signal(false)
		key.editable = enabled
		if not enabled: _clear_key()
		_changed())
	tailnet.toggled.connect(func(enabled: bool):
		if enabled:
			requires_key.set_pressed_no_signal(false)
			key.editable = false
			_clear_key()
		_changed())

# Source selection copies a validated nonsecret draft only. It cannot create
# a profile, contact a provider or grant reusable transport/budget consent.
func _prefill_env_source(row: Dictionary) -> void:
	if _busy:_discard_probe()
	_clear_key()
	requires_key.set_pressed_no_signal(false)
	key.editable=false
	tailnet.set_pressed_no_signal(false)
	alias.text=str(row.profile)
	address.text=str(row.base)
	model.text=str(row.model)
	llama.set_pressed_no_signal(bool(row.llama))
	_created_id=""
	_created_endpoint=""
	_created_model=""
	_key_needed=false
	_changed()

func _select_env_source(index: int) -> void:
	if not _allowed() or step!=CONNECTION_STEP or index<0 or index>=_env_sources.size():return
	_preset_roles_id=""
	_prefill_env_source(_env_sources[index])
	feedback.text=_tr("已填入所選來源的草稿；請確認、儲存，或自行修改。尚未連線。","Selected source copied into draft; review, save or edit manually. Not connected.")

func _refresh_existing_profiles(force := false) -> void:
	var options:=_profile_options(app._read_ai_status())
	options.erase("local")
	if not force and options==_existing_options: return
	var prior:=str(existing_pick.get_item_metadata(existing_pick.selected)) if existing_pick.selected>=0 else ""
	_existing_options=options
	existing_pick.clear()
	existing_pick.add_item(_tr("選擇既有連線","Choose a saved connection"))
	existing_pick.set_item_metadata(0,"")
	for id:String in options:
		existing_pick.add_item(str(options[id]))
		existing_pick.set_item_metadata(existing_pick.item_count-1,id)
		if id==prior: existing_pick.select(existing_pick.item_count-1)
	existing_pick.disabled=options.is_empty()
	_update_existing_selection()

func _update_existing_selection() -> void:
	var selected_id:=str(existing_pick.get_item_metadata(existing_pick.selected)) if existing_pick.selected>=0 else ""
	reuse_profile.disabled=not _existing_options.has(selected_id)
	existing_note.text=_tr("尚無既有連線。可新增連線，或直接下一步選離線規則。","No existing connections. Add one, or continue to assign offline rules.") if _existing_options.is_empty() else _tr("既有 %d 條連線；選擇後前往分配，不會重新測試、讀取金鑰或自動指派。","%d configured connections. Selecting continues to assignments; no retest, key retrieval or automatic assignment.") % _existing_options.size()

func _reuse_connection() -> void:
	if not _allowed() or step!=CONNECTION_STEP: return
	_refresh_existing_profiles()
	var id:=str(existing_pick.get_item_metadata(existing_pick.selected)) if existing_pick.selected>=0 else ""
	if not _existing_options.has(id): return
	if _busy: _discard_probe()
	_clear_key()
	_batch_source_id=id
	_preset_roles_id=""
	_show_step(ASSIGNMENT_STEP)

func _clear_key() -> void:
	if not key.text.is_empty() or key.has_undo() or key.has_redo() or key.has_ime_text():
		key.cancel_ime()
		# Godot 4.4 stores the previous text in its undo buffer. Clear
		# again from an empty buffer to erase the historical key.
		key.text = ""
		key.text = ""

func _changed() -> void:
	for field: LineEdit in [alias,address,model,key]:
		if is_instance_valid(field): Shell.style_field_error(field,false)
	if is_instance_valid(feedback): Shell.feedback_color(feedback)
	_reset_unlimited()
	_draft_rev += 1
	_tested_models.clear()
	catalog.clear()
	var endpoint: String = app.world.wizard_chat_endpoint(address.text)
	endpoint_label.text = _tr("完整端點：", "Endpoint: ") + (endpoint if not endpoint.is_empty() else "—")
	feedback.text = _tr("設定草稿尚未測試。可手填並儲存；不代表推論成功。", "Draft not tested. Manual configuration is allowed; it does not prove inference.")
	# Consent belongs to the explicit alias and address draft.
	if not app.world.ai_tailscale_http_supported():
		tailnet.set_pressed_no_signal(false)
	tailnet.disabled = not app.world.ai_tailscale_http_supported()
	_refresh_unlimited()

func _unlimited_signature() -> Array:
	return [alias.text.strip_edges(), address.text.strip_edges(), model.text.strip_edges(), requires_key.button_pressed, tailnet.button_pressed, llama.button_pressed]

func _reset_unlimited() -> void:
	unlimited_local.set_pressed_no_signal(false)
	_unlimited_identity.clear()

func _refresh_unlimited() -> void:
	unlimited_local.disabled = not BudgetDisplay.eligible(app.world.wizard_chat_endpoint(address.text), requires_key.button_pressed, tailnet.button_pressed and app.world.ai_tailscale_http_supported(), llama.button_pressed)
	if unlimited_local.disabled: _reset_unlimited()

func _toggle_unlimited(enabled: bool) -> void:
	_refresh_unlimited()
	if enabled and not unlimited_local.disabled:
		_unlimited_identity = _unlimited_signature()
	else:
		_reset_unlimited()

func _allowed() -> bool:
	return not app.tutorial_active and app.mode == app.Mode.GOD and app.paused and app.debug_world_generation == _active_generation

func open() -> void:
	if visible or app.tutorial_active or not app.debug_mcp.pending.is_empty():
		return
	if app.mode != app.Mode.GOD:
		app.message = _tr("請手動切換到上帝模式後再開啟開局嚮導。","Select God mode manually before opening world setup.")
		app._update_readout()
		return
	_localize()
	_cancel_view=app._capture_wizard_view()
	app.tutorial_panel.hide()
	app._set_paused(true,"wizard")
	_active_generation = app.debug_world_generation
	scenario = 0
	_quick_offline=false
	_batch_source_id=""
	_batch_scope_id=0
	_batch_applied=0
	scenario_pick.select(0)
	role_ids.clear()
	_reset_scenario_draft()
	_roll_seed()
	address.text = ""
	model.text = ""
	_clear_key()
	var ids: Array = app._read_ai_status().get("profiles", []).map(func(p): return str(p.id))
	var n := 1
	while ids.has("ai-%d" % n): n += 1
	alias.text = "ai-%d" % n
	requires_key.set_pressed_no_signal(false)
	key.editable = false
	tailnet.set_pressed_no_signal(false)
	llama.set_pressed_no_signal(false)
	_created_id = ""
	_created_endpoint = ""
	_created_model = ""
	_key_needed = false
	_preset_roles_id = ""
	var preset: Dictionary = app.local_ai_preset
	_env_sources=LocalAIPreset.sources(preset)
	env_source.clear()
	for row:Dictionary in _env_sources:
		env_source.add_item(str(row.profile)+" · "+str(row.model))
		env_source.set_item_metadata(env_source.item_count-1,row.profile)
	env_source.visible=_env_sources.size()>=2
	_env_source_label.visible=env_source.visible
	if not _env_sources.is_empty():
		env_source.select(0)
		_prefill_env_source(_env_sources[0])
	else:
		_changed()
	preset_hint.text = LocalAIPreset.hint(app, preset)
	preset_hint.visible = not preset_hint.text.is_empty()
	if not preset_hint.text.is_empty(): feedback.text = preset_hint.text
	_return_focus = weakref(get_viewport().gui_get_focus_owner()) if get_viewport().gui_get_focus_owner() != null else weakref(app.find_child("StartAIWorld", true, false))
	_suspend_outside_focus(app)
	show()
	_show_step(0)
	set_process(true)

func _cancel() -> void:
	if not visible: return
	var prior:=_cancel_view.duplicate(true)
	close()
	app._note_wizard_cancelled(prior)

func close() -> void:
	if not visible and not _busy: return
	_cancel_view.clear()
	_clear_key()
	_reset_unlimited()
	_draft_rev += 1
	if _busy: _discard_probe()
	hide()
	_restore_outside_focus()
	# Keep paused rather than restart external agents without an explicit action.
	set_process(false)

func _discard_probe() -> void:
	if is_instance_valid(_probe_world):
		_probe_world.discard_ai_model_probe()
	_busy = false
	probe_button.disabled = false
	_probe_world = null

func _probe_error(code: String, status := 0) -> String:
	match code:
		"env_edit_required": return _tr("已有此 ID 的記憶或連線；請至進階設定確認編輯。","This ID has an existing profile or memory; confirm Edit in advanced settings.")
		"env_changed", "preview_changed": return _tr("來源已變更，請在進階設定重新同步。","Source changed; reload it in advanced settings.")
		"unlimited_local_llama_required": return BudgetDisplay.consent(app)
		"catalog_pending": return _tr("上一個測試尚未完成。", "Previous test still running.")
		"invalid_profile": return _tr("位址或授權不符規則。僅允許需要 API Key 的遠端 HTTPS、本機迴圈或明確驗證的 Windows／macOS Tailscale HTTP。", "Invalid address or permissions. Use remote HTTPS with API key, loopback or explicitly verified Windows/macOS Tailnet HTTP.")
		"credential_missing", "credential_unavailable", "invalid_key": return _tr("API Key 無法使用；請輸入有效金鑰或手填模型。", "API key unavailable. Enter a valid key or use manual model entry.")
		"tailnet_unsupported", "tailnet_route_unverified": return _tr("Tailscale 路由未通過驗證。請用 HTTPS 或手動 SSH 轉送到本機。", "Tailnet route not verified. Use HTTPS or manual SSH loopback forwarding.")
		"timeout": return _tr("連線逾時，請檢查服務。可手填模型後再使用。", "Connection timed out. Check the service; manual model entry is available.")
		"http_status": return _tr("API 回傳 HTTP %d；請檢查服務或金鑰。可手填模型。", "API returned HTTP %d. Check service and key, or enter the model manually.") % status
		_: return _tr("未取得有效模型清單；可手填模型。", "No valid model catalog; manual model entry is available.")

func _probe() -> void:
	if not _allowed() or _busy: return
	var endpoint: String = app.world.wizard_chat_endpoint(address.text)
	if endpoint.is_empty():
		Shell.style_field_error(address,true)
		Shell.feedback_color(feedback,"error")
		feedback.text = _probe_error("invalid_profile")
		return
	if requires_key.button_pressed and key.text.is_empty():
		Shell.style_field_error(key,true)
		Shell.feedback_color(feedback,"error")
		feedback.text = _probe_error("credential_missing")
		return
	var error: String = app.world.begin_ai_model_probe(alias.text.strip_edges(), endpoint, requires_key.button_pressed, tailnet.button_pressed, key.text if requires_key.button_pressed else "")
	if not error.is_empty():
		Shell.feedback_color(feedback,"error")
		feedback.text = _probe_error(error)
		return
	_busy = true
	_probe_rev = _draft_rev
	_probe_world = app.world
	catalog.clear()
	_tested_models.clear()
	Shell.feedback_color(feedback,"warning")
	feedback.text = _tr("正在讀取模型清單…不會傳送推論或遊戲資料。", "Reading catalog… no inference or game data sent.")
	probe_button.disabled = true

func _process(_delta: float) -> void:
	if visible: _localize()
	if visible and not _allowed():
		close()
		return
	if not _busy:
		if not visible: set_process(false)
		return
	if not is_instance_valid(_probe_world):
		_discard_probe()
		return
	# Poll only the world which started this request. Do not let a stale
	# completion change a new draft or a replacement world.
	var data = JSON.parse_string(_probe_world.poll_ai_model_probe())
	if not data is Dictionary or data.get("state") == "pending": return
	if data.get("error") == "unauthorized":
		_discard_probe()
		return
	_busy = false
	probe_button.disabled = false
	if not visible or _probe_rev != _draft_rev or app.world != _probe_world: return
	if data.get("state") == "ok":
		_tested_models = data.models
		for name_value: String in _tested_models: catalog.add_item(name_value)
		if not _tested_models.is_empty():
			catalog.select(0)
			model.text = str(_tested_models[0])
			Shell.style_field_error(model,false)
			_reset_unlimited()
			_refresh_unlimited()
		Shell.feedback_color(feedback,"success")
		feedback.text = _tr("API／清單測試成功：%d 個模型。尚未送出推論或驗證遊戲決策。", "API/catalog tested: %d models. Inference and decisions are not tested.") % _tested_models.size()
	else:
		Shell.feedback_color(feedback,"error")
		feedback.text = _probe_error(str(data.get("error", "")), int(data.get("status", 0)))

func _save(remember := false) -> void:
	if not _allowed() or _busy: return
	var id := alias.text.strip_edges()
	var endpoint: String = app.world.wizard_chat_endpoint(address.text)
	var model_name := model.text.strip_edges()
	if endpoint.is_empty() or model_name.is_empty() or id.is_empty():
		Shell.style_field_error(address,endpoint.is_empty())
		Shell.style_field_error(model,model_name.is_empty())
		Shell.style_field_error(alias,id.is_empty())
		Shell.feedback_color(feedback,"error")
		feedback.text = _tr("請先填妥名稱、位址與模型。", "Enter alias, service address and model first.")
		return
	var remembered := {"id":id, "endpoint":endpoint, "model":model_name, "tailnet":tailnet.button_pressed, "llama":llama.button_pressed}
	if remember and (requires_key.button_pressed or not LocalAIPreset.valid_remembered(remembered)):
		Shell.feedback_color(feedback,"error")
		feedback.text = _tr("只能記住格式有效的本機或 Tailscale 無金鑰連線。", "Only valid keyless loopback or Tailscale connections can be remembered.")
		return
	var source_error:String=app.env_registration_error(remembered,requires_key.button_pressed)
	if not source_error.is_empty():
		Shell.feedback_color(feedback,"error")
		feedback.text=_tr("來源已變更或與 .env 不符；請在進階設定同步及編輯。","Source changed or does not match .env; synchronize and edit in advanced settings.")
		return
	var managed_registration:bool=not app._env_source_path().is_empty() and not app._env_source_row(id).is_empty()
	var existing: Array = app._read_ai_status().get("profiles", [])
	var retry_key := _key_needed and id == _created_id and endpoint == _created_endpoint and model_name == _created_model and requires_key.button_pressed and not tailnet.button_pressed
	if not retry_key:
		for profile: Dictionary in existing:
			if str(profile.id) == id:
				Shell.feedback_color(feedback,"error")
				feedback.text = _tr("名稱已存在，請直接指派既有連線或改用新名稱；不覆寫進階設定。", "Alias already exists. Assign the existing connection or use a new alias; no advanced profiles are overwritten.")
				return
		if requires_key.button_pressed and key.text.is_empty():
			Shell.feedback_color(feedback,"error")
			feedback.text = _tr("需要 API Key 時請輸入金鑰；已存在的金鑰請從進階設定管理。", "Enter the required API key. Existing credentials can be managed in advanced settings.")
			return
		var unlimited := unlimited_local.button_pressed
		if unlimited and (_unlimited_identity != _unlimited_signature() or not BudgetDisplay.eligible(app.world.wizard_chat_endpoint(address.text), requires_key.button_pressed, tailnet.button_pressed and app.world.ai_tailscale_http_supported(), llama.button_pressed)):
			_reset_unlimited()
			Shell.feedback_color(feedback,"warning")
			feedback.text = BudgetDisplay.consent(app)
			return
		var error:String
		if managed_registration:error=app.register_managed_source(remembered,unlimited,remember)
		elif unlimited:error=app.world.set_ai_profile_with_budget_mode(id,endpoint,model_name,requires_key.button_pressed,tailnet.button_pressed,llama.button_pressed,true)
		else:error=app.world.set_ai_profile_with_options(id,endpoint,model_name,requires_key.button_pressed,tailnet.button_pressed,llama.button_pressed)
		if not error.is_empty():
			Shell.feedback_color(feedback,"error")
			feedback.text = _probe_error(error)
			return
		_created_id = id
		_created_endpoint = endpoint
		_created_model = model_name
		_key_needed = requires_key.button_pressed
	if _key_needed:
		var secret := key.text
		_clear_key()
		var error: String = app.world.set_ai_key(id, secret)
		secret = ""
		if not error.is_empty():
			Shell.feedback_color(feedback,"warning")
			feedback.text = _tr("連線已設定但金鑰未儲存；請重試或至進階 AI 設定完成。", "Profile configured but key not stored. Retry or complete via advanced AI settings.")
			return
		_key_needed = false
	_clear_key()
	app.ai_panel.refresh()
	app._refresh_ai_profile_choices(app._read_ai_status())
	_refresh_existing_profiles()
	# Legacy single-source Two-Valley convenience only. A bundle must never
	# silently assign both councils to the same selected/saved model.
	if _env_sources.size()==1:
		var preset:Dictionary=_env_sources[0]
		if id == preset.profile and address.text.strip_edges() == preset.base and model_name == preset.model and not requires_key.button_pressed and not tailnet.button_pressed:
			_preset_roles_id = id
	var tested := model_name in _tested_models
	Shell.feedback_color(feedback,"success")
	feedback.text = _tr("連線已設定；%s；尚未送出推論。", "Connection configured; %s; no inference sent.") % (_tr("API／模型清單已測試", "API/catalog tested") if tested else _tr("API 未測試", "API not tested"))
	if unlimited_local.button_pressed:
		feedback.text += " · " + BudgetDisplay.unlimited_label(app)
		# Reflect the saved session consent until the draft changes or the wizard closes.
	if managed_registration:
		if remember:feedback.text+=" · "+_tr("來源已確認並記住。","Source confirmed and remembered.")
	elif remember:
		var remembered_ok: bool=app.remember_ai_profile(remembered, unlimited_local.button_pressed)
		feedback.text += " · " + (_tr("已記住；相符 .env 的不限次數許可會一併還原。", "Remembered for next launch; matching .env unlimited consent is restored.") if remembered_ok else _tr("本次已儲存，但未能寫入記憶設定。", "Saved for this session, but could not write remembered settings."))
		if not remembered_ok: Shell.feedback_color(feedback,"warning")
	elif not app.reconcile_remembered_unlimited(remembered, unlimited_local.button_pressed):
		feedback.text += " · " + _tr("無法更新已記住的不限次數設定。", "Could not update remembered unlimited consent.")
		Shell.feedback_color(feedback,"warning")

func _role_names() -> Array[String]:
	if scenario == 0:
		return [_tr("西谷 · 議會", "West · Council"), _tr("東谷 · 議會", "East · Council")]
	return [_tr("晨曦谷 · 議會", "Dawn · Council"), _tr("晨曦谷 · 代表", "Dawn · Resident"),
		_tr("翠林城 · 議會", "Greenwood · Council"), _tr("翠林城 · 代表", "Greenwood · Resident"),
		_tr("石脊堡 · 議會", "Stone Ridge · Council"), _tr("石脊堡 · 代表", "Stone Ridge · Resident")]

func _profile_options(state: Dictionary) -> Dictionary:
	var options := {"local": _tr("離線規則", "Offline rules")}
	for p: Dictionary in state.get("profiles", []):
		var id := str(p.id)
		if _key_needed and id == _created_id: continue
		options[id] = "%s · %s" % [id, str(p.model)] + (" · " + BudgetDisplay.unlimited_label(app) if p.get("unlimited", false) else "")
	return options

func _build_batch_controls() -> void:
	_hint(roles_box,_tr("批次套用模型（可再個別修改）","Batch assignments (individual edits remain available)"))
	batch_scope=app._options(roles_box,[_tr("全部角色","All roles"),_tr("議會","Councils"),_tr("代表居民","Representative residents")],"WizardBatchScope")
	batch_scope.set_item_disabled(2,scenario==0)
	if scenario==0 and _batch_scope_id==2: _batch_scope_id=0
	batch_scope.select(_batch_scope_id)
	batch_scope.item_selected.connect(func(index:int): _batch_scope_id=index)
	batch_profile=app._options(roles_box,[_tr("選擇要套用的模型","Choose a model to apply")],"WizardBatchProfile")
	batch_profile.set_item_metadata(0,"")
	for id:String in available:
		batch_profile.add_item(str(available[id]))
		batch_profile.set_item_metadata(batch_profile.item_count-1,id)
		if id==_batch_source_id: batch_profile.select(batch_profile.item_count-1)
	batch_apply=app._button(_tr("套用到選定範圍","Apply to selected roles"),_apply_batch,"WizardBatchApply")
	batch_apply.disabled=not available.has(_batch_source_id)
	batch_profile.item_selected.connect(func(index:int):
		_batch_source_id=str(batch_profile.get_item_metadata(index))
		batch_apply.disabled=not available.has(_batch_source_id))
	roles_box.add_child(batch_apply)
	batch_feedback=_hint(roles_box,"")
	_update_batch_feedback()
	roles_box.add_child(HSeparator.new())

func _update_batch_feedback() -> void:
	batch_feedback.text=_tr("已套用 %d 個角色；可再個別修改。","Applied to %d roles; individual edits remain available.") % _batch_applied if _batch_applied>0 else _tr("選擇模型及範圍，再按套用；不會建立世界或送出推論。","Choose a model and scope, then apply. No world creation or inference.")

func _apply_batch() -> void:
	if not _allowed() or step!=ASSIGNMENT_STEP or not available.has(_batch_source_id): return
	var count:=0
	for i in range(role_ids.size()):
		var council:=scenario==0 or i%2==0
		if _batch_scope_id==0 or (_batch_scope_id==1 and council) or (_batch_scope_id==2 and not council):
			role_ids[i]=_batch_source_id
			for j in range(role_picks[i].item_count):
				if str(role_picks[i].get_item_metadata(j))==_batch_source_id:
					role_picks[i].select(j)
					break
			count+=1
	_batch_applied=count
	_update_batch_feedback()
	next.disabled=not _valid_roles()

func _build_roles() -> void:
	var previous_budget := int(budget.value) if is_instance_valid(budget) else 12
	app._clear_children(roles_box)
	role_picks.clear()
	role_caption = _role_names()
	available = _profile_options(app._read_ai_status())
	_build_batch_controls()
	while role_ids.size() < role_caption.size():
		# Only the two-valley setup receives the explicitly saved preset.
		# Never replace an already selected role or pick a remote provider.
		role_ids.append(_preset_roles_id if scenario == 0 and available.has(_preset_roles_id) else "")
	for i in range(role_caption.size()):
		_hint(roles_box, role_caption[i])
		var pick := app._options(roles_box, [_tr("請選擇", "Choose…")], "WizardRole%d" % i) as OptionButton
		pick.set_item_metadata(0, "")
		for id: String in available:
			pick.add_item(str(available[id]))
			pick.set_item_metadata(pick.item_count-1, id)
			if id == role_ids[i]: pick.select(pick.item_count-1)
		if not available.has(role_ids[i]):
			role_ids[i] = ""
			pick.select(0)
		pick.item_selected.connect(func(index: int):
			role_ids[i] = str(pick.get_item_metadata(index))
			next.disabled = not _valid_roles())
		role_picks.append(pick)
	if scenario == 1:
		budget = app._number(roles_box, _tr("每位有限模式最多請求次數", "Max limited attempts per agent"), 1, 16, previous_budget, "WizardBudget")
	else:
		budget = null

func profiles_changed(state: Dictionary) -> void:
	if visible and step==CONNECTION_STEP: _refresh_existing_profiles()
	if visible and step == ASSIGNMENT_STEP and available != _profile_options(state):
		_batch_applied=0
		_build_roles()
		next.disabled = not _valid_roles()

func _valid_roles() -> bool:
	if role_ids.size() != role_caption.size(): return false
	for id in role_ids:
		if id.is_empty() or not available.has(id): return false
	return true

func _show_step(index: int) -> void:
	step = index
	for i in range(pages.size()): pages[i].visible = i == step
	heading.text = _tr("開始 AI 世界 · %d / 6", "Start AI World · %d / 6") % (step+1) + "\n" + [_tr("選擇情境","Scenario"),_tr("地圖","Map"),_tr("種族與人口","Race & population"),_tr("連接 AI","Connections"),_tr("分配模型","Assignments"),_tr("確認並開始","Confirm")][step]
	scroll.scroll_vertical = 0
	back.visible = step > 0
	next.visible = step < CONFIRM_STEP
	next.text=_tr("完整六步設定","Full six-step setup") if step==SCENARIO_STEP else _tr("下一步","Next")
	Shell.style_button(next,"plain" if step==SCENARIO_STEP else "primary")
	finish.visible = step == CONFIRM_STEP
	finish.text=_tr("確認開始（全部離線）","Confirm offline start") if _quick_offline else _tr("開始觀察","Start watching")
	if step==CONFIRM_STEP and _quick_offline:
		heading.text=_tr("快速離線開局 · 確認","Quick offline start · Confirm")
	if step == CONNECTION_STEP: _refresh_existing_profiles(true)
	if step == MAP_STEP: _refresh_map_draft()
	if step == VILLAGE_STEP: _refresh_villages()
	if step == ASSIGNMENT_STEP: _build_roles()
	next.disabled = (step == MAP_STEP and not _valid_map()) or (step == ASSIGNMENT_STEP and not _valid_roles())
	if step == CONFIRM_STEP:
		var lines := PackedStringArray()
		lines.append(scenario_pick.get_item_text(scenario))
		if _quick_offline: lines.append(_tr("全部離線：不採用已存模型或 .env 設定，不發送推論。","All offline: saved profiles and .env are not used; no inference requests."))
		var original := map_pick.selected == 0
		var dims := _base_size() if original else _map_dimensions()
		lines.append(_tr("地圖：%s · %d × %d · 種子 %s", "Map: %s · %d × %d · seed %s") % [map_pick.get_item_text(map_pick.selected), dims.x, dims.y, str(_original_seed()) if original else map_seed.text.strip_edges()])
		lines.append(_village_summary())
		finish_feedback.text = ""
		finish_feedback.hide()
		if scenario == 0 and not _quick_offline:
			lines.append(_tr("雙谷每 60 Tick 收成，只詢問當季收成村。倍速會縮短可用時間，逾期保留本機規則。", "Two-Valley asks only the harvesting village every 60 ticks. Higher speeds shorten the window; late proposals leave offline rules in place."))
		if not _quick_offline: lines.append(_tr("有限模式每位最多 %d 次、連線 40 次、工作階段有限請求 100 次。標記不限次數的自架模型不受上述次數限制。", "Limited mode: %d per agent, 40 per profile, 100 limited attempts per session. Confirmed self-hosted unlimited models are exempt from these attempt caps.") % (_attempt_budget()))
		for i in range(role_caption.size()): lines.append("%s：%s" % [role_caption[i], available.get(role_ids[i], "?")])
		lines.append(_tr("已設定不等於推論成功；世界開始後才由核心驗證決策。", "Configured does not mean inference succeeded; decisions are validated after the world starts."))
		summary.text = "\n".join(lines)
		finish.disabled = not _valid_roles() or not _valid_map()
	_focus_step()

func _next() -> void:
	if not _allowed() or (step == MAP_STEP and not _valid_map()) or (step == ASSIGNMENT_STEP and not _valid_roles()): return
	if step==CONNECTION_STEP and _busy: _discard_probe()
	if step < CONFIRM_STEP: _show_step(step+1)

func _back() -> void:
	if _quick_offline and step==CONFIRM_STEP:
		_quick_offline=false
		role_ids.clear()
		_reset_scenario_draft()
		_show_step(SCENARIO_STEP)
		return
	if step==CONNECTION_STEP and _busy: _discard_probe()
	if step > 0: _show_step(step-1)

func _attempt_budget() -> int:
	return 8 if scenario==0 else (12 if _quick_offline or not is_instance_valid(budget) else int(budget.value))

func _finish() -> void:
	if not _allowed() or not _valid_roles() or not _valid_map() or step != CONFIRM_STEP: return
	var state: Dictionary = app._read_ai_status()
	app._refresh_ai_profile_choices(state)
	if not _quick_offline and available != _profile_options(state):
		_show_step(ASSIGNMENT_STEP)
		return
	var target: Control = app.valley_panel if scenario == 0 else app.chronicle_panel
	for i in range(role_ids.size()):
		var index: int = target.aliases.find(role_ids[i])
		if index < 0:
			_show_step(ASSIGNMENT_STEP)
			return
	var chosen := role_ids.duplicate()
	var created := false
	if map_pick.selected == 0:
		created = app.world.begin_valley_ecology_demo() if scenario == 0 else app.world.begin_civilization_ecology_demo()
	else:
		var races := PackedInt32Array()
		var counts := PackedInt32Array()
		for i in range(species_picks.size()):
			races.append(species_picks[i].selected)
			counts.append(int(population_picks[i].value))
		var dims := _map_dimensions()
		created = app.world.begin_configured_playable_world(scenario, map_pick.selected - 1, map_seed.text.strip_edges().to_int(), dims, races, counts)
	if not created:
		finish_feedback.text = _tr("無法建立世界，原世界不變。請返回檢查設定。", "Could not create the world; the current world is unchanged. Go back and check settings.")
		finish_feedback.show()
		scroll.scroll_vertical = 0
		return
	for i in range(chosen.size()):
		target.picks[i].select(target.aliases.find(chosen[i]))
	if scenario == 0:
		target.complete_start(chosen)
	else:
		target.budget.value = _attempt_budget()
		target.complete_start(chosen, _attempt_budget())
	close()
