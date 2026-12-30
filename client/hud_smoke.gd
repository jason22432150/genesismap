extends RefCounted
## Real main-scene pointer/key interactions. No real save or provider is touched.
const InputProbe = preload("res://continuous_atlas_smoke.gd")
const CATEGORIES := [
	["TabObserve", "observe"], ["TabMap", "map"], ["TabResidents", "residents"],
	["TabBuild", "build"], ["TabTribes", "tribes"], ["TabMore", "more"],
	["Settings", "settings"],
]
const OBJECT_TILE := Vector2i(41, 21)
const INVALID := Vector2i(-1, -1)

static func run(app: Control) -> String:
	if app.tutorial_preferences_override.is_empty() or app.tutorial_active:
		return "HUD fixture requires a scratch tutorial preference and no active practice"
	var previous := {
		"world": app.world, "mode": app.mode, "paused": app.paused,
		"size": app.get_tree().root.size, "section": app.active_section, "full": app.full_map,
		"selected": app.selected, "follow": app.follow_id, "region": app.region,
		"message": app.message, "large": app.hud_large_text, "more": app.active_more,
	}
	app._set_paused(true)
	app.world = ClassDB.instantiate("GenesisWorld")
	var error := "HUD fixture could not instantiate its separate native world"
	if app.world != null:
		error = await _verify(app)
	if app.tutorial_active:
		app._leave_tutorial()
	app.tutorial_panel.hide()
	app.world = previous.world
	app.get_tree().root.size = previous.size
	app._set_mode(previous.mode)
	app._after_world_change()
	app.full_map = previous.full
	app.selected = previous.selected
	app.follow_id = previous.follow
	app.region = previous.region
	app.message = previous.message
	app._show_hud_section(previous.section)
	app._show_more_tab(previous.more)
	app._set_hud_text_size(previous.large)
	app._sync_map_presentation()
	app._refresh()
	app._set_paused(previous.paused)
	await _settle(app)
	if error.is_empty():
		print("GENESIS_CLEAR_HUD_UI_OK")
	return error

static func _settle(app: Control) -> void:
	await app.get_tree().process_frame
	await app.get_tree().process_frame
	await app.get_tree().process_frame

static func _visible(app: Control, id: String) -> bool:
	var node := app.find_child(id, true, false) as CanvasItem
	return node != null and node.is_visible_in_tree()

static func _canvas_rect(control: Control) -> Rect2:
	var cast := control.get_global_transform_with_canvas()
	var from: Vector2 = cast * Vector2.ZERO
	return Rect2(from, cast * control.size - from)

static func _press(app: Control, id: String) -> bool:
	var node := app.find_child(id, true, false) as Control
	# The settings workspace is modal for human input. Explicitly return
	# to the game before a fixture tries to click a game control behind it.
	if is_instance_valid(app.settings_center) and app.settings_center.visible and node != null and not app.settings_center.is_ancestor_of(node):
		await _press(app, "SettingsCenterClose")
		node = app.find_child(id,true,false) as Control
	if node == null or not node.is_visible_in_tree():
		return false
	if node is BaseButton and node.disabled:
		return false
	await _settle(app)
	var parent := node.get_parent()
	while parent != null:
		if parent is ScrollContainer:
			var pane := parent as ScrollContainer
			# Scrollbar rails are not clickable content. Scroll both axes
			# until an actual control point lies inside the available clip.
			var area := _canvas_rect(pane)
			var horizontal := pane.get_h_scroll_bar()
			var vertical := pane.get_v_scroll_bar()
			if horizontal.visible:
				area.size.y -= _canvas_rect(horizontal).size.y
			if vertical.visible:
				area.size.x -= _canvas_rect(vertical).size.x
			var target := _canvas_rect(node).get_center()
			var delta := target-area.get_center()
			var scale := pane.get_global_transform_with_canvas().get_scale().abs()
			if not area.grow(-2.0).has_point(target):
				if target.x < area.position.x+2 or target.x > area.end.x-2:
					pane.scroll_horizontal += roundi(delta.x/maxf(scale.x,0.01))
				if target.y < area.position.y+2 or target.y > area.end.y-2:
					pane.scroll_vertical += roundi(delta.y/maxf(scale.y,0.01))
				await _settle(app)
		parent = parent.get_parent()
	var point := _canvas_rect(node).get_center()
	if not app.get_viewport().get_visible_rect().has_point(point):
		return false
	InputProbe._click(app, point)
	await _settle(app)
	# Existing fixtures deliberately exercise successful destructive actions.
	# Follow the new actual explicit confirmation, not a synthetic signal.
	if is_instance_valid(app.settings_center) and app.settings_center.visible and app.settings_center.confirm_box.visible and id not in ["SettingsConfirmAction","SettingsCancelAction"]:
		return await _press(app,"SettingsConfirmAction")
	return true

