extends RefCounted
## Actual main scene: deterministic new-world ecology, use -> stump -> sapling,
## real built housing and strictly virtual equipment in finite native inventory.
const UI = preload("res://editor_smoke.gd")
const View = preload("res://ecology_view.gd")
const NEIGHBORS := [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]

static func exercise(app: Control) -> String:
	var world: Object = app.world
	await UI._mode(app, 1)
	app.seed_input.text = "17"
	app.width_input.value = 96
	app.height_input.value = 96
	app.new_ecology_toggle.set_pressed_no_signal(true)
	await UI._button(app, "Generate")
	if not world.ecology_enabled() or world.map_size() != Vector2i(96, 96):
		return "new-world UI did not create enabled native ecology"
	var sources := _sources(world)
	if not sources.has(View.Kind.FRUIT) or not sources.has(View.Kind.WILDLIFE) or not sources.has(View.Kind.STONE):
		return "seeded ecology did not provide fruit, wildlife and finite stone"
	var tree: Vector2i = sources.get(View.Kind.TREE, Vector2i(-1, -1))
	var home := _home(world, tree)
	if home.x < 0:
		return "no available ecology tree fixture with clear adjacent building land"
	var before: String = world.snapshot_json()
	app._focus_detail(tree)
	await app.get_tree().process_frame
	var layer = app.world_atlas.object_layer
	if layer.source_state(tree).get("kind") != "tree" or not app.pick_label.text.contains("24"):
		return "standing tree or finite yield not present in real 3D/readout: " + app.pick_label.text
	if world.snapshot_json() != before:
		return "looking at generated ecology advanced or changed native state"
	await UI._mode(app, 2)
	if not world.queue_tribe(0, 8, home.x, home.y) or world.advance_ticks(1) != 1:
		return "ecology fixture could not found an actual neighbor tribe"
	app._refresh()
	if app.ui_snapshot.tribes.size() != 1:
		return "native ecology fixture lost the tribe"
	var tribe := int(app.ui_snapshot.tribes[0].id)
	if not world.queue_tribe_harvest(tribe, tree.x, tree.y, 1, 12) or not world.queue_tribe_harvest(tribe, tree.x, tree.y, 1, 12) or world.advance_ticks(1) != 1:
		return "native tree could not be harvested into real wood stock"
	app._focus_detail(tree)
	var stump: PackedInt32Array = world.tile_ecology(tree.x, tree.y)
	if stump.size() != View.STRIDE or stump[1] != View.Phase.RECOVERING or stump[2] != 0 or layer.source_state(tree).get("kind") != "stump":
		return "yield did not exhaust into a visible recovering stump: %s" % [stump]
	if int(app.ui_snapshot.tribes[0].economy.stock.wood) != 24:
		return "wood gathering did not transfer exactly 24 finite portions"
	await UI._button(app, "Save")
	await UI._button(app, "Load")
	if world.tile_ecology(tree.x, tree.y) != stump:
		return "actual save/reopen lost the tree's exact remaining cooldown"
	if not _advance(world, stump[4]):
		return "cannot advance to real sapling phase"
	app._focus_detail(tree)
	var growing: PackedInt32Array = world.tile_ecology(tree.x, tree.y)
	if growing.size() != View.STRIDE or growing[1] != View.Phase.GROWING or growing[2] != 0 or layer.source_state(tree).get("kind") != "sapling":
		return "stump did not become an actual sapling with no yield"
	if not _advance(world, growing[4]):
		return "cannot advance to mature tree"
	app._focus_detail(tree)
	var mature: PackedInt32Array = world.tile_ecology(tree.x, tree.y)
	if mature.size() != View.STRIDE or mature[1] != View.Phase.AVAILABLE or mature[2] <= 0 or mature[2] > mature[3] or layer.source_state(tree).get("kind") != "tree":
		return "nature did not regain a bounded mature tree: %s" % [mature]

	var failure := await _autonomy(app)
	await UI._mode(app, 0)
	if failure.is_empty():
		print("GENESIS_RENEWABLE_ECOLOGY_UI_OK")
	return failure

