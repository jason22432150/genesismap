extends RefCounted
## Original near-camera figures. +Z faces forward, Y=0 is the floor.
## UV = linear material RG, UV2 = linear material B / cloth dye weight.
## CUSTOM0 = (limb ID, joint X, joint Y, joint Z); CUSTOM1 = species hip, knee, elbow and shoulder. The animator shares
## one shader and one mesh surface per species, with no node per body part.

const STATIC := 0
const LEFT_ARM := 1
const RIGHT_ARM := 2
const LEFT_LEG := 3
const RIGHT_LEG := 4
const SLASH_STREAK := 5
static var _cache: Dictionary = {}


class Builder:
	var surface := SurfaceTool.new()
	var joint := Color(0, 0, 0, 0)
	var metrics := Color(0,0,0,0)

	func _init() -> void:
		surface.begin(Mesh.PRIMITIVE_TRIANGLES)
		surface.set_custom_format(0, SurfaceTool.CUSTOM_RGBA_FLOAT)
		surface.set_custom_format(1, SurfaceTool.CUSTOM_RGBA_FLOAT)

	func part(id: int, pivot: Vector3 = Vector3.ZERO) -> void:
		joint = Color(float(id), pivot.x, pivot.y, pivot.z)

	func _vertex(p: Vector3, n: Vector3, c: Color) -> void:
		surface.set_normal(n)
		surface.set_uv(Vector2(c.r, c.g))
		surface.set_uv2(Vector2(c.b, c.a))
		surface.set_custom(0, joint)
		surface.set_custom(1, metrics)
		surface.add_vertex(p)

	func tri(a: Vector3, b: Vector3, c: Vector3, tint: Color, outside: Vector3) -> void:
		var cross := (b - a).cross(c - a)
		if cross.length_squared() < 0.000000000001:
			return
		var normal := cross.normalized()
		var reverse := normal.dot(outside) >= 0.0
		if not reverse:
			normal = -normal
		# Godot's front faces are clockwise, unlike cross-product convention.
		_vertex(a, normal, tint)
		_vertex(c if reverse else b, normal, tint)
		_vertex(b if reverse else c, normal, tint)

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color, outside: Vector3) -> void:
		tri(a, b, c, tint, outside)
		tri(a, c, d, tint, outside)

	func front(x: float, y: float, z: float, w: float, h: float, tint: Color) -> void:
		quad(Vector3(x - w, y - h, z), Vector3(x + w, y - h, z),
			Vector3(x + w, y + h, z), Vector3(x - w, y + h, z), tint, Vector3.BACK)

	func ribbon(a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color) -> void:
		quad(a, b, c, d, tint, Vector3.BACK)

	func prism(a: Vector3, b: Vector3, c: Vector3, inset: Vector3, tint: Color) -> void:
		tri(a, b, c, tint, -inset)
		tri(a + inset, b + inset, c + inset, tint.darkened(0.12), inset)
		quad(a, b, b + inset, a + inset, tint.darkened(0.08), a + b - c * 2.0)
		quad(b, c, c + inset, b + inset, tint.darkened(0.12), b + c - a * 2.0)
		quad(c, a, a + inset, c + inset, tint.darkened(0.16), c + a - b * 2.0)

	func loop(center: Vector3, radius: Vector2, sides: int) -> PackedVector3Array:
		var corners := PackedVector2Array([
			Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1), Vector2(-1, -1),
		])
		if sides == 6:
			corners = PackedVector2Array([
				Vector2(-0.59, 1), Vector2(0.59, 1), Vector2(1, 0),
				Vector2(0.59, -1), Vector2(-0.59, -1), Vector2(-1, 0),
			])
		elif sides == 8:
			corners = PackedVector2Array([
				Vector2(-0.63, 1), Vector2(0.63, 1), Vector2(1, 0.49), Vector2(1, -0.52),
				Vector2(0.60, -1), Vector2(-0.60, -1), Vector2(-1, -0.52), Vector2(-1, 0.49),
			])
		var points := PackedVector3Array()
		for corner in corners:
			points.append(center + Vector3(corner.x * radius.x, 0, corner.y * radius.y))
		return points

	func loft(centers: Array[Vector3], radii: Array[Vector2], tints: Array[Color], sides: int = 8) -> void:
		var low := loop(centers[0], radii[0], sides)
		for j in range(1, sides - 1):
			tri(low[0], low[j], low[j + 1], tints[0].darkened(0.08), Vector3.DOWN)
		for i in range(1, centers.size()):
			var high := loop(centers[i], radii[i], sides)
			for j in sides:
				var k := (j + 1) % sides
				var outward := low[j] + low[k] - centers[i - 1] * 2.0
				var shade := 0.0 if outward.z >= -0.02 else 0.08
				quad(low[j], low[k], high[k], high[j], tints[i - 1].darkened(shade), outward)
			low = high
		for j in range(1, sides - 1):
			tri(low[0], low[j], low[j + 1], tints.back(), Vector3.UP)

	func finish() -> ArrayMesh:
		surface.index()
		return surface.commit()


