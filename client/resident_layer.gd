extends Node3D
## Persistent GPU batches for nearby figures and distant symbols. No node per resident.
const Models = preload("res://resident_detail_meshes.gd")
const ClassicModels = preload("res://resident_meshes.gd")
const MotionShader = preload("res://resident_motion.gdshader")
const SPECIES := ["human", "elf", "dwarf", "orc"]
const MAX_RESIDENTS := 1000
const MAX_DETAIL := 192
const MAX_ENHANCED := 64
const ENHANCED_ZOOM := 30.0
const STEP_SECONDS := 0.16 # In simulation seconds, before applying user speed.
const TICK_SECONDS := 0.1
const CLOCK_PERIOD := 64.0 # Exact closure of every frequency in the shader.
const GOLD := Color("#ffe89e")
const NEUTRALS := [Color("#8cb8d4"), Color("#add49d"), Color("#d4a9cc"), Color("#b8a9e9")]
enum Motion { IDLE, WALK, GATHER, WORK, EAT, REST, READY, SLASH, HIT, FALL, SLEEP, SIT, RUN, SIT_DOWN, LIE_DOWN, GET_UP }
const MAX_GHOSTS := 32
const FALL_TICKS := 14
const ACTION_TICKS := 4

var detailed_count := 0
var enhanced_count := 0
var marker_count := 0
var active_ids: Array[int] = []
var _states: Dictionary = {}
var _groups: Dictionary = {}
var _meshes: Dictionary = {}
var _moving: Array[int] = []
var _transient: Array[int] = []
var _ghost_ids: Array[int] = []
var _events_tick := -1
var _attack_ticks := {}
var _native_hit_ticks := {}
var _death_ticks := {}
var _event_subtick := 0.0
var _marks: MultiMesh
var _rings: MultiMesh
var _badges: MultiMesh
var _battle_back: MultiMesh
var _battle_hp: MultiMesh
var _battle_energy: MultiMesh
var _battle_hit: MultiMesh
var _hit_ticks := {}
var _motion_material: ShaderMaterial
var _zoom := 26.0
var _clock_running := false
var _clock_speed := 1.0
var _clock_seconds := 0.0
var _visual_elapsed := 0.0
var _tick := -1


func _ready() -> void:
	_motion_material = ShaderMaterial.new()
	_motion_material.shader = MotionShader
	_sync_gpu_clock()
	var gem := CylinderMesh.new()
	gem.radial_segments = 4
	gem.rings = 0
	gem.top_radius = 0.0
	gem.bottom_radius = 0.19
	gem.height = 0.38
	_marks = _new_batch(gem, _tinted_material(), false)
	var ring := TorusMesh.new()
	ring.inner_radius = 0.37
	ring.outer_radius = 0.46
	ring.rings = 20
	ring.ring_segments = 6
	_rings = _new_batch(ring, _tinted_material(), false)
	var badge := BoxMesh.new()
	badge.size = Vector3(0.17, 0.17, 0.038)
	_badges = _new_batch(badge, _tinted_material(), false)
	var bar := BoxMesh.new()
	bar.size = Vector3(1.0, 0.10, 0.10)
	_battle_back = _new_batch(bar, _tinted_material(), false)
	_battle_hp = _new_batch(bar, _tinted_material(), false)
	_battle_energy = _new_batch(bar, _tinted_material(), false)
	_battle_hit = _new_batch(ring, _tinted_material(), false)
	set_process(false)


func _tinted_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return material


func _new_batch(mesh: Mesh, material: Material, custom: bool) -> MultiMesh:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = not custom
	batch.use_custom_data = custom
	batch.mesh = mesh
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = batch
	instance.material_override = material
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
	return batch


func state_for(id: int) -> Dictionary:
	return _states.get(id, {}).duplicate()


