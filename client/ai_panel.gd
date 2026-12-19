extends VBoxContainer
## Model connections are optional. Only Rust talks to a configured provider.
## This panel does not read back credentials or display provider response text.
const MAX_REPORTS := 8
const ROLE_TRIBE := 0
const ROLE_RESIDENT := 1

var app: Control
var settings_box: VBoxContainer
var status: Label
var scope: Label
var feedback: Label
var profile_status: Label
var config_toggle: CheckButton
var profile_id: LineEdit
var endpoint: LineEdit
var model: LineEdit
var requires_key: CheckButton
var pause_on_failure: CheckButton
var credential: LineEdit
var actor_type: OptionButton
var actors: OptionButton
var profiles: OptionButton
var period: SpinBox
var budget: SpinBox
var configure_button: Button
var trigger_button: Button
var actor_ids: Array[int] = []
var profile_ids: Array[String] = ["local"]
var active_world: Object
var restore_actor_id := 0

func setup(owner_app: Control) -> void:
	app = owner_app
	add_child(app._label(app._tr("模型與 AI", "Models and AI"), 16, app.MINT))
	status = app._label("", 13, app.MUTED)
	status.name = "AIReports"
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(status)
	scope = app._label(app._tr("預設離線。外部模型僅在指定連線後收到遊戲觀察，不可使用系統工具或決定世界規則。",
		"Offline by default. Assigned external models receive game observations only; they cannot use system tools or change game rules."), 12, app.MUTED)
	scope.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(scope)
	config_toggle = CheckButton.new()
	config_toggle.name = "AIToggle"
	config_toggle.text = app._tr("AI 設定（上帝模式）", "AI settings (God mode)")
	config_toggle.toggled.connect(_show_config)
	add_child(config_toggle)
	settings_box = VBoxContainer.new()
	settings_box.name = "AISettings"
	add_child(settings_box)
	settings_box.add_child(app._label(app._tr("連線設定", "Provider profile"), 14, app.MINT))
	profile_id = _field("AIProfileID", app._tr("連線 ID（英數、.、_、-）", "Profile ID (letters, digits, ., _, -)"), 32)
	endpoint = _field("AIEndpoint", app._tr("完整 /v1/chat/completions URL", "Full /v1/chat/completions URL"), 512)
	endpoint.tooltip_text = app._tr("輸入包含 /chat/completions 的 URL。僅允許本機迴環使用 HTTP，其餘需 HTTPS。",
		"Enter the complete URL including /chat/completions. HTTP is allowed only for the local loopback; other providers require HTTPS.")
	model = _field("AIModel", app._tr("模型名稱", "Model name"), 128)
	requires_key = CheckButton.new()
	requires_key.text = app._tr("此連線需要 API Key", "This provider requires an API key")
	requires_key.button_pressed = true
	settings_box.add_child(requires_key)
	settings_box.add_child(app._button(app._tr("儲存連線（僅本次工作階段）", "Save profile for this session"), _save_profile, "AIProfileSave"))
	credential = _field("AICredential", app._tr("API Key（只輸入，不會顯示）", "API key (write-only)"), 1024)
	credential.secret = true
	credential.context_menu_enabled = false
	credential.text_submitted.connect(func(_value: String) -> void: _store_key())
	var vault := VBoxContainer.new()
	settings_box.add_child(vault)
	vault.add_child(app._button(app._tr("存入系統憑證", "Store in system keychain"), _store_key, "AIKeySave"))
	vault.add_child(app._button(app._tr("移除金鑰", "Remove key"), _remove_key, "AIKeyRemove"))
	profile_status = app._label("", 12, app.MUTED)
	profile_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings_box.add_child(profile_status)
	settings_box.add_child(HSeparator.new())
	settings_box.add_child(app._label(app._tr("代理配置與限制", "Agent and limits"), 14, app.MINT))
	actor_type = app._options(settings_box, ["部落", "重要居民"] if app.chinese else ["Tribe", "Important resident"], "AIActorType")
	actor_type.item_selected.connect(func(_kind: int) -> void:
		restore_actor_id = 0
		actor_ids.clear()
		actors.clear()
		_refresh_actors())
	actors = app._options(settings_box, [], "AIActor")
	actors.item_selected.connect(func(_index: int) -> void: _refresh_actions())
	profiles = app._options(settings_box, [app._tr("傳統 AI（離線）", "Traditional AI (offline)")], "AIAgentProfile")
	var limits := _row()
	period = app._number(limits, app._tr("間隔 Tick", "Ticks"), 10, 3600, 30, "AIPeriod")
	budget = app._number(limits, app._tr("請求上限", "Requests"), 1, 100, 6, "AIBudget")
	var note: Label = app._label(app._tr("限制是這次執行期間的外部請求次數，不是金額：每連線最多 40 次，全域最多 100 次。離線不發送請求。", "Session limits count external calls, not money: 40 per profile and 100 total. Offline sends no requests."), 12, app.MUTED)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings_box.add_child(note)
	pause_on_failure = CheckButton.new()
	pause_on_failure.text = app._tr("失敗時暫停此模型代理", "Pause this model agent on failure")
	pause_on_failure.tooltip_text = app._tr("未勾選時回到傳統規則；不會停止世界模擬。", "Unchecked: fall back to traditional rules. This does not pause the world.")
	settings_box.add_child(pause_on_failure)
	var apply := VBoxContainer.new()
	settings_box.add_child(apply)
	configure_button = app._button(app._tr("套用配置", "Apply assignment"), _assign, "AIAssign")
	trigger_button = app._button(app._tr("手動觸發", "Trigger decision"), _trigger, "AITrigger")
	apply.add_child(configure_button)
	apply.add_child(trigger_button)
	feedback = app._label("", 13, app.MUTED)
	feedback.name = "AIFeedback"
	feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings_box.add_child(feedback)
	_show_config(false)
	_refresh_actions()

