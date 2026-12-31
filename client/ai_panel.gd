extends VBoxContainer
## Model connections are optional. Only Rust talks to a configured provider.
## This panel does not read back credentials or display provider response text.
const BudgetDisplay = preload("res://ai_budget_display.gd")
const LocalAIPreset = preload("res://local_ai_preset.gd")
const MAX_REPORTS := 8
const ROLE_TRIBE := 0
const ROLE_RESIDENT := 1

var app: Control
var settings_box: VBoxContainer
var status: Label
var scope: Label
var feedback: Label
var profile_status: Label
var profile_feedback: Label
var preset_hint: Label
var _preset_applied := false
var tailnet_warning: Label
var llama_cpp_help: Label
var config_toggle: CheckButton
var profile_id: LineEdit
var endpoint: LineEdit
var model: LineEdit
var requires_key: CheckButton
var tailnet_http: CheckButton
var llama_cpp_compatibility: CheckButton
var unlimited_local: CheckButton
var _unlimited_identity: Array = []
var pause_on_failure: CheckButton
var credential: LineEdit
var key_save: Button
var key_remove: Button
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
var _require_key_before_tailnet := true
var _tailnet_draft_identity: Array[String] = []
var _llama_cpp_draft_identity: Array[String] = []
var _saved_tailnet_profiles: Dictionary = {}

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
	config_toggle.text = app._tr("進階 AI 連線與代理設定（上帝模式）", "Advanced AI connections and agents (God mode)")
	config_toggle.toggled.connect(_show_config)
	add_child(config_toggle)
	settings_box = VBoxContainer.new()
	settings_box.name = "AISettings"
	add_child(settings_box)
	settings_box.add_child(app._label(app._tr("連線設定", "Provider profile"), 14, app.MINT))
	preset_hint = app._label(LocalAIPreset.hint(app, app.local_ai_preset), 12, app.MUTED)
	preset_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	preset_hint.visible = not preset_hint.text.is_empty()
	settings_box.add_child(preset_hint)
	profile_id = _field("AIProfileID", app._tr("連線 ID（英數、.、_、-）", "Profile ID (letters, digits, ., _, -)"), 32)
	endpoint = _field("AIEndpoint", app._tr("完整 /v1/chat/completions URL", "Full /v1/chat/completions URL"), 512)
	endpoint.tooltip_text = app._tr("請輸入完整的 Chat Completions 網址。預設使用 HTTPS；本機迴環與明確啟用的 Tailscale HTTP 另有規則。",
		"Enter the full Chat Completions URL. Use HTTPS by default; loopback and explicitly enabled Tailscale HTTP have separate rules.")
	model = _field("AIModel", app._tr("模型名稱", "Model name"), 128)
	requires_key = CheckButton.new()
	requires_key.name = "AIRequiresKey"
	requires_key.text = app._tr("此連線需要 API Key", "This provider requires an API key")
	requires_key.button_pressed = true
	settings_box.add_child(requires_key)
	tailnet_http = CheckButton.new()
	tailnet_http.name = "AITailnetHttp"
	tailnet_http.text = app._tr("允許 Tailscale HTTP（此連線）", "Allow Tailscale HTTP for this profile")
	tailnet_http.toggled.connect(_toggle_tailnet)
	settings_box.add_child(tailnet_http)
	tailnet_warning = app._label("", 12, app.MUTED)
	tailnet_warning.name = "AITailnetWarning"
	tailnet_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings_box.add_child(tailnet_warning)
	llama_cpp_compatibility = CheckButton.new()
	llama_cpp_compatibility.name = "AILlamaCppCompatibility"
	llama_cpp_compatibility.text = app._tr("llama.cpp 相容模式", "llama.cpp compatibility mode")
	llama_cpp_compatibility.toggled.connect(_toggle_llama_cpp)
	settings_box.add_child(llama_cpp_compatibility)
	var llama_hint: String = app._tr(
		"僅套用這條連線、本次有效，不寫入設定或存檔。推理模型若逾時或輸出截斷，預設改用遊戲規則（可另選暫停代理）。",
		"Only for this connection and session. Not written to settings or saves. If a reasoning model times out or truncates its output, the default is to use game rules; you can choose to pause the agent instead.")
	llama_cpp_compatibility.tooltip_text = llama_hint
	llama_cpp_help = app._label(llama_hint, 12, app.MUTED)
	llama_cpp_help.name = "AILlamaCppCompatibilityHelp"
	llama_cpp_help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings_box.add_child(llama_cpp_help)
	unlimited_local = CheckButton.new()
	unlimited_local.name = "AIUnlimitedLocal"
	unlimited_local.text = app._tr("自架 llama.cpp：不限次數", "Self-hosted llama.cpp: unlimited attempts")
	unlimited_local.tooltip_text = BudgetDisplay.consent(app)
	unlimited_local.toggled.connect(_toggle_unlimited)
	settings_box.add_child(unlimited_local)
	var unlimited_help: Label = app._label(BudgetDisplay.consent(app), 12, app.MUTED)
	unlimited_help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings_box.add_child(unlimited_help)
	requires_key.toggled.connect(func(_enabled: bool):
		_reset_unlimited()
		_refresh_unlimited())
	for field: LineEdit in [profile_id, endpoint, model]:
		field.text_changed.connect(_profile_draft_changed)
	settings_box.add_child(app._button(app._tr("儲存連線（僅本次工作階段）", "Save profile for this session"), _save_profile, "AIProfileSave"))
	profile_feedback = app._label("", 13, app.MUTED)
	profile_feedback.name = "AIProfileFeedback"
	profile_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings_box.add_child(profile_feedback)
	credential = _field("AICredential", app._tr("API Key（只輸入，不會顯示）", "API key (write-only)"), 1024)
	credential.secret = true
	credential.context_menu_enabled = false
	credential.text_submitted.connect(func(_value: String) -> void: _store_key())
	var vault := VBoxContainer.new()
	settings_box.add_child(vault)
	key_save = app._button(app._tr("存入系統憑證", "Store in system keychain"), _store_key, "AIKeySave")
	key_remove = app._button(app._tr("移除金鑰", "Remove key"), _remove_key, "AIKeyRemove")
	vault.add_child(key_save)
	vault.add_child(key_remove)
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
	var note: Label = app._label(app._tr("有限模式：每位代理依上方設定、每連線 40 次、工作階段有限請求共 100 次。已確認的自架不限連線不受次數上限影響；離線不發送請求。", "Limited mode: per-agent budget above, 40 per profile, 100 limited attempts per session. Explicitly confirmed self-hosted unlimited connections are exempt from attempt caps. Offline sends no requests."), 12, app.MUTED)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	settings_box.add_child(note)
	pause_on_failure = CheckButton.new()
	pause_on_failure.name = "AIPauseOnFailure"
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
		_clear_credential()
		_reset_tailnet_draft()
		_reset_llama_cpp_draft()
		if profile_status != null:
			profile_status.text = ""
		if profile_feedback != null:
			profile_feedback.text = ""
	_refresh_tailnet_controls()
	llama_cpp_compatibility.disabled = not _is_god()
	_refresh_unlimited()
	if settings_box.visible and not _preset_applied and active_world == app.world:
		_preset_applied = true
		var preset: Dictionary = app.local_ai_preset
		if preset.get("status") == "loaded" and profile_id.text.is_empty() and endpoint.text.is_empty() and model.text.is_empty():
			profile_id.text = preset.profile
			endpoint.text = app.world.wizard_chat_endpoint(preset.base)
			model.text = preset.model
			requires_key.set_pressed_no_signal(false)
			llama_cpp_compatibility.set_pressed_no_signal(preset.llama)
			if preset.llama: _toggle_llama_cpp(true)
			_refresh_unlimited()

