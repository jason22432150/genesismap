extends RefCounted
## Exercise the actual main scene and native settlement planner, using a disposable save slot.
const UI = preload("res://editor_smoke.gd")
const HUD = preload("res://hud_smoke.gd")
const Models = preload("res://object_meshes.gd")


static func exercise(app: Control) -> String:
	if app.archive_override.is_empty():
		return "residential smoke requires a disposable archive path"
	var original_world: Object = app.world
	var original_size := app.get_tree().root.size
	var restore := {
		"mode": app.mode, "section": app.active_section, "title": app.world_title_code,
		"archive": app.archive_override, "auto_enabled": app.auto_enabled,
		"auto_interval": app.auto_interval_ticks, "auto_ms": app.auto_min_ms,
		"building": app.tribes_panel.building.selected, "more": app.active_more, "tribe_tab": app.active_tribe,
		"full_map": app.full_map, "selected": app.selected, "selection": app.selection,
		"follow": app.follow_id, "center": app.world_atlas.center, "zoom": app.world_atlas.zoom,
		"paused": app.paused,
	}
	app._set_paused(true)
	app.archive_override += ".residential"
	app.auto_enabled = true
	app.auto_interval_ticks = 1
	app.auto_min_ms = 0
	app.world = ClassDB.instantiate("GenesisWorld")
	app.get_tree().root.size = Vector2i(1366, 768)
	app._after_world_change()
	var failure := await _verify(app)
	for path: String in [app._save_path(), app._auto_path()]:
		for suffix: String in ["", "-wal", "-shm", "-journal"]:
			if FileAccess.file_exists(path + suffix):
				DirAccess.remove_absolute(path + suffix)
	app.world = original_world
	app.get_tree().root.size = original_size
	app.archive_override = restore.archive
	app.auto_enabled = restore.auto_enabled
	app.auto_interval_ticks = restore.auto_interval
	app.auto_min_ms = restore.auto_ms
	app._set_mode(restore.mode)
	app._after_world_change()
	app.world_title_code = restore.title
	app.full_map = restore.full_map
	app.selected = restore.selected
	app.selection = restore.selection
	app.follow_id = restore.follow
	app.world_atlas.center = restore.center
	app.world_atlas.zoom = restore.zoom
	app.tribes_panel.building.select(restore.building)
	app._show_more_tab(restore.more)
	app._show_tribe_tab(restore.tribe_tab)
	app._show_hud_section(restore.section)
	app._sync_map_presentation()
	app._sync_autosave_note()
	app._refresh()
	app._set_paused(restore.paused)
	await app.get_tree().process_frame
	if failure.is_empty():
		print("GENESIS_RESIDENTIAL_EXPANSION_UI_OK")
	return failure


static func _houses(app: Control) -> Array[Rect2i]:
	var result: Array[Rect2i] = []
	for row: Dictionary in app.buildings:
		if row.kind == "residence":
			result.append(row.rect)
	return result


