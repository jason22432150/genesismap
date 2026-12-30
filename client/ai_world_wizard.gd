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
var _preset_roles_id := ""
var summary: Label
var scenario_pick: OptionButton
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
	elif step == 3:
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
		close()
		get_viewport().set_input_as_handled()
	else:
		var focus := get_viewport().gui_get_focus_owner()
		if not is_instance_valid(focus) or not is_ancestor_of(focus):
			_focus_step()
			get_viewport().set_input_as_handled()


func setup(owner: Control) -> void:
	app = owner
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
	for i in range(4):
		var page := app._column(stack) as VBoxContainer
		page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		pages.append(page)
	_build_scenarios()
	_build_connections()
	roles_box = app._column(pages[2])
	_hint(pages[2], _tr("每個角色必須選定一個已設定模型或離線規則；其他居民仍會自主生活。", "Assign every role a configured model or offline rules. Everyone else lives autonomously."))
	summary = _hint(pages[3], "")
	_hint(pages[3], _tr("⚠ 開始會替換目前未儲存的世界，不覆寫現有手動或自動存檔。兩種情境均暫停自動存檔，如要保留請手動儲存。", "Starting replaces the current unsaved world, not existing saves. Autosave is disabled for both scenarios; save manually to keep the new world."))
	var controls := HFlowContainer.new()
	body.add_child(controls)
	cancel = app._button(_tr("取消", "Cancel"), close)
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
	Shell.style_button(finish, "selected")
	Shell.style_button(next, "selected")
	resized.connect(_resize)
	_resize()
	hide()
	set_process(false)

func _tr(zh: String, en: String) -> String:
	return app._tr(zh, en)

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
	parent.add_child(button)
	return button

func _resize() -> void:
	var extended: bool=app.hud_font_size>app.HUD_DEFAULT_FONT_SIZE
	scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO if extended else ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus=true
	var dims := Vector2(minf(680.0, size.x - 32.0), minf(590.0, size.y - 32.0))
	panel.size = dims.max(Vector2(240, 200))
	panel.position = (size - panel.size) * 0.5

func _build_scenarios() -> void:
	_hint(pages[0], _tr("先選你想觀察的故事。完成四步以前，不建立或替換世界。", "Choose the story to observe. No world is created or replaced until the final step."))
	scenario_pick = app._options(pages[0], [_tr("雙谷糧約 · 16 人 / 2 代理", "Two-Valley · 16 residents / 2 agents"), _tr("文明紀事 · 36 人 / 三村 / 6 代理", "Living Chronicle · 36 residents / 3 villages / 6 agents")], "WizardScenario")
	_hint(pages[0], _tr("雙谷糧約：觀察兩村的糧食壓力、合作與人情帳。", "Two-Valley: observe food scarcity, aid and obligations."))
	_hint(pages[0], _tr("文明紀事：觀察議會、個別人物、家庭、信仰、外交與實際奇幻事件。", "Chronicle: observe councils, residents, families, beliefs, diplomacy and fictional events."))
	scenario_pick.item_selected.connect(func(index: int):
		scenario = index
		role_ids.clear())

