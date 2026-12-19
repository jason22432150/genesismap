extends SceneTree
## Native documented journey in one world: edit, diplomacy, abstract grid contact,
## change combat setting, save and reopen. Separate Godot smoke clicks the UI.
func _initialize() -> void:
	call_deferred("_run")

func _view(world: Object) -> Dictionary:
	return JSON.parse_string(world.view_json())

func _status(world:Object) -> String:
	var pair: Array = _view(world).relations
	return "neutral" if pair.is_empty() else str(pair[0].status)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or FileAccess.file_exists(args[0]):
		_fail("expected fresh preview scratch DB")
		return
	var scene: Control = load("res://main.tscn").instantiate()
	root.add_child(scene)
	var world: Object = scene.get("world")
	if world == null or not world.set_player_mode(1) or not world.begin_playable_demo():
		_fail("missing playable world")
		return
	var initial: Dictionary = _view(world)
	if world.map_size()!=Vector2i(512,512) or initial.tribes.size()!=2 or initial.residents.size()!=40:
		_fail("demo dimensions or population")
		return
	if not world.edit_brush(64,64,1,1,6,0).ok or world.tile_info(64,64)[1]!=6:
		_fail("editing the active demo world")
		return
	if not world.set_player_mode(0) or world.queue_diplomacy(1,2,0) or world.set_combat_enabled(false):
		_fail("observer authorized an action")
		return
	if not world.set_player_mode(2) or world.queue_diplomacy(1,1,0) or not world.queue_diplomacy(1,2,0):
		_fail("God pact scope")
		return
	if world.advance_ticks(1)!=1 or _status(world)!="allied":
		_fail("pact did not become an alliance")
		return
	if not world.queue_diplomacy(1,2,2) or world.advance_ticks(1)!=1 or _status(world)!="allied":
		_fail("early betrayal bypassed negotiation cooldown")
		return
	if world.advance_ticks(60)!=60 or not world.queue_diplomacy(1,2,2) or world.advance_ticks(1)!=1 or _status(world)!="hostile":
		_fail("cooled betrayal did not change status")
		return
	var contacts := false
	for i in range(70):
		if world.advance_ticks(4)!=4:
			_fail("active simulation did not progress")
			return
		for e in JSON.parse_string(world.last_events_json()):
			if e.kind.type=="combat" and e.kind.event.type in ["engaged","withdrew","clash"]:
				contacts = true
		if contacts:
			break
	if not contacts:
		_fail("no observed hostile contact among existing adult guards")
		return
	if world.tile_info(64,64)[1]!=6 or _view(world).residents.size()>1000:
		_fail("abstract conflict modified edited terrain or violated population cap")
		return
	if not world.set_combat_enabled(false) or world.advance_ticks(1)!=1 or _view(world).combat_enabled:
		_fail("combat opt-out did not take effect")
		return
	var saved: String=world.snapshot_json()
	if not world.write_save(args[0]).is_empty() or not world.begin_playable_demo():
		_fail("snapshot write or presenter reset")
		return
	if not world.read_save(args[0],false).is_empty() or world.snapshot_json()!=saved:
		_fail("versioned world did not restore exactly")
		return
	print("GENESIS_PLAYABLE_NATIVE_OK")
	quit(0)

func _fail(reason: String) -> void:
	push_error("GENESIS_PLAYABLE_NATIVE_FAIL: " + reason)
	quit(1)
