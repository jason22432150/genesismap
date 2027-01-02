extends RefCounted
## Closed registry. Input can only address reviewed, stable controls, never a node path,
## method name or arbitrary input event. Re-resolve after HUD/language reconstruction.
const BUTTONS := "WorkspaceToolsToggle AIWorkspaceConnection AIWorkspaceAssignment AIWorkspaceLearning AIWorkspaceStatus ObservationTabJournal ObservationTabChronicle ObservationTabAI ObservationAIClose ObservationAITranscript AITranscriptToggle AITranscriptClose ControlWindowToggle ControlWindowDock ControlWindowControls ControlWindowJournal ControlWindowChronicle HudCollapse HudExpand ValleyJournalMapToggle ValleyJournalToggle ValleyJournalClose ValleyJournalDock ValleyJournalWide ValleyJournalAll ValleyJournalModel ValleyJournalLocal ValleyJournalAid ValleyJournalFollow ValleyJournalLatest Settings SettingsCenterClose SettingsGeneral SettingsDisplay SettingsControls SettingsAdvanced TabObserve TabMap TabResidents TabBuild TabTribes TabMore TribeEconomy TribeDiplomacy MoreWorld MoreSave MoreAI MoreHelp RunPause Step FullMap DetailMap FitDetail Rotate ZoomIn ZoomOut PanLeft PanRight PanUp PanDown CloseSelectionCard FocusObject SelectionCardDetails ChronicleToggle CloseChronicle ChronicleHistory ChroniclePeople ChronicleNations ChronicleBattle ChronicleWildlife ChronicleSetup ChronicleFollow ChronicleBattleFocus ChronicleBatchApply CivilizationSetup ApplySelection ClearSelection Undo Redo Spawn Generate ActivateEcology EcologyDemo ResidentialDemo SurvivalDemo TribalDemo PlayableDemo StartCivilization StartValley LocateTribe FoundTribe SendTribeOrder Pact DeclareWar Betray Peace Save Load Previous AutoLoad AutoPrevious BeginnerTutorial TutorialStart TutorialLocate TutorialPlaceFood TutorialStep TutorialObserve TutorialFinish TutorialRestart TutorialSkip Language DisplayResolutionReset HudFontReset AIProfileSave AIAssign AITrigger"
const OPTIONS := "WorkspacePreset Mode Speed Tool Terrain Species Follow Deposit DisplayResolution HudTextSize HudFontFamily HudFontSize TribeRoster TribeSpecies TribeAction HarvestResource Building TradeTarget TradeGive TradeReceive NationPolicy DiplomacyActor DiplomacyTarget AIActorType AIActor AIAgentProfile ChronicleResident ChronicleBatchProfile ChronicleBatchScope ChronicleProfile0 ChronicleProfile1 ChronicleProfile2 ChronicleProfile3 ChronicleProfile4 ChronicleProfile5 ValleyProfile0 ValleyProfile1"
const NUMBERS := "Radius Elevation Amount Density WorldWidth WorldHeight TribePopulation HarvestAmount CraftBatches TradeGiveAmount TradeReceiveAmount AIPeriod AIBudget ChronicleBudget"
const TOGGLES := "Grid GuardDuty CombatRule NewWorldEcology AutosaveEnabled HudLargeText AIToggle AIRequiresKey AILlamaCppCompatibility AIPauseOnFailure ChronicleModelsOnly"
const FIELDS := "Seed AIModel AIProfileID AIEndpoint"
const PROTECTED := "EconomicMarketExpand EconomicTaxMode EconomicTaxRate EconomicTaxApply EconomicPolicyMode EconomicPolicyApply EconomicDemolish EconomicCropExpand EconomicCropMode EconomicCropSeed EconomicCropGrowth EconomicCropHarvest EconomicCropApply EconomicDisease EconomicFamine AIWorkspaceThinking AIThinkingOpen AIThinkingMode AIThinkingPreset AIThinkingTokens AIThinkingTimeout AIThinkingTemperature AIThinkingHistory AIThinkingEnabled AIThinkingReasoningBudget AIThinkingApply AIThinkingReset AIThinkingProfile AIThinkingProfileMode AIThinkingProfileApply AIThinkingActor AIThinkingActorMode AIThinkingActorApply AIThinkingProbe AIThinkingProbeConfirm AIThinkingProbeCancel AICapacityProbe AIMeetingPeer AIMeetingStart AIMeetingLimit AIEnvSource WizardEnvSource AIDialogueMode AIPerformancePreset RestoreLatestSave ContinueLastWorld EventLocationReturn WizardQuickStart WizardExistingProfile WizardReuseProfile WizardBatchScope WizardBatchProfile WizardBatchApply ChronicleLatestModelLocate ValleyJournalLocate0 ValleyJournalLocate1 ValleyJournalLocate2 ValleyJournalLocate3 ValleyJournalLocate4 ValleyJournalLocate5 ValleyJournalLocate6 ValleyJournalLocate7 ValleyJournalLocate8 ValleyJournalLocate9 ValleyJournalLocate10 ValleyJournalLocate11 ChronicleEventLocate0 ChronicleEventLocate1 ChronicleEventLocate2 ChronicleEventLocate3 ChronicleEventLocate4 ChronicleEventLocate5 ChronicleEventLocate6 ChronicleEventLocate7 ChronicleEventLocate8 ChronicleEventLocate9 ChronicleEventLocate10 ChronicleEventLocate11 ChronicleWildlifeLocate0 ChronicleWildlifeLocate1 ChronicleWildlifeLocate2 ChronicleWildlifeLocate3 ChronicleWildlifeLocate4 ChronicleWildlifeLocate5 ChronicleWildlifeLocate6 ChronicleWildlifeLocate7 ChronicleWildlifeLocate8 ChronicleWildlifeLocate9 ChronicleWildlifeLocate10 ChronicleWildlifeLocate11 ChronicleMemoryLocate0 ChronicleMemoryLocate1 ChronicleMemoryLocate2 ChronicleMemoryLocate3 ChronicleMemoryLocate4 ChronicleMemoryLocate5 ChronicleMemoryLocate6 ChronicleBattleLocate0 ChronicleBattleLocate1 ChronicleBattleLocate2 ChronicleBattleLocate3 ChronicleBattleLocate4 ChronicleBattleLocate5 ChronicleBattleLocate6 ChronicleBattleLocate7 ChronicleBattleLocate8 ChronicleBattleLocate9 AIModelProbe AIModelCatalog AILearningLimit AILearningLimitApply AILearningToggle1 AILearningRollback1 AILearningToggle2 AILearningRollback2 AIProfileRemember AIProfileForget AIProfileSelection AIProfileEdit AIProfileRemoveConfirm AIProfileRemoveCancel AIProfileEditConfirm AIProfileEditCancel AIProfileRefreshSources AIProfileRefreshConfirm AIProfileRefreshCancel WizardRememberProfile ValleyJournalRow0 ValleyJournalRow1 ValleyJournalRow2 ValleyJournalRow3 ValleyJournalRow4 ValleyJournalRow5 ValleyJournalRow6 ValleyJournalRow7 ValleyJournalRow8 ValleyJournalRow9 ValleyJournalRow10 ValleyJournalRow11 AIUnlimitedLocal WizardUnlimitedLocal AICredential AIKeySave AIKeyRemove AITailnetHttp DebugMcpToggle DebugMcpPair StartAIWorld WizardCancel WizardBack WizardNext WizardFinish WizardScenario WizardMapPreset WizardMapSize WizardMapSeed WizardMapReroll WizardVillageSpecies0 WizardVillageSpecies1 WizardVillageSpecies2 WizardVillagePopulation0 WizardVillagePopulation1 WizardVillagePopulation2 WizardAlias WizardAddress WizardRequiresKey WizardTailnet WizardLlama WizardKey WizardProbe WizardCatalog WizardModel WizardSaveProfile WizardRole0 WizardRole1 WizardRole2 WizardRole3 WizardRole4 WizardRole5 WizardBudget SettingsStartWizard SettingsCancelAction SettingsConfirmAction"
const APPROVE := "Generate EcologyDemo ResidentialDemo SurvivalDemo TribalDemo PlayableDemo StartCivilization StartValley Save Load Previous AutoLoad AutoPrevious AIProfileSave AIAssign AITrigger TutorialStart TutorialRestart TutorialSkip TutorialFinish Undo Redo"
const CAN_TICK := "Step Spawn GuardDuty FoundTribe SendTribeOrder Pact DeclareWar Betray Peace CombatRule"
var app
var types := {}
var nodes := {}
var unreviewed := {}

