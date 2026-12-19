extends RefCounted
## P04 checks real mouse-routed scene controls as well as native authorization.
const UI = preload("res://editor_smoke.gd")

static func exercise(app: Control) -> String:
	var panel: VBoxContainer = app.tribes_panel
	var world: Object = app.world
	if world.queue_tribe(0, 20, 4, 4) or world.begin_tribal_demo():
		return "observer accepted a tribe mutation"
	await UI._mode(app, 1)
	if world.queue_tribe(0, 20, 4, 4):
		return "map editor accepted a tribe mutation"
	app.seed_input.text = "42"
	app.width_input.value = 32
	app.height_input.value = 32
	var ecology_default: bool = app.new_ecology_toggle.button_pressed
	app.new_ecology_toggle.set_pressed_no_signal(false)
	await UI._button(app, "Generate")
	app.new_ecology_toggle.set_pressed_no_signal(ecology_default)
	app._focus_detail(Vector2i(8, 8))
	await app.get_tree().process_frame
	if not world.edit_rect(0, 0, 31, 31, 0, 0, 0).ok or not world.edit_rect(0, 0, 31, 31, 1, 2, 0).ok:
		return "tribe world setup"
	app._refresh()
	await UI._mode(app, 2)
	if int(panel.form_count.value) != 20:
		return "default tribe size"
	panel.form_count.value = 8
	UI._click(app, Vector2i(4, 4))
	await UI._button(app, "FoundTribe")
	var tribes: Array = app.ui_snapshot.tribes
	if tribes.size() != 1 or int(tribes[0].members) != 8 or int(tribes[0].x) != 4 or int(tribes[0].y) != 4:
		return "custom-sized camp was not founded through the UI"
	panel.form_species.select(1)
	panel.form_count.value = 5
	UI._click(app, Vector2i(12, 10))
	await UI._button(app, "FoundTribe")
	tribes = app.ui_snapshot.tribes
	if tribes.size() != 2 or int(tribes[1].members) != 5 or tribes[1].species != "elf" or app.world_atlas.object_layer.render_diagnostics().get("sites", 0) != 2:
		return "second camp, species or live camp markers"
	await UI._button(app, "LocateTribe")
	if app.selected != Vector2i(12, 10):
		return "locating selected tribe did not center its camp"
	await UI._button(app, "TribalDemo")
	tribes = app.ui_snapshot.tribes
	if app.mode != 0 or not app.paused or tribes.size() != 2 or not panel.view.text.contains("Members 20"):
		return "two-tribe UI demo failed to reopen paused in Observer"
	await UI._mode(app, 2)
	UI._click(app, Vector2i(int(tribes[0].x) - 1, int(tribes[0].y)))
	panel.harvest_resource.select(1)
	panel.harvest_count.value = 1
	await UI._button(app, "SendTribeOrder")
	if int(app.ui_snapshot.tribes[0].economy.stock.wood) < 1 or not panel.view.text.contains("Wood"):
		return "tribe harvest order did not update native stock and inspector"
	await UI._mode(app, 0)
	var nations := 0
	for i in range(9):
		if world.advance_ticks(20) != 20:
			return "tribal observation advance"
		app._refresh()
		nations = 0
		for tribe: Dictionary in app.ui_snapshot.tribes:
			if tribe.economy.nation != null:
				nations += 1
		if nations == 2:
			break
	if nations != 2 or not panel.view.text.contains("Territory 9 tiles"):
		return "autonomous nation progression or territory display"
	await UI._mode(app, 2)
	panel.action.select(5)
	panel.action.item_selected.emit(5)
	panel.policy.select(1)
	await UI._button(app, "SendTribeOrder")
	if app.ui_snapshot.tribes[0].economy.nation.policy != "craft" or not panel.view.text.contains("Craft"):
		return "policy order did not update the nation and UI"
	print("GENESIS_TRIBE_UI_OK")
	return ""
