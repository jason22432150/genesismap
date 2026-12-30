extends Node3D
## Noninteractive, bounded silhouette clusters for distant natural terrain.
## They are deliberately hidden inside the detailed tile window, where actual
## resource/ecology models and structures are the authoritative visible objects.

const TREE_LIMIT := 900
const ROCK_LIMIT := 260
var _trees: MultiMesh
var _rocks: MultiMesh
var _material: ShaderMaterial
var _tree_marks := PackedVector3Array()
var _rock_marks := PackedVector3Array()

func _ready() -> void:
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode world_vertex_coords;
uniform vec4 detail_bounds;
uniform bool mask_detail = false;
varying vec2 position_xz;
void vertex() {
	position_xz = VERTEX.xz;
}
void fragment() {
	if (mask_detail && position_xz.x >= detail_bounds.x && position_xz.y >= detail_bounds.y
		&& position_xz.x < detail_bounds.z && position_xz.y < detail_bounds.w) { discard; }
	ALBEDO = COLOR.rgb;
	ROUGHNESS = 1.0;
}
"""
	_material = ShaderMaterial.new()
	_material.shader = shader
	var canopy := CylinderMesh.new()
	canopy.top_radius = 0.0
	canopy.bottom_radius = 0.42
	canopy.height = 1.0
	canopy.radial_segments = 5
	canopy.rings = 1
	_trees = _batch(canopy, "DistantForest")
	var rocky := SphereMesh.new()
	rocky.radius = 0.5
	rocky.height = 0.8
	rocky.radial_segments = 5
	rocky.rings = 2
	_rocks = _batch(rocky, "DistantRock")

func _batch(mesh: Mesh, title: String) -> MultiMesh:
	var batch := MultiMesh.new()
	batch.transform_format = MultiMesh.TRANSFORM_3D
	batch.use_colors = true
	batch.mesh = mesh
	var draw := MultiMeshInstance3D.new()
	draw.name = title
	draw.multimesh = batch
	draw.material_override = _material
	draw.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(draw)
	return batch

static func _variation(x: int, y: int) -> int:
	# Coordinate hash only; no global PRNG state or game simulation input.
	var v := (x * 73856093) ^ (y * 19349663) ^ 9137
	return int((v ^ (v >> 13)) & 255)

static func tile_tint(base: Color, terrain: int, elevation: int, x: int, y: int) -> Color:
	# Fine variation is gentle and never changes the underlying categorical
	# terrain. River gets a colder, clearer lowland/shallow-water palette.
	var shade := 0.93 + float(_variation(x / 3, y / 3)) / 255.0 * 0.14
	if terrain == 3:
		return Color("#4b8baa").darkened(0.08 if elevation < 0 else 0.0).lightened((shade-0.93)*0.5)
	if terrain == 0:
		base = base.lerp(Color("#90ac56"), 0.45)
	elif terrain == 1:
		base = base.lerp(Color("#386649"), 0.48)
	elif terrain == 2:
		base = base.lerp(Color("#858179"), 0.48)
	var normalized := clampf(float(elevation) / 62.0, 0.0, 1.0)
	return Color(base.r * shade, base.g * shade, base.b * shade).lightened(normalized * 0.055)

func rebuild(points: PackedVector3Array, codes: PackedInt32Array, pitch: Vector2) -> void:
	_tree_marks.clear()
	_rock_marks.clear()
	if points.size() != codes.size():
		_trees.instance_count = 0
		_rocks.instance_count = 0
		return
	for i in points.size():
		var p := points[i]
		var variety := _variation(roundi(p.x), roundi(p.z))
		if codes[i] == 1 and variety < 192:
			_tree_marks.append(p)
		elif codes[i] == 2 and variety < 128:
			_rock_marks.append(p)
	var spacing := minf(pitch.x, pitch.y)
	_place(_trees, _tree_marks, TREE_LIMIT, clampf(spacing * 0.45, 0.6, 4.0), true)
	_place(_rocks, _rock_marks, ROCK_LIMIT, clampf(spacing * 0.25, 0.4, 2.2), false)

func _place(batch: MultiMesh, marks: PackedVector3Array, limit: int, scale: float, tree: bool) -> void:
	var count := mini(marks.size(), limit)
	batch.instance_count = count
	if count == 0:
		return
	for i in count:
		# Evenly downsample the full candidate set rather than truncating the
		# eastern/southern part when the budget is reached.
		var p := marks[floori(float(i) * marks.size() / count)]
		var v := float(_variation(roundi(p.x), roundi(p.z))) / 255.0
		var s := scale * lerpf(0.7, 1.25, v)
		var size := Vector3(s*0.8, s, s*0.8) if tree else Vector3(s, s*0.65, s)
		var rot := Basis(Vector3.UP, v * TAU).scaled(size)
		var offset := p + Vector3(0, size.y * (0.5 if tree else 0.32), 0)
		batch.set_instance_transform(i, Transform3D(rot, offset))
		var tint := Color("#315b36").lerp(Color("#6a8250"), v) if tree else Color("#6b6d66").lerp(Color("#a6aaa1"), v)
		batch.set_instance_color(i, tint)

func set_detail(region: Rect2i) -> void:
	var active := region.has_area()
	_material.set_shader_parameter("mask_detail", active)
	if active:
		var lo := Vector2(region.position) - Vector2.ONE * 0.5
		var hi := Vector2(region.end) - Vector2.ONE * 0.5
		_material.set_shader_parameter("detail_bounds", Vector4(lo.x, lo.y, hi.x, hi.y))

func tree_count() -> int:
	return _trees.instance_count

func rock_count() -> int:
	return _rocks.instance_count

func signature() -> Array:
	var out: Array = []
	for batch in [_trees,_rocks]:
		for i in batch.instance_count:
			out.append(batch.get_instance_transform(i))
			out.append(batch.get_instance_color(i))
	return out
