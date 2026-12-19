extends Node3D
## Object visuals are read-only clients of the native map. A fixed number of
## GPU batches handles authored terrain deposits and anchored tribe sites.

const Models = preload("res://object_meshes.gd")
const RESOURCES := ["food", "wood", "stone"]
const BUILDINGS := ["camp", "settlement", "warehouse", "workshop", "residence"]
const MAX_RESOURCE_INPUT := 48 * 48
const MAX_DETAILED_RESOURCES := 320
const MAX_COARSE_RESOURCES := 192
const MAX_SITES := 1000
const MAX_DETAILED_SITE_MODELS := 192
const MAX_FOOTPRINT_SIDE := 8
const FOOTPRINT_FILL := 0.95
const FOUNDATION_DROP := 0.27
const INVALID := Vector2i(-1, -1)

## One old tile holds its original site and any compact facilities. Leave
## an invariant front lane for co-located resources; never shrink a building
## because resources changed, and do not consume a neighbor's grid space.
const LEGACY_WIDTH := 0.92
const LEGACY_DEPTH := 0.71
const LEGACY_BACK := -0.105
const LEGACY_HEIGHT_SCALE := 0.9
const LEGACY_FACILITY_ORDER := ["settlement", "warehouse", "workshop"]

var _batches: Dictionary = {}
var _transforms: Dictionary = {}
var _deposit_states: Dictionary = {}
var _source_states: Dictionary = {}
var _site_states: Dictionary = {}
var _building_states: Dictionary = {}
var _building_cells: Dictionary = {}
var _foundation_mesh: BoxMesh
var _deposit_hits: Array[Dictionary] = []
var _source_hits: Array[Dictionary] = []
var _site_hits: Array[Dictionary] = []
var _building_hits: Array[Dictionary] = []
var _mesh_pick_data: Dictionary = {}
var _detail_deposits := 0
var _coarse_deposits := 0
var _detail_sources := 0
var _coarse_sources := 0
var _source_uploads := 0
var _detail_sites := 0
var _detail_site_models := 0
var _coarse_sites := 0
var _deposit_uploads := 0
var _site_uploads := 0
var _building_uploads := 0
var _detail_buildings := 0
var _coarse_buildings := 0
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

## Update after update_deposits: living and authored resource models share
## the same visual budgets. Source kinds describe the presented growth stage;
## strength/capacity are read-only state, not how large a mature tree should be.
func update_sources(entries: Array[Dictionary], zoom: float = 26.0) -> void:
	var ranked: Array[Dictionary] = []
	var seen := {}
	for i in mini(MAX_RESOURCE_INPUT, entries.size()):
		var raw := entries[i]
		var kind := str(raw.get("kind", ""))
		if kind != "stone" and kind not in Models.LIVING_KINDS:
			continue
		var row := _tile_entry(raw)
		if row.is_empty() or seen.has(row.tile) or _deposit_states.has(row.tile):
			continue
		var growth := float(raw.get("growth", 1.0))
		var remaining := clampi(int(raw.get("strength", raw.get("remaining", 0))), 0, 1000)
		var capacity := clampi(int(raw.get("capacity", maxi(remaining, 1))), 1, 1000)
		if kind in ["stone", "wildlife"] and remaining == 0:
			continue
		seen[row.tile] = true
		row.kind = kind
		row.capacity = capacity
		row.strength = mini(remaining, capacity)
		row.growth = clampf(growth, 0.25, 1.0) if is_finite(growth) else 1.0
		row.family = _source_family(kind)
		ranked.append(row)
	ranked.sort_custom(_source_before)

	var next := {}
	var buckets := {}
	var pixel_scale := _coarse_scale(zoom)
	var region_span := clampi(roundi(pixel_scale * 4.0), 3, 48)
	var detail_budget := maxi(0, MAX_DETAILED_RESOURCES - _detail_deposits)
	var coarse_budget := maxi(0, MAX_COARSE_RESOURCES - _coarse_deposits)
	_source_states.clear()
	_source_hits.clear()
	_detail_sources = 0
	_coarse_sources = 0
	for row in ranked:
		var detail: bool = row.detail and _detail_sources < detail_budget
		var tile: Vector2i = row.tile
		var kind: String = row.kind
		var growth: float = row.growth
		var size := Vector3.ONE * growth
		if detail:
			_detail_sources += 1
		else:
			if _coarse_sources >= coarse_budget:
				continue
			@warning_ignore("integer_division")
			var bucket := Vector3i(tile.x / region_span, tile.y / region_span, int(row.family))
			if buckets.has(bucket):
				continue
			buckets[bucket] = true
			_coarse_sources += 1
			# Keep tree crowns readable in the distant atlas without scaling
			# their vertical relief as aggressively as the screen-space width.
			size *= Vector3(pixel_scale, 0.3 + 0.7 * pixel_scale, pixel_scale)
		var position: Vector3 = row.position
		var transform := Transform3D(Basis.from_scale(size), position)
		_append(next, "n", kind, detail, transform)
		_source_states[tile] = {
			"kind": kind, "tile": tile, "detail": detail, "position": position,
			"model_position": position, "scale": size, "growth": growth,
			"strength": int(row.strength), "capacity": int(row.capacity),
		}
		if detail:
			_add_hit(_source_hits, kind, tile, transform)
	if _upload("n", next):
		_source_uploads += 1

