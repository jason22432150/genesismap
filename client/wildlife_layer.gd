extends Node3D
## Pure presentation: bounded native rows, no animal state decisions or resource awards.
const Models = preload("res://wildlife_meshes.gd")
const MotionShader = preload("res://wildlife_motion.gdshader")
const MAX_ANIMALS := 512
const MAX_DETAIL := 96
const MAX_BARS := 64
const MAX_LABELS := 16
const DETAIL_ZOOM := 49.0
const STEP_SECONDS := 0.65
const MAX_REWARDS := 12
const MAX_RIPPLES := 16
const EVENT_TICKS := 12
const TINTS := {"rabbit":Color("#d8ba8d"),"deer":Color("#c18c55"),"boar":Color("#9e8980"),"fish":Color("#83cae4")}
const HEIGHTS := {"rabbit":0.61,"deer":1.28,"boar":0.74,"fish":0.40}

var _models := {}
var _coarse: MultiMesh
var _bar_back: MultiMesh
var _bar_hp: MultiMesh
var _labels: Array[Label3D] = []
var _rewards: Array[Label3D] = []
var _ripples: MultiMesh
var _reward_count := 0
var _motion_material: ShaderMaterial
var _states := {}
var _moving: Array[int] = []
var _tick := -1
var _seconds := 0.0
var _visual_elapsed := 0.0
var _running := false
var _speed := 1.0
var _zoom := 26.0
var _detail_count := 0
var _bar_count := 0
var _bar_basis := Basis()

func _ready() -> void:
	_motion_material=ShaderMaterial.new()
	_motion_material.shader=MotionShader
	for species in Models.SPECIES:
		_models[species]=_batch(Models.mesh_for(species),_motion_material,true)
	var marker := CylinderMesh.new()
	marker.radial_segments=4
	marker.rings=0
	marker.top_radius=0.0
	marker.bottom_radius=0.16
	marker.height=0.30
	_coarse=_batch(marker,_color_material(),false)
	var bar := BoxMesh.new()
	bar.size=Vector3(1.0,0.055,0.055)
	_bar_back=_batch(bar,_color_material(),false)
	_bar_hp=_batch(bar,_color_material(),false)
	var ripple:=TorusMesh.new()
	ripple.inner_radius=0.34
	ripple.outer_radius=0.39
	ripple.rings=12
	ripple.ring_segments=4
	_ripples=_batch(ripple,_color_material(),false)
	for i in MAX_REWARDS:
		var reward:=Label3D.new()
		reward.billboard=BaseMaterial3D.BILLBOARD_ENABLED
		reward.font_size=42
		reward.pixel_size=0.008
		reward.outline_size=6
		reward.modulate=Color("#ffdfa3")
		reward.hide()
		add_child(reward)
		_rewards.append(reward)
	for i in MAX_LABELS:
		var label := Label3D.new()
		label.billboard=BaseMaterial3D.BILLBOARD_ENABLED
		label.font_size=40
		label.pixel_size=0.006
		label.outline_size=6
		label.modulate=Color("#eff9dc")
		label.hide()
		add_child(label)
		_labels.append(label)
	set_process(false)

func _color_material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.vertex_color_use_as_albedo=true
	m.vertex_color_is_srgb=true
	m.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	return m

func _batch(mesh: Mesh, material: Material, animated: bool) -> MultiMesh:
	var mm:=MultiMesh.new()
	mm.transform_format=MultiMesh.TRANSFORM_3D
	mm.use_custom_data=animated
	mm.use_colors=not animated
	mm.mesh=mesh
	var instance:=MultiMeshInstance3D.new()
	instance.multimesh=mm
	instance.material_override=material
	instance.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	return mm

func set_animation_clock(running: bool,speed: float=1.0) -> void:
	_running=running
	_speed=clampf(speed,0.0625,8.0) if is_finite(speed) else 1.0
	_sync_process()

func _sync_process() -> void:
	set_process(_running and _detail_count>0)

func state_for(id: int) -> Dictionary:
	return _states.get(id,{}).duplicate(true)

func render_diagnostics() -> Dictionary:
	return {"animals":_states.size(),"detailed":_detail_count,"bars":_bar_count,"batches":_models.size()+4,"labels":_labels.size(),"rewards":_reward_count,"ripples":_ripples.instance_count if _ripples!=null else 0,"interpolating":_moving.size(),"animation_seconds":_seconds,"animation_speed":_speed,"animation_running":_running}

