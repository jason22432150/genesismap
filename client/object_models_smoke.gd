extends RefCounted
## Booted through the real game scene and packaged launchers. Uses only
## scratch saves and actual native data, never an injected render snapshot.
const UI = preload("res://editor_smoke.gd")
const Meshes = preload("res://object_meshes.gd")
const Layer = preload("res://object_layer.gd")
const HOME := Vector2i(25, 25)
const CAMP := Vector2i(35, 31)
const FOOD := Vector2i(25, 25)
const WOOD := Vector2i(24, 25)
const STONE := Vector2i(26, 25)
const DEPLETED := Vector2i(34, 31)


static func exercise(app: Control) -> String:
	var failure := _mesh_quality()
	if not failure.is_empty():
		return failure
	var world: Object = app.world
	await UI._mode(app, 1)
	app.seed_input.text = "42"
	app.width_input.value = 64
	app.height_input.value = 64
	var ecology_default: bool = app.new_ecology_toggle.button_pressed
	app.new_ecology_toggle.set_pressed_no_signal(false)
	await UI._button(app, "Generate")
	app.new_ecology_toggle.set_pressed_no_signal(ecology_default)
	if world.map_size() != Vector2i(64, 64):
		return "object fixture Generate"
	if not world.edit_rect(18, 18, 42, 42, 0, 0, 0).ok or not world.edit_rect(18, 18, 42, 42, 1, 4, 0).ok:
		return "flatten object fixture"
	for spec: Array in [[FOOD, 1, 100], [WOOD, 2, 100], [STONE, 3, 100], [DEPLETED, 2, 12]]:
		if not world.deposit_brush(spec[0].x, spec[0].y, 0, spec[1], spec[2], 100).ok:
			return "native deposit fixture"
	await UI._mode(app, 2)
	if not world.queue_tribe(0, 3, HOME.x, HOME.y) or not world.queue_tribe(1, 3, CAMP.x, CAMP.y):
		return "found fixture tribes"
	if world.advance_ticks(1) != 1:
		return "advance to camps"
	app._refresh()
	var tribes: Array = app.ui_snapshot.tribes
	if tribes.size() != 2:
		return "two real native camps expected"
	var tribe := int(tribes[0].id)
	var second := int(tribes[1].id)
	await UI._mode(app, 0)
	UI._click(app, HOME)
	if not app.object_focus_button.visible:
		return "object close-up was not offered from the overview"
	await _header(app, app.object_focus_button)
	if app.full_map or app.world_atlas.zoom > 9.01 or app.world_atlas.center != Vector2(HOME):
		return "object close-up did not enter and focus 3D"
	var layer: Layer = app.world_atlas.object_layer
	if layer.site_state(HOME).get("all_kinds", []) != ["camp"] or layer.site_state(CAMP).get("all_kinds", []) != ["camp"]:
		return "initial camp mesh does not match map"
	for spec: Array in [[FOOD, "food"], [WOOD, "wood"], [STONE, "stone"], [DEPLETED, "wood"]]:
		var state: Dictionary = layer.deposit_state(spec[0])
		if state.get("kind") != spec[1] or not bool(state.get("detail")) or not is_equal_approx(float(state.position.y), 0.82):
			return "deposit type, height, or inspection: %s" % [spec]
	var rest_snapshot: String = world.snapshot_json()
	var stationary_uploads: Dictionary = layer.render_diagnostics()
	app._refresh()
	if layer.render_diagnostics() != stationary_uploads or world.snapshot_json() != rest_snapshot:
		return "read-only no-op refresh uploaded or changed static models"
	await UI._mode(app, 2)
	if not world.queue_tribe_harvest(tribe, WOOD.x, WOOD.y, 1, 12) or not world.queue_tribe_harvest(tribe, WOOD.x, WOOD.y, 1, 8) or not world.queue_tribe_harvest(tribe, STONE.x, STONE.y, 2, 12):
		return "harvest native building materials"
	for kind in 3:
		if not world.queue_tribe_build(tribe, kind):
			return "queue native building %d" % kind
	if not world.queue_tribe_harvest(second, DEPLETED.x, DEPLETED.y, 1, 12) or world.advance_ticks(1) != 1:
		return "apply economy tick"
	app._refresh()
	var site: Dictionary = layer.site_state(HOME)
	if site.get("all_kinds", []) != ["camp", "settlement", "warehouse", "workshop"] or site.get("kinds") != site.get("all_kinds"):
		return "constructed buildings did not get separate models: %s" % [site]
	if layer.site_state(CAMP).get("all_kinds", []) != ["camp"]:
		return "other tribe gained fictitious buildings"
	if world.tile_info(DEPLETED.x, DEPLETED.y)[2] != 0 or not layer.deposit_state(DEPLETED).is_empty():
		return "depleted native deposit model stayed visible"
	var display_positions: Array = site.model_positions
	if display_positions.size() != 4 or display_positions[0] == display_positions[1]:
		return "structures overlap or move outside native camp tile"
	for v: Vector3 in display_positions:
		if absf(v.x - HOME.x) >= 0.5 or absf(v.z - HOME.y) >= 0.5:
			return "structure center outside authoritative camp tile"
	await UI._mode(app, 0)
	UI._click(app, HOME)
	var labels := ["聚落", "倉庫", "工坊"] if app.chinese else ["Settlement", "Warehouse", "Workshop"]
	for label: String in labels:
		if not app.pick_label.text.contains(label):
			return "tile readout did not identify all built structures: " + app.pick_label.text
	var roof: Vector3 = display_positions[3] + Vector3(0.261, 0.723, -0.128) * 0.42
	var atlas: Control = app.world_atlas
	var screen: Vector2 = atlas.camera.unproject_position(roof) * atlas.size / Vector2(atlas.viewport.size).max(Vector2.ONE)
	await app.get_tree().process_frame
	var screen_global: Vector2 = atlas.get_global_transform_with_canvas() * screen
	var view: Vector2 = atlas._to_view(screen)
	if layer.tile_at_ray(atlas.camera.project_ray_origin(view), atlas.camera.project_ray_normal(view)) != HOME:
		return "precise workshop chimney geometry did not hit owning tile"
	UI._click(app, STONE)
	UI._mouse(app, screen_global, true)
	UI._mouse(app, screen_global, false)
	if app.selected != HOME or atlas.displayed_point != HOME:
		return "clicking the actual compound selected a different tile"
	await _header(app, app.fit_detail_button)
	var coarse: Dictionary = layer.render_diagnostics()
	if atlas.zoom <= atlas.DETAIL_ZOOM or int(coarse.detailed_site_models) != 0 or int(coarse.coarse_sites) != 2 or int(coarse.resource_models) != 0:
		return "coarse all-world LOD did not retire close models"
	await _header(app, app.object_focus_button)
	if layer.site_state(HOME).get("kinds", []).size() != 4 or layer.deposit_state(FOOD).is_empty():
		return "return to close-up did not reload model layers"
	await UI._button(app, "Save")
	var snapshot: String = world.snapshot_json()
	await UI._button(app, "Load")
	if not app.full_map or world.snapshot_json() != snapshot:
		return "display-only model feature modified SQLite world payload"
	UI._click(app, HOME)
	await _header(app, app.object_focus_button)
	if layer.site_state(HOME).get("kinds", []).size() != 4 or layer.deposit_state(FOOD).is_empty():
		return "native save re-open did not restore object presentation"

	failure = _stress(layer)
	if not failure.is_empty():
		return failure
	app._refresh()
	print("GENESIS_OBJECT_MODELS_UI_OK")
	return ""