func _init(host) -> void:
	app = host
	for pair in [[BUTTONS,"button"],[OPTIONS,"choice"],[NUMBERS,"integer"],[TOGGLES,"toggle"],[FIELDS,"text"],[PROTECTED,"human_only"]]:
		for id in str(pair[0]).split(" "):
			types[id] = pair[1]

func lookup() -> void:
	nodes.clear()
	unreviewed.clear()
	_scan(app)
	# Scan only the explicitly owned, detached root; never arbitrary windows.
	if is_instance_valid(app.control_window):
		_scan(app.control_window.content)
	if is_instance_valid(app.ai_transcript_window):
		_scan(app.ai_transcript_window._close)

func _scan(n: Node) -> void:
	# Detached old controls are freed at frame end. Do not cross native dialogs,
	# embedded 3D renderers, Debug MCP internals, or editor implementation children.
	if n is Window or n is SubViewport or n.is_queued_for_deletion():
		return
	var id := String(n.name)
	if types.has(id):
		# An accidental duplicate fails closed, never select an arbitrary control.
		nodes[id] = null if nodes.has(id) else n
		return
	if n is BaseButton or n is SpinBox or n is LineEdit:
		# Future controls are discoverable but not callable until reviewed. Never
		# echo their text, node path, contents or bytes.
		var cls := String(n.get_class())
		unreviewed[cls] = int(unreviewed.get(cls,0))+1
		return
	for child in n.get_children():
		if child is Control or child is CanvasLayer:
			_scan(child)