class Look:
	var kind := "human"
	var hip := 0.60
	var neck := 1.016
	var top := 1.40
	var shoulder := 0.202
	var waist := 0.146
	var chest_depth := 0.139
	var head_w := 0.134
	var head_d := 0.115
	var leg_gap := 0.086
	var leg_w := 0.068
	var arm_w := 0.052
	var coat := 0.075
	var skin := Color("#d99e7b")
	var shade := Color("#a66750")
	var hair := Color("#4d2c29")
	var glint := Color("#b87347")
	var cloth := Color("#c7c4aa")
	var over := Color("#abbcab")
	var trim := Color("#e4ba70")
	var leather := Color("#583e38")
	var boot := Color("#493638")
	var pants := Color("#676251")

	func _init(species: String) -> void:
		kind = species
		match kind:
			"elf":
				hip = 0.683
				neck = 1.106
				top = 1.52
				shoulder = 0.192
				waist = 0.116
				chest_depth = 0.117
				head_w = 0.118
				head_d = 0.104
				leg_gap = 0.067
				leg_w = 0.056
				arm_w = 0.041
				coat = 0.140
				skin = Color("#eac59c")
				shade = Color("#b38068")
				hair = Color("#d3baa7")
				glint = Color("#f3e5c6")
				cloth = Color("#b9d2b3")
				over = Color("#7fb3aa")
				trim = Color("#e8e8af")
				leather = Color("#3f5151")
				boot = Color("#354553")
				pants = Color("#58677a")
			"dwarf":
				hip = 0.439
				neck = 0.862
				top = 1.225
				shoulder = 0.254
				waist = 0.205
				chest_depth = 0.158
				head_w = 0.150
				head_d = 0.132
				leg_gap = 0.107
				leg_w = 0.094
				arm_w = 0.074
				coat = 0.065
				skin = Color("#d99b72")
				shade = Color("#9e604b")
				hair = Color("#7f3729")
				glint = Color("#df8c56")
				cloth = Color("#c6a797")
				over = Color("#c28b89")
				trim = Color("#f1b66d")
				leather = Color("#694349")
				boot = Color("#4b2f2d")
				pants = Color("#62464b")
			"orc":
				hip = 0.562
				neck = 1.114
				top = 1.555
				shoulder = 0.310
				waist = 0.209
				chest_depth = 0.181
				head_w = 0.168
				head_d = 0.143
				leg_gap = 0.110
				leg_w = 0.099
				arm_w = 0.079
				coat = 0.078
				skin = Color("#a7b67c")
				shade = Color("#667d58")
				hair = Color("#393a42")
				glint = Color("#918578")
				cloth = Color("#c1b2c9")
				over = Color("#ac8bb0")
				trim = Color("#d7aa80")
				leather = Color("#644b45")
				boot = Color("#40363f")
				pants = Color("#635667")


static func _ink(srgb: Color, dye_weight: float = 0.0) -> Color:
	var linear := srgb.srgb_to_linear()
	linear.a = dye_weight
	return linear


