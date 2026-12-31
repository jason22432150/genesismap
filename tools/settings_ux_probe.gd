extends SceneTree
## Local fixture only: test actual settings input, model discovery and guards.
const HUD = preload("res://hud_smoke.gd")
var app: Control
var failures: Array[String] = []
func _initialize() -> void: _run.call_deferred()
func settle() -> void:
	for i in range(12): await process_frame
func check(ok: bool, why: String) -> void:
	if not ok: failures.append(why)
func finish() -> void:
	for why in failures: push_error("SETTINGS_UX_FAIL " + why)
	if failures.is_empty(): print("GENESIS_SETTINGS_UX_OK")
	quit(0 if failures.is_empty() else 1)
func wait_choices(picker: OptionButton) -> bool:
	for i in range(250):
		if picker.item_count==2 and not picker.disabled: return true
		await create_timer(0.02).timeout
	return false
func _run() -> void:
	root.size=Vector2i(1920,1080)
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://settings-ux-test.cfg"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	await settle()
	var before: String=app.world.snapshot_json()
	var panel=app.ai_panel
	panel.config_toggle.button_pressed=true
	app.settings_center.open("ai",app.active_section)
	await settle()
	var probe:=app.find_child("AIModelProbe",true,false) as Button
	var picker:=app.find_child("AIModelCatalog",true,false) as OptionButton
	var auth=app.find_child("AIConnectionAuthorization",true,false)
	var advanced=app.find_child("AIConnectionAdvanced",true,false)
	check(probe!=null and picker!=null,"model discovery controls missing")
	check(auth!=null and advanced!=null and auth.is_ancestor_of(panel.credential) and advanced.is_ancestor_of(panel.tailnet_http),"connection settings not grouped by task")
	if not failures.is_empty(): finish();return
	var cards=app.find_child("AIWorkspaceCards",true,false)
	check(not cards.vertical and cards.get_child(0).size.x>cards.get_child(1).size.x+50.0,"wide layout did not prioritize connection fields")
	check(panel.model.is_visible_in_tree(),"manual model field missing")
	app._set_hud_font_size(22)
	await settle()
	var scroll: ScrollContainer=app.find_child("AIWorkspaceScroll",true,false)
	for field in [panel.profile_id,panel.endpoint,panel.requires_key,panel.credential,panel.model,probe,picker]:
		check(scroll.get_global_rect().grow(2).encloses(field.get_global_rect()),"wide primary workflow requires scrolling "+str(field.name))
	var fixture: String="http://127.0.0.1:"+OS.get_cmdline_user_args()[0]+"/v1/chat/completions"
	panel.profile_id.text="settings-fixture"
	panel.requires_key.button_pressed=false
	panel.endpoint.text="http://192.0.2.1:8080/v1/chat/completions"
	probe.pressed.emit()
	await settle()
	check(picker.item_count==0 and not probe.disabled,"invalid target did not fail closed")
	panel.endpoint.text=fixture
	await settle()
	# A typed endpoint does not authorize a request. No request until click.
	check(picker.item_count==0 and picker.disabled,"unrequested catalog appeared")
	check(await HUD._press(app,"AIModelProbe"),"catalog search button not reachable by pointer")
	check(await wait_choices(picker),"model catalog did not return expected entries")
	if picker.item_count!=2: finish();return
	check(picker.get_item_text(0)=="settings-fixture-a" and picker.get_item_text(1)=="settings-fixture-b","catalog did not display actual fixture models")
	picker.select(1)
	picker.item_selected.emit(1)
	await settle()
	check(panel.model.text=="settings-fixture-b","selected model not applied to original draft")
	check(picker.item_count==2 and not picker.disabled,"keyless selection lost catalog")
	# Explicitly reload, then alter the endpoint while GET is in flight.
	probe.pressed.emit()
	await create_timer(0.10).timeout
	panel.endpoint.text=fixture+"?changed=1"
	panel.endpoint.text_changed.emit(panel.endpoint.text)
	await create_timer(0.7).timeout
	check(picker.item_count==0 and picker.disabled,"late result survived changed endpoint")
	check(panel.model.text=="settings-fixture-b","late result changed selected model")
	panel.endpoint.text=fixture
	panel.endpoint.text_changed.emit(panel.endpoint.text)
	probe.pressed.emit()
	check(await wait_choices(picker),"fresh request after discard failed")
	panel.requires_key.button_pressed=true
	await settle()
	check(picker.item_count==0 and picker.disabled,"key requirement change retained catalog")
	panel.credential.text="fixture-only-catalog-key"
	panel.credential.text_changed.emit(panel.credential.text)
	probe.pressed.emit()
	check(await wait_choices(picker),"explicit authenticated catalog failed")
	panel.credential.text="changed-fixture-key"
	panel.credential.text_changed.emit(panel.credential.text)
	await settle()
	check(picker.item_count==0 and picker.disabled,"credential change retained catalog")
	panel.requires_key.button_pressed=false
	panel.credential.text=""
	probe.pressed.emit()
	await create_timer(0.10).timeout
	app.settings_center.select_page("display")
	await create_timer(0.7).timeout
	check(picker.item_count==0 and picker.disabled,"late catalog leaked into separate settings page")
	app.settings_center.select_page("ai")
	await settle()
	check(panel.model.text=="settings-fixture-b","manual model draft discarded")
	app.settings_center.close()
	await settle()
	check(app.world.snapshot_json()==before,"catalog or settings changed simulation")
	finish()
