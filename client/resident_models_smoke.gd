extends RefCounted
## Main-scene native fixture: four species, real pointer focus, motion and batched LOD.
const InputProbe = preload("res://continuous_atlas_smoke.gd")
const Models = preload("res://resident_meshes.gd")
const SPECIES := ["human", "elf", "dwarf", "orc"]
const STARTS := [Vector2i(28, 28), Vector2i(35, 28), Vector2i(28, 35), Vector2i(35, 35)]
const CENTER := Vector2i(32, 32)

static func exercise(app: Control) -> String:
	var original_world: Object = app.world
	var original_mode: int = app.mode
	app.world = ClassDB.instantiate("GenesisWorld")
	var failure := await _verify(app)
	app.world = original_world
	app._set_mode(original_mode)
	app._after_world_change()
	await app.get_tree().process_frame
	if failure.is_empty():
		print("GENESIS_RESIDENT_MODELS_UI_OK")
	return failure

static func _verify(app: Control) -> String:
	var world: Object = app.world
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_world_sized(517, 64, 64):
		return "resident fixture failed to generate"
	if not world.edit_rect(13, 13, 50, 50, 0, 0, 0).ok or not world.edit_rect(13, 13, 50, 50, 1, 4, 0).ok:
		return "resident fixture failed to prepare a visible elevated patch"
	app._after_world_change()
	app._set_mode(app.Mode.GOD)
	for i in STARTS.size():
		var p: Vector2i = STARTS[i]
		if not world.queue_resident_at(i, p.x, p.y):
			return "resident fixture failed to queue species %d" % i
	if world.advance_ticks(1) != 1:
		return "resident fixture could not apply four native spawns"
	app._refresh()
	if app.ui_snapshot.residents.size() != 4:
		return "four native residents were not created"
	var immutable: String = world.snapshot_json()
	if not await InputProbe._press(app, "FullMap") or not app.full_map:
		return "could not open the intentional 2D map for the wheel entry test"
	var screen: Vector2 = app.overview.get_global_transform_with_canvas() * app.overview.tile_center(CENTER)
	InputProbe._mouse(app, screen, MOUSE_BUTTON_WHEEL_UP, true)
	InputProbe._mouse(app, screen, MOUSE_BUTTON_WHEEL_UP, false)
	await app.get_tree().process_frame
	await app.get_tree().process_frame
	var view: Control = app.world_atlas
	if app.full_map or not view.visible or view.resident_layer == null or app.atlas.resident_layer == null:
		return "3D view or practice atlas did not receive the resident renderer"
	var layer: Node3D = view.resident_layer
	var counts: Dictionary = layer.render_diagnostics()
	if counts.characters != 4 or counts.markers != 0 or counts.mesh_groups < 4:
		return "near camera did not render four different species meshes: %s" % str(counts)
	var silhouettes := {}
	var before := {}
	for i in range(4):
		var person: Dictionary = app.ui_snapshot.residents[i]
		var id := int(person.id)
		var visuals: Dictionary = layer.state_for(id)
		var check := _check_resident(world, person, visuals)
		if not check.is_empty():
			return check
		if visuals.species != SPECIES[i] or person.species != SPECIES[i] or not visuals.detail:
			return "resident %d has the wrong native or visual species/LOD" % id
		# Base geometry must differ even when independent residents share one
		# clothing dye. Never mistake four color swatches for four bodies.
		var mesh := Models.mesh_for(SPECIES[i])
		if mesh.get_surface_count() <= 0 or mesh.get_aabb().size.y < 1.0:
			return "species %s does not have upright character geometry" % SPECIES[i]
		silhouettes[mesh.get_aabb().size] = true
		before[id] = visuals
	if silhouettes.size() < 4 or layer.active_ids.size() != 4:
		return "near species had identical silhouettes or missing render IDs"

	app._set_mode(app.Mode.OBSERVER)
	var first: Dictionary = app.ui_snapshot.residents[0]
	var first_id := int(first.id)
	var spot := Vector2i(int(first.x), int(first.y))
	screen = view.get_global_transform_with_canvas() * view.screen_at(spot)
	InputProbe._click(app, screen)
	await app.get_tree().process_frame
	var selected: Dictionary = layer.state_for(first_id)
	if app.follow_id != first_id or not selected.get("focused", false) or world.snapshot_json() != immutable:
		return "actual resident click did not safely focus the matching model"

	var changed_id := 0
	var moved: Dictionary = {}
	for _i in range(6):
		if world.advance_ticks(5) != 5:
			return "the native world could not advance while following"
		app._refresh()
		for person: Dictionary in app.ui_snapshot.residents:
			var id := int(person.id)
			var current: Dictionary = layer.state_for(id)
			if not current.is_empty() and before.has(id) and current.position.distance_squared_to(before[id].position) > 0.25:
				changed_id = id
				moved = person
				break
		if changed_id > 0:
			break
	if changed_id <= 0:
		return "no visible resident moved with the advancing native world"
	# Let bounded interpolation catch up so the actual mesh position can be verified.
	await app.get_tree().create_timer(0.22).timeout
	var after: Dictionary = layer.state_for(changed_id)
	var check := _check_resident(world, moved, after)
	if not check.is_empty():
		return check
	if not is_finite(float(after.heading)) or not after.display_position.is_equal_approx(after.position):
		return "animated model did not settle on its native position"

	var view_snapshot: String = world.snapshot_json()
	if not await InputProbe._press(app, "FitDetail") or app.full_map:
		return "could not reach far 3D resident LOD through the header"
	await app.get_tree().create_timer(0.46).timeout
	counts = layer.render_diagnostics()
	if counts.characters != 0 or counts.markers != 4 or counts.nodes > 32 or world.snapshot_json() != view_snapshot:
		return "far camera did not show four batched markers safely: %s" % str(counts)

	var crowd: Array[Dictionary] = []
	for i in range(1000):
		var id := i + 1001
		@warning_ignore("integer_division")
		var p := Vector3(24 + i % 16, 0.8, 24 + (i / 16) % 16)
		var person := {"id":id, "species":SPECIES[i % 4], "tribe_id":1,
			"combat_duty":"guard" if i == 0 else "civilian"}
		crowd.append({"resident":person, "position":p, "detail":true, "focused":i == 0})
	layer.update_residents(crowd, 15.0)
	counts = layer.render_diagnostics()
	var guard: Dictionary = layer.state_for(1001)
	if int(counts.characters) != 192 or int(counts.markers) != 808 or counts.nodes > 32 or layer.active_ids.size() != 1000:
		return "crowd did not use bounded detailed models plus markers: %s" % str(counts)
	if not guard.get("focused", false) or not guard.get("guard", false) or int(counts.guard_badges) < 1:
		return "focused guard highlight did not survive dense batching"
	app._refresh()
	if layer.active_ids.size() != 4 or not layer.state_for(1001).is_empty() or world.snapshot_json() != view_snapshot:
		return "discarding the synthetic crowd did not restore the native roster"
	return ""

static func _check_resident(world: Object, person: Dictionary, visuals: Dictionary) -> String:
	var id := int(person.id)
	if visuals.is_empty():
		return "resident %d has no rendered state" % id
	var expected := Vector2(float(person.x), float(person.y))
	var position: Vector3 = visuals.position
	var tile: PackedInt32Array = world.tile_info(int(person.x), int(person.y))
	if Vector2(position.x, position.z).distance_to(expected) > 0.1 or tile.is_empty():
		return "resident %d rendered at the wrong world coordinates" % id
	# Terrain at painted fixture elevation 4 is above the base plane; the
	# specific Y value depends on the detailed renderer's height transform.
	if tile[1] == 4 and position.y <= 0:
		return "resident %d did not sit atop the elevated ground" % id
	return ""