static func _exclusive(app: Control, selected: String) -> bool:
	if app.active_section != selected:
		return false
	for item in CATEGORIES:
		var key: String = item[1]
		if not app.hud_sections.has(key):
			return false
		var panel: Control = app.hud_sections[key]
		if panel == null or panel.is_visible_in_tree() != (key == selected):
			return false
	return true

static func _layout(app: Control, dimensions: Vector2i) -> String:
	app.get_tree().root.size = dimensions
	await _settle(app)
	if app.hud_navigation == null or not app.hud_navigation.is_visible_in_tree():
		return "HUD categories became unreachable at %s" % str(dimensions)
	var screen := app.get_viewport().get_visible_rect()
	for control in [app.mode_select, app.run_button, app.step_button, app.speed_select, app.detail_map_button]:
		if not control.is_visible_in_tree() or not screen.grow(1.0).encloses(_canvas_rect(control)):
			return "a fixed control is clipped or hidden at %s" % str(dimensions)
	var fit: Rect2 = app.overview.fit_rect()
	if not app.overview.is_visible_in_tree() or not fit.has_area():
		return "map lost its overview fit at %s" % str(dimensions)
	for item in CATEGORIES:
		var id: String = item[0]
		var key: String = item[1]
		if not await _press(app, id) or not _exclusive(app, key):
			return "actual category %s did not open exactly one drawer at %s" % [key, str(dimensions)]
		if key != "more" and app.ai_panel.is_visible_in_tree():
			return "advanced AI settings leaked into category %s" % key
	return ""

static func _keyboard_character(app: Control, value: int, code: Key) -> void:
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = code
	event.unicode = value
	app.get_viewport().push_input(event, true)
	var release: InputEventKey = event.duplicate()
	release.pressed = false
	app.get_viewport().push_input(release, true)

static func _read_card(app: Control, world: Object) -> String:
	if app.selection_card.is_visible_in_tree():
		return "selection card appeared with nothing selected"
	var control: Control = app.overview
	var original_fit: Rect2 = control.fit_rect()
	var p: Vector2 = control.get_global_transform_with_canvas() * control.tile_center(OBJECT_TILE)
	InputProbe._click(app, p)
	await _settle(app)
	if app.selected != OBJECT_TILE or not app.selection_card.is_visible_in_tree():
		return "real tile click did not open its contextual card"
	if not _visible(app, "SelectionCardDetails") or not _visible(app, "FocusObject"):
		return "context card lost details or object focus"
	var snapshot: String = world.snapshot_json()
	var map_rect: Rect2 = app.overview.fit_rect()
	if map_rect != original_fit:
		return "showing a selection moved the 2D terrain under the cursor"
	var card_rect := _canvas_rect(app.selection_card)
	if (app.overview.get_global_transform_with_canvas() * (map_rect.end - Vector2.ONE)).x >= card_rect.position.x:
		return "right card covers part of the fitted overview"
	if not await _press(app, "FocusObject") or app.full_map or not app.world_atlas.is_visible_in_tree():
		return "native object focus was lost in the new card"
	var atlas: Control = app.world_atlas
	var details := app.find_child("SelectionCardDetails", true, false) as Control
	var probe := _canvas_rect(details).get_center()
	var center: Vector2 = atlas.center
	InputProbe._click(app, probe)
	await _settle(app)
	if app.selected != OBJECT_TILE or not app.selection_card.is_visible_in_tree() or atlas.center != center:
		return "clicking a detail inside the card fell through to the 3D map"
	if not await _press(app, "CloseSelectionCard") or app.selection_card.is_visible_in_tree():
		return "close button did not return to unobstructed map"
	if app.selected != INVALID or app.follow_id != 0 or app.full_map or world.snapshot_json() != snapshot:
		return "context dismissal repicked a tile or touched simulation"
	if not await _press(app, "FullMap") or not app.full_map or world.snapshot_json() != snapshot:
		return "map navigation after using the context card changed the world"
	return ""

