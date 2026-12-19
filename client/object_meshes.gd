extends RefCounted
## Original, texture-free low-poly props for the existing world entities.
## Every model uses one opaque, lit surface, rests on Y=0 and fits one grid tile.
const KINDS := ["camp", "settlement", "warehouse", "workshop", "food", "wood", "stone"]
const TIMBER := Color("#79513b")
const LIGHT_WOOD := Color("#be8d55")
const IRON := Color("#53646d")
const WINDOW := Color("#244f66")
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
		"food":
			_food(g)
		"wood":
			_wood(g)
		"stone":
			_stone(g)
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
