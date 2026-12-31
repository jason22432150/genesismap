extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, message: String) -> bool:
	if not ok:
		push_error("WILDLIFE_UI_FAIL: " + message)
		quit(1)
	return ok

func row(id: int, species: String, pos: Vector3, hp: int, maximum: int, state: String = "wandering", detail: bool = true) -> Dictionary:
	return {"animal":{"id":id,"species":species,"x":int(pos.x),"y":int(pos.z),"health":hp,"max_health":maximum,"state":state},"position":pos,"detail":detail,"distance":pos.length_squared()}

func _run() -> void:
	root.size = Vector2i(1120,720)
	await process_frame
	var app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	var layer = app.world_atlas.find_child("WildlifeModels",true,false)
	if not check(layer != null and layer.has_method("update_animals"),"native atlas wildlife presentation layer missing"): return
	var meshes=load("res://wildlife_meshes.gd")
	for species in ["rabbit","deer","boar","fish"]:
		var arrays: Array=meshes.mesh_for(species).surface_get_arrays(0)
		var uv=arrays[Mesh.ARRAY_TEX_UV]
		var uv2=arrays[Mesh.ARRAY_TEX_UV2]
		if not check(uv is PackedVector2Array and uv2 is PackedVector2Array and uv.size()==arrays[Mesh.ARRAY_VERTEX].size() and uv2.size()==uv.size(),"compatibility renderer requires explicit RGB pigment attributes"): return
		if not check(uv[0].length_squared()+uv2[0].length_squared()>0.05,"animal pigment must not be black"): return
	var rows: Array[Dictionary] = [row(1,"rabbit",Vector3(1,0,1),8,8),row(2,"deer",Vector3(2,0,2),18,30,"fleeing"),row(3,"boar",Vector3(3,0,3),20,20),row(4,"fish",Vector3(4,0,4),8,12)]
	layer.update_animals(rows,15.5,100)
	var d: Dictionary = layer.render_diagnostics()
	if not check(d.animals==4 and d.detailed==4 and d.bars==4,"four detail meshes and HP bars"): return
	if not check(layer.state_for(2).health==18 and layer.state_for(2).max_health==30 and layer.state_for(2).activity=="fleeing","accurate native HP/state"): return
	var before: Vector3 = layer.state_for(2).display_position
	rows[1].position=Vector3(3,0,2)
	rows[1].animal.x=3
	layer.set_animation_clock(true,1.0)
	layer.update_animals(rows,15.5,101)
	await process_frame
	if not check(layer.state_for(2).target==Vector3(3,0,2),"movement target mismatch"): return
	layer.set_animation_clock(false,1.0)
	var paused: Vector3 = layer.state_for(2).display_position
	layer.update_animals(rows,15.5,101)
	if not check(layer.state_for(2).display_position==paused,"paused same-tick redraw snapped movement"): return
	await create_timer(0.12).timeout
	if not check(layer.state_for(2).display_position==paused,"paused interpolation moved"): return
	layer.update_animals(rows,15.5,102)
	if not check(layer.state_for(2).display_position==Vector3(3,0,2),"paused single step must show authoritative tile"): return
	rows.remove_at(1)
	layer.update_animals(rows,15.5,103)
	if not check(layer.state_for(2).is_empty() and layer.render_diagnostics().animals==3,"removed animal still alive in render"): return
	var many: Array[Dictionary] = []
	for i in range(600):
		many.append(row(i+10,["rabbit","deer","boar","fish"][i%4],Vector3(i%24,0,i/24),7,12))
	layer.update_animals(many,15.5,104)
	d=layer.render_diagnostics()
	if not check(d.animals==512 and d.detailed<=96 and d.bars<=64 and d.batches<=10,"wildlife budget exceeded"): return
	if not check(layer.has_method("set_events"),"native event feedback missing"): return
	var event_rows: Array[Dictionary] = [{"event":{"tick":104,"type":"harvested","resident_id":7,"animal_id":2,"species":"deer","food":4},"position":Vector3(2,0,2),"detail":true},{"event":{"tick":104,"type":"hit","resident_id":8,"animal_id":4,"species":"fish","food":0},"position":Vector3(4,0,4),"detail":true}]
	layer.set_events(event_rows,104,true)
	if not check(layer.render_diagnostics().rewards==1 and layer.render_diagnostics().ripples==1,"reward only on native harvested event; fish ripple"): return
	event_rows.clear()
	layer.set_events(event_rows,120,true)
	if not check(layer.render_diagnostics().rewards==0 and layer.render_diagnostics().ripples==0,"event feedback expired"): return
	var panel = app.chronicle_panel
	if not check(panel.tabs.has("wildlife") and panel.has_method("refresh_wildlife"),"wildlife chronicle tab missing"): return
	panel.show()
	panel.show_tab("wildlife")
	var animals: Array=[]
	for entry in rows: animals.append(entry.animal)
	panel.refresh_wildlife({"animals":animals,"events":[{"tick":103,"type":"harvested","resident_id":7,"animal_id":2,"species":"deer","food":4},{"tick":104,"type":"hit","resident_id":8,"animal_id":4,"species":"fish","food":0}]})
	var story=panel.find_child("WildlifeStory",true,false)
	if not check(story!=null and story.visible and story.text.contains("4") and story.text.contains("8/12"),"actual HP and harvest timeline missing"): return
	var atlas=app.world_atlas
	var structures:Array[Dictionary]=[]
	if not check(atlas.has_method("reset_wildlife_presentation"),"world replacement replay baseline missing"): return
	var tile:=Vector2i(4,4)
	var event={"tick":104,"type":"harvested","resident_id":7,"animal_id":2,"species":"deer","food":4,"x":tile.x,"y":tile.y}
	atlas.reset_wildlife_presentation()
	atlas.redraw(app.world,[],[],structures,104,{"animals":[],"events":[event]})
	atlas.focus_tile(tile,true,12.0)
	if not check(atlas.wildlife_layer.render_diagnostics().rewards==0,"historical saved event replayed on load"): return
	event.tick=105
	atlas.redraw(app.world,[],[],structures,105,{"animals":[],"events":[event]})
	atlas.focus_tile(tile,true,12.0)
	if not check(atlas.wildlife_layer.render_diagnostics().rewards==1,"current event did not display after baseline"): return
	atlas.reset_wildlife_presentation()
	atlas.redraw(app.world,[],[],structures,105,{"animals":[],"events":[event]})
	if not check(atlas.wildlife_layer.render_diagnostics().rewards==0,"same-world replacement replayed history"): return
	layer.reset_animals()
	if not check(layer.render_diagnostics().animals==0,"reset kept animals"): return
	print("GENESIS_WILDLIFE_VISUAL_OK")
	quit(0)