func refresh_controls() -> void:
	config_toggle.visible = _is_god()
	_show_config(config_toggle.button_pressed)

func refresh(public_state: Variant = null) -> void:
	refresh_controls()
	if active_world != app.world:
		active_world = app.world
		actor_ids.clear()
		restore_actor_id = 0
		actors.clear()
		_clear_credential()
		_reset_tailnet_draft()
		_reset_llama_cpp_draft()
		_saved_tailnet_profiles.clear()
	var state: Variant = public_state if public_state is Dictionary else JSON.parse_string(app.world.ai_status_json())
	if not state is Dictionary:
		status.text = app._tr("暫無 AI 狀態。", "No AI status available.")
		return
	_render_reports(state.get("reports", []), state.get("profiles", []), state.get("agents", []), state)
	if _is_god():
		var valid_profiles: Array[String] = ["local"]
		var option_labels: Array[String] = [app._tr("傳統 AI（離線）", "Traditional AI (offline)")]
		var model_rows := PackedStringArray()
		_saved_tailnet_profiles.clear()
		for entry: Dictionary in state.get("profiles", []):
			var id := str(entry.get("id", ""))
			if not id.is_empty() and id != "local":
				valid_profiles.append(id)
				option_labels.append(id + (" · " + BudgetDisplay.unlimited_label(app) if entry.get("unlimited", false) else ""))
				var model_name := str(entry.get("model", "")).strip_edges().replace("\n", " ").replace("\r", " ").left(54)
				var row: String = app._tr("%s：%s，嘗試 %d 次", "%s: %s (%d attempts)") % [
					id, model_name, int(entry.get("requests", 0))]
				row += " · " + BudgetDisplay.profile_usage(app, entry)
				if bool(entry.get("tailscale_http", false)):
					_saved_tailnet_profiles[id] = true
					row += app._tr(" · Tailscale HTTP（無金鑰）", " · Tailscale HTTP (no key)")
				var error_code := str(entry.get("last_error_kind", ""))
				var reason := _tailnet_error(error_code) if bool(entry.get("tailscale_http", false)) else ""
				if bool(entry.get("llama_cpp_compatibility", false)):
					row += app._tr(" · llama.cpp 相容模式", " · llama.cpp compatibility mode")
					if reason.is_empty():
						reason = _llama_cpp_error(error_code)
				if not reason.is_empty():
					row += "\n" + reason
				model_rows.append(row)
		_refresh_tailnet_controls()
		if settings_box.visible:
			profile_status.text = "\n".join(model_rows) if not model_rows.is_empty() else app._tr("尚無外部連線。", "No external profiles.")
		var displayed: Array[String] = []
		for i in range(profiles.item_count): displayed.append(profiles.get_item_text(i))
		if profile_ids != valid_profiles or displayed != option_labels:
			var current := _profile()
			profile_ids = valid_profiles
			profiles.clear()
			for label in option_labels:
				profiles.add_item(label)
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

