extends SubViewportContainer
## A continuous orthographic view. The base map is one draped texture/mesh;
## a small moving MultiMesh window gives nearby terrain and pieces full detail.

signal picked(pos: Vector2i)
signal dragged(pos: Vector2i)
signal released(pos: Vector2i)
signal panned()

const BASE_GRID := 65
const DETAIL_EDGE := 48
const DETAIL_STEP := 8
const DETAIL_ZOOM := 49.0
const START_DETAIL_ZOOM := 27.0
const A_FLOOR := -4.5
const H_CEILING := 10.0
const CAMERA_AIM_Y := 2.5
const PAN_THRESHOLD := 5.0
const TERRAIN_TINT := [
	Color("#86aa70"), Color("#48765d"), Color("#969d97"),
	Color("#5f9ea9"), Color("#c6aa75"), Color("#d7e4db"), Color("#968caf"),
]
const RESOURCE_TINT := [Color.TRANSPARENT, Color("#ffdb83"), Color("#e59d63"), Color("#baaeec")]

var selection := Rect2i()
var point := Vector2i(-1, -1)
var focused_id := 0
var show_grid := true
var viewport: SubViewport
var camera: Camera3D
var residents: MultiMesh
var camps: MultiMesh
var turn := 0
var zoom := 26.0
var pan_on_left := true
var center := Vector2.ZERO
var world_size := Vector2i.ONE

# Read-only inspection of rendering budgets and cache generation.
var broad_vertices := 0
var near_instances := 0
var detail_region := Rect2i()
var overview_builds := 0

var _world: Object
var _world_id := 0
var _revision := -1
var _detail_revision := -1
var _broad: MeshInstance3D
var _drape: ShaderMaterial
var _texture: ImageTexture
var _tiles: MultiMesh
var _deposits: MultiMesh
var _people_marks: MultiMesh
var _camp_marks: MultiMesh
var _lines: ImmediateMesh
var _grid_material: StandardMaterial3D
var _heights := PackedFloat32Array()
var _grid_size := Vector2i.ZERO
var _detail := PackedInt32Array()
var _people: Array = []
var _camps: Array = []
var _claims: Array[Rect2i] = []
var _pointer := 0
var _gesture_serial := 0
var _pointer_is_pan := false
var _moved := false
var _start := Vector2.ZERO
var _last := Vector2.ZERO
var _fit_mode := true
var _ready_for_world := false

func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.gui_disable_input = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(viewport)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.current = true
	viewport.add_child(camera)
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-65, -38, 0)
	light.light_energy = 0.92
	viewport.add_child(light)
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("#253931")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("#e2eee5")
	environment.ambient_light_energy = 0.68
	var sky := WorldEnvironment.new()
	sky.environment = environment
	viewport.add_child(sky)

	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode unshaded, cull_disabled;
