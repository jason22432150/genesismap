extends SceneTree
const Shell=preload("res://hud_shell.gd")
var app: Control
var failures: Array[String]=[]
func _initialize(): call_deferred("run")
func check(ok:bool, label:String):
	if not ok: failures.append(label)
func channel(v:float)->float:
	return v/12.92 if v<=0.04045 else pow((v+0.055)/1.055,2.4)
func luminance(c:Color)->float:
	return 0.2126*channel(c.r)+0.7152*channel(c.g)+0.0722*channel(c.b)
func contrast(a:Color,b:Color)->float:
	var x:=luminance(a)
	var y:=luminance(b)
	return (maxf(x,y)+0.05)/(minf(x,y)+0.05)
func settle():
	for i in range(6): await process_frame
func box(node:Control,key:String)->StyleBoxFlat:
	return node.get_theme_stylebox(key) as StyleBoxFlat
func run():
	root.size=Vector2i(1920,1080)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.GOD)
	await settle()
	app.settings_center.open("ai","more")
	await settle()
	check(app.settings_center.links.wizard.text.contains(app._tr("六步","six-step")),"old wizard step count")
	check(box(app.fit_detail_button,"normal").bg_color!=Shell.GOLD,"map tool competes with primary action")
	app.settings_center.close()
	await settle()
	var theme:Theme=app.theme
	check(box(app.run_button,"normal").bg_color==Shell.GOLD,"primary button is not warm gold")
	check(box(app.run_button,"hover").bg_color != box(app.run_button,"pressed").bg_color,"interactive button states not distinguishable")
	check(box(app.run_button,"focus").border_width_top>=2,"primary focus ring")
	check(contrast(box(app.run_button,"focus").border_color,box(app.run_button,"normal").bg_color)>=3.0,"primary focus ring cannot be distinguished from fill")
	for state in ["normal","hover","pressed","disabled"]:
		var foreground:Color=app.run_button.get_theme_color("font_color" if state=="normal" else "font_"+state+"_color")
		check(contrast(foreground,box(app.run_button,state).bg_color)>=4.5,"low button text contrast "+state)
	check(contrast(theme.get_color("font_color","LineEdit"),theme.get_stylebox("normal","LineEdit").bg_color)>=4.5,"input text contrast")
	check(contrast(theme.get_color("font_placeholder_color","LineEdit"),theme.get_stylebox("normal","LineEdit").bg_color)>=4.5,"placeholder contrast")
	check(contrast(theme.get_stylebox("normal","LineEdit").border_color,theme.get_stylebox("normal","LineEdit").bg_color)>=3.0,"input boundary contrast")
	for kind in ["CheckButton","CheckBox","OptionButton","SpinBox","PopupMenu"]:
		var key: String={"CheckButton":"checked","CheckBox":"checked","OptionButton":"arrow","SpinBox":"up","PopupMenu":"checked"}[kind]
		check(theme.has_icon(key,kind),"missing shared original icon "+kind)
	check(theme.has_stylebox("fill","ProgressBar") and theme.has_stylebox("slider","HSlider"),"missing range/progress theme")
	check(theme.has_stylebox("panel","AcceptDialog") and theme.has_stylebox("focus","ItemList"),"missing dialog or list focus")
	app._show_hud_section("more")
	app._show_more_tab("ai")
	app.ai_panel.config_toggle.button_pressed=true
	await settle()
	var endpoint:LineEdit=app.ai_panel.endpoint
	var before:=endpoint.get_parent().get_child(endpoint.get_index()-1)
	check(before is Label and before.text.contains(app._tr("URL","URL")),"permanent endpoint field label missing")
	app.ai_panel._save_profile(true)
	await settle()
	check(app.ai_panel.profile_feedback.get_theme_color("font_color").r>0.85 and app.ai_panel.profile_feedback.get_theme_color("font_color").g<0.75,"invalid profile feedback not semantic error")
	for i in range(3): app.ai_panel.refresh_controls()
	await settle()
	check(app.ai_panel.profile_feedback.get_theme_color("font_color")==Shell.ERROR,"refresh erased profile error colour")
	app.ai_panel.profile_id.text="design-fixture"
	app.ai_panel.endpoint.text="http://127.0.0.1:65534/v1/chat/completions"
	app.ai_panel.model.text="design-fixture"
	app.ai_panel.requires_key.button_pressed=false
	app.ai_panel._save_profile(false)
	for i in range(3): app.ai_panel.refresh_controls()
	await settle()
	check(app.ai_panel.profile_feedback.get_theme_color("font_color")==Shell.SUCCESS,"valid profile save lost success colour")
	var chosen:=Button.new()
	Shell.style_button(chosen,"selected")
	check(box(chosen,"disabled").border_width_bottom>=3 and chosen.get_theme_color("font_disabled_color")==Shell.INK,"selected read-only tab appears unavailable")
	chosen.free()
	var danger: Button=app.find_child("AIProfileForget",true,false)
	check(box(danger,"normal").border_color==Shell.ERROR,"destructive preference action has no danger style")
	var wizard=app.ai_world_wizard
	wizard.open()
	wizard.address.text=""
	wizard._probe()
	await settle()
	check(wizard.feedback.get_theme_color("font_color")==Shell.ERROR and wizard.address.has_theme_stylebox_override("normal"),"wizard invalid service has no inline feedback")
	wizard.address.text="http://127.0.0.1:8080"
	wizard._changed()
	await settle()
	check(not wizard.address.has_theme_stylebox_override("normal"),"wizard edited draft retained stale address error")
	wizard.model.text=""
	wizard._save(false)
	await settle()
	check(wizard.model.has_theme_stylebox_override("normal"),"empty model did not show error")
	wizard.catalog.add_item("fixture-model")
	wizard.model.text="fixture-model"
	wizard.model.text_changed.emit("fixture-model")
	await settle()
	check(not wizard.model.has_theme_stylebox_override("normal") and wizard.catalog.item_count==1,"model edit retained error or erased catalog")
	wizard.map_pick.select(1)
	wizard.map_seed.text="invalid"
	wizard._refresh_map_draft()
	await settle()
	check(box(wizard.map_seed,"normal").border_color.r>0.85 and box(wizard.map_seed,"normal").border_color.g<0.75 and not wizard.seed_feedback.text.is_empty(),"invalid seed has no field error border")
	wizard.map_seed.text="42"
	wizard._refresh_map_draft()
	await settle()
	check(not wizard.map_seed.has_theme_stylebox_override("normal") and wizard.seed_feedback.text.is_empty(),"valid seed did not clear field error")
	wizard.close()
	for failure in failures:push_error("DESIGN_SYSTEM_FAIL "+failure)
	if failures.is_empty(): print("GENESIS_DESIGN_SYSTEM_OK")
	quit(0 if failures.is_empty() else 1)
