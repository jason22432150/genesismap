extends RefCounted
## Original, texture-free low-poly props for the existing world entities.
## Every model has a single opaque surface and rests on Y=0. Buildings
## author real vertical units; object_layer fits X/Z to the native footprint.
const LIVING_KINDS := ["tree", "sapling", "stump", "fruit", "fruit_bare", "wildlife"]
const KINDS := [
	"camp", "settlement", "warehouse", "workshop", "residence", "food", "wood", "stone",
	"tree", "sapling", "stump", "fruit", "fruit_bare", "wildlife",
]
const TIMBER := Color("#79513b")
const LIGHT_WOOD := Color("#be8d55")
const IRON := Color("#53646d")
const WINDOW := Color("#244f66")
const COTTAGE_WALL := Color("#e9c79d")
const COTTAGE_ROOF := Color("#487865")
const COTTAGE_EAVE := Color("#304b3e")
const DOOR_HEIGHT := {"settlement": 1.58, "residence": 1.56, "warehouse": 1.61, "workshop": 1.59}
const ROOF_HEIGHT := {"settlement": 2.42, "residence": 2.26, "warehouse": 2.22, "workshop": 2.38}
static var _cache: Dictionary = {}
static var _coarse_cache: Dictionary = {}
static var _material: StandardMaterial3D

class Surface:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()

	func triangle(a: Vector3, b: Vector3, c: Vector3, dye: Color, outward: Vector3) -> void:
		var normal := (b - a).cross(c - a)
		if normal.length_squared() <= 0.0000000001:
			return
		normal = normal.normalized()
		# Godot's front faces are clockwise facing their outward normal.
		if normal.dot(outward) > 0.0:
			vertices.append(a)
			vertices.append(c)
			vertices.append(b)
		else:
			vertices.append(a)
			vertices.append(b)
			vertices.append(c)
			normal = -normal
		for i in 3:
			normals.append(normal)
			colors.append(dye)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, dye: Color, outward: Vector3) -> void:
		triangle(a, b, c, dye, outward)
		triangle(a, c, d, dye, outward)

	func box(lo: Vector3, hi: Vector3, dye: Color) -> void:
		var a := lo
		var b := Vector3(hi.x, lo.y, lo.z)
		var c := Vector3(hi.x, lo.y, hi.z)
		var d := Vector3(lo.x, lo.y, hi.z)
		var e := Vector3(lo.x, hi.y, lo.z)
		var f := Vector3(hi.x, hi.y, lo.z)
		var g := hi
		var h := Vector3(lo.x, hi.y, hi.z)
		quad(a, b, c, d, dye.darkened(0.30), Vector3.DOWN)
		quad(e, f, g, h, dye.lightened(0.10), Vector3.UP)
		quad(d, c, g, h, dye, Vector3.BACK)
		quad(a, b, f, e, dye.darkened(0.14), Vector3.FORWARD)
		quad(b, c, g, f, dye.darkened(0.08), Vector3.RIGHT)
		quad(a, d, h, e, dye.darkened(0.14), Vector3.LEFT)

	func disk(center: Vector3, direction: Vector3, radius: float, sides: int, dye: Color) -> void:
		var axis := direction.normalized()
		var u := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()
		var v := u.cross(axis).normalized()
		for i in sides:
			var t := TAU * i / sides
			var t2 := TAU * (i + 1) / sides
			var a := center + radius * (cos(t) * u + sin(t) * v)
			var b := center + radius * (cos(t2) * u + sin(t2) * v)
			triangle(center, a, b, dye, axis)

	func cylinder(from: Vector3, to: Vector3, r0: float, r1: float, sides: int, dye: Color) -> void:
		var axis := (to - from).normalized()
		var u := axis.cross(Vector3.UP if absf(axis.y) < 0.9 else Vector3.RIGHT).normalized()
		var v := u.cross(axis).normalized()
		for i in sides:
			var t := TAU * i / sides
			var t2 := TAU * (i + 1) / sides
			var a := cos(t) * u + sin(t) * v
			var b := cos(t2) * u + sin(t2) * v
			var tint := dye.lightened(0.08) if i % 3 == 1 else dye.darkened(0.06 * (i % 3))
			quad(from + a * r0, from + b * r0, to + b * r1, to + a * r1, tint, a + b)
		disk(from, -axis, r0, sides, dye.darkened(0.2))
		disk(to, axis, r1, sides, dye.lightened(0.12))

	func finish(material: Material) -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(0, material)
		return result

static func model_material() -> StandardMaterial3D:
	if _material == null:
		_material = StandardMaterial3D.new()
		_material.vertex_color_use_as_albedo = true
		_material.vertex_color_is_srgb = true
		_material.roughness = 0.87
		_material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _material

static func mesh_for(kind: String) -> ArrayMesh:
	if kind not in KINDS:
		return null
	if _cache.has(kind):
		return _cache[kind]
	var g := Surface.new()
	match kind:
		"camp":
			_camp(g)
		"settlement", "warehouse", "workshop", "residence":
			_architecture(g, kind, false)
		"food":
			_food(g)
		"wood":
			_wood(g)
		"stone":
			_stone(g)
		"tree":
			_tree(g)
		"sapling":
			_sapling(g, false)
		"stump":
			_stump(g, false)
		"fruit":
			_bush(g, true)
		"fruit_bare":
			_bush(g, false)
		"wildlife":
			_hare(g, false)
	var result := g.finish(model_material())
	_cache[kind] = result
	return result