static func _verify(app: Control) -> String:
	var world: Object = app.world
	if world == null:
		return "residential fixture could not instantiate a native world"
	var detail := Models.mesh_for("residence")
	var broad := Models.coarse_mesh_for("residence")
	if detail == null or broad == null or detail == Models.mesh_for("settlement") or detail == broad:
		return "residence must have its own near/far model"
	var coarse_vertices: PackedVector3Array = broad.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var bounds := detail.get_aabb()
	if coarse_vertices.size() > 180 or bounds.position.y != 0.0 or bounds.size.y <= 0.4:
		return "cottage geometry exceeds distant budget or does not touch the ground"

	await UI._mode(app, 0)
	if app.active_section != "more":
		await HUD._press(app, "TabMore")
	await HUD._press(app, "MoreWorld")
	var demo := app.find_child("ResidentialDemo", true, false) as Button
	if demo == null or not demo.is_visible_in_tree() or not demo.disabled or world.begin_residential_demo():
		return "Observer unexpectedly may replace the native world"
	await UI._mode(app, 1)
	if app.active_section != "more":
		await HUD._press(app, "TabMore")
	await HUD._press(app, "MoreWorld")
	await HUD._press(app, "ResidentialDemo")
	if app.world_title_code != "residential" or app.mode != app.Mode.EDITOR or not app.paused or app.full_map:
		return "housing demo did not preserve the selected paused Editor"
	await UI._mode(app, app.Mode.OBSERVER)
	if app.mode != app.Mode.OBSERVER:
		return "explicit housing playback mode switch failed"
	if app.ui_snapshot.tribes.size() != 1 or not app.buildings.is_empty() or not world.ecology_enabled():
		return "housing demo begins outside ecology or with prebuilt structures"
	var tribe: Dictionary = app.ui_snapshot.tribes[0]
	var id := int(tribe.id)
	if int(tribe.get("residence_count", -1)) != 0 or int(tribe.get("lodging_capacity", -1)) != 0 or world.residential_status(id) != "needs_settlement":
		return "residential planner should require a first settlement"
	if not app.tribes_panel.expansion_note.is_visible_in_tree() or app.tribes_panel.expansion_note.text.is_empty():
		return "Tribe economy did not expose the native housing blocker"
	var initial := int(app.ui_snapshot.tick)
	# A real single-step plus ordinary native ticks only. No build order is
	# injected before measuring houses and costs produced by the actual planner.
	await HUD._press(app, "Step")
	if int(app.ui_snapshot.tick) != initial + 1:
		return "the real time toolbar did not advance the housing demo"
	if FileAccess.file_exists(app._auto_path()) or not app.auto_enabled:
		return "running the demonstration must suppress autosave while preserving the preference"
	for i in range(100):
		if world.advance_ticks(8) != 8:
			return "native simulation did not advance"
		var snapshot: Dictionary = JSON.parse_string(world.view_json())
		if int(snapshot.tribes[0].get("residence_count", 0)) >= 2:
			break
	app._refresh()
	tribe = app.ui_snapshot.tribes[0]
	var houses := _houses(app)
	var count := int(tribe.get("residence_count", 0))
	if houses.size() < 2 or count != houses.size() or int(tribe.lodging_capacity) != 20 + count * 20:
		return "native ticks did not build two distinct additional houses with the right total slots: " + str(tribe)
	if not app.tribes_panel.view.text.contains(("獨立住宅 %d 棟" if app.chinese else "Residences %d") % count):
		return "real Tribe economy panel still does not count multiple residences"
	var before: String = world.snapshot_json()
	app._maybe_autosave()
	if FileAccess.file_exists(app._auto_path()) or world.snapshot_json() != before:
		return "mature housing world can overwrite an autosave"

	await HUD._press(app, "FullMap")
	var covered := {}
	for rect in houses:
		if rect.size != Vector2i(2, 2):
			return "a house is not an exact 2×2 footprint"
		for y in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				var cell := Vector2i(x, y)
				if covered.has(cell) or app.occupied_buildings.get(cell, {}).get("rect") != rect:
					return "housing footprints overlap or lose one of their four cells"
				covered[cell] = true
		var corner := rect.end - Vector2i.ONE
		UI._click(app, corner)
		await app.get_tree().process_frame
		if app.selected != corner or app.overview.selected_footprint != rect or app.selection_card.title_label.text != ("住宅" if app.chinese else "Residence"):
			return "2D non-anchor click did not identify the actual residence"
		if not app.selection_card.summary_label.text.contains("2 × 2"):
			return "residential card did not show the size"
	await HUD._press(app, "FocusObject")
	await app.get_tree().process_frame
	var layer: Node3D = app.world_atlas.object_layer
	var model_info: Dictionary = layer.render_diagnostics()
	if app.full_map or int(model_info.building_cells) < covered.size() or int(model_info.placed_buildings) < count:
		return "3D did not render independently anchored cottages"
	for rect in houses:
		var state: Dictionary = layer.building_state(rect.end - Vector2i.ONE)
		if state.get("rect") != rect or state.get("kind") != "residence":
			return "3D renderer lost a separate cottage footprint"
	var first := houses[0]
	app.world_atlas.focus_tile(first.position, true, 8.0)
	await app.get_tree().process_frame
	UI._click(app, first.position)
	await app.get_tree().process_frame
	if app.world_atlas.selected_footprint != first or world.snapshot_json() != before:
		return "3D click did not inspect a distinct house or selection changed the simulated world"
	await HUD._press(app, "FullMap")
	await UI._mode(app, 2)
	await HUD._press(app, "TabBuild")
	var picker: OptionButton = app.tribes_panel.building
	if picker.item_count != 4 or not picker.get_item_text(3).contains("2×2"):
		return "God Mode was not offered a fourth real 2×2 Residence choice"
	picker.select(3)
	picker.item_selected.emit(3)
	UI._click(app, first.position)
	await app.get_tree().process_frame
	if not app.tribes_panel.request.disabled or app.tribes_panel.building_preview.get("error") != "footprint_overlap" or app.overview.preview_allowed:
		return "building another residence did not reject a previously occupied footprint"
	if world.snapshot_json() != before:
		return "red building preview changed native stock or structures"
	return ""