func render_diagnostics() -> Dictionary:
	return {
		"characters": detailed_count,
		"animated_characters": enhanced_count,
		"classic_characters": detailed_count - enhanced_count,
		"markers": marker_count,
		"mesh_groups": _meshes.size(),
		"nodes": get_child_count(),
		"focused": _rings.instance_count if _rings != null else 0,
		"guard_badges": _badges.instance_count if _badges != null else 0,
		"battle_bars": _battle_hp.instance_count if _battle_hp != null else 0,
		"battle_hits": _battle_hit.instance_count if _battle_hit != null else 0,
		"animation_running": _clock_running,
		"animation_seconds": _clock_seconds,
		"animation_speed": _clock_speed,
		"interpolating": _moving.size(),
		"presentation_ghosts": _ghost_ids.size(),
	}


## The owner sets running false on pause or while this atlas isn't visible.
## An externally advanced authoritative tick is still displayed once when paused.
func set_animation_clock(running: bool, speed := 1.0) -> void:
	_clock_running = running
	_clock_speed = clampf(speed, 0.0625, 8.0) if is_finite(speed) else 1.0
	_sync_processing()


func set_battle_hits(hits: Dictionary) -> void:
	_hit_ticks = hits.duplicate()

## Only native public event records may trigger a one-shot action.
func set_motion_events(events: Array, tick: int) -> void:
	if tick < _events_tick:
		_attack_ticks.clear()
		_native_hit_ticks.clear()
		_death_ticks.clear()
	_events_tick = tick
	for records in [_attack_ticks, _native_hit_ticks]:
		for id in records.keys():
			if tick - int(records[id]) >= ACTION_TICKS:
				records.erase(id)
	for id in _death_ticks.keys():
		if tick - int(_death_ticks[id]) >= FALL_TICKS:
			_death_ticks.erase(id)
	for value in events:
		if not value is Dictionary:
			continue
		var at := int(value.get("tick", -1))
		if at < 0 or at > tick or tick - at >= FALL_TICKS:
			continue
		var kind = value.get("kind", {})
		if not kind is Dictionary:
			continue
		if kind.get("type") == "died":
			var id := int(kind.get("id", 0))
			if id > 0:
				_death_ticks[id] = maxi(int(_death_ticks.get(id,-1000)),at)
		elif kind.get("type") == "combat" and tick-at < ACTION_TICKS:
			var event = kind.get("event", {})
			if event is Dictionary and event.get("type") == "engaged" and int(event.get("damage",0)) > 0:
				var actor := int(event.get("attacker_id", 0))
				var defender := int(event.get("defender_id", 0))
				if actor > 0 and defender > 0 and actor != defender:
					_attack_ticks[actor] = maxi(int(_attack_ticks.get(actor,-1000)),at)
					_native_hit_ticks[defender] = maxi(int(_native_hit_ticks.get(defender,-1000)),at)

## Hunting events are authoritative but not resident-versus-resident combat.
func set_wildlife_events(events: Array, tick: int) -> void:
	for event in events:
		if not event is Dictionary or str(event.get("species","")) == "fish": continue
		if str(event.get("type","")) not in ["hit","harvested"]: continue
		var at := int(event.get("tick",-1))
		var actor := int(event.get("resident_id",0))
		if actor>0 and at>=0 and at<=tick and tick-at<ACTION_TICKS:
			_attack_ticks[actor]=maxi(int(_attack_ticks.get(actor,-1000)),at)

func reset_residents() -> void:
	_events_tick = -1
	_hit_ticks.clear()
	_attack_ticks.clear()
	_native_hit_ticks.clear()
	_death_ticks.clear()
	_event_subtick = 0.0
	_tick = -1
	_clock_seconds = 0.0
	_visual_elapsed = 0.0
	_sync_gpu_clock()
	update_residents([], _zoom)


func _sync_processing() -> void:
	set_process(_clock_running and (enhanced_count > 0 or not _moving.is_empty()))


func _sync_gpu_clock() -> void:
	if _motion_material != null:
		_motion_material.set_shader_parameter("motion_seconds", _clock_seconds)


func _set_source_tick(tick: int) -> bool:
	if tick < 0 or tick == _tick:
		return false
	_tick = tick
	_event_subtick = 0.0
	_visual_elapsed = 0.0
	# Anchor each cosmetic clock to native Tick; never extrapolate through
	# a stalled simulation or accumulate error across rate changes.
	_clock_seconds = float(tick % 640) * TICK_SECONDS
	_sync_gpu_clock()
	return true