func _draft_identity() -> Array[String]:
	return [profile_id.text.strip_edges(), endpoint.text.strip_edges(), model.text.strip_edges()]

func _clear_credential() -> void:
	if not credential.text.is_empty() or credential.has_undo() or credential.has_redo() or credential.has_ime_text():
		credential.cancel_ime()
		# Godot 4.4 seeds a fresh undo entry from the previous text.
		# Clear again from an already empty buffer, so no historical key
		# can be recovered even if the editor later becomes editable.
		credential.text = ""
		credential.text = ""

func _reset_tailnet_draft() -> void:
	if tailnet_http.button_pressed:
		tailnet_http.set_pressed_no_signal(false)
		requires_key.set_pressed_no_signal(_require_key_before_tailnet)
	_tailnet_draft_identity.clear()

func _reset_llama_cpp_draft() -> void:
	_reset_unlimited()
	llama_cpp_compatibility.set_pressed_no_signal(false)
	_llama_cpp_draft_identity.clear()
	llama_cpp_help.hide()
	_refresh_unlimited()

func _toggle_llama_cpp(enabled: bool) -> void:
	if not enabled or not _is_god():
		_reset_llama_cpp_draft()
		return
	_llama_cpp_draft_identity = _draft_identity()
	llama_cpp_help.show()
	_refresh_unlimited()