static func _body(g: Builder, p: Look) -> void:
	var h := p.hip
	var d := p.chest_depth
	var chest := p.neck - 0.096
	var waist := p.waist
	g.part(STATIC)
	# Turned-out hem, cloth waist and shaped shoulder line.
	g.loft([Vector3(0, h - p.coat, -0.013), Vector3(0, h + 0.037, -0.009),
		Vector3(0, chest - 0.085, -0.008), Vector3(0, chest + 0.024, -0.010)],
		[Vector2(waist * 1.10, d * 0.78), Vector2(waist * 0.94, d * 0.82),
		Vector2(p.shoulder * 0.88, d * 1.03), Vector2(p.shoulder * 0.87, d * 0.77)],
		[_ink(p.cloth, 0.89), _ink(p.over, 0.67), _ink(p.over, 0.61)])
	var belt_y := h + 0.048
	g.loft([Vector3(0, belt_y - 0.022, -0.007), Vector3(0, belt_y + 0.022, -0.007)],
		[Vector2(waist * 1.04, d * 0.91), Vector2(waist * 1.04, d * 0.93)], [_ink(p.leather)], 8)
	g.front(0.012, belt_y, d * 0.93 + 0.001, 0.032, 0.023, _ink(p.trim))
	g.front(0.012, belt_y, d * 0.93 + 0.003, 0.017, 0.011, _ink(p.leather))
	g.front(0.012, belt_y, d * 0.93 + 0.004, 0.0045, 0.016, _ink(p.trim))
	# Lighter folded lapels and tab down the center front.
	var v0 := Vector3(0, chest - 0.138, d * 0.995)
	var v1 := Vector3(-0.102, chest + 0.010, d * 0.85)
	var v2 := Vector3(0.106, chest + 0.011, d * 0.85)
	g.tri(v1, v2, v0, _ink(p.leather), Vector3.BACK)
	g.tri(v1, Vector3(-0.031, chest + 0.022, d * 0.87), v0, _ink(p.cloth, 0.38), Vector3.BACK)
	g.tri(v2, Vector3(0.033, chest + 0.022, d * 0.87), v0, _ink(p.trim), Vector3.BACK)
	g.loft([Vector3(0, chest + 0.012, -0.001), Vector3(0, p.neck + 0.061, 0.015)],
		[Vector2(p.head_w * 0.63, p.head_d * 0.62), Vector2(p.head_w * 0.52, p.head_d * 0.57)],
		[_ink(p.shade.lerp(p.skin, 0.40))], 6)
	# Contrasting inner cloth shows through the slit under the belt.
	var seam_z := d * 0.81 + 0.002
	g.ribbon(Vector3(-0.016, h - p.coat + 0.002, seam_z - 0.005),
		Vector3(0.017, h - p.coat + 0.002, seam_z - 0.005),
		Vector3(0.008, belt_y - 0.026, seam_z + 0.005),
		Vector3(-0.006, belt_y - 0.026, seam_z + 0.005), _ink(p.leather))
	match p.kind:
		"elf":
			# Tapered, split outer tails, warm border and a narrow clasp.
			for side: float in [-1.0, 1.0]:
				var a := Vector3(side * 0.052, h + 0.020, d * 0.89)
				var b := Vector3(side * 0.135, h + 0.015, d * 0.68)
				var c := Vector3(side * 0.087, h - 0.178, d * 0.68)
				g.prism(a, b, c, Vector3(0, 0, -0.018), _ink(p.over, 0.63))
				g.tri(a.lerp(b, 0.16), c, c.lerp(b, 0.31), _ink(p.trim), Vector3.BACK)
			g.front(0, chest - 0.049, d * 1.045, 0.023, 0.026, _ink(Color("#8fbdb3")))
		"dwarf":
			# Plated apron hems and pins, no floating badge geometry.
			g.ribbon(Vector3(-0.143, h - 0.050, d * 0.78), Vector3(0.146, h - 0.050, d * 0.78),
				Vector3(0.117, belt_y - 0.033, d * 0.87), Vector3(-0.117, belt_y - 0.033, d * 0.87), _ink(p.leather))
			for x: float in [-0.122, 0.117]:
				g.front(x, h - 0.019, d * 0.84 + 0.004, 0.011, 0.010, _ink(p.trim))
		"orc":
			# Heavy asymmetric wrap produces a clear diagonal across the silhouette.
			g.ribbon(Vector3(-0.225, chest + 0.005, d * 0.52), Vector3(-0.096, chest + 0.027, d * 0.86),
				Vector3(0.169, h + 0.069, d * 0.74), Vector3(0.091, h + 0.052, d * 0.98), _ink(p.leather))
			g.ribbon(Vector3(-0.111, chest + 0.032, d * 0.868), Vector3(-0.093, chest + 0.030, d * 0.873),
				Vector3(0.177, h + 0.073, d * 0.745), Vector3(0.160, h + 0.069, d * 0.78), _ink(p.trim))
		_:
			# Cross-body straps and a modelled belt pouch, not a texture.
			g.ribbon(Vector3(-0.121, chest + 0.012, d * 0.91), Vector3(-0.090, chest + 0.011, d * 1.01),
				Vector3(0.131, belt_y - 0.011, d * 0.84), Vector3(0.102, belt_y - 0.015, d * 0.97), _ink(p.leather))
			g.loft([Vector3(0.129, belt_y - 0.076, d * 0.80), Vector3(0.130, belt_y + 0.010, d * 0.80)],
				[Vector2(0.044, 0.043), Vector2(0.049, 0.046)], [_ink(p.leather.lightened(0.19))], 6)
			g.front(0.130, belt_y - 0.007, d * 0.80 + 0.048, 0.013, 0.010, _ink(p.trim))