func _source_family(kind: String) -> int:
	if kind in ["tree", "sapling", "stump"]:
		return 0
	if kind in ["fruit", "fruit_bare"]:
		return 1
	return 3 if kind == "stone" else 2

func _source_before(a: Dictionary, b: Dictionary) -> bool:
	if a.selected != b.selected:
		return a.selected
	if a.detail != b.detail:
		return a.detail
	# At far zoom, favor a currently usable model over a dormant visual when
	# both share a density bucket. Near every visible model retains its shape.
	if not a.detail and int(a.strength > 0) != int(b.strength > 0):
		return a.strength > 0
	return _before(a, b)

static func legacy_facility_kinds(economy: Dictionary) -> Array[String]:
	var explicitly_placed: Dictionary = {}
	var rows: Variant = economy.get("placed", [])
	if rows is Array:
		for row: Variant in rows:
			if row is Dictionary:
				explicitly_placed[str(row.get("building", ""))] = true
	var kinds: Array[String] = []
	for kind: String in LEGACY_FACILITY_ORDER:
		if bool(economy.get(kind, false)) and not explicitly_placed.has(kind):
			kinds.append(kind)
	return kinds


static func building_roof_height(kind: String) -> float:
	return float(Models.ROOF_HEIGHT.get(kind, 1.18))


