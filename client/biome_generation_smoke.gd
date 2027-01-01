extends RefCounted
## Exercise actual app generation and 2D/3D buttons, without reading/writing saves.
const InputProbe = preload("res://continuous_atlas_smoke.gd")
const UI = preload("res://editor_smoke.gd")
const SQUARE := Vector2i(512, 512)
const RECTANGULAR := Vector2i(701, 389)
const MIN_COHERENCE := 0.94

static func exercise(app: Control) -> String:
	if app.tutorial_active or app.tile_context.visible or app.spawn_species_menu.visible:
		return "biome fixture cannot replace an active tutorial or context menu"
	var scroll := app.find_child("ToolScroll", true, false) as ScrollContainer
	if scroll == null:
		return "biome fixture could not locate main sidebar"
	var original := {
		"world": app.world, "mode": app.mode, "paused": app.paused, "full_map": app.full_map,
		"selected": app.selected, "selection": app.selection, "follow_id": app.follow_id,
		"region": app.region, "center": app.world_atlas.center, "zoom": app.world_atlas.zoom,
		"turn": app.world_atlas.turn, "message": app.message, "scroll": scroll.scroll_vertical,
		"seed": app.seed_input.text, "width": app.width_input.value, "height": app.height_input.value,
		"auto_tick": app.auto_last_tick, "auto_ms": app.auto_last_ms, "auto_note": app.auto_notice,
	}
	app._set_paused(true)
	app.world = ClassDB.instantiate("GenesisWorld")
	var result := "biome fixture could not instantiate native world"
	if app.world != null:
		app._set_mode(app.Mode.EDITOR)
		app._after_world_change()
		result = await _verify(app, scroll)
	app._close_tile_context()
	app.world = original.world
	app._set_mode(original.mode)
	app._after_world_change()
	app.full_map = original.full_map
	app.selected = original.selected
	app.selection = original.selection
	app.follow_id = original.follow_id
	app.region = original.region
	app.message = original.message
	app._sync_map_presentation()
	app._refresh()
	if not app.full_map:
		app.world_atlas.center = original.center
		app.world_atlas.zoom = original.zoom
		app.world_atlas.turn = original.turn
		app.world_atlas._pose()
		app._refresh()
	app.seed_input.text = original.seed
	app.width_input.value = original.width
	app.height_input.value = original.height
	app.auto_last_tick = original.auto_tick
	app.auto_last_ms = original.auto_ms
	app.auto_notice = original.auto_note
	app.auto_note.text = original.auto_note
	scroll.scroll_vertical = original.scroll
	app._set_paused(original.paused)
	await app.get_tree().process_frame
	if result.is_empty():
		print("GENESIS_BIOME_GENERATION_UI_OK")
	return result


static func _generate(app: Control, scroll: ScrollContainer, seed: String, dimensions: Vector2i) -> PackedByteArray:
	var world: Object = app.world
	var previous_revision: int = world.overview_revision()
	app.seed_input.text = seed
	app.width_input.value = dimensions.x
	app.height_input.value = dimensions.y
	await UI._open_for(app, "Generate")
	var button := app.find_child("Generate", true, false) as Button
	if button == null or button.disabled:
		return PackedByteArray()
	# Sidebar sections expand on entry to the editor. Let their final layout
	# settle, then scroll the button's center into the actual clipped viewport.
	await app.get_tree().process_frame
	await app.get_tree().process_frame
	var active_scroll: ScrollContainer=app.settings_center.content_scroll if app.settings_center.visible else scroll
	active_scroll.ensure_control_visible(button)
	await app.get_tree().process_frame
	await app.get_tree().process_frame
	if not active_scroll.get_global_rect().has_point(button.get_global_rect().get_center()):
		return PackedByteArray()
	if not await InputProbe._press(app, "Generate"):
		return PackedByteArray()
	if world.overview_revision() <= previous_revision or world.map_size() != dimensions or str(app.ui_snapshot.seed) != seed:
		return PackedByteArray()
	if app.full_map or app.overview.is_visible_in_tree() or not app.world_atlas.is_visible_in_tree():
		return PackedByteArray()
	if not await InputProbe._press(app, "FullMap") or not app.full_map:
		return PackedByteArray()
	var fit: Rect2 = app.overview.fit_rect()
	var aspect := float(dimensions.x) / float(dimensions.y)
	var area: Vector2 = app.overview.size
	if not fit.has_area() or not Rect2(Vector2.ZERO, area).grow(0.75).encloses(fit):
		return PackedByteArray()
	if absf(fit.size.x - fit.size.y * aspect) > maxf(1.0, aspect) * 2.0:
		return PackedByteArray()
	var image: Image = app.overview.cached_image
	var snapshot: Dictionary = JSON.parse_string(world.snapshot_json())
	if image == null or image.get_size() != dimensions or not app.paused:
		return PackedByteArray()
	# The v21 ecology migration preserves the natural terrain generator.
	# Keep the exact current schema assertion rather than accepting old saves.
	if int(snapshot.version) != 21 or str(snapshot.terrain_generation) != "natural_relief_v3":
		return PackedByteArray()
	return image.get_data()