func _build_connections() -> void:
	var page := pages[1]
	_hint(page, _tr("已有連線或想完全離線？直接下一步即可。新增請先填服務位址，主動測試清單或手填模型。", "Already configured or prefer offline? Continue. To add a connection, enter its base, explicitly read the catalog or type a model."))
	preset_hint = _hint(page, "")
	alias = _field(page, _tr("連線名稱（英數、-、_）", "Connection alias"), 32)
	alias.name = "WizardAlias"
	address = _field(page, _tr("服務位址，例如 http://127.0.0.1:8080", "Service base, e.g. http://127.0.0.1:8080"), 384)
	address.name = "WizardAddress"
	endpoint_label = _hint(page, "")
	requires_key = _check(page, _tr("此服務需要 API Key", "API key required"))
	requires_key.name = "WizardRequiresKey"
	tailnet = _check(page, _tr("允許 Tailscale HTTP（Windows，僅此連線）", "Allow Tailscale HTTP (Windows, this connection only)"))
	tailnet.name = "WizardTailnet"
	llama = _check(page, _tr("llama.cpp 相容模式", "llama.cpp compatibility"))
	llama.name = "WizardLlama"
	key = _field(page, _tr("API Key（不顯示；僅主動測試或儲存時使用）", "API key (hidden; only used when explicitly testing or saving)"), 1024)
	key.name = "WizardKey"
	key.secret = true
	key.context_menu_enabled = false
	key.editable = false
	_hint(page, _tr("Mac／Linux：遠端 HTTP 請自行用 SSH 轉送到 127.0.0.1（如 ssh -N -L 8081:127.0.0.1:8080 使用者@主機），再填 http://127.0.0.1:8081；或使用需要 API Key 的遠端 HTTPS。程式不會自行建立隧道。", "Mac/Linux: for remote HTTP, manually forward via SSH (e.g. ssh -N -L 8081:127.0.0.1:8080 user@host), then enter http://127.0.0.1:8081; or remote HTTPS with API key. No automatic SSH tunnel."))
	probe_button = app._button(_tr("測試 API／讀取模型清單（不推論）", "Test API / list models (no inference)"), _probe)
	probe_button.name = "WizardProbe"
	page.add_child(probe_button)
	catalog = app._options(page, [], "")
	catalog.name = "WizardCatalog"
	catalog.item_selected.connect(func(i: int):
		if i >= 0 and i < catalog.item_count:
			model.text = catalog.get_item_text(i)
			_reset_unlimited()
			_refresh_unlimited())
	model = _field(page, _tr("模型名稱（可手填）", "Model name (manual fallback)"), 160)
	model.name = "WizardModel"
	unlimited_local = _check(page, _tr("自架 llama.cpp：不限次數", "Self-hosted llama.cpp: unlimited attempts"))
	unlimited_local.name = "WizardUnlimitedLocal"
	unlimited_local.tooltip_text = BudgetDisplay.consent(app)
	_hint(page, BudgetDisplay.consent(app))
	unlimited_local.toggled.connect(_toggle_unlimited)
	llama.toggled.connect(func(_enabled: bool):
		_reset_unlimited()
		_refresh_unlimited())
	model.text_changed.connect(func(_text: String):
		_reset_unlimited()
		_refresh_unlimited())
	save_button = app._button(_tr("儲存此連線（本次工作階段）", "Save connection for this session"), _save)
	save_button.name = "WizardSaveProfile"
	page.add_child(save_button)
	feedback = _hint(page, "")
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

func _clear_key() -> void:
	if not key.text.is_empty() or key.has_undo() or key.has_redo() or key.has_ime_text():
		key.cancel_ime()
		# Godot 4.4 stores the previous text in its undo buffer. Clear
		# again from an empty buffer to erase the historical key.
		key.text = ""
		key.text = ""

func _changed() -> void:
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
	unlimited_local.disabled = not BudgetDisplay.eligible(address.text, requires_key.button_pressed, tailnet.button_pressed and app.world.ai_tailscale_http_supported(), llama.button_pressed)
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
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	if app.mode != app.Mode.GOD:
		return
	_active_generation = app.debug_world_generation
	scenario = 0
	scenario_pick.select(0)
	role_ids.clear()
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
	if preset.get("status") == "loaded":
		alias.text = preset.profile
		address.text = preset.base
		model.text = preset.model
		llama.set_pressed_no_signal(preset.llama)
	_changed()
	preset_hint.text = LocalAIPreset.hint(app, preset)
	preset_hint.visible = not preset_hint.text.is_empty()
	if not preset_hint.text.is_empty(): feedback.text = preset_hint.text
	_return_focus = weakref(get_viewport().gui_get_focus_owner()) if get_viewport().gui_get_focus_owner() != null else weakref(app.find_child("StartAIWorld", true, false))
	_suspend_outside_focus(app)
	show()
	_show_step(0)
	set_process(true)

