extends SubViewportContainer
## Renders a local window of authoritative tiles; never writes world state.
signal picked(pos: Vector2i)
signal dragged(pos: Vector2i)
signal released(pos: Vector2i)

const EDGE := 16
const FLOOR := -4.5
const WIDTH := 0.988
const TINT := [Color("#86aa70"), Color("#48765d"), Color("#969d97"),
	Color("#5f9ea9"), Color("#c6aa75"), Color("#d7e4db"), Color("#968caf")]
const DEPOSIT_TINT := [Color.TRANSPARENT, Color("#ffdb83"), Color("#e59d63"), Color("#baaeec")]

var region := Vector2i.ZERO
var turn := 0
var zoom := 26.0
var show_grid := true
var selection := Rect2i()
var point := Vector2i(-1, -1)
var focused_id := 0
var claims: Array[Rect2i] = []
var viewport: SubViewport
var camera: Camera3D
var tiles: MultiMesh
var deposits: MultiMesh
var residents: MultiMesh
var camps: MultiMesh
var lines: ImmediateMesh
var tile_data: Array[PackedInt32Array] = []
var _pointer_down := false

func _ready() -> void:
	stretch = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(viewport)
	camera = Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	viewport.add_child(camera)
	_pose()
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-65, -38, 0)
	sun.light_energy = 0.95
	viewport.add_child(sun)
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("#23352e")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("#e2eee5")
	environment.ambient_light_energy = 0.75
	var sky := WorldEnvironment.new()
	sky.environment = environment
	viewport.add_child(sky)
	var cube := BoxMesh.new()
	cube.size = Vector3(WIDTH, 1, WIDTH)
	tiles = _batch(cube, true)
	var resource := CylinderMesh.new()
	resource.radial_segments = 5
	resource.top_radius = 0.13
	resource.bottom_radius = 0.25
	resource.height = 0.44
	deposits = _batch(resource, true)
	var pawn := SphereMesh.new()
	pawn.radius = 0.21
	pawn.height = 0.44
	pawn.radial_segments = 8
	pawn.rings = 4
	residents = _batch(pawn, true)
	var camp := CylinderMesh.new()
	camp.radial_segments = 4
	camp.top_radius = 0.03
	camp.bottom_radius = 0.42
	camp.height = 0.8
	camps = _batch(camp, true)
	lines = ImmediateMesh.new()
	var overlay := MeshInstance3D.new()
	overlay.mesh = lines
	viewport.add_child(overlay)

func _batch(mesh: PrimitiveMesh, use_tint: bool, color := Color.WHITE) -> MultiMesh:
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = use_tint
	mat.vertex_color_is_srgb = use_tint
	mat.albedo_color = color
	mesh.material = mat
	var node := MultiMeshInstance3D.new()
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = use_tint
	batch.mesh = mesh
	node.multimesh = batch
	viewport.add_child(node)
	return batch

func _pose() -> void:
	var center := Vector3((EDGE - 1) * 0.5, 1.0, (EDGE - 1) * 0.5)
	camera.position = center + Vector3(15, 23, 15).rotated(Vector3.UP, turn * PI * 0.5)
	camera.look_at(center)
	camera.size = zoom

func rotate_view() -> void:
	turn = (turn + 1) % 4
	_pose()

func zoom_by(delta: float) -> void:
	zoom = clampf(zoom + delta, 8.0, 42.0)
	_pose()

static func top(elevation: int) -> float:
	return elevation * 0.13 + 0.3

