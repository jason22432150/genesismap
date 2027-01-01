extends VBoxContainer
## Model connections are optional. Only Rust talks to a configured provider.
## This panel does not read back credentials or display provider response text.
const Shell = preload("res://hud_shell.gd")
const BudgetDisplay = preload("res://ai_budget_display.gd")
const LocalAIPreset = preload("res://local_ai_preset.gd")
const ThinkingPanel=preload("res://ai_thinking_panel.gd")
const MAX_REPORTS := 8
const ROLE_TRIBE := 0
const ROLE_RESIDENT := 1

var app: Control
var settings_box: VBoxContainer
var status: Label
var scope: Label
var feedback: Label
var profile_status: Label
var _management_layout: BoxContainer
var _management_card: PanelContainer
var _management_select: OptionButton
var _management_edit: Button
var _management_remove: Button
var _management_hint: Label
var _management_confirm_box: VBoxContainer
var _management_impact: Label
var _management_ticket: Dictionary = {}
var _management_rows: Dictionary = {}
var _management_id := ""
var _managed_edit_id := ""
var _managed_edit_ticket:Dictionary={}
var _managed_edit_payload:Dictionary={}
var _managed_edit_box:VBoxContainer
var _managed_edit_summary:Label
var _managed_edit_abort:Button
var _refresh_env_ticket:Dictionary={}
var _refresh_env_button:Button
var _refresh_env_box:VBoxContainer
var _refresh_env_summary:Label
var profile_feedback: Label
var preset_hint: Label
var _env_source_picker: OptionButton
var _env_sources: Array[Dictionary]=[]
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
var _learning_section: VBoxContainer
var _learning_budget: Label
var _learning_feedback: Label
var _learning_toggles: Dictionary = {}
var _learning_rollbacks: Dictionary = {}
var _learning_status: Dictionary = {}
var _learning_agents: Dictionary = {}
var _learning_generation := -1
const LEARNING_LIMITS := [12, 24, 48]
var _learning_limit: OptionButton
var _learning_limit_apply: Button
var _learning_actual_limit := -1
var _learning_commitment := -1
const WORKSPACE_PAGES := ["connection","assignment","thinking","learning","status"]
var _thinking_panel: VBoxContainer
var _thinking_legacy: Button
var workspace_page := "connection"
var workspace_active := false
var _workspace_title: Label
var _performance_section: VBoxContainer
var _performance_picker: OptionButton
var _dialogue_toggle: CheckButton
var _performance_details: Label
var _performance_feedback: Label
var _performance_last_period := -1
var _performance_period_edited := false
var _performance_available := false
var _performance_save_error := false
var _connection_group: VBoxContainer
var _connection_cards: BoxContainer
var _identity_card: PanelContainer
var _options_card: PanelContainer
var _identity_fields: VBoxContainer
var _connection_options: VBoxContainer
var _authorization_group: VBoxContainer
var _model_row: BoxContainer
var _vault_row: BoxContainer
var _capacity_probe: Button
var _capacity_feedback: Label
var _capacity_world: Object
var _capacity_busy := false
var _capacity_alias := ""
var _capacity_saved: Array[String] = []
var _meeting_controls: VBoxContainer
var _meeting_peer: OptionButton
var _meeting_limit: OptionButton
var _meeting_start: Button
var _meeting_feedback: Label
var _meeting_ready: Array[int] = []
var _meeting_peer_ids: Array[int] = []
var _meeting_enabled := false
var _catalog_probe: Button
var _catalog_picker: OptionButton
var _catalog_feedback: Label
var _catalog_busy := false
var _catalog_world: Object
var _catalog_identity: Array = []
var _catalog_key_revision := 0
var _profile_actions: HFlowContainer
var _profile_action_buttons: Array[Button] = []
var _agent_group: VBoxContainer
var _workspace_tabs: HFlowContainer
var _workspace_buttons: Dictionary = {}
var _workspace_scroll: ScrollContainer
var _workspace_stack: VBoxContainer
var _workspace_actions: ScrollContainer
var _workspace_empty: Label
var _workspace_resize_queued := false
var _learning_available := false
var _legacy_vertical_flag := Control.SIZE_FILL
var _legacy_config_caption := ""
var _workspace_wrapped_buttons: Array = []
var _workspace_roomy_state := -1
var _workspace_card_headings: Array = []


func setup(owner_app: Control) -> void:
	app = owner_app
	_workspace_title = app._label(app._tr("模型與 AI", "Models and AI"), 16, app.MINT)
	add_child(_workspace_title)
	status = app._label("", 13, app.MUTED)
	status.name = "AIReports"
	status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(status)
	scope = app._label(app._tr("預設離線。外部模型僅在指定連線後收到遊戲觀察，不可使用系統工具或決定世界規則。",
		"Offline by default. Assigned external models receive game observations only; they cannot use system tools or change game rules."), 12, app.MUTED)
	scope.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(scope)
	_setup_performance()
	config_toggle = CheckButton.new()
	config_toggle.name = "AIToggle"
	config_toggle.text = app._tr("進階 AI 連線與代理設定（上帝模式）", "Advanced AI connections and agents (God mode)")
	config_toggle.toggled.connect(_show_config)
	add_child(config_toggle)
	settings_box = VBoxContainer.new()
	settings_box.name = "AISettings"
	add_child(settings_box)
	_connection_group=app._column(settings_box)
	_connection_cards=BoxContainer.new()
	_connection_cards.name="AIWorkspaceCards"
	_connection_cards.vertical=true
	_connection_cards.add_theme_constant_override("separation",12)
	_connection_group.add_child(_connection_cards)
	_identity_card=PanelContainer.new()
	_options_card=PanelContainer.new()
	for card in [_identity_card,_options_card]:
		card.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		card.size_flags_vertical=Control.SIZE_SHRINK_BEGIN
		card.add_theme_stylebox_override("panel",StyleBoxEmpty.new())
		_connection_cards.add_child(card)
	_identity_fields=app._column(_identity_card)
	_connection_options=app._column(_options_card)
	_connection_options.name="AIConnectionAdvanced"
	_identity_fields.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_connection_options.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_card_heading(_identity_fields,"resource",app._tr("新增或修改連線","Add or edit connection"),app._tr("連線設定","Provider profile"))
	_card_heading(_connection_options,"settings",app._tr("進階連線選項","Advanced options"),app._tr("進階連線選項","Advanced options"))
	preset_hint = app._label(LocalAIPreset.hint(app, app.local_ai_preset), 12, app.MUTED)
	preset_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	preset_hint.visible = not preset_hint.text.is_empty()
	_identity_fields.add_child(preset_hint)
	_env_sources=LocalAIPreset.sources(app.local_ai_preset)
	var source_labels:Array=[app._tr("選擇 .env 來源／手動輸入","Select .env source / manual entry")]
	for source:Dictionary in _env_sources:
		source_labels.append(str(source.profile)+" · "+str(source.model))
	_env_source_picker=app._options(_identity_fields,source_labels,"AIEnvSource")
	_env_source_picker.tooltip_text=app._tr("選取來源只取代未儲存的連線草稿，不會儲存、連線或自動啟用不限次數。","Selecting a source replaces only the unsaved draft; no saving, connecting or unlimited consent.")
	_env_source_picker.visible=_env_sources.size()>1
	_env_source_picker.item_selected.connect(_choose_env_source)
	profile_id = _field(_identity_fields, "AIProfileID", app._tr("連線 ID（英數、.、_、-）", "Profile ID (letters, digits, ., _, -)"), 32)
	endpoint = _field(_identity_fields, "AIEndpoint", app._tr("完整 /v1/chat/completions URL", "Full /v1/chat/completions URL"), 512)
	endpoint.tooltip_text = app._tr("請輸入完整的 Chat Completions 網址。預設使用 HTTPS；本機迴環與明確啟用的 Tailscale HTTP 另有規則。",
		"Enter the full Chat Completions URL. Use HTTPS by default; loopback and explicitly enabled Tailscale HTTP have separate rules.")
	model = _field(_identity_fields, "AIModel", app._tr("模型名稱", "Model name"), 160)
	_model_row=BoxContainer.new()
	_model_row.vertical=true
	_model_row.add_theme_constant_override("separation",8)
	_identity_fields.add_child(_model_row)
	model.reparent(_model_row,false)
	model.size_flags_stretch_ratio=2.0
	_catalog_probe=app._button(app._tr("搜尋服務模型", "Discover server models"), _discover_models, "AIModelProbe")
	_catalog_probe.tooltip_text=app._tr("讀取指定服務的模型清單，不發送推論。", "Read this server's model catalog without inference.")
	_catalog_probe.clip_text=true
	_catalog_probe.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_model_row.add_child(_catalog_probe)
	_catalog_picker=OptionButton.new()
	_catalog_picker.name="AIModelCatalog"
	_catalog_picker.fit_to_longest_item=false
	_catalog_picker.clip_text=true
	_catalog_picker.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_catalog_picker.custom_minimum_size=Vector2(72,Shell.COMPACT_HEIGHT)
	_catalog_picker.disabled=true
	_catalog_picker.item_selected.connect(_select_catalog_model)
	_identity_fields.add_child(_catalog_picker)
	_catalog_feedback=app._label("",12,app.MUTED)
	_catalog_feedback.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_identity_fields.add_child(_catalog_feedback)
	_authorization_group=app._column(_identity_fields)
	_authorization_group.name="AIConnectionAuthorization"
	_identity_fields.move_child(_authorization_group,endpoint.get_index()+1)
	_authorization_group.add_child(HSeparator.new())
	requires_key = CheckButton.new()
	requires_key.name = "AIRequiresKey"
	requires_key.text = app._tr("此連線需要 API Key", "This provider requires an API key")
	requires_key.button_pressed = true
	_authorization_group.add_child(requires_key)
	tailnet_http = CheckButton.new()
	tailnet_http.name = "AITailnetHttp"
	tailnet_http.text = app._tr("允許 Tailscale HTTP（此連線）", "Allow Tailscale HTTP for this profile")
	tailnet_http.toggled.connect(_toggle_tailnet)
	_connection_options.add_child(tailnet_http)
	tailnet_warning = app._label("", 12, app.MUTED)
	tailnet_warning.name = "AITailnetWarning"
	tailnet_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_connection_options.add_child(tailnet_warning)
	_connection_options.add_child(HSeparator.new())
	llama_cpp_compatibility = CheckButton.new()
	llama_cpp_compatibility.name = "AILlamaCppCompatibility"
	llama_cpp_compatibility.text = app._tr("llama.cpp 相容模式", "llama.cpp compatibility mode")
	llama_cpp_compatibility.toggled.connect(_toggle_llama_cpp)
	_connection_options.add_child(llama_cpp_compatibility)
	var llama_hint: String = app._tr(
		"僅套用這條連線、本次有效，不寫入設定或存檔。推理模型若逾時或輸出截斷，預設改用遊戲規則（可另選暫停代理）。",
		"Only for this connection and session. Not written to settings or saves. If a reasoning model times out or truncates its output, the default is to use game rules; you can choose to pause the agent instead.")
	llama_cpp_compatibility.tooltip_text = llama_hint
	llama_cpp_help = app._label(llama_hint, 12, app.MUTED)
	llama_cpp_help.name = "AILlamaCppCompatibilityHelp"
	llama_cpp_help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_connection_options.add_child(llama_cpp_help)
	_connection_options.add_child(HSeparator.new())
	unlimited_local = CheckButton.new()
	unlimited_local.name = "AIUnlimitedLocal"
	unlimited_local.text = app._tr("自架 llama.cpp：不限次數", "Self-hosted llama.cpp: unlimited attempts")
	unlimited_local.tooltip_text = BudgetDisplay.consent(app)
	unlimited_local.toggled.connect(_toggle_unlimited)
	_connection_options.add_child(unlimited_local)
	var unlimited_help: Label = app._label(BudgetDisplay.consent(app), 12, app.MUTED)
	unlimited_help.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_connection_options.add_child(unlimited_help)
	requires_key.toggled.connect(func(_enabled: bool):
		_discard_model_catalog()
		_reset_unlimited()
		_refresh_unlimited())
	for field: LineEdit in [profile_id, endpoint]:
		field.text_changed.connect(func(value: String):
			_discard_model_catalog()
			_profile_draft_changed(value))
	model.text_changed.connect(_profile_draft_changed)
	_profile_actions=HFlowContainer.new()
	_profile_actions.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_profile_actions.add_theme_constant_override("h_separation",8)
	_profile_actions.add_theme_constant_override("v_separation",6)
	_connection_group.add_child(_profile_actions)
	_profile_action_buttons=[
		app._button(app._tr("儲存連線（僅本次工作階段）", "Save profile for this session"), _save_profile, "AIProfileSave"),
		app._button(app._tr("儲存並記住無金鑰連線", "Save and remember keyless connection"), func(): _save_profile(true), "AIProfileRemember")]
	for button in _profile_action_buttons:
		button.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		button.tooltip_text=button.text
		_profile_actions.add_child(button)
	var remember_note: Label = app._label(app._tr("記住後重開即可選擇；相符 .env 的不限次數許可可永久記住。", "Remembered connections return on restart; matching .env unlimited consent can be remembered."), 12, app.MUTED)
	remember_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_connection_group.add_child(remember_note)
	profile_feedback = app._label("", 13, app.MUTED)
	profile_feedback.name = "AIProfileFeedback"
	profile_feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_connection_group.add_child(profile_feedback)
	credential = _field(_authorization_group, "AICredential", app._tr("API Key（只輸入，不會顯示）", "API key (write-only)"), 1024)
	credential.secret = true
	credential.text_changed.connect(func(_value: String):
		_catalog_key_revision+=1
		_discard_model_catalog())
	credential.context_menu_enabled = false
	credential.text_submitted.connect(func(_value: String) -> void: _store_key())
	_vault_row=BoxContainer.new()
	_vault_row.vertical=true
	_vault_row.add_theme_constant_override("separation",8)
	_authorization_group.add_child(_vault_row)
	key_save = app._button(app._tr("存入系統憑證", "Store in system keychain"), _store_key, "AIKeySave")
	key_remove = app._button(app._tr("移除金鑰", "Remove key"), _remove_key, "AIKeyRemove")
	for button in [key_save,key_remove]:
		button.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		_vault_row.add_child(button)
	_capacity_probe=app._button(app._tr("讀取服務容量","Discover server capacity"),_read_capacity,"AICapacityProbe")
	_capacity_probe.tooltip_text=app._tr("僅查詢連線 ID 已儲存的 llama.cpp 服務，不讀草稿位址、不發送推論。","Query the saved llama.cpp profile for this ID only; no draft endpoint and no inference.")
	_capacity_probe.disabled=true
	_connection_group.add_child(_capacity_probe)
	_capacity_feedback=app._label("",12,app.MUTED)
	_capacity_feedback.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_capacity_feedback.hide()
	_connection_group.add_child(_capacity_feedback)
	profile_status = app._label("", 12, app.MUTED)
	profile_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_connection_group.add_child(profile_status)
	_setup_profile_management()
	_agent_group=app._column(settings_box)
	_agent_group.add_child(HSeparator.new())
	_agent_group.add_child(app._label(app._tr("代理配置與限制", "Agent and limits"), 16, app.MINT))
	actor_type = app._options(_agent_group, ["部落", "重要居民"] if app.chinese else ["Tribe", "Important resident"], "AIActorType")
	actor_type.item_selected.connect(func(_kind: int) -> void:
		restore_actor_id = 0
		actor_ids.clear()
		actors.clear()
		_refresh_actors())
	actors = app._options(_agent_group, [], "AIActor")
	actors.item_selected.connect(func(_index: int) -> void: _refresh_actions())
	profiles = app._options(_agent_group, [app._tr("傳統 AI（離線）", "Traditional AI (offline)")], "AIAgentProfile")
	var limits := _row()
	period = app._number(limits, app._tr("間隔 Tick", "Ticks"), 10, 3600, app._recommended_ai_period_ticks(), "AIPeriod")
	period.value_changed.connect(func(_value: float) -> void: _performance_period_edited=true)
	budget = app._number(limits, app._tr("請求上限", "Requests"), 1, 100, 6, "AIBudget")
	var note: Label = app._label(app._tr("有限模式：每位代理依上方設定、每連線 40 次、工作階段有限請求共 100 次。已確認的自架不限連線不受次數上限影響；離線不發送請求。", "Limited mode: per-agent budget above, 40 per profile, 100 limited attempts per session. Explicitly confirmed self-hosted unlimited connections are exempt from attempt caps. Offline sends no requests."), 12, app.MUTED)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_agent_group.add_child(note)
	pause_on_failure = CheckButton.new()
	pause_on_failure.name = "AIPauseOnFailure"
	pause_on_failure.text = app._tr("失敗時暫停此模型代理", "Pause this model agent on failure")
	pause_on_failure.tooltip_text = app._tr("未勾選時回到傳統規則；不會停止世界模擬。", "Unchecked: fall back to traditional rules. This does not pause the world.")
	_agent_group.add_child(pause_on_failure)
	var apply := VBoxContainer.new()
	_agent_group.add_child(apply)
	configure_button = app._button(app._tr("套用配置", "Apply assignment"), _assign, "AIAssign")
	trigger_button = app._button(app._tr("手動觸發", "Trigger decision"), _trigger, "AITrigger")
	_meeting_controls=app._column(_agent_group)
	_meeting_controls.add_child(HSeparator.new())
	_meeting_controls.add_child(app._label(app._tr("外交會議（兩部落）","Diplomatic meeting (two tribes)"),16,app.MINT))
	var meeting_hint:Label=app._label(app._tr("先啟用角色對話，為兩個部落各自配置模型，再選擇對方部落。只發起會議，不代表同意任何提案。","Enable dialogue and assign models to both tribes, then select the other tribe. Starting a meeting does not mean accepting any proposal."),12,app.MUTED)
	meeting_hint.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_meeting_controls.add_child(meeting_hint)
	_meeting_controls.add_child(app._label(app._tr("每場會議最多模型派發","Maximum model dispatches per meeting"),14,app.MUTED))
	_meeting_limit=app._options(_meeting_controls,[],"AIMeetingLimit")
	for limit:int in [12,24,36,48]:
		_meeting_limit.add_item(app._tr("%d 次／%d 分鐘","%d dispatches / %d min")%[limit,limit/4],limit)
	_meeting_limit.item_selected.connect(_change_meeting_limit)
	var limit_hint:Label=app._label(app._tr("預設 24 次／6 分鐘。僅影響之後手動或自動發起的會議；既有額度與每次推論期限不變。","Default: 24 dispatches / 6 min. Applies only to future manual or automatic meetings; existing budgets and per-inference deadlines remain unchanged."),12,app.MUTED)
	limit_hint.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_meeting_controls.add_child(limit_hint)
	_meeting_peer=app._options(_meeting_controls,[],"AIMeetingPeer")
	_meeting_peer.fit_to_longest_item=false
	_meeting_peer.item_selected.connect(func(_i:int): _refresh_meeting_start())
	_meeting_start=app._button(app._tr("發起會議","Start meeting"),_start_meeting,"AIMeetingStart")
	_meeting_start.disabled=true
	_meeting_controls.add_child(_meeting_start)
	_meeting_feedback=app._label("",12,app.MUTED)
	_meeting_feedback.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_meeting_feedback.hide()
	_meeting_controls.add_child(_meeting_feedback)
	apply.add_child(configure_button)
	apply.add_child(trigger_button)
	feedback = app._label("", 13, app.MUTED)
	feedback.name = "AIFeedback"
	feedback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_agent_group.add_child(feedback)
	_setup_learning()
	_thinking_panel=ThinkingPanel.new()
	_thinking_panel.setup(app)
	settings_box.add_child(_thinking_panel)
	_thinking_panel.hide()
	_thinking_legacy=app._button(app._tr("思考強度設定","Thinking strength settings"),_open_thinking,"AIThinkingOpen")
	settings_box.add_child(_thinking_legacy)
	_setup_workspace()
	_discard_model_catalog()
	_show_config(false)
	_refresh_actions()