func close() -> void:
	if not visible and not _busy: return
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
		"unlimited_local_llama_required": return BudgetDisplay.consent(app)
		"catalog_pending": return _tr("上一個測試尚未完成。", "Previous test still running.")
		"invalid_profile": return _tr("位址或授權不符規則。僅允許需要 API Key 的遠端 HTTPS、本機迴圈或明確驗證的 Windows Tailscale HTTP。", "Invalid address or permissions. Use remote HTTPS with API key, loopback or explicitly verified Windows Tailnet HTTP.")
		"credential_missing", "credential_unavailable", "invalid_key": return _tr("API Key 無法使用；請輸入有效金鑰或手填模型。", "API key unavailable. Enter a valid key or use manual model entry.")
		"tailnet_unsupported", "tailnet_route_unverified": return _tr("Tailscale 路由未通過驗證。請用 HTTPS 或手動 SSH 轉送到本機。", "Tailnet route not verified. Use HTTPS or manual SSH loopback forwarding.")
		"timeout": return _tr("連線逾時，請檢查服務。可手填模型後再使用。", "Connection timed out. Check the service; manual model entry is available.")
		"http_status": return _tr("API 回傳 HTTP %d；請檢查服務或金鑰。可手填模型。", "API returned HTTP %d. Check service and key, or enter the model manually.") % status
		_: return _tr("未取得有效模型清單；可手填模型。", "No valid model catalog; manual model entry is available.")

func _probe() -> void:
	if not _allowed() or _busy: return
	var endpoint: String = app.world.wizard_chat_endpoint(address.text)
	if endpoint.is_empty():
		feedback.text = _probe_error("invalid_profile")
		return
	if requires_key.button_pressed and key.text.is_empty():
		feedback.text = _probe_error("credential_missing")
		return
	var error: String = app.world.begin_ai_model_probe(alias.text.strip_edges(), endpoint, requires_key.button_pressed, tailnet.button_pressed, key.text if requires_key.button_pressed else "")
	if not error.is_empty():
		feedback.text = _probe_error(error)
		return
	_busy = true
	_probe_rev = _draft_rev
	_probe_world = app.world
	catalog.clear()
	_tested_models.clear()
	feedback.text = _tr("正在讀取模型清單…不會傳送推論或遊戲資料。", "Reading catalog… no inference or game data sent.")
	probe_button.disabled = true

func _process(_delta: float) -> void:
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
			_reset_unlimited()
			_refresh_unlimited()
		feedback.text = _tr("API／清單測試成功：%d 個模型。尚未送出推論或驗證遊戲決策。", "API/catalog tested: %d models. Inference and decisions are not tested.") % _tested_models.size()
	else:
		feedback.text = _probe_error(str(data.get("error", "")), int(data.get("status", 0)))

func _save() -> void:
	if not _allowed() or _busy: return
	var id := alias.text.strip_edges()
	var endpoint: String = app.world.wizard_chat_endpoint(address.text)
	var model_name := model.text.strip_edges()
	if endpoint.is_empty() or model_name.is_empty() or id.is_empty():
		feedback.text = _tr("請先填妥名稱、位址與模型。", "Enter alias, service address and model first.")
		return
	var existing: Array = app._read_ai_status().get("profiles", [])
	var retry_key := _key_needed and id == _created_id and endpoint == _created_endpoint and model_name == _created_model and requires_key.button_pressed and not tailnet.button_pressed
	if not retry_key:
		for profile: Dictionary in existing:
			if str(profile.id) == id:
				feedback.text = _tr("名稱已存在，請直接指派既有連線或改用新名稱；不覆寫進階設定。", "Alias already exists. Assign the existing connection or use a new alias; no advanced profiles are overwritten.")
				return
		if requires_key.button_pressed and key.text.is_empty():
			feedback.text = _tr("需要 API Key 時請輸入金鑰；已存在的金鑰請從進階設定管理。", "Enter the required API key. Existing credentials can be managed in advanced settings.")
			return
		var unlimited := unlimited_local.button_pressed
		if unlimited and (_unlimited_identity != _unlimited_signature() or not BudgetDisplay.eligible(address.text, requires_key.button_pressed, tailnet.button_pressed and app.world.ai_tailscale_http_supported(), llama.button_pressed)):
			_reset_unlimited()
			feedback.text = BudgetDisplay.consent(app)
			return
		var error: String = app.world.set_ai_profile_with_budget_mode(id, endpoint, model_name, requires_key.button_pressed, tailnet.button_pressed, llama.button_pressed, true) if unlimited else app.world.set_ai_profile_with_options(id, endpoint, model_name, requires_key.button_pressed, tailnet.button_pressed, llama.button_pressed)
		if not error.is_empty():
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
			feedback.text = _tr("連線已設定但金鑰未儲存；請重試或至進階 AI 設定完成。", "Profile configured but key not stored. Retry or complete via advanced AI settings.")
			return
		_key_needed = false
	_clear_key()
	app.ai_panel.refresh()
	app._refresh_ai_profile_choices(app._read_ai_status())
	var preset: Dictionary = app.local_ai_preset
	if preset.get("status") == "loaded" and id == preset.profile and address.text.strip_edges() == preset.base and model_name == preset.model and not requires_key.button_pressed and not tailnet.button_pressed:
		_preset_roles_id = id
	var tested := model_name in _tested_models
	feedback.text = _tr("連線已設定；%s；尚未送出推論。", "Connection configured; %s; no inference sent.") % (_tr("API／模型清單已測試", "API/catalog tested") if tested else _tr("API 未測試", "API not tested"))
	if unlimited_local.button_pressed:
		feedback.text += " · " + BudgetDisplay.unlimited_label(app)
		_reset_unlimited()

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