## Tall facades and real door highlights are geometric, not a uniform
## vertical stretch of the previous miniature proportions. Share the major
## silhouette between both LODs and add decoration only at close range.
static func _architecture(g: Surface, kind: String, coarse: bool) -> void:
	var door := float(DOOR_HEIGHT[kind])
	var roof := float(ROOF_HEIGHT[kind])
	match kind:
		"residence":
			_cottage(g, coarse, door, roof)
		"warehouse":
			_storehouse(g, coarse, door, roof)
		"workshop":
			_workshop(g, coarse, door, roof)
		_:
			_settlement(g, coarse, door, roof)


static func _cottage(g: Surface, coarse: bool, door: float, roof: float) -> void:
	var front := 0.262
	var porch := Color("#c5a881")
	g.box(Vector3(-0.344, 0, -0.300), Vector3(0.344, 1.647, front), COTTAGE_WALL)
	_coarse_gable(g, Vector2(0.397, 0.319), 1.62, roof, COTTAGE_ROOF, COTTAGE_EAVE)
	g.quad(Vector3(-0.363, 1.55, front), Vector3(0.363, 1.55, front),
		Vector3(0.363, 1.47, 0.429), Vector3(-0.363, 1.47, 0.429), COTTAGE_ROOF, Vector3.UP)
	g.box(Vector3(-0.369, 0, 0.257), Vector3(0.369, 0.052, 0.431), porch)
	_front(g, -0.290, front + 0.006, Vector2(0.313, door), TIMBER, 0.027)
	_front(g, 0.082, front + 0.008, Vector2(0.227, 0.44), Color("#eacc94"), 0.79)
	for x: float in [-0.332, 0.332]:
		if coarse:
			_front(g, x - 0.020, 0.405, Vector2(0.043, 1.46), TIMBER, 0.047)
		else:
			g.box(Vector3(x - 0.021, 0.045, 0.382), Vector3(x + 0.021, 1.481, 0.414), TIMBER)
	if coarse:
		return
	g.box(Vector3(-0.305, 0.038, front + 0.005), Vector3(0.039, 1.598, front + 0.025), TIMBER)
	g.box(Vector3(-0.277, 0.047, front + 0.025), Vector3(0.013, 1.531, front + 0.036), Color("#98694b"))
	g.box(Vector3(-0.047, 0.700, front + 0.035), Vector3(-0.019, 0.783, front + 0.055), Color("#f2cb83"))
	_facade_window(g, 0.196, 0.76, front + 0.004, 0.189, 0.46, Color("#ab805d"), Color("#fed18e"))
	g.box(Vector3(-0.349, 0, -0.302), Vector3(0.350, 0.132, front + 0.012), Color("#81776b"))
	g.box(Vector3(-0.259, 0, 0.397), Vector3(0.052, 0.032, 0.451), porch.lightened(0.10))
	_front(g, -0.045, 0.321, Vector2(0.090, 0.24), Color("#c4d3aa"), 1.77)
	_roof_ribs(g, 0.394, 0.31, 1.623, roof + 0.009, COTTAGE_EAVE)


static func _settlement(g: Surface, coarse: bool, door: float, roof: float) -> void:
	var front := 0.303
	var wall := Color("#efd6ad")
	var brick := Color("#ad6448")
	var trim := Color("#8c4638")
	g.box(Vector3(-0.362, 0, -0.311), Vector3(0.362, 1.73, front), wall)
	_coarse_gable(g, Vector2(0.423, 0.347), 1.69, roof, brick, trim)
	g.box(Vector3(0.197, 1.82, -0.171), Vector3(0.313, 2.28, -0.034), Color("#885f55"))
	_front(g, -0.160, front + 0.007, Vector2(0.320, door), TIMBER, 0.045)
	for x: float in [-0.271, 0.271]:
		_front(g, x - 0.058, front + 0.007, Vector2(0.116, 0.38), WINDOW, 0.975)
	if coarse:
		return
	for x: float in [-0.337, 0.337]:
		g.box(Vector3(x - 0.028, 0.09, front - 0.01), Vector3(x + 0.028, 1.686, front + 0.035), TIMBER)
		g.box(Vector3(x - 0.028, 0.09, -0.337), Vector3(x + 0.028, 1.686, -0.303), TIMBER)
	g.box(Vector3(-0.378, 0, -0.339), Vector3(0.379, 0.176, front + 0.012), Color("#888476"))
	g.box(Vector3(-0.189, 0, 0.311), Vector3(0.188, 0.079, 0.423), Color("#a49882"))
	g.box(Vector3(-0.159, 0.074, front + 0.01), Vector3(0.157, 1.60, front + 0.03), TIMBER)
	g.box(Vector3(-0.130, 0.084, front + 0.03), Vector3(0.129, 1.535, front + 0.043), Color("#966748"))
	for x: float in [-0.271, 0.271]:
		_facade_window(g, x, 0.950, front + 0.005, 0.118, 0.43, Color("#a47f55"), WINDOW)
	g.box(Vector3(0.186, 2.262, -0.188), Vector3(0.325, 2.302, -0.016), Color("#5e4c46"))
	_roof_ribs(g, 0.419, 0.338, 1.696, roof + 0.007, trim)


