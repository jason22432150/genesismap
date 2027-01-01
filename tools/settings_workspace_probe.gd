extends SceneTree
## Real settings workspace, original controls, viewport-driven navigation.
const HUD = preload("res://hud_smoke.gd")
var app: Control
var failures: Array[String] = []
func _initialize() -> void: _run.call_deferred()
func check(ok: bool, why: String) -> void:
	if not ok: failures.append(why)
func settle() -> void:
	for i in range(12): await process_frame
func _run() -> void:
	root.size=Vector2i(1920,1080)
	app=load("res://main.tscn").instantiate()
	app.hud_preferences_override="user://settings-workspace-test.cfg"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	if DisplayServer.get_name()!="headless":
		await create_timer(0.8).timeout
		root.size=Vector2i(1920,1080)
	if "en" in OS.get_cmdline_user_args() and app.chinese: app._toggle_language()
	await settle()
	var before_world: String=app.world.snapshot_json()
	var panel=app.ai_panel
	var center=app.settings_center
	var original_endpoint=panel.endpoint
	var original_credential=panel.credential
	panel.config_toggle.button_pressed=true
	var original_home=panel.settings_box.get_parent()
	center.open("ai",app.active_section)
	await settle()
	check(center.panel.size.x>=root.size.x-60,"settings did not expand to near viewport width")
	check(center.buttons.size()==8,"settings navigation incomplete")
	for button in center.buttons.values(): check(button.icon!=null,"missing settings nav icon")
	var ids=["AIWorkspaceConnection","AIWorkspaceAssignment","AIWorkspaceLearning","AIWorkspaceStatus"]
	for id in ids:
		var button=app.find_child(id,true,false)
		check(is_instance_valid(button) and button.is_visible_in_tree(),"missing actual workspace tab "+id)
	if not failures.is_empty():
		_finish()
		return
	var scroll=app.find_child("AIWorkspaceScroll",true,false)
	var actions=app.find_child("AIWorkspaceActions",true,false)
	var cards=app.find_child("AIWorkspaceCards",true,false)
	check(scroll is ScrollContainer and actions is Control and cards is BoxContainer,"workspace shell not present")
	if not failures.is_empty():
		_finish()
		return
	check(not cards.vertical,"wide connection cards should be two columns")
	var management_layout=app.find_child("AIConnectionManagementLayout",true,false)
	var management_card=app.find_child("AIConnectionManagementCard",true,false)
	check(management_layout is BoxContainer and management_card is Control,"missing responsive management/card layout")
	if management_layout == null or management_card == null: _finish();return
	check(not management_layout.vertical and management_card.get_global_rect().end.x<=cards.get_global_rect().position.x+1,"wide management list must sit beside editor")
	check(panel.endpoint.is_visible_in_tree() and panel.credential.is_visible_in_tree(),"connection fields not visible")
	check(panel.endpoint==original_endpoint and panel.credential==original_credential,"original fields were duplicated")
	check(actions.is_visible_in_tree() and not scroll.is_ancestor_of(actions),"save actions not fixed outside scroll")
	check(not panel.actor_type.is_visible_in_tree(),"assignment leaked into connection page")
	panel.profile_id.text="fixture-workspace"
	panel.credential.text="synthetic-secret"
	check(await HUD._press(app,"AIWorkspaceAssignment"),"assignment tab click failed")
	await settle()
	check(panel.actor_type.is_visible_in_tree() and not panel.endpoint.is_visible_in_tree(),"assignment partition")
	check(panel.credential.text.is_empty(),"navigation retained hidden credential")
	check(await HUD._press(app,"AIWorkspaceLearning"),"learning tab click failed")
	await settle()
	check(not panel.actor_type.is_visible_in_tree(),"assignment leaked into learning page")
	check(await HUD._press(app,"AIWorkspaceStatus"),"status tab click failed")
	await settle()
	check(panel.status.is_visible_in_tree() and not panel.endpoint.is_visible_in_tree(),"running status partition")
	check(await HUD._press(app,"AIWorkspaceConnection"),"connection tab click failed")
	await settle()
	check(panel.profile_id.text=="fixture-workspace","navigation lost nonsecret draft")
	panel.endpoint.text="http://127.0.0.1:65534/v1/chat/completions"
	panel.model.text="fixture-local"
	panel.requires_key.button_pressed=false
	check(await HUD._press(app,"AIProfileSave"),"fixed save action not operable")
	await settle()
	check(panel.profile_feedback.is_visible_in_tree() and not scroll.is_ancestor_of(panel.profile_feedback) and not panel.profile_feedback.text.is_empty(),"actual save feedback not fixed and visible")
	for dims in [Vector2i(720,720),Vector2i(1120,720),Vector2i(1920,1080)]:
		root.size=dims
		for px in [12,22,32]:
			app._set_hud_font_size(px)
			await settle()
			check(root.get_visible_rect().grow(1).encloses(center.panel.get_global_rect()),"settings escaped viewport "+str([dims,px,center.panel.get_global_rect(),center.panel.get_combined_minimum_size(),panel.get_combined_minimum_size(),panel.config_toggle.get_combined_minimum_size(),center.links.wizard.get_combined_minimum_size(),center.nav_scroll.get_combined_minimum_size()]))
			check(scroll.size.y>48,"fixed header/footer consume entire scroll "+str([dims,px]))
			check(center.close_button.is_visible_in_tree(),"close unavailable")
			check(actions.is_visible_in_tree(),"save actions unavailable")
			for field in [panel.profile_id,panel.endpoint,panel.model,app.find_child("AIModelProbe",true,false),app.find_child("AIModelCatalog",true,false),panel.requires_key,panel.tailnet_http,panel.llama_cpp_compatibility,panel.unlimited_local,panel.credential,panel.key_save,panel.key_remove,panel._management_select,panel._management_edit,panel._management_remove]:
				scroll.ensure_control_visible(field)
				await settle()
				check(scroll.get_global_rect().grow(2).encloses(field.get_global_rect()),"connection field unreachable "+str([dims,px,field.name,field.get_global_rect(),scroll.get_global_rect()]))
			for id in ["AIProfileSave","AIProfileRemember"]:
				var button: Control=app.find_child(id,true,false)
				actions.ensure_control_visible(button)
				await settle()
				check(actions.get_global_rect().grow(2).encloses(button.get_global_rect()),"fixed action unreachable "+str([dims,px,id]))
			check(management_layout.vertical==(dims.x<1400),"management responsiveness "+str([dims,px]))
			if management_layout.vertical:
				check(management_card.get_global_rect().end.y<=cards.get_global_rect().position.y+1,"narrow list/editor do not stack")
			else:
				check(management_card.get_global_rect().end.x<=cards.get_global_rect().position.x+1,"wide list/editor overlap")
			check(cards.vertical==(dims.x<1400 or px>22),"editor card responsiveness "+str([dims,px]))
	root.size=Vector2i(1120,720)
	await settle()
	panel.credential.text="synthetic-second-secret"
	center.close()
	await settle()
	check(panel.credential.text.is_empty(),"closing settings retained credential")
	check(panel.settings_box.get_parent()==original_home,"legacy settings parent not restored")
	app._show_hud_section("more")
	app._show_more_tab("ai")
	await settle()
	check(panel.endpoint==original_endpoint and panel.endpoint.is_visible_in_tree() and panel.actor_type.is_visible_in_tree(),"legacy original controls unavailable")
	check(not actions.is_visible_in_tree(),"fixed settings action shell leaked to legacy")
	if app.control_window.supported:
		app.control_window.detach()
		await settle()
		check(app.control_window.detached,"native side window failed to detach")
		if app.control_window.detached:
			center.open("ai",app.active_section)
			await settle()
			check(center.is_ancestor_of(panel.endpoint) and app.control_window.gui_disable_input,"detached AI modal leaked secondary input")
			check(panel.endpoint==original_endpoint,"native detach duplicated endpoint")
			panel.credential.text="secondary-test-secret"
			center.close()
			await settle()
			check(panel.credential.text.is_empty() and panel.get_window()==app.control_window,"secondary return lost original controls or secret")
			app.control_window.dock()
			await settle()
			check(not app.control_window.detached and panel.get_window()==root,"AI legacy original did not redock")
	check(app.world.snapshot_json()==before_world,"UI changed world or sent model inference")
	_finish()
func _finish() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://settings-workspace-test.cfg"))
	for why in failures: push_error("SETTINGS_WORKSPACE_FAIL "+why)
	if failures.is_empty(): print("GENESIS_SETTINGS_WORKSPACE_OK")
	quit(0 if failures.is_empty() else 1)
