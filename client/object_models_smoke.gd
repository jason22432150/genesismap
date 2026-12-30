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
const CAMP_STONE := Vector2i(35, 30)
const CAMP_PLOT := Rect2i(36, 30, 2, 2)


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
	for spec: Array in [[FOOD, 1, 100], [WOOD, 2, 100], [STONE, 3, 100], [DEPLETED, 2, 12], [CAMP_STONE, 3, 12]]:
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
	# Native fixture painted elevation 4. V3 scales 0.48 per level;
	# retain independent exact surface offsets for either generation.
	var expected_surface := 2.22 if world.terrain_generation_code() == 2 else 0.82
	if layer.site_state(HOME).get("all_kinds", []) != ["camp"] or layer.site_state(CAMP).get("all_kinds", []) != ["camp"]:
		return "initial camp mesh does not match map"
	for spec: Array in [[FOOD, "food"], [WOOD, "wood"], [STONE, "stone"], [DEPLETED, "wood"]]:
		var state: Dictionary = layer.deposit_state(spec[0])
		if state.get("kind") != spec[1] or not bool(state.get("detail")) or not is_equal_approx(float(state.position.y), expected_surface):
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
	if not world.queue_tribe_harvest(second, DEPLETED.x, DEPLETED.y, 1, 12) \
			or not world.queue_tribe_harvest(second, CAMP_STONE.x, CAMP_STONE.y, 2, 12) or world.advance_ticks(1) != 1:
		return "apply local material/economy tick"
	if not world.queue_tribe_build_at(second, 0, CAMP_PLOT.position.x, CAMP_PLOT.position.y) or world.advance_ticks(1) != 1:
		return "place genuine separately anchored native settlement"
	app._refresh()
	var site: Dictionary = layer.site_state(HOME)
	if site.get("all_kinds", []) != ["camp", "settlement", "warehouse", "workshop"] \
			or site.get("kinds") != ["settlement"] or site.get("primary") != "settlement":
		return "historical facilities lost metadata or the model still draws several miniature buildings: %s" % [site]
	if layer.site_state(CAMP).get("all_kinds", []) != ["camp"]:
		return "separately placed settlement duplicated its model at camp"
	if world.tile_info(DEPLETED.x, DEPLETED.y)[2] != 0 or not layer.deposit_state(DEPLETED).is_empty():
		return "depleted native deposit model stayed visible"
	var display_positions: Array = site.model_positions
	var home_bounds: AABB = site.bounds
	var legacy_safe := AABB(Vector3(float(HOME.x) - 0.5, home_bounds.position.y, float(HOME.y) - 0.5), Vector3(1.0, 3.0, 1.0))
	var resource: Dictionary = layer.deposit_state(FOOD)
	if display_positions.size() != 1 or home_bounds.size.y < 2.0 or not legacy_safe.encloses(home_bounds) \
			or not bool(resource.get("shared_site")) or float(resource.model_position.z) <= home_bounds.end.z:
		return "historical building should fit its real tile and leave the independently visible resource lane"
	if app.occupied_buildings.has(HOME):
		return "historical facilities invented an explicit footprint"
	var followed := 0
	for inhabitant: Dictionary in app.ui_snapshot.residents:
		if Vector2i(int(inhabitant.x), int(inhabitant.y)) == HOME:
			followed = int(inhabitant.id)
			break
	if followed == 0:
		return "fixture requires one real resident on its legacy site"
	var follow_snapshot: String = world.snapshot_json()
	app.follow_id = followed
	app._refresh()
	var actors: Node3D = app.world_atlas.resident_layer
	var resident: Dictionary = actors.state_for(followed)
	# Godot's dummy renderer does not expose reliable MultiMesh transform
	# readback. Compare the exact position sent to either render backend.
	var focus_ring: Vector3 = resident.get("focus_ring_position", Vector3.ZERO)
	if focus_ring.y <= home_bounds.end.y or absf(float(resident.position.y) - expected_surface) > 0.0001 \
			or not bool(resident.detail) or world.snapshot_json() != follow_snapshot:
		return "legacy resident marker and ground mismatch: ring %s, roof %.3f, resident %s" % [focus_ring, home_bounds.end.y, str(resident)]
	app.follow_id = 0
	app._refresh()
	var modern: Dictionary = layer.building_state(CAMP_PLOT.end - Vector2i.ONE)
	if modern.get("rect") != CAMP_PLOT:
		return "renderer lost the actual separate foundation"
	var modern_bounds: AABB = modern.bounds
	if modern_bounds.size.x < 1.85 or modern_bounds.size.x > 2.0 or modern_bounds.size.z < 1.85 or modern_bounds.size.z > 2.0 \
			or modern_bounds.size.y < 2.20 or absf(modern_bounds.position.y - expected_surface) > 0.0001:
		return "a genuine 2×2 structure did not fill its native space or stand at the expected elevation: " + str(modern_bounds)
	await UI._mode(app, 0)
	UI._click(app, HOME)
	var labels := ["聚落", "倉庫", "工坊"] if app.chinese else ["Settlement", "Warehouse", "Workshop"]
	for label: String in labels:
		if not app.pick_label.text.contains(label) or not app.selection_card.summary_label.text.contains(label):
			return "site card lost its native shared facilities: " + app.pick_label.text
	if app.selection_card.title_label.text != ("部落共用據點" if app.chinese else "Shared tribal site"):
		return "prefab silhouette is not described as one shared site"
	var roof: Vector3 = site.transform * Vector3(0.04, 2.42 - (0.04 / 0.423) * 0.73, 0.071)
	var atlas: Control = app.world_atlas
	var screen: Vector2 = atlas.camera.unproject_position(roof) * atlas.size / Vector2(atlas.viewport.size).max(Vector2.ONE)
	await app.get_tree().process_frame
	var screen_global: Vector2 = atlas.get_global_transform_with_canvas() * screen
	var view: Vector2 = atlas._to_view(screen)
	if layer.tile_at_ray(atlas.camera.project_ray_origin(view), atlas.camera.project_ray_normal(view)) != HOME:
		return "precise principal roof geometry did not hit its original tile"
	UI._click(app, STONE)
	UI._mouse(app, screen_global, true)
	UI._mouse(app, screen_global, false)
	if app.selected != HOME or atlas.displayed_point != HOME:
		return "clicking the actual shared site selected a different tile"
	await _header(app, app.fit_detail_button)
	await app.get_tree().create_timer(0.46).timeout
	var coarse: Dictionary = layer.render_diagnostics()
	if atlas.zoom <= atlas.DETAIL_ZOOM or int(coarse.detailed_site_models) != 0 or int(coarse.coarse_sites) != 2 or int(coarse.resource_models) != 0:
		return "coarse all-world LOD did not retire close models"
	var far_site: Dictionary = layer.site_state(HOME)
	var far_modern: Dictionary = layer.building_state(CAMP_PLOT.position)
	if far_site.get("kinds") != ["settlement"] or far_modern.get("rect") != CAMP_PLOT:
		return "both kinds of buildings must preserve meaning after LOD switch"
	var far_bounds: AABB = far_site.bounds
	if absf(far_bounds.size.y - home_bounds.size.y) > 0.035:
		return "old structures change apparent height at far LOD"
	await _header(app, app.object_focus_button)
	if layer.site_state(HOME).get("kinds") != ["settlement"] or layer.deposit_state(FOOD).is_empty():
		return "return to close-up did not reload model layers"
	await UI._button(app, "Save")
	var snapshot: String = world.snapshot_json()
	await UI._button(app, "Load")
	if not app.full_map or world.snapshot_json() != snapshot:
		return "display-only model feature modified SQLite world payload"
	UI._click(app, HOME)
	await _header(app, app.object_focus_button)
	if layer.site_state(HOME).get("kinds") != ["settlement"] or layer.deposit_state(FOOD).is_empty() \
			or layer.building_state(CAMP_PLOT.position).get("rect") != CAMP_PLOT:
		return "native save reopen did not restore authored presentation"

	failure = _stress(layer)
	if not failure.is_empty():
		return failure
	app._refresh()
	print("GENESIS_OBJECT_MODELS_UI_OK")
	print("GENESIS_BUILDING_SCALE_UI_OK")
	return ""


static func _header(app: Control, button: Button) -> void:
	await app.get_tree().process_frame
	var point := button.get_global_rect().get_center()
	UI._mouse(app, point, true)
	UI._mouse(app, point, false)
	await app.get_tree().process_frame


static func _mesh_quality() -> String:
	var signatures: Array[PackedVector3Array] = []
	for kind: String in ["camp", "settlement", "warehouse", "workshop", "residence", "food", "wood", "stone"]:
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
		if Meshes.DOOR_HEIGHT.has(kind):
			var far := coarse.get_aabb()
			if float(Meshes.DOOR_HEIGHT[kind]) < 1.49 or aabb.size.y < 2.15 or absf(far.size.y - aabb.size.y) > 0.06:
				return "architectural proportions or LOD height differ from adult scale: " + kind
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