static func _storehouse(g: Surface, coarse: bool, door: float, roof: float) -> void:
	var front := 0.285
	var wall := Color("#bba68e")
	var beam := Color("#644d40")
	var roof_color := Color("#547187")
	g.box(Vector3(-0.394, 0, -0.281), Vector3(0.394, 1.753, front), wall)
	_coarse_gable(g, Vector2(0.442, 0.335), 1.719, roof, roof_color, Color("#394f61"))
	_front(g, -0.307, front + 0.006, Vector2(0.615, door), beam, 0.04)
	_front(g, -0.281, front + 0.012, Vector2(0.268, door - 0.075), Color("#70857e"), 0.075)
	_front(g, 0.013, front + 0.012, Vector2(0.269, door - 0.075), Color("#70857e"), 0.075)
	g.box(Vector3(-0.317, 0, 0.279), Vector3(0.318, 0.057, 0.384), LIGHT_WOOD)
	if coarse:
		return
	for x: float in [-0.359, 0.359]:
		g.box(Vector3(x - 0.024, 0.00, front - 0.015), Vector3(x + 0.024, 1.736, front + 0.026), beam)
	for side: float in [-1.0, 1.0]:
		var from := Vector3(side * 0.037, 0.275, front + 0.026)
		var to := Vector3(side * 0.272, 1.381, front + 0.029)
		g.cylinder(from, to, 0.015, 0.014, 4, beam)
		for y: float in [0.187, 1.415]:
			var l := minf(side * 0.028, side * 0.279)
			_front(g, l, front + 0.021, Vector2(0.253, 0.066), Color("#53675f"), y)
	g.box(Vector3(-0.065, 0.778, front + 0.028), Vector3(0.065, 0.848, front + 0.050), Color("#c3ab79"))
	_front(g, -0.075, 0.337, Vector2(0.15, 0.196), Color("#749da5"), 1.82)
	_roof_ribs(g, 0.437, 0.329, 1.729, roof + 0.012, Color("#3f5867"))


static func _workshop(g: Surface, coarse: bool, door: float, roof: float) -> void:
	var copper := Color("#c99149")
	var stone := Color("#9d9687")
	var dark := Color("#594639")
	var opening := 0.185
	if coarse:
		g.box(Vector3(-0.364, 0, -0.323), Vector3(0.357, 0.057, 0.403), Color("#847765"))
		_front(g, -0.362, -0.261, Vector2(0.583, 1.64), dark, 0.05)
		g.quad(Vector3(-0.363, 0.045, -0.319), Vector3(-0.363, 0.045, 0.272),
			Vector3(-0.363, door, 0.272), Vector3(-0.363, door, -0.319), TIMBER, Vector3.LEFT)
		for x: float in [-0.307, 0.184]:
			_front(g, x - 0.025, 0.305, Vector2(0.051, door + 0.017), TIMBER, 0.05)
		g.quad(Vector3(-0.410, 2.043, -0.367), Vector3(-0.410, 2.043, 0.348),
			Vector3(0.294, 1.703, 0.348), Vector3(0.294, 1.703, -0.367), copper, Vector3.UP)
		_front(g, -0.397, 0.350, Vector2(0.680, 0.11), copper.darkened(0.36), door)
		g.box(Vector3(0.177, 0, -0.231), Vector3(0.410, roof - 0.038, 0.003), stone)
		g.box(Vector3(0.155, roof - 0.066, -0.254), Vector3(0.431, roof, 0.022), Color("#73685e"))
		return
	g.box(Vector3(-0.364, 0, -0.323), Vector3(0.357, 0.057, 0.403), Color("#847765"))
	g.box(Vector3(-0.363, 0.05, -0.319), Vector3(0.272, 1.64, -0.253), dark)
	g.box(Vector3(-0.363, 0.05, -0.317), Vector3(-0.283, door, 0.271), TIMBER)
	g.box(Vector3(opening, 0.055, -0.323), Vector3(0.260, door, 0.271), stone)
	for x: float in [-0.308, 0.185]:
		g.box(Vector3(x - 0.025, 0.051, 0.259), Vector3(x + 0.025, door + 0.078, 0.306), TIMBER)
	g.quad(Vector3(-0.410, 2.043, -0.367), Vector3(-0.410, 2.043, 0.348),
		Vector3(0.294, 1.703, 0.348), Vector3(0.294, 1.703, -0.367), copper, Vector3.UP)
	_front(g, -0.397, 0.350, Vector2(0.680, 0.11), copper.darkened(0.36), door)
	# Rectangular masonry chimney is inexpensive in both LODs.
	g.box(Vector3(0.177, 0.0, -0.231), Vector3(0.410, roof - 0.038, 0.003), stone)
	g.box(Vector3(0.155, roof - 0.066, -0.254), Vector3(0.431, roof, 0.022), Color("#73685e"))
	for z: float in [-0.291, -0.101, 0.089, 0.282]:
		g.cylinder(Vector3(-0.410, 2.049, z), Vector3(0.292, 1.709, z), 0.009, 0.009, 4, copper.darkened(0.29))
	for y: float in [0.36, 0.68, 1.0, 1.32, 1.64, 1.96, 2.22]:
		_front(g, 0.178, 0.004, Vector2(0.230, 0.017), Color("#7e7165"), y)
	for x: float in [-0.255, 0.117]:
		g.box(Vector3(x - 0.024, 0.057, 0.167), Vector3(x + 0.023, 0.57, 0.224), dark)
	g.box(Vector3(-0.285, 0.561, -0.064), Vector3(0.156, 0.655, 0.283), LIGHT_WOOD)
	g.box(Vector3(-0.133, 0.652, 0.037), Vector3(-0.057, 0.760, 0.150), IRON)
	g.box(Vector3(-0.171, 0.741, 0.021), Vector3(-0.013, 0.815, 0.166), IRON.lightened(0.22))