func _unlimited_signature() -> Array:
	return [_draft_identity(), requires_key.button_pressed, tailnet_http.button_pressed, llama_cpp_compatibility.button_pressed]

func _reset_unlimited() -> void:
	unlimited_local.set_pressed_no_signal(false)
	_unlimited_identity.clear()

func _refresh_unlimited() -> void:
	unlimited_local.disabled = not _is_god() or not BudgetDisplay.eligible(endpoint.text, requires_key.button_pressed, tailnet_http.button_pressed and _tailnet_available(), llama_cpp_compatibility.button_pressed)
	if unlimited_local.disabled: _reset_unlimited()

func _toggle_unlimited(enabled: bool) -> void:
	_refresh_unlimited()
	if enabled and not unlimited_local.disabled:
		_unlimited_identity = _unlimited_signature()
	else:
		_reset_unlimited()

func _profile_draft_changed(_text: String) -> void:
	_reset_tailnet_draft()
	_reset_llama_cpp_draft()
	_clear_credential()
	profile_feedback.text = ""
	_refresh_tailnet_controls()

func _tailnet_available() -> bool:
	return app.world.ai_tailscale_http_supported()

func _blocks_key() -> bool:
	return tailnet_http.button_pressed or _saved_tailnet_profiles.has(profile_id.text.strip_edges())

func _refresh_tailnet_controls() -> void:
	var supported := _tailnet_available()
	tailnet_http.disabled = not supported or not _is_god()
	requires_key.disabled = tailnet_http.button_pressed
	var deny_key := _blocks_key() or not _is_god()
	credential.editable = not deny_key
	key_save.disabled = deny_key
	key_remove.disabled = deny_key
	if deny_key:
		_clear_credential()
	var warning: String
	if supported:
		warning = app._tr("預設關閉。Windows／macOS 必須確認 IPv4 流量經 Tailscale 通道，不使用 API Key。HTTP 本身沒有 TLS；只連你信任的 Tailnet 裝置。",
			"Off by default. Windows/macOS must verify an IPv4 route through Tailscale. No API key. HTTP itself has no TLS; use only a trusted tailnet peer.")
	else:
		warning = app._tr("目前只在 Windows／macOS 驗證 Tailscale 路由。此平台請使用 HTTPS 或本機迴環。",
			"Tailscale route verification is only available on Windows/macOS. Use HTTPS or loopback here.")
	tailnet_warning.text = warning
	tailnet_http.tooltip_text = warning

func _toggle_tailnet(enabled: bool) -> void:
	_reset_unlimited()
	if enabled:
		if not _is_god() or not _tailnet_available():
			tailnet_http.set_pressed_no_signal(false)
			_profile_note(_tailnet_error("tailnet_unsupported"))
			return
		_require_key_before_tailnet = requires_key.button_pressed
		requires_key.set_pressed_no_signal(false)
		_tailnet_draft_identity = _draft_identity()
	else:
		requires_key.set_pressed_no_signal(_require_key_before_tailnet)
		_tailnet_draft_identity.clear()
	_clear_credential()
	_refresh_tailnet_controls()
	_refresh_unlimited()

func _tailnet_error(code: String) -> String:
	match code:
		"tailnet_opt_in_required":
			return app._tr("未啟用 Tailscale HTTP：如確定要用此連線，請先勾選允許。",
				"Tailscale HTTP is off. Explicitly allow it for this profile first.")
		"tailnet_keys_forbidden":
			return app._tr("Tailscale HTTP 不接受 API Key，也不讀取、儲存或移除既有金鑰。需要金鑰時請使用 HTTPS。",
				"Tailscale HTTP never sends, reads, stores or removes API keys. Use HTTPS if a key is required.")
		"tailnet_route_unverified":
			return app._tr("系統未能確認 Tailscale 路由，已阻擋連線。請確認 Tailscale 已連線、位址正確，或改用 HTTPS。",
				"Blocked: The system could not verify a Tailscale route. Check Tailscale and the address, or use HTTPS.")
		"tailnet_unsupported":
			return app._tr("此平台無法驗證 Tailscale 路由，未啟用 HTTP。請使用 HTTPS 或本機迴環。",
				"This platform cannot verify a Tailscale route. Use HTTPS or loopback.")
	return ""