func failure(reason: String) -> Dictionary:
	return {"ok":false,"error":reason}

func success(value: Variant) -> Dictionary:
	return {"ok":true,"result":value}

func integer(v: Variant) -> bool:
	return (v is int or v is float) and is_finite(float(v)) and float(v) == floor(float(v))

func _safe_endpoint(s: String) -> bool:
	if s.is_empty():
		return true
	if not (s.begins_with("https://") or s.begins_with("http://")) or not s.ends_with("/v1/chat/completions"):
		return false
	for bad in ["@","?","#","%","\\"," ","\n","\r","\t"]:
		if bad in s:
			return false
	var host_port := s.split("://",true,1)[1].trim_suffix("/v1/chat/completions")
	return not host_port.is_empty() and "/" not in host_port

func view(id: String, verbose: bool) -> Dictionary:
	var t: String = types[id]
	var n = nodes.get(id)
	var d := {"id":id,"type":t,"available":n != null,"visible":false,"enabled":false}
	if n == null or t == "human_only":
		return d
	d.visible = n.is_visible_in_tree()
	d.enabled = false if id=="Mode" else (not n.disabled if n is BaseButton else n.editable)
	if n is BaseButton and not n is OptionButton:
		d.label = n.text.left(100)
	match t:
		"choice":
			d.value = n.get_selected_id() if id=="Speed" else n.selected
			d.count = n.item_count
			if verbose:
				var choices := []
				for i in n.item_count:
					choices.append({"value":n.get_item_id(i) if id=="Speed" else i,"label":n.get_item_text(i).left(96),"enabled":not n.is_item_disabled(i)})
				d.choices = choices
		"integer":
			d.value = int(n.value)
			d.min = int(n.min_value)
			d.max = int(n.max_value)
		"toggle":
			d.value = n.button_pressed
		"text":
			d.value = n.text.left(n.max_length) if id != "AIEndpoint" or _safe_endpoint(n.text) else "[redacted]"
	return d