static func _roof_ribs(g: Surface, x: float, z: float, eave: float, peak: float, tint: Color) -> void:
	for fraction: float in [-0.72, -0.24, 0.24, 0.72]:
		var at := z * fraction
		g.cylinder(Vector3(-x, eave, at), Vector3(0, peak, at), 0.008, 0.008, 4, tint.lightened(0.09))
		g.cylinder(Vector3(0, peak, at), Vector3(x, eave, at), 0.008, 0.008, 4, tint)


static func _facade_window(g: Surface, x: float, y: float, front: float, w: float, h: float, frame: Color, glass: Color) -> void:
	g.box(Vector3(x - w * 0.5 - 0.014, y - 0.027, front), Vector3(x + w * 0.5 + 0.014, y + h + 0.027, front + 0.021), frame)
	_front(g, x - w * 0.5, front + 0.024, Vector2(w, h), glass, y)
	_front(g, x - 0.009, front + 0.028, Vector2(0.018, h), frame, y)
	_front(g, x - w * 0.5, front + 0.028, Vector2(w, 0.042), frame, y + h * 0.5)


static func _window(g: Surface, x: float, y: float, front: float, w: float, h: float, frame: Color) -> void:
	g.box(Vector3(x - w * 0.5 - 0.018, y - 0.018, front), Vector3(x + w * 0.5 + 0.018, y + h + 0.018, front + 0.014), frame)
	g.box(Vector3(x - w * 0.5, y, front + 0.014), Vector3(x + w * 0.5, y + h, front + 0.019), WINDOW)
	g.box(Vector3(x - 0.007, y, front + 0.019), Vector3(x + 0.007, y + h, front + 0.023), frame)
	g.box(Vector3(x - w * 0.5, y + h * 0.48, front + 0.019), Vector3(x + w * 0.5, y + h * 0.55, front + 0.023), frame)

static func _camp(g: Surface) -> void:
	var canvas := Color("#87bdaf")
	var outline := Color("#347e72")
	var floor := Color("#614433")
	g.box(Vector3(-0.34, 0, -0.31), Vector3(0.34, 0.036, 0.32), floor)
	var left_a := Vector3(-0.33, 0.035, -0.30)
	var left_b := Vector3(-0.33, 0.035, 0.31)
	var right_a := Vector3(0.33, 0.035, -0.30)
	var right_b := Vector3(0.33, 0.035, 0.31)
	var tip_a := Vector3(0.025, 0.54, -0.30)
	var tip_b := Vector3(0.025, 0.54, 0.31)
	g.quad(left_a, left_b, tip_b, tip_a, canvas, Vector3(-1, 1, 0))
	g.quad(tip_a, tip_b, right_b, right_a, canvas.lightened(0.2), Vector3(1, 1, 0))
	g.triangle(left_a, right_a, tip_a, outline, Vector3.FORWARD)
	g.triangle(left_b, right_b, tip_b, Color("#c6dfca"), Vector3.BACK)
	g.triangle(Vector3(-0.12, 0.038, 0.313), Vector3(0.16, 0.038, 0.313),
		Vector3(0.025, 0.37, 0.313), Color("#264f4a"), Vector3.BACK)
	g.cylinder(left_b + Vector3(0, 0, 0.008), tip_b + Vector3(0, 0, 0.008), 0.021, 0.016, 5, outline)
	g.cylinder(tip_b + Vector3(0, 0, 0.008), right_b + Vector3(0, 0, 0.008), 0.016, 0.020, 5, outline)
	g.cylinder(tip_a, tip_b, 0.018, 0.018, 5, Color("#e3e6c8"))
	for x: float in [-0.39, 0.39]:
		g.cylinder(Vector3(x, 0.005, 0.32), Vector3(x * 0.96, 0.10, 0.32), 0.025, 0.015, 5, LIGHT_WOOD)
		g.cylinder(Vector3(x, 0.08, 0.32), Vector3(x * 0.72, 0.15, 0.31), 0.008, 0.008, 4, Color("#d6c39e"))

static func _food(g: Surface) -> void:
	var crate := Color("#a97742")
	g.box(Vector3(-0.316, 0, -0.265), Vector3(0.316, 0.043, 0.265), crate.darkened(0.21))
	for y: float in [0.041, 0.116]:
		g.box(Vector3(-0.315, y, 0.228), Vector3(0.315, y + 0.060, 0.271), crate)
		g.box(Vector3(-0.315, y, -0.271), Vector3(0.315, y + 0.060, -0.228), crate.darkened(0.1))
		g.box(Vector3(0.276, y, -0.229), Vector3(0.315, y + 0.060, 0.229), crate.darkened(0.06))
		g.box(Vector3(-0.315, y, -0.229), Vector3(-0.276, y + 0.060, 0.229), crate.darkened(0.12))
	for x: float in [-0.278, 0.278]:
		for z: float in [-0.235, 0.235]:
			g.box(Vector3(x - 0.028, 0, z - 0.027), Vector3(x + 0.028, 0.189, z + 0.027), Color("#d2a56b"))
	_fruit(g, Vector3(-0.156, 0.055, -0.108), Vector3(0.120, 0.207, 0.113), Color("#e78936"))
	_fruit(g, Vector3(0.103, 0.061, -0.112), Vector3(0.125, 0.238, 0.111), Color("#d2603c"))
	_fruit(g, Vector3(-0.091, 0.068, 0.110), Vector3(0.114, 0.255, 0.112), Color("#edac48"))
	_fruit(g, Vector3(0.154, 0.055, 0.092), Vector3(0.100, 0.210, 0.103), Color("#8dbb48"))

