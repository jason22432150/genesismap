extends RefCounted
## Uses actual Godot main-scene controls, no player file or provider access.
const UI = preload("res://editor_smoke.gd")

static func exercise(app: Control) -> String:
	var world: Object = app.world
	var panel: VBoxContainer = app.campaign_panel
	var ids: Array = app.ui_snapshot.tribes
	await UI._mode(app, 0)
	if world.begin_playable_demo() or world.set_combat_enabled(true) or world.queue_diplomacy(int(ids[0].id), int(ids[1].id), 1):
		return "Observer authorized a prohibited change"
	await UI._mode(app, 2)
	await UI._button(app, "PlayableDemo")
	if app.mode != 2 or not app.paused or world.map_size() != Vector2i(512, 512) or app.ui_snapshot.tribes.size() != 2:
		return "playable sandbox button did not load the 512² world"
	if not app.ui_snapshot.combat_enabled or not panel.relation_label.text.contains("Neutral"):
		return "sandbox initial rule or relation"
	await UI._button(app, "Pact")
	if not panel.relation_label.text.contains("Allied") or not app.message.contains("Diplomacy applied") or not panel.buttons[2].disabled:
		return "pact or diplomacy cooldown"
	if world.advance_ticks(60) != 60:
		return "could not progress cooldown"
	app._refresh()
	await UI._button(app, "Betray")
	if not panel.relation_label.text.contains("Hostile") or not app.message.contains("Diplomacy applied"):
		return "betrayal did not create hostility"
	var contact := false
	# Newborn guards require game time before native adult eligibility.
	for i in range(80):
		world.advance_ticks(4)
		app._refresh()
		if panel.activity_label.text.contains("had a skirmish") or panel.activity_label.text.contains("withdrew"):
			contact = true
			break
	if not contact:
		return "no abstract live NPC outcome in the hostile game"
	var ticks_left := maxi(0, int(panel._relation().cooldown_until) - int(app.ui_snapshot.tick))
	if ticks_left > 0:
		world.advance_ticks(ticks_left)
		app._refresh()
	if panel._relation().status != "hostile":
		return "unexpected automatic peace before manual peace fixture"
	await UI._button(app, "Peace")
	if not panel.relation_label.text.contains("Neutral") or not app.message.contains("Diplomacy applied"):
		return "peace did not restore neutral"
	await UI._button(app, "CombatRule")
	if app.ui_snapshot.combat_enabled or panel.game_rules.button_pressed:
		return "combat toggle did not apply native state"
	var candidate: Dictionary = {}
	for person: Dictionary in app.ui_snapshot.residents:
		if person.get("tribe_id") != null and person.get("combat_duty") == "civilian":
			candidate = person
			break
	if candidate.is_empty():
		return "no eligible resident for guard duty"
	app.follow_id = int(candidate.id)
	app._refresh()
	await UI._button(app, "GuardDuty")
	if not app.guard_button.button_pressed or not app.resident_details.text.contains("Duty: guard"):
		return "guard order did not update NPC status"
	await UI._button(app, "Save")
	var manual: String = world.snapshot_json()
	var archive: String = app._auto_path()
	app.auto_interval_ticks = 1
	app.auto_min_ms = 0
	app._reset_autosave_clock()
	await UI._button(app, "Step")
	if not FileAccess.file_exists(archive) or world.snapshot_json() == manual:
		return "autosave write did not follow native progression"
	var first_auto: String = world.snapshot_json()
	await UI._button(app, "Step")
	var second_auto: String = world.snapshot_json()
	if first_auto == second_auto:
		return "automatic generation did not advance"
	await UI._button(app, "AutoPrevious")
	if world.snapshot_json() != first_auto:
		return "previous autosave did not reopen"
	await UI._button(app, "AutoLoad")
	if world.snapshot_json() != second_auto:
		return "current autosave did not reopen"
	await UI._button(app, "Load")
	if world.snapshot_json() != manual:
		return "autosave altered independent manual save"
	print("GENESIS_PLAYABLE_UI_OK")
	return ""
