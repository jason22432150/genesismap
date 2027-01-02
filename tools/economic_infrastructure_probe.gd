extends SceneTree
## Verify native road contract and bounded map presentation, independent of model.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var app: Control = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	var world: Object = app.world
	world.set_player_mode(2)
	world.begin_ecology_world(88, 32, 24)
	var view: Dictionary = JSON.parse_string(world.view_json())
	if not view.get("roads") is Array:
		push_error("native road list missing")
		quit(1)
		return
	# Synthetic adjacent geometry isolates renderer from the deterministic native
	# economy fixture (native construction and save replay are tested in Rust).
	var roads: Array = [{"position":[8,8]},{"position":[9,8]}]
	var structures: Array[Dictionary] = []
	app.world_atlas.redraw(world, [], [], structures, 0, {}, roads)
	var mesh: ImmediateMesh = app.world_atlas.get("_road_mesh")
	if mesh == null or mesh.get_surface_count() != 1:
		push_error("road geometry missing")
		quit(1)
		return
	app.overview.redraw(world, Vector2i(-1,-1), [], [], {}, roads)
	if app.overview.get("_roads").size() != 2:
		push_error("overview road markers missing")
		quit(1)
		return
	app.world_atlas.redraw(world, [], [], structures, 0, {}, [])
	app.overview.redraw(world, Vector2i(-1,-1), [], [], {}, [])
	if mesh.get_surface_count() != 0 or not app.overview.get("_roads").is_empty():
		push_error("stale road geometry after removal")
		quit(1)
		return
	if not world.has_method("set_economic_crop"):
		push_error("native crop settings missing")
		quit(1)
		return
	if not world.begin_configured_playable_world(1, 0, 31, Vector2i(80,64), PackedInt32Array([0,1,2]), PackedInt32Array([8,8,8])):
		push_error("new civilization world missing")
		quit(1)
		return
	app._refresh()
	var panel: Control = app.tribes_panel
	if not is_instance_valid(panel.get("crop_mode")):
		push_error("crop settings panel missing")
		quit(1)
		return
	panel.crop_mode.select(4)
	panel.crop_seed.value = 1
	panel.crop_cycles.value = 3
	panel.crop_harvest.value = 7
	panel._crop_apply()
	var crop_view: Dictionary = JSON.parse_string(world.view_json())
	var plan: Dictionary = crop_view.tribes[0].industry.crop_plan
	if plan.kind != "custom" or int(plan.seed_food) != 1 or int(plan.harvest_food) != 7:
		push_error("UI did not persist native crop plan")
		quit(1)
		return
	world.set_player_mode(0)
	if world.set_economic_crop(1,3,1,3,7):
		push_error("observer must not change crop plan")
		quit(1)
		return
	world.set_player_mode(2)
	if world.set_economic_crop(1,3,1,3,50):
		push_error("unbalanced crop must be rejected")
		quit(1)
		return
	print("GENESIS_ECONOMIC_INFRASTRUCTURE_UI_PASS")
	quit()
