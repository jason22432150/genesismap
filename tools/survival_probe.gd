extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var scene: Control = load("res://main.tscn").instantiate()
	root.add_child(scene)
	var world: Object = scene.get("world")
	if world == null or not world.set_player_mode(1) or not world.begin_survival_demo():
		_fail("missing demo")
		return
	var fixture: Dictionary = JSON.parse_string(world.view_json())
	if fixture.residents.size() != 4 or int(fixture.tick) != 1:
		_fail("demo did not create four species")
		return
	if world.queue_resident(2) or world.advance_ticks(1) != 0:
		_fail("editor exceeded permissions")
		return
	if not world.set_player_mode(0):
		_fail("observer cannot be selected")
		return
	var before: String = world.snapshot_json()
	if world.begin_survival_demo() or world.queue_resident_at(1, 4, 4) or world.edit_brush(4, 4, 0, 0, 6, 0).ok or world.undo_edit().ok or world.advance_ticks(101) != 0 or before != world.snapshot_json():
		_fail("observer mutation or excessive step")
		return
	var first: Array = fixture.residents
	for i in range(3):
		if world.advance_ticks(100) != 100:
			_fail("native time boundary")
			return
	var after: Dictionary = JSON.parse_string(world.view_json())
	if int(after.tick) != 301 or after.residents.is_empty():
		_fail("demo died too early or wrong tick")
		return
	var food_left := 0
	for p in [Vector2i(5,6),Vector2i(6,11),Vector2i(12,6),Vector2i(11,12)]:
		food_left += world.tile_info(p.x, p.y)[3]
	var moved := false
	for npc in after.residents:
		for old in first:
			if npc.id == old.id and (npc.x != old.x or npc.y != old.y):
				moved = true
	if food_left <= 0 or food_left >= 1600 or not moved:
		_fail("no witnessed movement and finite food consumption")
		return
	if not world.set_player_mode(2) or world.edit_brush(4, 4, 0, 0, 6, 0).ok or world.queue_resident_at(3, -1, 0) or not world.queue_resident_at(3, 8, 9):
		_fail("bounded God-mode authorization")
		return
	if world.advance_ticks(1) != 1:
		_fail("God mode could not step")
		return
	var events: Array = JSON.parse_string(world.last_events_json())
	if events.is_empty() or events.size() > 32 or int(events.back().tick) > 302:
		_fail("bounded event readout")
		return
	print("GENESIS_SURVIVAL_OK")
	quit(0)

func _fail(reason: String) -> void:
	push_error("GENESIS_SURVIVAL_FAIL: " + reason)
	quit(1)
