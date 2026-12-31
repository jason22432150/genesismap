extends SceneTree
const Layer=preload("res://resident_layer.gd")
const Models=preload("res://resident_detail_meshes.gd")
func _initialize(): call_deferred("_run")
func check(ok:bool, message:String)->bool:
	if not ok: push_error("MOTION_T36_FAIL: "+message);quit(1)
	return ok
func person(id:int,activity:String,energy:int=90)->Dictionary:
	return {"resident":{"id":id,"species":"human","tribe_id":1,"activity":activity,"energy":energy,"health":80},"position":Vector3(id,0,0),"detail":true,"distance":float(id),"focused":false}
func _run():
	for kind in ["human","elf","dwarf","orc"]:
		var mesh=Models.mesh_for(kind)
		var arrays=mesh.surface_get_arrays(0)
		var metrics=arrays[Mesh.ARRAY_CUSTOM1]
		if not check(metrics is PackedFloat32Array and metrics.size()==arrays[Mesh.ARRAY_VERTEX].size()*4,"individual hip/knee/elbow metrics missing: "+kind):return
	var layer=Layer.new()
	root.add_child(layer)
	await process_frame
	if not check(layer.has_method("set_motion_events"),"event driven animation API is missing"):return
	var rows:Array[Dictionary]=[person(1,"resting"),person(2,"resting",10),person(3,"fighting"),person(4,"idle")]
	layer.update_residents(rows,15.5,100)
	if not check(layer.state_for(1).pose==11 && layer.state_for(2).pose==10,"resting must distinguish sitting and sleeping"):return
	var ev=[{"tick":101,"kind":{"type":"combat","event":{"type":"engaged","attacker_id":3,"defender_id":4,"damage":10}}}]
	layer.set_motion_events(ev,101)
	layer.update_residents(rows,15.5,101)
	if not check(layer.state_for(3).pose==7 && layer.state_for(4).pose==8,"one-shot native slash and hit"):return
	layer.set_motion_events([],101)
	layer.update_residents(rows,15.5,101)
	if not check(layer.state_for(3).pose==7 && layer.state_for(4).pose==8,"observed event was lost during same-tick redraw"):return
	var pos:Vector3=layer.state_for(4).position
	rows.pop_back()
	ev.append({"tick":102,"kind":{"type":"died","id":4,"cause":"combat"}})
	layer.set_motion_events(ev,102)
	layer.update_residents(rows,15.5,102)
	var fallen:Dictionary=layer.state_for(4)
	if not check(fallen.get("ghost",false) && fallen.pose==9 && fallen.position==pos && not layer.active_ids.has(4),"actual death must retain only nonliving visual ghost"):return
	layer.set_animation_clock(false)
	layer.set_motion_events([],103)
	layer.update_residents(rows,15.5,103)
	if not check(layer.state_for(4).get("ghost",false),"observed fall lost before its expiry"):return
	fallen=layer.state_for(4)
	var before:float=fallen.get("action_progress",-1)
	await create_timer(0.12).timeout
	if not check(layer.state_for(4).action_progress==before,"paused fall progressed"):return
	layer.set_motion_events(ev,125)
	layer.update_residents(rows,15.5,125)
	if not check(layer.state_for(4).is_empty(),"old ghost must expire"):return
	# Real state transitions are separate from fixed looped poses.
	rows[0].resident.activity="idle"
	layer.update_residents(rows,15.5,126)
	if not check(layer.state_for(1).pose==15,"standing up transition from seated rest missing"):return
	rows[0].resident.activity="resting"
	layer.update_residents(rows,15.5,130)
	if not check(layer.state_for(1).pose==13,"sit down transition missing"):return
	rows[0].resident.energy=10
	layer.update_residents(rows,15.5,134)
	if not check(layer.state_for(1).pose==14,"lie-down transition missing"):return
	layer.reset_residents()
	if not check(layer.active_ids.is_empty() && layer.state_for(4).is_empty(),"world reset kept an actor"):return
	print("GENESIS_FULL_MOTION_EVENTS_OK")
	quit(0)
