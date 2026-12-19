extends RefCounted
## Native main-scene regression: actual RMB clicks open the context; RMB drags never spawn.
const InputProbe = preload("res://continuous_atlas_smoke.gd")
const FLAT := [Vector2i(101, 111), Vector2i(250, 256), Vector2i(461, 463)]
const LAND_2D := Vector2i(101, 111)
const LAND_WIDE := Vector2i(250, 256)
const LAND_NEAR_ONE := Vector2i(460, 462)
const LAND_NEAR_TWO := Vector2i(463, 465)
const WATER := Vector2i(464, 461)

static func _settle(app: Control) -> void:
	await app.get_tree().process_frame
	await app.get_tree().process_frame

static func _screen(view: Control, local: Vector2) -> Vector2:
	return view.get_global_transform_with_canvas() * local

static func _right_click(app: Control, point: Vector2) -> void:
	InputProbe._mouse(app, point, MOUSE_BUTTON_RIGHT, true)
	InputProbe._mouse(app, point, MOUSE_BUTTON_RIGHT, false)
	await _settle(app)

static func _spawn_item(menu: PopupMenu) -> int:
	for i in menu.item_count:
		if menu.get_item_submenu(i) == "SpawnSpecies":
			return i
		var caption := menu.get_item_text(i)
		if caption.contains("新增角色") or caption.contains("Add resident"):
			return i
	return -1

static func _reason_visible(menu: PopupMenu, item: int) -> bool:
	return item + 1 < menu.item_count and menu.is_item_disabled(item + 1) and not menu.get_item_text(item + 1).is_empty()