func reset_animals() -> void:
	_tick=-1
	_seconds=0.0
	_visual_elapsed=0.0
	_states.clear()
	_moving.clear()
	if _coarse==null: return
	update_animals([], _zoom,-1)
	set_events([], -1, true)
	_motion_material.set_shader_parameter("motion_seconds",0.0)

func _nearer(a: Dictionary,b: Dictionary) -> bool:
	var ad:=float(a.get("distance",0.0))
	var bd:=float(b.get("distance",0.0))
	return ad<bd if ad!=bd else int(a.animal.id)<int(b.animal.id)

func update_animals(entries: Array[Dictionary],zoom: float,tick: int,camera_right: Vector3=Vector3.RIGHT) -> void:
	if _coarse==null: return
	_zoom=zoom
	var right:=Vector3(camera_right.x,0.0,camera_right.z).normalized()
	if right.length_squared()>0.5: _bar_basis=Basis(right,Vector3.UP,right.cross(Vector3.UP))
	var previous: Dictionary={} if tick<_tick else _states
	var new_tick:=tick!=_tick
	if new_tick:
		_seconds=float(maxi(0,tick)%640)*0.1
		_visual_elapsed=0.0
	_tick=tick
	_motion_material.set_shader_parameter("motion_seconds",_seconds)
	var rows: Array[Dictionary]=[]
	var candidates: Array[Dictionary]=[]
	var seen:={}
	for i in mini(MAX_ANIMALS,entries.size()):
		var row:=entries[i]
		var animal= row.get("animal",{})
		if not animal is Dictionary: continue
		var id:=int(animal.get("id",0))
		var species:=str(animal.get("species",""))
		var hp:=int(animal.get("health",0))
		var maximum:=int(animal.get("max_health",0))
		if id<=0 or seen.has(id) or species not in Models.SPECIES or hp<=0 or hp>maximum or not row.get("position") is Vector3: continue
		if not (row.position as Vector3).is_finite(): continue
		seen[id]=true
		rows.append(row)
		if zoom<=DETAIL_ZOOM and bool(row.get("detail",false)): candidates.append(row)
	candidates.sort_custom(_nearer)
	var near:={}
	var bars:={}
	var label_ids:={}
	for i in mini(MAX_DETAIL,candidates.size()):
		var id:=int(candidates[i].animal.id)
		near[id]=true
		if i<MAX_BARS: bars[id]=i
		if zoom<=24.0 and i<MAX_LABELS: label_ids[id]=i
	_detail_count=near.size()
	_bar_count=bars.size()
	_states={}
	_moving.clear()
	var counts:={}
	for species in Models.SPECIES: counts[species]=0
	var coarse_index:=0
	for row in rows:
		var a:Dictionary=row.animal
		var id:=int(a.id)
		var species:=str(a.species)
		var target:Vector3=row.position
		var old:Dictionary=previous.get(id,{})
		var active:=str(a.get("state","idle"))
		var heading:=float(old.get("heading",float(id%8)*TAU/8.0))
		var detail:bool=near.has(id)
		var start:=target
		var elapsed:=STEP_SECONDS
		if not old.is_empty() and detail and bool(old.detail):
			var delta:Vector3=target-old.target
			if Vector2(delta.x,delta.z).length_squared()>0.001:
				heading=atan2(delta.x,delta.z)
			if _running and new_tick and delta.length_squared()>0.0001 and delta.length_squared()<=4.0:
				start=old.display_position
				elapsed=0.0
			elif (not new_tick or _running) and delta.length_squared()<=0.0001:
				start=old.start
				elapsed=old.elapsed
		var display:=start.lerp(target,clampf(elapsed/STEP_SECONDS,0.0,1.0))
		var index:=int(counts[species]) if detail else coarse_index
		if detail: counts[species]+=1
		else: coarse_index+=1
		_states[id]={"species":species,"health":int(a.health),"max_health":int(a.max_health),"activity":active,"target":target,"display_position":display,"start":start,"elapsed":elapsed,"heading":heading,"detail":detail,"index":index,"bar":int(bars.get(id,-1)),"label":int(label_ids.get(id,-1))}
		if elapsed<STEP_SECONDS and detail: _moving.append(id)
	for species in Models.SPECIES: _models[species].instance_count=int(counts[species])
	_coarse.instance_count=coarse_index
	_bar_back.instance_count=_bar_count
	_bar_hp.instance_count=_bar_count
	for label in _labels: label.hide()
	for id in _states: _render_actor(id)
	_sync_process()