static func _home(world: Object, tree: Vector2i) -> Vector2i:
	if tree.x < 0:
		return tree
	for d: Vector2i in NEIGHBORS:
		var p := tree + d
		var info: PackedInt32Array = world.tile_info(p.x, p.y)
		var ecology: PackedInt32Array = world.tile_ecology(p.x, p.y)
		if info.size() == 4 and info[0] != 3 and info[2] == 0 and ecology.is_empty():
			return p
	return Vector2i(-1,-1)

static func _sources(world: Object) -> Dictionary:
	var kinds := {}
	var side: int = world.chunk_side()
	var size: Vector2i = world.map_size()
	for cy in ceili(float(size.y) / side):
		for cx in ceili(float(size.x) / side):
			var chunk: PackedInt32Array = world.ecology_chunk(cx, cy)
			var w := mini(side, size.x - cx * side)
			for i in range(0, chunk.size(), View.STRIDE):
				if chunk[i] <= 0 or chunk[i + 1] != View.Phase.AVAILABLE or kinds.has(chunk[i]):
					continue
				@warning_ignore("integer_division")
				var cell := i / View.STRIDE
				@warning_ignore("integer_division")
				var tile := Vector2i(cx * side + cell % w, cy * side + cell / w)
				if chunk[i] != View.Kind.TREE or _home(world, tile).x >= 0:
					kinds[chunk[i]] = tile
	return kinds

static func _advance(world: Object, ticks: int) -> bool:
	if ticks <= 0 or ticks > 700:
		return false
	while ticks > 0:
		var batch := mini(100, ticks)
		if world.advance_ticks(batch) != batch:
			return false
		ticks -= batch
	return true

static func _autonomy(app: Control) -> String:
	var world: Object = app.world
	await UI._mode(app, 1)
	await UI._button(app, "EcologyDemo")
	if app.mode != app.Mode.EDITOR or not app.paused or app.full_map or not world.ecology_enabled() or world.map_size() != Vector2i(96, 96):
		return "actual ecology demo did not retain paused Editor beside its natural camp"
	await UI._mode(app, app.Mode.OBSERVER)
	if app.mode != app.Mode.OBSERVER:
		return "explicit ecology playback mode switch failed"
	var snapshot: Dictionary = JSON.parse_string(world.view_json())
	var initial: Dictionary = JSON.parse_string(world.snapshot_json())
	if snapshot.tribes.is_empty() or not snapshot.tribes[0].economy.get("placed", []).is_empty() or not initial.get("edits", []).is_empty():
		return "ecology demo started with author-placed resources or prebuilt housing"
	var success := false
	for _i in 100:
		if world.advance_ticks(8) != 8:
			return "native autonomy time"
		snapshot = JSON.parse_string(world.view_json())
		var economy: Dictionary = snapshot.tribes[0].economy
		var equipment: Dictionary = economy.get("equipment", {})
		if int(equipment.get("work_kits", 0)) > 0 and int(equipment.get("guard_kits", 0)) > 0:
			success = true
			break
	if not success:
		return "autonomous workshop produced no real kit counters"
	app._refresh()
	var tribe: Dictionary = app.ui_snapshot.tribes[0]
	var economy: Dictionary = tribe.economy
	var equipment: Dictionary = economy.get("equipment", {})
	if int(tribe.get("lodging_capacity", 0)) != 20 or int(economy.get("lodging_used", 0)) > 20 or int(equipment.get("work_kits", 0)) + int(equipment.get("guard_kits", 0)) > 12:
		return "housing or workshop capacity not obeyed"
	var expected := ["settlement", "workshop"]
	for plot: Dictionary in economy.get("placed", []):
		expected.erase(str(plot.building))
	if not expected.is_empty() or app.occupied_buildings.size() < 8 or snapshot.residents.is_empty():
		return "residents did not build actual habitat/workshop placements safely"
	if not app.tribes_panel.view.text.contains("巡守裝備" if app.chinese else "Guard gear"):
		return "the tribe panel did not display actual virtual equipment"
	return ""