func state() -> Dictionary:
	var size: Vector2i = app.world.map_size()
	var physical_speed:float=app._effective_world_speed()
	return {"tick":int(app.ui_snapshot.get("tick",0)),"seed":str(app.ui_snapshot.get("seed",0)),
		"paused":app.paused,"mode":app.mode,"speed":physical_speed,"displayed_speed":physical_speed*app.SimulationPacing.DISPLAY_MULTIPLIER,"target_ticks_per_second":physical_speed/app.BASE_SECONDS if app._pacing_running() else 0.0,"width":size.x,"height":size.y,
		"residents":app.ui_snapshot.get("residents",[]).size(),"tribes":app.ui_snapshot.get("tribes",[]).size(),
		"selection":[app.selected.x,app.selected.y],"follow":app.follow_id,"zoom":app.world_atlas.zoom,
		"section":app.active_section,"world":app.world_title_code,"tutorial":app.tutorial_active}

func external_enabled() -> bool:
	for row in app._read_ai_status().get("agents",[]):
		if bool(row.get("external",false)):
			return true
	return false

# A human opt-in to automatic learning is not permission for MCP to create
# an eligible assignment. Recheck at dry validation and actual dispatch.
func _would_enable_learning(id: String) -> bool:
	if id not in ["AIAssign", "StartValley"]: return false
	var status: Dictionary = app._read_ai_status()
	var learning: Dictionary = status.get("learning", {})
	if not learning.get("default_enabled", false): return false
	var unlimited := {}
	for profile: Dictionary in status.get("profiles", []):
		if profile.get("unlimited", false): unlimited[str(profile.get("id", ""))] = true
	if id == "StartValley":
		for pick: OptionButton in app.valley_panel.picks:
			if pick.selected >= 0 and pick.selected < app.valley_panel.aliases.size() and unlimited.has(app.valley_panel.aliases[pick.selected]): return true
		return false
	var panel = app.ai_panel
	var actor: int = panel._actor_id()
	if panel.actor_type.selected != 0 or actor not in [1,2] or not unlimited.has(panel._profile()): return false
	var view: Variant = JSON.parse_string(app.world.view_json())
	if view is Dictionary and not view.get("valley") is Dictionary: return false
	for row: Dictionary in learning.get("agents", []):
		if int(row.get("tribe", 0)) == actor and row.get("default_suppressed", false): return false
	return true

func risk(tool: String, args: Dictionary) -> bool:
	if tool == "backup": return true
	var id = args.get("id","")
	if tool == "invoke" and id in APPROVE.split(" "):
		return true
	if tool == "set" and id == "AutosaveEnabled" and args.get("value") == true:
		return true
	if tool == "invoke" and id == "RunPause" and app.paused:
		return external_enabled() or app.auto_enabled
	if tool == "set" and id == "Speed" and not app.paused and app._speed_change_may_increase(int(args.value)):
		return external_enabled() or app.auto_enabled
	if tool == "map" and args.get("action") == "edit":
		return app.tool_select.selected == app.Tool.FILL or app.radius_input.value>0
	if tool == "invoke" and id == "ApplySelection":
		return app.selection.size.x*app.selection.size.y>1
	if tool == "map" and args.get("action") == "spawn" or id in CAN_TICK.split(" "):
		# Tick may dispatch external inference or rotate an existing autosave.
		return external_enabled() or (app.auto_enabled and int(app.ui_snapshot.get("tick",0)) + 1 - app.auto_last_tick >= app.auto_interval_ticks)
	return false