func update_sites(entries: Array[Dictionary], _zoom: float = 26.0) -> void:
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
		var facilities := legacy_facility_kinds(economy)
		var kinds: Array[String] = ["camp"]
		kinds.append_array(facilities)
		row.parts = kinds
		row.primary = "camp" if facilities.is_empty() else facilities[0]
		row.tribe_id = int(camp.get("id", 0))
		row.shared_deposit = bool(raw.get("shared_deposit", false))
		ranked.append(row)
	ranked.sort_custom(_before)

	var next: Dictionary = {}
	_site_states.clear()
	_site_hits.clear()
	_detail_sites = 0
	_detail_site_models = 0
	_coarse_sites = 0
	for row in ranked:
		var tile: Vector2i = row.tile
		var kind: String = row.primary
		var detail: bool = row.detail and _detail_site_models < MAX_DETAILED_SITE_MODELS
		var anchor: Vector3 = row.position
		var hue := fmod(float(row.tribe_id) * 0.382, 1.0)
		var tint := Color.WHITE.lerp(Color.from_hsv(hue, 0.52, 0.95), 0.22) if int(row.tribe_id) > 0 else Color.WHITE
		var mesh := _mesh(kind, detail)
		if mesh == null:
			continue
		var mesh_bounds := mesh.get_aabb()
		var center := mesh_bounds.get_center()
		center.y = 0.0
		var width := 0.81 if kind == "camp" else LEGACY_WIDTH
		var height := 1.0 if kind == "camp" else LEGACY_HEIGHT_SCALE
		var basis := Basis.from_scale(Vector3(width / mesh_bounds.size.x, height, LEGACY_DEPTH / mesh_bounds.size.z))
		var position := anchor + Vector3(0, 0, LEGACY_BACK)
		var transform := Transform3D(basis, position - basis * center)
		if detail:
			_detail_sites += 1
			_detail_site_models += 1
			_add_hit(_site_hits, kind, tile, transform)
		else:
			_coarse_sites += 1
		_append(next, "s", kind, detail, transform, tint)
		_site_states[tile] = {
			"tribe_id": int(row.tribe_id), "position": anchor, "detail": detail,
			"primary": kind, "kinds": [kind], "model_positions": [transform.origin],
			"all_kinds": row.parts, "tint": tint, "shared_deposit": bool(row.shared_deposit),
			"transform": transform, "bounds": transform * mesh_bounds,
		}
	if _upload("s", next):
		_site_uploads += 1


## Fields per explicit placement: rect, kind, position (Y = highest native
## cell's ground level), detail, distance, tribe_id; optional selected/turn.
## X/Z are derived from native cell centers, never from a camp's visual offset.
func update_buildings(entries: Array[Dictionary], _zoom: float = 26.0) -> void:
	var ranked: Array[Dictionary] = []
	for i in mini(MAX_SITES, entries.size()):
		var raw := entries[i]
		var kind := str(raw.get("kind", ""))
		var footprint: Variant = raw.get("rect")
		if kind == "camp" or kind not in BUILDINGS or not footprint is Rect2i:
			continue
		var rect: Rect2i = footprint
		if not rect.has_area() or rect.size.x > MAX_FOOTPRINT_SIDE or rect.size.y > MAX_FOOTPRINT_SIDE:
			continue
		var row := _tile_entry({
			"tile": rect.position, "position": raw.get("position"), "detail": raw.get("detail", true),
			"distance": raw.get("distance", 0.0), "selected": raw.get("selected", false),
		})
		if row.is_empty():
			continue
		row.rect = rect
		row.kind = kind
		row.tribe_id = int(raw.get("tribe_id", 0))
		row.turn = posmod(int(raw.get("turn", int(bool(raw.get("rotated", false))))), 4)
		ranked.append(row)
	ranked.sort_custom(_before)

	var next: Dictionary = {}
	_building_states.clear()
	_building_cells.clear()
	_building_hits.clear()
	_detail_buildings = 0
	_coarse_buildings = 0
	var detailed_available := maxi(0, MAX_DETAILED_SITE_MODELS - _detail_site_models)
	for row in ranked:
		var rect: Rect2i = row.rect
		if _overlaps_rendered(rect):
			continue
		var kind: String = row.kind
		var detail: bool = row.detail and _detail_buildings < detailed_available
		var mesh := _mesh(kind, detail)
		if mesh == null:
			continue
		var local := mesh.get_aabb()
		var extent := Vector2(rect.size) * FOOTPRINT_FILL
		var turn: int = row.turn
		if turn % 2 != 0:
			extent = Vector2(extent.y, extent.x)
		# X/Z fit only the authoritative occupied rectangle. Walls and doors
		# are already built in adult world units, in both model tiers.
		var model_scale := Vector3(extent.x / local.size.x, 1.0, extent.y / local.size.z)
		var basis := Basis(Vector3.UP, float(turn) * PI * 0.5) * Basis.from_scale(model_scale)
		var authored_center := local.get_center()
		authored_center.y = 0.0
		var middle := Vector2(rect.position) + Vector2(rect.size - Vector2i.ONE) * 0.5
		var center := Vector3(middle.x, row.position.y, middle.y)
		var transform := Transform3D(basis, center - basis * authored_center)
		var hue := fmod(float(row.tribe_id) * 0.382, 1.0)
		var tint := Color.WHITE.lerp(Color.from_hsv(hue, 0.52, 0.95), 0.22) if int(row.tribe_id) > 0 else Color.WHITE
		_append(next, "b", kind, detail, transform, tint)
		_add_hit(_building_hits, kind, rect.position, transform, detail, rect)

		# A thin inset masonry skirt contacts native terrain up to two
		# elevation levels below the highest cell. It does not change terrain.
		var foundation_scale := Vector3(rect.size.x * 0.97, FOUNDATION_DROP, rect.size.y * 0.97)
		var foundation := Transform3D(Basis.from_scale(foundation_scale),
			center - Vector3.UP * (FOUNDATION_DROP * 0.5 + 0.006))
		_append(next, "b", "foundation", false, foundation, Color("#81786e"))
		_add_hit(_building_hits, "foundation", rect.position, foundation, false, rect)
		_building_states[rect.position] = {
			"kind": kind, "tribe_id": int(row.tribe_id), "rect": rect, "tile": rect.position,
			"position": center, "model_position": transform.origin, "scale": model_scale,
			"turn": turn, "detail": detail, "tint": tint, "transform": transform,
			"bounds": transform * local, "foundation": foundation,
		}
		for y in range(rect.position.y, rect.end.y):
			for x in range(rect.position.x, rect.end.x):
				_building_cells[Vector2i(x, y)] = rect.position
		if detail:
			_detail_buildings += 1
		else:
			_coarse_buildings += 1
	if _upload("b", next):
		_building_uploads += 1

