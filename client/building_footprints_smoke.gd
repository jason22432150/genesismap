extends RefCounted
## The main scene and extracted package exercise real clicks and native placement.
const UI = preload("res://editor_smoke.gd")
const HOME := Vector2i(20, 20)
const SETTLEMENT := Vector2i(21, 20)
const WAREHOUSE := Vector2i(19, 21)
const WORKSHOP := Vector2i(20, 18)
const WOOD := Vector2i(19, 20)
const STONE := Vector2i(20, 19)
const WATER := Vector2i(22, 18)

static func exercise(app: Control) -> String:
	var world: Object = app.world
	await UI._mode(app, 1)
	app.seed_input.text = "47"
	app.width_input.value = 64
	app.height_input.value = 64
	var ecology_default: bool = app.new_ecology_toggle.button_pressed
	app.new_ecology_toggle.set_pressed_no_signal(false)
	await UI._button(app, "Generate")
	app.new_ecology_toggle.set_pressed_no_signal(ecology_default)
	if world.map_size() != Vector2i(64, 64):
		return "footprint fixture Generate"
	if not world.edit_rect(10, 10, 38, 38, 0, 0, 0).ok or not world.edit_rect(10, 10, 38, 38, 1, 4, 0).ok:
		return "footprint fixture flat dry land"
	if not world.edit_brush(WATER.x, WATER.y, 0, 0, 3, 0).ok:
		return "footprint fixture river"
	if not world.deposit_brush(WOOD.x, WOOD.y, 0, 2, 15, 100).ok or not world.deposit_brush(STONE.x, STONE.y, 0, 3, 12, 100).ok:
		return "footprint fixture supplies"
	var editor_preview: Dictionary = world.preview_tribe_build(1, 0, SETTLEMENT.x, SETTLEMENT.y)
	if editor_preview.get("error") != "mode_denied" or world.queue_tribe_build_at(1, 0, SETTLEMENT.x, SETTLEMENT.y):
		return "editor can place explicit multi-tile buildings"
	await UI._mode(app, 2)
	if not world.queue_tribe(0, 8, HOME.x, HOME.y) or not world.queue_tribe(1, 4, 32, 32) or world.advance_ticks(1) != 1:
		return "footprint fixture start two tribes"
	app._refresh()
	if app.ui_snapshot.tribes.size() != 2:
		return "footprint fixture tribe count"
	var id := int(app.ui_snapshot.tribes[0].id)
	if not world.queue_tribe_harvest(id, WOOD.x, WOOD.y, 1, 12) or not world.queue_tribe_harvest(id, WOOD.x, WOOD.y, 1, 3) or not world.queue_tribe_harvest(id, STONE.x, STONE.y, 2, 12):
		return "gather initial native wood and stone"
	var deposit: Dictionary = world.preview_tribe_build(id, 0, 19, 18)
	if deposit.get("error") != "footprint_deposit":
		return "native placement must preserve pre-existing ore deposit: " + str(deposit)
	if world.advance_ticks(1) != 1:
		return "apply supply tick"
	app._refresh()
	var panel: VBoxContainer = app.tribes_panel
	panel.action.select(1)
	panel.action.item_selected.emit(1)
	UI._click(app, Vector2i(63, 63))
	if panel.building_preview.get("error") != "footprint_outside" or not panel.request.disabled or app.overview.preview_allowed:
		return "world edge preview didn't reject a partial building"
	UI._click(app, Vector2i(21, 18))
	if panel.building_preview.get("error") != "footprint_blocked" or not panel.request.disabled:
		return "river footprint preview did not block construction: " + str(panel.building_preview)
	UI._click(app, SETTLEMENT)
	var house := Rect2i(SETTLEMENT, Vector2i(2, 2))
	if app.overview.preview_footprint != house or not app.overview.preview_allowed or panel.request.disabled:
		return "settlement preview did not reserve all four cells: " + str(panel.building_preview)
	await UI._button(app, "SendTribeOrder")
	if app.occupied_buildings.size() != 4:
		return "settlement UI did not build four occupied cells: " + app.message
	for y in range(house.position.y, house.end.y):
		for x in range(house.position.x, house.end.x):
			if app.occupied_buildings.get(Vector2i(x,y), {}).get("rect") != house:
				return "settlement didn't reserve each cell"
	panel.building.select(1)
	panel.building.item_selected.emit(1)
	UI._click(app, SETTLEMENT)
	if panel.building_preview.get("error") != "footprint_overlap" or not panel.request.disabled:
		return "new warehouse overlapped a built settlement: " + str(panel.building_preview)
	UI._click(app, WAREHOUSE)
	var warehouse := Rect2i(WAREHOUSE, Vector2i(2, 2))
	if panel.request.disabled or app.overview.preview_footprint != warehouse:
		return "warehouse preview did not reserve four cells: " + str(panel.building_preview)
	await UI._button(app, "SendTribeOrder")
	for y in range(warehouse.position.y, warehouse.end.y):
		for x in range(warehouse.position.x, warehouse.end.x):
			if app.occupied_buildings.get(Vector2i(x,y), {}).get("rect") != warehouse:
				return "warehouse did not reserve all four native cells"
	panel.building.select(2)
	panel.building.item_selected.emit(2)
	UI._click(app, WORKSHOP)
	if panel.request.disabled or app.overview.preview_footprint != Rect2i(WORKSHOP, Vector2i(2, 2)):
		return "workshop area invalid after harvest cleared supplies: " + str(panel.building_preview)
	await UI._button(app, "SendTribeOrder")
	if app.buildings.size() != 3 or app.occupied_buildings.size() != 12:
		return "three structures with genuine and distinct footprints were not stored: " + app.message
	await UI._mode(app, 0)
	var warehouse_corner := warehouse.end - Vector2i.ONE
	UI._click(app, warehouse_corner)
	if app.overview.selected_footprint != warehouse or not app.pick_label.text.contains("2×2"):
		return "warehouse bottom-right tile did not select its four-cell structure"
	var corner := house.end - Vector2i.ONE
	UI._click(app, corner)
	if app.selected != corner or app.overview.selected_footprint != house or app.build_preview.has_area():
		return "2D clicked only the anchor instead of resolving another occupied corner"
	if not app.pick_label.text.contains("2×2") or not app.object_focus_button.visible:
		return "occupied cell readout doesn't report footprint size"
	await _header(app, app.object_focus_button)
	var layer = app.world_atlas.object_layer
	var state: Dictionary = layer.building_state(corner)
	if app.full_map or state.get("rect") != house or app.world_atlas.selected_footprint != house:
		return "3D didn't render and highlight the complete settlement"
	var camera := Vector2(21, 20)
	app.world_atlas.focus_tile(Vector2i(camera), true, 8.0)
	# Shelter selection uses the real world pick from either the tile or roof.
	UI._click(app, house.position + Vector2i(1, 0))
	if app.world_atlas.selected_footprint != house:
		return "3D alternate occupied cell could not select its whole footprint"
	app.world_atlas.focus_tile(warehouse_corner, true, 8.0)
	UI._click(app, warehouse_corner)
	if app.world_atlas.selected_footprint != warehouse or layer.building_state(warehouse_corner).get("rect") != warehouse:
		return "3D warehouse alternate corner did not resolve complete footprint"
	await UI._mode(app, 1)
	var before: String = world.snapshot_json()
	if world.edit_brush(corner.x, corner.y, 0, 0, 3, 0).ok or world.deposit_brush(corner.x, corner.y, 0, 1, 50, 100).ok or world.snapshot_json() != before:
		return "editing destroyed or modified an occupied footprint"
	await UI._button(app, "Save")
	await UI._button(app, "Load")
	if world.snapshot_json() != before or app.occupied_buildings.size() != 12:
		return "saved placements did not round-trip through the actual launcher"
	UI._click(app, corner)
	if app.overview.selected_footprint != house:
		return "reopened map didn't identify a non-anchor occupied cell"
	await UI._mode(app, 0)
	print("GENESIS_BUILDING_FOOTPRINTS_UI_OK")
	return ""

static func _header(app: Control, button: Button) -> void:
	await app.get_tree().process_frame
	var pos := button.get_global_rect().get_center()
	UI._mouse(app, pos, true)
	UI._mouse(app, pos, false)
	await app.get_tree().process_frame