func consent_context(tool: String, args: Dictionary) -> Dictionary:
	# Use only a compact targeted snapshot for human presentation; keep a separate
	# full signature below to catch changed selections while an approval is open.
	var id: String = str(args.get("id",tool))
	var keys: Array = []
	if id in ["AIProfileSave","AITrigger","AIAssign"]:
		keys = ["AIProfileID","AIEndpoint","AIModel","AIRequiresKey","AITailnetHttp","AILlamaCppCompatibility","AIActorType","AIActor","AIAgentProfile","AIPeriod","AIBudget","AIPauseOnFailure"]
	elif id in ["Generate","StartCivilization","StartValley"]:
		keys = ["Seed","WorldWidth","WorldHeight","NewWorldEcology"] if id == "Generate" else (["ValleyProfile0","ValleyProfile1"] if id == "StartValley" else ["ChronicleProfile0","ChronicleProfile1","ChronicleProfile2","ChronicleProfile3","ChronicleProfile4","ChronicleProfile5","ChronicleBudget"])
	elif id in ["ApplySelection","map","Undo","Redo"]:
		keys = ["Tool","Terrain","Deposit","Radius","Elevation","Amount","Density"]
	elif id in ["RunPause","Speed","Step"]: keys = ["Speed","AutosaveEnabled"]
	var draft := {}
	var ai_state: Dictionary = app._read_ai_status()
	var unlimited_aliases := {}
	for profile: Dictionary in ai_state.get("profiles", []):
		unlimited_aliases[str(profile.get("id", ""))] = bool(profile.get("unlimited", false))
	for k: String in keys:
		if nodes.get(k) == null:
			continue
		if k == "AITailnetHttp":
			draft[k] = bool(nodes[k].button_pressed)
		elif types[k] == "choice":
			var n: OptionButton = nodes[k]
			draft[k] = n.get_item_text(n.selected).left(80) if n.selected >= 0 else ""
			var aliases: Array = []
			if k.begins_with("ValleyProfile"):
				aliases = app.valley_panel.aliases
			elif k.begins_with("ChronicleProfile"):
				aliases = app.chronicle_panel.aliases
			elif k == "AIAgentProfile":
				aliases = app.ai_panel.profile_ids
			if n.selected >= 0 and n.selected < aliases.size():
				# Never rely on a truncated display model label for budget consent.
				var alias := str(aliases[n.selected])
				draft[k + "Unlimited"] = bool(unlimited_aliases.get(alias, false))
		else:
			draft[k] = view(k,false).get("value")
	var active_external := []
	for agent in ai_state.get("agents",[]):
		if bool(agent.get("external",false)):
			active_external.append({"who":agent.get("id"),"profile":agent.get("profile"),"attempt_budget":agent.get("attempt_budget"),"unlimited":agent.get("unlimited",false)})
	return {"tool":tool,"arguments":args,"draft":draft,"external_count":active_external.size(),"first_assignments":active_external.slice(0,6),"mode":app.mode,"paused":app.paused,
		"selected":[app.selected.x,app.selected.y],"rectangle":[app.selection.position.x,app.selection.position.y,app.selection.size.x,app.selection.size.y],"world":str(app.ui_snapshot.get("seed",0)),
		"may_send_model_requests":id in ["AITrigger","AIAssign","StartCivilization","StartValley"] or external_enabled()}

func consent_signature(tool: String, args: Dictionary) -> String:
	var d := consent_context(tool,args)
	d.world_instance = app.world.get_instance_id()
	d.world_generation = app.debug_world_generation
	# For rate changes, bind to the existing rate/assignments but do not
	# invalidate the confirmation merely because the clock has advanced.
	if tool=="set" and args.get("id")=="Speed" and not app.paused:
		var assignments := []
		for agent in app._read_ai_status().get("agents",[]):
			assignments.append([agent.get("id"),agent.get("assignment_id"),agent.get("profile"),agent.get("attempt_budget"),agent.get("unlimited",false)])
		d.assignments=assignments
		d.speed=app._effective_world_speed()
		return JSON.stringify(d)
	d.tick = app.ui_snapshot.get("tick",0)
	d.controls = {}
	for k in types:
		if types[k] not in ["button","human_only"] and nodes.get(k) != null:
			d.controls[k] = view(k,false).get("value")
	d.agents = app._read_ai_status().get("agents",[])
	return JSON.stringify(d)

func slots() -> Dictionary:
	return {"manual":{"exists":FileAccess.file_exists(app._save_path())},
		"automatic":{"exists":FileAccess.file_exists(app._auto_path())},
		"debug_backup":{"exists":FileAccess.file_exists(_backup_path())},
		"previous":"Revision is stored inside each SQLite slot; loading a revision requires game approval."}

func _backup_path() -> String:
	return ProjectSettings.globalize_path("user://mcp-world-backup.sqlite3")