func _row() -> HBoxContainer:
	var result := HBoxContainer.new()
	settings_box.add_child(result)
	return result

func _field(id: String, label: String, limit: int) -> LineEdit:
	var result := LineEdit.new()
	result.name = id
	result.placeholder_text = label
	result.max_length = limit
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	settings_box.add_child(result)
	return result

func _is_god() -> bool:
	return app.mode == app.Mode.GOD

func _show_config(show_settings: bool) -> void:
	settings_box.visible = show_settings and _is_god()
	if not settings_box.visible:
		credential.clear()
		if profile_status != null:
			profile_status.text = ""

func refresh_controls() -> void:
	config_toggle.visible = _is_god()
	_show_config(config_toggle.button_pressed)

func refresh() -> void:
	refresh_controls()
	if active_world != app.world:
		active_world = app.world
		actor_ids.clear()
		restore_actor_id = 0
		actors.clear()
		credential.clear()
	var state: Variant = JSON.parse_string(app.world.ai_status_json())
	if not state is Dictionary:
		status.text = app._tr("暫無 AI 狀態。", "No AI status available.")
		return
	_render_reports(state.get("reports", []), state.get("profiles", []), state.get("agents", []))
	if _is_god():
		var valid_profiles: Array[String] = ["local"]
		var model_rows := PackedStringArray()
		for entry: Dictionary in state.get("profiles", []):
			var id := str(entry.get("id", ""))
			if not id.is_empty() and id != "local":
				valid_profiles.append(id)
				var model_name := str(entry.get("model", "")).strip_edges().replace("\n", " ").replace("\r", " ").left(54)
				model_rows.append(app._tr("%s：%s，請求 %d 次", "%s: %s (%d requests)") % [
					id, model_name, int(entry.get("requests", 0))])
		if settings_box.visible:
			profile_status.text = "\n".join(model_rows) if not model_rows.is_empty() else app._tr("尚無外部連線。", "No external profiles.")
		if profile_ids != valid_profiles:
			var current := _profile()
			profile_ids = valid_profiles
			profiles.clear()
			profiles.add_item(app._tr("傳統 AI（離線）", "Traditional AI (offline)"))
			for id in profile_ids.slice(1):
				profiles.add_item(id)
			profiles.select(maxi(0, profile_ids.find(current)))
		_refresh_actors()