uniform sampler2D terrain_image : source_color, filter_nearest, repeat_disable;
uniform vec4 detail_bounds;
uniform bool mask_detail = false;
varying vec2 map_xz;
varying float relief;
void vertex() {
	map_xz = VERTEX.xz;
	relief = clamp(0.85 + 0.17 * dot(normalize(NORMAL), normalize(vec3(0.41, 0.86, 0.31))), 0.71, 1.0);
}
void fragment() {
	if (mask_detail && map_xz.x >= detail_bounds.x && map_xz.y >= detail_bounds.y
		&& map_xz.x < detail_bounds.z && map_xz.y < detail_bounds.w) { discard; }
	ALBEDO = texture(terrain_image, UV).rgb * relief;
}
"""
	_drape = ShaderMaterial.new()
	_drape.shader = shader
	_broad = MeshInstance3D.new()
	_broad.material_override = _drape
	_broad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	viewport.add_child(_broad)

	var cube := BoxMesh.new()
	cube.size = Vector3.ONE
	_tiles = _batch(cube)
	var deposit := CylinderMesh.new()
	deposit.radial_segments = 5
	deposit.top_radius = 0.14
	deposit.bottom_radius = 0.26
	deposit.height = 0.44
	_deposits = _batch(deposit)
	var pawn := SphereMesh.new()
	pawn.radius = 0.22
	pawn.height = 0.44
	pawn.radial_segments = 8
	pawn.rings = 4
	_people_marks = _batch(pawn)
	residents = _people_marks
	var camp := CylinderMesh.new()
	camp.radial_segments = 4
	camp.top_radius = 0.05
	camp.bottom_radius = 0.43
	camp.height = 0.82
	_camp_marks = _batch(camp)
	camps = _camp_marks
	_lines = ImmediateMesh.new()
	var overlay := MeshInstance3D.new()
	overlay.mesh = _lines
	overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	viewport.add_child(overlay)
	_grid_material = StandardMaterial3D.new()
	_grid_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_grid_material.vertex_color_use_as_albedo = true
	_grid_material.vertex_color_is_srgb = true
	resized.connect(_handle_resize)
	visibility_changed.connect(_cancel_when_hidden)
	_pose()

func _batch(shape: PrimitiveMesh) -> MultiMesh:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	shape.material = mat
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.mesh = shape
	var node := MultiMeshInstance3D.new()
	node.multimesh = batch
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	viewport.add_child(node)
	return batch

static func _top(elevation: int) -> float:
	return elevation * 0.13 + 0.3

func redraw(world: Object, people: Array, tribal_sites: Array = []) -> void:
	if world == null or not is_instance_valid(world) or not is_instance_valid(camera):
		return
	var dims: Vector2i = world.map_size()
	if dims.x < 1 or dims.y < 1:
		return
	var id: int = world.get_instance_id()
	var revision: int = world.overview_revision()
	var new_world := id != _world_id or dims != world_size or not _ready_for_world
	if new_world:
		_detail_revision = -1
	_world = world
	_people = people
	_camps = tribal_sites
	world_size = dims
	var claims_changed := _read_claims()
	if new_world or revision != _revision:
		_world_id = id
		_revision = revision
		_build_base()
	_ready_for_world = true
	if new_world:
		fit_world()
	else:
		_refresh_detail(true)
		_refresh_pieces()
		if claims_changed:
			redraw_overlay()

func _read_claims() -> bool:
	var next: Array[Rect2i] = []
	for camp: Dictionary in _camps:
		var economy: Dictionary = camp.get("economy", {})
		var nation: Variant = economy.get("nation")
		if nation is Dictionary:
			var bounds: Dictionary = nation.get("territory", {})
			if not bounds.is_empty():
				var lo := Vector2i(int(bounds.min_x), int(bounds.min_y))
				var hi := Vector2i(int(bounds.max_x), int(bounds.max_y))
				var claim := Rect2i(lo, hi - lo + Vector2i.ONE).intersection(Rect2i(Vector2i.ZERO, world_size))
				if claim.has_area():
					next.append(claim)
	if next == _claims:
		return false
	_claims = next
	return true

func _build_base() -> void:
	var image_size: Vector2i = _world.overview_size()
	var rgba: PackedByteArray = _world.overview_pixels()
	if image_size.x < 1 or image_size.y < 1 or rgba.size() != image_size.x * image_size.y * 4:
		return
	var image := Image.create_from_data(image_size.x, image_size.y, false, Image.FORMAT_RGBA8, rgba)
	if image == null or image.is_empty():
		return
	if _texture != null and _texture.get_size() == Vector2(image_size):
		_texture.update(image)
	else:
		_texture = ImageTexture.create_from_image(image)
		_drape.set_shader_parameter("terrain_image", _texture)
	_grid_size = Vector2i(mini(BASE_GRID, world_size.x + 1), mini(BASE_GRID, world_size.y + 1))
	broad_vertices = _grid_size.x * _grid_size.y
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	vertices.resize(broad_vertices)
	normals.resize(broad_vertices)
	uvs.resize(broad_vertices)
	_heights.resize(broad_vertices)
	var pitch := Vector2(world_size) / Vector2(_grid_size - Vector2i.ONE)
	for iz in _grid_size.y:
		for ix in _grid_size.x:
			var index := iz * _grid_size.x + ix
			var at := Vector2(ix, iz) * pitch
			var p := Vector2i(mini(floori(at.x), world_size.x - 1), mini(floori(at.y), world_size.y - 1))
			var data: PackedInt32Array = _world.tile_info(p.x, p.y)
			var h := _top(data[1]) if data.size() >= 2 else 0.3
			vertices[index] = Vector3(at.x - 0.5, h, at.y - 0.5)
			uvs[index] = at / Vector2(world_size)
			_heights[index] = h
	for iz in _grid_size.y:
		for ix in _grid_size.x:
			var index := iz * _grid_size.x + ix
			var left := _heights[iz * _grid_size.x + maxi(ix - 1, 0)]
			var right := _heights[iz * _grid_size.x + mini(ix + 1, _grid_size.x - 1)]
			var north := _heights[maxi(iz - 1, 0) * _grid_size.x + ix]
			var south := _heights[mini(iz + 1, _grid_size.y - 1) * _grid_size.x + ix]
			normals[index] = Vector3((left - right) / (2.0 * pitch.x), 1.0, (north - south) / (2.0 * pitch.y)).normalized()
			if ix + 1 < _grid_size.x and iz + 1 < _grid_size.y:
				var down := index + _grid_size.x
				indices.append_array(PackedInt32Array([index, down, index + 1, index + 1, down, down + 1]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_broad.mesh = mesh
	overview_builds += 1

func _viewport_aspect() -> float:
	return maxf(size.x, 1.0) / maxf(size.y, 1.0)

func _view_offset() -> Vector3:
	return Vector3(0.78, 1.34, 0.78).rotated(Vector3.UP, turn * PI * 0.5).normalized()

func _pose() -> void:
	if not is_instance_valid(camera):
		return
	var target := Vector3(center.x, CAMERA_AIM_Y, center.y)
	var distance := maxf(100.0, maxi(world_size.x, world_size.y) * 1.8 + 40.0)
	camera.position = target + _view_offset() * distance
	camera.look_at(target)
	camera.near = 0.05
	camera.far = distance * 2.5 + 120.0
	camera.size = zoom

func _fit_zoom() -> float:
	var basis := Basis.looking_at(-_view_offset())
	var half_width := world_size.x * 0.5
	var half_depth := world_size.y * 0.5
	var horizontal := 0.0
	var vertical := 0.0
	for x: float in [-half_width, half_width]:
		for z: float in [-half_depth, half_depth]:
			for h: float in [A_FLOOR, H_CEILING]:
				var corner := Vector3(x, h - CAMERA_AIM_Y, z)
				horizontal = maxf(horizontal, absf(basis.x.dot(corner)))
				vertical = maxf(vertical, absf(basis.y.dot(corner)))
	return maxf(8.0, 2.0 * maxf(horizontal / _viewport_aspect(), vertical) * 1.07 + 1.0)

func fit_world() -> void:
	_fit_mode = true
	center = Vector2(world_size - Vector2i.ONE) * 0.5
	zoom = _fit_zoom()
	_pose()
	_refresh_detail(false)
	_refresh_pieces()

func _handle_resize() -> void:
	if not _ready_for_world:
		return
	if _fit_mode:
		fit_world()
	else:
		_pose()

func _limit_center() -> void:
	center = center.clamp(Vector2.ZERO, Vector2(world_size - Vector2i.ONE))

func focus_tile(p: Vector2i, close: bool = true) -> void:
	_fit_mode = false
	center = Vector2(p)
	_limit_center()
	if close:
		zoom = minf(zoom, START_DETAIL_ZOOM)
	_pose()
	_refresh_detail(false)
	_refresh_pieces()

func pan_world(delta: Vector2) -> void:
	if not _ready_for_world or delta.is_zero_approx():
		return
	var previous := center
	center += delta
	_limit_center()
	if center == previous:
		return
	_fit_mode = false
	_pose()
	_refresh_detail(false)
	_refresh_pieces()
	panned.emit()

func rotate_view() -> void:
	turn = (turn + 1) % 4
	if _fit_mode:
		fit_world()
	else:
		_pose()

func zoom_by(delta: float) -> void:
	_zoom_at(delta, size * 0.5)

func _zoom_at(delta: float, pos: Vector2) -> void:
	if not _ready_for_world:
		return
	var before := _ground_at(pos)
	var next := clampf(zoom * pow(1.12, delta), 5.5, maxf(14.0, _fit_zoom() * 1.35))
	if is_equal_approx(next, zoom):
		return
	_fit_mode = false
	zoom = next
	_pose()
	center += before - _ground_at(pos)
	_limit_center()
	_pose()
	_refresh_detail(false)
	_refresh_pieces()
	panned.emit()

func _detail_rect() -> Rect2i:
	if zoom > DETAIL_ZOOM:
		return Rect2i()
	var extent := world_size.min(Vector2i(DETAIL_EDGE, DETAIL_EDGE))
	var limit := world_size - extent
	var desired := center - Vector2(extent) / 2.0 + Vector2.ONE * (DETAIL_STEP * 0.5)
	var snapped := (desired / DETAIL_STEP).floor() * DETAIL_STEP
	return Rect2i(Vector2i(snapped).clamp(Vector2i.ZERO, limit), extent)

func _refresh_detail(update_live: bool) -> void:
	if not _ready_for_world:
		return
	var target := _detail_rect()
	var changed := target != detail_region or _detail_revision != _revision
	if not changed and not update_live:
		return
	detail_region = target
	_detail_revision = _revision
	if not target.has_area():
		near_instances = 0
		_tiles.instance_count = 0
		_deposits.instance_count = 0
		_detail.clear()
		_drape.set_shader_parameter("mask_detail", false)
		if changed:
			redraw_overlay()
		return

	var fresh := PackedInt32Array()
	fresh.resize(target.size.x * target.size.y * 4)
	var chunks: Dictionary = {}
	var side: int = _world.chunk_side()
	for z in target.size.y:
		for x in target.size.x:
			var p := target.position + Vector2i(x, z)
			@warning_ignore("integer_division")
			var chunk := p / side
			if not chunks.has(chunk):
				chunks[chunk] = _world.tile_chunk(chunk.x, chunk.y)
			var cells: PackedInt32Array = chunks[chunk]
			var span := mini(side, world_size.x - chunk.x * side)
			var src := ((p.y % side) * span + p.x % side) * 4
			var dst := (z * target.size.x + x) * 4
			if src + 4 <= cells.size():
				for i in 4:
					fresh[dst + i] = cells[src + i]
	if not changed and fresh == _detail:
		return
	_detail = fresh
	if changed:
		_place_tiles()
		var lo := Vector2(target.position) - Vector2.ONE * 0.5
		var hi := Vector2(target.end) - Vector2.ONE * 0.5
		_drape.set_shader_parameter("detail_bounds", Vector4(lo.x, lo.y, hi.x, hi.y))
		_drape.set_shader_parameter("mask_detail", true)
		redraw_overlay()
	_place_deposits()

func _place_tiles() -> void:
	var target := detail_region
	near_instances = target.size.x * target.size.y
	_tiles.instance_count = near_instances
	for z in target.size.y:
		for x in target.size.x:
			var id := z * target.size.x + x
			var p := target.position + Vector2i(x, z)
			var h := _top(_detail[id * 4 + 1])
			var basis := Basis().scaled(Vector3(1.002, h - A_FLOOR, 1.002))
			_tiles.set_instance_transform(id, Transform3D(basis, Vector3(p.x, (h + A_FLOOR) * 0.5, p.y)))
			_tiles.set_instance_color(id, TERRAIN_TINT[_detail[id * 4]])

func _place_deposits() -> void:
	var slots := PackedInt32Array()
	for id in near_instances:
		if _detail[id * 4 + 2] > 0:
			slots.append(id)
	_deposits.instance_count = slots.size()
	for i in slots.size():
		var id := slots[i]
		var x := detail_region.position.x + id % detail_region.size.x
		@warning_ignore("integer_division")
		var z := detail_region.position.y + id / detail_region.size.x
		var strength := 0.7 + 0.6 * sqrt(_detail[id * 4 + 3] / 1000.0)
		var h := _top(_detail[id * 4 + 1]) + 0.22 * strength
		_deposits.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ONE * strength), Vector3(x, h, z)))
		_deposits.set_instance_color(i, RESOURCE_TINT[_detail[id * 4 + 2]])

func _refresh_pieces() -> void:
	if not _ready_for_world:
		return
	var close: Array[Dictionary] = []
	for person: Dictionary in _people:
		var p := Vector2i(int(person.x), int(person.y))
		if detail_region.has_point(p) or int(person.id) == focused_id:
			close.append(person)
	_people_marks.instance_count = close.size()
	for i in close.size():
		var person := close[i]
		var p := Vector2i(int(person.x), int(person.y))
		var chosen := int(person.id) == focused_id
		var scale := (1.48 if chosen else 1.0) * maxf(1.0, zoom / 55.0)
		var y := _surface(Vector2(p)) + scale * 0.23
		_people_marks.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ONE * scale), Vector3(p.x + 0.17, y, p.y + 0.16)))
		_people_marks.set_instance_color(i, Color("#fff1a1") if chosen else Color("#efab6b"))
	_camp_marks.instance_count = _camps.size()
	for i in _camps.size():
		var camp: Dictionary = _camps[i]
		var p := Vector2(float(camp.x), float(camp.y))
		var scale := maxf(1.0, zoom / 70.0)
		var claim := Basis().rotated(Vector3.UP, PI * 0.25).scaled(Vector3.ONE * scale)
		var y := _surface(p) + scale * 0.43
		_camp_marks.set_instance_transform(i, Transform3D(claim, Vector3(p.x - 0.17, y, p.y - 0.14)))
		_camp_marks.set_instance_color(i, Color.from_hsv(fmod(float(camp.id) * 0.382, 1.0), 0.52, 0.97))

func _surface(at: Vector2) -> float:
	var cell := Vector2i((at + Vector2.ONE * 0.5).floor())
	if detail_region.has_point(cell):
		var p := cell - detail_region.position
		var index := (p.y * detail_region.size.x + p.x) * 4
		if index + 1 < _detail.size():
			return _top(_detail[index + 1])
	if _heights.is_empty():
		return 0.3
	var grid := ((at + Vector2.ONE * 0.5) / Vector2(world_size) * Vector2(_grid_size - Vector2i.ONE)).clamp(Vector2.ZERO, Vector2(_grid_size - Vector2i.ONE))
	var base := Vector2i(grid.floor()).min(_grid_size - Vector2i(2, 2))
	var w := grid - Vector2(base)
	var row := base.y * _grid_size.x + base.x
	var left := _heights[row]
	var right := _heights[row + 1]
	var down := _heights[row + _grid_size.x]
	var diagonal := _heights[row + _grid_size.x + 1]
	if w.x + w.y <= 1.0:
		return left + (right - left) * w.x + (down - left) * w.y
	return diagonal + (down - diagonal) * (1.0 - w.x) + (right - diagonal) * (1.0 - w.y)

func redraw_overlay() -> void:
	if not is_instance_valid(_lines):
		return
	_lines.clear_surfaces()
	var has_point := _in_map(point)
	var clipped := selection.intersection(Rect2i(Vector2i.ZERO, world_size))
	if not (show_grid and detail_region.has_area()) and not clipped.has_area() and not has_point and _claims.is_empty():
		return
	_lines.surface_begin(Mesh.PRIMITIVE_LINES, _grid_material)
	if show_grid and detail_region.has_area():
		for z in detail_region.size.y:
			for x in detail_region.size.x:
				var p := detail_region.position + Vector2i(x, z)
				_outline(Rect2i(p, Vector2i.ONE), Color("#263d33"), 0.018)
	for claim: Rect2i in _claims:
		_outline(claim, Color("#76dad0"), 0.045)
	if clipped.has_area():
		_outline(clipped, Color("#e3b970"), 0.070)
	if has_point:
		_outline(Rect2i(point, Vector2i.ONE), Color("#fff0ab"), 0.084)
	_lines.surface_end()

func _outline(rect: Rect2i, tint: Color, margin: float) -> void:
	if not rect.has_area():
		return
	var lo := Vector2(rect.position) - Vector2.ONE * 0.485
	var hi := Vector2(rect.end) - Vector2.ONE * 0.515
	var corners := [lo, Vector2(hi.x, lo.y), hi, Vector2(lo.x, hi.y)]
	for i in 4:
		var a: Vector2 = corners[i]
		var b: Vector2 = corners[(i + 1) % 4]
		var parts := mini(64, maxi(1, ceili(a.distance_to(b) / 2.0)))
		for j in parts:
			_overlay_vertex(a.lerp(b, float(j) / parts), tint, margin)
			_overlay_vertex(a.lerp(b, float(j + 1) / parts), tint, margin)

func _overlay_vertex(p: Vector2, tint: Color, margin: float) -> void:
	_lines.surface_set_color(tint)
	_lines.surface_add_vertex(Vector3(p.x, _surface(p) + margin, p.y))

func _in_map(p: Vector2i) -> bool:
	return Rect2i(Vector2i.ZERO, world_size).has_point(p)

func _to_view(p: Vector2) -> Vector2:
	return p * Vector2(viewport.size) / size.max(Vector2.ONE)

func _ray_point(origin: Vector3, ray: Vector3, elevation: float) -> Vector2:
	var p := origin + ray * ((elevation - origin.y) / ray.y)
	return Vector2(p.x, p.z)

func _ground_at(pos: Vector2) -> Vector2:
	var view := _to_view(pos)
	return _ray_point(camera.project_ray_origin(view), camera.project_ray_normal(view), 0.3)

func screen_at(tile: Vector2i) -> Vector2:
	if not _ready_for_world or not _in_map(tile):
		return Vector2(-1, -1)
	var projected := camera.unproject_position(Vector3(tile.x, _surface(Vector2(tile)), tile.y))
	return projected * size / Vector2(viewport.size).max(Vector2.ONE)

func at_screen(pos: Vector2) -> Vector2i:
	if not _ready_for_world or not Rect2(Vector2.ZERO, size).has_point(pos):
		return Vector2i(-1, -1)
	var vp := _to_view(pos)
	var origin := camera.project_ray_origin(vp)
	var ray := camera.project_ray_normal(vp)
	var previous := H_CEILING
	# Walk down the finite relief band, then refine the first visible surface.
	for i in range(1, 49):
		var h := lerpf(H_CEILING, A_FLOOR, i / 48.0)
		var point_at_height := _ray_point(origin, ray, h)
		var tile := Vector2i((point_at_height + Vector2.ONE * 0.5).floor())
		if _in_map(tile) and h <= _surface(point_at_height):
			var hi := previous
			var lo := h
			for j in 7:
				var mid := (hi + lo) * 0.5
				var p := _ray_point(origin, ray, mid)
				if _in_map(Vector2i((p + Vector2.ONE * 0.5).floor())) and mid <= _surface(p):
					lo = mid
				else:
					hi = mid
			var hit := _ray_point(origin, ray, lo)
			return Vector2i((hit + Vector2.ONE * 0.5).floor())
		previous = h
	return Vector2i(-1, -1)

func _cancel_gesture() -> void:
	var cancel_edit := _pointer == MOUSE_BUTTON_LEFT and not _pointer_is_pan
	_pointer = 0
	_moved = false
	if cancel_edit:
		released.emit(Vector2i(-1, -1))

func _cancel_when_hidden() -> void:
	if not is_visible_in_tree():
		_cancel_gesture()

func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_WINDOW_FOCUS_OUT or what == NOTIFICATION_APPLICATION_FOCUS_OUT:
		_cancel_gesture()

func _input(event: InputEvent) -> void:
	if _pointer != 0 and event is InputEventMouseButton and not event.pressed and event.button_index == _pointer:
		# GUI normally owns the release. If another control gets it first
		# (the pointer left this Control), cancel without consuming its click.
		_release_fence.call_deferred(_gesture_serial)

func _release_fence(serial: int) -> void:
	if _pointer != 0 and serial == _gesture_serial:
		_cancel_gesture()

func _gui_input(event: InputEvent) -> void:
	if not _ready_for_world:
		return
	if event is InputEventMouseMotion and _pointer != 0:
		var pos: Vector2 = event.position
		if _pointer_is_pan:
			if not _moved and pos.distance_to(_start) >= PAN_THRESHOLD:
				_moved = true
				_last = _start
			if _moved:
				pan_world(_ground_at(_last) - _ground_at(pos))
		else:
			dragged.emit(at_screen(pos))
		_last = pos
		accept_event()
	elif event is InputEventMouseButton:
		var button: int = event.button_index
		if event.pressed and button in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
			_zoom_at(-1.0 if button == MOUSE_BUTTON_WHEEL_UP else 1.0, event.position)
		elif button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			if event.pressed and _pointer == 0:
				_pointer = button
				_gesture_serial += 1
				_pointer_is_pan = button != MOUSE_BUTTON_LEFT or pan_on_left
				_moved = false
				_start = event.position
				_last = _start
				if not _pointer_is_pan:
					picked.emit(at_screen(event.position))
			elif not event.pressed and button == _pointer:
				var at := at_screen(event.position)
				if button == MOUSE_BUTTON_LEFT and not _moved:
					if _pointer_is_pan:
						picked.emit(at)
					released.emit(at)
				_pointer = 0
				_moved = false
		else:
			return
		accept_event()
