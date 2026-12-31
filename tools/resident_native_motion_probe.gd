extends SceneTree
const Layer=preload("res://resident_layer.gd")
func _initialize(): call_deferred("_run")
func fail(text:String): push_error("GENESIS_NATIVE_T36_FAIL: "+text);quit(1)
func frame(world:Object,layer:Node3D)->Dictionary:
	var state:Dictionary=JSON.parse_string(world.view_json())
	var events:Array=JSON.parse_string(world.motion_events_json())
	var entries:Array[Dictionary]=[]
	for resident:Dictionary in state.residents:
		entries.append({"resident":resident,"position":Vector3(resident.x,0,resident.y),"detail":true,"distance":1.0})
	layer.set_motion_events(events,int(state.tick))
	layer.update_residents(entries,15.5,int(state.tick))
	return {"state":state,"events":events}
func _run():
	var world=ClassDB.instantiate("GenesisWorld")
	if world==null:fail("no actual native bridge");return
	var layer=Layer.new()
	root.add_child(layer)
	await process_frame
	if not world.set_player_mode(2) or not world.begin_civilization_demo() or not world.set_combat_enabled(true) or not world.queue_diplomacy(1,2,1):fail("native civilization setup");return
	var seen_attack=false
	var seen_hit=false
	var seen_rest=false
	var last={}
	for tick in 500:
		if world.advance_ticks(1)!=1:fail("native tick failed");return
		var f=frame(world,layer)
		for event:Dictionary in f.events:
			if int(event.tick)!=int(f.state.tick):continue
			if event.kind.get("type")=="combat" and event.kind.event.get("type")=="engaged":
				var actor=layer.state_for(int(event.kind.event.attacker_id))
				var receiver=layer.state_for(int(event.kind.event.defender_id))
				if actor.get("pose",-1)==Layer.Motion.SLASH:seen_attack=true
				if receiver.get("pose",-1)==Layer.Motion.HIT:seen_hit=true
		for resident:Dictionary in f.state.residents:
			var actor=layer.state_for(int(resident.id))
			if str(resident.activity)=="resting" and actor.get("activity_pose",-1) in [Layer.Motion.SLEEP,Layer.Motion.SIT]:seen_rest=true
			if actor.get("pose",-1)==Layer.Motion.HIT and int(actor.get("native_hit_tick",-1))>=0:seen_hit=true
		if seen_attack and seen_hit and seen_rest:break
	if not seen_attack or not seen_hit or not seen_rest:fail("native activity not observed: %s/%s/%s"%[seen_attack,seen_hit,seen_rest]);return
	# A genuinely hungry resident in a finite empty native game eventually
	# dies. Its last actual near presentation may briefly fall but may not
	# remain in the live roster, create food, or survive a world switch.
	layer.reset_residents()
	if not world.set_player_mode(1) or not world.begin_world_sized(83,16,16) or not world.edit_rect(0,0,15,15,0,0,0).ok:fail("death fixture terrain");return
	if not world.set_player_mode(2) or not world.queue_resident_at(0,8,8):fail("native death fixture spawn");return
	var seen_death=false
	for i in 500:
		if world.advance_ticks(1)!=1:fail("death fixture tick");return
		var f=frame(world,layer)
		for event:Dictionary in f.events:
			if int(event.tick)!=int(f.state.tick) or event.kind.get("type")!="died":continue
			var id=int(event.kind.id)
			var ghost=layer.state_for(id)
			if ghost.get("ghost",false) and ghost.pose==Layer.Motion.FALL and not layer.active_ids.has(id) and f.state.residents.is_empty():seen_death=true
		if seen_death:break
	if not seen_death:fail("genuine native death did not create a visual-only fall");return
	print("GENESIS_NATIVE_T36_ACTIONS_OK attack hit rest actual-death")
	quit(0)