func _refresh_actors() -> void:
	var candidates: Array = app.ui_snapshot.get("tribes", []) if actor_type.selected == ROLE_TRIBE else app.ui_snapshot.get("residents", [])
	var ids: Array[int] = []
	for candidate: Dictionary in candidates:
		ids.append(int(candidate.id))
	if ids == actor_ids and actors.item_count > 0:
		_refresh_actions()
		return
	var remember := _actor_id()
	if remember == 0:
		remember = app.tribes_panel.tribe_id if actor_type.selected == ROLE_TRIBE else app.follow_id
	if restore_actor_id > 0:
		remember = restore_actor_id
	actor_ids = ids
	actors.clear()
	for candidate: Dictionary in candidates:
		actors.add_item("#%d · %s" % [int(candidate.id), app._species_name(str(candidate.species))])
	if ids.is_empty():
		actors.add_item(app._tr("目前沒有可配置對象", "No available agents"))
	actors.select(maxi(0, ids.find(remember)))
	restore_actor_id = 0
	_refresh_actions()

func _actor_id() -> int:
	return actor_ids[actors.selected] if actors.selected >= 0 and actors.selected < actor_ids.size() else 0

func _profile() -> String:
	return profile_ids[profiles.selected] if profiles.selected >= 0 and profiles.selected < profile_ids.size() else "local"

func _refresh_actions() -> void:
	var allowed := _is_god() and _actor_id() > 0
	configure_button.disabled = not allowed
	trigger_button.disabled = not allowed

func _save_profile() -> void:
	if not _is_god():
		return
	var error: String = app.world.set_ai_profile(profile_id.text.strip_edges(), endpoint.text.strip_edges(), model.text.strip_edges(), requires_key.button_pressed)
	feedback.text = app._tr("連線已設定，尚未送出模型請求。", "Profile saved. No model request has been sent.") if error.is_empty() else app._tr("無法儲存：請檢查連線 ID、端點、模型與連線數量。", "Could not save. Check the profile ID, URL, model and profile limit.")
	refresh()

func _store_key() -> void:
	var entered := credential.text
	credential.clear()
	if not _is_god() or entered.is_empty():
		return
	var error: String = app.world.set_ai_key(profile_id.text.strip_edges(), entered)
	feedback.text = app._tr("金鑰已存入系統憑證。", "Key stored in the system keychain.") if error.is_empty() else app._tr("未儲存金鑰：請先建立連線，並確認系統憑證服務可用。", "Key not stored. Create the profile first and verify the system keychain is available.")

func _remove_key() -> void:
	credential.clear()
	if not _is_god():
		return
	var error: String = app.world.remove_ai_key(profile_id.text.strip_edges())
	feedback.text = app._tr("已移除系統憑證中的金鑰。", "Key removed from the system keychain.") if error.is_empty() else app._tr("未移除金鑰：請確認連線 ID 與系統憑證服務。", "Key not removed. Check the profile ID and system keychain.")

func _assign() -> void:
	if not _is_god() or _actor_id() == 0:
		return
	var error: String = app.world.configure_ai_agent_fallback(actor_type.selected, _actor_id(), _profile(),
		int(period.value), int(budget.value), pause_on_failure.button_pressed)
	feedback.text = app._tr("已儲存代理配置。", "Agent assignment saved.") if error.is_empty() else app._tr("未套用：請檢查對象、連線與請求限制。", "Not assigned. Check the agent, profile and request limits.")
	refresh()

func _trigger() -> void:
	if not _is_god() or _actor_id() == 0:
		return
	var error: String = app.world.trigger_ai_agent(actor_type.selected, _actor_id())
	feedback.text = app._tr("已要求決策；實際結果將由核心驗證。", "Decision requested; the core will validate the result.") if error.is_empty() else app._tr("未觸發：請先配置代理，並檢查限制或既有要求。", "Not triggered. Assign the agent first, then check the limit or pending request.")
	refresh()