static func _quality(image_bytes: PackedByteArray, dimensions: Vector2i) -> Dictionary:
	var colors := {}
	var same := 0
	var total := 0
	var width := dimensions.x
	var height := dimensions.y
	if image_bytes.size() != width * height * 4:
		return {"colors": 0, "ratio": 0.0}
	for y in height:
		for x in width:
			var offset := (y * width + x) * 4
			var color := image_bytes.decode_u32(offset)
			colors[color] = true
			if x + 1 < width:
				total += 1
				if image_bytes.decode_u32(offset + 4) == color:
					same += 1
			if y + 1 < height:
				total += 1
				if image_bytes.decode_u32(offset + width * 4) == color:
					same += 1
	return {"colors": colors.size(), "ratio": float(same) / float(maxi(total, 1))}


static func _verify(app: Control, scroll: ScrollContainer) -> String:
	var world: Object = app.world
	var first := await _generate(app, scroll, "42", SQUARE)
	if first.is_empty():
		return "actual Generate button did not enter the expected 512² full map"
	var first_snapshot: String = world.snapshot_json()
	var first_quality := _quality(first, SQUARE)
	if int(first_quality.colors) != 7 or float(first_quality.ratio) < MIN_COHERENCE:
		return "512² displayed terrain lacks all seven colors or contiguous regions: %s" % str(first_quality)

	if not await InputProbe._press(app, "DetailMap") or app.full_map:
		return "actual DetailMap button did not enter full 3D"
	if app.world != world or app.world_atlas.world_size != SQUARE:
		return "512² 3D scene did not use the same native world"
	if not app.world_atlas.is_visible_in_tree() or app.overview.is_visible_in_tree() or world.snapshot_json() != first_snapshot:
		return "switching to 3D changed the world or retained the overview"
	var same := await _generate(app, scroll, "42", SQUARE)
	if same != first or world.snapshot_json() != first_snapshot:
		return "same seed and dimensions did not recreate identical displayed terrain"
	var different := await _generate(app, scroll, "2026", SQUARE)
	if different.is_empty() or different == first or world.snapshot_json() == first_snapshot:
		return "different seed did not change displayed terrain"
	var rectangle := await _generate(app, scroll, "37", RECTANGULAR)
	if rectangle.is_empty():
		return "actual Generate button did not fit 701 × 389 rectangle"
	var rect_quality := _quality(rectangle, RECTANGULAR)
	if int(rect_quality.colors) != 7 or float(rect_quality.ratio) < MIN_COHERENCE:
		return "rectangle displayed terrain lacks all seven colors or continuity: %s" % str(rect_quality)
	var rect_snapshot: String = world.snapshot_json()
	if not await InputProbe._press(app, "DetailMap") or app.full_map:
		return "rectangle DetailMap did not enter full 3D"
	if app.world != world or app.world_atlas.world_size != RECTANGULAR or world.snapshot_json() != rect_snapshot:
		return "rectangle 3D scene or native state does not match the 2D overview"
	return ""