static func _fruit(g: Surface, ground: Vector3, dims: Vector3, dye: Color) -> void:
	const SIDES := 8
	for i in SIDES:
		var t0 := TAU * i / SIDES
		var t1 := TAU * (i + 1) / SIDES
		var edge0 := Vector3(cos(t0) * dims.x, 0, sin(t0) * dims.z)
		var edge1 := Vector3(cos(t1) * dims.x, 0, sin(t1) * dims.z)
		var low := ground + Vector3.UP * dims.y * 0.18
		var middle := ground + Vector3.UP * dims.y * 0.47
		var top := ground + Vector3.UP * dims.y * 0.78
		var tint := dye.lightened(0.08) if i % 2 == 0 else dye.darkened(0.10)
		g.quad(low + edge0 * 0.57, low + edge1 * 0.57, middle + edge1, middle + edge0, tint.darkened(0.11), edge0 + edge1)
		g.quad(middle + edge0, middle + edge1, top + edge1 * 0.87, top + edge0 * 0.87, tint, edge0 + edge1)
		g.triangle(top + edge0 * 0.87, top + edge1 * 0.87, ground + Vector3.UP * dims.y, tint.lightened(0.12), Vector3.UP)
	var stem_bottom := ground + Vector3.UP * (dims.y - 0.005)
	g.cylinder(stem_bottom, stem_bottom + Vector3(0.019, 0.050, 0.013), 0.019, 0.013, 5, Color("#567d3c"))

static func _wood(g: Surface) -> void:
	_log(g, Vector3(-0.135, 0.106, -0.268), Vector3(-0.112, 0.106, 0.304), 0.106, Color("#855439"))
	_log(g, Vector3(0.116, 0.111, -0.285), Vector3(0.151, 0.111, 0.299), 0.111, Color("#956447"))
	_log(g, Vector3(-0.034, 0.289, -0.223), Vector3(0.030, 0.289, 0.316), 0.101, Color("#a2724c"))

static func _log(g: Surface, from: Vector3, to: Vector3, radius: float, bark: Color) -> void:
	g.cylinder(from, to, radius * 0.94, radius, 8, bark)
	var direction := (to - from).normalized()
	for center: Vector3 in [from, to]:
		var axis := -direction if center == from else direction
		g.disk(center + axis * 0.002, axis, radius * 0.92, 8, Color("#d8a477"))
		g.disk(center + axis * 0.004, axis, radius * 0.68, 8, Color("#9e6a4b"))
		g.disk(center + axis * 0.006, axis, radius * 0.56, 8, Color("#edbb80"))
		g.disk(center + axis * 0.008, axis, radius * 0.28, 7, Color("#ba845c"))
		g.disk(center + axis * 0.010, axis, radius * 0.19, 6, Color("#cd996a"))

static func _stone(g: Surface) -> void:
	_rock(g, Vector3(-0.107, 0, -0.061), Vector2(0.219, 0.240), 0.435, 0.35, Color("#768995"))
	_rock(g, Vector3(0.194, 0, 0.104), Vector2(0.175, 0.176), 0.269, 1.20, Color("#97a6a8"))
	_rock(g, Vector3(-0.075, 0, 0.225), Vector2(0.148, 0.129), 0.168, -0.60, Color("#a9aca6"))

static func _rock(g: Surface, center: Vector3, half: Vector2, height: float, seed: float, dye: Color) -> void:
	const SIDES := 7
	var base := PackedVector3Array()
	var seam := PackedVector3Array()
	var top := PackedVector3Array()
	for i in SIDES:
		var angle := TAU * i / SIDES + seed
		var vary := 0.85 + 0.14 * cos(i * 3.74 + seed)
		var p := Vector3(cos(angle) * vary * half.x, 0, sin(angle) * vary * half.y)
		base.append(center + p * 0.88)
		seam.append(center + p + Vector3.UP * height * (0.44 + 0.08 * sin(i * 1.61)))
		top.append(center + p * (0.48 + 0.12 * sin(i * 1.93)) + Vector3(half.x * 0.14, height * (0.84 + 0.12 * cos(i * 2.26)), half.y * -0.11))
	for i in SIDES:
		var next := (i + 1) % SIDES
		var normal := seam[i] + seam[next] - center * 2.0
		var shade := dye.darkened(0.10 + 0.093 * (i % 3))
		g.quad(base[i], base[next], seam[next], seam[i], shade, normal)
		g.triangle(seam[i], seam[next], top[next], dye.lightened(0.06 * (i % 3)), normal)
		g.triangle(seam[i], top[next], top[i], dye.lightened(0.07 + 0.03 * (i % 2)), normal)
		g.triangle(top[i], top[next], center + Vector3(half.x * 0.14, height, -half.y * 0.11),
			dye.lightened(0.11 + 0.035 * (i % 4)), Vector3.UP)

