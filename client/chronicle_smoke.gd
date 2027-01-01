extends RefCounted
## Exercises the actual game panel without requiring a live provider.
static func exercise(app: Control) -> String:
	var dock = app.get("chronicle_panel")
	if not is_instance_valid(dock):
		return "Missing civilization observer dock"
	app._set_mode(app.Mode.GOD)
	app._set_paused(true)
	dock.open_setup()
	dock.start.pressed.emit()
	app.timeline.stop()
	await app.get_tree().process_frame
	if app.mode != app.Mode.GOD or app.world.player_mode() != app.Mode.GOD or app.ui_snapshot.tribes.size() != 3:
		return "Civilization setup did not create three independently living tribes"
	if not dock.visible or not app.ui_snapshot.get("civilization") is Dictionary:
		return "New scenario does not project its live state"
	dock.show_tab("people")
	if dock.residents.item_count < 3 or dock.people_story.text.is_empty():
		return "Resident biography omitted"
	dock.show_tab("nations")
	if dock.nation_story.text.is_empty():
		return "Nation diplomacy and economy omitted"
	dock.show_tab("battle")
	if dock.battle_status.text.is_empty() or not dock.battle_story.visible:
		return "Battle observer omitted live status and native chronology"
	dock.show_tab("history")
	for i in range(12):
		if app.world.advance_ticks(20) != 20:
			return "Hands-off clock failed"
		app._refresh()
		await app.get_tree().process_frame
	if app.ui_snapshot.civilization.history.is_empty() or dock.story.text.is_empty():
		return "Autonomous outcomes missing from chronicle"
	dock.hide()
	if not app.world_atlas.visible:
		return "Closing chronicle blocks the actual map"
	print("GENESIS_CIVILIZATION_UI_OK")
	return ""