func _overlaps_rendered(rect: Rect2i) -> bool:
	for y in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			if _building_cells.has(Vector2i(x, y)):
				return true
	return false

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

func _mesh(kind: String, detail: bool) -> Mesh:
	if kind == "foundation":
		if _foundation_mesh == null:
			_foundation_mesh = BoxMesh.new()
			_foundation_mesh.size = Vector3.ONE
		return _foundation_mesh
	return Models.mesh_for(kind) if detail else Models.coarse_mesh_for(kind)

func _make_batch(key: String) -> MultiMesh:
	var kind := key.get_slice(":", 2)
	var mesh := _mesh(kind, key.get_slice(":", 1) == "near")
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

func _add_hit(hits: Array[Dictionary], kind: String, tile: Vector2i, transform: Transform3D,
		detail := true, footprint := Rect2i()) -> void:
	var key := "%s:%s" % ["near" if detail else "coarse", kind]
	if not _mesh_pick_data.has(key):
		var mesh := _mesh(kind, detail)
		if mesh == null:
			return
		_mesh_pick_data[key] = {"bounds": mesh.get_aabb(), "triangles": mesh.get_faces()}
	var cached: Dictionary = _mesh_pick_data[key]
	var local: AABB = cached.bounds
	hits.append({
		"tile": tile, "bounds": transform * local, "transform": transform,
		"inverse": transform.affine_inverse(), "mesh": key, "footprint": footprint,
	})

