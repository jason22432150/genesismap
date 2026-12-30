extends SceneTree
var app: Control
var failures: Array[String]=[]
func _initialize() -> void: _run.call_deferred()
func check(ok: bool, why: String) -> void:
	if not ok: failures.append(why)
func settle() -> void:
	for i in range(10): await process_frame
func choose(value: int) -> bool:
	var field: OptionButton=app.hud_font_size_select
	for i in field.item_count:
		if field.get_item_metadata(i)==value:
			field.select(i)
			field.item_selected.emit(i)
			await settle()
			return true
	return false
func _run() -> void:
	var fixture:=OS.get_environment("GENESIS_WINDOW_TYPOGRAPHY_PROFILE").replace("\\","/").simplify_path().trim_suffix("/")
	var user_path:=ProjectSettings.globalize_path("user://").replace("\\","/").simplify_path().trim_suffix("/")
	if fixture.is_empty() or not fixture.is_absolute_path() or not user_path.to_lower().begins_with(fixture.to_lower()+"/"):
		push_error("Font range probe requires isolated user data")
		quit(1)
		return
	root.size=Vector2i(1120,720)
	app=load("res://main.tscn").instantiate()
	app.archive_override=ProjectSettings.globalize_path("user://font-range-isolated-%d.sqlite3" % OS.get_process_id())
	app.hud_preferences_override="user://font-range-test.cfg"
	app.tutorial_preferences_override="user://font-range-tutorial.cfg"
	app.display_preferences_override="user://font-range-display.cfg"
	root.add_child(app)
	await settle()
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_hud_text_size(false)
	var metadata: Array=[]
	for i in app.hud_font_size_select.item_count: metadata.append(app.hud_font_size_select.get_item_metadata(i))
	check(metadata==[0]+Array(range(12,33)),"font options not inclusive 12..32: "+str(metadata))
	for size in [12,22,32]:
		check(await choose(size),"cannot select "+str(size))
		check(app.hud_font_size==size and app.run_button.get_theme_font_size("font_size")==size,"actual selected font differs "+str([size,app.hud_font_size,app.run_button.get_theme_font_size("font_size")]))
		var cfg:=ConfigFile.new()
		check(cfg.load(app.hud_preferences_override)==OK and cfg.get_value("interface","font_size",-1)==size,"persistent preference differs "+str(size))
		app._read_hud_preferences()
		app._apply_hud_text_size()
		check(app.hud_font_size==size,"reload lost font size "+str(size))
	app._set_hud_font_size(11)
	app._set_hud_font_size(33)
	check(app.hud_font_size==32,"out-of-range inputs accepted")
	app._set_hud_text_size(true)
	check(app.run_button.get_theme_font_size("font_size")==38,"32 plus Large should be 38px actual")
	check(await choose(0),"legacy preset selection lost")
	check(app.hud_font_size==0,"legacy preset selection changed")
	app._reset_hud_typography()
	check(app.hud_font_size==22 and not app.hud_large_text,"reset must remain default22")
	for why in failures: print("RANGE_FAIL ",why)
	if failures.is_empty(): print("GENESIS_FONT_RANGE_OK")
	quit(0 if failures.is_empty() else 1)