func _llama_cpp_error(code: String) -> String:
	match code:
		"timeout":
			return app._tr("模型回覆逾時。", "The model response timed out.")
		"invalid_response":
			return app._tr("模型未回傳完整、有效的遊戲指令。", "The model did not return a complete, valid game instruction.")
		"response_too_large":
			return app._tr("模型回覆超過大小限制。", "The model response exceeded the size limit.")
		"response_truncated":
			return app._tr("模型用完輸出額度，未完成指令。", "The model hit its output limit before finishing the instruction.")
	return ""

func _profile_note(value: String) -> void:
	profile_feedback.text = value
	feedback.text = value

func _save_profile() -> void:
	if not _is_god():
		return
	var fields := _draft_identity()
	var tailnet := tailnet_http.button_pressed
	var llama := llama_cpp_compatibility.button_pressed
	if tailnet and fields != _tailnet_draft_identity:
		_reset_tailnet_draft()
		_reset_llama_cpp_draft()
		_refresh_tailnet_controls()
		_profile_note(_tailnet_error("tailnet_opt_in_required"))
		return
	if llama and fields != _llama_cpp_draft_identity:
		_reset_llama_cpp_draft()
		_profile_note(app._tr("連線資料已更改；如需相容模式，請重新勾選。",
			"The profile changed. Select compatibility mode again if needed."))
		return
	var unlimited := unlimited_local.button_pressed
	if unlimited and (_unlimited_signature() != _unlimited_identity or not BudgetDisplay.eligible(fields[1], requires_key.button_pressed, tailnet and _tailnet_available(), llama)):
		_reset_unlimited()
		_profile_note(BudgetDisplay.consent(app))
		return
	var error: String
	if unlimited:
		error = app.world.set_ai_profile_with_budget_mode(fields[0], fields[1], fields[2], requires_key.button_pressed, tailnet, llama, true)
	elif llama:
		error = app.world.set_ai_profile_with_options(fields[0], fields[1], fields[2],
			requires_key.button_pressed, tailnet, true)
	else:
		error = app.world.set_ai_profile_with_transport(fields[0], fields[1], fields[2],
			requires_key.button_pressed, tailnet)
	var translated := _tailnet_error(error)
	if error.is_empty():
		if tailnet:
			_clear_credential()
			# This consent is retained in the validated session profile, not in
			# the form. Starting a different draft requires fresh opt-in.
			profile_id.text = ""
			endpoint.text = ""
			model.text = ""
			_reset_tailnet_draft()
			_reset_llama_cpp_draft()
			translated = app._tr("Tailscale HTTP 連線已儲存（本次工作階段、無金鑰）；未送出模型請求。",
				"Tailscale HTTP profile saved for this session without a key. No model request was sent.")
		elif llama:
			translated = app._tr("llama.cpp 相容連線已設定（本次工作階段），尚未送出模型請求。",
				"llama.cpp compatibility profile saved for this session. No model request was sent.")
		else:
			translated = app._tr("連線已設定，尚未送出模型請求。", "Profile saved. No model request has been sent.")
		if unlimited:
			translated += " · " + BudgetDisplay.unlimited_label(app)
			_reset_unlimited()
	elif translated.is_empty() and unlimited:
		translated = BudgetDisplay.consent(app)
	elif translated.is_empty():
		translated = app._tr("Tailscale HTTP 需要字面 IPv4 和完整 /v1/chat/completions 路徑，不能附金鑰。也請檢查連線 ID、模型及數量。",
			"Tailscale HTTP requires a literal IPv4 address and the full /v1/chat/completions path, with no key. Check the profile ID, model and limit too.") if tailnet else app._tr("無法儲存：請檢查連線 ID、端點、模型與連線數量。", "Could not save. Check the profile ID, URL, model and profile limit.")
	_profile_note(translated)
	refresh()
	app._refresh_ai_profile_choices(app._read_ai_status())

