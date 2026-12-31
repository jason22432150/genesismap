extends RefCounted
## Local-only input smoke. No credentials and no provider HTTP request.
const UI = preload("res://editor_smoke.gd")

static func exercise(app: Control) -> String:
	var world: Object = app.world
	var panel: VBoxContainer = app.ai_panel
	await UI._mode(app, 0)
	var tribe: int = int(app.ui_snapshot.tribes[0].id)
	if panel.config_toggle.visible or world.configure_ai_agent(0, tribe, "local", 30, 3).is_empty():
		return "observer can configure AI"
	if world.trigger_ai_agent(0, tribe).is_empty():
		return "observer can trigger AI"
	await UI._mode(app, 2)
	await UI._button(app, "AIToggle")
	if not panel.settings_box.visible or not panel.credential.secret or panel._profile() != "local":
		return "God controls, secret field, or default offline provider"
	var unchanged: String = world.snapshot_json()
	await UI._button(app, "AIWorkspaceAssignment")
	await UI._button(app, "AIAssign")
	if not panel.feedback.text.contains("assignment saved") or world.snapshot_json() != unchanged:
		return "assigning local tribe AI touched the game save or failed"
	await UI._button(app, "AIWorkspaceAssignment")
	await UI._button(app, "AITrigger")
	if not panel.feedback.text.contains("Decision requested"):
		return "local tribe trigger failed"
	await UI._button(app, "Step")
	var state: Dictionary = JSON.parse_string(world.ai_status_json())
	if not state.profiles.is_empty() or state.reports.is_empty():
		return "local decision did not publish, or profile created"
	var done := false
	for report: Dictionary in state.reports:
		if report.agent.kind == "tribe" and int(report.agent.id) == tribe and report.outcome == "local_rules":
			done = true
	if not done or not panel.status.text.contains("Offline rules"):
		return "public local decision status absent"
	panel.actor_type.select(1)
	panel.actor_type.item_selected.emit(1)
	await UI._button(app, "AIWorkspaceAssignment")
	await UI._button(app, "AIAssign")
	if not panel.feedback.text.contains("assignment saved"):
		return "failed to configure important resident"
	await UI._button(app, "AIWorkspaceAssignment")
	await UI._button(app, "AITrigger")
	await UI._button(app, "Step")
	state = JSON.parse_string(world.ai_status_json())
	done = false
	for report: Dictionary in state.reports:
		if report.agent.kind == "resident" and report.outcome == "local_rules":
			done = true
	if not done:
		return "resident local decision report missing"
	await UI._button(app, "AIWorkspaceConnection")
	panel.credential.text = "discarded-form-test"
	await UI._mode(app, 0)
	if panel.settings_box.visible or not panel.credential.text.is_empty() or not panel.status.text.contains("Offline rules"):
		return "observer controls or credential were not cleared"
	if panel.status.text.contains("discarded-form-test") or world.snapshot_json().contains("discarded-form-test"):
		return "discarded input leaked into status or snapshot"
	print("GENESIS_AI_UI_OK")
	return ""
