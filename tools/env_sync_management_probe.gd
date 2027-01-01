extends SceneTree
const Preset=preload("res://local_ai_preset.gd")
const HUD=preload("res://hud_smoke.gd")
var failures:=0
var port:="65534"
func _initialize():
	run.call_deferred()
func check(ok:bool,label:String):
	if not ok:
		failures+=1
		push_error("ENV_SYNC_FAIL: "+label)
func write(path:String,data:String):
	var f=FileAccess.open(path,FileAccess.WRITE)
	f.store_string(data)
	f.close()
func row(id:String,model:String)->Dictionary:
	return {"id":id,"endpoint":"http://127.0.0.1:"+port+"/v1/chat/completions","model":model,"tailnet":false,"llama":true}
func run():
	var args:=OS.get_cmdline_user_args()
	if not args.is_empty():port=args[0]
	var env="user://env-sync-probe.env"
	var memory="user://env-sync-memory.json"
	var raw="# preserve comment\nGENESIS_AI_PROFILE_2=new\nGENESIS_AI_BASE_URL_2=http://127.0.0.1:"+port+"\nGENESIS_AI_MODEL_2=fixture/new\nGENESIS_AI_LLAMA_CPP_2=true\nGENESIS_AI_UNLIMITED_2=true\n\nGENESIS_AI_DIALOGUE_MODE=true\n"
	if args.size()>1 and args[1]=="restart":
		var restart=load("res://main.tscn").instantiate()
		restart.local_ai_preset=Preset.read_file(env)
		restart.remembered_ai_profiles_override=memory
		restart.env_source_path_override=env
		root.add_child(restart)
		await process_frame
		check(restart._read_ai_status().profiles.size()==1 and restart._read_ai_status().profiles[0].id=="manual","actual second-process restart no resurrection")
		check(Preset.sources(restart.local_ai_preset).is_empty() and Preset.read_remembered(memory).profiles.size()==1,"restart retains source deletion and manual record")
		print("ENV_SYNC_RESTART failures=",failures)
		quit(1 if failures else 0)
		return
	write(env,raw)
	var old1=row("old-a","fixture/a")
	var old2=row("old-b","fixture/b")
	old1.unlimited=true
	old2.unlimited=true
	var manual=row("manual","fixture/manual")
	write(memory,JSON.stringify({"version":2,"profiles":[old1,old2,manual]}))
	var app=load("res://main.tscn").instantiate()
	app.local_ai_preset=Preset.parse(raw)
	app.remembered_ai_profiles_override=memory
	if "env_source_path_override" in app: app.env_source_path_override=env
	root.add_child(app)
	for i in range(8):await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	var remembered:Dictionary=Preset.read_remembered(memory)
	check(remembered.profiles==[manual],"valid env revokes absent legacy unlimited rows, preserves ambiguous manual")
	check(app._read_ai_status().profiles.size()==1 and app._read_ai_status().profiles[0].id=="manual","only manual native restored")
	app._show_hud_section("more")
	app._show_more_tab("ai")
	for i in range(8):await process_frame
	app.ai_panel.config_toggle.button_pressed=true
	app.ai_panel.refresh_controls()
	check(app.ai_panel.settings_box.visible,"open advanced AI controls")
	var panel=app.ai_panel
	panel.refresh()
	var selector=app.find_child("AIProfileSelection",true,false)
	var index:=-1
	for i in range(selector.item_count):
		if selector.get_item_metadata(i)=="new":index=i
	check(index>0,"unsaved new .env draft visible in managed selector")
	if index>0:
		selector.select(index)
		selector.item_selected.emit(index)
		check(not panel._management_edit.disabled and not panel._management_remove.disabled,"edit and remove enabled for env row")
		panel._management_edit.pressed.emit()
		check(panel.endpoint.text==row("new","fixture/new").endpoint and panel.model.text=="fixture/new" and not panel.profile_id.editable,"edit pre-fills exact keyless fields, fixes ID")
		panel.model.text="fixture/edited"
		panel.model.text_changed.emit(panel.model.text)
		panel.llama_cpp_compatibility.button_pressed=true
		panel.unlimited_local.button_pressed=true
		# Save requests a distinct human confirmation.
		app.find_child("AIProfileRemember",true,false).pressed.emit()
		var confirmation=app.find_child("AIProfileEditConfirm",true,false)
		check(confirmation!=null and confirmation.is_visible_in_tree(),"explicit edit confirmation visible: "+panel.profile_feedback.text)
		if confirmation!=null:
			confirmation.pressed.emit()
			var edited=FileAccess.get_file_as_string(env)
			check(edited.contains("GENESIS_AI_MODEL_2=fixture/edited") and edited.contains("# preserve comment") and edited.contains("GENESIS_AI_DIALOGUE_MODE=true"),"only target group updated, comments and globals kept")
			check(Preset.read_remembered(memory).profiles.any(func(v):return v.id=="new" and v.model=="fixture/edited" and v.get("source","")=="env"),"new explicit saved grant with provenance")
		panel.refresh()
		for i in range(selector.item_count):
			if selector.get_item_metadata(i)=="new":
				selector.select(i)
				selector.item_selected.emit(i)
		panel._management_remove.pressed.emit()
		app.find_child("AIProfileRemoveCancel",true,false).pressed.emit()
		check(FileAccess.get_file_as_string(env).contains("GENESIS_AI_PROFILE_2"),"cancel leaves source")
		panel._management_remove.pressed.emit()
		app.find_child("AIProfileRemoveConfirm",true,false).pressed.emit()
		check(Preset.read_file(env).status=="loaded" and Preset.sources(Preset.read_file(env)).is_empty(),"delete final source preserves valid settings")
		check(Preset.read_remembered(memory).profiles==[manual],"only selected memory removed")
		check(app._read_ai_status().profiles.size()==1 and app._read_ai_status().profiles[0].id=="manual","only selected native removed")
	# External edit, stale preview and invalid source are all non-destructive.
	var empty_raw:String=FileAccess.get_file_as_string(env)
	write(env,raw.replace("=new","=external").replace("fixture/new","fixture/external"))
	var stale:Dictionary=app.preview_env_refresh()
	check(not stale.has("error"),"valid external refresh preview")
	write(env,"GENESIS_AI_PROFILE_2=invalid")
	check(app.confirm_env_refresh(stale)=="preview_changed" and Preset.read_remembered(memory).profiles==[manual],"invalid externally modified file cannot commit old preview")
	check(app.preview_env_refresh().has("error"),"invalid file cannot auto clear")
	var external:String=raw.replace("=new","=external").replace("fixture/new","fixture/external")
	write(env,external)
	stale=app.preview_env_refresh()
	write(env,external.replace("fixture/external","fixture/revised"))
	check(app.confirm_env_refresh(stale)=="preview_changed","concurrent valid source change rejects old preview")
	panel._preview_env_refresh()
	check(panel._refresh_env_box.is_visible_in_tree(),"refresh presents explicit confirmation")
	app.find_child("AIProfileRefreshConfirm",true,false).pressed.emit()
	check(app._env_source_row("external").model=="fixture/revised" and app._read_ai_status().profiles.size()==1,"external source appears as draft; zero auto registration")
	panel.refresh()
	for i in range(selector.item_count):
		if selector.get_item_metadata(i)=="external":
			selector.select(i)
			selector.item_selected.emit(i)
	panel._management_edit.pressed.emit()
	app.find_child("AIProfileRemember",true,false).pressed.emit()
	app.find_child("AIProfileEditConfirm",true,false).pressed.emit()
	check(app._read_ai_status().profiles.size()==2 and Preset.read_remembered(memory).profiles.any(func(v):return v.id=="external" and v.get("source")=="env"),"finite source is saved with provenance")
	var registered:Dictionary=app.preview_env_refresh()
	write(env,empty_raw)
	check(app.confirm_env_refresh(registered)=="preview_changed","refresh ticket fails after external source removal")
	panel._preview_env_refresh()
	app.find_child("AIProfileRefreshConfirm",true,false).pressed.emit()
	check(app._read_ai_status().profiles.size()==1 and Preset.read_remembered(memory).profiles==[manual] and Preset.sources(app.local_ai_preset).is_empty(),"external deletion revokes only managed source and persists")
	# Legacy finite exact equality does not establish source ownership.
	var matching:String=raw.replace("=new","=manual").replace("fixture/new","fixture/manual")
	check(app._synchronized_env_rows([manual],Preset.parse(matching))==[manual],"legacy finite equality cannot prove provenance")
	check(app._synchronized_env_rows([manual],Preset.parse(empty_raw))==[manual],"legacy manual survives removed source")
	var collision:String=matching.replace("fixture/manual","fixture/source-conflict")
	write(env,collision)
	panel._preview_env_refresh()
	app.find_child("AIProfileRefreshConfirm",true,false).pressed.emit()
	check(app._read_ai_status().profiles.is_empty() and Preset.read_remembered(memory).profiles==[manual],"new source collision revokes live old identity but preserves ambiguous manual memory")
	# Both ordinary entry points must refuse altered identity or stale source file.
	panel._load_env_source(0)
	panel.model.text="fixture/other"
	panel.model.text_changed.emit(panel.model.text)
	panel.llama_cpp_compatibility.button_pressed=true
	app.find_child("AIProfileRemember",true,false).pressed.emit()
	check(app._read_ai_status().profiles.is_empty() and FileAccess.get_file_as_string(env)==collision,"ordinary source save cannot bypass managed edit")
	var wizard=app.ai_world_wizard
	wizard.open()
	for i in range(3):wizard.next.pressed.emit()
	wizard.model.text="fixture/other"
	wizard.model.text_changed.emit(wizard.model.text)
	wizard.llama.button_pressed=true
	wizard.find_child("WizardRememberProfile",true,false).pressed.emit()
	check(app._read_ai_status().profiles.is_empty() and Preset.read_remembered(memory).profiles==[manual],"wizard refuses altered source identity")
	wizard.close()
	panel._load_env_source(0)
	write(env,collision.replace("fixture/source-conflict","fixture/changed-outside"))
	app.find_child("AIProfileRemember",true,false).pressed.emit()
	check(app._read_ai_status().profiles.is_empty(),"ordinary save checks actual source at point of registration")
	wizard.open()
	for i in range(3):wizard.next.pressed.emit()
	wizard.find_child("WizardRememberProfile",true,false).pressed.emit()
	check(app._read_ai_status().profiles.is_empty(),"wizard checks actual source at point of registration")
	wizard.close()
	write(env,collision)
	panel._load_env_source(0)
	app.find_child("AIProfileRemember",true,false).pressed.emit()
	check(app._read_ai_status().profiles.is_empty() and Preset.read_remembered(memory).profiles==[manual],"remember collision requires explicit managed Edit")
	app.find_child("AIProfileSave",true,false).pressed.emit()
	check(app._read_ai_status().profiles.size()==1 and Preset.read_remembered(memory).profiles==[manual],"session-only initial source registration preserves manual memory")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(env))
	panel._preview_env_refresh()
	app.find_child("AIProfileRefreshConfirm",true,false).pressed.emit()
	check(app.local_ai_preset.status=="missing" and Preset.read_remembered(memory).profiles==[manual],"explicit missing refresh retains ambiguous manual")
	write(env,empty_raw)
	panel._preview_env_refresh()
	app.find_child("AIProfileRefreshConfirm",true,false).pressed.emit()
	check(Preset.read_remembered(memory).profiles==[manual] and Preset.sources(app.local_ai_preset).is_empty(),"removing colliding source preserves ambiguous manual for restart")
	check(Preset.parse("").status=="invalid","transient blank file cannot erase remembered sources")
	var no_globals:String=raw.replace("GENESIS_AI_DIALOGUE_MODE=true\n","")
	var deleted:Dictionary=Preset.source_replacement(no_globals,"new")
	check(not deleted.is_empty() and deleted.raw.contains("GENESIS_AI_DIALOGUE_MODE=true") and Preset.sources(deleted.preset).is_empty(),"final source deletion leaves explicit empty whitelist")
	# Exact bytes of unrelated settings retained; source CAS rejects mutation.
	var group:Dictionary=Preset.source_replacement(raw,"new",row("new","fixture/replaced"))
	check(not group.is_empty() and group.raw.contains("# preserve comment") and group.raw.contains("GENESIS_AI_DIALOGUE_MODE=true"),"target update preserves comments/preferences")
	check(not Preset.conditional_source_replace(env,raw,group.raw) and FileAccess.get_file_as_string(env)==empty_raw,"stale source raw bytes never overwritten")
	# File transaction rollback on a genuine native profile-limit failure.
	# All profiles are inert loopback registrations; no model request.
	write(env,raw)
	panel._preview_env_refresh()
	app.find_child("AIProfileRefreshConfirm",true,false).pressed.emit()
	for i in range(8):
		var fixture:=row("dummy-"+str(i),"fixture/inert")
		check(app.world.set_ai_profile_with_budget_mode(fixture.id,fixture.endpoint,fixture.model,false,false,true,false).is_empty(),"fill native profile capacity without requests")
	var prior_memory:=FileAccess.get_file_as_string(memory)
	var failed_ticket:Dictionary=app.preview_managed_ai_profile_removal("new")
	var candidate:=row("new","fixture/capacity-failure")
	check(not failed_ticket.has("error"),"draft edit preview exists at native capacity")
	if not failed_ticket.has("error"):
		check(not app.confirm_managed_ai_profile_edit(failed_ticket,candidate,false,false,true).is_empty(),"native capacity rejects new registration")
		check(FileAccess.get_file_as_string(env)==raw and FileAccess.get_file_as_string(memory)==prior_memory and app._read_ai_status().profiles.size()==8,"native failure rolls back exact source and memory")
	var batch:Dictionary={}
	for profile:Dictionary in app._read_ai_status().profiles:batch[profile.id]=app.world.ai_profile_remove_preview_json(profile.id)
	check(app.world.remove_ai_profiles_exact(JSON.stringify(batch)).is_empty(),"clear only isolated dummy profiles")
	# Verify real atomic source/remember write failures and symlink refusal.
	var fail_dir:="user://env-sync-write-fixtures"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(fail_dir))
	var fail_path:=fail_dir+"/source.env"
	var fail_memory:=fail_dir+"/remember.json"
	write(fail_path,raw)
	write(fail_memory,prior_memory)
	if OS.get_name()!="Windows":
		var dir:=DirAccess.open(fail_dir)
		var fixture_permissions:=FileAccess.get_unix_permissions(fail_dir)
		check(dir.create_link(ProjectSettings.globalize_path(fail_path),ProjectSettings.globalize_path(fail_dir+"/link.env"))==OK,"isolated symlink fixture")
		check(Preset.source_snapshot(fail_dir+"/link.env").status=="invalid" and not Preset.conditional_source_replace(fail_dir+"/link.env",raw,group.raw),"source symlink refused")
		DirAccess.remove_absolute(ProjectSettings.globalize_path(fail_dir+"/link.env"))
		var lock_ok:=FileAccess.set_unix_permissions(fail_dir,FileAccess.UNIX_READ_OWNER|FileAccess.UNIX_EXECUTE_OWNER)==OK
		check(lock_ok,"isolated directory write failure established")
		if lock_ok:
			check(not Preset.conditional_source_replace(fail_path,raw,group.raw) and FileAccess.get_file_as_string(fail_path)==raw,"cannot write source fixture, exact original preserved")
			app.remembered_ai_profiles_override=fail_memory
			var write_ticket:Dictionary=app.preview_managed_ai_profile_removal("new")
			check(not write_ticket.has("error"),"memory failure edit preview")
			if not write_ticket.has("error"):
				check(app.confirm_managed_ai_profile_edit(write_ticket,candidate,false,false,true)=="memory_write_failed" and FileAccess.get_file_as_string(env)==raw and FileAccess.get_file_as_string(fail_memory)==prior_memory,"memory write failure restores source and leaves native unregistered")
			app.remembered_ai_profiles_override=memory
			FileAccess.set_unix_permissions(fail_dir,fixture_permissions)
	for p in [fail_path,fail_memory,fail_dir]:DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	write(env,empty_raw)
	panel._preview_env_refresh()
	app.find_child("AIProfileRefreshConfirm",true,false).pressed.emit()
	check(Preset.sources(app.local_ai_preset).is_empty() and Preset.read_remembered(memory).profiles==[manual],"restore isolated empty-source state for restart regression")
	app.debug_mcp.reg.lookup()
	for id in ["AIProfileEdit","AIProfileEditConfirm","AIProfileEditCancel","AIProfileForget","AIProfileRemoveConfirm","AIProfileRefreshSources","AIProfileRefreshConfirm","AIProfileRefreshCancel"]:
		check(app.debug_mcp.reg.types.get(id)=="human_only" and not app.debug_mcp.reg.run("invoke",{"id":id}).ok,"human-only "+id)
	if args.size()<2:
		for p in [env,memory]: DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	print("ENV_SYNC_MANAGEMENT failures=",failures)
	quit(1 if failures else 0)