func _store_key() -> void:
	if _blocks_key():
		_clear_credential()
		_profile_note(_tailnet_error("tailnet_keys_forbidden"))
		return
	var entered := credential.text
	_clear_credential()
	if not _is_god() or entered.is_empty():
		return
	var error: String = app.world.set_ai_key(profile_id.text.strip_edges(), entered)
	_profile_note(app._tr("金鑰已存入系統憑證。", "Key stored in the system keychain.") if error.is_empty() else app._tr("未儲存金鑰：請先建立連線，並確認系統憑證服務可用。", "Key not stored. Create the profile first and verify the system keychain is available."))

func _remove_key() -> void:
	_clear_credential()
	if not _is_god():
		return
	if _blocks_key():
		_profile_note(_tailnet_error("tailnet_keys_forbidden"))
		return
	var error: String = app.world.remove_ai_key(profile_id.text.strip_edges())
	_profile_note(app._tr("已移除系統憑證中的金鑰。", "Key removed from the system keychain.") if error.is_empty() else app._tr("未移除金鑰：請確認連線 ID 與系統憑證服務。", "Key not removed. Check the profile ID and system keychain."))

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

func _render_reports(reports: Array, connections: Array, agents: Array, state: Dictionary = {}) -> void:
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
		rows.append(app._tr("外部連線嘗試 %d｜連線錯誤 %d", "External attempts %d | Transport errors %d") % [calls, errors])
		if by_provider > 0:
			rows.append(app._tr("模型回報 %d 次：輸入 %d／輸出 %d token", "Provider usage from %d calls: %d input / %d output tokens") % [by_provider, in_tokens, out_tokens])
		else:
			rows.append(app._tr("服務目前未回報 token 數。", "No token counts reported by the provider."))
	else:
		rows.append(app._tr("外部連線嘗試 0；傳統 AI 可離線運作。", "External attempts: 0. Traditional AI works offline."))
	for connection: Dictionary in connections:
		rows.append("%s · %s · %s" % [str(connection.get("id", "")), app._tr("已用 %d 次", "%d attempts") % int(connection.get("requests", 0)), BudgetDisplay.profile_usage(app, connection)])
	var pending := 0
	var paused := 0
	var external := 0
	var agent_rows := PackedStringArray()
	for agent: Dictionary in agents:
		if agent.get("in_flight", false) or agent.get("pending", false):
			pending += 1
		if agent.get("paused", false):
			paused += 1
		if agent.get("external", false):
			external += 1
		if agent.get("external", false):
			var actor: Dictionary = agent.get("id", {})
			agent_rows.append("%s #%d · %s · %s" % [app._tr("部落", "Tribe") if actor.get("kind") == "tribe" else app._tr("居民", "Resident"), int(actor.get("id", 0)), str(agent.get("profile", "")), BudgetDisplay.agent_usage(app, agent)])
	if not agents.is_empty():
		rows.append(app._tr("代理 %d｜外部 %d｜等待 %d｜暫停 %d", "%d agents | %d external | %d pending | %d paused") % [agents.size(), external, pending, paused])
		for row in agent_rows: rows.append(row)
	rows.append(app._tr("工作階段有限請求 %d／%d", "Session limited attempts %d / %d") % [int(state.get("limited_attempts", 0)), int(state.get("attempt_limit", 100))])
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
		"wait": app._tr("決策：等待（未新增指令）", "Decision: wait (no new order)"),
		"executed": app._tr("已由核心執行", "Applied by core"),
		"pledge_recorded": app._tr("糧約已登記（未結算）", "Pledge recorded, not settled"),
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