func _nearest_triangle_hit(item: Dictionary, origin: Vector3, direction: Vector3, maximum: float) -> Variant:
	var layout: Dictionary = _mesh_pick_data[item.mesh]
	var faces: PackedVector3Array = layout.triangles
	var transform: Transform3D = item.transform
	var inverse: Transform3D = item.inverse
	var local_origin := inverse * origin
	var local_direction := (inverse.basis * direction).normalized()
	# Ray on the actual opaque geometry (not its enclosing box). Compare all
	# hits in world-space because wider rectangular models scale X/Z unequally.
	var best := maximum
	var result: Variant = null
	for i in range(0, faces.size(), 3):
		var intersection: Variant = Geometry3D.ray_intersects_triangle(local_origin, local_direction,
			faces[i], faces[i + 1], faces[i + 2])
		if intersection == null:
			continue
		var local_hit: Vector3 = intersection
		var world_hit := transform * local_hit
		var distance := origin.distance_squared_to(world_hit)
		if distance < best:
			best = distance
			result = world_hit
	return result

func tile_at_ray(origin: Vector3, direction: Vector3, limit_distance_squared: float = INF) -> Vector2i:
	# Selection uses real model surfaces, including multi-tile roofs and their
	# footprint. Editor paint can still use the independent terrain-only picker.
	if not origin.is_finite() or not direction.is_finite() or direction.is_zero_approx() or is_nan(limit_distance_squared) or limit_distance_squared <= 0.0:
		return INVALID
	var tile := INVALID
	var best := limit_distance_squared
	for layer: Array in [_deposit_hits, _source_hits, _site_hits, _building_hits]:
		for item: Dictionary in layer:
			var bounds: AABB = item.bounds
			if not bounds.has_point(origin):
				var entry: Variant = bounds.intersects_ray(origin, direction)
				if entry == null or origin.distance_squared_to(entry) > best:
					continue
			var point: Variant = _nearest_triangle_hit(item, origin, direction, limit_distance_squared)
			if point == null:
				continue
			var actual: Vector3 = point
			var distance := origin.distance_squared_to(actual)
			var hit: Vector2i = item.tile
			var rect: Rect2i = item.footprint
			if rect.has_area():
				var cell := Vector2i(floori(actual.x + 0.5), floori(actual.z + 0.5))
				hit = cell.clamp(rect.position, rect.end - Vector2i.ONE)
			if distance < best or (is_equal_approx(distance, best) and distance < limit_distance_squared
					and (hit.y < tile.y or (hit.y == tile.y and hit.x < tile.x))):
				tile = hit
				best = distance
	return tile

func deposit_state(tile: Vector2i) -> Dictionary:
	return _deposit_states.get(tile, {}).duplicate(true)

func source_state(tile: Vector2i) -> Dictionary:
	return _source_states.get(tile, {}).duplicate(true)

func site_state(tile: Vector2i) -> Dictionary:
	return _site_states.get(tile, {}).duplicate(true)

func building_state(tile: Vector2i) -> Dictionary:
	var anchor: Vector2i = _building_cells.get(tile, INVALID)
	return _building_states.get(anchor, {}).duplicate(true)

func reset_objects() -> void:
	var empty: Array[Dictionary] = []
	update_deposits(empty)
	update_sources(empty)
	update_sites(empty)
	update_buildings(empty)

func render_diagnostics() -> Dictionary:
	return {
		"resource_models": _detail_deposits + _coarse_deposits,
		"detailed_resources": _detail_deposits,
		"coarse_resources": _coarse_deposits,
		"source_models": _detail_sources + _coarse_sources,
		"detailed_sources": _detail_sources,
		"coarse_sources": _coarse_sources,
		"source_uploads": _source_uploads,
		"sites": _detail_sites + _coarse_sites,
		"detailed_sites": _detail_sites,
		"detailed_site_models": _detail_site_models,
		"coarse_sites": _coarse_sites,
		"site_models": _detail_site_models + _coarse_sites,
		"placed_buildings": _detail_buildings + _coarse_buildings,
		"detailed_buildings": _detail_buildings,
		"coarse_buildings": _coarse_buildings,
		"building_cells": _building_cells.size(),
		"building_uploads": _building_uploads,
		"batches": _batches.size(),
		"resource_uploads": _deposit_uploads,
		"site_uploads": _site_uploads,
		"transform_writes": _transform_writes,
	}
