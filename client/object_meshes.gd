extends RefCounted
## Original, texture-free low-poly props for the existing world entities.
## Every model uses one opaque, lit surface, rests on Y=0 and fits one grid tile.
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
		"settlement":
			_settlement(g)
		"warehouse":
			_warehouse(g)
		"workshop":
			_workshop(g)
		"residence":
			_residence(g, false)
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

static func _gable(g: Surface, half: Vector2, y: float, ridge: float, dye: Color, trim: Color) -> void:
	var lx := -half.x
	var rx := half.x
	var bz := -half.y
	var fz := half.y
	var left_back := Vector3(lx, y, bz)
	var left_front := Vector3(lx, y, fz)
	var right_back := Vector3(rx, y, bz)
	var right_front := Vector3(rx, y, fz)
	var peak_back := Vector3(0, ridge, bz)
	var peak_front := Vector3(0, ridge, fz)
	g.quad(left_back, left_front, peak_front, peak_back, dye.darkened(0.10), Vector3(-1, 1, 0))
	g.quad(peak_back, peak_front, right_front, right_back, dye, Vector3(1, 1, 0))
	g.triangle(left_front, right_front, peak_front, trim, Vector3.BACK)
	g.triangle(left_back, right_back, peak_back, trim.darkened(0.12), Vector3.FORWARD)
	for i in range(1, 5):
		var dz := lerpf(bz, fz, i / 5.0)
		g.cylinder(Vector3(lx, y + 0.004, dz), Vector3(0, ridge + 0.004, dz), 0.008, 0.008, 4, trim.darkened(0.17))
		g.cylinder(Vector3(rx, y + 0.004, dz), Vector3(0, ridge + 0.004, dz), 0.008, 0.008, 4, trim.darkened(0.11))

## A low green-gabled cottage with a porch and bright window, distinct from
## the orange civic settlement, tall chimney workshop and wide blue warehouse.
static func _residence(g: Surface, coarse: bool) -> void:
	var sill := 0.045
	var porch := Color("#bc9974")
	g.box(Vector3(-0.315, 0, -0.285), Vector3(0.315, 0.321, 0.258), COTTAGE_WALL)
	_coarse_gable(g, Vector2(0.368, 0.309), 0.314, 0.536, COTTAGE_ROOF, COTTAGE_EAVE)
	g.quad(Vector3(-0.332, 0.265, 0.257), Vector3(0.332, 0.265, 0.257),
		Vector3(0.332, 0.217, 0.427), Vector3(-0.332, 0.217, 0.427), COTTAGE_ROOF.darkened(0.09), Vector3.UP)
	g.box(Vector3(-0.323, 0, 0.255), Vector3(0.323, sill, 0.417), porch)
	_front(g, -0.259, 0.260, Vector2(0.155, 0.206), TIMBER, sill)
	_front(g, 0.019, 0.261, Vector2(0.168, 0.102), Color("#f2c47e"), 0.105)
	for x: float in [-0.291, 0.291]:
		if coarse:
			g.quad(Vector3(x - 0.026, sill, 0.394), Vector3(x + 0.026, sill, 0.394),
				Vector3(x + 0.026, 0.217, 0.395), Vector3(x - 0.026, 0.217, 0.395), TIMBER, Vector3.BACK)
		else:
			g.box(Vector3(x - 0.020, sill, 0.370), Vector3(x + 0.020, 0.218, 0.408), TIMBER)
	if coarse:
		return
	g.box(Vector3(-0.329, 0.040, -0.293), Vector3(0.328, 0.062, 0.263), Color("#87796b"))
	g.box(Vector3(-0.289, 0.004, 0.409), Vector3(-0.077, 0.023, 0.449), porch.lightened(0.16))
	g.box(Vector3(-0.243, sill + 0.004, 0.260), Vector3(-0.122, 0.236, 0.274), Color("#a57556"))
	g.box(Vector3(-0.145, 0.140, 0.273), Vector3(-0.127, 0.159, 0.285), Color("#edc681"))
	_window(g, 0.103, 0.103, 0.264, 0.145, 0.101, Color("#8c6550"))
	_front(g, 0.042, 0.289, Vector2(0.122, 0.085), Color("#e4b774"), 0.112)
	g.box(Vector3(0.015, 0.090, 0.280), Vector3(0.192, 0.105, 0.308), Color("#aa7552"))
	g.box(Vector3(-0.098, 0.288, 0.309), Vector3(0.097, 0.335, 0.324), COTTAGE_EAVE)
	_front(g, -0.043, 0.310, Vector2(0.086, 0.092), Color("#c5d6b4"), 0.365)
	for z: float in [-0.205, -0.057, 0.092, 0.239]:
		g.cylinder(Vector3(-0.361, 0.322, z), Vector3(0, 0.541, z), 0.009, 0.009, 4, COTTAGE_EAVE)
		g.cylinder(Vector3(0, 0.541, z), Vector3(0.361, 0.322, z), 0.009, 0.009, 4, COTTAGE_EAVE)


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