func update_residents(entries: Array[Dictionary], zoom: float, tick := -1) -> void:
	if _marks == null:
		return
	_zoom = zoom
	var rewound := tick >= 0 and tick < _tick
	var new_tick := _set_source_tick(tick)
	var candidates: Array[Dictionary] = []
	# Avoid sorting/projecting more than the world can actually contain.
	for i in mini(entries.size(), MAX_RESIDENTS):
		if bool(entries[i].get("detail", false)):
			candidates.append(entries[i])
	candidates.sort_custom(_detail_before)
	var detailed: Dictionary = {}
	var enhanced: Dictionary = {}
	for i in mini(MAX_DETAIL, candidates.size()):
		var id := int(candidates[i].resident.id)
		detailed[id] = true
		if zoom <= ENHANCED_ZOOM and i < MAX_ENHANCED:
			enhanced[id] = true
	var previous := {} if rewound else _states
	_states = {}
	active_ids.clear()
	_moving.clear()
	_transient.clear()
	_ghost_ids.clear()
	for i in mini(entries.size(), MAX_RESIDENTS):
		var entry := entries[i]
		var resident: Dictionary = entry.resident
		var id := int(resident.id)
		if _states.has(id):
			continue
		var species := str(resident.get("species", "human")).to_lower()
		if species not in SPECIES:
			species = "human"
		var target: Vector3 = entry.position
		var past: Dictionary = previous.get(id, {})
		var old_position: Vector3 = past.get("position", target)
		var old_display: Vector3 = past.get("display_position", old_position)
		var delta := target - old_position
		var horizontal2 := Vector2(delta.x, delta.z).length_squared()
		var walked := horizontal2 > 0.001 and horizontal2 <= 9.0
		var shown := bool(detailed.has(id))
		var distant_before := not bool(past.get("detail", false))
		var activity := str(resident.get("activity", "idle"))
		var slot_motion := _activity_motion(activity, int(resident.get("energy",100)), _tick)
		var heading := atan2(delta.x, delta.z) if walked else float(past.get("heading", PI * 0.23))
		var stride := int(past.get("stride", 0)) ^ int(walked)
		var from := target
		var shown_position := target
		var left := 0.0
		var mode := slot_motion
		# At high speeds or after a seek, multiple native ticks can arrive in
		# one snapshot. An observed earlier move must not hide the resident's
		# authoritative current stationary action (e.g. already harvesting).
		if shown and walked and slot_motion == Motion.IDLE:
			mode = Motion.RUN if activity == "withdrawing" else Motion.WALK
			if _clock_running and not distant_before:
				from = old_display
				shown_position = old_display
				left = STEP_SECONDS
		elif shown and slot_motion == Motion.IDLE and not distant_before and old_position == target:
			var old_time := float(past.get("time_left", 0.0))
			if old_time > 0.0 and (_clock_running or not new_tick):
				from = past.from
				shown_position = old_display
				left = old_time
				mode = int(past.get("base_pose",Motion.WALK)) if int(past.get("base_pose",Motion.WALK)) in [Motion.WALK,Motion.RUN] else Motion.WALK
			elif not _clock_running and not new_tick and int(past.get("base_pose", 0)) in [Motion.WALK,Motion.RUN]:
				# Reopening a card or panning while paused cannot change the pose
				# of a resident that just performed a single native step.
				mode = int(past.get("base_pose",Motion.WALK))
		var tribe := int(resident.tribe_id) if resident.get("tribe_id") != null else 0
		var tint: Color = Color.from_hsv(fmod(float(tribe) * 0.382, 1.0), 0.52, 0.95) if tribe > 0 else NEUTRALS[SPECIES.find(species)]
		var phase := (((id % 128) * 157 + 39) & 127)
		_states[id] = {
			"species": species, "position": target, "display_position": shown_position, "from": from,
			"heading": heading, "stride": stride, "pose": mode, "base_pose":mode, "activity_pose": slot_motion,
			"ghost":false,"attack_tick":int(_attack_ticks.get(id,-1000)),"death_tick":-1000,"action_progress":-1.0,
			"rest_transition_tick": _tick if not past.is_empty() and slot_motion in [Motion.SLEEP,Motion.SIT] and int(past.get("activity_pose",-1)) != slot_motion else int(past.get("rest_transition_tick",-1000)),
			"rest_exit_tick": _tick if slot_motion==Motion.IDLE and int(past.get("activity_pose",-1)) in [Motion.SIT,Motion.SLEEP] else int(past.get("rest_exit_tick",-1000)),
			"rest_exit_sleep": int(past.get("activity_pose",-1))==Motion.SLEEP if slot_motion==Motion.IDLE and int(past.get("activity_pose",-1)) in [Motion.SIT,Motion.SLEEP] else bool(past.get("rest_exit_sleep",false)),
			"phase": phase, "time_left": left, "detail": shown, "enhanced": enhanced.has(id),
			"focused": bool(entry.get("focused", false)), "tint": tint,
			"guard": str(resident.get("combat_duty", "civilian")) == "guard",
			"activity": str(resident.get("activity","idle")),
			"health": clampi(int(resident.get("health",100)),0,100),
			"energy": clampi(int(resident.get("energy",100)),0,100),
			"hit_tick": maxi(int(_hit_ticks.get(id,-1000)),int(_native_hit_ticks.get(id,-1000))),
			"native_hit_tick": int(_native_hit_ticks.get(id,-1000)),
			"visual_offset": entry.get("visual_offset", Vector3.ZERO),
			"visual_scale": float(entry.get("visual_scale", 1.0)),
			"focus_marker_floor": float(entry.get("focus_marker_floor", -INF)),
			"indoors": bool(entry.get("indoors", false)),
			"indoor_marker": entry.get("indoor_marker", Vector3.ZERO),
		}
		active_ids.append(id)
		if enhanced.has(id):
			_apply_transient(_states[id])
			if _states[id].action_progress >= 0.0:
				_transient.append(id)
		if left > 0.0:
			_moving.append(id)
	# Nonliving visuals never enter active_ids or change the simulation. Only a
	# recently observed explicit native death can leave a short fallen image.
	if not rewound and zoom <= ENHANCED_ZOOM:
		var dead_ids: Array = _death_ticks.keys()
		dead_ids.sort()
		for dead_id in dead_ids:
			if _ghost_ids.size() >= MAX_GHOSTS or active_ids.size()+_ghost_ids.size() >= MAX_RESIDENTS or enhanced.size()+_ghost_ids.size() >= MAX_ENHANCED or detailed.size()+_ghost_ids.size() >= MAX_DETAIL:
				break
			if _states.has(dead_id) or not previous.has(dead_id) or _tick-int(_death_ticks[dead_id]) >= FALL_TICKS:
				continue
			var old: Dictionary = previous[dead_id]
			if not old.get("enhanced",false) or old.get("indoors",false):
				continue
			var ghost: Dictionary = old.duplicate(true)
			for key in ["ring_index","badge_index","battle_index","hit_index"]:
				ghost.erase(key)
			ghost.merge({"ghost":true,"guard":false,"focused":false,"health":0,"activity":"fallen","base_pose":Motion.FALL,"pose":Motion.FALL,"death_tick":int(_death_ticks[dead_id]),"attack_tick":-1000,"native_hit_tick":-1000,"hit_tick":-1000,"time_left":0.0},true)
			_states[dead_id] = ghost
			_ghost_ids.append(dead_id)
			_transient.append(dead_id)
			_apply_transient(ghost)
	_group()
	_render()
	_sync_processing()

