extends RefCounted
## True native residents and main-scene input. Pixel evidence is in the
## companion real-Godot display probe, not simulated by the headless runner.
const Detail = preload("res://resident_detail_meshes.gd")
const Layer = preload("res://resident_layer.gd")
const InputProbe = preload("res://continuous_atlas_smoke.gd")
const KINDS := ["human", "elf", "dwarf", "orc"]
const STARTS := [Vector2i(29, 35), Vector2i(31, 33), Vector2i(33, 31), Vector2i(35, 29)]

static func exercise(app: Control) -> String:
	var previous := {"world": app.world, "mode": app.mode, "speed": app.speed_index, "paused": app.paused}
	app._set_paused(true)
	app._set_speed(0)
	app.world = ClassDB.instantiate("GenesisWorld")
	var issue := await _verify(app)
	app._set_paused(true)
	app.world = previous.world
	app._set_mode(previous.mode)
	app._after_world_change()
	app._set_speed(previous.speed)
	app.speed_select.select(app.speed_select.get_item_index(previous.speed))
	app._set_paused(previous.paused)
	await app.get_tree().process_frame
	if issue.is_empty():
		print("GENESIS_ARTICULATED_RESIDENTS_UI_OK")
	return issue

static func _settle(app: Control) -> void:
	for i in 4:
		await app.get_tree().process_frame

static func _verify(app: Control) -> String:
	for kind: String in KINDS:
		var mesh := Detail.mesh_for(kind)
		if mesh == null or mesh.get_surface_count() != 1:
			return "the detailed %s character is not one shared surface" % kind
		var arrays := mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indexes: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var custom: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
		if indexes.size() < 900 or indexes.size() > 2700 or custom.size() != 4 * verts.size():
			return "the %s model exceeds the mesh budget or lost per-vertex joints" % kind
		var joints := {}
		for offset in range(0, custom.size(), 4):
			joints[int(custom[offset])] = true
		if joints.size() != 6 or not joints.has(5):
			return "%s did not retain torso, four articulated limbs and the visual-only slash cue" % kind

	var world: Object = app.world
	app._set_mode(app.Mode.EDITOR)
	if not world.begin_world_sized(918, 64, 64) or not world.edit_rect(19, 19, 45, 45, 0, 0, 0).ok or not world.edit_rect(19, 19, 45, 45, 1, 2, 0).ok:
		return "native motion fixture could not prepare land"
	if not world.deposit_brush(32, 32, 12, 1, 40, 100).ok:
		return "native motion fixture could not place finite forage"
	app._after_world_change()
	app._set_mode(app.Mode.GOD)
	for i in STARTS.size():
		if not world.queue_resident_at(i, STARTS[i].x, STARTS[i].y):
			return "native motion fixture could not queue a model"
	if world.advance_ticks(1) != 1:
		return "native motion fixture could not spawn four residents"
	app._set_mode(app.Mode.OBSERVER)
	app._focus_detail(Vector2i(32, 32))
	var view: Control = app.world_atlas
	view.focus_tile(Vector2i(32, 32), true, 15.5)
	await _settle(app)
	var layer: Node3D = view.resident_layer
	var counts: Dictionary = layer.render_diagnostics()
	if counts.get("animated_characters") != 4 or counts.get("classic_characters") != 0 or counts.focused != 0:
		return "view did not use the articulated tier at standard tracking zoom"
	var person: Dictionary = app.ui_snapshot.residents[0]
	var id := int(person.id)
	var starting: Vector3 = layer.state_for(id).position
	InputProbe._click(app, view.get_global_transform_with_canvas() * view.screen_at(Vector2i(int(person.x), int(person.y))))
	await _settle(app)
	if app.follow_id != id or layer.render_diagnostics().focused != 1:
		return "clicking the real near sprite lost the followed resident/ring"

	var walk := false
	var found_food := false
	for i in 180:
		if world.advance_ticks(1) != 1:
			return "native resident work fixture could not advance a tick"
		var frame: Dictionary = JSON.parse_string(world.view_json())
		var current: Dictionary = frame.residents[0]
		var pos := Vector2(int(current.x), int(current.y))
		if not walk and pos.distance_to(Vector2(starting.x, starting.z)) >= 0.9:
			app._refresh()
			var step: Dictionary = layer.state_for(id)
			var delta: Vector3 = step.position - starting
			var facing := atan2(delta.x, delta.z)
			walk = int(step.pose) == Layer.Motion.WALK and absf(angle_difference(facing, step.heading)) < 0.05
			if not walk or not Vector3(step.position).is_equal_approx(step.display_position):
				return "a stepped native move did not rotate the near model and settle in one paused step"
		if str(current.activity) == "gathering":
			app._refresh()
			var gather: Dictionary = layer.state_for(id)
			if int(gather.pose) != Layer.Motion.GATHER or int(gather.activity_pose) != Layer.Motion.GATHER:
				return "a genuine native gathering tick did not reach its gesture"
			found_food = true
		if walk and found_food:
			break
	if not walk or not found_food:
		return "fixture did not observe actual walking and gathering"
	var before: Dictionary = layer.render_diagnostics()
	var display: Vector3 = layer.state_for(id).display_position
	var authoritative: String = world.snapshot_json()
	await app.get_tree().create_timer(0.10).timeout
	if layer.render_diagnostics().animation_seconds != before.animation_seconds or layer.state_for(id).display_position != display:
		return "paused character animation drifted without a simulation tick"
	app.speed_select.select(app.speed_select.get_item_index(2))
	app.speed_select.item_selected.emit(app.speed_select.get_item_index(2))
	app._set_paused(false)
	app.timeline.stop() # Hold the real native gathering state while illustrating its moving pose.
	await app.get_tree().create_timer(0.12).timeout
	var animated: Dictionary = layer.render_diagnostics()
	if not animated.animation_running or animated.animation_speed != 4.0 or animated.animation_seconds == before.animation_seconds or authoritative != world.snapshot_json():
		return "native motion presentation did not follow the player's time speed without changing simulation"
	app._set_paused(true)

	var crowd: Array[Dictionary] = []
	for index in 1000:
		var resident := {"id": index + 1001, "species": KINDS[index % 4], "activity": "gathering",
			"combat_duty": "guard" if index == 0 else "civilian", "tribe_id": 1}
		var origin := Vector3(24 + index % 30, 0.8, 24 + (index / 30.0))
		crowd.append({"resident":resident, "position":origin, "detail":true, "distance":float(index),
			"focused":index == 0})
	layer.update_residents(crowd, 15.5, -1)
	counts = layer.render_diagnostics()
	if counts.animated_characters != 64 or counts.classic_characters != 128 or counts.characters != 192 or counts.markers != 808 or counts.nodes > 32:
		return "crowd exceeded the close-rig / medium silhouette / distant marker budget: %s" % str(counts)
	if not layer.state_for(1001).get("enhanced", false) or counts.guard_badges < 1:
		return "followed guard did not retain near tier and role cue in a crowded scene"
	for item: Dictionary in crowd:
		item.detail = false
	layer.update_residents(crowd, 300, -1)
	layer.set_animation_clock(true, 8.0)
	var far: Dictionary = layer.render_diagnostics()
	await _settle(app)
	if not far.animated_characters == 0 or far.markers != 1000 or layer.is_processing() or layer.render_diagnostics().animation_seconds != far.animation_seconds:
		return "far-only map still processed animation or lost residents"
	layer.set_animation_clock(false, 1.0)
	layer.reset_residents()
	return ""