static func _settlement(g: Surface) -> void:
	var plaster := Color("#efd9a8")
	var brick := Color("#b6573b")
	g.box(Vector3(-0.33, 0, -0.30), Vector3(0.33, 0.063, 0.32), Color("#848473"))
	g.box(Vector3(-0.30, 0.063, -0.28), Vector3(0.30, 0.372, 0.28), plaster)
	for x: float in [-0.288, 0.288]:
		g.box(Vector3(x - 0.017, 0.057, -0.29), Vector3(x + 0.017, 0.38, 0.29), TIMBER)
	g.box(Vector3(-0.078, 0.062, 0.279), Vector3(0.078, 0.273, 0.302), TIMBER)
	g.box(Vector3(-0.056, 0.064, 0.302), Vector3(0.056, 0.248, 0.310), Color("#a36644"))
	g.box(Vector3(0.035, 0.145, 0.310), Vector3(0.053, 0.165, 0.322), Color("#f0c879"))
	g.box(Vector3(-0.11, 0.0, 0.291), Vector3(0.11, 0.05, 0.395), Color("#978b6b"))
	_window(g, -0.18, 0.187, 0.279, 0.093, 0.086, Color("#b5814c"))
	_window(g, 0.18, 0.187, 0.279, 0.093, 0.086, Color("#b5814c"))
	_gable(g, Vector2(0.367, 0.34), 0.361, 0.592, brick, Color("#9a4834"))
	g.box(Vector3(0.117, 0.44, -0.198), Vector3(0.213, 0.651, -0.100), Color("#a37767"))
	g.box(Vector3(0.103, 0.641, -0.212), Vector3(0.224, 0.677, -0.087), Color("#634d48"))

static func _warehouse(g: Surface) -> void:
	var wall := Color("#b39b77")
	var beam := Color("#654b3b")
	var roof := Color("#517184")
	g.box(Vector3(-0.407, 0, -0.321), Vector3(0.407, 0.055, 0.359), Color("#82796a"))
	g.box(Vector3(-0.385, 0.055, -0.294), Vector3(0.385, 0.382, 0.294), wall)
	for x: float in [-0.367, 0.367]:
		g.box(Vector3(x - 0.027, 0.055, 0.286), Vector3(x + 0.027, 0.388, 0.312), beam)
	g.box(Vector3(-0.30, 0.051, 0.291), Vector3(0.30, 0.322, 0.327), beam)
	for side: float in [-1.0, 1.0]:
		var center := side * 0.143
		g.box(Vector3(center - 0.137, 0.059, 0.326), Vector3(center + 0.137, 0.30, 0.337), Color("#627c79"))
		for y: float in [0.105, 0.245]:
			g.box(Vector3(center - 0.137, y, 0.334), Vector3(center + 0.137, y + 0.015, 0.344), Color("#31494c"))
		g.cylinder(Vector3(center - 0.126, 0.108, 0.341), Vector3(center + 0.125, 0.248, 0.341), 0.016, 0.016, 4, beam)
		g.box(Vector3(center - side * 0.103 - 0.011, 0.155, 0.341),
			Vector3(center - side * 0.103 + 0.011, 0.177, 0.352), Color("#c2ab74"))
	g.box(Vector3(-0.22, 0.005, 0.347), Vector3(0.22, 0.04, 0.418), LIGHT_WOOD)
	_gable(g, Vector2(0.431, 0.345), 0.37, 0.550, roof, Color("#3b5060"))
	_window(g, 0.0, 0.397, 0.348, 0.105, 0.068, Color("#7c9ca1"))