func _event_age(at: int) -> float:
	return (float(_tick-at)+_event_subtick)*TICK_SECONDS if at >= 0 and at <= _tick else 100000.0

func _apply_transient(state: Dictionary) -> void:
	state.pose = state.base_pose
	state.action_progress = -1.0
	if state.ghost:
		state.pose = Motion.FALL
		state.action_progress = clampf(_event_age(int(state.death_tick))/0.55,0.0,1.0)
		return
	var attack := _event_age(int(state.attack_tick))
	var hit := _event_age(int(state.native_hit_tick))
	if int(state.attack_tick) == int(state.native_hit_tick) and attack < 0.4:
		if attack < 0.2:
			state.pose = Motion.SLASH
			state.action_progress = attack/0.2
		else:
			state.pose = Motion.HIT
			state.action_progress = (attack-0.2)/0.2
	elif hit < 0.35 and hit <= attack:
		state.pose = Motion.HIT
		state.action_progress = hit/0.35
	elif attack < 0.4:
		state.pose = Motion.SLASH
		state.action_progress = attack/0.4
	elif state.base_pose in [Motion.SIT,Motion.SLEEP]:
		var rest_age := _event_age(int(state.get("rest_transition_tick",-1000)))
		if rest_age < 0.35:
			state.pose = Motion.SIT_DOWN if state.base_pose == Motion.SIT else Motion.LIE_DOWN
			state.action_progress = rest_age/0.35
	elif state.base_pose == Motion.IDLE:
		var exit_age := _event_age(int(state.get("rest_exit_tick",-1000)))
		if exit_age < 0.35:
			state.pose = Motion.GET_UP
			# Two exact 6-bit progress ranges within the 7-bit pose slot.
			state.action_progress = float(roundi(exit_age/0.35*63.0)+(64 if state.get("rest_exit_sleep",false) else 0))/127.0

