extends SceneTree
## Native Godot↔Rust end-to-end fixture; both live worlds and SQLite use test-only data.
func _initialize() -> void:
	call_deferred("_run")

func _tribes(world: Object) -> Array:
	return JSON.parse_string(world.view_json()).tribes

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or FileAccess.file_exists(args[0]):
		_fail("expected a fresh test database")
		return
	var scene: Control = load("res://main.tscn").instantiate()
	root.add_child(scene)
	var world: Object = scene.get("world")
	if world == null or not world.set_player_mode(1) or not world.begin_tribal_demo():
		_fail("tribal demo unavailable")
		return
	var initial := _tribes(world)
	if initial.size() != 2 or initial[0].members != 20 or initial[1].members != 20 or initial[0].id == initial[1].id:
		_fail("two independent founders")
		return
	var left := int(initial[0].id)
	var right := int(initial[1].id)
	if not world.set_player_mode(0):
		_fail("observer mode unavailable")
		return
	var before: String = world.snapshot_json()
	if world.begin_tribal_demo() or world.queue_tribe(1, 20, 4, 4) or world.request_nation(left) or world.queue_tribe_trade(left, right, 1, 2, 2, 1) or world.snapshot_json() != before:
		_fail("observer authorized tribal control")
		return
	var nations := 0
	var has_craft := false
	for step in range(9):
		if world.advance_ticks(20) != 20:
			_fail("cannot observe simulated turns")
			return
		nations = 0
		for tribe in _tribes(world):
			if tribe.economy.nation != null:
				nations += 1
			if int(tribe.economy.stock.planks) > 0:
				has_craft = true
		if nations == 2 and has_craft:
			break
	if nations != 2 or not has_craft:
		_fail("no two autonomous settlements/warehouses/nations and craft: %s" % str(_tribes(world)))
		return
	if not world.set_player_mode(2) or world.queue_tribe_trade(left, left, 1, 1, 2, 1) or world.queue_tribe(1, 0, 7, 8):
		_fail("invalid God-mode payload accepted")
		return
	var live := _tribes(world)
	if not world.set_tribe_policy(left, 1) or world.advance_ticks(1) != 1:
		_fail("typed policy command could not run")
		return
	if _tribes(world)[0].economy.nation == null or _tribes(world)[0].economy.nation.policy != "craft":
		_fail("policy absent after commit")
		return
	var snapshot: String = world.snapshot_json()
	if not world.write_save(args[0]).is_empty() or not world.begin_tribal_demo() or world.snapshot_json() == snapshot:
		_fail("write or reset failed")
		return
	if not world.read_save(args[0], false).is_empty() or world.snapshot_json() != snapshot:
		_fail("tribe or province persistence failed")
		return
	if live[0].id != _tribes(world)[0].id:
		_fail("stable tribe ID changed")
		return
	print("GENESIS_TRIBES_OK")
	quit(0)

func _fail(reason: String) -> void:
	push_error("GENESIS_TRIBES_FAIL: " + reason)
	quit(1)