static func _key(code: Key, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.physical_keycode = code
	event.pressed = pressed
	# Input.parse_input_event routes through the active embedded popup, unlike
	# Viewport.push_input on a PopupMenu which skips native menu handling.
	Input.parse_input_event(event)

static func _choose_species(app: Control, i: int, tile: Vector2i) -> String:
	var menu: PopupMenu = app.tile_context
	var species_menu := menu.get_node_or_null("SpawnSpecies") as PopupMenu
	var index := _spawn_item(menu)
	if not menu.visible or app.context_tile != tile or app.selected != tile:
		return "real RMB did not open the exact target tile %s" % str(tile)
	if species_menu == null or index < 0 or menu.get_item_id(index) != 900 or menu.is_item_disabled(index) or species_menu.item_count != 4:
		return "God context does not have an enabled four-species submenu"
	if species_menu.is_item_disabled(i):
		return "God context disabled an allowed species"
	var before_count: int = app.ui_snapshot.residents.size()
	var before_tick := int(app.ui_snapshot.tick)
	menu.grab_focus()
	menu.set_focused_item(index)
	_key(KEY_RIGHT, true)
	_key(KEY_RIGHT, false)
	await _settle(app)
	if not species_menu.visible:
		return "actual Right key did not open the native species submenu"
	species_menu.grab_focus()
	species_menu.set_focused_item(i)
	_key(KEY_ENTER, true)
	_key(KEY_ENTER, false)
	await _settle(app)
	if menu.visible or species_menu.visible:
		return "successful spawn did not dismiss its native menus"
	if not app.paused or app.ui_snapshot.residents.size() != before_count + 1 or int(app.ui_snapshot.tick) != before_tick + 1:
		return "spawn did not immediately apply exactly one native resident while paused"
	var resident: Dictionary = app.ui_snapshot.residents.back()
	var species := ["human", "elf", "dwarf", "orc"]
	if resident.species != species[i] or Vector2i(int(resident.x), int(resident.y)) != tile:
		return "wrong native species or tile: %s, expected %s at %s" % [str(resident), species[i], str(tile)]
	var coordinate := str(tile.x)
	if not app.message.contains(coordinate) or not app.message.contains(str(tile.y)):
		return "spawn result did not identify its chosen tile"
	return ""

static func exercise(app: Control) -> String:
	var previous_world: Object = app.world
	var previous_mode: int = app.mode
	var previous_window := app.get_tree().root.size
	var previous_embedding := app.get_tree().root.gui_embed_subwindows
	app.get_tree().root.gui_embed_subwindows = true
	app.world = ClassDB.instantiate("GenesisWorld")
	app.get_tree().root.size = Vector2i(1366, 768)
	var failure := await _verify(app)
	app.tile_context.hide()
	app.world = previous_world
	app.get_tree().root.size = previous_window
	app.get_tree().root.gui_embed_subwindows = previous_embedding
	app._set_paused(true)
	app._set_mode(previous_mode)
	app._after_world_change()
	await _settle(app)
	if failure.is_empty():
		print("GENESIS_CONTEXT_SPAWN_UI_OK")
	return failure

static func _verify(app: Control) -> String:
	var world: Object = app.world
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_world_sized(314, 512, 512):
		return "context fixture could not generate"
	for center: Vector2i in FLAT:
		var lo := center - Vector2i.ONE * 24
		var hi := center + Vector2i.ONE * 24
		if not world.edit_rect(lo.x, lo.y, hi.x, hi.y, 0, 0, 0).ok or not world.edit_rect(lo.x, lo.y, hi.x, hi.y, 1, 2, 0).ok:
			return "context fixture could not flatten placeable land"
	if not world.edit_brush(WATER.x, WATER.y, 0, 0, 3, 0).ok:
		return "context fixture could not create an impassable tile"
	app._after_world_change()
	app._set_mode(app.Mode.OBSERVER)
	await _settle(app)

	if not await InputProbe._press(app, "FullMap"):
		return "could not opt in to 2D context testing"
	var overview: Control = app.overview
	var blocked_snapshot: String = world.snapshot_json()
	await _right_click(app, _screen(overview, overview.tile_center(LAND_2D)))
	var menu: PopupMenu = app.tile_context
	var index := _spawn_item(menu)
	if not menu.visible or app.context_tile != LAND_2D or index < 0 or not menu.is_item_disabled(index) or not _reason_visible(menu, index):
		return "Observer right-click did not show a disabled, tile-specific spawn entry"
	if world.snapshot_json() != blocked_snapshot:
		return "opening disabled Observer context changed the native world"
	menu.hide()
	await _settle(app)

	app._set_mode(app.Mode.EDITOR)
	await _right_click(app, _screen(overview, overview.tile_center(LAND_2D)))
	index = _spawn_item(menu)
	if not menu.visible or index < 0 or not menu.is_item_disabled(index) or not _reason_visible(menu, index) or world.snapshot_json() != blocked_snapshot:
		return "Editor context did not preserve its read-only spawn restriction"
	menu.hide()
	await _settle(app)

	app._set_mode(app.Mode.GOD)
	InputProbe._drag(app, _screen(overview, overview.tile_center(LAND_2D)),
		_screen(overview, overview.tile_center(LAND_2D + Vector2i(32, 28))), MOUSE_BUTTON_RIGHT)
	await _settle(app)
	if menu.visible or world.snapshot_json() != blocked_snapshot:
		return "right drag in the 2D map triggered a context or native edit"
	await _right_click(app, _screen(overview, overview.tile_center(LAND_2D)))
	var failure := await _choose_species(app, 0, LAND_2D)
	if not failure.is_empty():
		return "2D land: " + failure

	if not await InputProbe._press(app, "FitDetail"):
		return "could not open continuous 3D detail"
	var atlas: Control = app.world_atlas
	if app.full_map or not atlas.visible or atlas.near_instances != 0:
		return "wide 3D test did not open the real broad view"
	await _right_click(app, _screen(atlas, atlas.screen_at(LAND_WIDE)))
	failure = await _choose_species(app, 1, LAND_WIDE)
	if not failure.is_empty():
		return "broad 3D land: " + failure

	if not await InputProbe._press(app, "FullMap"):
		return "could not return to 2D for near 3D"
	var zoom_cursor := _screen(overview, overview.tile_center(FLAT[-1]))
	InputProbe._mouse(app, zoom_cursor, MOUSE_BUTTON_WHEEL_UP, true)
	InputProbe._mouse(app, zoom_cursor, MOUSE_BUTTON_WHEEL_UP, false)
	await _settle(app)
	if app.full_map or not atlas.visible or atlas.near_instances <= 0:
		return "wheel did not open real close 3D for context placement"
	await _right_click(app, _screen(atlas, atlas.screen_at(LAND_NEAR_ONE)))
	failure = await _choose_species(app, 2, LAND_NEAR_ONE)
	if not failure.is_empty():
		return "near 3D land: " + failure
	await _right_click(app, _screen(atlas, atlas.screen_at(LAND_NEAR_TWO)))
	failure = await _choose_species(app, 3, LAND_NEAR_TWO)
	if not failure.is_empty():
		return "near 3D second land: " + failure

	var before_pan: String = world.snapshot_json()
	await _right_click(app, _screen(atlas, atlas.screen_at(WATER)))
	index = _spawn_item(menu)
	if not menu.visible or app.context_tile != WATER or index < 0 or not menu.is_item_disabled(index) or not _reason_visible(menu, index):
		return "God context failed to disable placement on water"
	if world.snapshot_json() != before_pan:
		return "opening the disabled water context altered native state"
	menu.hide()
	await _settle(app)
	var center_before: Vector2 = atlas.center
	InputProbe._drag(app, _screen(atlas, atlas.size * Vector2(0.45, 0.45)),
		_screen(atlas, atlas.size * Vector2(0.66, 0.53)), MOUSE_BUTTON_RIGHT)
	await _settle(app)
	if menu.visible or atlas.center.distance_to(center_before) <= 0.25 or world.snapshot_json() != before_pan:
		return "threshold RMB camera drag either opened a context, did not pan, or altered native state"
	if world.queue_resident_at(0, WATER.x, WATER.y) or world.snapshot_json() != before_pan:
		return "native rule let a resident spawn at the impassable tile"
	var ai: Dictionary = JSON.parse_string(world.ai_status_json())
	if not ai.profiles.is_empty():
		return "the isolated context test acquired an external profile"
	return ""