static func _legs(g: Builder, p: Look) -> void:
	var w := p.leg_w
	var shaft_top := 0.205 if p.kind == "elf" else (0.16 if p.kind == "dwarf" else 0.19)
	for side: float in [1.0, -1.0]:
		var x := side * p.leg_gap
		var knee := p.hip * 0.52
		g.part(LEFT_LEG if side > 0.0 else RIGHT_LEG, Vector3(x * 0.94, p.hip + 0.012, -0.004))
		g.loft([Vector3(x, shaft_top - 0.025, -0.004), Vector3(x + 0.006 * side, knee, 0.017),
			Vector3(x * 0.94, p.hip + 0.043, -0.007)],
			[Vector2(w * 0.81, w * 0.77), Vector2(w * 0.92, w * 0.93), Vector2(w, w * 1.06)],
			[_ink(p.pants), _ink(p.pants.lightened(0.15))], 6)
		# Sole is grounded, while the upper has a forward toe and shaped ankle.
		g.loft([Vector3(x, 0.0, 0.028), Vector3(x, 0.037, 0.028),
			Vector3(x, 0.087, 0.024), Vector3(x, shaft_top, -0.006)],
			[Vector2(w * 0.99, w * 1.74), Vector2(w * 1.04, w * 1.83),
			Vector2(w * 0.96, w * 1.48), Vector2(w * 0.78, w * 0.80)],
			[_ink(p.boot.darkened(0.30)), _ink(p.boot.lightened(0.19)), _ink(p.boot)], 8)
		g.loft([Vector3(x, shaft_top - 0.035, -0.005), Vector3(x, shaft_top - 0.008, -0.004)],
			[Vector2(w * 0.89, w * 0.99), Vector2(w * 0.87, w * 0.88)], [_ink(p.leather)], 6)
		g.front(x, shaft_top - 0.021, w * 0.94 + 0.004, w * 0.32, 0.009, _ink(p.trim))
		if p.kind == "elf" or p.kind == "human":
			for j in 2:
				var z := w * (1.22 - float(j) * 0.17) + 0.022
				g.front(x, 0.100 + float(j) * 0.020, z, w * 0.34, 0.006, _ink(p.leather.lightened(0.27)))


