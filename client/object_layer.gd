extends Node3D
## Object visuals are read-only clients of the native map. A fixed number of
## GPU batches handles authored terrain deposits and anchored tribe sites.

const Models = preload("res://object_meshes.gd")
const RESOURCES := ["food", "wood", "stone"]
const BUILDINGS := ["camp", "settlement", "warehouse", "workshop"]
const MAX_RESOURCE_INPUT := 48 * 48
const MAX_DETAILED_RESOURCES := 320
const MAX_COARSE_RESOURCES := 192
const MAX_SITES := 1000
const MAX_DETAILED_SITE_MODELS := 192
const INVALID := Vector2i(-1, -1)

# Relative visual offsets only. Every part belongs to the same native site tile.
const COMPOUND_LAYOUT := [
	Vector2(-0.22, -0.22), Vector2(0.22, -0.22),
	Vector2(-0.22, 0.22), Vector2(0.22, 0.22),
]

var _batches: Dictionary = {}
var _transforms: Dictionary = {}
var _deposit_states: Dictionary = {}
var _site_states: Dictionary = {}
var _deposit_hits: Array[Dictionary] = []
var _site_hits: Array[Dictionary] = []
var _mesh_pick_data: Dictionary = {}
var _detail_deposits := 0
var _coarse_deposits := 0
var _detail_sites := 0
var _detail_site_models := 0
var _coarse_sites := 0
var _deposit_uploads := 0
var _site_uploads := 0
var _transform_writes := 0

func update_deposits(entries: Array[Dictionary], zoom: float = 26.0) -> void:
	var ranked: Array[Dictionary] = []
	var seen: Dictionary = {}
	for i in mini(MAX_RESOURCE_INPUT, entries.size()):
		var raw := entries[i]
		var kind := str(raw.get("kind", ""))
		if kind not in RESOURCES:
			continue
		var row := _tile_entry(raw)
		if row.is_empty() or seen.has(row.tile):
			continue
		var amount := clampi(int(raw.get("strength", 1)), 0, 1000)
		if amount == 0:
			continue
		seen[row.tile] = true
		row.kind = kind
		row.strength = amount
		row.shared_site = bool(raw.get("shared_site", false))
		ranked.append(row)
	ranked.sort_custom(_before)

	var next: Dictionary = {}
	var buckets: Dictionary = {}
	var pixel_scale := _coarse_scale(zoom)
	var region_span := clampi(roundi(pixel_scale * 4.0), 3, 48)
	_deposit_states.clear()
	_deposit_hits.clear()
	_detail_deposits = 0
	_coarse_deposits = 0
	for row in ranked:
		var detail: bool = row.detail and _detail_deposits < MAX_DETAILED_RESOURCES
		var tile: Vector2i = row.tile
		var kind := str(row.kind)
		var scale := 0.73 + 0.27 * sqrt(float(row.strength) / 1000.0)
		if detail:
			_detail_deposits += 1
		else:
			if _coarse_deposits == MAX_COARSE_RESOURCES:
				continue
			@warning_ignore("integer_division")
			var bucket := Vector3i(tile.x / region_span, tile.y / region_span, RESOURCES.find(kind))
			if buckets.has(bucket):
				continue
			buckets[bucket] = true
			_coarse_deposits += 1
			scale *= pixel_scale
		var model_position: Vector3 = row.position
		if detail and row.shared_site:
			# Buildings keep the rear of their native tile; the resource sits
			# in the front lane rather than overlapping the camp model.
			model_position += Vector3(0, 0, 0.365)
			scale = minf(scale, 0.285)
		var transform := _transform(model_position, scale)
		_append(next, "r", kind, detail, transform)
		_deposit_states[tile] = {
			"kind": kind, "detail": detail, "position": row.position,
			"model_position": model_position, "shared_site": bool(row.shared_site),
			"strength": int(row.strength), "scale": scale,
		}
		if detail:
			_add_hit(_deposit_hits, kind, tile, transform)
	if _upload("r", next):
		_deposit_uploads += 1