func _render_actor(id: int) -> void:
	var state:Dictionary=_states[id]
	var species:String=state.species
	var pos:Vector3=state.display_position
	if not state.detail:
		var scale:=clampf(_zoom/48.0,1.0,9.0)
		_coarse.set_instance_transform(state.index,Transform3D(Basis().scaled(Vector3.ONE*scale),pos+Vector3.UP*0.15*scale))
		_coarse.set_instance_color(state.index,TINTS[species])
		return
	var mm:MultiMesh=_models[species]
	mm.set_instance_transform(state.index,Transform3D(Basis(Vector3.UP,float(state.heading)),pos))
	var activity:=0.0 if float(state.elapsed)>=STEP_SECONDS else (1.0 if state.activity=="fleeing" else 0.5)
	mm.set_instance_custom_data(state.index,Color(float(id%127)/127.0,activity,0,0))
	var top:=pos+Vector3.UP*(float(HEIGHTS[species])+0.12)
	var bar_index:=int(state.bar)
	if bar_index>=0:
		var ratio:=float(state.health)/float(state.max_health)
		var width:=0.58
		_bar_back.set_instance_transform(bar_index,Transform3D(_bar_basis*Basis().scaled(Vector3(width,1.55,1.55)),top))
		_bar_back.set_instance_color(bar_index,Color("#222d28"))
		_bar_hp.set_instance_transform(bar_index,Transform3D(_bar_basis*Basis().scaled(Vector3(maxf(0.01,width*ratio),1,1)),top+_bar_basis*Vector3(-width*(1.0-ratio)*0.5,0.025,0.028)))
		_bar_hp.set_instance_color(bar_index,Color("#aadb77") if ratio>0.55 else (Color("#f4c45e") if ratio>0.25 else Color("#ee796e")))
	var label_index:=int(state.label)
	if label_index>=0:
		var label:=_labels[label_index]
		label.position=top+Vector3.UP*0.15
		label.text="%d/%d" % [state.health,state.max_health]
		label.show()

## Short-lived feedback is shown only for an actual event at its recorded tile.
func set_events(entries: Array[Dictionary], tick: int, chinese: bool) -> void:
	if _ripples==null: return
	for label in _rewards: label.hide()
	_reward_count=0
	var ripples: Array[Dictionary]=[]
	if _zoom<=24.0:
		for i in range(entries.size()-1,maxi(-1,entries.size()-129),-1):
			var row:=entries[i]
			var event: Dictionary=row.get("event",{})
			var age:=tick-int(event.get("tick",-1))
			if age<0 or age>=EVENT_TICKS or not bool(row.get("detail",false)) or not row.get("position") is Vector3: continue
			var pos:Vector3=row.position
			var fish:=str(event.get("species",""))=="fish"
			var action:=str(event.get("type",""))
			if action=="harvested" and _reward_count<MAX_REWARDS and int(event.get("food",0))>0:
				var reward:=_rewards[_reward_count]
				var kind:=("魚類" if fish else "肉類") if chinese else ("Fish" if fish else "Meat")
				reward.position=pos+Vector3.UP*(0.72+float(age)*0.035)
				reward.text="%s +%d" % [kind,int(event.food)]
				reward.show()
				_reward_count+=1
			if action=="hit" and fish and ripples.size()<MAX_RIPPLES:
				ripples.append({"position":pos,"scale":0.35+float(age)*0.065})
	_ripples.instance_count=ripples.size()
	for i in ripples.size():
		var ring:=ripples[i]
		_ripples.set_instance_transform(i,Transform3D(Basis().scaled(Vector3.ONE*float(ring.scale)),ring.position+Vector3.UP*0.06))
		_ripples.set_instance_color(i,Color("#8ce8ee"))

func _process(delta:float) -> void:
	var step_delta:=minf(clampf(delta,0.0,0.1)*_speed,maxf(0.0,maxf(1.0,_speed)*0.1-_visual_elapsed))
	_visual_elapsed+=step_delta
	_seconds=fposmod(_seconds+step_delta,64.0)
	_motion_material.set_shader_parameter("motion_seconds",_seconds)
	for i in range(_moving.size()-1,-1,-1):
		var id:=_moving[i]
		var state:Dictionary=_states[id]
		state.elapsed=minf(STEP_SECONDS,float(state.elapsed)+step_delta)
		state.display_position=(state.start as Vector3).lerp(state.target,float(state.elapsed)/STEP_SECONDS)
		_render_actor(id)
		if state.elapsed>=STEP_SECONDS: _moving.remove_at(i)
