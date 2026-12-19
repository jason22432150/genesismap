extends Node3D
## Persistent GPU batches for nearby figures and distant symbols. No node per resident.
const Models = preload("res://resident_meshes.gd")
const SPECIES := ["human", "elf", "dwarf", "orc"]
const MAX_RESIDENTS := 1000
const MAX_DETAIL := 192
const STEP_SECONDS := 0.16
const GOLD := Color("#ffe89e")
const NEUTRALS := [Color("#8cb8d4"), Color("#add49d"), Color("#d4a9cc"), Color("#b8a9e9")]

var detailed_count := 0
var marker_count := 0
var active_ids: Array[int] = []
var _states: Dictionary = {}
var _groups: Dictionary = {}
var _meshes: Dictionary = {}
var _marks: MultiMesh
var _rings: MultiMesh
var _badges: MultiMesh
var _zoom := 26.0

func _ready() -> void:
	var gem := CylinderMesh.new()
	gem.radial_segments = 4
	gem.rings = 0
	gem.top_radius = 0.0
	gem.bottom_radius = 0.19
	gem.height = 0.38
	_marks = _new_batch(gem, _tinted_material(true), false)
	var ring := TorusMesh.new()
	ring.inner_radius = 0.37
	ring.outer_radius = 0.46
	ring.rings = 20
	ring.ring_segments = 6
	_rings = _new_batch(ring, _tinted_material(true), false)
	var badge := BoxMesh.new()
	badge.size = Vector3(0.17, 0.17, 0.038)
	_badges = _new_batch(badge, _tinted_material(true), false)
	set_process(false)

func _tinted_material(unlit: bool) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	if unlit:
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
		"markers": marker_count,
		"mesh_groups": _meshes.size(),
		"nodes": get_child_count(),
		"focused": _rings.instance_count if _rings != null else 0,
		"guard_badges": _badges.instance_count if _badges != null else 0,
	}

func reset_residents() -> void:
	update_residents([], _zoom)

func update_residents(entries: Array[Dictionary], zoom: float) -> void:
	if _marks == null:
		return
	_zoom = zoom
	var candidates: Array[Dictionary] = []
	for entry in entries:
		if bool(entry.get("detail", false)):
			candidates.append(entry)
	candidates.sort_custom(_detail_before)
	var detailed: Dictionary = {}
	for i in mini(MAX_DETAIL, candidates.size()):
		detailed[int(candidates[i].resident.id)] = true
	var previous := _states
	_states = {}
	active_ids.clear()
	for entry in entries:
		var resident: Dictionary = entry.resident
		var id := int(resident.id)
		if _states.size() >= MAX_RESIDENTS or _states.has(id):
			continue
		var species := str(resident.get("species", "human")).to_lower()
		if species not in SPECIES:
			species = "human"
		var target: Vector3 = entry.position
		var past: Dictionary = previous.get(id, {})
		var old_position: Vector3 = past.get("position", target)
		var old_display: Vector3 = past.get("display_position", old_position)
		var old_from: Vector3 = past.get("from", old_display)
		var old_left: float = float(past.get("time_left", 0.0))
		var delta := target - old_position
		var walked := Vector2(delta.x, delta.z).length_squared() > 0.001
		var shown := bool(detailed.has(id))
		var from := old_display if walked and delta.length_squared() <= 9.0 and shown else target
		var left := STEP_SECONDS if from != target else 0.0
		if shown and not walked and old_left > 0.0 and old_position == target:
			from = old_from
			left = old_left
		var heading := atan2(delta.x, delta.z) if walked else float(past.get("heading", PI * 0.23))
		var stride := int(past.get("stride", 0)) ^ int(walked)
		var pose := stride + 1 if left > 0.0 else 0
		var shown_position := old_display if left > 0.0 else target
		var tribe := int(resident.tribe_id) if resident.get("tribe_id") != null else 0
		var tint: Color = Color.from_hsv(fmod(float(tribe) * 0.382, 1.0), 0.52, 0.95) if tribe > 0 else NEUTRALS[SPECIES.find(species)]
		_states[id] = {
			"species": species, "position": target, "display_position": shown_position, "from": from,
			"heading": heading, "stride": stride, "pose": pose, "time_left": left, "detail": shown,
			"focused": bool(entry.get("focused", false)), "tint": tint,
			"guard": str(resident.get("combat_duty", "civilian")) == "guard",
			"visual_offset": entry.get("visual_offset", Vector3.ZERO),
			"visual_scale": float(entry.get("visual_scale", 1.0)),
		}
		active_ids.append(id)
	_group()
	_render()
	set_process(_has_movement())