func update_sites(entries: Array[Dictionary], zoom: float = 26.0) -> void:
	var ranked: Array[Dictionary] = []
	var seen: Dictionary = {}
	for i in mini(MAX_SITES, entries.size()):
		var raw := entries[i]
		var row := _tile_entry(raw)
		if row.is_empty() or seen.has(row.tile):
			continue
		seen[row.tile] = true
		var camp: Dictionary = raw.get("camp", {})
		var economy: Dictionary = camp.get("economy", {})
		var list: Array[String] = ["camp"]
		for kind: String in ["settlement", "warehouse", "workshop"]:
			if bool(economy.get(kind, false)):
				list.append(kind)
		row.parts = list
		row.tribe_id = int(camp.get("id", 0))
		row.shared_deposit = bool(raw.get("shared_deposit", false))
		ranked.append(row)
	ranked.sort_custom(_before)

	var next: Dictionary = {}
	var pixel_scale := _coarse_scale(zoom)
	_site_states.clear()
	_site_hits.clear()
	_detail_sites = 0
	_detail_site_models = 0
	_coarse_sites = 0
	for row in ranked:
		var tile: Vector2i = row.tile
		var parts: Array[String] = row.parts
		var available := MAX_DETAILED_SITE_MODELS - _detail_site_models
		var detail: bool = row.detail and parts.size() <= available
		var positions: Array[Vector3] = []
		var rendered: Array[String] = []
		var anchor: Vector3 = row.position
		var hue := fmod(float(row.tribe_id) * 0.382, 1.0)
		var site_tint := Color.WHITE.lerp(Color.from_hsv(hue, 0.52, 0.95), 0.22) if int(row.tribe_id) > 0 else Color.WHITE
		if detail:
			_detail_sites += 1
			_detail_site_models += parts.size()
			for kind in parts:
				var inset: Vector2 = COMPOUND_LAYOUT[BUILDINGS.find(kind)] if parts.size() > 1 else Vector2.ZERO
				var scale := 0.48 if parts.size() > 1 else 0.93
				if row.shared_deposit:
					if parts.size() > 1:
						inset.y = -0.27 if inset.y < 0.0 else 0.055
						scale = 0.42
					else:
						inset.y = -0.12
						scale = 0.70
				var position := anchor + Vector3(inset.x, 0.0, inset.y)
				var transform := _transform(position, scale)
				_append(next, "s", kind, true, transform, site_tint)
				_add_hit(_site_hits, kind, tile, transform)
				positions.append(position)
				rendered.append(kind)
		else:
			# Distant sites show one actual model of the most advanced structure.
			# This is a visual simplification, not a separate new world object.
			var symbol: String = parts.back()
			_coarse_sites += 1
			_append(next, "s", symbol, false, _transform(anchor, pixel_scale), site_tint)
			positions.append(anchor)
			rendered.append(symbol)
		_site_states[tile] = {
			"tribe_id": int(row.tribe_id), "position": anchor, "detail": detail,
			"kinds": rendered, "model_positions": positions, "all_kinds": parts, "tint": site_tint,
			"shared_deposit": bool(row.shared_deposit),
		}
	if _upload("s", next):
		_site_uploads += 1

func _tile_entry(raw: Dictionary) -> Dictionary:
	var tile_value: Variant = raw.get("tile", INVALID)
	var position_value: Variant = raw.get("position")
	if not tile_value is Vector2i or not position_value is Vector3:
		return {}
	var tile: Vector2i = tile_value
	var position: Vector3 = position_value
	if tile.x < 0 or tile.y < 0 or not position.is_finite():
		return {}
	var distance := float(raw.get("distance", 0.0))
	var selected := bool(raw.get("selected", raw.get("focused", false)))
	return {
		"tile": tile, "position": position,
		"selected": selected, "detail": bool(raw.get("detail", true)),
		"distance": maxf(distance, 0.0) if is_finite(distance) else INF,
	}

func _before(a: Dictionary, b: Dictionary) -> bool:
	if a.selected != b.selected:
		return a.selected
	if a.detail != b.detail:
		return a.detail
	if a.distance != b.distance:
		return a.distance < b.distance
	var ap: Vector2i = a.tile
	var bp: Vector2i = b.tile
	return ap.y < bp.y if ap.y != bp.y else ap.x < bp.x

func _coarse_scale(zoom: float) -> float:
	# Quantizing screen-relevant scaling avoids GPU writes on tiny zoom changes.
	var finite := zoom if is_finite(zoom) else 26.0
	return clampf(roundf(finite / 16.0) * 0.25, 1.0, 12.0)

func _transform(position: Vector3, scale: float) -> Transform3D:
	return Transform3D(Basis().scaled(Vector3.ONE * scale), position)

func _append(groups: Dictionary, prefix: String, kind: String, detail: bool, transform: Transform3D, tint: Color = Color.WHITE) -> void:
	var key := "%s:%s:%s" % [prefix, "near" if detail else "coarse", kind]
	if not groups.has(key):
		groups[key] = []
	var instances: Array = groups[key]
	instances.append([transform, tint])

func _make_batch(key: String) -> MultiMesh:
	var kind := key.get_slice(":", 2)
	var mesh := Models.mesh_for(kind) if key.get_slice(":", 1) == "near" else Models.coarse_mesh_for(kind)
	if mesh == null:
		return null
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	# The GLES3 instancing path needs an explicit instance color. Resources use
	# white; sites retain a light tribe-color multiplier. Configure it before allocation.
	batch.use_colors = true
	batch.mesh = mesh
	var node := MultiMeshInstance3D.new()
	node.multimesh = batch
	node.material_override = Models.model_material()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	_batches[key] = batch
	return batch