static func _workshop(g: Surface) -> void:
	var stone := Color("#978d80")
	var copper := Color("#cf9243")
	var dark := Color("#483c31")
	g.box(Vector3(-0.361, 0, -0.32), Vector3(0.38, 0.047, 0.369), Color("#807564"))
	g.box(Vector3(-0.336, 0.047, -0.31), Vector3(0.176, 0.431, -0.235), TIMBER)
	g.box(Vector3(-0.34, 0.047, -0.31), Vector3(-0.28, 0.435, 0.23), Color("#ae7a4c"))
	for x: float in [-0.33, 0.14]:
		var h := 0.49 if x < 0 else 0.40
		g.box(Vector3(x - 0.023, 0.047, 0.240), Vector3(x + 0.023, h, 0.288), TIMBER)
	g.quad(Vector3(-0.371, 0.509, -0.347), Vector3(-0.371, 0.509, 0.333),
		Vector3(0.196, 0.389, 0.333), Vector3(0.196, 0.389, -0.347), copper, Vector3.UP)
	for z: float in [-0.23, -0.03, 0.17, 0.32]:
		g.cylinder(Vector3(-0.37, 0.518, z), Vector3(0.198, 0.399, z), 0.010, 0.010, 4, copper.darkened(0.17))
	# Workbench sits within the large open front of the lean-to.
	for x: float in [-0.24, 0.045]:
		g.box(Vector3(x - 0.018, 0.047, 0.205), Vector3(x + 0.018, 0.19, 0.246), dark)
	g.box(Vector3(-0.272, 0.18, 0.063), Vector3(0.082, 0.219, 0.271), LIGHT_WOOD)
	g.box(Vector3(-0.172, 0.217, 0.148), Vector3(-0.093, 0.274, 0.216), IRON)
	g.box(Vector3(-0.202, 0.267, 0.139), Vector3(-0.051, 0.303, 0.222), Color("#738d92"))
	# Round masonry chimney silhouette on the opposite end from the open bay.
	g.cylinder(Vector3(0.261, 0.047, -0.128), Vector3(0.261, 0.341, -0.128), 0.138, 0.124, 8, stone)
	g.cylinder(Vector3(0.261, 0.33, -0.128), Vector3(0.261, 0.686, -0.128), 0.09, 0.076, 8, Color("#a78566"))
	for y: float in [0.402, 0.491, 0.581]:
		g.cylinder(Vector3(0.261, y, -0.128), Vector3(0.261, y + 0.022, -0.128), 0.089, 0.087, 8, stone.darkened(0.14))
	g.cylinder(Vector3(0.261, 0.670, -0.128), Vector3(0.261, 0.722, -0.128), 0.100, 0.093, 8, stone)
	g.disk(Vector3(0.261, 0.723, -0.128), Vector3.UP, 0.060, 8, dark)
	g.box(Vector3(0.204, 0.066, -0.007), Vector3(0.318, 0.183, 0.023), dark)
	g.box(Vector3(0.227, 0.078, 0.021), Vector3(0.297, 0.137, 0.035), Color("#f1aa56"))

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
		"settlement":
			g.box(Vector3(-0.30, 0, -0.28), Vector3(0.30, 0.372, 0.28), Color("#efd9a8"))
			_coarse_gable(g, Vector2(0.367, 0.34), 0.361, 0.592, Color("#b6573b"), Color("#9a4834"))
			_front(g, -0.07, 0.287, Vector2(0.14, 0.24), TIMBER)
			_front(g, -0.205, 0.287, Vector2(0.073, 0.09), WINDOW, 0.16)
			_front(g, 0.132, 0.287, Vector2(0.073, 0.09), WINDOW, 0.16)
			g.box(Vector3(0.117, 0.44, -0.198), Vector3(0.223, 0.677, -0.087), Color("#a37767"))
		"warehouse":
			g.box(Vector3(-0.385, 0, -0.294), Vector3(0.385, 0.382, 0.294), Color("#b39b77"))
			_coarse_gable(g, Vector2(0.431, 0.345), 0.37, 0.550, Color("#517184"), Color("#3b5060"))
			_front(g, -0.309, 0.301, Vector2(0.618, 0.31), TIMBER)
			_front(g, -0.29, 0.306, Vector2(0.28, 0.269), Color("#627c79"), 0.018)
			_front(g, 0.01, 0.306, Vector2(0.28, 0.269), Color("#627c79"), 0.018)
			g.box(Vector3(-0.22, 0, 0.31), Vector3(0.22, 0.04, 0.418), LIGHT_WOOD)
		"workshop":
			g.box(Vector3(-0.351, 0, -0.31), Vector3(0.155, 0.395, 0.277), TIMBER)
			g.quad(Vector3(-0.371, 0.509, -0.347), Vector3(-0.371, 0.509, 0.333),
				Vector3(0.196, 0.389, 0.333), Vector3(0.196, 0.389, -0.347), Color("#cf9243"), Vector3.UP)
			_front(g, -0.245, 0.284, Vector2(0.257, 0.29), Color("#483c31"))
			g.cylinder(Vector3(0.263, 0, -0.128), Vector3(0.263, 0.722, -0.128), 0.128, 0.093, 5, Color("#a78566"))
			g.disk(Vector3(0.263, 0.723, -0.128), Vector3.UP, 0.060, 5, Color("#483c31"))
		"residence":
			_residence(g, true)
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