# The settings workspace borrows the same live groups and never creates a
# connection, credential, provider request, assignment or learning grant.
func _card_heading(parent: VBoxContainer, icon_key: String, caption: String, legacy: String) -> void:
	var row:=HBoxContainer.new()
	row.add_theme_constant_override("separation",8)
	parent.add_child(row)
	var icon:=TextureRect.new()
	icon.texture=Shell.icon_texture(icon_key)
	icon.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
	icon.stretch_mode=TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	icon.custom_minimum_size=Vector2(25,25)
	icon.size_flags_vertical=Control.SIZE_SHRINK_CENTER
	row.add_child(icon)
	var title: Label=app._label(legacy,16,app.MINT)
	icon.hide()
	title.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	title.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	row.add_child(title)
	_workspace_card_headings.append([icon,title,caption,legacy])

func _set_card_headings(enabled: bool) -> void:
	for item in _workspace_card_headings:
		item[0].visible=enabled
		var title: Label=item[1]
		title.text=item[2] if enabled else item[3]
		title.set_meta("hud_base_font_size",20 if enabled else 16)
		title.add_theme_font_size_override("font_size",app._hud_font_pixels(20 if enabled else 16,app._hud_text_scale()))
		title.add_theme_color_override("font_color",Shell.INK if enabled else app.MINT)
		if enabled: title.add_theme_font_override("font",Shell._font(true))
		else: title.remove_theme_font_override("font")

# This is a local scheduling preference, independent of model permissions.
# The same native-backed selector is borrowed into Settings on every AI tab.
func _setup_performance() -> void:
	_performance_section=VBoxContainer.new()
	_performance_section.name="AIPerformanceSection"
	_performance_section.add_theme_constant_override("separation",4)
	add_child(_performance_section)
	var title: Label=app._label(app._tr("AI 效能預設","AI performance"),16,app.MINT)
	_performance_section.add_child(title)
	_performance_picker=app._options(_performance_section,[
		app._tr("低配 · 事件優先","Low · major events"),
		app._tr("平衡（推薦）","Balanced (recommended)"),
		app._tr("高效能 · 多代理","High · more agents")],"AIPerformancePreset")
	_performance_picker.select(app._ai_performance_preset)
	_performance_picker.disabled=true
	_performance_picker.item_selected.connect(_choose_performance)
	_performance_details=app._label("",13,app.MUTED)
	_performance_details.name="AIPerformanceDetails"
	_performance_details.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_performance_section.add_child(_performance_details)
	_dialogue_toggle=CheckButton.new()
	_dialogue_toggle.name="AIDialogueMode"
	_dialogue_toggle.text=app._tr("真人式角色對話（本次工作階段）","Character dialogue (this session)")
	_dialogue_toggle.tooltip_text=app._tr("在既有決策回合加入公開對話；不增加模型請求。原生對話、正式提案和引擎結果分開顯示。開啟 AI 對話視窗觀察。","Adds public dialogue to existing decision rounds with no extra model calls. Native talk, proposals and engine outcomes are separate. Open the AI dialogue window to observe.")
	_dialogue_toggle.disabled=true
	_dialogue_toggle.toggled.connect(_choose_dialogue)
	_performance_section.add_child(_dialogue_toggle)
	_performance_feedback=app._label("",13,app.MUTED)
	_performance_feedback.name="AIPerformanceFeedback"
	_performance_feedback.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_performance_feedback.hide()
	_performance_section.add_child(_performance_feedback)
	_performance_section.add_child(HSeparator.new())

func _choose_performance(index: int) -> void:
	var succeeded: bool=_performance_available and not app.tutorial_active and app._set_ai_performance_preset(index)
	_performance_save_error=succeeded and not app._performance_pref_saved
	if not succeeded:
		_performance_feedback.text=app._tr("未能套用效能預設，已保留目前設定。","Could not apply performance preset; the current setting is unchanged.")
	elif _performance_save_error:
		_performance_feedback.text=app._tr("本次已套用，但無法儲存偏好。","Applied for this session, but the preference could not be saved.")
	else:
		_performance_feedback.text=""
	_performance_feedback.visible=not _performance_feedback.text.is_empty()
	refresh()

func _choose_dialogue(enabled: bool) -> void:
	if not _is_god() or app.tutorial_active or not app.debug_mcp.pending.is_empty() or app.ai_world_wizard.visible or not app.world.has_method("set_ai_dialogue_mode"):
		refresh()
		return
	var error: String=app.world.set_ai_dialogue_mode(enabled)
	if not error.is_empty():
		_dialogue_toggle.tooltip_text=app._tr("未能套用對話模式。","Could not apply dialogue mode.")
	refresh()
	if is_instance_valid(app.ai_transcript_window) and app.ai_transcript_window.visible: app.ai_transcript_window.refresh()

func _refresh_performance(state: Dictionary) -> void:
	_dialogue_toggle.disabled=app.tutorial_active or not _is_god() or not state.has("dialogue_enabled")
	_dialogue_toggle.set_pressed_no_signal(bool(state.get("dialogue_enabled",false)))
	if _performance_save_error and app._performance_pref_saved:
		_performance_save_error=false
		_performance_feedback.text=""
		_performance_feedback.hide()
	var performance: Variant=state.get("performance")
	_performance_available=false
	_performance_picker.disabled=true
	if not performance is Dictionary:
		_performance_details.text=app._tr("暫無原生效能狀態；世界仍可離線運作。","Native performance status unavailable; offline simulation remains available.")
		_performance_details.tooltip_text=_performance_details.text
		return
	var index:=int(performance.get("index",-1))
	if index<0 or index>2:
		_performance_picker.disabled=true
		_performance_details.text=app._tr("未知的原生效能預設。","Unknown native performance preset.")
		_performance_details.tooltip_text=_performance_details.text
		return
	_performance_available=true
	_performance_picker.disabled=app.tutorial_active
	_performance_picker.select(index)
	var recommendation: String=["1.5–3B","3–8B","8–14B"][index]
	var policy: String
	if bool(performance.get("major_events_only",false)):
		policy=app._tr("重大事件優先；居民不自動推論，保留已授權的手動決策。","Major events first; no automatic resident requests, authorized manual decisions remain.")
	else:
		policy=app._tr("僅對已指派代理執行定期策略。","Periodic strategies only for assigned agents.")
	if not bool(performance.get("automatic_residents",false)) and not bool(performance.get("major_events_only",false)):
		policy+=app._tr(" 居民不自動發送模型請求。"," Residents do not send automatic model requests.")
	var actual:=int(performance.get("physical_workers",0))
	var capacity:=int(performance.get("max_in_flight",0))
	var default_period:=int(performance.get("default_period_ticks",0))
	var status_text: String=app._tr("推論工作（含學習） %d/%d","Inference jobs (incl. learning) %d/%d") % [actual,capacity]
	if bool(performance.get("draining",false)):
		status_text+=app._tr(" · 舊請求收尾中"," · draining earlier requests")
	var model_hint: String=app._tr("建議模型 %s · context %dK–%dK","Suggested model %s · context %dK–%dK") % [recommendation,int(performance.get("context_min",0))/1024.0,int(performance.get("context_max",0))/1024.0]
	var settings_hint: String=app._tr("新代理間隔 %d Tick · 輸出 %d tokens · 每次模擬預算 %d ms","New agent %d ticks · output %d tokens · simulation budget %d ms") % [default_period,int(performance.get("output_tokens",0)),int(performance.get("timer_budget_ms",0))]
	var offline: String=app._tr("不變更模型授權或伺服器設定；無模型亦保留全部遊戲內容。","Model authorization and server settings are unchanged; all gameplay remains available offline.")
	var value: String="%s · %s\n%s\n%s\n%s" % [status_text,model_hint,policy,settings_hint,offline]
	if _performance_details.text!=value:
		_performance_details.text=value
		_performance_details.tooltip_text=value
	_performance_picker.tooltip_text=value
	if is_instance_valid(period) and not _performance_period_edited and default_period>=10 and _performance_last_period!=default_period:
		period.set_value_no_signal(default_period)
		_performance_last_period=default_period

func _setup_workspace() -> void:
	_workspace_tabs=HFlowContainer.new()
	_workspace_tabs.name="AIWorkspaceTabs"
	_workspace_tabs.add_theme_constant_override("h_separation",8)
	_workspace_tabs.add_theme_constant_override("v_separation",4)
	add_child(_workspace_tabs)
	var captions: Array=[app._tr("連線設定","Connections"),app._tr("代理分配","Agents"),app._tr("思考強度","Thinking"),app._tr("學習設定","Learning"),app._tr("運行狀態","Status")]
	for i in range(WORKSPACE_PAGES.size()):
		var page_id: String=WORKSPACE_PAGES[i]
		var button: Button=app._button(captions[i],select_workspace_page.bind(page_id),"AIWorkspace"+page_id.capitalize())
		button.clip_text=true
		button.tooltip_text=captions[i]
		button.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		button.custom_minimum_size.x=120
		_workspace_tabs.add_child(button)
		_workspace_buttons[page_id]=button
	_workspace_scroll=ScrollContainer.new()
	_workspace_scroll.name="AIWorkspaceScroll"
	_workspace_scroll.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_workspace_scroll.size_flags_vertical=Control.SIZE_EXPAND_FILL
	_workspace_scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	_workspace_scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
	_workspace_scroll.follow_focus=true
	add_child(_workspace_scroll)
	_workspace_stack=app._column(_workspace_scroll)
	_workspace_stack.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_workspace_empty=app._panel_hint(_workspace_stack,"")
	_workspace_actions=ScrollContainer.new()
	_workspace_actions.name="AIWorkspaceActions"
	_workspace_actions.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_workspace_actions.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO
	_workspace_actions.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	_workspace_actions.follow_focus=true
	add_child(_workspace_actions)
	_workspace_tabs.hide()
	_workspace_scroll.hide()
	_workspace_actions.hide()
	resized.connect(_queue_workspace_resize)
	_workspace_scroll.resized.connect(_queue_workspace_resize)
	theme_changed.connect(_queue_workspace_resize)