static func _arms(g: Builder, p: Look) -> void:
	var w := p.arm_w
	var chest := p.neck - 0.108
	for side: float in [1.0, -1.0]:
		var joint := Vector3(side * p.shoulder * 0.92, chest - 0.015, -0.009)
		var elbow := Vector3(side * (p.shoulder + 0.030), lerpf(p.hip, chest, 0.43), 0.003)
		var wrist := Vector3(side * (p.shoulder + 0.046), p.hip + 0.044, 0.024)
		g.part(LEFT_ARM if side > 0.0 else RIGHT_ARM, joint)
		g.loft([wrist, elbow, joint + Vector3(0, 0.018, 0)],
			[Vector2(w * 0.63, w * 0.67), Vector2(w * 0.85, w * 0.89), Vector2(w * 0.85, w)],
			[_ink(p.skin.lerp(p.shade, 0.26)), _ink(p.shade)], 6)
		g.loft([elbow + Vector3(0, -0.011, 0), elbow.lerp(joint, 0.52),
			joint + Vector3(-side * 0.003, 0.037, 0)],
			[Vector2(w * 0.94, w * 1.03), Vector2(w * 1.13, w * 1.16), Vector2(w * 0.92, w * 1.03)],
			[_ink(p.cloth, 0.73), _ink(p.over, 0.67)], 8)
		g.loft([elbow + Vector3(0, -0.023, 0), elbow + Vector3(0, 0.005, 0)],
			[Vector2(w * 0.96, w * 1.02), Vector2(w, w * 1.07)], [_ink(p.trim)], 6)
		g.loft([wrist - Vector3(0, 0.008, 0), wrist + Vector3(0, 0.041, 0)],
			[Vector2(w * 0.72, w * 0.71), Vector2(w * 0.73, w * 0.76)], [_ink(p.leather)], 6)
		# Beveled palm and inner thumb read at the closer inspection zoom.
		g.loft([wrist + Vector3(0, -0.071, 0.014), wrist + Vector3(0, -0.033, 0.007),
			wrist + Vector3(0, 0.003, 0)],
			[Vector2(w * 0.65, w * 0.51), Vector2(w * 0.73, w * 0.68), Vector2(w * 0.58, w * 0.60)],
			[_ink(p.skin), _ink(p.skin.lerp(p.shade, 0.19))], 6)
		var thumb := wrist + Vector3(-side * w * 0.63, -0.018, w * 0.63)
		g.prism(thumb + Vector3(-side * 0.022, -0.026, 0.004), thumb + Vector3(side * 0.010, -0.023, 0.007),
			thumb + Vector3(side * 0.018, 0.020, 0), Vector3(0, 0, -w * 0.50), _ink(p.skin))

		if side > 0.0:
			# A graphic motion cue, not equipment. Degenerate outside Slash.
			g.part(SLASH_STREAK,joint)
			var a := wrist + Vector3(-0.03,-0.05,0.04)
			g.tri(a,a+Vector3(0.10,-0.13,0.04),a+Vector3(0.17,-0.39,0.04),_ink(Color("#a8e6ed")),Vector3.FORWARD)
			g.tri(a,a+Vector3(0.17,-0.39,0.04),a+Vector3(0.04,-0.27,0.04),_ink(Color("#f0ffff")),Vector3.FORWARD)