## When the camera is far, preserve silhouettes rather than replacing objects
## with arbitrary icons. Each cached coarse model uses at most 60 triangles.
static func coarse_mesh_for(kind: String) -> ArrayMesh:
	if kind not in KINDS:
		return null
	if _coarse_cache.has(kind):
		return _coarse_cache[kind]
	var g := Surface.new()
	match kind:
		"camp":
			g.box(Vector3(-0.34, 0, -0.31), Vector3(0.34, 0.036, 0.32), Color("#614433"))
			_coarse_gable(g, Vector2(0.33, 0.31), 0.035, 0.54, Color("#87bdaf"), Color("#c6dfca"))
			g.triangle(Vector3(-0.12, 0.038, 0.313), Vector3(0.16, 0.038, 0.313),
				Vector3(0.025, 0.37, 0.313), Color("#264f4a"), Vector3.BACK)
		"settlement", "warehouse", "workshop", "residence":
			_architecture(g, kind, true)
		"food":
			g.box(Vector3(-0.315, 0, -0.27), Vector3(0.315, 0.155, 0.27), Color("#ae7f4f"))
			_front(g, -0.297, 0.272, Vector2(0.594, 0.025), Color("#d2a56b"), 0.109)
			_front(g, -0.297, 0.272, Vector2(0.594, 0.025), Color("#7d542d"), 0.047)
			_oct(g, Vector3(-0.152, 0.128, -0.075), Vector3(0.138, 0.181, 0.13), Color("#d9853e"))
			_oct(g, Vector3(0.108, 0.128, -0.091), Vector3(0.14, 0.202, 0.13), Color("#d2603c"))
			_oct(g, Vector3(0.011, 0.143, 0.117), Vector3(0.16, 0.19, 0.106), Color("#edac48"))
		"wood":
			_coarse_log(g, Vector3(-0.135, 0.106, -0.268), Vector3(-0.112, 0.106, 0.304), 0.106, Color("#855439"))
			_coarse_log(g, Vector3(0.116, 0.111, -0.285), Vector3(0.151, 0.111, 0.299), 0.111, Color("#956447"))
			_coarse_log(g, Vector3(-0.034, 0.289, -0.223), Vector3(0.03, 0.289, 0.316), 0.101, Color("#a2724c"))
		"stone":
			_oct(g, Vector3(-0.107, 0, -0.061), Vector3(0.219, 0.435, 0.240), Color("#768995"))
			_oct(g, Vector3(0.194, 0, 0.104), Vector3(0.175, 0.269, 0.176), Color("#97a6a8"))
			_oct(g, Vector3(-0.075, 0, 0.225), Vector3(0.148, 0.168, 0.129), Color("#a9aca6"))
		"tree":
			g.cylinder(Vector3.ZERO, Vector3(0, 0.98, 0), 0.108, 0.051, 4, Color("#795339"))
			_oct(g, Vector3(0, 0.67, -0.048), Vector3(0.317, 0.82, 0.306), Color("#458754"))
			_oct(g, Vector3(-0.138, 0.66, 0.102), Vector3(0.235, 0.69, 0.246), Color("#5c9d50"))
			_oct(g, Vector3(0.158, 0.64, 0.075), Vector3(0.232, 0.62, 0.233), Color("#6e9e52"))
		"sapling":
			_sapling(g, true)
		"stump":
			_stump(g, true)
		"fruit":
			_coarse_bush(g, true)
		"fruit_bare":
			_coarse_bush(g, false)
		"wildlife":
			_hare(g, true)
	var result := g.finish(model_material())
	_coarse_cache[kind] = result
	return result

static func _front(g: Surface, left: float, z: float, dimensions: Vector2, tint: Color, y := 0.0) -> void:
	g.quad(Vector3(left, y, z), Vector3(left + dimensions.x, y, z),
		Vector3(left + dimensions.x, y + dimensions.y, z), Vector3(left, y + dimensions.y, z), tint, Vector3.BACK)

static func _coarse_gable(g: Surface, half: Vector2, y: float, ridge: float, dye: Color, trim: Color) -> void:
	var a := Vector3(-half.x, y, -half.y)
	var b := Vector3(-half.x, y, half.y)
	var c := Vector3(half.x, y, half.y)
	var d := Vector3(half.x, y, -half.y)
	var p := Vector3(0, ridge, -half.y)
	var q := Vector3(0, ridge, half.y)
	g.quad(a, b, q, p, dye.darkened(0.10), Vector3(-1, 1, 0))
	g.quad(c, d, p, q, dye, Vector3(1, 1, 0))
	g.triangle(b, c, q, trim, Vector3.BACK)
	g.triangle(a, d, p, trim.darkened(0.12), Vector3.FORWARD)

static func _coarse_log(g: Surface, a: Vector3, b: Vector3, radius: float, tint: Color) -> void:
	g.cylinder(a, b, radius * 0.94, radius, 4, tint)
	var axis := (b - a).normalized()
	g.disk(b + axis * 0.003, axis, radius * 0.84, 4, Color("#e3b17a"))

static func _oct(g: Surface, base: Vector3, s: Vector3, tint: Color) -> void:
	var body := base + Vector3.UP * s.y * 0.38
	var p := PackedVector3Array([body + Vector3(-s.x, 0, -s.z * 0.17),
		body + Vector3(s.x * 0.15, 0, -s.z), body + Vector3(s.x, 0, s.z * 0.18),
		body + Vector3(-s.x * 0.19, 0, s.z)])
	var tip := base + Vector3(s.x * 0.16, s.y, -s.z * 0.10)
	for i in 4:
		var j := (i + 1) % 4
		var outward := p[i] + p[j] - body * 2.0
		g.triangle(base, p[i], p[j], tint.darkened(0.18 + i * 0.04), outward)
		g.triangle(p[i], p[j], tip, tint.lightened(0.055 * i), outward)