func redraw(world: Object, origin: Vector2i, people: Array, tribal_sites: Array = []) -> void:
	region = origin
	tile_data.clear()
	tile_data.resize(EDGE * EDGE)
	var chunks := {}
	var side: int = world.chunk_side()
	var dims: Vector2i = world.map_size()
	var existing: Array[int] = []
	var resource_cells: Array[int] = []
	for z in range(EDGE):
		for x in range(EDGE):
			var p := region + Vector2i(x, z)
			if p.x >= dims.x or p.y >= dims.y:
				continue
			@warning_ignore("integer_division")
			var chunk := p / side
			if not chunks.has(chunk):
				chunks[chunk] = world.tile_chunk(chunk.x, chunk.y)
			var cells: PackedInt32Array = chunks[chunk]
			var size_x := mini(side, dims.x - chunk.x * side)
			var j := ((p.y % side) * size_x + p.x % side) * 4
			if j + 4 > cells.size():
				continue
			var i := z * EDGE + x
			tile_data[i] = cells.slice(j, j + 4)
			existing.append(i)
			if tile_data[i][2] > 0:
				resource_cells.append(i)
	tiles.instance_count = existing.size()
	for instance in range(existing.size()):
		var i := existing[instance]
		var cell := tile_data[i]
		var h := top(cell[1])
		var p := _cell_position(i)
		var b := Basis().scaled(Vector3(1.0, h - FLOOR, 1.0))
		tiles.set_instance_transform(instance, Transform3D(b, Vector3(p.x, (h + FLOOR) * 0.5, p.y)))
		tiles.set_instance_color(instance, TINT[cell[0]])
	deposits.instance_count = resource_cells.size()
	for instance in range(resource_cells.size()):
		var i := resource_cells[instance]
		var p := _cell_position(i)
		var cell := tile_data[i]
		var scale := 0.65 + 0.6 * sqrt(cell[3] / 1000.0)
		var b := Basis().scaled(Vector3.ONE * scale)
		deposits.set_instance_transform(instance, Transform3D(b, Vector3(p.x, top(cell[1]) + 0.22 * scale, p.y)))
		deposits.set_instance_color(instance, DEPOSIT_TINT[cell[2]])
	var visible: Array[Vector3] = []
	var followed_index := -1
	for person: Dictionary in people:
		var p := Vector2i(int(person.x), int(person.y)) - region
		if Rect2i(0, 0, EDGE, EDGE).has_point(p):
			var cell := tile_data[p.y * EDGE + p.x]
			if not cell.is_empty():
				if int(person.id) == focused_id:
					followed_index = visible.size()
				visible.append(Vector3(p.x + 0.22, top(cell[1]) + 0.21, p.y + 0.18))
	residents.instance_count = visible.size()
	for i in visible.size():
		var b := Basis().scaled(Vector3.ONE * (1.45 if i == followed_index else 1.0))
		residents.set_instance_transform(i, Transform3D(b, visible[i]))
		residents.set_instance_color(i, Color("#f8f1a2") if i == followed_index else Color("#efab6b"))
	var camp_spots: Array[Vector3] = []
	var camp_colors: Array[Color] = []
	claims.clear()
	for camp: Dictionary in tribal_sites:
		if camp.economy.nation != null:
			var t: Dictionary = camp.economy.nation.territory
			var lo := Vector2i(int(t.min_x), int(t.min_y))
			var hi := Vector2i(int(t.max_x), int(t.max_y))
			claims.append(Rect2i(lo, hi - lo + Vector2i.ONE))
		var p := Vector2i(int(camp.x), int(camp.y)) - region
		if Rect2i(0, 0, EDGE, EDGE).has_point(p):
			var cell := tile_data[p.y * EDGE + p.x]
			if not cell.is_empty():
				camp_spots.append(Vector3(p.x - 0.19, top(cell[1]) + 0.41, p.y - 0.19))
				var hue := fmod(float(camp.id) * 0.382, 1.0)
				camp_colors.append(Color.from_hsv(hue, 0.47, 0.96))
	camps.instance_count = camp_spots.size()
	for i in camp_spots.size():
		camps.set_instance_transform(i, Transform3D(Basis().rotated(Vector3.UP, PI * 0.25), camp_spots[i]))
		camps.set_instance_color(i, camp_colors[i])
	redraw_overlay()

func _cell_position(index: int) -> Vector2i:
	@warning_ignore("integer_division")
	return Vector2i(index % EDGE, index / EDGE)

func redraw_overlay() -> void:
	lines.clear_surfaces()
	if not show_grid and not selection.has_area() and point.x < 0 and claims.is_empty():
		return
	var grid := StandardMaterial3D.new()
	grid.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	grid.vertex_color_use_as_albedo = true
	grid.vertex_color_is_srgb = true
	var geometry := PackedVector3Array()
	var colors := PackedColorArray()
	for i in tile_data.size():
		var cell := tile_data[i]
		if cell.is_empty():
			continue
		var p := _cell_position(i)
		var absolute := p + region
		var in_selection := selection.has_point(absolute)
		var in_claim := false
		for claim in claims:
			if claim.has_point(absolute):
				in_claim = true
				break
		if not show_grid and not in_selection and point != absolute and not in_claim:
			continue
		var y := top(cell[1]) + 0.012
		var color := Color("#76dad0") if in_claim else Color("#263d33")
		if in_selection:
			color = Color("#e3b970")
		if point == absolute:
			color = Color("#fff0ab")
		var corners := [Vector3(p.x - 0.49, y, p.y - 0.49), Vector3(p.x + 0.49, y, p.y - 0.49),
			Vector3(p.x + 0.49, y, p.y + 0.49), Vector3(p.x - 0.49, y, p.y + 0.49)]
		for j in range(4):
			geometry.append(corners[j])
			geometry.append(corners[(j + 1) % 4])
			colors.append(color)
			colors.append(color)
	if geometry.is_empty():
		return
	lines.surface_begin(Mesh.PRIMITIVE_LINES, grid)
	for i in geometry.size():
		lines.surface_set_color(colors[i])
		lines.surface_add_vertex(geometry[i])
	lines.surface_end()

func at_screen(position: Vector2) -> Vector2i:
	var origin := camera.project_ray_origin(position)
	var ray := camera.project_ray_normal(position)
	var closest := INF
	var hit_cell := Vector2i(-1, -1)
	for i in tile_data.size():
		var cell := tile_data[i]
		if cell.is_empty():
			continue
		var p := _cell_position(i)
		var box := AABB(Vector3(p.x - WIDTH / 2, FLOOR, p.y - WIDTH / 2),
			Vector3(WIDTH, top(cell[1]) - FLOOR, WIDTH))
		var hit: Variant = box.intersects_ray(origin, ray)
		if hit != null:
			var distance := origin.distance_squared_to(hit)
			if distance < closest:
				closest = distance
				hit_cell = p + region
	return hit_cell

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and _pointer_down:
		dragged.emit(at_screen(event.position))
	elif event is InputEventMouseButton:
		if event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by(-1.0)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(1.0)
		elif event.button_index == MOUSE_BUTTON_LEFT:
			_pointer_down = event.pressed
			var p := at_screen(event.position)
			if event.pressed:
				picked.emit(p)
			else:
				released.emit(p)
		else:
			return
	else:
		return
	accept_event()