static func _head(g: Builder, p: Look) -> void:
	g.part(STATIC)
	var y := p.neck + 0.040
	var w := p.head_w
	var d := p.head_d
	var top := p.top
	var eye := lerpf(y, top - 0.066, 0.59)
	var nose := eye - 0.048
	var face := d + 0.021
	var skin := _ink(p.skin)
	var shade := _ink(p.shade)
	var ink := _ink(p.hair.darkened(0.25))
	g.loft([Vector3(0, y, 0.026), Vector3(0, y + 0.054, 0.021),
		Vector3(0, eye + 0.044, 0.017), Vector3(0, top - 0.041, 0.001)],
		[Vector2(w * (0.88 if p.kind == "orc" else 0.69), d * 0.73), Vector2(w, d),
		Vector2(w * 0.97, d * 1.015), Vector2(w * 0.73, d * 0.81)],
		[shade.lerp(skin, 0.63), skin, skin.lerp(shade, 0.16)], 8)
	# Bridge, two nose planes, eye sockets, light irises and cheek facets.
	var bridge := Vector3(0, eye + 0.019, face + 0.006)
	var point := Vector3(0.005, nose + 0.002, face + (0.056 if p.kind != "orc" else 0.044))
	var ln := Vector3(-w * 0.26, nose - 0.019, face + 0.003)
	var rn := Vector3(w * 0.27, nose - 0.019, face + 0.003)
	g.tri(ln, bridge, point, shade.lerp(skin, 0.46), Vector3(-1, 0, 1))
	g.tri(bridge, rn, point, skin.lightened(0.18), Vector3(1, 0, 1))
	g.tri(ln, rn, point, shade.darkened(0.20), Vector3(0, -1, 1))
	for side: float in [1.0, -1.0]:
		var x := side * w * 0.47
		var sz := 0.025 if p.kind != "orc" else 0.030
		g.front(x, eye, face + 0.007, sz, 0.014, shade.darkened(0.37))
		g.front(x, eye, face + 0.009, sz * 0.70, 0.0085, _ink(Color("#f6ead9")))
		g.front(x - side * 0.003, eye, face + 0.011, 0.008, 0.011, ink)
		g.front(x - side * 0.005, eye + 0.0035, face + 0.012, 0.003, 0.003, _ink(Color("#fff7e7")))
		var brow := eye + 0.024
		g.ribbon(Vector3(x - side * sz, brow, face + 0.006),
			Vector3(x + side * (sz + 0.008), brow + (0.012 if p.kind == "orc" else 0.002), face + 0.004),
			Vector3(x + side * (sz + 0.008), brow + 0.016, face + 0.005),
			Vector3(x - side * sz, brow + 0.009, face + 0.008), ink)
		g.tri(Vector3(x + side * 0.008, eye - 0.030, face + 0.004),
			Vector3(side * w * 0.88, eye - 0.039, face - 0.021),
			Vector3(side * w * 0.71, nose - 0.015, face - 0.005), skin.lerp(shade, 0.48), Vector3.BACK)
	var mouth_z := d * 0.92 + 0.028
	g.front(0.0, y + 0.045, mouth_z, w * 0.27, 0.006, shade.darkened(0.37))
	g.front(0.0, y + 0.037, mouth_z - 0.002, w * 0.21, 0.005, shade.lerp(skin, 0.32))
	match p.kind:
		"elf": _elf(g, p, y, eye, face)
		"dwarf": _dwarf(g, p, y, eye, face)
		"orc": _orc(g, p, y, eye, face)
		_: _human(g, p, y, eye, face)


static func _human(g: Builder, p: Look, jaw: float, eye: float, front: float) -> void:
	var w := p.head_w
	var d := p.head_d
	var top := p.top
	var hair := _ink(p.hair)
	var light := _ink(p.glint)
	g.loft([Vector3(0.004, eye + 0.049, -0.017), Vector3(-0.014, top - 0.043, -0.018),
		Vector3(-0.014, top + 0.009, -0.025)],
		[Vector2(w * 1.03, d * 1.12), Vector2(w * 1.01, d * 1.12), Vector2(w * 0.70, d * 0.75)],
		[hair, hair.lerp(light, 0.28)], 8)
	g.prism(Vector3(-w, top - 0.044, front - 0.041),
		Vector3(w * 0.62, top - 0.035, front - 0.015),
		Vector3(-w * 0.76, eye + 0.027, front + 0.009), Vector3(0, 0, -0.027), hair)
	g.tri(Vector3(-w * 0.78, top - 0.041, front - 0.022), Vector3(w * 0.36, top - 0.038, front - 0.010),
		Vector3(-w * 0.68, eye + 0.044, front + 0.010), hair.lerp(light, 0.52), Vector3.BACK)
	for side: float in [1.0, -1.0]:
		var x := side * (w + 0.007)
		g.loft([Vector3(x, jaw + 0.047, 0.005), Vector3(x, eye + 0.006, 0.001)],
			[Vector2(0.025, 0.029), Vector2(0.024, 0.031)], [_ink(p.shade.lerp(p.skin, 0.57))], 6)
		g.prism(Vector3(side * (w - 0.020), top - 0.059, 0.053), Vector3(side * (w + 0.006), eye + 0.025, 0.042),
			Vector3(side * (w - 0.018), eye - 0.034, 0.068), Vector3(0, 0, -0.025), hair)