## Living scene symbols do not replace legacy authored food/wood deposits.
## In particular, the hare denotes the native wildlife source/site only;
## it has no animation or independent simulation state of its own.
static func _tree(g: Surface) -> void:
	var bark := Color("#73533a")
	g.cylinder(Vector3.ZERO, Vector3(0, 0.196, 0), 0.113, 0.097, 7, bark)
	g.cylinder(Vector3(0, 0.188, 0), Vector3(0.022, 1.06, -0.044), 0.097, 0.045, 7, bark)
	for i in range(3):
		var angle := TAU * i / 3.0 - 0.35
		var terminal := Vector3(cos(angle) * 0.206, 0.022, sin(angle) * 0.206)
		g.cylinder(Vector3(0, 0.092, 0), terminal, 0.066, 0.020, 4, bark.darkened(0.12))
	g.cylinder(Vector3(0.007, 0.59, -0.01), Vector3(-0.201, 0.95, 0.112), 0.053, 0.025, 5, bark)
	g.cylinder(Vector3(0.014, 0.66, -0.023), Vector3(0.217, 1.007, 0.065), 0.054, 0.020, 5, bark)
	_orb(g, Vector3(0.012, 1.143, -0.044), Vector3(0.302, 0.361, 0.319), Color("#478c57"), 8, 0.30)
	_orb(g, Vector3(-0.154, 1.043, 0.112), Vector3(0.237, 0.292, 0.236), Color("#5f9a50"), 7, 0.61)
	_orb(g, Vector3(0.174, 1.071, 0.076), Vector3(0.228, 0.269, 0.233), Color("#749d53"), 7, 0.18)
	_orb(g, Vector3(-0.017, 1.265, 0.105), Vector3(0.213, 0.239, 0.229), Color("#6da05a"), 7, 0.18)

static func _sapling(g: Surface, coarse: bool) -> void:
	var bark := Color("#876644")
	g.cylinder(Vector3.ZERO, Vector3(0, 0.50, 0), 0.044, 0.022, 4 if coarse else 6, bark)
	if coarse:
		_oct(g, Vector3(-0.093, 0.37, 0.056), Vector3(0.150, 0.26, 0.133), Color("#6ba451"))
		_oct(g, Vector3(0.069, 0.42, -0.043), Vector3(0.166, 0.30, 0.160), Color("#82af55"))
		return
	g.cylinder(Vector3(0.012, 0.25, -0.007), Vector3(-0.112, 0.484, 0.066), 0.024, 0.014, 4, bark)
	_orb(g, Vector3(-0.093, 0.479, 0.056), Vector3(0.150, 0.133, 0.133), Color("#6ba451"), 6, 0.34)
	_orb(g, Vector3(0.069, 0.575, -0.043), Vector3(0.166, 0.167, 0.160), Color("#82af55"), 7, 0.14)

static func _stump(g: Surface, coarse: bool) -> void:
	var bark := Color("#77543d")
	var base_sides := 5 if coarse else 8
	g.cylinder(Vector3.ZERO, Vector3(0, 0.245, 0), 0.193, 0.148, base_sides, bark)
	if not coarse:
		for i in range(4):
			var t := TAU * i / 4.0 + 0.34
			g.cylinder(Vector3(0, 0.086, 0), Vector3(cos(t) * 0.270, 0.022, sin(t) * 0.270),
				0.061, 0.020, 4, bark.darkened(0.14))
	var top := Vector3(0, 0.248, 0)
	g.disk(top, Vector3.UP, 0.143, base_sides, Color("#d5aa74"))
	g.disk(top + Vector3.UP * 0.004, Vector3.UP, 0.101, base_sides, Color("#a97851"))
	g.disk(top + Vector3.UP * 0.007, Vector3.UP, 0.078, base_sides, Color("#edbe81"))
	g.disk(top + Vector3.UP * 0.010, Vector3.UP, 0.043, base_sides, Color("#b88757"))

static func _bush(g: Surface, bearing: bool) -> void:
	var bark := Color("#886044")
	g.cylinder(Vector3.ZERO, Vector3(0, 0.116, 0), 0.064, 0.055, 5, bark)
	g.cylinder(Vector3(0, 0.093, 0), Vector3(-0.118, 0.302, 0.077), 0.050, 0.027, 5, bark)
	g.cylinder(Vector3(0, 0.099, 0.02), Vector3(0.139, 0.307, -0.062), 0.047, 0.025, 5, bark)
	g.cylinder(Vector3(0, 0.104, 0), Vector3(0.021, 0.344, 0.123), 0.045, 0.019, 5, bark)
	var central := Color("#447c51") if bearing else Color("#638457")
	var edge := Color("#618f49") if bearing else Color("#759254")
	var small := 1.0 if bearing else 0.69
	_orb(g, Vector3(-0.141, 0.297 * small, 0.095), Vector3(0.208, 0.219, 0.224) * small, central, 7, 0.25)
	_orb(g, Vector3(0.131, 0.319 * small, -0.094), Vector3(0.217, 0.229, 0.219) * small, edge, 7, 0.65)
	_orb(g, Vector3(0.089, 0.292 * small, 0.151), Vector3(0.219, 0.181, 0.196) * small, central.lightened(0.13), 7, 0.42)
	if not bearing:
		return
	var palette := [Color("#f67645"), Color("#cb4532"), Color("#f0a645")]
	var at := [
		Vector3(-0.26, 0.392, 0.191), Vector3(-0.12, 0.508, 0.116),
		Vector3(-0.108, 0.374, 0.298), Vector3(0.126, 0.526, -0.062),
		Vector3(0.289, 0.422, -0.057), Vector3(0.113, 0.448, 0.219),
		Vector3(0.248, 0.351, 0.240), Vector3(0.004, 0.347, 0.310),
	]
	for i in at.size():
		var center: Vector3 = at[i]
		_orb(g, center, Vector3(0.054, 0.059, 0.051), palette[i % palette.size()], 5, float(i) * 0.44)