func _upload(prefix: String, next: Dictionary) -> bool:
	var changed := false
	for key: String in _batches.keys():
		if key.begins_with(prefix + ":") and not next.has(key):
			var batch: MultiMesh = _batches[key]
			if batch.instance_count != 0:
				batch.instance_count = 0
				_transforms[key] = []
				changed = true
	for key: String in next:
		var incoming: Array = next[key]
		var old: Array = _transforms.get(key, [])
		if incoming == old:
			continue
		var batch: MultiMesh = _batches.get(key)
		if batch == null:
			batch = _make_batch(key)
		if batch == null:
			continue
		var resized := batch.instance_count != incoming.size()
		if resized:
			batch.instance_count = incoming.size()
		for i in incoming.size():
			var item: Array = incoming[i]
			var previous: Array = old[i] if not resized else []
			if resized or item[1] != previous[1]:
				batch.set_instance_color(i, item[1])
			if resized or item[0] != previous[0]:
				batch.set_instance_transform(i, item[0])
				_transform_writes += 1
		_transforms[key] = incoming
		changed = true
	return changed

func _add_hit(hits: Array[Dictionary], kind: String, tile: Vector2i, transform: Transform3D) -> void:
	if not _mesh_pick_data.has(kind):
		var mesh := Models.mesh_for(kind)
		if mesh == null:
			return
		_mesh_pick_data[kind] = {"bounds": mesh.get_aabb(), "triangles": mesh.get_faces()}
	var cached: Dictionary = _mesh_pick_data[kind]
	var local: AABB = cached.bounds
	var scale := transform.basis.x.x
	var bounds := AABB(transform.origin + local.position * scale, local.size * scale)
	hits.append({"tile": tile, "bounds": bounds, "origin": transform.origin, "scale": scale, "kind": kind})

func _nearest_triangle_hit(item: Dictionary, origin: Vector3, direction: Vector3, maximum: float) -> float:
	var layout: Dictionary = _mesh_pick_data[item.kind]
	var faces: PackedVector3Array = layout.triangles
	var scale: float = item.scale
	var anchor: Vector3 = item.origin
	var local_origin := (origin - anchor) / scale
	var local_direction := direction / scale
	# TriangleMesh has no script-visible ray query in Godot 4.4. This native
	# test is double-sided, matching a rendered roof from either normal direction.
	var best := maximum
	for i in range(0, faces.size(), 3):
		var intersection: Variant = Geometry3D.ray_intersects_triangle(local_origin, local_direction,
			faces[i], faces[i + 1], faces[i + 2])
		if intersection == null:
			continue
		var local_hit: Vector3 = intersection
		var distance := local_origin.distance_squared_to(local_hit) * scale * scale
		if distance < best:
			best = distance
	return best if best < maximum else INF

func tile_at_ray(origin: Vector3, direction: Vector3, limit_distance_squared: float = INF) -> Vector2i:
	# Only detailed anchored objects can affect inspection. The terrain-only
	# picker is independent, so a roof never changes an editor paint location.
	if not origin.is_finite() or not direction.is_finite() or direction.is_zero_approx() or is_nan(limit_distance_squared) or limit_distance_squared <= 0.0:
		return INVALID
	var tile := INVALID
	var best := limit_distance_squared
	for layer: Array in [_deposit_hits, _site_hits]:
		for item: Dictionary in layer:
			var bounds: AABB = item.bounds
			if not bounds.has_point(origin):
				var entry: Variant = bounds.intersects_ray(origin, direction)
				if entry == null or origin.distance_squared_to(entry) > best:
					continue
			var distance := _nearest_triangle_hit(item, origin, direction, limit_distance_squared)
			if distance >= limit_distance_squared:
				continue
			var hit: Vector2i = item.tile
			if distance < best or (distance == best and (hit.y < tile.y or (hit.y == tile.y and hit.x < tile.x))):
				tile = hit
				best = distance
	return tile

func deposit_state(tile: Vector2i) -> Dictionary:
	return _deposit_states.get(tile, {}).duplicate(true)

func site_state(tile: Vector2i) -> Dictionary:
	return _site_states.get(tile, {}).duplicate(true)

func reset_objects() -> void:
	var empty: Array[Dictionary] = []
	update_deposits(empty)
	update_sites(empty)

func render_diagnostics() -> Dictionary:
	return {
		"resource_models": _detail_deposits + _coarse_deposits,
		"detailed_resources": _detail_deposits,
		"coarse_resources": _coarse_deposits,
		"sites": _detail_sites + _coarse_sites,
		"detailed_sites": _detail_sites,
		"detailed_site_models": _detail_site_models,
		"coarse_sites": _coarse_sites,
		"site_models": _detail_site_models + _coarse_sites,
		"batches": _batches.size(),
		"resource_uploads": _deposit_uploads,
		"site_uploads": _site_uploads,
		"transform_writes": _transform_writes,
	}