static func _elf(g: Builder, p: Look, jaw: float, eye: float, front: float) -> void:
	var w := p.head_w
	var d := p.head_d
	var hair := _ink(p.hair)
	var light := _ink(p.glint)
	g.loft([Vector3(0, jaw - 0.097, -0.072), Vector3(0, eye + 0.021, -0.067),
		Vector3(0, p.top - 0.062, -0.029), Vector3(0, p.top + 0.013, -0.029)],
		[Vector2(w * 0.76, d * 0.59), Vector2(w * 0.95, d * 0.71),
		Vector2(w * 1.03, d), Vector2(w * 0.64, d * 0.62)], [hair, hair.lerp(light, 0.23), light], 8)
	for side: float in [1.0, -1.0]:
		var base := Vector3(side * (w - 0.008), eye + 0.033, 0.050)
		var tip := Vector3(side * (w + 0.146), eye + 0.117, 0.021)
		var lobe := Vector3(side * (w + 0.005), eye - 0.064, 0.059)
		var tint := _ink(p.skin)
		g.prism(base, tip, lobe, Vector3(0, 0, -0.025), tint)
		var midpoint := (base + tip + lobe) / 3.0 + Vector3(0, 0, 0.003)
		g.tri(base.lerp(midpoint, 0.28), tip.lerp(midpoint, 0.16), lobe.lerp(midpoint, 0.34),
			_ink(p.shade), Vector3.BACK)
		g.prism(Vector3(side * (w * 0.77), p.top - 0.042, front - 0.028),
			Vector3(side * w * 1.04, eye + 0.032, 0.063), Vector3(side * w * 0.91, jaw - 0.091, 0.029),
			Vector3(0, 0, -0.033), hair.lerp(light, 0.52))
		g.tri(Vector3(side * w * 0.76, p.top - 0.062, front - 0.022),
			Vector3(side * w * 0.96, eye + 0.042, 0.070), Vector3(side * w * 0.90, jaw - 0.066, 0.033),
			light, Vector3.BACK)
		var b := Vector3(side * w * 0.90, eye + 0.059, front - 0.014)
		var c := Vector3(side * 0.026, eye + 0.037, front + 0.007)
		g.ribbon(b, c, c + Vector3(0, 0.010, 0), b + Vector3(0, 0.012, 0), _ink(p.trim))
	g.prism(Vector3(-0.019, eye + 0.051, front + 0.011), Vector3(0.020, eye + 0.051, front + 0.011),
		Vector3(0, eye + 0.019, front + 0.013), Vector3(0, 0, -0.009), _ink(Color("#8abdb4")))