static func _coarse_bush(g: Surface, bearing: bool) -> void:
	var bark := Color("#886044")
	g.cylinder(Vector3.ZERO, Vector3(0, 0.30, 0), 0.061, 0.032, 4, bark)
	var size := 1.0 if bearing else 0.73
	var green := Color("#508356") if bearing else Color("#78915d")
	_oct(g, Vector3(-0.114, 0.081, 0.067), Vector3(0.242, 0.434, 0.225) * size, green)
	_oct(g, Vector3(0.135, 0.089, 0.043), Vector3(0.221, 0.479, 0.264) * size, green.lightened(0.12))
	if not bearing:
		return
	_oct(g, Vector3(-0.182, 0.37, 0.124), Vector3(0.090, 0.152, 0.088), Color("#f37d4c"))
	_oct(g, Vector3(0.197, 0.455, 0.096), Vector3(0.082, 0.151, 0.081), Color("#f3aa52"))
	_oct(g, Vector3(0.081, 0.295, 0.229), Vector3(0.086, 0.141, 0.087), Color("#d4563a"))

static func _hare(g: Surface, coarse: bool) -> void:
	var coat := Color("#ba9563")
	var head := Color("#d4ae80")
	var pale := Color("#e8d6b5")
	if coarse:
		_oct(g, Vector3(0, 0, -0.096), Vector3(0.222, 0.386, 0.242), coat)
		_oct(g, Vector3(0, 0.24, 0.148), Vector3(0.136, 0.220, 0.141), head)
		_oct(g, Vector3(0, 0.154, -0.319), Vector3(0.073, 0.115, 0.086), pale)
	else:
		_orb(g, Vector3(0, 0.188, -0.096), Vector3(0.213, 0.188, 0.232), coat, 8, 0.37)
		_orb(g, Vector3(0, 0.356, 0.144), Vector3(0.14, 0.124, 0.128), head, 7, 0.59)
		_orb(g, Vector3(0, 0.219, -0.324), Vector3(0.077, 0.076, 0.092), pale, 6, 0.36)
		_orb(g, Vector3(0, 0.30, 0.242), Vector3(0.089, 0.061, 0.063), pale, 6, 0.32)
		for side: float in [-1.0, 1.0]:
			_orb(g, Vector3(side * 0.141, 0.070, -0.107), Vector3(0.101, 0.070, 0.155), coat.darkened(0.12), 6, 0.31)
			_orb(g, Vector3(side * 0.079, 0.05, 0.174), Vector3(0.052, 0.050, 0.081), pale.darkened(0.16), 5, 0.36)
			g.box(Vector3(side * 0.097 - 0.020, 0.369, 0.236), Vector3(side * 0.097 + 0.020, 0.400, 0.257), Color("#322b28"))
		g.triangle(Vector3(-0.023, 0.322, 0.304), Vector3(0.023, 0.322, 0.304), Vector3(0, 0.301, 0.308), Color("#784e4c"), Vector3.BACK)
	for side: float in [-1.0, 1.0]:
		_hare_ear(g, side, coarse, head)

static func _hare_ear(g: Surface, side: float, coarse: bool, tone: Color) -> void:
	var a := Vector3(side * 0.034, 0.413, 0.17)
	var b := Vector3(side * 0.105, 0.412, 0.167)
	var c := Vector3(side * 0.158, 0.775 - (0.052 if side < 0 else 0), 0.064)
	var back := Vector3(0, 0, -0.046)
	g.triangle(a, b, c, tone, Vector3.BACK)
	g.triangle(a + back, b + back, c + back, tone.darkened(0.20), Vector3.FORWARD)
	g.quad(a, b, b + back, a + back, tone.darkened(0.16), Vector3.DOWN)
	g.quad(a, c, c + back, a + back, tone.darkened(0.06), Vector3.LEFT * side)
	g.quad(b, c, c + back, b + back, tone.lightened(0.07), Vector3.RIGHT * side)
	var lift := Vector3.BACK * 0.003
	g.triangle(a.lerp(c, 0.18) + lift, b.lerp(c, 0.18) + lift, c.lerp(a, 0.12) + lift,
		Color("#d79a87") if coarse else Color("#edb49d"), Vector3.BACK)

static func _orb(g: Surface, center: Vector3, radius: Vector3, dye: Color, sides: int, turn: float) -> void:
	for i in sides:
		var a := TAU * i / sides + turn
		var b := TAU * (i + 1) / sides + turn
		var u := Vector3(cos(a) * radius.x, 0, sin(a) * radius.z)
		var v := Vector3(cos(b) * radius.x, 0, sin(b) * radius.z)
		var low_a := center + u * 0.78 - Vector3.UP * radius.y * 0.48
		var low_b := center + v * 0.78 - Vector3.UP * radius.y * 0.48
		var high_a := center + u + Vector3.UP * radius.y * 0.25
		var high_b := center + v + Vector3.UP * radius.y * 0.25
		var shade := dye.darkened(0.05 + 0.035 * (i % 3))
		g.triangle(center - Vector3.UP * radius.y, low_a, low_b, shade.darkened(0.18), Vector3.DOWN)
		g.quad(low_a, low_b, high_b, high_a, shade, u + v)
		g.triangle(high_a, high_b, center + Vector3.UP * radius.y, shade.lightened(0.13 + 0.04 * (i % 3)), Vector3.UP)
