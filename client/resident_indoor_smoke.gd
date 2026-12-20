extends RefCounted
## True native building and residents through the real 3D atlas, with no
## synthetic render rows or writes to the player's world.
const CAMP := Vector2i(28, 30)
const WOOD := Vector2i(27, 30)
const STONE := Vector2i(28, 29)
const HOUSE := Rect2i(Vector2i(29, 30), Vector2i(2, 2))
const INDOOR := Vector2i(30, 31) # Deliberately not the footprint anchor.
const HIDDEN := HOUSE.position
const OUTDOOR := Vector2i(32, 35)
const FAR := Vector2i(81, 75)
const WORLD_SIZE := Vector2i(96, 96)


static func exercise(app: Control) -> String:
	var previous := {
		"world": app.world, "mode": app.mode, "paused": app.paused, "section": app.active_section,
		"full": app.full_map, "camera": app.world_atlas.capture_view_pose(), "chinese": app.chinese,
		"selection": app.selection, "tile": app.selected, "follow": app.follow_id,
		"follow_camera": app.follow_camera_enabled, "message": app.message,
	}
	app._set_paused(true)
	var failure := await _check(app)
	app.world = previous.world
	app._set_mode(previous.mode)
	app._after_world_change()
	if app.chinese != previous.chinese:
		app._toggle_language()
	app.full_map = previous.full
	app._sync_map_presentation()
	app._show_hud_section(previous.section)
	app.follow_id = previous.follow
	app.follow_camera_enabled = previous.follow_camera
	app.selection = previous.selection
	app.selected = previous.tile
	app.message = previous.message
	app._refresh()
	app.world_atlas.restore_view_pose(previous.camera)
	app._set_paused(previous.paused)
	await _settle(app)
	if failure.is_empty():
		print("GENESIS_RESIDENT_INDOOR_UI_OK")
	return failure


static func prepare(app: Control) -> Dictionary:
	var native_world: Object = ClassDB.instantiate("GenesisWorld")
	if native_world == null:
		return {"error": "cannot instantiate an isolated native indoor fixture"}
	app.world = native_world
	app._set_mode(app.Mode.EDITOR)
	if not native_world.begin_world_sized(709, WORLD_SIZE.x, WORLD_SIZE.y) \
			or not native_world.edit_rect(13, 13, 45, 47, 0, 0, 0).ok \
			or not native_world.edit_rect(13, 13, 45, 47, 1, 4, 0).ok \
			or not native_world.edit_brush(FAR.x, FAR.y, 0, 0, 0, 0).ok:
		return {"error": "cannot prepare controlled native terrain"}
	if not native_world.deposit_brush(WOOD.x, WOOD.y, 0, 2, 12, 100).ok \
			or not native_world.deposit_brush(STONE.x, STONE.y, 0, 3, 12, 100).ok:
		return {"error": "cannot place settlement construction resources"}
	app._after_world_change()
	app._set_mode(app.Mode.GOD)
	if not native_world.queue_tribe(0, 3, CAMP.x, CAMP.y) or native_world.advance_ticks(1) != 1:
		return {"error": "cannot establish the isolated native camp"}
	app._refresh()
	if app.ui_snapshot.tribes.size() != 1:
		return {"error": "native camp did not form"}
	var tribe := int(app.ui_snapshot.tribes[0].id)
	if not native_world.queue_tribe_harvest(tribe, WOOD.x, WOOD.y, 1, 12) \
			or not native_world.queue_tribe_harvest(tribe, STONE.x, STONE.y, 2, 12) \
			or native_world.advance_ticks(1) != 1:
		return {"error": "cannot harvest the native settlement resources"}
	var anchor := HOUSE.position
	if not native_world.queue_tribe_build_at(tribe, 0, anchor.x, anchor.y) or native_world.advance_ticks(1) != 1:
		return {"error": "cannot construct a real 2x2 native settlement"}
	app._refresh()
	if app.occupied_buildings.get(INDOOR, {}).get("rect") != HOUSE \
			or app.occupied_buildings.get(HIDDEN, {}).get("rect") != HOUSE \
			or app.occupied_buildings.has(CAMP):
		return {"error": "native placements do not distinguish the real footprint from camp"}
	var rows: Array = [[0, OUTDOOR, "outdoor"], [1, CAMP, "camp"], [2, INDOOR, "indoor"],
		[3, HIDDEN, "hidden"], [0, FAR, "far"]]
	var last := 0
	for person: Dictionary in app.ui_snapshot.residents:
		last = maxi(last, int(person.id))
	for row: Array in rows:
		var tile: Vector2i = row[1]
		if not native_world.queue_resident_at(row[0], tile.x, tile.y):
			return {"error": "cannot spawn a native test resident at " + str(tile)}
	if native_world.advance_ticks(1) != 1:
		return {"error": "native spawn tick did not execute"}
	app._set_mode(app.Mode.OBSERVER)
	app._focus_detail(INDOOR)
	app.world_atlas.focus_tile(INDOOR, true, 15.0)
	var keys := {}
	for row: Array in rows:
		last += 1
		var person := _native_resident(app, last)
		if person.is_empty() or Vector2i(int(person.x), int(person.y)) != row[1]:
			return {"error": "native resident did not stay at desired tile " + str(row[1])}
		keys[row[2]] = last
	return keys


