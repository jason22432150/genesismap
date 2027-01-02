extends "res://physical_scene_view.gd"
## A continuous orthographic view. The base map is one draped texture/mesh;
## a small moving MultiMesh window gives nearby terrain and pieces full detail.

signal picked(pos: Vector2i)
signal dragged(pos: Vector2i)
signal released(pos: Vector2i)
signal panned()
signal camera_changed()
signal context_requested(tile: Vector2i, viewport_position: Vector2)

const ResidentLayer = preload("res://resident_layer.gd")
const WildlifeLayer = preload("res://wildlife_layer.gd")
const ResidentAIStatus = preload("res://resident_ai_status.gd")
const ObjectLayer = preload("res://object_layer.gd")
const EcologyView = preload("res://ecology_view.gd")
const Footprints = preload("res://building_footprints.gd")
const NaturalVisual = preload("res://natural_terrain_visual.gd")

const BASE_GRID := 65
const DETAIL_EDGE := 48
const DETAIL_STEP := 8
const DETAIL_ZOOM := 49.0
const START_DETAIL_ZOOM := 27.0
const A_FLOOR := -4.5
const H_CEILING := 10.0
const CAMERA_AIM_Y := 2.5
const PAN_THRESHOLD := 5.0
const MIN_ZOOM := 5.5
const WHEEL_FACTOR := 1.12
const WHEEL_SECONDS := 0.22
const FIT_SECONDS := 0.40
const PIECE_REFRESH_SECONDS := 0.05
const AI_BADGE_LIMIT := 6
const AI_BADGE_INPUT_LIMIT := 32
const AI_BADGE_FONT_PX := 13
const AI_BADGE_REFRESH_SECONDS := 0.08
enum CameraMotion { NONE, ZOOM, FIT }
const TERRAIN_TINT := [
	Color("#86aa70"), Color("#48765d"), Color("#969d97"),
	Color("#5f9ea9"), Color("#c6aa75"), Color("#d7e4db"), Color("#968caf"),
]

var selection := Rect2i():
	set(value):
		selection = value
		if not _overlay_batch:
			_refresh_selection()
var point := Vector2i(-1, -1):
	set(value):
		point = value
		if not _overlay_batch:
			_refresh_selection()
var displayed_point: Vector2i:
	get:
		return _displayed_point
var selection_draws: int:
	get:
		return _selection_draws
var grid_draws: int:
	get:
		return _grid_draws
var selected_footprint := Rect2i()
var preview_footprint := Rect2i()
var preview_allowed := false
var screen_selection_active: bool:
	get:
		return _use_screen_selection
var focused_id := 0
var chinese := true
var indoor_focus_id: int:
	get:
		return _indoor_focus_id
var indoor_badge_text: String:
	get:
		return "屋內" if chinese else "Indoors"
var show_grid := true
var viewport: SubViewport
var camera: Camera3D
var resident_layer: ResidentLayer
var wildlife_layer: WildlifeLayer
var wildlife_data := {}
var _wildlife_event_floor := -1
var _wildlife_reset_pending := true
var _current_wildlife_events: Array = []
var object_layer: ObjectLayer
var turn := 0
var zoom := 26.0
var pan_on_left := true
var inspect_models := true
var center := Vector2.ZERO
var world_size := Vector2i.ONE

# Read-only inspection of rendering budgets and cache generation.
var broad_vertices := 0
var near_instances := 0
var detail_region := Rect2i()
var overview_builds := 0

var _world: Object
var _world_id := 0
var _source_tick := -1
var _source_key: Array = []
var _revision := -1
var _detail_revision := -1
var _broad: MeshInstance3D
var _drape: ShaderMaterial
var _weather_tint := Color.WHITE
var _natural_mode := false
var _natural_marks: NaturalVisual
var _aim_y := CAMERA_AIM_Y
var _texture: ImageTexture
var _tiles: MultiMesh
var _lines: ImmediateMesh
var _grid_material: StandardMaterial3D
var _road_mesh: ImmediateMesh
var _road_tiles: Dictionary = {}
var _road_key: Array = []
var _selection_lines: ImmediateMesh
var _selection_material: StandardMaterial3D
var _screen_selection: Control
var _indoor_focus_id := 0
var _indoor_roof := Vector3.ZERO
var _resident_ai_rows: Dictionary = {}
var _resident_ai_timer: Timer
var _resident_ai_font: Font
var _resident_ai_widths: Dictionary = {}
var _resident_ai_live_style: StyleBoxFlat
var _resident_ai_result_style: StyleBoxFlat
var _overlay_batch := false
var _grid_key: Array = []
var _selection_key: Array = []
var _displayed_point := Vector2i(-1, -1)
var _selection_draws := 0
var _grid_draws := 0
var _use_screen_selection := false
var _heights := PackedFloat32Array()
var _grid_size := Vector2i.ZERO
var _detail := PackedInt32Array()
var _people: Array = []
var _camps: Array = []
var _buildings: Array[Dictionary] = []
var _building_tiles: Dictionary = {}
var _site_tiles: Dictionary = {}
var _claims: Array[Rect2i] = []
var _pointer := 0
var _gesture_serial := 0
var _pointer_is_pan := false
var _moved := false
var _start := Vector2.ZERO
var _last := Vector2.ZERO
var _fit_mode := true
var _ready_for_world := false
var _camera_motion := CameraMotion.NONE
var _motion_start_center := Vector2.ZERO
var _motion_start_zoom := 0.0
var _motion_start_aim := CAMERA_AIM_Y
var _motion_goal_zoom := 0.0
var _motion_cursor := Vector2.ZERO
var _motion_anchor := Vector3.ZERO
var _motion_anchor_surface := 0.3
var _camera_detail_hint: Variant = null
var _motion_started_usec := 0
var _motion_piece_elapsed := 0.0

func refresh_badge_typography() -> void:
	_resident_ai_widths.clear()
	if is_instance_valid(_screen_selection): _screen_selection.queue_redraw()

