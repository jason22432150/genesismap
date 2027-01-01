extends SceneTree
## Synthetic .env sources; no model API or real local values are accessed.
var app:Control
var failures:Array[String]=[]
var checks:=0
func _initialize() -> void:run.call_deferred()
func check(ok:bool,why:String) -> void:
	checks+=1
	if not ok:failures.append(why)
func settle() -> void:
	for i in range(12):await process_frame
func choose(field:OptionButton,id:String) -> bool:
	for i in field.item_count:
		if str(field.get_item_metadata(i))==id:
			field.select(i)
			field.item_selected.emit(i)
			return true
	return false
func run() -> void:
	root.size=Vector2i(1120,720)
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://multi-env-wizard.cfg"
	app.remembered_ai_profiles_override="user://empty-multi-env-wizard.json"
	var a={"status":"loaded","profile":"fixture-a","base":"http://127.0.0.1:65533","model":"fixture-model-a","llama":true}
	var b={"status":"loaded","profile":"fixture-b","base":"http://127.0.0.1:65534","model":"fixture-model-b","llama":false}
	var args:=OS.get_cmdline_user_args()
	if args.size()==2:
		a.base="http://127.0.0.1:"+args[0]
		b.base="http://127.0.0.1:"+args[1]
	app.local_ai_preset=a.duplicate()
	app.local_ai_preset.sources=[a,b]
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	var w=app.ai_world_wizard
	w.open()
	w.next.pressed.emit()
	w.next.pressed.emit()
	w.next.pressed.emit()
	await settle()
	var source=w.find_child("WizardEnvSource",true,false) as OptionButton
	check(source!=null,"missing multi-source dropdown in connections")
	if source==null:_finish();return
	check(w.step==3 and source.visible and source.item_count==2 and source.selected==0,"wrong first source default")
	check(w.alias.text==a.profile and w.address.text==a.base and w.model.text==a.model and w.llama.button_pressed,"first source not prefilled")
	check(app._read_ai_status().profiles.is_empty(),"source draft created a profile")
	w.unlimited_local.button_pressed=true
	w.requires_key.set_pressed_no_signal(true)
	w.tailnet.set_pressed_no_signal(true)
	w.key.text="fixture-only-key"
	w.catalog.add_item("obsolete-model")
	w._tested_models=["obsolete-model"]
	var previous_rev:int=w._draft_rev
	source.select(1)
	source.item_selected.emit(1)
	await settle()
	check(w.alias.text==b.profile and w.address.text==b.base and w.model.text==b.model and not w.llama.button_pressed,"second source not prefilled")
	check(w.key.text.is_empty() and not w.key.editable and not w.requires_key.button_pressed and not w.tailnet.button_pressed and not w.unlimited_local.button_pressed,"source switch retained authorization")
	check(w.catalog.item_count==0 and w._tested_models.is_empty() and w._draft_rev>previous_rev,"source switch retained catalog or draft revision")
	check(app._read_ai_status().profiles.is_empty(),"source selection auto saved")
	w.save_button.pressed.emit()
	await settle()
	check(app._read_ai_status().profiles.size()==1,"explicit second source save failed")
	source.select(0)
	source.item_selected.emit(0)
	w.save_button.pressed.emit()
	await settle()
	var status:Dictionary=app._read_ai_status()
	check(status.profiles.size()==2 and status.agents.is_empty(),"two explicit profiles not saved or model assigned")
	for profile:Dictionary in status.profiles:check(int(profile.requests)==0 and not bool(profile.get("unlimited",false)),"unexpected request/unlimited grant")
	w.next.pressed.emit()
	await settle()
	check(w.step==4 and w.role_picks.size()==2 and w.next.disabled,"multiple sources auto-selected both roles")
	check(choose(w.role_picks[0],"fixture-a"),"first saved profile missing")
	check(choose(w.role_picks[1],"fixture-b"),"second saved profile missing")
	w.back.pressed.emit()
	await settle()
	source.select(1)
	source.item_selected.emit(1)
	w.next.pressed.emit()
	await settle()
	check(w.role_ids==["fixture-a","fixture-b"] and not w.next.disabled,"source/back/next discarded explicit role selections")
	w.back.pressed.emit()
	await settle()
	for zh in [true,false]:
		if app.chinese!=zh:app._toggle_language()
		await settle()
		for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
			root.size=dims
			for px in [12,22,32]:
				app._set_hud_font_size(px)
				await settle()
				w.scroll.ensure_control_visible(source)
				await settle()
				check(source.is_visible_in_tree() and not source.disabled and w.scroll.get_global_rect().grow(2).encloses(source.get_global_rect()),"source selector inaccessible "+str([zh,dims,px,source.get_global_rect()]))
				check(w.role_ids==["fixture-a","fixture-b"],"localization/resize lost roles")
	w.close()
	check(app._read_ai_status().agents.is_empty(),"wizard preview assigned agents")
	for profile:Dictionary in app._read_ai_status().profiles:check(int(profile.requests)==0,"wizard preview sent a request")
	w.open()
	w.next.pressed.emit()
	w.next.pressed.emit()
	w.next.pressed.emit()
	await settle()
	check(w.step==3 and source.selected==0 and w.existing_pick.item_count==3,"reopen lost saved profiles or initial first draft")
	w.next.pressed.emit()
	await settle()
	check(w.step==4 and w.next.disabled and w.role_ids==["",""],"new wizard reused abandoned role choices")
	w.close()
	_finish()
func _finish() -> void:
	for why in failures:push_error("MULTI_ENV_WIZARD_FAIL "+why)
	print("GENESIS_MULTI_ENV_WIZARD_CHECKS ",checks," FAILURES ",failures.size())
	if failures.is_empty():print("GENESIS_MULTI_ENV_WIZARD_OK")
	quit(0 if failures.is_empty() else 1)