func _detail_before(a: Dictionary, b: Dictionary) -> bool:
	var af := bool(a.get("focused", false))
	var bf := bool(b.get("focused", false))
	if af != bf:
		return af
	var ad := float(a.get("distance", 0.0))
	var bd := float(b.get("distance", 0.0))
	return ad < bd if ad != bd else int(a.resident.id) < int(b.resident.id)

func _has_movement() -> bool:
	for id in active_ids:
		if float(_states[id].time_left) > 0.0:
			return true
	return false

func _group() -> void:
	_groups.clear()
	_groups["marks"] = []
	_groups["rings"] = []
	_groups["badges"] = []
	detailed_count = 0
	for id in active_ids:
		var state: Dictionary = _states[id]
		if state.detail:
			var pose := int(state.pose)
			var key := str(state.species) + str(pose)
			if not _meshes.has(key):
				_meshes[key] = _new_batch(Models.mesh_for(state.species, pose), Models.model_material(), true)
			if not _groups.has(key):
				_groups[key] = []
			_groups[key].append(id)
			detailed_count += 1
			if state.guard:
				_groups.badges.append(id)
		else:
			_groups.marks.append(id)
		if state.focused:
			_groups.rings.append(id)
	marker_count = _groups.marks.size()
	for key in _meshes.keys():
		_set_count(_meshes[key], _groups[key].size() if _groups.has(key) else 0)
	_set_count(_marks, marker_count)
	_set_count(_rings, _groups.rings.size())
	_set_count(_badges, _groups.badges.size())

func _set_count(batch: MultiMesh, count: int) -> void:
	# Do not reallocate GPU buffers for every tick with an unchanged batch size.
	if count != batch.instance_count:
		batch.instance_count = count

func _process(delta: float) -> void:
	var regroup := false
	for id in active_ids:
		var state: Dictionary = _states[id]
		var left := float(state.time_left)
		if left <= 0.0:
			continue
		state.time_left = maxf(0.0, left - delta)
		var from: Vector3 = state.from
		var target: Vector3 = state.position
		var t := 1.0 - float(state.time_left) / STEP_SECONDS
		state.display_position = from.lerp(target, t) + Vector3.UP * sin(t * PI) * 0.065
		if float(state.time_left) <= 0.0:
			state.display_position = target
			state.pose = 0
			regroup = true
	if regroup:
		_group()
	_render(false)
	set_process(_has_movement())

func _render(include_markers := true) -> void:
	for key in _meshes.keys():
		var batch: MultiMesh = _meshes[key]
		var ids: Array = _groups.get(key, [])
		for i in ids.size():
			var state: Dictionary = _states[ids[i]]
			var scale := float(state.visual_scale)
			var pos: Vector3 = state.display_position + state.visual_offset
			batch.set_instance_transform(i, Transform3D(Basis(Vector3.UP, state.heading).scaled(Vector3.ONE * scale), pos))
			# RGB custom data dyes cloth only; the original skin/hair colors remain in the shared mesh.
			batch.set_instance_custom_data(i, state.tint)
	if include_markers:
		for i in _groups.marks.size():
			var state: Dictionary = _states[_groups.marks[i]]
			var scale := clampf(_zoom / 48.0, 1.0, 11.0)
			var pos: Vector3 = state.position
			_marks.set_instance_transform(i, Transform3D(Basis(Vector3.UP, PI * 0.25).scaled(Vector3.ONE * scale), pos + Vector3.UP * (scale * 0.26)))
			_marks.set_instance_color(i, GOLD if state.focused else state.tint)
	for i in _groups.rings.size():
		var state: Dictionary = _states[_groups.rings[i]]
		var scale := float(state.visual_scale) if state.detail else clampf(_zoom / 48.0, 1.0, 11.0)
		var pos: Vector3 = state.display_position + (state.visual_offset if state.detail else Vector3.ZERO)
		_rings.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ONE * scale), pos + Vector3.UP * (scale * 0.05)))
		_rings.set_instance_color(i, GOLD)
	for i in _groups.badges.size():
		var state: Dictionary = _states[_groups.badges[i]]
		var rotation := Basis(Vector3.UP, state.heading)
		var pos: Vector3 = state.display_position + state.visual_offset
		var scale := float(state.visual_scale)
		var height := 0.69 if state.species == "dwarf" else 0.85
		var chest := rotation * Vector3(0.095, height, 0.24) * scale
		var basis := rotation.rotated(Vector3.MODEL_FRONT, PI * 0.25).scaled(Vector3.ONE * scale)
		_badges.set_instance_transform(i, Transform3D(basis, pos + chest))
		_badges.set_instance_color(i, Color("#a8e8f6"))
