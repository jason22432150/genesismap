extends SceneTree
## Run once per launch with a shared, test-only HUD path; no user preferences or provider.
const IDS := ["observer","editor","god"]
const Preset = preload("res://local_ai_preset.gd")
var failures: Array[String] = []
func check(ok:bool, label:String) -> void:
	if not ok: failures.append(label)
func _initialize() -> void:
	call_deferred("_run")
func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size()!=4: quit(2); return
	var path:=args[0]
	var expected:=IDS.find(args[1])
	var action:=args[2]
	var next:=IDS.find(args[3])
	if not path.is_absolute_path() or expected<0 or next<0: quit(2); return
	var config:=ConfigFile.new()
	if action=="fresh" or action=="invalid":
		config.set_value("interface","font_size",23)
		config.set_value("test","untouched","preserve")
		if action=="invalid":config.set_value("interface","player_mode",7)
		check(config.save(path)==OK,"prepare fixture")
	var original:=FileAccess.get_file_as_bytes(path)
	var app = load("res://main.tscn").instantiate()
	app.hud_preferences_override=path
	app.tutorial_preferences_override=path+".tutorial"
	app.archive_override=path+".sqlite"
	app.remembered_ai_profiles_override=path+".profiles"
	app.local_ai_preset=Preset.parse("GENESIS_AI_DIALOGUE_MODE=false\nGENESIS_AI_LEARNING_MODE=true\nGENESIS_AI_LEARNING_LIMIT=24\n")
	if action=="deferred":
		app.local_ai_preset={}
		app.env_source_path_override=path+".fixture.env"
		var source:=FileAccess.open(app.env_source_path_override,FileAccess.WRITE)
		source.store_string("GENESIS_AI_DIALOGUE_MODE=false\nGENESIS_AI_LEARNING_MODE=true\nGENESIS_AI_LEARNING_LIMIT=24\n")
		for id in [1,2]:
			source.store_string("GENESIS_AI_PROFILE_%d=source%d\nGENESIS_AI_BASE_URL_%d=http://127.0.0.1:65534\nGENESIS_AI_MODEL_%d=model%d\nGENESIS_AI_LLAMA_CPP_%d=true\n" % [id,id,id,id,id,id])
		source.close()
		var row:={"id":"isolated","endpoint":"http://127.0.0.1:65534/v1/chat/completions","model":"fixture","tailnet":false,"llama":true}
		check(Preset.update_remembered(path+".deferred","isolated",row),"prepare remembered profile")
		app.remembered_ai_profiles_override=path+".deferred"
	root.add_child(app)
	await process_frame
	check(app.mode==expected and app.mode_select.selected==expected,"startup role/selector")
	check(app.paused and int(app.ui_snapshot.tick)==0,"paused launch")
	var learning:Dictionary=app._read_ai_status().learning
	check(learning.default_enabled==(expected==app.Mode.GOD),"God-only defaults applied under wrong authority")
	check(app.hud_font_size==23,"other HUD field")
	check(FileAccess.get_file_as_bytes(path)==original,"startup rewrote preferences")
	check(app.world.has_method("player_mode") and app.world.call("player_mode")==expected,"native role fidelity")
	check(not app._read_ai_status().get("profiles",[]).size(),"unexpected profile")
	if expected!=app.Mode.GOD:
		var before:String=app.world.snapshot_json()
		var why:String=app._pause_reason
		app.ai_world_wizard.open()
		check(not app.ai_world_wizard.visible and app.mode==expected and app._pause_reason==why and not app.message.is_empty(),"wizard elevated or mutated lower-role session")
		check(before==app.world.snapshot_json(),"denial changed world")
		app.ai_world_wizard.close()
	if action=="write" or action=="fresh":
		# A mode-only write must not replace unrelated changes made since launch.
		config.load(path)
		config.set_value("interface","font_size",29)
		config.save(path)
		app.mode_select.select(next)
		app.mode_select.item_selected.emit(next)
		config=ConfigFile.new()
		check(config.load(path)==OK and config.get_value("interface","player_mode","missing")==IDS[next],"explicit choice not saved")
		check(config.get_value("test","untouched","")=="preserve" and config.get_value("interface","font_size",0)==29,"mode-only write clobbered another preference")
		config.set_value("interface","font_size",23)
		check(config.save(path)==OK,"reset test fixture")
	if action=="readonly":
		var reg=app.debug_mcp.reg
		reg.lookup()
		check(reg.run("get",{"id":"Mode"}).ok,"MCP mode not readable")
		check(not reg.run("set",{"id":"Mode","value":2},true).ok,"MCP can write mode")
		check(app._enter_tutorial(),"practice did not open")
		app._tutorial_switch_mode(app.Mode.OBSERVER)
		app._leave_tutorial()
		check(app.mode==expected and FileAccess.get_file_as_bytes(path)==original,"practice changed real player preference")
	if action=="deferred":
		check(app.ai_panel._env_sources.is_empty() and app.local_ai_preset.is_empty(),"observer read privileged source data early")
		var first:=true
		for role in [app.Mode.GOD,app.Mode.OBSERVER,app.Mode.GOD]:
			app.mode_select.select(role)
			app.mode_select.item_selected.emit(role)
			if role==app.Mode.OBSERVER: continue
			var ai:Dictionary=app._read_ai_status()
			check(ai.profiles.size()==1 and ai.profiles[0].id=="isolated" and int(ai.profiles[0].requests)==0 and ai.agents.is_empty(),"remembered profile did not restore without inference")
			if first:
				first=false
				app.ai_panel.config_toggle.button_pressed=true
				check(app.ai_panel._env_source_picker.item_count==3 and app.ai_panel.profile_id.text=="source1" and app.ai_panel.model.text=="model1","first God did not expose source list and prefill")
				app.ai_panel.model.text="manual-draft"
				check(ai.learning.default_enabled and int(ai.learning.limit)==24,"first God did not apply defaults")
				check(app.world.set_ai_learning_defaults(false,12).is_empty(),"manual override")
			else:
				check(app.ai_panel.model.text=="manual-draft","God re-entry clobbered model draft")
				check(int(ai.learning.limit)==12,"unexpected learning settings")
		check(not app._read_ai_status().learning.default_enabled,"God re-entry overwrote manual settings")
	if action=="failure":
		app.hud_preferences_override=path+".missing/hud.cfg"
		app.mode_select.select(next)
		app.mode_select.item_selected.emit(next)
		check(app.mode==next and not app._hud_preferences_saved and not app.message.is_empty(),"failed save did not retain session/report failure")
	if not failures.is_empty():
		for label in failures:push_error(label)
		quit(1)
		return
	print("GENESIS_PLAYER_MODE_PREFERENCE_OK")
	quit(0)