static func _verify(app: Control) -> String:
	var world: Object = app.world
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_world_sized(617, 112, 56) or not world.edit_brush(OBJECT_TILE.x, OBJECT_TILE.y, 0, 4, 1, 38).ok:
		return "HUD fixture native terrain/object setup failed"
	app._after_world_change()
	app._set_mode(app.Mode.OBSERVER)

	app._show_hud_section("")
	if not await _press(app, "FullMap"):
		return "could not opt in to the explicit 2D HUD fixture"
	for dimensions in [Vector2i(1366, 768), Vector2i(1920, 1080)]:
		var issue := await _layout(app, dimensions)
		if not issue.is_empty():
			return issue
	if not _visible(app, "HudLargeText") or not await _press(app,"SettingsGeneral") or not _visible(app, "Language") or not await _press(app,"SettingsDisplay"):
		return "settings workspace lost text-size or language control"
	var original_size: bool = app.hud_large_text
	var font_size: int = app.run_button.get_theme_font_size("font_size")
	if not await _press(app, "HudLargeText") or app.hud_large_text == original_size or app.run_button.get_theme_font_size("font_size") == font_size:
		return "clicking the text-size preference did not resize real controls"
	var preference := ConfigFile.new()
	if preference.load(app.hud_preferences_override) != OK or bool(preference.get_value("interface", "large_text", original_size)) != app.hud_large_text:
		return "text-size preference was not written to its independent config"
	if not await _press(app, "HudLargeText"):
		return "text size could not be restored through Settings"
	if not await _press(app, "TabObserve") or not _exclusive(app, "observe"):
		return "could not return from settings to observe"
	if app.run_button.disabled or app.step_button.disabled or app.speed_select.disabled:
		return "observer cannot start, step, or change speed"
	var tick := int(app.ui_snapshot.tick)
	if not await _press(app, "Step") or int(app.ui_snapshot.tick) != tick + 1:
		return "real fixed-header Step did not advance exactly one tick"
	app._set_mode(app.Mode.EDITOR)
	if not app.run_button.disabled or not app.step_button.disabled or not app.speed_select.disabled:
		return "editor mode no longer pauses time controls"
	if not await _press(app, "TabMore") or not await _press(app, "MoreWorld"):
		return "new-world controls could not be reached through More"
	var field := app.find_child("Seed", true, false) as LineEdit
	if field == null or not field.editable or not await _press(app, "Seed"):
		return "existing seed field was not editable through its new section"
	if not field.has_focus():
		return "new world seed did not accept real user focus"
	field.select_all()
	_keyboard_character(app, 55, KEY_7)
	if field.text != "7":
		return "new world seed did not accept ordinary input after HUD move"
	if not await _press(app, "MoreSave") or not _visible(app, "Save") or _visible(app, "Seed"):
		return "world/save advanced panes are not exclusive"

	app._set_mode(app.Mode.OBSERVER)
	if not await _press(app, "MoreAI") or not _visible(app, "AIReports") or _visible(app, "AIEndpoint"):
		return "observer did not get read-only local reports or saw provider settings"
	app._set_mode(app.Mode.GOD)
	if not app.time_panel.is_visible_in_tree() or app.run_button.disabled or app.step_button.disabled:
		return "God mode lost its valid time controls"
	if not await _press(app, "AIToggle") or not _visible(app, "AIEndpoint") or not _visible(app, "AICredential"):
		return "God-only online provider controls were not reachable from More/AI"
	if not app.ai_panel.credential.secret or not app.ai_panel.credential.text.is_empty():
		return "credential control no longer hides or isolates key input"
	if not await _press(app, "TabTribes") or app.ai_panel.is_visible_in_tree():
		return "provider controls remain visible after changing categories"
	app._set_mode(app.Mode.OBSERVER)
	if not await _press(app, "TabObserve"):
		return "could not return to observer to inspect the map"
	var problem := await _read_card(app, world)
	if not problem.is_empty():
		return problem

	if not await _press(app, "TabMore") or not await _press(app, "MoreHelp") or not await _press(app, "BeginnerTutorial"):
		return "beginner tutorial is not accessible from advanced help"
	var section: String = app.active_section
	var live_snapshot: String = world.snapshot_json()
	if not await _press(app, "TutorialStart") or not app.tutorial_active or app.hud_navigation.is_visible_in_tree():
		return "practice did not isolate its old layout from the normal navigation"
	if not await _press(app, "TutorialSkip") or app.tutorial_active or app.world != world:
		return "returning from practice did not restore the original native world"
	if world.snapshot_json() != live_snapshot or not _exclusive(app, section) or not app.mode_select.is_visible_in_tree():
		return "practice round trip lost the original category, controls or world"
	return ""