func _activity_motion(activity: String, energy: int = 100, tick: int = -1) -> int:
	match activity:
		"gathering":
			return Motion.GATHER
		"working":
			return Motion.WORK
		"eating":
			return Motion.EAT
		"resting":
			if tick < 0:
				return Motion.REST
			var day_tick := (tick % 1200 + 300) % 1200
			return Motion.SLEEP if energy <= 30 or day_tick < 250 or day_tick >= 1000 else Motion.SIT
		"fighting":
			return Motion.READY
		_:
			return Motion.IDLE


func _detail_before(a: Dictionary, b: Dictionary) -> bool:
	var af := bool(a.get("focused", false))
	var bf := bool(b.get("focused", false))
	if af != bf:
		return af
	var ad := float(a.get("distance", 0.0))
	var bd := float(b.get("distance", 0.0))
	return ad < bd if ad != bd else int(a.resident.id) < int(b.resident.id)


func _group() -> void:
	_groups.clear()
	_groups["marks"] = []
	_groups["rings"] = []
	_groups["badges"] = []
	_groups["battle"] = []
	_groups["hits"] = []
	detailed_count = 0
	enhanced_count = 0
	for id in active_ids + _ghost_ids:
		var state: Dictionary = _states[id]
		if state.detail:
			var species: String = state.species
			var key := species + ":rig" if state.enhanced else species + ":classic"
			if not _meshes.has(key):
				var mesh: ArrayMesh = Models.mesh_for(species) if state.enhanced else ClassicModels.mesh_for(species)
				if state.enhanced and mesh.custom_aabb == AABB():
					mesh.custom_aabb = mesh.get_aabb().grow(1.7)
				var material := _motion_material if state.enhanced else ClassicModels.model_material()
				_meshes[key] = _new_batch(mesh, material, true)
			if not _groups.has(key):
				_groups[key] = []
			state.mesh_key = key
			state.mesh_index = _groups[key].size()
			_groups[key].append(id)
			detailed_count += 1
			enhanced_count += int(state.enhanced)
			if state.guard and not state.ghost:
				state.badge_index = _groups.badges.size()
				_groups.badges.append(id)
		elif not state.indoors:
			_groups.marks.append(id)
		if not state.ghost and not state.indoors and (state.guard or state.activity in ["fighting","withdrawing"]):
			state.battle_index = _groups.battle.size()
			_groups.battle.append(id)
		if not state.ghost and not state.indoors and _tick >= 0 and _tick - int(state.hit_tick) in range(9):
			state.hit_index = _groups.hits.size()
			_groups.hits.append(id)
		if state.focused:
			state.ring_index = _groups.rings.size()
			_groups.rings.append(id)
	marker_count = _groups.marks.size()
	for key in _meshes.keys():
		_set_count(_meshes[key], _groups[key].size() if _groups.has(key) else 0)
	_set_count(_marks, marker_count)
	_set_count(_rings, _groups.rings.size())
	_set_count(_badges, _groups.badges.size())
	_set_count(_battle_back, _groups.battle.size())
	_set_count(_battle_hp, _groups.battle.size())
	_set_count(_battle_energy, _groups.battle.size())
	_set_count(_battle_hit, _groups.hits.size())