static func _check(app: Control) -> String:
	var fixture := prepare(app)
	if fixture.has("error"):
		return fixture.error
	await _settle(app)
	var atlas: Control = app.world_atlas
	var actor: Node3D = atlas.resident_layer
	var snapshot: String = app.world.snapshot_json()
	var tick := int(app.ui_snapshot.tick)
	if app.full_map or not atlas.visible or app.follow_id != 0:
		return "fixture did not start as an unselected 3D world"
	for role: String in ["outdoor", "camp"]:
		var state: Dictionary = actor.state_for(fixture[role])
		if state.is_empty() or not state.detail or bool(state.get("indoors", false)) \
				or not is_equal_approx(float(state.visual_scale), 1.0):
			return "ordinary " + role + " resident was not rendered at full size"
		var offset: Vector3 = state.visual_offset
		var person := _native_resident(app, fixture[role])
		var actual: Vector3 = state.position + offset
		if not is_zero_approx(offset.y) or absf(actual.x - float(person.x)) > 0.47 or absf(actual.z - float(person.y)) > 0.47:
			return "ordinary " + role + " resident's presentation moved its feet outside their native tile"
	var far_state: Dictionary = actor.state_for(fixture.far)
	var counts: Dictionary = actor.render_diagnostics()
	if far_state.is_empty() or far_state.detail or bool(far_state.get("indoors", false)) or int(counts.markers) != 1:
		return "far outdoor resident did not retain exactly one ordinary distant marker"
	if not actor.state_for(fixture.indoor).is_empty() or not actor.state_for(fixture.hidden).is_empty() \
			or atlas.indoor_focus_id != 0 or atlas.indoor_badge_rect().has_area() or int(counts.focused) != 0:
		return "unfollowed footprint occupants leaked into the resident batches or UI"
	if not _follow(app, fixture.indoor):
		return "cannot follow the native resident on the non-anchor footprint cell"
	await _settle(app)
	var inside: Dictionary = actor.state_for(fixture.indoor)
	var focused: Dictionary = actor.render_diagnostics()
	if inside.is_empty() or not bool(inside.get("indoors", false)) or inside.detail or not inside.focused \
			or focused.characters != counts.characters or focused.markers != counts.markers or int(focused.focused) != 1 \
			or focused.guard_badges != counts.guard_badges or not actor.state_for(fixture.hidden).is_empty():
		return "followed footprint occupant should contribute a focus ring, not a body, distant gem or guard box"
	var ring: Vector3 = inside.get("focus_ring_position", Vector3.ZERO)
	var structure: Dictionary = atlas.object_layer.building_state(INDOOR)
	if structure.get("rect") != HOUSE:
		return "3D renderer lost the genuine indoor footprint"
	var roof: AABB = structure.bounds
	# The label and ring describe one actual roof, at the same visual point.
	# Native resident coordinates (the non-anchor cell) remain separate.
	var roof_center := Vector2(HOUSE.position) + Vector2(HOUSE.size - Vector2i.ONE) * 0.5
	if ring.y < roof.end.y - 0.05 or Vector2(ring.x, ring.z).distance_to(roof_center) > 0.25:
		return "the followed ring did not appear above its actual footprint: ring %s roof %s center %s" % [ring, roof, roof_center]
	if app.selected != INDOOR or atlas.center.distance_to(Vector2(INDOOR)) > 0.05 \
			or int(app.ui_snapshot.tick) != tick or app.world.snapshot_json() != snapshot:
		return "indoor presentation changed camera focus, native position or tick"
	var first_language: bool = app.chinese
	if not _badge(atlas, fixture.indoor, first_language):
		return "visible indoor focus lacked a localized onscreen badge"
	atlas.fit_world()
	await _settle(app)
	var broad: Dictionary = actor.render_diagnostics()
	if (broad.characters != 0 or int(broad.markers) != app.ui_snapshot.residents.size() - 2
			or int(broad.focused) != 1 or not _badge(atlas, fixture.indoor, first_language)):
		return "far 3D lost the roof indication or added a hidden resident to ordinary markers"
	if not _follow(app, fixture.indoor):
		return "cannot follow again after examining the full 3D view"
	app._toggle_language()
	await _settle(app)
	if app.chinese == first_language or not _badge(atlas, fixture.indoor, app.chinese) or app.follow_id != fixture.indoor:
		return "switching languages lost the indoor focus or left stale badge text"
	atlas.pan_world(Vector2(68.0, 60.0))
	await _settle(app)
	if atlas.indoor_badge_rect().has_area() or app.follow_id != fixture.indoor or app.selected != INDOOR:
		return "an offscreen indoor label leaked through camera bounds or pan changed inspection"
	if not _follow(app, fixture.indoor):
		return "cannot recenter the same resident after a manual pan"
	await _settle(app)
	if not _badge(atlas, fixture.indoor, app.chinese):
		return "recentring the followed indoor occupant did not restore its visible label"
	if not _follow(app, fixture.outdoor):
		return "cannot switch focus to the outdoor fixture"
	await _settle(app)
	if atlas.indoor_focus_id != 0 or atlas.indoor_badge_rect().has_area() or not actor.state_for(fixture.indoor).is_empty() \
			or int(actor.render_diagnostics().focused) != 1 or app.world.snapshot_json() != snapshot:
		return "switching to an outdoor resident failed to clear only the indoor indication"
	if not _follow(app, fixture.indoor):
		return "cannot reselect the indoor resident before replacing the world"
	var replacement: Object = ClassDB.instantiate("GenesisWorld")
	if not replacement.begin_world_sized(863, WORLD_SIZE.x, WORLD_SIZE.y) or not replacement.set_player_mode(app.mode):
		return "cannot generate an independent empty world for clearing checks"
	app.world = replacement
	app._after_world_change()
	await _settle(app)
	if atlas.indoor_focus_id != 0 or atlas.indoor_badge_rect().has_area() or int(actor.render_diagnostics().focused) != 0:
		return "empty replacement world kept the last world's indoor badge or focus ring"
	return ""


static func _native_resident(app: Control, id: int) -> Dictionary:
	for person: Dictionary in app.ui_snapshot.residents:
		if int(person.id) == id:
			return person
	return {}


static func _follow(app: Control, id: int) -> bool:
	var index: int = app.resident_ids.find(id)
	if index < 0:
		return false
	app.resident_select.select(index + 1)
	app.resident_select.item_selected.emit(index + 1)
	return app.follow_id == id


static func _badge(atlas: Control, id: int, chinese: bool) -> bool:
	var bounds: Rect2 = atlas.indoor_badge_rect()
	return atlas.indoor_focus_id == id and atlas.indoor_badge_text == ("屋內" if chinese else "Indoors") \
		and bounds.has_area() and Rect2(Vector2.ZERO, atlas.size).grow(0.5).encloses(bounds)


static func _settle(app: Control) -> void:
	for i in 4:
		await app.get_tree().process_frame
