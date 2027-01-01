extends SceneTree
## Not shipped. GUI-side fixture is intentionally separate from the MCP protocol.
var scene
var dir: String
var seen := 0
func _initialize() -> void:
	call_deferred("_start")
func _start() -> void:
	dir = OS.get_environment("GENESIS_TEST_FIXTURE")
	if dir.is_empty(): quit(2); return
	scene = load("res://main.tscn").instantiate()
	scene.hud_preferences_override=dir.path_join("hud.cfg")
	scene.remembered_ai_profiles_override=dir.path_join("profiles.json")
	root.add_child(scene)
	await process_frame
	if scene.debug_mcp.listener != null: quit(3); return
	scene.tutorial_panel.skip.pressed.emit()
	scene.debug_mcp.toggle.button_pressed = true
	_pair()
func _pair() -> void:
	var f := FileAccess.open(dir.path_join("pair.new"), FileAccess.WRITE)
	f.store_string("%d:%s" % [scene.debug_mcp.listener.get_local_port(),scene.debug_mcp.token])
	f.close()
	DirAccess.rename_absolute(dir.path_join("pair.new"),dir.path_join("pair"))
func _process(_dt: float) -> bool:
	if scene == null or dir.is_empty(): return false
	var p := dir.path_join("cmd-"+str(seen))
	if not FileAccess.file_exists(p): return false
	var cmd := FileAccess.get_file_as_string(p)
	var server = scene.debug_mcp
	match cmd:
		"allow": server.prompt.confirmed.emit()
		"decline": server.prompt.canceled.emit()
		"human_editor", "human_god":
			var selected_role := 1 if cmd=="human_editor" else 2
			scene.mode_select.select(selected_role)
			scene.mode_select.item_selected.emit(selected_role)
		"change_seed": scene.seed_input.text="123"
		"wizard":
			var wizard = scene.ai_world_wizard
			wizard.open()
			wizard.scenario_pick.select(1)
			wizard.scenario_pick.item_selected.emit(1)
			for i in range(4): wizard.next.pressed.emit()
		"wizard_close": scene.ai_world_wizard.close()
		"off": server.toggle.button_pressed=false
		"on":
			server.toggle.button_pressed=true
			_pair()
		"end": quit(0)
	var f := FileAccess.open(dir.path_join("ack-"+str(seen)), FileAccess.WRITE)
	f.store_string("ok")
	f.close()
	seen += 1
	return false
