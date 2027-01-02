extends SceneTree
## Native building lifecycle and stale/unauthorized demolition rejection.
func _initialize() -> void:
	call_deferred("_run")

func fail(message: String) -> void:
	push_error(message)
	quit(1)

func _run() -> void:
	var app: Control = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	var world: Object = app.world
	if not world.has_method("preview_economic_demolition"):
		fail("building lifecycle bridge missing")
		return
	world.set_player_mode(2)
	if not world.begin_configured_playable_world(1,0,31,Vector2i(80,64),PackedInt32Array([0,1,2]),PackedInt32Array([8,8,8])):
		fail("new civilization unavailable")
		return
	for i in range(3): world.advance_ticks(12)
	# Earlier trade and worker movement now make every T36 structure unsafe to
	# remove. Assert those actual guard reasons, then advance the same real
	# world until workers vacate a structure; do not relax any demolition rule.
	var occupied: bool = false
	var warehouse_required: bool = false
	var blocked_snapshot: Dictionary = JSON.parse_string(world.view_json())
	for t: Dictionary in blocked_snapshot.tribes:
		for placement: Dictionary in t.economy.placed:
			var reason: String = world.preview_economic_demolition(int(t.id), int(placement.x), int(placement.y))
			occupied = occupied or reason == "occupied_structure"
			warehouse_required = warehouse_required or reason == "warehouse_required"
	if not occupied or not warehouse_required:
		fail("native occupied/required warehouse protection must be observed at T36")
		return
	world.advance_ticks(12)
	app._refresh()
	var snapshot: Dictionary = JSON.parse_string(world.view_json())
	var camp: Dictionary = snapshot.tribes[0]
	var conditions: Array = camp.industry.building_conditions
	if conditions.is_empty():
		fail("actual placed buildings have no condition")
		return
	if not app.tribes_panel._economic_summary(camp).contains("耐久") and not app.tribes_panel._economic_summary(camp).contains("Condition"):
		fail("building condition missing from existing panel")
		return
	var settlement: Dictionary = {}
	for p: Dictionary in camp.economy.placed:
		if p.building == "settlement": settlement = p
	if settlement.is_empty() or world.preview_economic_demolition(1,int(settlement.x),int(settlement.y)) != "protected_settlement":
		fail("central settlement protected")
		return
	var before: String = world.snapshot_json()
	world.set_player_mode(0)
	if world.demolish_economic_building(1,int(settlement.x),int(settlement.y),0,world.overview_revision()) != "unauthorized" or world.snapshot_json()!=before:
		fail("observer mutated building")
		return
	world.set_player_mode(2)
	if world.demolish_economic_building(1,int(settlement.x),int(settlement.y),0,world.overview_revision()-1)!="preview_changed" or world.snapshot_json()!=before:
		fail("stale confirmation mutated building")
		return
	var panel: Control = app.tribes_panel
	if not is_instance_valid(panel.get("demolition_dialog")):
		fail("actual confirmation UI missing")
		return
	var eligible: Dictionary = {}
	for tribe: Dictionary in snapshot.tribes:
		for placement: Dictionary in tribe.economy.placed:
			if world.preview_economic_demolition(int(tribe.id),int(placement.x),int(placement.y)).is_empty():
				eligible = {"tribe":int(tribe.id),"x":int(placement.x),"y":int(placement.y)}
				break
		if not eligible.is_empty(): break
	if eligible.is_empty():
		fail("fixture must contain one safely removable building")
		return
	app.selected = Vector2i(eligible.x,eligible.y)
	panel.tribe_id = eligible.tribe
	app._refresh()
	panel._demolition_preview()
	if not panel.demolition_dialog.visible:
		fail("valid building did not open confirmation")
		return
	var intact: String = world.snapshot_json()
	panel.demolition_dialog.hide()
	panel.demolition_key.clear()
	if world.snapshot_json() != intact:
		fail("opening/cancelling confirmation changed native world")
		return
	panel._demolition_preview()
	panel._demolition_commit()
	panel.demolition_dialog.hide()
	var changed: Dictionary = JSON.parse_string(world.view_json())
	for tribe: Dictionary in changed.tribes:
		if int(tribe.id) != eligible.tribe: continue
		for p: Dictionary in tribe.economy.placed:
			if int(p.x)==eligible.x and int(p.y)==eligible.y:
				fail("confirmed demolition did not remove actual building")
				return
	print("GENESIS_ECONOMIC_BUILDINGS_UI_PASS")
	quit()