func _build_roles() -> void:
	var previous_budget := int(budget.value) if is_instance_valid(budget) else 12
	app._clear_children(roles_box)
	role_picks.clear()
	role_caption = _role_names()
	available = _profile_options(app._read_ai_status())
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
	if visible and step == 2 and available != _profile_options(state):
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
	heading.text = _tr("開始 AI 世界 · %d / 4", "Start AI World · %d / 4") % (step+1) + "\n" + [_tr("選擇情境","Scenario"),_tr("連接 AI","Connections"),_tr("分配角色","Assignments"),_tr("確認並開始","Confirm")][step]
	scroll.scroll_vertical = 0
	back.visible = step > 0
	next.visible = step < 3
	finish.visible = step == 3
	if step == 2: _build_roles()
	next.disabled = step == 2 and not _valid_roles()
	if step == 3:
		var lines := PackedStringArray()
		lines.append(scenario_pick.get_item_text(scenario))
		lines.append(_tr("每 60 Tick 決策；有限模式每位最多 %d 次、連線 40 次、工作階段有限請求 100 次。標記不限次數的自架模型不受上述次數限制。", "Decide every 60 ticks; limited mode: %d per agent, 40 per profile, 100 limited attempts per session. Confirmed self-hosted unlimited models are exempt from these attempt caps.") % (8 if scenario == 0 else int(budget.value)))
		for i in range(role_caption.size()): lines.append("%s：%s" % [role_caption[i], available.get(role_ids[i], "?")])
		lines.append(_tr("已設定不等於推論成功；世界開始後才由核心驗證決策。", "Configured does not mean inference succeeded; decisions are validated after the world starts."))
		summary.text = "\n".join(lines)
		finish.disabled = not _valid_roles()
	_focus_step()

func _next() -> void:
	if not _allowed() or (step == 2 and not _valid_roles()): return
	if step < 3: _show_step(step+1)

func _back() -> void:
	if step > 0: _show_step(step-1)

func _finish() -> void:
	if not _allowed() or not _valid_roles() or step != 3: return
	var state: Dictionary = app._read_ai_status()
	app._refresh_ai_profile_choices(state)
	if available != _profile_options(state):
		_show_step(2)
		return
	var target: Control = app.valley_panel if scenario == 0 else app.chronicle_panel
	for i in range(role_ids.size()):
		var index: int = target.aliases.find(role_ids[i])
		if index < 0:
			_show_step(2)
			return
		target.picks[i].select(index)
	if scenario == 1: target.budget.value = budget.value
	var before: int = app.debug_world_generation
	target.start.pressed.emit()
	if app.debug_world_generation != before: close()
