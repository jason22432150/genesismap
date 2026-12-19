extends RefCounted
## Exercises the main scene via actual Viewport input events, without touching player saves.
const AtlasView = preload("res://atlas_view.gd")

static func _screen(app: Control, p: Vector2i) -> Vector2:
	if app.full_map:
		return app.overview.get_global_transform_with_canvas() * app.overview.tile_center(p)
	if not app.tutorial_active:
		return app.world_atlas.get_global_transform_with_canvas() * app.world_atlas.screen_at(p)
	var local: Vector2i = p - app.region
	var tile: PackedInt32Array = app.world.tile_info(p.x, p.y)
	var v := Vector3(local.x, AtlasView.top(tile[1]), local.y)
	return app.atlas.get_global_rect().position + app.atlas.from_frame(app.atlas.camera.unproject_position(v))

static func _mouse(app: Control, position: Vector2, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = pressed
	event.position = position
	app.get_tree().root.push_input(event, true)

static func _click(app: Control, tile: Vector2i) -> void:
	var p := _screen(app, tile)
	_mouse(app, p, true)
	_mouse(app, p, false)

static func _drag(app: Control, a: Vector2i, b: Vector2i) -> void:
	var first := _screen(app, a)
	var last := _screen(app, b)
	_mouse(app, first, true)
	var event := InputEventMouseMotion.new()
	event.position = last
	event.relative = last - first
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	app.get_tree().root.push_input(event, true)
	_mouse(app, last, false)

static func _open_for(app: Control, id: String) -> void:
	var section := ""
	var tab := ""
	match id:
		"Generate", "SurvivalDemo", "EcologyDemo", "TribalDemo", "PlayableDemo", "ActivateEcology":
			section = "more"
			tab = "MoreWorld"
		"Save", "Load", "Previous", "AutoLoad", "AutoPrevious", "AutosaveEnabled":
			section = "more"
			tab = "MoreSave"
		"BeginnerTutorial":
			section = "more"
			tab = "MoreHelp"
		"Rotate", "Grid", "Undo", "Redo", "ApplySelection", "ClearSelection":
			section = "map"
		"Spawn", "GuardDuty", "Follow":
			section = "residents"
		"Language":
			section = "settings"
		"Pact", "DeclareWar", "Betray", "Peace", "CombatRule":
			section = "tribes"
			tab = "TribeDiplomacy"
		"FoundTribe", "LocateTribe", "SendTribeOrder":
			section = "build" if app.tribes_panel.build_panel and id == "SendTribeOrder" else "tribes"
			tab = "TribeEconomy" if section == "tribes" else ""
		_:
			if id.begins_with("AI"):
				section = "more"
				tab = "MoreAI"
	if not section.is_empty() and app.active_section != section:
		await _press_visible(app, "Settings" if section == "settings" else "Tab" + section.capitalize())
	if not tab.is_empty():
		await _press_visible(app, tab)

static func _button(app: Control, id: String) -> void:
	await _open_for(app, id)
	await _press_visible(app, id)
	# Legacy placement fixtures explicitly choose the retained 2D workspace.
	if id in ["Generate", "Load", "Previous", "AutoLoad", "AutoPrevious"] and not app.full_map and not app.tutorial_active:
		await _press_visible(app, "FullMap")

static func _press_visible(app: Control, id: String) -> void:
	var control := app.find_child(id, true, false) as Control
	if control == null or not control.is_visible_in_tree():
		return
	await app.get_tree().process_frame
	var ancestor := control.get_parent()
	while ancestor != null:
		if ancestor is ScrollContainer:
			ancestor.ensure_control_visible(control)
		ancestor = ancestor.get_parent()
	await app.get_tree().process_frame
	await app.get_tree().process_frame
	var p := control.get_global_rect().get_center()
	_mouse(app, p, true)
	_mouse(app, p, false)
	await app.get_tree().process_frame

static func _choose(app: Control, index: int) -> void:
	app.tool_select.select(index)
	app.tool_select.item_selected.emit(index)

static func _see(app: Control, p: Vector2i, field: int) -> int:
	return app.world.tile_info(p.x, p.y)[field]

static func _mode(app: Control, index: int) -> void:
	app.mode_select.select(index)
	app.mode_select.item_selected.emit(index)
	await app.get_tree().process_frame

static func exercise(app: Control) -> String:
	# The native bridge rejects observer mutations, independently of the UI.
	if app.mode != 0 or app.world.edit_brush(0, 0, 0, 0, 2, 0).ok or app.world.queue_resident(0):
		return "observer authorizes a mutation"
	await _mode(app, 1)
	var world: Object = app.world
	# Last chunk covers a clipped edge. Use the actual Generate button and an
	# explicit flat training area so ray picking is stable on all platforms.
	app.seed_input.text = "42"
	app.width_input.value = 34
	app.height_input.value = 33
	var ecology_default: bool = app.new_ecology_toggle.button_pressed
	app.new_ecology_toggle.set_pressed_no_signal(false)
	await _button(app, "Generate")
	app.new_ecology_toggle.set_pressed_no_signal(ecology_default)
	if world.map_size() != Vector2i(34, 33):
		return "Generate button did not apply dimensions: %s %s" % [world.map_size(), app.message]
	if not app.full_map:
		return "generated map did not open to full overview"
	app._focus_detail(Vector2i(8, 8))
	await app.get_tree().process_frame
	if not world.edit_rect(0, 0, 33, 32, 1, 3, 0).ok or not world.edit_rect(0, 0, 33, 32, 0, 0, 0).ok:
		return "setup"
	app._refresh()
	var before: String = world.snapshot_json()
	for i in range(4):
		await _button(app, "Rotate")
	app.world_atlas.zoom_by(-2.0)
	await _button(app, "Grid")
	if app.world_atlas.show_grid or app.world_atlas.turn != 0 or world.snapshot_json() != before:
		return "camera or grid changed world"
	app._pan(Vector2i.ONE * 4)
	if app.world_atlas.center.distance_to(Vector2(33, 32)) > 1.0:
		return "whole-map camera did not reach the clipped edge"
	app._focus_detail(Vector2i(8, 8))
	await _button(app, "Save")
	var p := Vector2i(4, 4)
	var neighbor := Vector2i(5, 4)
	var far := Vector2i(6, 4)
	_choose(app, 2) # terrain brush
	app.terrain_select.select(2)
	app.radius_input.value = 1
	_click(app, p)
	if app.selected != p or _see(app, p, 0) != 2 or _see(app, neighbor, 0) != 2 or _see(app, far, 0) != 0:
		return "pointer brush coverage"
	await _button(app, "Undo")
	if world.snapshot_json() != before:
		return "undo button did not restore the world"
	await _button(app, "Redo")
	if _see(app, neighbor, 0) != 2:
		return "redo button"
	_choose(app, 1) # reverse drag verifies normalized corners
	_drag(app, Vector2i(11, 9), Vector2i(8, 7))
	if app.selection != Rect2i(8, 7, 4, 3):
		return "rectangle pointer selection"
	_choose(app, 3) # fill only the bounded selection
	app.terrain_select.select(5)
	_click(app, Vector2i(8, 7))
	if _see(app, Vector2i(11, 9), 0) != 5 or _see(app, Vector2i(12, 9), 0) != 0:
		return "bounded connected fill"
	_choose(app, 8) # deposit selected rectangle
	app.resource_select.select(3)
	app.amount_input.value = 215
	app.density_input.value = 0
	await _button(app, "ApplySelection")
	var dry: PackedInt32Array = world.tile_info(10, 8)
	app.density_input.value = 100
	await _button(app, "ApplySelection")
	if dry[3] == 215 or _see(app, Vector2i(10, 8), 2) != 3 or _see(app, Vector2i(10, 8), 3) != 215:
		return "deposit density, type or quantity"
	_choose(app, 6) # absolute height
	app.radius_input.value = 0
	app.elevation_input.value = 8
	_click(app, p)
	if _see(app, p, 1) != 8:
		return "absolute height"
	_choose(app, 4)
	_click(app, p)
	if _see(app, p, 1) != 9:
		return "raise"
	_choose(app, 5)
	_click(app, p)
	if _see(app, p, 1) != 8:
		return "lower"
	_choose(app, 7)
	_click(app, p)
	if _see(app, p, 1) >= 8 or app.ui_snapshot.tick != "0":
		return "smooth or editor unexpectedly advanced simulation"
	await _button(app, "Language")
	if app.chinese or app.tool_select.selected != 7 or app.selection != Rect2i(8, 7, 4, 3):
		return "English language button did not preserve tool state"
	var after: String = world.snapshot_json()
	await _button(app, "Save")
	app.world = ClassDB.instantiate("GenesisWorld")
	await _button(app, "Load")
	if app.world.snapshot_json() != after:
		return "saved editor world did not reopen on fresh instance"
	await _button(app, "Previous")
	if app.world.snapshot_json() != before:
		return "previous archive"
	if app.world.queue_resident(2) or app.world.advance_ticks(1) != 0:
		return "editor authorizes spawn or advancement"
	return ""

static func survival(app: Control) -> String:
	await _mode(app, 2)
	var p := Vector2i(4, 4)
	_click(app, p)
	await _button(app, "Spawn")
	if app.ui_snapshot.tick != "1" or app.ui_snapshot.residents.size() != 1:
		return "God mode did not process actual spawn click"
	if app.follow_id == 0 or not app.resident_details.text.contains("Hunger"):
		return "resident follow or translated needs readout"
	await _mode(app, 1)
	await _button(app, "SurvivalDemo")
	if app.mode != app.Mode.EDITOR or not app.paused or app.ui_snapshot.residents.size() < 4:
		return "sample scenario did not open paused in the selected Editor"
	await _mode(app, app.Mode.OBSERVER)
	if app.mode != app.Mode.OBSERVER:
		return "explicit survival playback mode switch failed"
	var initial := int(app.ui_snapshot.tick)
	var first: Dictionary = app.ui_snapshot.residents[0]
	app.resident_select.select(1)
	app.resident_select.item_selected.emit(1)
	if int(first.id) != app.follow_id:
		return "observer could not follow resident"
	await _button(app, "Step")
	if int(app.ui_snapshot.tick) != initial + 1:
		return "single-step button did not advance exactly one tick"
	app.speed_select.select(3)
	app.speed_select.item_selected.emit(3)
	await _button(app, "RunPause")
	for i in range(5):
		if int(app.ui_snapshot.tick) >= initial + 9:
			break
		await app.get_tree().create_timer(0.12).timeout
	if app.paused or int(app.ui_snapshot.tick) < initial + 9:
		return "8× run button did not drive native ticks"
	await _button(app, "RunPause")
	var stopped := int(app.ui_snapshot.tick)
	await app.get_tree().create_timer(0.18).timeout
	if not app.paused or int(app.ui_snapshot.tick) != stopped:
		return "pause did not hold world tick"
	if app.world_atlas.focused_id != app.follow_id or not app.resident_details.text.contains("Health"):
		return "inspector lost the tracked resident"
	for person: Dictionary in app.ui_snapshot.residents:
		if int(person.id) == app.follow_id:
			var live := Vector2i(int(person.x), int(person.y))
			if app.selected == live and app.world_atlas.resident_layer.detailed_count > 0 and person.age_ticks > first.age_ticks:
				return ""
	return "live resident view did not match the advancing Rust core"
