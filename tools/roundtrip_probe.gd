extends SceneTree
## Test-only driver, run in two separate OS processes against one temporary SQLite file.
## It loads the actual desktop scene, then uses its real native world object.
func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[0] in ["write", "read"]:
		_fail("expected write/read and a test database path")
		return
	var scene: Control = load("res://main.tscn").instantiate()
	root.add_child(scene)
	var world: Object = scene.get("world")
	if world == null:
		_fail("main scene did not load GenesisWorld")
		return
	var path := args[1]
	if args[0] == "write":
		# NEVER update a pre-existing database, even if this script is called by hand.
		if FileAccess.file_exists(path) or not world.set_player_mode(1) or not world.begin_world_sized(1729, 65, 70):
			_fail("expected fresh probe database and 65x70 world")
			return
		var one: Dictionary = world.edit_brush(31, 32, 0, 1, 3, 0)
		if not one.ok or world.tile_info(31, 32)[1] != 3 or not world.write_save(path).is_empty():
			_fail("first edit or save")
			return
		var two: Dictionary = world.edit_brush(31, 32, 0, 1, 5, 0)
		var res: Dictionary = world.deposit_brush(32, 32, 0, 2, 37, 100)
		if not two.ok or not res.ok or not world.set_player_mode(2) or not world.queue_resident(3):
			_fail("second generation edits")
			return
		if world.advance_ticks(1) != 1:
			_fail("advance one tick")
			return
		if not world.write_save(path).is_empty():
			_fail("second save")
			return
		print("GENESIS_EDIT_WRITE_OK")
	else:
		if not world.read_save(path, false).is_empty():
			_fail("fresh process could not open current save")
			return
		var info: PackedInt32Array = world.tile_info(32, 32)
		var snapshot: Dictionary = JSON.parse_string(world.snapshot_json())
		if info.size() != 4 or info[2] != 2 or info[3] != 37 or world.tile_info(31, 32)[1] != 5 or int(snapshot.width) != 65 or int(snapshot.height) != 70 or snapshot.entities.size() != 1:
			_fail("current generation values, bounds, or resident changed")
			return
		if not world.read_save(path, true).is_empty() or world.tile_info(31, 32)[1] != 3 or JSON.parse_string(world.snapshot_json()).entities.size() != 0:
			_fail("previous generation missing or mixed with current edits")
			return
		print("GENESIS_EDIT_REOPEN_OK")
	quit(0)

func _fail(reason: String) -> void:
	push_error("GENESIS_EDIT_ROUNDTRIP_FAIL: " + reason)
	quit(1)