func set_workspace(enabled: bool) -> void:
	if workspace_active==enabled: return
	workspace_active=enabled
	if not enabled:
		_discard_model_catalog()
		_cancel_profile_removal()
	_set_card_headings(enabled)
	_workspace_roomy_state=-1
	if enabled:
		_legacy_vertical_flag=size_flags_vertical
		size_flags_vertical=Control.SIZE_EXPAND_FILL
		_legacy_config_caption=config_toggle.text
		config_toggle.tooltip_text=_legacy_config_caption
		config_toggle.text=app._tr("啟用進階設定（上帝模式）","Enable advanced settings (God mode)")
		config_toggle.clip_text=true
		_performance_section.reparent(_workspace_stack,false)
		_workspace_stack.move_child(_performance_section,0)
		settings_box.reparent(_workspace_stack,false)
		_learning_section.reparent(_workspace_stack,false)
		_profile_actions.reparent(_workspace_actions,false)
		profile_feedback.reparent(self,false)
		move_child(profile_feedback,_workspace_actions.get_index()-1)
		_workspace_title.hide()
		_workspace_tabs.show()
		_workspace_scroll.show()
		for card in [_identity_card,_options_card]:
			var style:=Shell.panel_style("card")
			style.border_color=Shell.LINE
			card.add_theme_stylebox_override("panel",style)
		_profile_actions.move_child(_profile_action_buttons[0],1)
		Shell.style_button(_profile_action_buttons[0],"primary")
		Shell.style_button(_profile_action_buttons[1],"plain")
		for button: Button in [requires_key,tailnet_http,llama_cpp_compatibility,unlimited_local,key_save,key_remove,pause_on_failure,configure_button,trigger_button]:
			_workspace_wrapped_buttons.append([button,button.autowrap_mode,button.text_overrun_behavior,button.clip_text])
			button.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
			button.text_overrun_behavior=TextServer.OVERRUN_NO_TRIMMING
		select_workspace_page("connection")
	else:
		_clear_credential()
		if status.get_parent()!=self: status.reparent(self,false)
		if scope.get_parent()!=self: scope.reparent(self,false)
		_performance_section.reparent(self,false)
		move_child(_performance_section,config_toggle.get_index())
		settings_box.reparent(self,false)
		_learning_section.reparent(self,false)
		_profile_actions.reparent(_connection_group,false)
		profile_feedback.reparent(_connection_group,false)
		profile_feedback.max_lines_visible=-1
		profile_feedback.text_overrun_behavior=TextServer.OVERRUN_NO_TRIMMING
		profile_feedback.show()
		_profile_actions.custom_minimum_size.x=0.0
		_connection_group.move_child(_profile_actions,1)
		move_child(status,1)
		move_child(scope,2)
		move_child(_learning_section,config_toggle.get_index())
		move_child(settings_box,config_toggle.get_index()+1)
		status.max_lines_visible=-1
		status.custom_minimum_size.y=0
		status.text_overrun_behavior=TextServer.OVERRUN_NO_TRIMMING
		size_flags_vertical=_legacy_vertical_flag
		config_toggle.text=_legacy_config_caption
		config_toggle.tooltip_text=""
		config_toggle.clip_text=false
		for saved in _workspace_wrapped_buttons:
			saved[0].autowrap_mode=saved[1]
			saved[0].text_overrun_behavior=saved[2]
			saved[0].clip_text=saved[3]
		_workspace_wrapped_buttons.clear()
		_workspace_title.show()
		scope.show()
		status.show()
		_workspace_tabs.hide()
		_workspace_scroll.hide()
		_workspace_actions.hide()
		_management_layout.vertical=true
		_management_card.custom_minimum_size.x=0
		_management_card.add_theme_stylebox_override("panel",StyleBoxEmpty.new())
		_connection_cards.vertical=true
		_model_row.vertical=true
		_vault_row.vertical=true
		for card in [_identity_card,_options_card]: card.add_theme_stylebox_override("panel",StyleBoxEmpty.new())
		_identity_fields.add_theme_constant_override("separation",6)
		_connection_options.add_theme_constant_override("separation",6)
		for label in [status,profile_feedback]: label.remove_theme_stylebox_override("normal")
		for i in range(_profile_action_buttons.size()):
			_profile_actions.move_child(_profile_action_buttons[i],i)
			Shell.style_button(_profile_action_buttons[i],Shell.button_role(_profile_action_buttons[i].name))
		for button in _profile_action_buttons:
			button.clip_text=false
			button.custom_minimum_size.x=0
		_connection_group.show()
		_agent_group.show()
		_learning_section.visible=_learning_available
		_show_config(config_toggle.button_pressed)

func _open_thinking() -> void:
	if not _is_god() or app.tutorial_active:return
	app.settings_center.open("ai",app.active_section)
	select_workspace_page("thinking")

func select_workspace_page(id: String) -> void:
	if not workspace_active or not id in WORKSPACE_PAGES: return
	if workspace_page=="connection" and id!="connection":
		_discard_model_catalog()
		_cancel_profile_removal()
		_clear_credential()
	workspace_page=id
	for key in WORKSPACE_PAGES: _style_workspace_tab(_workspace_buttons[key],key==id)
	# The existing real status stays visible as a compact two-line indicator
	# outside the scroll; its own full detail is shown inside the Status page.
	if id=="status":
		if status.get_parent()!=_workspace_stack: status.reparent(_workspace_stack,false)
		if scope.get_parent()!=_workspace_stack: scope.reparent(_workspace_stack,false)
		status.max_lines_visible=-1
		status.text_overrun_behavior=TextServer.OVERRUN_NO_TRIMMING
		scope.show()
	else:
		if status.get_parent()!=self: status.reparent(self,false)
		move_child(status,_workspace_scroll.get_index() if id=="connection" and status.get_index()<_workspace_scroll.get_index() else (_workspace_scroll.get_index()+1 if id=="connection" else _workspace_tabs.get_index()+1))
		var scope_home: Control=_connection_options if id=="connection" else (_agent_group if id=="assignment" else self)
		if scope.get_parent()!=scope_home: scope.reparent(scope_home,false)
		if id in ["connection","assignment"]:
			scope_home.move_child(scope,scope_home.get_child_count()-1 if id=="connection" else 1)
			scope.show()
		else: scope.hide()
		status.max_lines_visible=2
		status.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	_workspace_scroll.scroll_horizontal=0
	_workspace_scroll.scroll_vertical=0
	_show_config(config_toggle.button_pressed)
	_queue_workspace_resize()

func _style_workspace_tab(button: Button, selected: bool) -> void:
	Shell.style_button(button,"selected" if selected else "plain")
	for state in ["normal","hover","pressed","hover_pressed","disabled"]:
		var style: StyleBoxFlat=button.get_theme_stylebox(state).duplicate()
		style.set_border_width_all(0)
		style.border_width_bottom=4 if selected else 1
		style.border_color=Shell.GOLD if selected else Shell.LINE
		style.bg_color=Shell.CLEAR if state=="normal" else Shell.CONTROL
		style.set_corner_radius_all(0)
		button.add_theme_stylebox_override(state,style)
	for state in ["font_color","font_hover_color","font_pressed_color","font_hover_pressed_color","font_focus_color"]:
		button.add_theme_color_override(state,Shell.GOLD if selected else Shell.INK)

func _sync_workspace_visibility(configured: bool) -> void:
	if not workspace_active: return
	_connection_group.visible=configured and workspace_page=="connection"
	_agent_group.visible=configured and workspace_page=="assignment"
	var show_actions:=configured and workspace_page=="connection"
	if _workspace_actions.visible!=show_actions: _queue_workspace_resize()
	_workspace_actions.visible=show_actions
	profile_feedback.visible=show_actions and not profile_feedback.text.is_empty()
	_learning_section.visible=_learning_available and workspace_page=="learning"
	_workspace_empty.visible=(not configured and workspace_page in ["connection","assignment","thinking"]) or (workspace_page=="learning" and not _learning_available)
	_place_performance_section(configured)
	if workspace_page=="learning":
		_workspace_empty.text=app._tr("目前世界沒有雙谷學習資料。啟用條件及策略狀態由原生引擎決定。","No Two-Valley learning data in the current world. Native eligibility and strategy status remain authoritative.")
	else:
		_workspace_empty.text=app._tr("切換上帝模式並啟用上方進階設定後才能操作。","Enter God mode and enable advanced settings above to edit.")

# Use the spare right-hand column at desktop widths so the connection form
# remains fully reachable without scrolling. When it is hidden or stacked,
# put the performance settings first in the shared scrolling pane.
func _place_performance_section(configured: bool) -> void:
	var home: Control=_connection_options if configured and workspace_page=="connection" and not _connection_cards.vertical else _workspace_stack
	if _performance_section.get_parent()!=home:
		_performance_section.reparent(home,false)
		home.move_child(_performance_section,0 if home==_workspace_stack else mini(1,home.get_child_count()-1))

func _queue_workspace_resize() -> void:
	if not workspace_active or _workspace_resize_queued: return
	_workspace_resize_queued=true
	_resize_workspace.call_deferred()

func _resize_workspace() -> void:
	_workspace_resize_queued=false
	if not workspace_active or not is_instance_valid(_workspace_scroll): return
	var usable:=_workspace_scroll.size.x-32.0
	var threshold:=920.0 if app.hud_font_size<=22 else 1200.0
	# Keep management and form side by side at normal desktop widths.
	# The inner editor may stack its own two cards at larger type sizes.
	_management_layout.vertical=usable<1120.0
	_management_card.custom_minimum_size.x=0.0 if _management_layout.vertical else 320.0
	var management_style:=Shell.panel_style("card")
	_management_card.add_theme_stylebox_override("panel",management_style)
	var form_usable:=usable if _management_layout.vertical else (usable-12.0)*0.73
	_connection_cards.vertical=form_usable<threshold
	_place_performance_section(config_toggle.button_pressed and _is_god())
	_identity_card.size_flags_stretch_ratio=1.0 if _connection_cards.vertical else 1.35
	_options_card.size_flags_stretch_ratio=1.0
	_model_row.vertical=_connection_cards.vertical or app.hud_font_size>22
	_vault_row.vertical=_model_row.vertical
	var roomy: bool=not _connection_cards.vertical and get_window().size.y>=850
	if _workspace_roomy_state!=int(roomy):
		_workspace_roomy_state=int(roomy)
		for group in [_identity_fields,_connection_options,_authorization_group]:
			group.add_theme_constant_override("separation",8 if roomy else 6)
		for card in [_identity_card,_options_card]:
			var style:=Shell.panel_style("card")
			style.border_color=Shell.LINE
			if roomy:
				style.content_margin_left=22
				style.content_margin_right=22
				style.content_margin_top=20
				style.content_margin_bottom=20
			card.add_theme_stylebox_override("panel",style)
		for label in [status,profile_feedback]:
			if roomy:
				var banner:=Shell.panel_style("status")
				banner.bg_color=Color("#30372F")
				label.add_theme_stylebox_override("normal",banner)
			else: label.remove_theme_stylebox_override("normal")
	var compact_text: bool=get_window().size.y<850 and app.hud_font_size>22
	profile_feedback.max_lines_visible=1 if compact_text else 2
	profile_feedback.text_overrun_behavior=TextServer.OVERRUN_TRIM_ELLIPSIS
	if workspace_page!="status":
		status.max_lines_visible=1 if compact_text else 2
	status.visible=not status.text.strip_edges().is_empty() and (workspace_page=="status" or not (compact_text and profile_feedback.is_visible_in_tree()))
	status.tooltip_text=status.text
	# Preserve at least one actual text line when the roomy banner has padding.
	# The full native status is always available on its own page.
	status.custom_minimum_size.y=ceilf(status.get_theme_font("font").get_height(status.get_theme_font_size("font_size")))+12.0 if roomy and workspace_page!="status" and status.visible else 0.0
	var action_width:=0.0
	for button in _profile_action_buttons:
		button.clip_text=true
		var width:=button.get_theme_font("font").get_string_size(button.text,HORIZONTAL_ALIGNMENT_LEFT,-1,button.get_theme_font_size("font_size")).x+24.0
		button.custom_minimum_size.x=clampf(width,120.0,maxf(120.0,_workspace_actions.size.x-4.0))
		action_width+=button.custom_minimum_size.x+8.0
	# Keep all three real actions on one fixed row. At large fonts/small
	# windows the dedicated horizontal rail reaches every button, rather than
	# consuming three rows and squeezing the scrolling editor to zero.
	_profile_actions.custom_minimum_size.x=maxf(0.0,action_width-8.0)

# Native adaptation is separate from ordinary model budgeting and from MCP.
func _setup_learning() -> void:
	_learning_section = VBoxContainer.new()
	_learning_section.name = "AILearningSection"
	_learning_section.add_theme_constant_override("separation", 10)
	add_child(_learning_section)
	move_child(_learning_section, config_toggle.get_index())
	_learning_section.add_child(HSeparator.new())
	_learning_section.add_child(app._label(app._tr("雙谷 · AI 自我適配", "Two-Valley · AI adaptation"), 16, app.MINT))
	app._panel_hint(_learning_section, app._tr("由玩家另行開啟；僅適用已授權不限次數的自架無金鑰 llama.cpp，每個工作階段另有學習額度。暫停保留策略；回復會停止學習並回到上一版本。不訓練模型權重。", "Separate opt-in for explicitly authorized unlimited keyless self-hosted llama.cpp. Learning has its own session budget. Pausing preserves the strategy; rollback also stops learning. No model weights are trained."))
	_learning_budget = app._panel_hint(_learning_section, "")
	_learning_budget.name = "AILearningBudget"
	app._panel_hint(_learning_section, app._tr("學習額度（每工作階段）", "Learning budget (per session)"))
	_learning_limit = OptionButton.new()
	_learning_limit.name = "AILearningLimit"
	for limit in LEARNING_LIMITS:
		_learning_limit.add_item(app._tr("%d 次", "%d calls") % limit)
	_learning_limit.custom_minimum_size.y = 33
	_learning_limit.item_selected.connect(func(_index: int): _refresh_learning_limit_controls())
	_learning_section.add_child(_learning_limit)
	_learning_limit_apply = app._button(app._tr("套用學習額度", "Apply learning budget"), _set_learning_limit, "AILearningLimitApply")
	_learning_section.add_child(_learning_limit_apply)
	app._panel_hint(_learning_section, app._tr("不可低於已用與尚預留的總次數。調整後仍需手動啟用各村的學習。", "Cannot be below spent plus reserved attempts. Learning still requires separate opt-in for each village."))
	for id in [1, 2]:
		var card := VBoxContainer.new()
		card.add_theme_constant_override("separation", 6)
		_learning_section.add_child(card)
		card.add_child(app._label(app._tr("西谷", "West") if id == 1 else app._tr("東谷", "East"), 14, app.MINT))
		var detail: Label = app._panel_hint(card, "")
		detail.name = "AILearningStatus%d" % id
		_learning_status[id] = detail
		var toggle := CheckButton.new()
		toggle.name = "AILearningToggle%d" % id
		toggle.text = app._tr("啟用自我適配", "Enable adaptation")
		toggle.custom_minimum_size.y = 33
		toggle.toggled.connect(_toggle_learning.bind(id))
		card.add_child(toggle)
		_learning_toggles[id] = toggle
		var rollback: Button = app._button(app._tr("回復上一策略並停止學習", "Roll back and stop learning"), _rollback_learning.bind(id), "AILearningRollback%d" % id)
		rollback.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		rollback.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		card.add_child(rollback)
		_learning_rollbacks[id] = rollback
	_learning_feedback = app._panel_hint(_learning_section, "")
	_learning_section.hide()