func _render_reports(reports: Array, connections: Array, agents: Array) -> void:
	var rows := PackedStringArray()
	var calls := 0
	var by_provider := 0
	var in_tokens := 0
	var out_tokens := 0
	var errors := 0
	for connection: Dictionary in connections:
		calls += int(connection.get("requests", 0))
		by_provider += int(connection.get("usage_reported", 0))
		in_tokens += int(connection.get("prompt_tokens", 0))
		out_tokens += int(connection.get("completion_tokens", 0))
		errors += int(connection.get("transport_errors", 0))
	if calls > 0:
		rows.append(app._tr("外部請求 %d｜連線錯誤 %d", "External requests %d | Transport errors %d") % [calls, errors])
		if by_provider > 0:
			rows.append(app._tr("模型回報 %d 次：輸入 %d／輸出 %d token", "Provider usage from %d calls: %d input / %d output tokens") % [by_provider, in_tokens, out_tokens])
		else:
			rows.append(app._tr("服務目前未回報 token 數。", "No token counts reported by the provider."))
	else:
		rows.append(app._tr("外部請求 0；傳統 AI 可離線運作。", "External requests: 0. Traditional AI works offline."))
	var pending := 0
	var paused := 0
	var external := 0
	var attempts := 0
	var allowed := 0
	for agent: Dictionary in agents:
		if agent.get("in_flight", false) or agent.get("pending", false):
			pending += 1
		if agent.get("paused", false):
			paused += 1
		if agent.get("external", false):
			external += 1
		attempts += int(agent.get("used_attempts", 0))
		allowed += int(agent.get("attempt_budget", 0))
	if not agents.is_empty():
		rows.append(app._tr("代理 %d｜外部 %d｜等待 %d｜暫停 %d", "%d agents | %d external | %d pending | %d paused") % [agents.size(), external, pending, paused])
		if attempts > 0:
			rows.append(app._tr("代理使用次數 %d／配置總量 %d", "Agent attempts %d / %d assigned") % [attempts, allowed])
	var seen := {}
	for i in range(reports.size() - 1, -1, -1):
		var report: Dictionary = reports[i]
		var actor: Dictionary = report.get("agent", {})
		var kind := str(actor.get("kind", ""))
		var id := int(actor.get("id", 0))
		var handle := "%s:%d" % [kind, id]
		if id <= 0 or not kind in ["tribe", "resident"] or seen.has(handle):
			continue
		seen[handle] = true
		rows.append(_report(report, kind, id))
		if seen.size() >= MAX_REPORTS:
			break
	status.text = "\n".join(rows)

func _report(report: Dictionary, kind: String, target: int) -> String:
	var role: String = app._tr("部落", "Tribe") if kind == "tribe" else app._tr("居民", "Resident")
	var labels := {
		"local_rules": app._tr("傳統規則", "Offline rules"),
		"queued": app._tr("提案通過檢查，等候套用", "Proposal validated, awaiting application"),
		"wait": app._tr("決策：等待", "Decision: wait"),
		"executed": app._tr("已由核心執行", "Applied by core"),
		"rejected": app._tr("執行時遭核心拒絕", "Rejected by core"),
		"fallback": app._tr("改用傳統規則", "Offline fallback"),
		"paused": app._tr("代理已暫停", "Agent paused"),
	}
	var reasons := {
		"stale": app._tr("資料已更新", "world changed"),
		"timeout": app._tr("模型逾時", "timed out"),
		"budget": app._tr("達請求限制", "request limit"),
		"invalid_proposal": app._tr("提案格式錯誤", "invalid proposal"),
		"unauthorized": app._tr("提案超出權限", "proposal outside scope"),
		"world_queue_full": app._tr("世界指令佇列已滿", "world queue full"),
		"provider_failure": app._tr("模型連線失敗", "provider failure"),
		"exhausted": app._tr("已達重試限制", "retry limit"),
	}
	var title: String = labels.get(str(report.get("outcome", "")), app._tr("等候決策", "Waiting for decision"))
	var note: String = reasons.get(str(report.get("reason", "")), "")
	if not note.is_empty():
		title += " (%s)" % note
	return "%s #%d · %s · Tick %d" % [role, target, title, int(report.get("tick", 0))]