static func _dwarf(g: Builder, p: Look, jaw: float, eye: float, front: float) -> void:
	var hair := _ink(p.hair)
	var light := _ink(p.glint)
	var bronze := _ink(p.trim)
	var cap := _ink(Color("#4e6665"))
	g.loft([Vector3(0, eye + 0.057, -0.001), Vector3(0, eye + 0.084, -0.006),
		Vector3(-0.013, p.top - 0.016, -0.025)],
		[Vector2(p.head_w * 1.15, p.head_d * 1.04), Vector2(p.head_w * 1.16, p.head_d * 1.12),
		Vector2(p.head_w * 0.81, p.head_d * 0.83)], [bronze, cap], 8)
	g.front(0, eye + 0.070, front + 0.005, 0.029, 0.018, bronze)
	g.front(0, eye + 0.071, front + 0.007, 0.013, 0.009, cap)
	var contour: Array[Vector3] = [
		Vector3(-0.145, jaw + 0.104, front - 0.019), Vector3(-0.142, jaw - 0.035, front + 0.027),
		Vector3(-0.083, jaw - 0.165, front + 0.076), Vector3(-0.001, jaw - 0.230, front + 0.073),
		Vector3(0.089, jaw - 0.155, front + 0.058), Vector3(0.141, jaw - 0.032, front + 0.027),
		Vector3(0.147, jaw + 0.103, front - 0.020), Vector3(0.0, jaw + 0.034, front + 0.020),
	]
	var ridge := Vector3(0, jaw - 0.070, front + 0.116)
	for i in contour.size():
		g.tri(contour[i], contour[(i + 1) % contour.size()], ridge,
			hair.lerp(light, [0.16, 0.44, 0.32, 0.53, 0.36, 0.20, 0.25, 0.46][i]), Vector3.BACK)
	for side: float in [1.0, -1.0]:
		var braid := side * 0.088
		g.loft([Vector3(braid * 0.91, jaw - 0.176, front + 0.078), Vector3(braid, jaw - 0.138, front + 0.078),
			Vector3(braid * 1.10, jaw - 0.103, front + 0.064)],
			[Vector2(0.022, 0.026), Vector2(0.026, 0.028), Vector2(0.027, 0.027)], [bronze, hair.lerp(light, 0.62)], 6)
		g.prism(Vector3(side * 0.017, jaw + 0.072, front + 0.030),
			Vector3(side * 0.114, jaw + 0.055, front + 0.018), Vector3(side * 0.021, jaw + 0.036, front + 0.047),
			Vector3(0, 0, -0.022), hair.lerp(light, 0.55))


static func _orc(g: Builder, p: Look, jaw: float, eye: float, front: float) -> void:
	var hair := _ink(p.hair)
	var light := _ink(p.glint)
	var tusk := _ink(Color("#f6dfad"))
	g.loft([Vector3(0, eye + 0.059, -0.028), Vector3(0.006, p.top - 0.039, -0.038)],
		[Vector2(p.head_w * 0.98, p.head_d * 0.87), Vector2(p.head_w * 0.78, p.head_d * 0.73)],
		[hair], 8)
	# Three interlocking swept planes form the hair crest, visible from above.
	for k in 3:
		var z := 0.089 - float(k) * 0.070
		g.prism(Vector3(-0.053, p.top - 0.081, z), Vector3(0.008, p.top + 0.019 - float(k) * 0.011, z - 0.048),
			Vector3(0.053, p.top - 0.081, z), Vector3(0, 0, -0.064), hair.lerp(light, 0.26 - float(k) * 0.04))
	g.front(0.0, jaw + 0.055, front - 0.012, 0.074, 0.019, _ink(p.shade.darkened(0.37)))
	for side: float in [1.0, -1.0]:
		var x := side * p.head_w
		g.prism(Vector3(x * 0.94, eye + 0.023, 0.038), Vector3(x * 1.38, eye + 0.050, -0.007),
			Vector3(x * 0.96, eye - 0.069, 0.031), Vector3(0, 0, -0.033), _ink(p.skin.lerp(p.shade, 0.36)))
		var base := Vector3(side * 0.100, jaw + 0.012, front + 0.025)
		var tip := base + Vector3(side * 0.024, 0.112, 0.018)
		g.prism(base + Vector3(-0.025, 0, 0), base + Vector3(0.025, 0.004, 0),
			tip, Vector3(0, 0, -0.028), tusk)


static func mesh_for(species: String) -> ArrayMesh:
	var kind := species.to_lower()
	if kind not in ["human", "elf", "dwarf", "orc"]:
		kind = "human"
	if _cache.has(kind):
		return _cache[kind]
	var look := Look.new(kind)
	var geometry := Builder.new()
	geometry.metrics = Color(look.hip + 0.012,look.hip*0.52,lerpf(look.hip,look.neck-0.108,0.43),look.shoulder)
	_body(geometry, look)
	_legs(geometry, look)
	_arms(geometry, look)
	_head(geometry, look)
	var mesh := geometry.finish()
	_cache[kind] = mesh
	return mesh