func _learning_state(raw: String) -> String:
	match raw:
		"disabled": return app._tr("未啟用", "Disabled")
		"collecting": return app._tr("收集結算證據", "Collecting evidence")
		"evaluating": return app._tr("隔離重播評估中", "Evaluating isolated replays")
		"promoted": return app._tr("已採用改善策略", "Improved strategy adopted")
		"retained": return app._tr("保留現有策略", "Current strategy retained")
		"paused": return app._tr("學習已暫停", "Learning paused")
		"budget_exhausted": return app._tr("學習額度用盡", "Learning budget exhausted")
		_: return app._tr("狀態未知", "State unknown")

func _learning_strategy(raw: String) -> String:
	match raw:
		"balanced": return app._tr("平衡", "Balanced")
		"cautious": return app._tr("審慎", "Cautious")
		"cooperative": return app._tr("合作", "Cooperative")
		"reciprocal": return app._tr("互惠", "Reciprocal")
		_: return app._tr("未知策略", "Unknown strategy")

func _learning_mechanic(raw: String) -> String:
	match raw:
		"surplus": return app._tr("餘糧與底線", "Surplus and reserve floor")
		"spoilage": return app._tr("糧食腐敗與收成", "Spoilage and harvest")
		"reciprocity": return app._tr("互惠與欠糧", "Reciprocity and debt")
		"timing": return app._tr("輪次與結算時機", "Round and settlement timing")
		_: return app._tr("未知課題", "Unknown lesson")

func _learning_reason(raw: String) -> String:
	match raw:
		"": return ""
		"learning_budget": return app._tr("本次工作階段額度已用盡。", "Session learning budget exhausted.")
		"rolled_back": return app._tr("已回復上一版本。", "Rolled back to the previous version.")
		"paired_replay_improved": return app._tr("配對原生重播確認改善。", "Paired native replays verified improvement.")
		"no_verified_improvement", "no_change": return app._tr("重播未驗證改善。", "Replay did not verify improvement.")
		"no_better_candidate": return app._tr("連續候選未驗證改善，停止評估並保留現有策略。", "Consecutive candidates did not verify improvement; evaluation stopped and current strategy retained.")
		"consecutive_errors": return app._tr("連續評估失敗，停止學習並保留現有策略。", "Consecutive evaluation errors stopped learning; current strategy retained.")
		"saved_strategy_available": return app._tr("此連線與模型有保存的策略；僅在手動啟用後載入。", "A saved strategy exists for this exact profile and model; only explicit enabling can load it.")
		"version_limit": return app._tr("策略版本達上限，停止評估。", "Strategy version limit reached; evaluation stopped.")
		"profile_unverified": return app._tr("連線授權未符合學習條件。", "Profile authorization does not qualify.")
		"cancelled": return app._tr("評估已取消。", "Evaluation cancelled.")
		"provider_failure", "worker_failed": return app._tr("模型或評估工作失敗；保留現有策略。", "Provider or evaluation failed; current strategy retained.")
		"replay_world_too_large", "replay_too_large": return app._tr("隔離重播資料超過上限。", "Isolated replay data exceeded the limit.")
		"invalid_lesson", "invalid_decision", "wrong_round", "native_rejected": return app._tr("候選資料未通過原生驗證。", "Candidate data did not pass native validation.")
		_: return app._tr("未提供可辨識的結算原因。", "No recognized settlement reason was provided.")