func _ready() -> void:
	set_process(false)
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.gui_disable_input = true
	viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	add_child(viewport)
	mount_scene(viewport)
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
uniform bool natural_relief = false;
uniform vec3 weather_tint = vec3(1.0);
varying vec2 map_xz;
varying float relief;
varying float ground_height;
void vertex() {
	map_xz = VERTEX.xz;
	ground_height = VERTEX.y;
	relief = clamp(0.85 + 0.17 * dot(normalize(NORMAL), normalize(vec3(0.41, 0.86, 0.31))), 0.71, 1.0);
	if (natural_relief) {
		vec3 mountain_normal = normalize(vec3(NORMAL.x * 2.6, NORMAL.y, NORMAL.z * 2.6));
		relief = clamp(0.53 + 0.66 * dot(mountain_normal, normalize(vec3(0.66, 0.68, 0.32))), 0.42, 1.14);
	}
}
void fragment() {
	if (mask_detail && map_xz.x >= detail_bounds.x && map_xz.y >= detail_bounds.y
		&& map_xz.x < detail_bounds.z && map_xz.y < detail_bounds.w) { discard; }
	vec3 base = texture(terrain_image, UV).rgb;
	float shade = relief;
	if (natural_relief) {
		float grain = fract(sin(dot(floor(map_xz / 3.0), vec2(12.9898, 78.233))) * 43758.5453);
		float moisture_variation = 0.98 + 0.04 * grain;
		// Canonical water is blue, much less red than green, unlike ice/mana.
		bool water = base.b > base.g * 1.10 && base.g > base.r * 1.40;
		if (water) {
			base = mix(base, vec3(0.08, 0.28, 0.44), 0.47);
			shade = mix(0.98, relief, 0.20);
		} else {
			base *= moisture_variation;
			base = mix(base, vec3(0.73, 0.75, 0.66), clamp(ground_height / 24.0, 0.0, 1.0) * 0.08);
		}
	}
	ALBEDO = base * shade * weather_tint;
}
"""
	_drape = ShaderMaterial.new()
	_drape.shader = shader
	_broad = MeshInstance3D.new()
	_broad.material_override = _drape
	_broad.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	viewport.add_child(_broad)
	_natural_marks = NaturalVisual.new()
	_natural_marks.name = "NaturalReliefSilhouettes"
	_natural_marks.hide()
	viewport.add_child(_natural_marks)

	var cube := BoxMesh.new()
	cube.size = Vector3.ONE
	_tiles = _batch(cube)
	object_layer = ObjectLayer.new()
	object_layer.name = "WorldObjectModels"
	viewport.add_child(object_layer)
	resident_layer = ResidentLayer.new()
	resident_layer.name = "ResidentModels"
	viewport.add_child(resident_layer)
	wildlife_layer = WildlifeLayer.new()
	wildlife_layer.name = "WildlifeModels"
	viewport.add_child(wildlife_layer)
	_lines = ImmediateMesh.new()
	var overlay := MeshInstance3D.new()
	overlay.mesh = _lines
	overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	viewport.add_child(overlay)
	_grid_material = StandardMaterial3D.new()
	_grid_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_grid_material.vertex_color_use_as_albedo = true
	_grid_material.vertex_color_is_srgb = true
	_selection_lines = ImmediateMesh.new()
	var selected_outline := MeshInstance3D.new()
	selected_outline.mesh = _selection_lines
	selected_outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	viewport.add_child(selected_outline)
	_selection_material = StandardMaterial3D.new()
	_selection_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_selection_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_selection_material.vertex_color_use_as_albedo = true
	_selection_material.vertex_color_is_srgb = true
	_road_mesh = ImmediateMesh.new()
	var road_layer := MeshInstance3D.new()
	road_layer.name = "EconomicRoads"
	road_layer.mesh = _road_mesh
	road_layer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	viewport.add_child(road_layer)
	_screen_selection = Control.new()
	_screen_selection.name = "CommittedTileOutline"
	_screen_selection.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_screen_selection.focus_mode = Control.FOCUS_NONE
	_screen_selection.clip_contents = true
	add_child(_screen_selection)
	_screen_selection.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen_selection.draw.connect(_draw_screen_selection)
	_resident_ai_live_style = _resident_ai_style(Color("#16322c"), Color("#78c6ad"))
	_resident_ai_result_style = _resident_ai_style(Color("#25332d"), Color("#91a992"))
	_resident_ai_timer = Timer.new()
	_resident_ai_timer.name = "ResidentAIOverlayTimer"
	_resident_ai_timer.wait_time = AI_BADGE_REFRESH_SECONDS
	_resident_ai_timer.timeout.connect(_screen_selection.queue_redraw)
	add_child(_resident_ai_timer)
	resized.connect(_handle_resize)
	scene_buffer_changed.connect(_handle_resize)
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

func _top(elevation: int) -> float:
	return elevation * (0.48 if _natural_mode else 0.13) + 0.3

func _ground_floor() -> float:
	return -15.5 if _natural_mode else A_FLOOR

func _ground_ceiling() -> float:
	return 32.0 if _natural_mode else H_CEILING

func _fit_aim_y() -> float:
	return 12.0 if _natural_mode else CAMERA_AIM_Y

func redraw(world: Object, people: Array, tribal_sites: Array = [], structures: Array[Dictionary] = [], simulation_tick: int = -1, wildlife: Dictionary = {}, roads: Array = []) -> void:
	if world == null or not is_instance_valid(world) or not is_instance_valid(camera):
		return
	var dims: Vector2i = world.map_size()
	if dims.x < 1 or dims.y < 1:
		return
	var id: int = world.get_instance_id()
	var revision: int = world.overview_revision()
	var natural: bool = world.has_method("terrain_generation_code") and world.terrain_generation_code() == 2
	var new_world: bool = id != _world_id or dims != world_size or not _ready_for_world or natural != _natural_mode
	_natural_mode = natural
	if new_world:
		_detail_revision = -1
		set_resident_ai_activity({}, false)
		resident_layer.reset_residents()
		reset_wildlife_presentation()
	_world = world
	if _wildlife_reset_pending or simulation_tick < _source_tick:
		_wildlife_event_floor = simulation_tick
		_wildlife_reset_pending = false
	_source_tick = simulation_tick
	if world.has_method("motion_events_json") or world.has_method("last_events_json"):
		var events: Variant = JSON.parse_string(world.motion_events_json() if world.has_method("motion_events_json") else world.last_events_json())
		resident_layer.set_motion_events(events if events is Array else [], simulation_tick)
	wildlife_data = wildlife
	if wildlife_data.is_empty() and world.has_method("wildlife_json"):
		var parsed: Variant = JSON.parse_string(world.wildlife_json())
		wildlife_data = parsed if parsed is Dictionary else {}
	_current_wildlife_events = []
	for event in wildlife_data.get("events",[]):
		if event is Dictionary and int(event.get("tick",-1))>_wildlife_event_floor:
			_current_wildlife_events.append(event)
	resident_layer.set_wildlife_events(_current_wildlife_events,simulation_tick)
	_people = people
	_camps = tribal_sites
	if new_world or structures != _buildings:
		_buildings = structures
		_building_tiles = Footprints.index(structures)
	world_size = dims
	var occupied: Dictionary = {}
	for camp: Dictionary in _camps:
		occupied[Vector2i(int(camp.x), int(camp.y))] = true
	var sites_changed := occupied != _site_tiles
	_site_tiles = occupied
	var claims_changed := _read_claims()
	if new_world or revision != _revision:
		_world_id = id
		_revision = revision
		_build_base()
	_ready_for_world = true
	var road_tiles: Dictionary = {}
	for road: Variant in roads:
		if road_tiles.size() >= 2048:
			break
		if not road is Dictionary or not road.get("position") is Array or road.position.size() != 2:
			continue
		var tile := Vector2i(int(road.position[0]), int(road.position[1]))
		if _in_map(tile):
			road_tiles[tile] = true
	_road_tiles = road_tiles
	if new_world:
		fit_world()
	else:
		_refresh_detail(true)
		if sites_changed and detail_region.has_area():
			_place_deposits()
			_source_key = []
			_sync_ecology()
		_refresh_pieces()
		if claims_changed:
			_refresh_grid()
		_refresh_selection()
	_refresh_roads()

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

func set_weather_tint(tint: Color) -> void:
	if not _weather_tint.is_equal_approx(tint) and is_instance_valid(_drape):
		_weather_tint = tint
		_drape.set_shader_parameter("weather_tint", Vector3(tint.r, tint.g, tint.b))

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
	var natural_codes := PackedInt32Array()
	if _natural_mode:
		natural_codes.resize(broad_vertices)
	for iz in _grid_size.y:
		for ix in _grid_size.x:
			var index := iz * _grid_size.x + ix
			var at := Vector2(ix, iz) * pitch
			var p := Vector2i(mini(floori(at.x), world_size.x - 1), mini(floori(at.y), world_size.y - 1))
			var data: PackedInt32Array = _world.tile_info(p.x, p.y)
			var h := _top(data[1]) if data.size() >= 2 else 0.3
			if _natural_mode:
				natural_codes[index] = data[0] if data.size() > 0 else 0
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
	_drape.set_shader_parameter("natural_relief", _natural_mode)
	_natural_marks.visible = _natural_mode
	if _natural_mode:
		_natural_marks.rebuild(vertices, natural_codes, pitch)
		_natural_marks.set_detail(detail_region)
	overview_builds += 1

func _viewport_aspect() -> float:
	return maxf(size.x, 1.0) / maxf(size.y, 1.0)

func _view_offset() -> Vector3:
	return Vector3(0.78, 1.34, 0.78).rotated(Vector3.UP, turn * PI * 0.5).normalized()

func _pose() -> void:
	if not is_instance_valid(camera):
		return
	var target := Vector3(center.x, _aim_y, center.y)
	var distance := maxf(100.0, maxi(world_size.x, world_size.y) * 1.8 + 40.0)
	camera.position = target + _view_offset() * distance
	camera.look_at(target)
	camera.near = 0.05
	camera.far = distance * 2.5 + 120.0
	camera.size = zoom
	if is_instance_valid(_screen_selection):
		_screen_selection.queue_redraw()

func _fit_zoom() -> float:
	var basis := Basis.looking_at(-_view_offset())
	var half_width := world_size.x * 0.5
	var half_depth := world_size.y * 0.5
	var horizontal := 0.0
	var vertical := 0.0
	for x: float in [-half_width, half_width]:
		for z: float in [-half_depth, half_depth]:
			for h: float in [_ground_floor(), _ground_ceiling()]:
				var corner := Vector3(x, h - _fit_aim_y(), z)
				horizontal = maxf(horizontal, absf(basis.x.dot(corner)))
				vertical = maxf(vertical, absf(basis.y.dot(corner)))
	return maxf(8.0, 2.0 * maxf(horizontal / _viewport_aspect(), vertical) * 1.07 + 1.0)

func _world_middle() -> Vector2:
	return Vector2(world_size - Vector2i.ONE) * 0.5

func fit_world() -> void:
	cancel_camera_motion()
	_fit_mode = true
	center = _world_middle()
	_aim_y = _fit_aim_y()
	zoom = _fit_zoom()
	_apply_camera_pose(true)

func animate_fit() -> void:
	if not _ready_for_world:
		return
	_cancel_gesture()
	var fitted := _fit_zoom()
	if center.distance_squared_to(_world_middle()) < 0.000001 and is_equal_approx(zoom, fitted):
		fit_world()
		return
	_begin_camera_motion(CameraMotion.FIT, fitted)

func camera_animating() -> bool:
	return _camera_motion != CameraMotion.NONE

func cancel_camera_motion() -> void:
	_camera_motion = CameraMotion.NONE
	set_process(false)

# The tutorial owns a separate atlas. Take a stable snapshot of the last
# visible normal pose, even if a wheel animation has not reached its goal.
func capture_view_pose() -> Dictionary:
	return {"center": center, "zoom": zoom, "turn": turn, "fitted": _fit_mode, "detail_hint": _camera_detail_hint, "aim_y": _aim_y}

func restore_view_pose(pose: Dictionary) -> void:
	cancel_camera_motion()
	turn = int(pose.turn)
	if pose.fitted:
		fit_world()
		return
	_fit_mode = false
	center = pose.center
	zoom = float(pose.zoom)
	_aim_y = float(pose.get("aim_y", _fit_aim_y()))
	_limit_center()
	_apply_camera_pose(true, pose.detail_hint)

func _begin_camera_motion(kind: CameraMotion, goal: float) -> void:
	_fit_mode = false
	_camera_motion = kind
	_motion_start_center = center
	_motion_start_zoom = zoom
	_motion_start_aim = _aim_y
	_motion_goal_zoom = goal
	_motion_started_usec = Time.get_ticks_usec()
	_motion_piece_elapsed = PIECE_REFRESH_SECONDS
	set_process(true)

func _apply_camera_pose(refresh_pieces: bool, detail_hint: Variant = null) -> void:
	_camera_detail_hint = detail_hint
	_pose()
	var old_region := detail_region
	_refresh_detail(false)
	_refresh_selection()
	if refresh_pieces or detail_region != old_region:
		_refresh_pieces()
	camera_changed.emit()

func _process(delta: float) -> void:
	if not _ready_for_world or not camera_animating():
		cancel_camera_motion()
		return
	_motion_piece_elapsed += delta
	var fitting := _camera_motion == CameraMotion.FIT
	var duration := FIT_SECONDS if fitting else WHEEL_SECONDS
	# The frame delta can include work done before the user triggered
	# motion; use the event-relative clock so that is not a first-frame jump.
	var elapsed := (Time.get_ticks_usec() - _motion_started_usec) / 1_000_000.0
	var progress := clampf(elapsed / duration, 0.0, 1.0)
	# Log-space preserves smoothness at all scales. Ease both ends for the
	# much longer full-map move, and favor responsiveness for wheel input.
	var ease := smoothstep(0.0, 1.0, progress) if fitting else 1.0 - pow(1.0 - progress, 3.0)
	var goal := _fit_zoom() if fitting else _motion_goal_zoom
	zoom = goal if progress >= 1.0 else exp(lerpf(log(_motion_start_zoom), log(goal), ease))
	var detail_hint: Variant = null
	if fitting:
		# Grow the center translation with scale, not ahead of it. The
		# inspected corner should not whip past the viewport on pullback.
		var span := goal - _motion_start_zoom
		var mix := ease if absf(span) < 0.001 else clampf((zoom - _motion_start_zoom) / span, 0.0, 1.0)
		center = _motion_start_center.lerp(_world_middle(), mix)
		_aim_y = lerpf(_motion_start_aim, _fit_aim_y(), mix)
	else:
		detail_hint = _pin_visible_anchor()
	var rebuild_pieces := progress >= 1.0 or _motion_piece_elapsed >= PIECE_REFRESH_SECONDS
	if rebuild_pieces:
		_motion_piece_elapsed = 0.0
	_apply_camera_pose(rebuild_pieces, detail_hint)
	if progress >= 1.0:
		_fit_mode = fitting
		cancel_camera_motion()

func _pin_visible_anchor() -> Rect2i:
	# Reproject the same X/Z, using the geometry that will actually be
	# drawn this frame. At the LOD threshold it can be a different height
	# from the exact tile. Do not let that change move the visible target.
	var anchor := Vector2(_motion_anchor.x, _motion_anchor.z)
	var cell := Vector2i((anchor + Vector2.ONE * 0.5).floor())
	var cursor := _motion_cursor.clamp(Vector2.ZERO, size)
	center = _motion_start_center
	_pose()
	center += anchor - _at_elevation(cursor, _motion_anchor.y)
	_limit_center()
	var desired := _detail_rect()
	if not _in_map(cell):
		return desired
	var height := _surface_for_detail(anchor, desired)
	# The actual camera pose still has the start center; apply its new
	# transform only once after computing the corrected translation.
	center = _motion_start_center + anchor - _at_elevation(cursor, _motion_anchor.y + height - _motion_anchor_surface)
	_limit_center()
	var shifted := _detail_rect()
	# If the height correction crosses the rim of the near patch, retain
	# the first candidate rather than oscillating between exact and broad.
	# The hint is stored for live redraws until the camera next moves.
	return shifted if shifted.has_point(cell) == desired.has_point(cell) else desired

func _handle_resize() -> void:
	if not _ready_for_world:
		return
	if _fit_mode:
		fit_world()
	else:
		_pose()
		_refresh_selection()
		camera_changed.emit()

func _limit_center() -> void:
	center = center.clamp(Vector2.ZERO, Vector2(world_size - Vector2i.ONE))

func focus_tile(p: Vector2i, close: bool = true, close_zoom: float = START_DETAIL_ZOOM) -> void:
	cancel_camera_motion()
	_fit_mode = false
	center = Vector2(p)
	_limit_center()
	if _natural_mode:
		var tile: PackedInt32Array = _world.tile_info(int(center.x), int(center.y))
		_aim_y = _top(tile[1]) if tile.size() >= 2 else _fit_aim_y()
	if close:
		zoom = minf(zoom, close_zoom)
	_apply_camera_pose(true)

func pan_world(delta: Vector2) -> void:
	if not _ready_for_world or delta.is_zero_approx():
		return
	cancel_camera_motion()
	var previous := center
	center += delta
	_limit_center()
	if center == previous:
		return
	_fit_mode = false
	_apply_camera_pose(true)
	panned.emit()

func rotate_view() -> void:
	var refit := _fit_mode or _camera_motion == CameraMotion.FIT
	cancel_camera_motion()
	turn = (turn + 1) % 4
	if refit:
		fit_world()
	else:
		_pose()
		_refresh_selection()
		camera_changed.emit()

func zoom_by(delta: float) -> void:
	_zoom_at(delta, size * 0.5)

func _zoom_at(delta: float, pos: Vector2) -> void:
	if not _ready_for_world or _pointer != 0 or not is_finite(delta):
		return
	var current_goal := _motion_goal_zoom if _camera_motion == CameraMotion.ZOOM else zoom
	var goal := clampf(current_goal * pow(WHEEL_FACTOR, delta), MIN_ZOOM, maxf(14.0, _fit_zoom() * 1.35))
	if is_equal_approx(goal, current_goal):
		return
	var pixel := _to_view(pos)
	var origin := camera.project_ray_origin(pixel)
	var ray := camera.project_ray_normal(pixel)
	var hit := _terrain_ray_hit(origin, ray)
	if not hit.is_finite():
		var ground := _ray_point(origin, ray, 0.3)
		hit = Vector3(ground.x, 0.3, ground.y)
	_motion_anchor = hit
	_motion_anchor_surface = _surface(Vector2(hit.x, hit.z))
	_motion_cursor = pos
	_begin_camera_motion(CameraMotion.ZOOM, goal)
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
	var target: Rect2i = _detail_rect() if _camera_detail_hint == null else _camera_detail_hint
	var changed := target != detail_region or _detail_revision != _revision
	if not changed and not update_live:
		return
	detail_region = target
	_detail_revision = _revision
	if not target.has_area():
		near_instances = 0
		_tiles.instance_count = 0
		object_layer.update_deposits([], zoom)
		_sync_ecology()
		_detail.clear()
		_drape.set_shader_parameter("mask_detail", false)
		_natural_marks.set_detail(Rect2i())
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
		_sync_ecology()
		return
	_detail = fresh
	if changed:
		_place_tiles()
		var lo := Vector2(target.position) - Vector2.ONE * 0.5
		var hi := Vector2(target.end) - Vector2.ONE * 0.5
		_drape.set_shader_parameter("detail_bounds", Vector4(lo.x, lo.y, hi.x, hi.y))
		_drape.set_shader_parameter("mask_detail", true)
		_natural_marks.set_detail(detail_region)
		redraw_overlay()
	_place_deposits()
	_sync_ecology()

func _place_tiles() -> void:
	var target := detail_region
	near_instances = target.size.x * target.size.y
	_tiles.instance_count = near_instances
	for z in target.size.y:
		for x in target.size.x:
			var id := z * target.size.x + x
			var p := target.position + Vector2i(x, z)
			var h := _top(_detail[id * 4 + 1])
			var floor_y := _ground_floor()
			var basis := Basis().scaled(Vector3(1.002, h - floor_y, 1.002))
			_tiles.set_instance_transform(id, Transform3D(basis, Vector3(p.x, (h + floor_y) * 0.5, p.y)))
			var kind := _detail[id * 4]
			var tint: Color = TERRAIN_TINT[kind]
			if _natural_mode:
				tint = NaturalVisual.tile_tint(tint, kind, _detail[id * 4 + 1], p.x, p.y)
			_tiles.set_instance_color(id, tint)

func _place_deposits() -> void:
	var entries: Array[Dictionary] = []
	# Only this snapped near window supplies detailed resource models. It
	# is independent of mouse motion and stays bounded on a 4,096² world.
	var mid := Vector2(detail_region.position) + Vector2(detail_region.size - Vector2i.ONE) * 0.5
	for id in near_instances:
		var kind := _detail[id * 4 + 2]
		if kind < 1 or kind > 3 or _detail[id * 4 + 3] <= 0:
			continue
		var x := detail_region.position.x + id % detail_region.size.x
		@warning_ignore("integer_division")
		var z := detail_region.position.y + id / detail_region.size.x
		var tile := Vector2i(x, z)
		var h := _top(_detail[id * 4 + 1])
		entries.append({"kind": ["", "food", "wood", "stone"][kind], "tile": tile,
			"position": Vector3(x, h, z), "strength": _detail[id * 4 + 3],
			"distance": mid.distance_squared_to(Vector2(tile)), "shared_site": _site_tiles.has(tile)})
	object_layer.update_deposits(entries, zoom)

func _sync_ecology() -> void:
	var enabled: bool = _world.ecology_enabled()
	var key := [_world_id, _revision, detail_region, _source_tick, enabled]
	if key == _source_key:
		return
	_source_key = key
	var entries: Array[Dictionary] = []
	if not enabled or not detail_region.has_area():
		object_layer.update_sources(entries, zoom)
		return
	# Bounded source traversal. Broad 3D terrain and 2D raster do not allocate
	# individual living resource instances for the entire world.
	var side: int = _world.chunk_side()
	var chunks: Dictionary = {}
	var middle := Vector2(detail_region.position) + Vector2(detail_region.size - Vector2i.ONE) * 0.5
	for z in detail_region.size.y:
		for x in detail_region.size.x:
			var tile := detail_region.position + Vector2i(x, z)
			@warning_ignore("integer_division")
			var chunk := tile / side
			if not chunks.has(chunk):
				chunks[chunk] = _world.ecology_chunk(chunk.x, chunk.y)
			var cells: PackedInt32Array = chunks[chunk]
			var span := mini(side, world_size.x - chunk.x * side)
			var index := ((tile.y % side) * span + tile.x % side) * EcologyView.STRIDE
			if index + EcologyView.STRIDE > cells.size() or cells[index] == EcologyView.Kind.NONE:
				continue
			var state := EcologyView.mesh_name(cells[index], cells[index + 1], cells[index + 2])
			if state.is_empty() or (state == "wildlife" and _world.has_method("wildlife_json")):
				continue
			var h := _top(_detail[(z * detail_region.size.x + x) * 4 + 1])
			entries.append({"kind": state, "position": Vector3(tile.x, h, tile.y), "tile": tile,
				"strength": cells[index + 2], "capacity": cells[index + 3], "distance": middle.distance_squared_to(Vector2(tile))})
	object_layer.update_sources(entries, zoom)

func _refresh_pieces() -> void:
	if not _ready_for_world:
		return
	var sites: Array[Dictionary] = []
	for camp: Dictionary in _camps:
		var p := Vector2i(int(camp.x), int(camp.y))
		if not _in_map(p):
			continue
		var at := Vector2(p)
		var detail := detail_region.has_point(p)
		var shared := false
		if detail:
			var local := p - detail_region.position
			var i := (local.y * detail_region.size.x + local.x) * 4
			shared = i + 3 < _detail.size() and _detail[i + 2] > 0 and _detail[i + 3] > 0
		sites.append({"camp": camp, "tile": p, "position": Vector3(at.x, _surface(at), at.y),
			"detail": detail, "distance": at.distance_squared_to(center), "shared_deposit": shared})
	object_layer.update_sites(sites, zoom)
	var placed: Array[Dictionary] = []
	for structure: Dictionary in _buildings:
		var rect: Rect2i = structure.rect
		var p := rect.position
		var centroid := Vector2(p) + Vector2(rect.size - Vector2i.ONE) * 0.5
		var detail := detail_region.intersects(rect)
		var y := _top(int(structure.elevation)) if detail else maxf(_surface(centroid), _top(int(structure.elevation)))
		placed.append({"rect": rect, "kind": str(structure.kind), "tribe_id": int(structure.tribe_id),
			"position": Vector3(p.x, y, p.y), "detail": detail, "distance": centroid.distance_squared_to(center)})
	object_layer.update_buildings(placed, zoom)
	_refresh_residents()
	_refresh_wildlife()

func reset_wildlife_presentation() -> void:
	_wildlife_reset_pending = true
	wildlife_data = {}
	_current_wildlife_events.clear()
	if is_instance_valid(wildlife_layer): wildlife_layer.reset_animals()

func _refresh_wildlife() -> void:
	var entries: Array[Dictionary] = []
	for raw in wildlife_data.get("animals",[]):
		if entries.size() >= WildlifeLayer.MAX_ANIMALS: break
		if not raw is Dictionary: continue
		var tile := Vector2i(int(raw.get("x",-1)),int(raw.get("y",-1)))
		if not _in_map(tile): continue
		var at := Vector2(tile)
		entries.append({"animal":raw,"position":Vector3(at.x,_surface(at),at.y),"detail":detail_region.has_point(tile),"distance":at.distance_squared_to(center)})
	wildlife_layer.update_animals(entries,zoom,_source_tick,camera.global_transform.basis.x)
	var event_entries: Array[Dictionary] = []
	for event in _current_wildlife_events:
		if event_entries.size()>=128: break
		if not event is Dictionary: continue
		var tile:=Vector2i(int(event.get("x",-1)),int(event.get("y",-1)))
		if not _in_map(tile): continue
		var at:=Vector2(tile)
		event_entries.append({"event":event,"position":Vector3(at.x,_surface(at),at.y),"detail":detail_region.has_point(tile)})
	wildlife_layer.set_events(event_entries,_source_tick,chinese)

func _refresh_residents() -> void:
	_indoor_focus_id = 0
	var residents: Array[Dictionary] = []
	for person: Dictionary in _people:
		var p := Vector2i(int(person.x), int(person.y))
		var at := Vector2(p)
		var chosen := int(person.id) == focused_id
		var structure: Dictionary = _building_tiles.get(p, {})
		var indoors := not structure.is_empty()
		# A native building covers the figure, but not the roof or tracking.
		if indoors and not chosen:
			continue
		var entry := {"resident": person, "position": Vector3(at.x + 0.07, _surface(at), at.y + 0.06),
			"detail": not indoors and detail_region.has_point(p), "focused": chosen,
			"indoors": indoors, "distance": at.distance_squared_to(center)}
		if indoors:
			var rect: Rect2i = structure.rect
			var middle := Vector2(rect.position) + Vector2(rect.size - Vector2i.ONE) * 0.5
			var floor_y := _top(int(structure.elevation))
			if not detail_region.intersects(rect):
				floor_y = maxf(floor_y, _surface(middle))
			var model := object_layer.building_state(p)
			var roof_y := floor_y + ObjectLayer.building_roof_height(str(structure.kind))
			if not model.is_empty():
				var bounds: AABB = model.bounds
				roof_y = bounds.end.y
			_indoor_focus_id = int(person.id)
			_indoor_roof = Vector3(middle.x, roof_y + 0.08, middle.y)
			entry.indoor_marker = _indoor_roof
		elif _site_tiles.has(p):
			# Move only the outdoor drawing off the center of its tile so
			# the tent stays readable. The figure is full size on the ground.
			var side := -0.33 if int(person.id) % 2 == 0 else 0.32
			entry.visual_offset = Vector3(side - 0.07, 0.0, 0.26)
			if chosen:
				var shared_roof := _shared_camp_roof(p)
				if shared_roof > 0.0:
					entry.focus_marker_floor = _surface(at) + shared_roof + 0.08
		residents.append(entry)
	resident_layer.update_residents(residents, zoom, _source_tick)
	_sync_resident_ai_timer()
	_screen_selection.queue_redraw()

func _shared_camp_roof(tile: Vector2i) -> float:
	# At most the one selected resident needs this visual offset. Other
	# campsite residents keep their existing forecourt meshes and transforms.
	for camp: Dictionary in _camps:
		if Vector2i(int(camp.x), int(camp.y)) != tile:
			continue
		var facilities := ObjectLayer.legacy_facility_kinds(camp.get("economy", {}))
		if not facilities.is_empty():
			return ObjectLayer.building_roof_height(facilities[0]) * ObjectLayer.LEGACY_HEIGHT_SCALE
		break
	return 0.0


func _surface(at: Vector2) -> float:
	var cell := Vector2i((at + Vector2.ONE * 0.5).floor())
	if detail_region.has_point(cell):
		var p := cell - detail_region.position
		var index := (p.y * detail_region.size.x + p.x) * 4
		if index + 1 < _detail.size():
			return _top(_detail[index + 1])
	return _broad_surface(at)

func _surface_for_detail(at: Vector2, bounds: Rect2i) -> float:
	var cell := Vector2i((at + Vector2.ONE * 0.5).floor())
	if not bounds.has_point(cell):
		return _broad_surface(at)
	if _detail_revision == _revision and detail_region.has_point(cell):
		return _surface(at)
	# Only the anchored tile is inspected when a patch will enter detail.
	var tile: PackedInt32Array = _world.tile_info(cell.x, cell.y)
	return _top(tile[1]) if tile.size() >= 2 else _broad_surface(at)

func _broad_surface(at: Vector2) -> float:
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

func set_selection_overlay(tile: Vector2i, area: Rect2i) -> void:
	# The controller can commit both values without drawing an intermediate frame.
	_overlay_batch = true
	point = tile
	selection = area
	_overlay_batch = false
	_refresh_selection()

func set_footprints(selected_rect: Rect2i, preview_rect: Rect2i, allowed: bool) -> void:
	if selected_footprint == selected_rect and preview_footprint == preview_rect and preview_allowed == allowed:
		return
	selected_footprint = selected_rect
	preview_footprint = preview_rect
	preview_allowed = allowed
	_refresh_selection()

func redraw_overlay() -> void:
	_refresh_roads()
	_refresh_grid()
	_refresh_selection()

func _refresh_roads() -> void:
	if not _ready_for_world or not is_instance_valid(_road_mesh):
		return
	var key := [_world_id, _revision, detail_region, _road_tiles]
	if key == _road_key:
		return
	_road_key = key
	_road_mesh.clear_surfaces()
	if _road_tiles.is_empty():
		return
	_road_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _selection_material)
	for tile: Vector2i in _road_tiles:
		var center := Vector2(tile)
		var half := 0.16
		_road_patch(center - Vector2.ONE * half, center + Vector2.ONE * half)
		for dir: Vector2i in [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]:
			if not _road_tiles.has(tile + dir):
				continue
			var arm := Vector2(dir) * 0.51
			var across := Vector2(Vector2(dir).orthogonal().abs()) * half
			var low := (center + arm).min(center) - across
			var high := (center + arm).max(center) + across
			_road_patch(low, high)
	_road_mesh.surface_end()

func _road_patch(low: Vector2, high: Vector2) -> void:
	var a := low
	var b := Vector2(high.x, low.y)
	var c := high
	var d := Vector2(low.x, high.y)
	for v: Vector2 in [a,b,c,a,c,d]:
		_road_mesh.surface_set_color(Color("#a28563"))
		_road_mesh.surface_add_vertex(Vector3(v.x, _surface(v) + 0.065, v.y))

func _refresh_grid() -> void:
	if not _ready_for_world or not is_instance_valid(_lines):
		return
	var key := [_world_id, _revision, detail_region, show_grid, _claims]
	if key == _grid_key:
		return
	_grid_key = key
	_grid_draws += 1
	_lines.clear_surfaces()
	if not (show_grid and detail_region.has_area()) and _claims.is_empty():
		return
	_lines.surface_begin(Mesh.PRIMITIVE_LINES, _grid_material)
	if show_grid and detail_region.has_area():
		for z in detail_region.size.y:
			for x in detail_region.size.x:
				var p := detail_region.position + Vector2i(x, z)
				_outline(Rect2i(p, Vector2i.ONE), Color("#263d33"), 0.018)
	for claim: Rect2i in _claims:
		_outline(claim, Color("#76dad0"), 0.045)
	_lines.surface_end()

func _refresh_selection() -> void:
	if not _ready_for_world or not is_instance_valid(_selection_lines):
		return
	var valid_point := point if _in_map(point) else Vector2i(-1, -1)
	var board := Rect2i(Vector2i.ZERO, world_size)
	var clipped := selection.intersection(board)
	var focus_rect := selected_footprint.intersection(board)
	var ghost := preview_footprint.intersection(board)
	# Near tiles use their exact 3D geometry. At coarse scale a single cell
	# can be smaller than a pixel, so identify its projection with a bounded frame.
	var use_screen := valid_point.x >= 0 and not detail_region.has_point(valid_point) and size.y / maxf(zoom, 1.0) < 13.0
	var draw_ghost := ghost.has_area() and size.y / maxf(zoom, 1.0) >= 13.0
	var key := [_world_id, _revision, detail_region, valid_point, clipped, use_screen, focus_rect, ghost, preview_allowed, draw_ghost]
	if key == _selection_key:
		return
	_selection_key = key
	_displayed_point = valid_point
	_use_screen_selection = use_screen
	_selection_draws += 1
	_selection_lines.clear_surfaces()
	_screen_selection.queue_redraw()
	var draw_tile := valid_point.x >= 0 and not use_screen
	if not clipped.has_area() and not draw_tile and not draw_ghost:
		return
	_selection_lines.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _selection_material)
	if clipped.has_area():
		_selection_border(clipped, Color("#dca967"), 0.036, 0.064, 0.070)
	if draw_tile:
		var tile := focus_rect if focus_rect.has_area() else Rect2i(valid_point, Vector2i.ONE)
		_selection_border(tile, Color("#221d13"), 0.104, 0.111, 0.086)
		_selection_border(tile, Color("#fff0a6"), 0.062, 0.111, 0.095)
	if draw_ghost:
		_selection_border(ghost, Color("#21190c"), 0.117, 0.067, 0.111)
		_selection_border(ghost, Color("#9ef2c6") if preview_allowed else Color("#ff9590"), 0.073, 0.067, 0.120)
	_selection_lines.surface_end()

func _selection_border(rect: Rect2i, tint: Color, width: float, inset: float, lift: float) -> void:
	var lo := Vector2(rect.position) - Vector2.ONE * (0.5 - inset)
	var hi := Vector2(rect.end) - Vector2.ONE * (0.5 + inset)
	var polygon := [lo, Vector2(hi.x, lo.y), hi, Vector2(lo.x, hi.y)]
	for i in 4:
		var a: Vector2 = polygon[i]
		var b: Vector2 = polygon[(i + 1) % 4]
		var side := b - a
		var offset := side.orthogonal().normalized() * width * 0.5
		var parts := mini(64, maxi(1, ceili(side.length() / 1.5)))
		for index in parts:
			var p := a.lerp(b, float(index) / parts)
			var q := a.lerp(b, float(index + 1) / parts)
			var left := p - offset
			var right := p + offset
			var far_left := q - offset
			var far_right := q + offset
			var vertices := [left, right, far_right, left, far_right, far_left]
			for vertex: Vector2 in vertices:
				_selection_lines.surface_set_color(tint)
				_selection_lines.surface_add_vertex(Vector3(vertex.x, _surface(vertex) + lift, vertex.y))

func _screen_footprint(rect: Rect2i) -> Rect2:
	var board := Rect2i(Vector2i.ZERO, world_size)
	var r := rect.intersection(board)
	if not r.has_area():
		return Rect2()
	var a := Vector2(r.position) - Vector2.ONE * 0.46
	var b := Vector2(r.end) - Vector2.ONE * 0.54
	var bounds := Rect2()
	for p: Vector2 in [a, Vector2(b.x, a.y), b, Vector2(a.x, b.y)]:
		var projection := from_frame(camera.unproject_position(Vector3(p.x, _surface(p), p.y)))
		if not bounds.has_area() and p == a:
			bounds = Rect2(projection, Vector2.ONE * 0.01)
		else:
			bounds = bounds.expand(projection)
	var extent := bounds.size.max(Vector2(14, 14))
	return Rect2(bounds.get_center() - extent * 0.5, extent)

func _draw_screen_selection() -> void:
	if not _ready_for_world:
		return
	if _use_screen_selection and _in_map(_displayed_point):
		var projected := screen_at(_displayed_point)
		var border := _screen_footprint(selected_footprint) if selected_footprint.has_area() else Rect2(projected - Vector2(7, 7), Vector2(14, 14))
		_screen_border(border, Color("#fff0a6"))
	if preview_footprint.has_area() and size.y / maxf(zoom, 1.0) < 13.0:
		_screen_border(_screen_footprint(preview_footprint), Color("#9ef2c6") if preview_allowed else Color("#ff9590"))
	_draw_indoor_badge()
	_draw_resident_ai_badges()

# Only a single CanvasItem draws the labels. The controller supplies bounded,
# verified resident activity, never model text nor transport metadata.
func set_resident_ai_activity(rows: Dictionary, enabled: bool) -> void:
	var next := {}
	if enabled:
		var inspected := 0
		for key: Variant in rows:
			inspected += 1
			if inspected > AI_BADGE_INPUT_LIMIT:
				break
			if typeof(key) != TYPE_INT or int(key) <= 0 or not rows[key] is Dictionary:
				continue
			var safe := ResidentAIStatus.sanitize(rows[key])
			if not safe.is_empty():
				next[key] = safe
	if next == _resident_ai_rows:
		return
	_resident_ai_rows = next
	_sync_resident_ai_timer()
	if is_instance_valid(_screen_selection):
		_screen_selection.queue_redraw()

func _sync_resident_ai_timer() -> void:
	if not is_instance_valid(_resident_ai_timer):
		return
	var active := is_visible_in_tree() and detail_region.has_area() and not _resident_ai_rows.is_empty()
	if active and _resident_ai_timer.is_stopped():
		_resident_ai_timer.start()
	elif not active and not _resident_ai_timer.is_stopped():
		_resident_ai_timer.stop()

func resident_ai_badges() -> Array[Dictionary]:
	var visible: Array[Dictionary] = []
	for badge: Dictionary in _resident_ai_layout():
		visible.append({"id": badge.id, "text": badge.text, "rect": badge.rect})
	return visible

func _resident_ai_layout() -> Array[Dictionary]:
	var visible: Array[Dictionary] = []
	if _resident_ai_rows.is_empty() or not _ready_for_world or not is_visible_in_tree() \
			or not detail_region.has_area() or not is_instance_valid(camera) or not is_instance_valid(resident_layer):
		return visible
	var view := Rect2(Vector2.ZERO, size)
	if view.size.x < 56.0 or view.size.y < 54.0:
		return visible
	var occupied: Array[Rect2] = []
	var roof := indoor_badge_rect()
	if roof.has_area():
		# Do not also cover the roof badge's leader or pin.
		var roof_pin := from_frame(camera.unproject_position(_indoor_roof))
		occupied.append(roof.expand(roof_pin).grow(6.0))
	var candidates: Array[Dictionary] = []
	for key: int in _resident_ai_rows:
		var actor := resident_layer.state_for(key)
		if actor.is_empty() or actor.get("ghost",false) or not bool(actor.get("detail", false)) or bool(actor.get("indoors", false)):
			continue
		var feet: Vector3 = actor.display_position + actor.visual_offset
		if not feet.is_finite() or camera.is_position_behind(feet):
			continue
		var foot_point := from_frame(camera.unproject_position(feet))
		var head_point := from_frame(camera.unproject_position(feet + Vector3.UP * 1.94))
		if not view.has_point(foot_point) or not view.has_point(head_point):
			continue
		var activity: Dictionary = _resident_ai_rows[key]
		candidates.append({"id": key, "head": head_point, "thinking": activity.kind == "thinking",
			"focused": key == focused_id, "distance": head_point.distance_squared_to(view.get_center())})
	candidates.sort_custom(_resident_ai_badge_before)
	for candidate: Dictionary in candidates:
		var label := ResidentAIStatus.text(_resident_ai_rows[candidate.id], chinese)
		var glyph_width := _resident_ai_width(label)
		var extent := Vector2(glyph_width + 22.0, 22.0)
		if label.is_empty() or extent.x > view.size.x - 12.0:
			continue
		var head: Vector2 = candidate.head
		var left := clampf(head.x - extent.x * 0.5, 6.0, view.size.x - extent.x - 6.0)
		var top := head.y - extent.y - 5.0
		for offset: float in [0.0, extent.y + 4.0]:
			var rect := Rect2(Vector2(left, top - offset), extent)
			if rect.position.y < 4.0 or _resident_ai_collision(rect, occupied):
				continue
			visible.append({"id": candidate.id, "text": label, "rect": rect, "thinking": candidate.thinking})
			occupied.append(rect.grow(4.0))
			break
		if visible.size() >= AI_BADGE_LIMIT:
			break
	return visible

func _resident_ai_badge_before(a: Dictionary, b: Dictionary) -> bool:
	if a.focused != b.focused:
		return a.focused
	if a.thinking != b.thinking:
		return a.thinking
	if a.distance != b.distance:
		return a.distance < b.distance
	return a.id < b.id

func _resident_ai_collision(rect: Rect2, occupied: Array[Rect2]) -> bool:
	for other: Rect2 in occupied:
		if rect.intersects(other):
			return true
	return false

func _resident_ai_width(text: String) -> float:
	var font := get_theme_default_font()
	if font != _resident_ai_font:
		_resident_ai_font = font
		_resident_ai_widths.clear()
	if not _resident_ai_widths.has(text):
		_resident_ai_widths[text] = ceilf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, AI_BADGE_FONT_PX).x)
	return float(_resident_ai_widths[text])

func _resident_ai_style(fill: Color, border: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	return style

func _draw_resident_ai_badges() -> void:
	if _resident_ai_rows.is_empty():
		return
	var font := get_theme_default_font()
	var baseline_offset := (font.get_ascent(AI_BADGE_FONT_PX) - font.get_descent(AI_BADGE_FONT_PX)) * 0.5
	for badge: Dictionary in _resident_ai_layout():
		var rect: Rect2 = badge.rect
		var live: bool = badge.thinking
		var accent := Color("#c1fae8") if live else Color("#e4f0df")
		_screen_selection.draw_style_box(_resident_ai_live_style if live else _resident_ai_result_style, rect)
		_screen_selection.draw_circle(Vector2(rect.position.x + 8.0, rect.get_center().y), 2.2,
			Color("#88ebc5") if live else Color("#bdcbac"), true, -1.0, true)
		_screen_selection.draw_string(font, Vector2(rect.position.x + 15.0, rect.get_center().y + baseline_offset),
			badge.text, HORIZONTAL_ALIGNMENT_LEFT, -1, AI_BADGE_FONT_PX, accent)

func indoor_badge_rect() -> Rect2:
	if _indoor_focus_id == 0 or not is_instance_valid(camera) or camera.is_position_behind(_indoor_roof):
		return Rect2()
	var pin := from_frame(camera.unproject_position(_indoor_roof))
	if not Rect2(Vector2.ZERO, size).has_point(pin):
		return Rect2()
	var content := get_theme_default_font().get_string_size(indoor_badge_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14)
	var extent := Vector2(content.x + 15.0, 24.0)
	if size.x < extent.x + 8.0 or size.y < extent.y + 8.0:
		return Rect2()
	var top := pin.y - extent.y - 12.0
	if top < 4.0:
		top = pin.y + 12.0
	return Rect2(Vector2(clampf(pin.x - extent.x * 0.5, 4.0, size.x - extent.x - 4.0),
		clampf(top, 4.0, size.y - extent.y - 4.0)), extent)

func _draw_indoor_badge() -> void:
	var rect := indoor_badge_rect()
	if not rect.has_area():
		return
	var pin := from_frame(camera.unproject_position(_indoor_roof))
	var gold := Color("#ffe6a1")
	var attach := Vector2(clampf(pin.x, rect.position.x + 4.0, rect.end.x - 4.0),
		rect.position.y if pin.y < rect.get_center().y else rect.end.y)
	_screen_selection.draw_line(pin, attach, Color("#221b12"), 3.0, true)
	_screen_selection.draw_line(pin, attach, gold, 1.0, true)
	_screen_selection.draw_circle(pin, 3.2, Color("#221b12"), true, -1.0, true)
	_screen_selection.draw_circle(pin, 1.8, gold, true, -1.0, true)
	_screen_selection.draw_rect(rect, Color("#282317"))
	_screen_selection.draw_rect(rect, gold, false, 1.0)
	var font := get_theme_default_font()
	var baseline := rect.get_center().y + (font.get_ascent(14) - font.get_descent(14)) * 0.5
	_screen_selection.draw_string(font, Vector2(rect.position.x + 7.0, baseline),
		indoor_badge_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, gold)

func _screen_border(border: Rect2, tint: Color) -> void:
	if border.has_area() and Rect2(Vector2.ZERO, size).intersects(border):
		_screen_selection.draw_rect(border, Color("#21190c"), false, 4.0)
		_screen_selection.draw_rect(border, tint, false, 2.0)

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
	return to_frame(p)

func _ray_point(origin: Vector3, ray: Vector3, elevation: float) -> Vector2:
	var p := origin + ray * ((elevation - origin.y) / ray.y)
	return Vector2(p.x, p.z)

func _at_elevation(pos: Vector2, elevation: float) -> Vector2:
	var view := _to_view(pos)
	return _ray_point(camera.project_ray_origin(view), camera.project_ray_normal(view), elevation)

func _ground_at(pos: Vector2) -> Vector2:
	return _at_elevation(pos, 0.3)

func screen_at(tile: Vector2i) -> Vector2:
	if not _ready_for_world or not _in_map(tile):
		return Vector2(-1, -1)
	var projected := camera.unproject_position(Vector3(tile.x, _surface(Vector2(tile)), tile.y))
	return from_frame(projected)

func _terrain_ray_hit(origin: Vector3, ray: Vector3) -> Vector3:
	var top := _ground_ceiling()
	var bottom := _ground_floor()
	var previous := top
	# Narrow sampling maintains tile picking accuracy even with taller natural
	# relief. Legacy's original bounded ray walk remains bit-for-bit unchanged.
	var steps := maxi(48, ceili((top - bottom) / 0.24)) if _natural_mode else 48
	for i in range(1, steps + 1):
		var h := lerpf(top, bottom, i / float(steps))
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
			return Vector3(hit.x, lo, hit.y)
		previous = h
	return Vector3.INF

func at_screen(pos: Vector2, inspect_objects: bool = false) -> Vector2i:
	if not _ready_for_world or not Rect2(Vector2.ZERO, size).has_point(pos):
		return Vector2i(-1, -1)
	var vp := _to_view(pos)
	var origin := camera.project_ray_origin(vp)
	var ray := camera.project_ray_normal(vp)
	var hit := _terrain_ray_hit(origin, ray)
	if inspect_objects:
		var limit := origin.distance_squared_to(hit) if hit.is_finite() else INF
		var object_tile := object_layer.tile_at_ray(origin, ray, limit)
		if _in_map(object_tile):
			return object_tile
	if hit.is_finite():
		return Vector2i((Vector2(hit.x, hit.z) + Vector2.ONE * 0.5).floor())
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
		cancel_camera_motion()
	_sync_resident_ai_timer()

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
			var factor := clampf(event.factor, 0.10, 4.0) if is_finite(event.factor) and event.factor > 0.0 else 1.0
			_zoom_at(-factor if button == MOUSE_BUTTON_WHEEL_UP else factor, event.position)
		elif button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			if event.pressed and _pointer == 0:
				cancel_camera_motion()
				_pointer = button
				_gesture_serial += 1
				_pointer_is_pan = button != MOUSE_BUTTON_LEFT or pan_on_left
				_moved = false
				_start = event.position
				_last = _start
				if not _pointer_is_pan:
					picked.emit(at_screen(event.position))
			elif not event.pressed and button == _pointer:
				var inspect_objects := inspect_models and button == MOUSE_BUTTON_LEFT and _pointer_is_pan and not _moved
				var at := at_screen(event.position, inspect_objects)
				var right_click: bool = button == MOUSE_BUTTON_RIGHT and not _moved and event.position.distance_to(_start) < PAN_THRESHOLD
				if button == MOUSE_BUTTON_LEFT and not _moved:
					if _pointer_is_pan:
						picked.emit(at)
					released.emit(at)
				_pointer = 0
				_moved = false
				if right_click and _in_map(at):
					# Reset the pan gesture before a popup takes focus.
					context_requested.emit(at, get_global_transform_with_canvas() * event.position)
		else:
			return
		accept_event()