static func _header(app: Control, button: Button) -> void:
	await app.get_tree().process_frame
	var point := button.get_global_rect().get_center()
	UI._mouse(app, point, true)
	UI._mouse(app, point, false)
	await app.get_tree().process_frame


static func _mesh_quality() -> String:
	var signatures: Array[PackedVector3Array] = []
	for kind: String in ["camp", "settlement", "warehouse", "workshop", "food", "wood", "stone"]:
		var mesh := Meshes.mesh_for(kind)
		if mesh == null or mesh != Meshes.mesh_for(kind) or mesh.get_surface_count() != 1:
			return "missing/cached object geometry: " + kind
		var coarse := Meshes.coarse_mesh_for(kind)
		if coarse == null or coarse == mesh or coarse.get_faces().size() > 180:
			return "missing or too costly distant object model: " + kind
		var aabb := mesh.get_aabb()
		var surfaces := mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array = surfaces[Mesh.ARRAY_VERTEX]
		if vertices.size() < 48 or vertices.size() > 1800 or vertices in signatures or aabb.size.y < 0.20 or aabb.position.y < -0.01:
			return "object not a bounded, distinctive 3D silhouette: " + kind
		signatures.append(vertices)
	return ""


static func _stress(live_layer: Layer) -> String:
	# Check a deliberately worst-case near window without mutating the sim.
	var test := Layer.new()
	live_layer.add_child(test)
	var resource_entries: Array[Dictionary] = []
	var site_entries: Array[Dictionary] = []
	var kinds := ["food", "wood", "stone"]
	for y in 48:
		for x in 48:
			var p := Vector2i(x, y)
			var distance := Vector2(p).distance_squared_to(Vector2(24, 24))
			resource_entries.append({"kind": kinds[(x + y) % 3], "tile": p, "position": Vector3(x, 0, y), "strength": 1000, "distance": distance})
			if site_entries.size() < 1000:
				site_entries.append({"camp": {"id": y * 48 + x + 1, "economy": {"settlement": true, "warehouse": true, "workshop": true}},
					"tile": p, "position": Vector3(x, 0, y), "detail": true, "distance": distance})
	test.update_deposits(resource_entries)
	test.update_sites(site_entries)
	var d: Dictionary = test.render_diagnostics()
	test.update_deposits(resource_entries)
	test.update_sites(site_entries)
	var stable: bool = test.render_diagnostics() == d
	test.free()
	if not stable or int(d.detailed_resources) != Layer.MAX_DETAILED_RESOURCES or int(d.coarse_resources) > Layer.MAX_COARSE_RESOURCES or int(d.detailed_site_models) > Layer.MAX_DETAILED_SITE_MODELS or int(d.batches) > 14 or int(d.sites) != 1000:
		return "object render caps or stable batch reuse: %s" % [d]
	return ""