func _set_count(batch: MultiMesh, count: int) -> void:
	if count != batch.instance_count:
		batch.instance_count = count


func _process(delta: float) -> void:
	if not _clock_running or (enhanced_count == 0 and _moving.is_empty()):
		return
	var step_delta := minf(maxf(0.0,delta)*_clock_speed,maxf(0.0,maxf(1.0,_clock_speed)*TICK_SECONDS-_visual_elapsed))
	_visual_elapsed+=step_delta
	_event_subtick = minf(0.999,_event_subtick+step_delta/TICK_SECONDS)
	if enhanced_count > 0:
		_clock_seconds = fposmod(_clock_seconds + step_delta, CLOCK_PERIOD)
		_sync_gpu_clock()
	# The shared shader moves every nearby pose using only the uniform time.
	# CPU work per frame is limited to actors between recent native tiles.
	var i := _moving.size() - 1
	while i >= 0:
		var state: Dictionary = _states[_moving[i]]
		var left := maxf(0.0, float(state.time_left) - step_delta)
		state.time_left = left
		var from: Vector3 = state.from
		var target: Vector3 = state.position
		var t := 1.0 - left / STEP_SECONDS
		state.display_position = from.lerp(target, t) + Vector3.UP * sin(t * PI) * 0.050
		if left <= 0.0:
			state.display_position = target
			state.base_pose = state.activity_pose
			_apply_transient(state)
			_moving.remove_at(i)
		_render_detail(state, left <= 0.0)
		if state.has("ring_index"):
			_render_ring(state)
		if state.has("badge_index"):
			_render_badge(state)
		if state.has("battle_index"):
			_render_battle_bar(state)
		if state.has("hit_index"):
			_render_hit(state)
		i -= 1
	for transient_id in _transient:
		var actor: Dictionary = _states.get(transient_id,{})
		if actor.is_empty():
			continue
		_apply_transient(actor)
		_render_detail(actor,true)
	_sync_processing()


func _render_detail(state: Dictionary, update_pose: bool) -> void:
	var batch: MultiMesh = _meshes[state.mesh_key]
	var scale := float(state.visual_scale)
	var pos: Vector3 = state.display_position + state.visual_offset
	var i := int(state.mesh_index)
	batch.set_instance_transform(i, Transform3D(Basis(Vector3.UP, state.heading).scaled(Vector3.ONE * scale), pos))
	if update_pose:
		var custom: Color = state.tint
		var phase := int(state.phase)
		if int(state.pose) in [Motion.WALK,Motion.RUN]:
			phase = (phase + 64 * int(state.stride)) & 127
		if state.action_progress >= 0.0:
			phase = roundi(clampf(state.action_progress,0.0,1.0)*127.0)
		custom.a = float(128 * int(state.pose) + phase) / 2048.0 if state.enhanced else 1.0
		batch.set_instance_custom_data(i, custom)


func _render_ring(state: Dictionary) -> void:
	var scale := float(state.visual_scale) if state.detail else clampf(_zoom / 48.0, 1.0, 11.0)
	var pos: Vector3 = state.display_position + (state.visual_offset if state.detail else Vector3.ZERO)
	pos.y = maxf(pos.y, float(state.focus_marker_floor))
	if state.indoors:
		pos = state.indoor_marker
		# Keep a small physical roof ring; the badge carries far-zoom legibility.
		scale = 1.0
	var i := int(state.ring_index)
	var raised := pos + Vector3.UP * (scale * 0.05)
	state.focus_ring_position = raised
	_rings.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ONE * scale), raised))
	_rings.set_instance_color(i, GOLD)