func run(tool: String, args: Dictionary, dry := false) -> Dictionary:
	if tool in ["state","inventory","save_slots"]:
		if not args.is_empty(): return failure("Unexpected arguments")
		if tool == "state": return success(state())
		if tool == "save_slots": return success(slots())
		var rows := []
		for id in types:
			rows.append(view(id,false))
		for cls in unreviewed:
			rows.append({"id":"unreviewed."+str(cls),"type":"unreviewed","enabled":false,"available":false,"count":unreviewed[cls]})
		return success(rows)
	if tool == "backup":
		if args.size()!=1 or not args.get("action") in ["create","restore","restore_previous"] or app.tutorial_active or not app.paused:
			return failure("Pause outside the tutorial and choose a valid fixed backup operation")
		if dry: return success(null)
		var err: String
		if args.action=="create": err=app.world.write_save(_backup_path())
		else:
			err=app.world.read_save(_backup_path(),args.action=="restore_previous")
			if err.is_empty(): app._after_world_change()
		if not err.is_empty(): return failure("Fixed backup unavailable or operation refused")
		return success({"slots":slots(),"state":state()})
	if tool == "diagnostics":
		return diag(args)
	if tool == "map":
		return map_action(args,dry)
	var id = args.get("id")
	if tool not in ["get","set","invoke"] or not id is String or not types.has(id):
		return failure("Unknown tool or control ID")
	if args.size() != (2 if tool == "set" else 1) or (tool == "set" and not args.has("value")):
		return failure("Unexpected arguments")
	if types[id] == "human_only": return failure("Human-only control")
	var n = nodes.get(id)
	if n == null: return failure("Control unavailable")
	var before := view(id,true)
	if tool == "get": return success(before)
	if id == "Mode": return failure("Player mode can only be changed by the player")
	# During a primary settings modal, detached controls remain inert for
	# MCP as well as human input; native pending approvals are separately
	# guarded by the existing server. Do not block that approved action.
	if app.control_window.detached and app.settings_center.visible and n.get_window()==app.control_window:
		return failure("Primary settings are open; detached controls are suspended")
	if id in ["AITranscriptToggle","AITranscriptClose","ObservationAITranscript"] and app.ai_transcript_window._has_modal():
		return failure("Primary confirmation is open; transcript controls are suspended")
	if (id.begins_with("Observation") or id in ["WorkspaceToolsToggle","WorkspacePreset"]) and app.ai_transcript_window._has_modal():
		return failure("Primary confirmation is open; observation controls are suspended")
	if not before.enabled or not before.visible: return failure("Control hidden or disabled; navigate using inventory first")
	if tool == "invoke":
		if types[id] != "button": return failure("Use set for editable controls")
		if _would_enable_learning(id): return failure("Automatic learning assignments require a human")
		if id=="AIProfileSave" and (not app.ai_panel._managed_edit_id.is_empty() or not app._env_source_row(app.ai_panel.profile_id.text.strip_edges()).is_empty() or app.ai_panel.unlimited_local.button_pressed or app.has_remembered_unlimited(app.ai_panel.profile_id.text.strip_edges())):
			return failure("Unlimited self-hosted authorization and save require a human")
		if id=="AIProfileSave" and not _safe_endpoint(app.ai_panel.endpoint.text):
			return failure("For MCP profile edits use a credential-free canonical URL")
		# Only approved game widgets; never simulate keyboard/mouse, signal by name
		# from a client, or resolve a client-supplied NodePath/Callable.
		if dry: return success(null)
		n.pressed.emit()
		var outcome := {"dispatched":true,"state":state()}
		if id in ["AIProfileSave","AIAssign","AITrigger"]:
			outcome.game_feedback = app.ai_panel.profile_feedback.text if id == "AIProfileSave" else app.ai_panel.feedback.text
		elif id in ["Generate","Spawn","Save","Previous","Load","AutoLoad","AutoPrevious","ApplySelection","Undo","Redo"]:
			outcome.game_feedback = str(app.message).left(300)
		return success(outcome)
	var v = args.value
	match types[id]:
		"choice":
			if not integer(v) or v < 0 or v >= n.item_count: return failure("Invalid choice")
			var item_index:int=n.get_item_index(int(v)) if id=="Speed" else int(v)
			if item_index<0 or n.is_item_disabled(item_index): return failure("Invalid choice")
			if dry: return success(null)
			n.select(item_index)
			n.item_selected.emit(item_index)
		"integer":
			if not integer(v) or v < n.min_value or v > n.max_value: return failure("Value out of bounds")
			if dry: return success(null)
			n.value = int(v)
		"toggle":
			if not v is bool: return failure("Boolean required")
			if dry: return success(null)
			n.button_pressed = v
		"text":
			if not v is String or v.length() > n.max_length or "\n" in v or "\r" in v or "\t" in v: return failure("Invalid text")
			if id == "AIEndpoint" and not _safe_endpoint(v): return failure("Use a credential-free provider origin and /v1/chat/completions path")
			if id == "Seed" and (not v.is_valid_int() or v != str(v.to_int()) or v.to_int() < 0): return failure("Invalid seed")
			if dry: return success(null)
			n.text = v
			n.text_changed.emit(v)
		_: return failure("Use invoke for buttons")
	lookup()
	return success(view(id,false))

