extends SceneTree
var failures := 0
func _initialize() -> void:
	call_deferred("_run")
func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error(label)
func _run() -> void:
	var p = load("res://local_ai_preset.gd")
	var f := "user://remove-probe.json"
	var port := OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "65534"
	var a := {"id":"first","model":"fixture/a","endpoint":"http://127.0.0.1:"+port+"/v1/chat/completions","tailnet":false,"llama":true}
	var b := a.duplicate()
	b.id = "second"
	b.model = "fixture/b"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	check(p.update_remembered(f,a.id,a) and p.update_remembered(f,b.id,b),"create exact rows")
	if not p.has_method("conditional_remembered_replace"):
		check(false,"missing conditional remembered mutation")
	else:
		check(not p.conditional_remembered_replace(f,a.id,b,{}),"stale row must reject")
		check(p.read_remembered(f).profiles.size()==2,"stale preserves both")
		check(p.conditional_remembered_replace(f,a.id,a,{}),"delete exact row")
		check(p.read_remembered(f).profiles==[b],"only other alias remains")
		check(not p.conditional_remembered_replace(f,a.id,a,{}),"double removal rejected")
		check(p.conditional_remembered_replace(f,a.id,{},a),"precise rollback")
		check(p.read_remembered(f).profiles.has(a) and p.read_remembered(f).profiles.has(b),"rollback only intended row")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	var app=load("res://main.tscn").instantiate()
	app.local_ai_preset={"status":"missing"}
	app.remembered_ai_profiles_override=f
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	check(p.update_remembered(f,a.id,a) and p.update_remembered(f,b.id,b),"persist two absent profile fixtures")
	var ticket: Dictionary=app.preview_managed_ai_profile_removal(a.id)
	check(not ticket.has("error") and not ticket.get("preview",{}).get("ok",true),"persisted-only identity preview")
	if not ticket.has("error"):
		var updated:=a.duplicate()
		updated.model="fixture/different"
		check(p.update_remembered(f,a.id,updated),"change absent persisted row")
		check(app.confirm_managed_ai_profile_removal(ticket)=="preview_changed" and p.read_remembered(f).profiles.size()==2 and p.read_remembered(f).profiles.has(updated) and p.read_remembered(f).profiles.has(b),"changed absent persisted identity rejected")
		check(p.update_remembered(f,a.id,a),"restore absent fixture")
		ticket=app.preview_managed_ai_profile_removal(a.id)
		check(app.world.set_ai_profile_with_budget_mode(a.id,a.endpoint,a.model,false,false,true,false).is_empty(),"register previously absent native alias")
		check(app.confirm_managed_ai_profile_removal(ticket)=="preview_changed" and p.read_remembered(f).profiles.size()==2 and p.read_remembered(f).profiles.has(a) and p.read_remembered(f).profiles.has(b) and app._read_ai_status().profiles.size()==1,"recreated native alias rejected")
		var raw: String=app.world.ai_profile_remove_preview_json(a.id)
		check(app.world.remove_ai_profile(a.id,raw).is_empty(),"remove fixture native alias")
		ticket=app.preview_managed_ai_profile_removal(a.id)
		check(app.confirm_managed_ai_profile_removal(ticket).is_empty() and p.read_remembered(f).profiles==[b] and app._read_ai_status().profiles.is_empty(),"persisted-only removal does not recreate native alias")
		var grant:=a.duplicate()
		grant.unlimited=true
		check(p.update_remembered(f,a.id,grant),"legacy matching grant fixture")
		check(p.read_remembered(f).profiles.size()==2 and p.read_remembered(f).profiles.has(grant),"missing .env does not silently delete old grant")
		var former:Dictionary=app.preview_managed_ai_profile_removal(a.id)
		check(not former.has("error") and app.confirm_managed_ai_profile_removal(former).is_empty() and p.read_remembered(f).profiles==[b],"explicit removal of former source even if .env missing")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(f))
	print("PROFILE_REMOVE_STORAGE failures=",failures)
	quit(1 if failures else 0)