func _render_badge(state: Dictionary) -> void:
	var rotation := Basis(Vector3.UP, state.heading)
	var pos: Vector3 = state.display_position + state.visual_offset
	var scale := float(state.visual_scale)
	var height := 0.69 if state.species == "dwarf" else 0.85
	var chest := rotation * Vector3(0.095, height, 0.24) * scale
	var basis := rotation.rotated(Vector3.MODEL_FRONT, PI * 0.25).scaled(Vector3.ONE * scale)
	var i := int(state.badge_index)
	_badges.set_instance_transform(i, Transform3D(basis, pos + chest))
	_badges.set_instance_color(i, Color("#a8e8f6"))


## Keep faction tint on the neutral body; the bar is a pure native HP/energy indicator.
func _render_battle_bar(state: Dictionary) -> void:
	var scale := float(state.visual_scale) if state.detail else clampf(_zoom/48.0,1.0,6.0)
	var pos: Vector3 = state.display_position + (state.visual_offset if state.detail else Vector3.ZERO)
	var center := pos + Vector3.UP * (1.28 * scale)
	var width := 0.82 * scale
	var i := int(state.battle_index)
	var hp := float(state.health) / 100.0
	var energy := float(state.energy) / 100.0
	_battle_back.set_instance_transform(i, Transform3D(Basis().scaled(Vector3(width,2.3*scale,2.0*scale)),center))
	_battle_back.set_instance_color(i, Color("#1a2727"))
	var bar_y := center.y + 0.065 * scale
	var hp_pos := Vector3(center.x - width*(1.0-hp)*0.5,bar_y,center.z+0.055*scale)
	_battle_hp.set_instance_transform(i,Transform3D(Basis().scaled(Vector3(maxf(0.01,width*hp),scale,scale)),hp_pos))
	_battle_hp.set_instance_color(i,Color("#66d78d") if hp>0.55 else (Color("#f6cc65") if hp>0.25 else Color("#fc735e")))
	var energy_pos := Vector3(center.x-width*(1.0-energy)*0.5,center.y-0.072*scale,center.z+0.055*scale)
	_battle_energy.set_instance_transform(i,Transform3D(Basis().scaled(Vector3(maxf(0.01,width*energy),0.7*scale,scale)),energy_pos))
	_battle_energy.set_instance_color(i,Color("#72cbff"))

func _render_hit(state: Dictionary) -> void:
	var age := clampf(float(_tick-int(state.hit_tick))/8.0,0.0,1.0)
	var scale := (0.9+age*0.8) * (float(state.visual_scale) if state.detail else clampf(_zoom/48.0,1.0,6.0))
	var pos: Vector3 = state.display_position + (state.visual_offset if state.detail else Vector3.ZERO)
	var i := int(state.hit_index)
	_battle_hit.set_instance_transform(i,Transform3D(Basis().scaled(Vector3(scale,0.9,scale)),pos+Vector3.UP*0.10))
	_battle_hit.set_instance_color(i,Color("#ff8b5e").lerp(Color("#eec05e"),age))

func _render() -> void:
	for key in _meshes.keys():
		for id: int in _groups.get(key, []):
			_render_detail(_states[id], true)
	for i in _groups.marks.size():
		var state: Dictionary = _states[_groups.marks[i]]
		var scale := clampf(_zoom / 48.0, 1.0, 11.0)
		var pos: Vector3 = state.position
		_marks.set_instance_transform(i, Transform3D(Basis(Vector3.UP, PI * 0.25).scaled(Vector3.ONE * scale), pos + Vector3.UP * (scale * 0.26)))
		_marks.set_instance_color(i, GOLD if state.focused else state.tint)
	for id: int in _groups.rings:
		_render_ring(_states[id])
	for id: int in _groups.badges:
		_render_badge(_states[id])

	for id: int in _groups.battle:
		_render_battle_bar(_states[id])
	for id: int in _groups.hits:
		_render_hit(_states[id])