func map_action(a: Dictionary, dry: bool) -> Dictionary:
	var action = a.get("action","")
	if not action is String or action not in ["select","focus","edit","spawn","rectangle"] or not integer(a.get("x")) or not integer(a.get("y")):
		return failure("Invalid tile operation")
	if a.size() != (5 if action == "rectangle" else (4 if action == "spawn" else 3)) or (action == "spawn" and not a.get("species","") in app.SPECIES): return failure("Invalid tile arguments")
	var size: Vector2i = app.world.map_size()
	if a.x < 0 or a.y < 0 or a.x >= size.x or a.y >= size.y: return failure("Outside map")
	if app.tutorial_active: return failure("Exit practice before using map control")
	var p := Vector2i(int(a.x),int(a.y))
	match action:
		"rectangle":
			if app.mode != app.Mode.EDITOR or app.tool_select.selected != app.Tool.SELECT or not integer(a.get("x2")) or not integer(a.get("y2")):
				return failure("Choose the rectangle selection tool and specify x2 and y2")
			if a.x2<0 or a.y2<0 or a.x2>=size.x or a.y2>=size.y: return failure("Outside map")
			if dry: return success(null)
			app._pick(p)
			app._release(Vector2i(int(a.x2),int(a.y2)))
		"focus":
			if dry: return success(null)
			app._focus_detail(p)
		"select":
			if app.mode == app.Mode.EDITOR and app.tool_select.selected not in [app.Tool.INSPECT,app.Tool.SELECT]:
				return failure("Select Inspect or Select rectangle first; this command never paints.")
			if dry: return success(null)
			app._pick(p)
			app._release(p)
		"spawn":
			var reason: String = app._spawn_problem(p,true)
			if not reason.is_empty(): return failure(reason)
			if dry: return success(null)
			app._spawn_at(app.SPECIES.find(a.species),p,false)
		"edit":
			if app.mode != app.Mode.EDITOR or app.tool_select.selected < app.Tool.PAINT: return failure("Select Map Editor and an editing tool first")
			if dry: return success(null)
			app._apply(p,false)
	return success({"state":state(),"tile":[p.x,p.y],"terrain":app.world.terrain_code(p.x,p.y),"game_feedback":str(app.message).left(300)})

func diag(a: Dictionary) -> Dictionary:
	var kind = a.get("kind","")
	if not kind is String or kind not in ["events","resident","ai"] or a.size() != (2 if kind == "resident" else 1): return failure("Invalid diagnostic arguments")
	match kind:
		"events":
			var events = JSON.parse_string(app.world.last_events_json())
			return success(events.slice(-60) if events is Array else [])
		"ai":
			var status: Dictionary = app._read_ai_status()
			# Rust's *public* projection contains only typed outcomes and counters,
			# never model text, thoughts, credentials, prompts or URLs.
			return success({"profiles":status.get("profiles",[]),"agents":status.get("agents",[]).slice(0,100),"reports":status.get("reports",[]).slice(-60),"limited_attempts":status.get("limited_attempts",0),"attempt_limit":status.get("attempt_limit",100)})
		"resident":
			if not integer(a.get("resident_id")): return failure("Integer resident_id required")
			for person in app.ui_snapshot.get("residents",[]):
				if int(person.id) == int(a.resident_id):
					return success(person)
	return failure("Resident not found")