# Comparison values come only from the native isolated paired replay. Do not
# replace missing numbers with zero or present replay values as live stocks.
func _learning_count_valid(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and float(value) == floor(float(value)) and float(value) >= 0.0

func _learning_pair_metrics(pair: Variant, side: int, compact: bool) -> String:
	if not pair is Array or pair.size() != 2: return ""
	var values := []
	for entry in pair:
		if not entry is Dictionary: return ""
		var hunger: Variant = entry.get("foodless_hungry")
		if not hunger is Array or hunger.size() != 2 or not _learning_count_valid(hunger[side]) or not _learning_count_valid(entry.get("first_donor_food")) or not _learning_count_valid(entry.get("first_gift")): return ""
		values.append([int(entry.first_donor_food), int(hunger[side]), int(entry.first_gift)])
	var template: String = app._tr("首輪留糧 %d→%d · 無糧飢餓 %d→%d · 首輪贈糧 %d→%d", "First donor food %d→%d · foodless hungry %d→%d · first gift %d→%d") if compact else app._tr("首輪保留糧食 %d→%d · 兩輪後無糧飢餓人數 %d→%d · 首輪贈糧 %d→%d", "First retained food %d→%d · foodless hungry after two rounds %d→%d · first gift %d→%d")
	return template % [values[0][0], values[1][0], values[0][1], values[1][1], values[0][2], values[1][2]]

func _learning_comparison_text(agent: Dictionary, compact: bool) -> String:
	var comparison: Variant = agent.get("comparison")
	var side := int(agent.get("tribe", 0)) - 1
	if not comparison is Dictionary or side not in [0, 1] or not comparison.get("promoted") is bool: return ""
	var train: Variant = comparison.get("train_round")
	var holdout: Variant = comparison.get("holdout_round")
	if not _learning_count_valid(train) or not _learning_count_valid(holdout) or train <= 0 or holdout <= 0 or train == holdout: return ""
	var train_text := _learning_pair_metrics(comparison.get("train"), side, compact)
	var holdout_text := _learning_pair_metrics(comparison.get("holdout"), side, compact)
	if train_text.is_empty() or holdout_text.is_empty(): return ""
	var result: String = app._tr("採用候選", "Candidate adopted") if comparison.promoted else app._tr("保留原策略", "Original strategy retained")
	if compact:
		return app._tr("已完成隔離重播（非實況）｜%s · 驗證第 %d 輪：%s", "Completed isolated replay (not live) | %s · Holdout round %d: %s") % [result, int(holdout), holdout_text]
	return app._tr("已完成的隔離重播比較（原→候選，非實況）｜%s\n訓練第 %d 輪：%s\n保留驗證第 %d 輪：%s", "Completed isolated replay (original → candidate, not live) | %s\nTraining round %d: %s\nHoldout round %d: %s") % [result, int(train), train_text, int(holdout), holdout_text]

func _learning_agent_text(agent: Dictionary, compact := false) -> String:
	var version: String = "v%d" % int(agent.version) if agent.has("version") else "?"
	var result: String = "%s · %s · %s" % [_learning_state(str(agent.get("state", ""))), version, _learning_strategy(str(agent.get("strategy", "")))]
	var lesson: Variant = agent.get("lesson")
	if lesson is Dictionary and lesson.has("mechanic") and lesson.has("evidence_round"):
		result += (" · " if compact else "\n") + app._tr("課題：%s（第 %d 輪）", "Lesson: %s (round %d)") % [_learning_mechanic(str(lesson.mechanic)), int(lesson.evidence_round)]
	if compact and agent.has("evidence"):
		result += " · " + app._tr("證據 %d", "%d cases") % int(agent.evidence)
	if not compact:
		if agent.has("evidence"):
			result += "\n" + app._tr("已配對 %d 輪結算證據", "%d paired settlements") % int(agent.evidence)
		if agent.get("restorable_version") != null:
			result += "\n" + app._tr("手動啟用後可載入保存策略 v%d", "Explicit enabling can restore saved strategy v%d") % int(agent.restorable_version)
		if not agent.get("eligible", false):
			result += "\n" + app._tr("需已授權不限次數的自架無金鑰 llama.cpp 連線。", "Requires an authorized unlimited keyless self-hosted llama.cpp profile.")
		var reason := _learning_reason(str(agent.get("reason", "")))
		if not reason.is_empty(): result += "\n" + reason
	var comparison := _learning_comparison_text(agent, compact)
	if not comparison.is_empty(): result += "\n" + comparison
	return result

func _learning_usage(learning: Dictionary) -> String:
	if not learning.has("limit") or not learning.has("spent") or not learning.has("reserved"):
		return app._tr("學習額度未知", "Learning budget unknown")
	var result: String = app._tr("學習額度 %d／%d · 預留 %d", "Learning %d/%d · %d reserved") % [int(learning.spent), int(learning.limit), int(learning.reserved)]
	if learning.get("active_worker", false): result += app._tr(" · 評估工作尚在處理", " · Evaluation worker busy")
	return result

func learning_summary(ai: Dictionary) -> String:
	var learning: Variant = ai.get("learning")
	if not learning is Dictionary: return ""
	var lines := PackedStringArray()
	for agent in learning.get("agents", []):
		if not agent is Dictionary or int(agent.get("tribe", 0)) not in [1, 2]: continue
		if not agent.get("enabled", false) and int(agent.get("version", 0)) <= 1 and int(agent.get("evidence", 0)) == 0 and agent.get("state") == "disabled": continue
		var village: String = app._tr("西谷", "West") if int(agent.tribe) == 1 else app._tr("東谷", "East")
		lines.append(village + " · " + _learning_agent_text(agent, true))
	if lines.is_empty(): return ""
	return app._tr("自我適配｜", "Adaptation | ") + _learning_usage(learning) + "\n" + "\n".join(lines)

func _learning_can_control() -> bool:
	return _is_god() and not app.tutorial_active and app.ui_snapshot.get("valley") is Dictionary and active_world == app.world and _learning_generation == app.debug_world_generation

func _refresh_learning(state: Dictionary) -> void:
	var learning: Variant = state.get("learning")
	_learning_agents.clear()
	if _learning_generation != app.debug_world_generation:
		_learning_generation = app.debug_world_generation
		_learning_actual_limit = -1
		_learning_feedback.text = ""
	var show_learning: bool = app.ui_snapshot.get("valley") is Dictionary and not app.tutorial_active and learning is Dictionary
	_learning_available=show_learning
	_learning_section.visible = show_learning and (not workspace_active or workspace_page=="learning")
	if workspace_active and workspace_page=="learning": _workspace_empty.visible=not show_learning
	if not show_learning:
		_learning_feedback.text = ""
		_learning_actual_limit = -1
		_learning_commitment = -1
		return
	_learning_budget.text = _learning_usage(learning)
	var actual: int = int(learning.get("limit", -1))
	_learning_commitment = int(learning.spent) + int(learning.reserved) if learning.has("spent") and learning.has("reserved") else -1
	if actual != _learning_actual_limit:
		_learning_actual_limit = actual
		_learning_limit.select(LEARNING_LIMITS.find(actual))
	_refresh_learning_limit_controls()
	for agent in learning.get("agents", []):
		if agent is Dictionary and int(agent.get("tribe", 0)) in [1, 2]:
			_learning_agents[int(agent.tribe)] = agent
	for id in [1, 2]:
		var agent: Dictionary = _learning_agents.get(id, {})
		var available := not agent.is_empty()
		var toggle: CheckButton = _learning_toggles[id]
		var rollback: Button = _learning_rollbacks[id]
		var enabled: bool = agent.get("enabled", false)
		toggle.set_pressed_no_signal(enabled)
		var admits_enable: bool = _learning_admits_enable(agent)
		toggle.disabled = not (_learning_can_control() and available and (admits_enable or enabled))
		rollback.disabled = not (_learning_can_control() and available and bool(agent.get("can_rollback", false)))
		_learning_status[id].text = _learning_agent_text(agent) if available else app._tr("尚無此村學習資料。", "No adaptation data for this village.")

func _refresh_learning_limit_controls() -> void:
	var valid := _learning_actual_limit in LEARNING_LIMITS and _learning_commitment >= 0
	for i in range(LEARNING_LIMITS.size()):
		_learning_limit.set_item_disabled(i, not valid or LEARNING_LIMITS[i] < _learning_commitment)
	_learning_limit.disabled = not (_learning_can_control() and valid)
	var selected := _learning_limit.selected
	_learning_limit_apply.disabled = _learning_limit.disabled or selected < 0 or selected >= LEARNING_LIMITS.size() or _learning_limit.is_item_disabled(selected) or LEARNING_LIMITS[selected] == _learning_actual_limit

func _set_learning_limit() -> void:
	_refresh_learning_limit_controls()
	if _learning_limit_apply.disabled or not app.world.has_method("set_ai_learning_limit"): return
	var error: String = app.world.set_ai_learning_limit(LEARNING_LIMITS[_learning_limit.selected])
	_learning_feedback.text = app._tr("已更新學習額度。", "Learning budget updated.") if error.is_empty() else app._tr("原生引擎拒絕額度變更，請確認已用與預留次數。", "Native engine rejected the budget change; check spent and reserved attempts.")
	refresh()

func _learning_admits_enable(agent: Dictionary) -> bool:
	# A full reflection/replay batch reserves five attempts. The native
	# can_enable flag also knows whether the strategy history is at its cap.
	if not agent.get("eligible", false) or agent.get("enabled", false) or _learning_actual_limit not in LEARNING_LIMITS or _learning_commitment < 0 or _learning_actual_limit - _learning_commitment < 5:
		return false
	if agent.has("can_enable"): return bool(agent.can_enable)
	return int(agent.get("version", 8)) < 8 and agent.get("reason") != "version_limit"

func _toggle_learning(enabled: bool, id: int) -> void:
	var row: Dictionary = _learning_agents.get(id, {})
	if not _learning_can_control() or row.is_empty() or (enabled and not _learning_admits_enable(row)) or not app.world.has_method("set_ai_learning_enabled"):
		_learning_toggles[id].set_pressed_no_signal(bool(row.get("enabled", false)))
		return
	var error: String = app.world.set_ai_learning_enabled(id, enabled)
	_learning_feedback.text = app._tr("已更新學習設定。", "Learning setting updated.") if error.is_empty() else app._tr("原生引擎拒絕變更；請確認上帝模式與連線授權。", "Native engine rejected the change; check God mode and profile authorization.")
	refresh()

func _rollback_learning(id: int) -> void:
	var row: Dictionary = _learning_agents.get(id, {})
	if not _learning_can_control() or not row.get("can_rollback", false) or not app.world.has_method("rollback_ai_learning"): return
	var error: String = app.world.rollback_ai_learning(id)
	_learning_feedback.text = app._tr("已回復上一策略並停止學習。", "Rolled back to the previous strategy and stopped learning.") if error.is_empty() else app._tr("原生引擎拒絕回復；請重新確認狀態。", "Native engine rejected rollback; refresh the state.")
	refresh()

func _row() -> HBoxContainer:
	var result := HBoxContainer.new()
	_agent_group.add_child(result)
	return result

func _field(parent: Container,id: String, label: String, limit: int) -> LineEdit:
	var caption: Label=app._label(label,14,Shell.SOFT)
	caption.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(caption)
	var result := LineEdit.new()
	result.name = id
	result.tooltip_text=label
	result.placeholder_text={"AIProfileID":"local-model","AIEndpoint":"http://127.0.0.1:8080/v1/chat/completions","AIModel":"model-name"}.get(id,"")
	result.custom_minimum_size.y=Shell.CONTROL_HEIGHT
	result.max_length = limit
	result.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(result)
	return result

func _is_god() -> bool:
	return app.mode == app.Mode.GOD

func _show_config(show_settings: bool) -> void:
	var configured:=show_settings and _is_god()
	settings_box.visible=configured
	_thinking_legacy.visible=not workspace_active
	_thinking_panel.visible=configured and workspace_active and workspace_page=="thinking"
	_thinking_panel.set_active(_thinking_panel.visible)
	_performance_section.visible=not (workspace_active and workspace_page=="thinking")
	_sync_workspace_visibility(configured)
	if not configured:
		_cancel_profile_removal()
		_cancel_managed_edit()
		_cancel_env_refresh()
		_discard_model_catalog()
		_clear_credential()
		_reset_tailnet_draft()
		_reset_llama_cpp_draft()
		if profile_status != null:
			profile_status.text = ""
		if profile_feedback != null:
			profile_feedback.text = ""
			profile_feedback.tooltip_text=""
			Shell.feedback_color(profile_feedback)
	_refresh_tailnet_controls()
	llama_cpp_compatibility.disabled = not _is_god()
	_refresh_unlimited()
	if settings_box.visible and not _preset_applied and active_world == app.world:
		_preset_applied = true
		if not _env_sources.is_empty() and profile_id.text.is_empty() and endpoint.text.is_empty() and model.text.is_empty():
			_load_env_source(0)
	_env_source_picker.disabled=not configured or app.tutorial_active
	_refresh_capacity_button()
	_sync_meeting_limit()
	_refresh_meeting_start()

# Explicit source selection changes only the current draft. The native
# profile save, transport consent and model request paths remain separate.
func _choose_env_source(index: int) -> void:
	_cancel_managed_edit()
	if index==0:return
	if not _is_god() or app.tutorial_active or not settings_box.visible or not app.debug_mcp.pending.is_empty() or app.ai_world_wizard.visible:
		_env_source_picker.select(0)
		return
	_load_env_source(index-1)

func _load_env_source(index: int) -> void:
	if index<0 or index>=_env_sources.size():return
	var source: Dictionary=_env_sources[index]
	_discard_model_catalog()
	_profile_draft_changed("")
	profile_id.text=source.profile
	endpoint.text=app.world.wizard_chat_endpoint(source.base)
	model.text=source.model
	requires_key.set_pressed_no_signal(false)
	llama_cpp_compatibility.set_pressed_no_signal(source.llama)
	if source.llama:_toggle_llama_cpp(true)
	_refresh_tailnet_controls()
	_refresh_unlimited()
	_env_source_picker.select(index+1)
	_preset_applied=true

func refresh_controls() -> void:
	config_toggle.visible = _is_god()
	_performance_picker.disabled=app.tutorial_active or not _performance_available
	_show_config(config_toggle.button_pressed)

func refresh(public_state: Variant = null) -> void:
	refresh_controls()
	if active_world != app.world:
		_cancel_profile_removal()
		_cancel_managed_edit()
		_cancel_env_refresh()
		_management_id=""
		_discard_model_catalog()
		active_world = app.world
		actor_ids.clear()
		restore_actor_id = 0
		actors.clear()
		_clear_credential()
		_reset_tailnet_draft()
		_reset_llama_cpp_draft()
		_saved_tailnet_profiles.clear()
		_capacity_saved.clear()
		_capacity_world=null
		_capacity_busy=false
		_capacity_alias=""
		if is_instance_valid(_capacity_feedback):_capacity_feedback.hide()
		_meeting_ready.clear()
		_meeting_enabled=false
		if is_instance_valid(_meeting_feedback):_meeting_feedback.hide()
	_poll_capacity()
	var state: Variant = public_state if public_state is Dictionary else JSON.parse_string(app.world.ai_status_json())
	if not state is Dictionary:
		_capacity_saved.clear()
		_meeting_ready.clear()
		_meeting_enabled=false
		_refresh_capacity_button()
		_refresh_meeting_controls()
		_refresh_performance({})
		_refresh_learning({})
		_set_reports_text(app._tr("暫無 AI 狀態。", "No AI status available."))
		return
	_refresh_performance(state)
	_thinking_panel.refresh(state)
	_meeting_enabled=bool(state.get("dialogue_enabled",false))
	_meeting_ready.clear()
	for agent:Dictionary in state.get("agents",[]):
		var actor:Variant=agent.get("id",{})
		if actor is Dictionary and actor.get("kind","")=="tribe" and bool(agent.get("external",false)) and not bool(agent.get("paused",false)):
			_meeting_ready.append(int(actor.get("id",0)))
	var evidence:=_status_evidence(state.get("agents",[]),state.get("reports",[]))
	_render_reports(state.get("reports", []), state.get("profiles", []), state.get("agents", []), state,evidence)
	_refresh_learning(state)
	if _is_god():
		var valid_profiles: Array[String] = ["local"]
		var option_labels: Array[String] = [app._tr("傳統 AI（離線）", "Traditional AI (offline)")]
		var model_rows := PackedStringArray()
		var native_rows := {}
		var metadata: Dictionary = app.ai_profile_management_metadata()
		_saved_tailnet_profiles.clear()
		_capacity_saved.clear()
		for entry: Dictionary in state.get("profiles", []):
			var id := str(entry.get("id", ""))
			# Reattach to a previously explicitly initiated lookup when the
			# settings UI was rebuilt (e.g. language change). Poll only;
			# never begin a new network request from status refresh.
			if not _capacity_busy and bool(entry.get("capacity_pending",false)):
				_capacity_busy=true
				_capacity_world=app.world
				_capacity_alias=id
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
				var error_code := _profile_error_code(entry)
				var reason := _tailnet_error(error_code) if bool(entry.get("tailscale_http", false)) else ""
				if bool(entry.get("llama_cpp_compatibility", false)):
					_capacity_saved.append(id)
					row += app._tr(" · llama.cpp 相容模式", " · llama.cpp compatibility mode")
					if reason.is_empty():
						reason = _llama_cpp_error(error_code)
				if not reason.is_empty():
					row += "\n" + reason
				row += "\n" + _profile_evidence(entry,evidence.get(id,{}))
				native_rows[id] = entry
				var detail: Dictionary = evidence.get(id,{})
				row += "\n" + _management_source(metadata.rows.get(id,{"source":"unknown" if metadata.status=="invalid" else "session"})) + " · " + app._tr("指派 %d／在途 %d","Assigned %d / in flight %d") % [int(entry.get("assigned",detail.get("assigned",0))),int(entry.get("inflight",detail.get("thinking",0)+detail.get("retiring",0)))]
				model_rows.append(row)
		_refresh_management(native_rows,metadata)
		for id: String in _management_rows:
			if not native_rows.has(id):
				var row: Dictionary = _management_rows[id]
				model_rows.append("%s：%s\n%s · %s · %s" % [id,str(row.get("model","")), _management_source(row),app._tr("不限次數（記憶）","Unlimited (remembered)") if row.get("unlimited",false) else app._tr("有限","Limited"),app._tr("待確認；指派 0／在途 0；無推論","Awaiting confirmation; assigned 0 / in flight 0; no inference")])
		_refresh_tailnet_controls()
		_refresh_capacity_button()
		if settings_box.visible:
			profile_status.text = "\n".join(model_rows) if not model_rows.is_empty() else app._tr("尚無外部連線；可使用離線規則。", "No external profiles. Offline rules are available.")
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
	_refresh_meeting_controls()

func _meeting_allowed() -> bool:
	return (is_instance_valid(app) and _is_god() and not app.tutorial_active and config_toggle.button_pressed
		and is_instance_valid(_meeting_controls) and _meeting_controls.is_visible_in_tree()
		and _meeting_enabled and actor_type.selected==ROLE_TRIBE and _actor_id() in _meeting_ready
		and is_instance_valid(app.world) and app.world.has_method("start_ai_meeting")
		and (not is_instance_valid(app.ai_world_wizard) or not app.ai_world_wizard.visible)
		and (not is_instance_valid(app.debug_mcp) or app.debug_mcp.pending.is_empty()))

func _meeting_limit_allowed() -> bool:
	return (is_instance_valid(app) and _is_god() and not app.tutorial_active and config_toggle.button_pressed
		and is_instance_valid(_meeting_controls) and _meeting_controls.is_visible_in_tree()
		and is_instance_valid(app.world) and app.world.has_method("set_ai_meeting_limit")
		and (not is_instance_valid(app.ai_world_wizard) or not app.ai_world_wizard.visible)
		and (not is_instance_valid(app.debug_mcp) or app.debug_mcp.pending.is_empty()))

func _sync_meeting_limit() -> void:
	if not is_instance_valid(_meeting_limit):return
	var current:int=app.world.ai_meeting_limit() if is_instance_valid(app.world) and app.world.has_method("ai_meeting_limit") else 24
	var index:=_meeting_limit.get_item_index(current)
	_meeting_limit.select(index if index>=0 else 1)
	_meeting_limit.disabled=not _meeting_limit_allowed()

func _change_meeting_limit(index:int) -> void:
	if not _meeting_limit_allowed() or index<0 or index>=_meeting_limit.item_count:
		_sync_meeting_limit()
		return
	var error:String=app.apply_ai_meeting_limit(_meeting_limit.get_item_id(index))
	_sync_meeting_limit()
	_meeting_feedback.show()
	if error.is_empty():
		_meeting_feedback.text=app._tr("已保存新會議上限；進行中及等候中的會議不變。","Saved new meeting limit; active and queued meetings are unchanged.")
		Shell.feedback_color(_meeting_feedback,"success")
	else:
		_meeting_feedback.text=app._tr("無法保存會議上限；先前設定已保留。","Could not save meeting limit; previous setting retained.")
		Shell.feedback_color(_meeting_feedback,"error")

func _refresh_meeting_controls() -> void:
	if not is_instance_valid(_meeting_peer):return
	_meeting_controls.visible=actor_type.selected==ROLE_TRIBE and _meeting_enabled
	_sync_meeting_limit()
	var next:Array[int]=[]
	var current:=_actor_id()
	for tribe:Dictionary in app.ui_snapshot.get("tribes",[]):
		var id:=int(tribe.get("id",0))
		if id>0 and id!=current and id in _meeting_ready:next.append(id)
	if next!=_meeting_peer_ids or _meeting_peer.item_count==0:
		_meeting_peer_ids=next
		_meeting_peer.clear()
		_meeting_peer.add_item(app._tr("選擇對方部落","Choose the other tribe"))
		for id in next:_meeting_peer.add_item("#%d"%id)
		# No implicit default peer.
		_meeting_peer.select(0)
	_meeting_peer.disabled=not _meeting_allowed() or next.is_empty()
	_refresh_meeting_start()

func _refresh_meeting_start() -> void:
	if is_instance_valid(_meeting_start):
		_meeting_start.disabled=not _meeting_allowed() or _meeting_peer.selected<1 or _meeting_peer.selected>_meeting_peer_ids.size()

func _start_meeting() -> void:
	if not _meeting_allowed() or _meeting_peer.selected<1 or _meeting_peer.selected>_meeting_peer_ids.size():return
	var peer:int=_meeting_peer_ids[_meeting_peer.selected-1]
	var error:String=app.world.start_ai_meeting(_actor_id(),peer)
	_meeting_feedback.show()
	if error.is_empty():
		_meeting_feedback.text=app._tr("會議請求已收到；現有決策結束後開始。回覆與結果請見 AI 對話監控台。","Meeting requested; starts after existing decisions. See AI conversation monitor for replies and outcomes.")
		Shell.feedback_color(_meeting_feedback,"success")
	else:
		_meeting_feedback.text=app._tr("無法發起會議；請確認兩部落、模型授權及世界狀態。","Could not start meeting; check the tribes, model authorization and world state.")
		Shell.feedback_color(_meeting_feedback,"error")

func _refresh_capacity_button() -> void:
	if not is_instance_valid(_capacity_probe):return
	_capacity_probe.visible=_capacity_busy or profile_id.text.strip_edges() in _capacity_saved
	_capacity_probe.disabled=_capacity_busy or not _catalog_allowed() or not is_instance_valid(app.world) or not app.world.has_method("begin_ai_capacity_probe") or not profile_id.text.strip_edges() in _capacity_saved

func _read_capacity() -> void:
	_refresh_capacity_button()
	if _capacity_probe.disabled:return
	_capacity_alias=profile_id.text.strip_edges()
	var error:String=app.world.begin_ai_capacity_probe(_capacity_alias)
	_capacity_feedback.show()
	if error.is_empty():
		_capacity_world=app.world
		_capacity_busy=true
		_capacity_feedback.text=app._tr("正在查詢已儲存連線 %s 的服務容量；不進行推論。","Reading server capacity for saved profile %s; no inference.")%_capacity_alias
		Shell.feedback_color(_capacity_feedback,"warning")
	else:
		_capacity_feedback.text=app._tr("無法開始查詢服務容量；保留安全容量。","Could not start capacity probe; keeping conservative capacity.")
		Shell.feedback_color(_capacity_feedback,"error")
	_refresh_capacity_button()

func _poll_capacity() -> void:
	if not _capacity_busy:return
	if not is_instance_valid(_capacity_world) or _capacity_world!=app.world:
		_capacity_busy=false
		_capacity_world=null
		return
	var data:Variant=JSON.parse_string(_capacity_world.poll_ai_capacity_probe())
	if not data is Dictionary or data.get("state","")=="pending":return
	_capacity_busy=false
	_capacity_world=null
	_capacity_feedback.show()
	if data.get("state")=="ok":
		_capacity_feedback.text=app._tr("%s：已量測 %d 槽，不代表推論成功。","%s: measured %d slots; inference is not tested.")%[_capacity_alias,int(data.get("slots",1))]
		Shell.feedback_color(_capacity_feedback,"success")
	elif data.get("state")=="cancelled" or data.get("state")=="idle":
		_capacity_feedback.text=app._tr("容量查詢已取消。","Capacity probe cancelled.")
		Shell.feedback_color(_capacity_feedback)
	else:
		_capacity_feedback.text=app._tr("容量無法取得，使用保守容量 1 槽。","Capacity unavailable; using conservative capacity of 1 slot.")
		Shell.feedback_color(_capacity_feedback,"error")
	_refresh_capacity_button()

func _draft_identity() -> Array[String]:
	return [profile_id.text.strip_edges(), endpoint.text.strip_edges(), model.text.strip_edges()]

func _clear_credential() -> void:
	if not credential.text.is_empty() or credential.has_undo() or credential.has_redo() or credential.has_ime_text():
		if not credential.text.is_empty() or credential.has_ime_text():
			_catalog_key_revision+=1
			_discard_model_catalog()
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
	if is_instance_valid(_env_source_picker):_env_source_picker.select(0)
	_reset_tailnet_draft()
	_reset_llama_cpp_draft()
	_clear_credential()
	profile_feedback.text = ""
	profile_feedback.tooltip_text=""
	if workspace_active:
		profile_feedback.hide()
		_queue_workspace_resize()
	Shell.feedback_color(profile_feedback)
	_refresh_tailnet_controls()
	_refresh_capacity_button()

# Explicit catalog discovery shares the native single request slot with the wizard.
# No automatic request while typing, no inference, no credential-vault read.
func _catalog_signature() -> Array:
	return [profile_id.text.strip_edges(),endpoint.text.strip_edges(),requires_key.button_pressed,tailnet_http.button_pressed,_catalog_key_revision]

func _catalog_allowed() -> bool:
	return (is_instance_valid(app) and _is_god() and not app.tutorial_active
		and config_toggle.button_pressed and _connection_group.is_visible_in_tree()
		and (not is_instance_valid(app.ai_world_wizard) or not app.ai_world_wizard.visible)
		and (not is_instance_valid(app.debug_mcp) or app.debug_mcp.pending.is_empty()))

func _discard_model_catalog() -> void:
	if _catalog_busy and is_instance_valid(_catalog_world):
		_catalog_world.discard_ai_model_probe()
	_catalog_busy=false
	_catalog_world=null
	_catalog_identity.clear()
	if is_instance_valid(_catalog_picker):
		_catalog_picker.clear()
		_catalog_picker.text=app._tr("尚未搜尋服務模型","Catalog not loaded")
		_catalog_picker.disabled=true
		_catalog_probe.disabled=false
		_catalog_feedback.text=app._tr("搜尋指定服務可用的模型；也可手動輸入。需金鑰時先填入草稿金鑰。","Discover models from the specified server, or enter a model manually. Enter a draft API key if required.")
		Shell.feedback_color(_catalog_feedback)
	set_process(false)

func _discover_models() -> void:
	if not _catalog_allowed() or _catalog_busy: return
	_discard_model_catalog()
	var error: String = app.world.begin_ai_model_probe(profile_id.text.strip_edges(),endpoint.text.strip_edges(),requires_key.button_pressed,tailnet_http.button_pressed,credential.text if requires_key.button_pressed else "")
	if not error.is_empty():
		Shell.feedback_color(_catalog_feedback,"error")
		_catalog_feedback.text=_catalog_error(error)
		return
	_catalog_world=app.world
	_catalog_identity=_catalog_signature()
	_catalog_busy=true
	_catalog_probe.disabled=true
	_catalog_feedback.text=app._tr("正在讀取模型清單，不發送推論或遊戲資料。","Reading model catalog; no inference or game data sent.")
	Shell.feedback_color(_catalog_feedback,"warning")
	set_process(true)

func _catalog_error(code: String, status:=0) -> String:
	match code:
		"catalog_pending": return app._tr("另一個模型清單請求尚未完成，請稍後重試。","Another catalog request is running; retry shortly.")
		"invalid_profile": return app._tr("位址或授權不符規則，請確認完整網址及連線選項。","Invalid URL or authorization. Check the full URL and connection options.")
		"credential_missing", "credential_unavailable", "invalid_key": return app._tr("請輸入有效的草稿 API Key，或手動輸入模型。","Enter a valid draft API key or enter the model manually.")
		"tailnet_unsupported", "tailnet_route_unverified": return app._tr("Tailscale 路由未驗證，請檢查連線。","Tailnet route not verified. Check the connection.")
		"timeout": return app._tr("連線逾時，可手動輸入模型。","Request timed out. Manual model entry is available.")
		"http_status": return app._tr("服務回傳 HTTP %d，可手動輸入模型。","Server returned HTTP %d. Manual model entry is available.") % status
		_: return app._tr("未取得有效模型清單，可手動輸入。","No valid catalog. Manual model entry is available.")

func _process(_delta: float) -> void:
	if not _catalog_allowed() or app.world!=_catalog_world or _catalog_identity!=_catalog_signature():
		_discard_model_catalog()
		return
	if not _catalog_busy: return
	var data: Variant=JSON.parse_string(_catalog_world.poll_ai_model_probe())
	if not data is Dictionary or data.get("state")=="pending": return
	_catalog_busy=false
	_catalog_probe.disabled=false
	if data.get("state")=="ok":
		for name_value: String in data.get("models", []):
			_catalog_picker.add_item(name_value)
		_catalog_picker.select(-1)
		for i in range(_catalog_picker.item_count):
			if _catalog_picker.get_item_text(i)==model.text: _catalog_picker.select(i)
		_catalog_picker.disabled=_catalog_picker.item_count==0
		if _catalog_picker.selected<0:
			_catalog_picker.text=app._tr("選擇可用模型","Choose a model")
		_catalog_feedback.text=app._tr("找到 %d 個模型，請選擇；尚未驗證推論。","Found %d models. Select one; inference is not tested.") % _catalog_picker.item_count
		Shell.feedback_color(_catalog_feedback,"success")
	else:
		_catalog_feedback.text=_catalog_error(str(data.get("error","")),int(data.get("status",0)))
		Shell.feedback_color(_catalog_feedback,"error")

func _select_catalog_model(index: int) -> void:
	if not _catalog_allowed() or _catalog_identity!=_catalog_signature() or index<0 or index>=_catalog_picker.item_count: return
	var selected_model:=_catalog_picker.get_item_text(index)
	if selected_model==model.text: return
	model.text=selected_model
	# Existing model-specific grants are cleared exactly as for manual edits.
	_profile_draft_changed(model.text)
	if _catalog_identity!=_catalog_signature():
		_discard_model_catalog()
		_catalog_feedback.text=app._tr("模型名稱已填入。請重新確認金鑰或 Tailscale 授權後再儲存。","Model name entered. Reconfirm the key or Tailscale authorization before saving.")

func _exit_tree() -> void:
	if _catalog_busy and is_instance_valid(_catalog_world):
		_catalog_world.discard_ai_model_probe()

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
	_discard_model_catalog()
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

func _profile_note(value: String, tone := "neutral") -> void:
	profile_feedback.text = value
	profile_feedback.tooltip_text=value
	if workspace_active:
		profile_feedback.visible=workspace_page=="connection" and config_toggle.button_pressed and _is_god() and not value.is_empty()
		_queue_workspace_resize()
	feedback.text = value
	Shell.feedback_color(profile_feedback,tone)
	Shell.feedback_color(feedback,tone)

func _setup_profile_management() -> void:
	_management_layout=BoxContainer.new()
	_management_layout.name="AIConnectionManagementLayout"
	_management_layout.vertical=true
	_management_layout.add_theme_constant_override("separation",12)
	_management_layout.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_connection_group.add_child(_management_layout)
	_connection_group.move_child(_management_layout,0)
	_management_card=PanelContainer.new()
	_management_card.name="AIConnectionManagementCard"
	_management_card.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_management_card.size_flags_vertical=Control.SIZE_SHRINK_BEGIN
	_management_card.size_flags_stretch_ratio=1.0
	_management_card.add_theme_stylebox_override("panel",StyleBoxEmpty.new())
	_management_layout.add_child(_management_card)
	_connection_cards.reparent(_management_layout,false)
	_connection_cards.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_connection_cards.size_flags_stretch_ratio=2.7
	var manager: VBoxContainer=app._column(_management_card)
	manager.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	var title: Label = app._label(app._tr("管理已設定連線","Manage configured connections"),16,app.MINT)
	manager.add_child(title)
	_management_select=OptionButton.new()
	_management_select.name="AIProfileSelection"
	_management_select.fit_to_longest_item=false
	_management_select.clip_text=true
	_management_select.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_management_select.item_selected.connect(_select_managed_profile)
	manager.add_child(_management_select)
	var actions:=HFlowContainer.new()
	actions.add_theme_constant_override("h_separation",8)
	manager.add_child(actions)
	_management_edit=app._button(app._tr("編輯選定連線","Edit selected connection"),_edit_managed_profile,"AIProfileEdit")
	_management_remove=app._button(app._tr("移除選定連線","Remove selected connection"),_preview_profile_removal,"AIProfileForget")
	Shell.style_button(_management_remove,"danger")
	for button:Button in [_management_edit,_management_remove]:
		button.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
		button.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		actions.add_child(button)
	_management_hint=app._label("",12,app.MUTED)
	_management_hint.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	manager.add_child(_management_hint)
	_management_confirm_box=app._column(manager)
	_management_impact=app._label("",13,app.MUTED)
	_management_impact.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_management_confirm_box.add_child(_management_impact)
	var confirm_actions:=HFlowContainer.new()
	_management_confirm_box.add_child(confirm_actions)
	var cancel:Button=app._button(app._tr("取消","Cancel"),_cancel_profile_removal,"AIProfileRemoveCancel")
	var confirm:Button=app._button(app._tr("確認移除","Confirm removal"),_confirm_profile_removal,"AIProfileRemoveConfirm")
	Shell.style_button(confirm,"danger")
	for button:Button in [cancel,confirm]:
		button.size_flags_horizontal=Control.SIZE_EXPAND_FILL
		confirm_actions.add_child(button)
	_management_confirm_box.hide()
	_managed_edit_abort=app._button(app._tr("取消編輯","Cancel edit"),_cancel_managed_edit,"AIProfileEditCancel")
	manager.add_child(_managed_edit_abort)
	_managed_edit_abort.hide()
	_managed_edit_box=app._column(manager)
	_managed_edit_summary=app._label("",13,app.MUTED)
	_managed_edit_summary.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_managed_edit_box.add_child(_managed_edit_summary)
	_managed_edit_box.add_child(app._button(app._tr("確認儲存更新","Confirm update"),_confirm_managed_edit,"AIProfileEditConfirm"))
	_managed_edit_box.hide()
	_refresh_env_button=app._button(app._tr("重新載入 .env","Reload .env"),_preview_env_refresh,"AIProfileRefreshSources")
	manager.add_child(_refresh_env_button)
	_refresh_env_box=app._column(manager)
	_refresh_env_summary=app._label("",13,app.MUTED)
	_refresh_env_summary.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	_refresh_env_box.add_child(_refresh_env_summary)
	_refresh_env_box.add_child(app._button(app._tr("確認同步","Confirm synchronization"),_confirm_env_refresh,"AIProfileRefreshConfirm"))
	_refresh_env_box.add_child(app._button(app._tr("取消同步","Cancel synchronization"),_cancel_env_refresh,"AIProfileRefreshCancel"))
	_refresh_env_box.hide()
	profile_status.reparent(manager,false)

func _management_source(row: Dictionary) -> String:
	match row.get("source","session"):
		"env": return app._tr(".env 管理來源",".env-managed source")
		"stale_env": return app._tr("舊來源 · 授權已失效","Former source · authorization inactive")
		"remembered": return app._tr("已記住（手動或舊版）","Remembered (manual or legacy)")
		"unknown": return app._tr("記憶來源無法驗證","Remembered source unverified")
		_: return app._tr("僅本次工作階段","Session only")

func _refresh_management(native: Dictionary, metadata: Dictionary) -> void:
	var next: Dictionary={}
	for id: String in native:
		next[id]={"source":"unknown" if metadata.status=="invalid" else "session","model":str(native[id].get("model","")),"unlimited":bool(native[id].get("unlimited",false)),"registered":true}
		if metadata.rows.has(id):
			next[id].source=metadata.rows[id].source
			next[id].source_editable=metadata.rows[id].get("source_editable",true)
	# A .env draft by itself is not a saved connection. Show persisted rows and
	# current runtime profiles; merely loading .env doesn't create an alias.
	for id: String in metadata.rows:
		if not next.has(id):
			next[id]=metadata.rows[id].duplicate()
	if next != _management_rows:
		_management_rows=next
		var ids:=next.keys()
		ids.sort()
		_management_select.clear()
		_management_select.add_item(app._tr("選擇連線 ID","Select connection ID"))
		_management_select.set_item_metadata(0,"")
		var selected:=0
		for id: String in ids:
			_management_select.add_item(id+" · "+_management_source(next[id])+" · "+(app._tr("不限次數","Unlimited") if next[id].get("unlimited",false) else app._tr("有限","Limited"))+" · "+str(next[id].model).left(54))
			_management_select.set_item_metadata(_management_select.item_count-1,id)
			if id==_management_id: selected=_management_select.item_count-1
		_management_select.select(selected)
		if selected==0:
			_management_id=""
			_cancel_profile_removal()
	_refresh_management_actions(metadata.status)

func _select_managed_profile(index: int) -> void:
	_cancel_profile_removal()
	_cancel_managed_edit()
	_cancel_env_refresh()
	_management_id=str(_management_select.get_item_metadata(index))
	_refresh_management_actions(app.ai_profile_management_metadata().status)

func _refresh_management_actions(memory_status: String) -> void:
	var row: Dictionary=_management_rows.get(_management_id,{})
	var locked: bool=row.get("source","")=="env" and not row.get("source_editable",false)
	var allowed: bool=_is_god() and not app.tutorial_active and not row.is_empty()
	_management_edit.disabled=not allowed or locked or memory_status in ["invalid","env_invalid"]
	_management_remove.disabled=not allowed or locked or memory_status in ["invalid","env_invalid"] or not app.world.has_method("ai_profile_remove_preview_json")
	_management_hint.text=app._tr("以所選 ID 為準，與編輯表單無關。","Actions use the selected ID, independently of the edit form.")
	if is_instance_valid(_refresh_env_button):_refresh_env_button.disabled=not _is_god() or app.tutorial_active or app._env_source_path().is_empty()
	if locked:
		_management_hint.text=app._tr("此來源無可寫入的開發設定檔；請在原專案修改。","No writable checkout source file. Edit the original project.")
	elif row.get("source","")=="env":
		_management_hint.text=app._tr("編輯或移除此筆將同步修改專案 .env；先預覽並確認。","Editing/removing this source updates the project .env after confirmation.")
	elif memory_status=="invalid":
		_management_hint.text=app._tr("記憶設定無效，無法安全移除；請先修復設定檔。","Remembered settings are invalid; repair the preference file before removal.")
	elif memory_status=="env_invalid":
		_management_hint.text=app._tr(".env 來源無效，無法確認受保護 ID；修復後重新啟動。","Invalid .env; protected IDs cannot be confirmed. Repair and restart.")

func _edit_managed_profile() -> void:
	if _management_edit.disabled or not _is_god() or app.tutorial_active: return
	var row:Dictionary=_management_rows.get(_management_id,{})
	if row.is_empty():return
	_cancel_profile_removal()
	_cancel_managed_edit()
	_cancel_env_refresh()
	_discard_model_catalog()
	_clear_credential()
	_reset_tailnet_draft()
	_reset_llama_cpp_draft()
	_reset_unlimited()
	_env_source_picker.select(0)
	var fields:Dictionary=app.managed_profile_edit_fields(_management_id)
	_managed_edit_id=_management_id
	profile_id.text=_managed_edit_id
	profile_id.editable=false
	model.text=str(fields.get("model",row.get("model","")))
	endpoint.text=str(fields.get("endpoint",""))
	requires_key.set_pressed_no_signal(fields.is_empty())
	llama_cpp_compatibility.set_pressed_no_signal(bool(fields.get("llama",false)))
	if llama_cpp_compatibility.button_pressed:_toggle_llama_cpp(true)
	_refresh_tailnet_controls()
	_refresh_unlimited()
	_managed_edit_abort.show()
	_profile_note(app._tr("已載入選定連線；變更身份後請重新確認授權，再儲存更新。","Selected connection loaded; reauthorize any changed identity, then save the update."))
	if workspace_active: _workspace_scroll.ensure_control_visible(endpoint)
	endpoint.grab_focus()

func reload_env_sources()->void:
	var prior:Dictionary={}
	for source:Dictionary in _env_sources:
		if source.profile==profile_id.text.strip_edges():prior=source
	_env_sources=LocalAIPreset.sources(app.local_ai_preset)
	_env_source_picker.clear()
	_env_source_picker.add_item(app._tr("選擇 .env 來源／手動輸入","Select .env source / manual entry"))
	for source:Dictionary in _env_sources:
		_env_source_picker.add_item(source.profile+" · "+source.model)
	_env_source_picker.select(0)
	_env_source_picker.visible=_env_sources.size()>1
	preset_hint.text=LocalAIPreset.hint(app,app.local_ai_preset)
	preset_hint.visible=not preset_hint.text.is_empty()
	if _managed_edit_id.is_empty() and not prior.is_empty() and prior!=app._env_source_row(prior.profile):
		_discard_model_catalog()
		_clear_credential()
		_reset_tailnet_draft()
		_reset_llama_cpp_draft()
		profile_id.text=""
		endpoint.text=""
		model.text=""
		if not _env_sources.is_empty():_load_env_source(0)

func _cancel_managed_edit()->void:
	var was_editing:=not _managed_edit_id.is_empty()
	_managed_edit_id=""
	_managed_edit_ticket.clear()
	_managed_edit_payload.clear()
	if is_instance_valid(profile_id):
		profile_id.editable=true
		if was_editing:
			_discard_model_catalog()
			_clear_credential()
			_reset_tailnet_draft()
			_reset_llama_cpp_draft()
			profile_id.text=""
			endpoint.text=""
			model.text=""
	if is_instance_valid(_managed_edit_abort):_managed_edit_abort.hide()
	if is_instance_valid(_managed_edit_box):_managed_edit_box.hide()

func _preview_managed_edit(row:Dictionary, require_key:bool, unlimited:bool, remember:bool)->void:
	var ticket:Dictionary=app.preview_managed_ai_profile_removal(_managed_edit_id)
	if ticket.has("error") or row.id!=_managed_edit_id:
		_profile_note(app._tr("來源或連線狀態已變更，請先同步來源並重新選取。","Source or connection changed. Synchronize and select again."),"error")
		return
	_managed_edit_ticket=ticket
	_managed_edit_payload={"row":row,"key":require_key,"unlimited":unlimited,"remember":remember}
	var p:Dictionary=ticket.preview
	_managed_edit_summary.text=app._tr("確認更新 %s → %s？ 指派 %d／在途 %d；原指派回到離線，保留其他連線。%s", "Update %s → %s? %d assigned / %d in flight; affected assignments go offline, other profiles retained. %s")%[row.id,row.model,int(p.get("assigned",0)),int(p.get("inflight",0)),app._tr("將寫回 .env。","Writes to .env.") if not ticket.memory.source.is_empty() else ""]
	if not remember and not ticket.memory.row.is_empty():
		_managed_edit_summary.text+="\n"+app._tr("本次工作階段儲存會移除原記憶；重啟需重新確認。","Session-only save removes prior memory; confirmation is needed after restart.")
	_managed_edit_box.show()
	_profile_note(app._tr("請確認左側更新摘要；尚未寫入。","Confirm the update summary on the left; nothing saved yet."),"warning")

func _managed_transaction_error(error:String)->String:
	match error:
		"env_edit_required":return app._tr("此 ID 已有連線或舊記憶，請從管理清單選取並確認編輯。","This ID already has a profile or remembered record. Select it in management and confirm Edit.")
		"env_changed","preview_changed":return app._tr("來源或確認預覽已變更；重新同步及預覽。","Source or confirmation preview changed; reload and review again.")
		"source_write_failed":return app._tr(".env 寫入失敗，原連線保留。",".env write failed; previous profile retained.")
		"memory_write_failed":return app._tr("記憶設定寫入失敗，操作未完成。","Remembered settings write failed; action not completed.")
		"rollback_failed":return app._tr("操作失敗且自動復原未完整；請檢查 .env 與記憶設定。","Action failed and could not fully roll back; inspect .env and remembered settings.")
		"native_failed":return app._tr("原生更新失敗，記憶已復原。","Native update failed; memory was restored.")
		"invalid_profile":return app._tr("來源格式、網址、模型或授權不符規則。","Source identity, address, model or authorization is invalid.")
	var tail_error:=_tailnet_error(error)
	return tail_error if not tail_error.is_empty() else app._tr("無法完成連線更新（%s）。","Could not update connection (%s).")%error

func _confirm_managed_edit()->void:
	if not _is_god() or app.tutorial_active or _managed_edit_ticket.is_empty() or not _managed_edit_box.is_visible_in_tree():return
	var payload:=_managed_edit_payload.duplicate(true)
	var row:Dictionary=payload.row
	if _draft_identity()!=[row.id,row.endpoint,row.model] or payload.key!=requires_key.button_pressed or payload.unlimited!=unlimited_local.button_pressed or row.llama!=llama_cpp_compatibility.button_pressed or row.tailnet!=tailnet_http.button_pressed:
		_managed_edit_box.hide()
		_managed_edit_ticket.clear()
		_profile_note(app._tr("草稿已修改，請重新儲存與確認。","Draft changed; save and confirm again."),"warning")
		return
	if (row.tailnet and _draft_identity()!=_tailnet_draft_identity) or (row.llama and _draft_identity()!=_llama_cpp_draft_identity) or (payload.unlimited and _unlimited_signature()!=_unlimited_identity):
		_managed_edit_box.hide()
		_managed_edit_ticket.clear()
		_profile_note(app._tr("授權已變更，請重新確認。","Authorization changed; reconfirm."),"warning")
		return
	var error:String=app.confirm_managed_ai_profile_edit(_managed_edit_ticket,row,payload.key,payload.unlimited,payload.remember)
	_managed_edit_box.hide()
	_managed_edit_ticket.clear()
	if error.is_empty():
		_cancel_managed_edit()
		_profile_note(app._tr("已更新連線及對應來源；未發送推論。","Connection and source updated; no inference sent."),"success")
	else:
		_profile_note(_managed_transaction_error(error),"error")
	refresh()
	app._refresh_ai_profile_choices(app._read_ai_status())

func _cancel_env_refresh()->void:
	_refresh_env_ticket.clear()
	if is_instance_valid(_refresh_env_box):_refresh_env_box.hide()

func _preview_env_refresh()->void:
	if not _is_god() or app.tutorial_active:return
	_cancel_managed_edit()
	_cancel_profile_removal()
	var ticket:Dictionary=app.preview_env_refresh()
	if ticket.has("error"):
		_profile_note(app._tr(".env 無效或不可讀；已保留先前設定。",".env is invalid or unreadable; previous settings retained."),"error")
		return
	_refresh_env_ticket=ticket
	_refresh_env_summary.text=app._tr("重新載入來源：%d 筆舊連線撤銷；受影響的代理回到離線，不主動連線。","Reload sources: %d stale live profiles revoked; affected agents go offline, no automatic connection.")%ticket.remove.size()
	if ticket.snapshot.status=="missing":_refresh_env_summary.text+="\n"+app._tr(".env 目前不存在；保留舊記憶，可個別確認移除。",".env is missing; old remembered records are retained and can be removed individually.")
	_refresh_env_box.show()

func _confirm_env_refresh()->void:
	if not _is_god() or app.tutorial_active or _refresh_env_ticket.is_empty() or not _refresh_env_box.is_visible_in_tree():return
	var ticket:=_refresh_env_ticket.duplicate(true)
	_cancel_env_refresh()
	var error:String=app.confirm_env_refresh(ticket)
	_profile_note(app._tr("來源已同步；新增來源待確認。","Sources synchronized; new sources await confirmation.") if error.is_empty() else _managed_transaction_error(error),"success" if error.is_empty() else "error")
	refresh()

func _preview_profile_removal() -> void:
	if _management_remove.disabled or not _is_god() or app.tutorial_active or _management_id.is_empty() or not _management_ticket.is_empty(): return
	_cancel_managed_edit()
	_cancel_env_refresh()
	var ticket: Dictionary=app.preview_managed_ai_profile_removal(_management_id)
	if ticket.has("error"):
		var note: String=app._tr("無法安全預覽移除，未做變更。","Could not safely preview removal; nothing changed.")
		if ticket.error=="env_locked": note=app._tr(".env 來源不可寫入、無效或已變更；請重新同步後確認。",".env source is unavailable, invalid, or changed; synchronize and confirm again.")
		_profile_note(note,"error")
		return
	_management_ticket=ticket
	var p: Dictionary=ticket.preview
	var summary: String=app._tr("確定移除 %s（%s）？\n指派 %d · 在途 %d · 等候 %d · 會議 %d · 學習 %d\n受影響的角色回到離線規則；世界、模型檔及金鑰保留。遠端已收到的請求可能繼續。", "Remove %s (%s)?\nAssigned %d · In flight %d · Queued %d · Meetings %d · Learning %d\nAffected actors return to offline rules; world, model files and keys are retained. Already-received remote requests may continue.") % [ticket.id,str(p.get("model",_management_rows[_management_id].get("model",""))),int(p.get("assigned",0)),int(p.get("inflight",0)),int(p.get("queued",0)),int(p.get("meetings",0)),int(p.get("learning",0))]
	var affected:=PackedStringArray()
	for actor:Dictionary in p.get("actors",[]):
		affected.append((app._tr("部落","Tribe") if actor.kind=="tribe" else app._tr("居民","Resident"))+" #"+str(int(actor.id)))
	if not affected.is_empty(): summary+="\n"+", ".join(affected)
	if not ticket.memory.row.is_empty(): summary+="\n"+app._tr("下次啟動也不會載入這筆記憶。","This remembered record will also be removed for next launch.")
	if not ticket.memory.source.is_empty():summary+="\n"+app._tr("此筆亦會從 .env 移除。","This source will also be removed from .env.")
	_management_impact.text=summary
	_management_confirm_box.show()

func _cancel_profile_removal() -> void:
	_management_ticket.clear()
	if is_instance_valid(_management_confirm_box): _management_confirm_box.hide()

func _confirm_profile_removal() -> void:
	if _management_ticket.is_empty() or not _management_confirm_box.is_visible_in_tree() or not _is_god() or app.tutorial_active: return
	var ticket:=_management_ticket.duplicate(true)
	_cancel_profile_removal()
	if ticket.id!=_management_id: return
	var error: String=app.confirm_managed_ai_profile_removal(ticket)
	match error:
		"":
			if profile_id.text.strip_edges()==ticket.id:
				_discard_model_catalog()
				_clear_credential()
				_reset_tailnet_draft()
				_reset_llama_cpp_draft()
				profile_id.text=""
				endpoint.text=""
				model.text=""
			_profile_note(app._tr("已移除 %s；其他連線保留。","Removed %s; other connections retained.")%ticket.id,"success")
		"source_write_failed": _profile_note(app._tr(".env 寫入失敗，未移除連線。",".env write failed; connection was not removed."),"error")
		"memory_write_failed": _profile_note(app._tr("記憶寫入失敗，未移除連線。","Preference write failed; connection was not removed."),"error")
		"rollback_failed": _profile_note(app._tr("原生移除失敗，且記憶復原失敗；連線仍在，請檢查設定檔。","Native removal failed and preference restoration failed; connection remains. Check preferences."),"error")
		"native_failed": _profile_note(app._tr("原生移除未完成；記憶已復原。","Native removal was not completed; remembered record restored."),"error")
		_: _profile_note(app._tr("確認期間狀態已變更；未移除，請重新預覽。","State changed before confirmation. Nothing removed; preview again."),"warning")

func _save_profile(remember := false) -> void:
	if not _is_god():
		return
	var fields := _draft_identity()
	# A named source is an import draft, not authorization to replace a
	# saved profile whose endpoint is intentionally not exposed to the UI.
	# Selecting Manual or deliberately editing the draft returns to existing
	# explicit profile editing behavior (legacy single-source remains unchanged).
	if _managed_edit_id.is_empty() and _env_sources.size()>1 and _env_source_picker.selected>0:
		for existing:Dictionary in app._read_ai_status().get("profiles",[]):
			if str(existing.get("id","")).to_lower()==fields[0].to_lower():
				_profile_note(app._tr("已有此連線 ID，請直接使用既有連線；若確定要更新，先選手動輸入，再儲存。","This connection ID already exists. Use the existing profile, or explicitly select manual entry and save to update it."),"warning")
				return
	var tailnet := tailnet_http.button_pressed
	var llama := llama_cpp_compatibility.button_pressed
	var remembered := {"id":fields[0], "endpoint":fields[1], "model":fields[2], "tailnet":tailnet, "llama":llama}
	if remember and (requires_key.button_pressed or not LocalAIPreset.valid_remembered(remembered)):
		_profile_note(app._tr("只能記住格式有效的本機或 Tailscale 無金鑰連線。", "Only valid keyless loopback or Tailscale connections can be remembered."),"error")
		return
	if tailnet and fields != _tailnet_draft_identity:
		_reset_tailnet_draft()
		_reset_llama_cpp_draft()
		_refresh_tailnet_controls()
		_profile_note(_tailnet_error("tailnet_opt_in_required"),"warning")
		return
	if llama and fields != _llama_cpp_draft_identity:
		_reset_llama_cpp_draft()
		_profile_note(app._tr("連線資料已更改；如需相容模式，請重新勾選。",
			"The profile changed. Select compatibility mode again if needed."),"warning")
		return
	var unlimited := unlimited_local.button_pressed
	if unlimited and (_unlimited_signature() != _unlimited_identity or not BudgetDisplay.eligible(fields[1], requires_key.button_pressed, tailnet and _tailnet_available(), llama)):
		_reset_unlimited()
		_profile_note(BudgetDisplay.consent(app),"warning")
		return
	if not _managed_edit_id.is_empty():
		_preview_managed_edit(remembered,requires_key.button_pressed,unlimited,remember)
		return
	# A regular source save is an exact, current first registration;
	# changed or existing source aliases must use the confirmed Edit flow.
	var source:Dictionary=app._env_source_row(fields[0])
	var source_error:String=app.env_registration_error(remembered,requires_key.button_pressed)
	if not source_error.is_empty():
		_profile_note(app._tr("來源已變更或與 .env 不符，請先同步並使用左側編輯。","Source changed or does not match .env. Synchronize, then use Edit."),"warning")
		return
	var managed_registration:bool=not source.is_empty() and not app._env_source_path().is_empty()
	var error: String
	if managed_registration:
		error=app.register_managed_source(remembered,unlimited,remember)
	elif unlimited:
		error = app.world.set_ai_profile_with_budget_mode(fields[0], fields[1], fields[2], requires_key.button_pressed, tailnet, llama, true)
	elif llama:
		error = app.world.set_ai_profile_with_options(fields[0], fields[1], fields[2],
			requires_key.button_pressed, tailnet, true)
	else:
		error = app.world.set_ai_profile_with_transport(fields[0], fields[1], fields[2],
			requires_key.button_pressed, tailnet)
	var translated := _managed_transaction_error(error) if managed_registration and not error.is_empty() else _tailnet_error(error)
	var tone:="success" if error.is_empty() else "error"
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
			# Keep explicit consent for the unchanged draft. Changing identity or
			# leaving the authorized editor still clears consent; Tailscale clears
			# its draft above. Re-saving the same local profile must not downgrade it.
		if managed_registration:
			translated += app._tr(" · 來源已確認並記住。"," · Source confirmed and remembered.") if remember else ""
		elif remember:
			var remembered_ok: bool=app.remember_ai_profile(remembered, unlimited)
			translated += " · " + (app._tr("已記住；相符 .env 的不限次數許可會一併還原。", "Remembered for next launch; matching .env unlimited consent is restored.") if remembered_ok else app._tr("本次已儲存，但未能寫入記憶設定。", "Saved for this session, but could not write remembered settings."))
			if not remembered_ok: tone="warning"
		elif not app.reconcile_remembered_unlimited(remembered, unlimited):
			translated += " · " + app._tr("無法更新已記住的不限次數設定。", "Could not update remembered unlimited consent.")
			tone="warning"
	elif translated.is_empty() and unlimited:
		translated = BudgetDisplay.consent(app)
	elif translated.is_empty():
		translated = app._tr("Tailscale HTTP 需要字面 IPv4 和完整 /v1/chat/completions 路徑，不能附金鑰。也請檢查連線 ID、模型及數量。",
			"Tailscale HTTP requires a literal IPv4 address and the full /v1/chat/completions path, with no key. Check the profile ID, model and limit too.") if tailnet else app._tr("無法儲存：請檢查連線 ID、端點、模型與連線數量。", "Could not save. Check the profile ID, URL, model and profile limit.")
	_profile_note(translated,tone)
	refresh()
	app._refresh_ai_profile_choices(app._read_ai_status())

func _store_key() -> void:
	if _blocks_key():
		_clear_credential()
		_profile_note(_tailnet_error("tailnet_keys_forbidden"),"error")
		return
	var entered := credential.text
	_clear_credential()
	if not _is_god() or entered.is_empty():
		return
	var error: String = app.world.set_ai_key(profile_id.text.strip_edges(), entered)
	_profile_note(app._tr("金鑰已存入系統憑證。", "Key stored in the system keychain.") if error.is_empty() else app._tr("未儲存金鑰：請先建立連線，並確認系統憑證服務可用。", "Key not stored. Create the profile first and verify the system keychain is available."),"success" if error.is_empty() else "error")

func _remove_key() -> void:
	_clear_credential()
	if not _is_god():
		return
	if _blocks_key():
		_profile_note(_tailnet_error("tailnet_keys_forbidden"),"error")
		return
	var error: String = app.world.remove_ai_key(profile_id.text.strip_edges())
	_profile_note(app._tr("已移除系統憑證中的金鑰。", "Key removed from the system keychain.") if error.is_empty() else app._tr("未移除金鑰：請確認連線 ID 與系統憑證服務。", "Key not removed. Check the profile ID and system keychain."),"success" if error.is_empty() else "error")

func _assign() -> void:
	if not _is_god() or _actor_id() == 0:
		return
	var error: String = app.world.configure_ai_agent_fallback(actor_type.selected, _actor_id(), _profile(),
		int(period.value), int(budget.value), pause_on_failure.button_pressed)
	Shell.feedback_color(feedback,"success" if error.is_empty() else "error")
	feedback.text = app._tr("已儲存代理配置。", "Agent assignment saved.") if error.is_empty() else app._tr("未套用：請檢查對象、連線與請求限制。", "Not assigned. Check the agent, profile and request limits.")
	refresh()

func _trigger() -> void:
	if not _is_god() or _actor_id() == 0:
		return
	var error: String = app.world.trigger_ai_agent(actor_type.selected, _actor_id())
	Shell.feedback_color(feedback,"warning" if error.is_empty() else "error")
	feedback.text = app._tr("已要求決策；實際結果將由核心驗證。", "Decision requested; the core will validate the result.") if error.is_empty() else app._tr("未觸發：請先配置代理，並檢查限制或既有要求。", "Not triggered. Assign the agent first, then check the limit or pending request.")
	refresh()

# Match reports to the native assignment identity; actor IDs alone can be
# reused after reassignment and must not attribute historical success to a new model.
func _assignment_key(actor: Variant, assignment: Variant) -> String:
	if not actor is Dictionary or not assignment is String or assignment.is_empty(): return ""
	var kind:=str(actor.get("kind",""))
	var id:=int(actor.get("id",0))
	if id<=0 or not kind in ["tribe","resident"]: return ""
	return "%s:%d:%s" % [kind,id,assignment]

func _status_evidence(agents: Array,reports: Array) -> Dictionary:
	var latest: Dictionary={}
	for report: Dictionary in reports:
		var key:=_assignment_key(report.get("agent",{}),report.get("assignment_id"))
		if not key.is_empty(): latest[key]=report
	var result: Dictionary={}
	for agent: Dictionary in agents:
		if not agent.get("external",false): continue
		var id:=str(agent.get("profile",""))
		if id.is_empty() or id=="local": continue
		if not result.has(id):
			result[id]={"assigned":0,"thinking":0,"waiting":0,"paused":0,"retiring":0,"reports":[]}
		var detail:Dictionary=result[id]
		detail.assigned+=1
		if agent.get("thinking",false): detail.thinking+=1
		elif agent.get("waiting_for_worker",false): detail.retiring+=1
		elif agent.get("pending",false) or agent.get("in_flight",false): detail.waiting+=1
		if agent.get("paused",false): detail.paused+=1
		var key:=_assignment_key(agent.get("id",{}),agent.get("assignment_id"))
		if not key.is_empty() and latest.has(key) and detail.reports.size()<MAX_REPORTS:
			detail.reports.append(latest[key])
	return result

func _profile_error_code(entry: Dictionary) -> String:
	var error:Variant=entry.get("last_error_kind")
	return error if error is String else ""

func _profile_error_note(code: String) -> String:
	match code:
		"timeout": return app._tr("模型逾時；檢查服務、位址及模型，或切換離線規則。","Model timed out. Check service, endpoint and model, or switch to offline rules.")
		"invalid_key","credential_missing","credential_unavailable": return app._tr("API Key 或系統憑證不可用；請檢查授權設定。","API key or keychain unavailable. Check authorization.")
		"tailnet_unsupported","tailnet_route_unverified": return _tailnet_error(code)
		"invalid_profile","invalid_request","unavailable","redirect","http_status": return app._tr("連線或 API 要求失敗；請檢查完整網址、服務、金鑰及模型名稱。","Connection or API request failed. Check full endpoint, server, key and model name.")
		"action_unavailable": return app._tr("該行動不在當次派發的允許清單，未執行。","Action unavailable in the dispatch-time list; not executed.")
		"no_available_action","no_available_actions": return app._tr("當時無可用模型行動，原生規則處理。","No available model action; native rules handle it.")
		"output_budget_exceeded": return app._tr("服務回報輸出 token 超過請求上限，提案未採用。","Provider-reported output tokens exceeded requested cap; proposal not applied.")
		"native_rejected","unauthorized": return app._tr("原生重新驗證後拒絕，不代表連線失敗。","Native revalidation rejected action; not a connection failure.")
		"stale","stale_proposal": return app._tr("模型已回覆，但提案過期；原生遊戲規則保留最新決策權。","Model replied, but proposal expired; current game rules retain decision authority.")
		"invalid_response","response_truncated","response_too_large","invalid_proposal": return app._tr("模型結果未能使用；檢查模型相容性，或分配離線規則。","Model result unusable. Check compatibility or assign offline rules.")
		_: return app._tr("最近推論有錯誤；請檢查服務設定或切換離線規則。","A recent inference error occurred. Check server settings or switch to offline rules.")

func _profile_evidence(entry: Dictionary,detail: Dictionary) -> String:
	var rows:=PackedStringArray()
	var attempts:=int(entry.get("requests",0))
	var current_reports:Array=detail.get("reports",[])
	var error:=_profile_error_code(entry)
	rows.append(app._tr("已設定連線","Configured connection"))
	if entry.has("reasoning_support"):
		rows.append(app._tr("思考能力已確認","Thinking capability confirmed") if entry.reasoning_support=="confirmed" else app._tr("思考能力未確認；一般推論","Thinking capability unconfirmed; ordinary inference"))
	var last:Variant=entry.get("last_inference")
	if last is Dictionary and last.get("thinking_strength") in ["fast","balanced","deep"]:
		var strength:String={"fast":app._tr("快速","Fast"),"balanced":app._tr("平衡","Balanced"),"deep":app._tr("深度","Deep")}[last.thinking_strength]
		rows.append(app._tr("最近實際請求：%s · 請求上限 %d token · %d ms","Last actual request: %s · requested cap %d tokens · %d ms")%[strength,int(last.get("max_output_tokens",0)),int(last.get("timeout_ms",0))])
	var capacity:=maxi(1,int(entry.get("backend_capacity",1)))
	match str(entry.get("capacity_status","unverified")):
		"verified":
			var measured:String=app._tr("已量測：%d 槽","Measured: %d slots")%capacity
			if entry.get("capacity_age_ms")!=null:
				measured+=" · "+app._tr("%d 秒前（非即時連線健康）","%d s ago (not live connection health)")%int(float(entry.capacity_age_ms)/1000.0)
			rows.append(measured)
		"unavailable":rows.append(app._tr("容量無法取得；保守使用 %d 槽","Capacity unavailable; conservatively using %d slots")%capacity)
		_:rows.append(app._tr("容量未驗證；保守使用 %d 槽","Capacity unverified; conservatively using %d slots")%capacity)
	if entry.get("capacity_pending",false):rows.append(app._tr("容量查詢中（非推論）","Capacity probe pending (not inference)"))
	var latest_latency:int=int(entry.get("last_latency_ms",0))
	if error in ["stale","stale_proposal"]:
		if latest_latency>0:rows.append(app._tr("最近回覆耗時","Last reply latency")+" %d ms"%latest_latency)
	elif int(entry.get("transport_errors",0))>0 and not error.is_empty():
		if latest_latency>0:rows.append(app._tr("最近嘗試耗時","Last attempt latency")+" %d ms"%latest_latency)
	elif latest_latency>0:
		rows.append(app._tr("最近模型請求耗時","Last model request latency")+" %d ms"%latest_latency)
	if attempts==0:
		rows.append(app._tr("尚未送出推論；可先分配代理。","No inference sent; assign an agent first."))
	elif current_reports.is_empty() and error.is_empty():
		rows.append(app._tr("未確認推論結果（嘗試次數並非成功）。","Inference result unconfirmed (attempts do not prove success)."))
	if int(detail.get("thinking",0))>0:
		rows.append(app._tr("模型推論進行中：%d 個代理。","Inference in progress: %d agents.") % int(detail.thinking))
	if int(detail.get("waiting",0))>0:
		rows.append(app._tr("等候處理：%d 個代理（不代表正在推論）。","Awaiting processing: %d agents (not necessarily inferring).") % int(detail.waiting))
	if int(detail.get("retiring",0))>0:
		rows.append(app._tr("舊工作等待回收：%d 個代理（結果不再適用）。","Retiring workers: %d agents (results no longer applicable).") % int(detail.retiring))
	if int(detail.get("paused",0))>0:
		rows.append(app._tr("暫停：%d 個代理。","Paused: %d agents.") % int(detail.paused))
	if not error.is_empty(): rows.append(_profile_error_note(error))
	if not current_reports.is_empty():
		rows.append(app._tr("目前指派的最近決策紀錄（非即時連線健康）：","Recent decisions for current assignments (not live connection health):"))
		for report:Dictionary in current_reports:
			var actor:Dictionary=report.get("agent",{})
			rows.append(_report(report,str(actor.get("kind","")),int(actor.get("id",0))))
	return "\n".join(rows)

func _render_reports(reports: Array, connections: Array, agents: Array, state: Dictionary = {}, evidence: Dictionary = {}) -> void:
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
		if connections.is_empty():
			rows.append(app._tr("尚無外部連線；離線規則可運作。","No external profiles; offline rules are available."))
		else:
			rows.append(app._tr("已設定 %d 條連線；尚未送出推論。","%d configured connections; no inference sent.") % connections.size())
	for connection: Dictionary in connections:
		var profile:=str(connection.get("id",""))
		rows.append("%s · %s · %s" % [profile, app._tr("已用 %d 次", "%d attempts") % int(connection.get("requests", 0)), BudgetDisplay.profile_usage(app, connection)])
		rows.append(_profile_evidence(connection,evidence.get(profile,{})))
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
	if not reports.is_empty(): rows.append(app._tr("歷史決策（含先前指派，不代表目前模型）：","Decision history (may include previous assignments, not the current model):"))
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
	_set_reports_text("\n".join(rows))

func _set_reports_text(value: String) -> void:
	if status.text==value: return
	status.text=value
	if workspace_active: _queue_workspace_resize()

func _report(report: Dictionary, kind: String, target: int) -> String:
	var role: String = app._tr("部落", "Tribe") if kind == "tribe" else app._tr("居民", "Resident")
	var labels := {
		"local_rules": app._tr("傳統規則", "Offline rules"),
		"queued": app._tr("提案通過檢查，等候套用", "Proposal validated, awaiting application"),
		"wait": app._tr("決策：等待（未新增指令）", "Decision: wait (no new order)"),
		"executed": app._tr("已由核心執行", "Applied by core"),
		"dispute_recorded": app._tr("糧食爭端已登記（未結算）","Food dispute recorded, not settled"),
		"diplomacy_proposed": app._tr("外交意向已登記（未結算）","Diplomatic intent recorded, not settled"),
		"crisis_recorded": app._tr("危機選擇已登記（未結算）", "Crisis choice recorded, not settled"),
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
