extends SceneTree
## Native Godot integration; uses fresh offline worlds, never reads player saves.
var app: Control
var world: Object
func _initialize() -> void:
	call_deferred("_run")
func check(ok: bool, message: String) -> bool:
	if not ok:
		push_error("WILDLIFE_NATIVE_FAIL: "+message)
		quit(1)
	return ok
func data() -> Dictionary:
	return JSON.parse_string(world.wildlife_json())
func capture(name: String) -> void:
	if DisplayServer.get_name()=="headless": return
	var dir:=OS.get_environment("GENESIS_WILDLIFE_CAPTURE_DIR")
	if dir.is_empty(): return
	for i in 4: await process_frame
	await RenderingServer.frame_post_draw
	var image:=root.get_texture().get_image()
	if image==null or image.save_png(dir.path_join(name))!=OK:
		push_error("WILDLIFE_NATIVE_FAIL: screenshot "+name)
		quit(1)
func present(tile:Vector2i,zoom:float=13.0) -> void:
	app._refresh()
	app.chronicle_panel.show()
	app.chronicle_panel.show_tab("wildlife")
	app.world_atlas.focus_tile(tile,true,zoom)
	await process_frame
	await process_frame

func _run() -> void:
	root.size=Vector2i(1500,920)
	await process_frame
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	app.tutorial_panel.hide()
	app._set_paused(true)
	app._set_mode(app.Mode.EDITOR)
	world=app.world
	if not check(world.has_method("wildlife_json"),"native bridge missing"): return
	if not check(world.begin_ecology_world(27,32,32),"native world setup"): return
	# Grassland with a genuine river across the middle. No artificial animals.
	if not check(world.edit_rect(0,0,31,31,0,0,0).ok and world.edit_rect(0,12,31,19,0,3,0).ok,"edit test habitat"): return
	app._set_mode(app.Mode.GOD)
	for i in 12:
		if not check(world.advance_ticks(100)==100,"native idle ecology ticks"): return
	var observed:=data()
	var land: Array[Dictionary]=[]
	var fish: Array[Dictionary]=[]
	for a:Dictionary in observed.animals:
		if not check(int(a.health)>0 and int(a.health)<=int(a.max_health),"native HP"): return
		var aquatic:=str(a.species)=="fish"
		if not check((world.terrain_code(int(a.x),int(a.y))==3)==aquatic,"different terrestrial/aquatic habitat"): return
		if aquatic: fish.append(a)
		else: land.append(a)
	if not check(not land.is_empty() and not fish.is_empty() and observed.animals.size()<=512,"both live animal groups"): return
	var near_land:Dictionary=land[0]
	var near_water:Dictionary=fish[0]
	var best:=INF
	for a in land:
		for b in fish:
			var distance:=Vector2(a.x,a.y).distance_squared_to(Vector2(b.x,b.y))
			if distance<best:
				best=distance
				near_land=a
				near_water=b
	app._after_world_change()
	var p:=Vector2i(roundi((float(near_land.x)+float(near_water.x))/2.0),roundi((float(near_land.y)+float(near_water.y))/2.0)).clamp(Vector2i(6,6),Vector2i(25,25))
	await present(p,13.0)
	if not check(app.world_atlas.wildlife_layer.render_diagnostics().animals==observed.animals.size(),"real atlas animal count"): return
	if not check(app.chronicle_panel.wildlife_story.text.contains(str(int(observed.animals.size()-fish.size()))),"real wildlife summary"): return
	var before:Dictionary=JSON.parse_string(world.snapshot_json())
	await capture("native-wildlife-bank.png")
	if not check(JSON.parse_string(world.snapshot_json())==before,"render mutated native world"): return
	var old:Dictionary={}
	for a:Dictionary in observed.animals: old[int(a.id)]=Vector2i(int(a.x),int(a.y))
	for i in 4: world.advance_ticks(8)
	var moved:=false
	for a:Dictionary in data().animals:
		if old.has(int(a.id)) and old[int(a.id)]!=Vector2i(int(a.x),int(a.y)): moved=true
	if not check(moved,"actual animal moved"): return
	# A separate native river fixture. Natural hunger triggers the existing
	# resident AI without any injected prompts or artificial damage commands.
	app._set_mode(app.Mode.EDITOR)
	if not check(world.begin_ecology_world(27,32,32),"river test world"): return
	if not check(world.edit_rect(0,0,31,31,0,4,0).ok and world.edit_rect(0,15,31,15,0,3,0).ok,"shoreline fixture"): return
	app._set_mode(app.Mode.GOD)
	for i in 10: world.advance_ticks(100)
	var anglers:=0
	for a:Dictionary in data().animals:
		if a.species=="fish" and anglers<8 and world.queue_resident_at(0,int(a.x),int(a.y)-1):
			anglers+=1
	if not check(anglers>0,"native anglers spawned from bank"): return
	app._after_world_change()
	var hit:=false
	var caught:=false
	for i in 900:
		world.advance_ticks(1)
		var view:Dictionary=JSON.parse_string(world.view_json())
		var w:=data()
		for event:Dictionary in w.events:
			if int(event.tick)!=int(view.tick) or event.species!="fish": continue
			if event.type=="hit" and not hit:
				if not check(int(event.food)==0,"nonlethal contact produced food"): return
				await present(Vector2i(int(event.x),int(event.y)),10.0)
				var state:Dictionary=app.world_atlas.wildlife_layer.state_for(int(event.animal_id))
				if not check(not state.is_empty() and state.health<state.max_health and state.activity=="fleeing","native hit and fleeing presented"): return
				hit=true
				await capture("native-fish-fleeing.png")
			elif event.type=="harvested" and not caught:
				await present(Vector2i(int(event.x),int(event.y)),10.0)
				if not check(int(event.food)>0 and app.world_atlas.wildlife_layer.state_for(int(event.animal_id)).is_empty(),"native catch removed live animal"): return
				if not check(app.world_atlas.wildlife_layer.render_diagnostics().rewards>0,"native fish yield feedback"): return
				caught=true
				await capture("native-fish-harvested.png")
		if hit and caught: break
	if not check(hit and caught,"natural hunger did not trigger real fish hit and harvest"): return
	# Land fixture: exclude initial fruit sources with finite editor wood
	# so normal hunger leads to native hunting rather than fruit picking.
	app._set_mode(app.Mode.EDITOR)
	if not check(world.begin_ecology_world(27,32,32) and world.edit_rect(0,0,31,31,0,0,0).ok,"land test world"): return
	for y in 32:
		for x in 32:
			var stock:PackedInt32Array=world.tile_ecology(x,y)
			if stock.size()==5 and stock[0]==2:
				if not check(world.edit_rect(x,y,x,y,4,2,1).ok,"mask fixture fruit source"): return
	app._set_mode(app.Mode.GOD)
	for i in 4: world.advance_ticks(100)
	var hunters:=0
	for a:Dictionary in data().animals:
		if a.species!="fish" and hunters<8 and world.queue_resident_at(0,int(a.x),int(a.y)):
			hunters+=1
	if not check(hunters>0,"native hunters spawned"): return
	app._after_world_change()
	var land_hit:=false
	var land_harvest:=false
	for i in 900:
		world.advance_ticks(1)
		var view:Dictionary=JSON.parse_string(world.view_json())
		var w:=data()
		for event:Dictionary in w.events:
			if int(event.tick)!=int(view.tick) or event.species=="fish": continue
			if event.type=="hit" and not land_hit:
				await present(Vector2i(int(event.x),int(event.y)),10.0)
				var animal:Dictionary=app.world_atlas.wildlife_layer.state_for(int(event.animal_id))
				var actor:Dictionary=app.world_atlas.resident_layer.state_for(int(event.resident_id))
				if not check(int(event.food)==0 and not animal.is_empty() and animal.health<animal.max_health and animal.activity=="fleeing","native wounded land animal presented"): return
				if not check(int(actor.get("pose",-1))==7,"native hunting event did not drive resident slash"): return
				land_hit=true
				await capture("native-land-fleeing.png")
			elif event.type=="harvested" and not land_harvest:
				await present(Vector2i(int(event.x),int(event.y)),10.0)
				if not check(int(event.food)>0 and app.world_atlas.wildlife_layer.state_for(int(event.animal_id)).is_empty() and app.world_atlas.wildlife_layer.render_diagnostics().rewards>0,"native land harvest presented only after death"): return
				land_harvest=true
				await capture("native-land-harvested.png")
		if land_hit and land_harvest: break
	if not check(land_hit and land_harvest,"natural hunger did not trigger real land hit and harvest"): return
	print("WILDLIFE native animals=",observed.animals.size()," fish=",fish.size()," land=",land.size()," fish and land hit and harvest")
	print("GENESIS_WILDLIFE_NATIVE_OK")
	quit(0)
