extends RefCounted
## Original low-poly character geometry, facing +Z and standing on Y=0.
## RGB is the material color. Alpha is the tribe-dye weight, not opacity.
## Duplicated into two UV channels for GLES3 instancing, whose COLOR can be
## multiplied by the instance-color buffer independently of INSTANCE_CUSTOM.

static var _meshes: Dictionary = {}
static var _material: ShaderMaterial

class Geometry:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var base_rg := PackedVector2Array()
	var face_bd := PackedVector2Array()

	func tri(a: Vector3, b: Vector3, c: Vector3, color: Color, outward: Vector3) -> void:
		var normal := (b - a).cross(c - a).normalized()
		if normal.dot(outward) < 0.0:
			normal = -normal
		vertices.append(a)
		vertices.append(b)
		vertices.append(c)
		for i in 3:
			normals.append(normal)
			colors.append(color)
			base_rg.append(Vector2(color.r, color.g))
			face_bd.append(Vector2(color.b, color.a))

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color, outward: Vector3) -> void:
		tri(a, b, c, color, outward)
		tri(a, c, d, color, outward)

	func loop_at(center: Vector3, radius: Vector2, sides: int) -> PackedVector3Array:
		var corners := PackedVector2Array([
			Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1), Vector2(-1, -1),
		])
		if sides == 8:
			corners = PackedVector2Array([
				Vector2(-0.57, 1), Vector2(0.57, 1), Vector2(1, 0.55), Vector2(1, -0.55),
				Vector2(0.57, -1), Vector2(-0.57, -1), Vector2(-1, -0.55), Vector2(-1, 0.55),
			])
		var loop := PackedVector3Array()
		for corner in corners:
			loop.append(center + Vector3(corner.x * radius.x, 0, corner.y * radius.y))
		return loop

	func loft(centers: Array[Vector3], radius: Array[Vector2], bands: Array[Color], sides := 8) -> void:
		var bottom := loop_at(centers[0], radius[0], sides)
		cap(bottom, bands[0], Vector3.DOWN)
		for layer in range(1, centers.size()):
			var top := loop_at(centers[layer], radius[layer], sides)
			for i in sides:
				var j := (i + 1) % sides
				var normal := (bottom[i] + bottom[j] - centers[layer - 1] * 2.0).normalized()
				quad(bottom[i], bottom[j], top[j], top[i], bands[layer - 1], normal)
			bottom = top
		cap(bottom, bands.back(), Vector3.UP)

	func cap(loop: PackedVector3Array, tint: Color, normal: Vector3) -> void:
		for i in range(1, loop.size() - 1):
			tri(loop[0], loop[i], loop[i + 1], tint, normal)

	func prism(a: Vector3, b: Vector3, c: Vector3, back: Vector3, tint: Color) -> void:
		tri(a, b, c, tint, -back)
		tri(a + back, c + back, b + back, tint.darkened(0.10), back)
		quad(a, a + back, b + back, b, tint.darkened(0.05), a + b - c * 2.0)
		quad(b, b + back, c + back, c, tint.darkened(0.06), b + c - a * 2.0)
		quad(c, c + back, a + back, a, tint.darkened(0.10), c + a - b * 2.0)

	func front(x: float, y: float, z: float, w: float, h: float, tint: Color) -> void:
		quad(Vector3(x - w, y - h, z), Vector3(x + w, y - h, z),
			Vector3(x + w, y + h, z), Vector3(x - w, y + h, z), tint, Vector3.BACK)

	func finish() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_TEX_UV] = base_rg
		arrays[Mesh.ARRAY_TEX_UV2] = face_bd
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return mesh


class Profile:
	var species := "human"
	var hip := 0.60
	var neck := 1.015
	var top := 1.39
	var shoulder := 0.225
	var belly := 0.155
	var head_w := 0.133
	var head_d := 0.114
	var stride := 0.125
	var leg_width := 0.068
	var skin := Color("#dc9b73")
	var skin_shade := Color("#ad7152")
	var cloth := Color("#d5ddd0")
	var shoulder_cloth := Color("#a8c5bc")
	var leather := Color("#453331")
	var boot := Color("#443239")
	var trousers := Color("#615044")
	var hair := Color("#593323")
	var highlight := Color("#a46d44")
	var accent := Color("#f3c878")

	func _init(raw: String) -> void:
		match raw.to_lower():
			"elf":
				species = "elf"
				hip = 0.69
				neck = 1.09
				top = 1.53
				shoulder = 0.194
				belly = 0.125
				head_w = 0.12
				head_d = 0.104
				stride = 0.15
				leg_width = 0.055
				skin = Color("#e9c495")
				skin_shade = Color("#b88967")
				cloth = Color("#c4dcb1")
				shoulder_cloth = Color("#9bbda2")
				leather = Color("#443d48")
				boot = Color("#385659")
				trousers = Color("#607079")
				hair = Color("#f1dca7")
				highlight = Color("#fff1c9")
				accent = Color("#eff4c4")
			"dwarf":
				species = "dwarf"
				hip = 0.43
				neck = 0.86
				top = 1.21
				shoulder = 0.287
				belly = 0.210
				head_w = 0.161
				head_d = 0.129
				stride = 0.085
				leg_width = 0.091
				skin = Color("#d99967")
				skin_shade = Color("#ab684e")
				cloth = Color("#c3a3b0")
				shoulder_cloth = Color("#987589")
				leather = Color("#573b3e")
				boot = Color("#492e2b")
				trousers = Color("#64474d")
				hair = Color("#a94e2b")
				highlight = Color("#ed9c53")
				accent = Color("#ffd991")
			"orc":
				species = "orc"
				hip = 0.57
				neck = 1.12
				top = 1.55
				shoulder = 0.322
				belly = 0.211
				head_w = 0.169
				head_d = 0.138
				stride = 0.13
				leg_width = 0.096
				skin = Color("#9ab46e")
				skin_shade = Color("#61794f")
				cloth = Color("#b4a5c5")
				shoulder_cloth = Color("#827296")
				leather = Color("#5a443e")
				boot = Color("#3c3340")
				trousers = Color("#66575f")
				hair = Color("#35363d")
				highlight = Color("#636353")
				accent = Color("#e3a872")


static func _paint(value: Color, dye := 0.0) -> Color:
	var linear := value.srgb_to_linear()
	linear.a = dye
	return linear


static func _body(g: Geometry, p: Profile, phase: float) -> void:
	var long_tunic := 0.10 if p.species == "elf" else 0.062
	var chest := p.neck - 0.035
	var deep := 0.155 if p.species == "orc" or p.species == "dwarf" else 0.12
	g.loft([
		Vector3(0, p.hip - long_tunic, 0),
		Vector3(0, p.hip + 0.101, -0.011),
		Vector3(0, chest, -0.003),
	], [
		Vector2(p.belly * 1.04, deep * 0.81),
		Vector2(p.belly * 0.93, deep * 0.91),
		Vector2(p.shoulder, deep),
	], [_paint(p.cloth, 0.84), _paint(p.shoulder_cloth, 0.74)])
	var belt := p.hip + 0.060
	g.front(0, belt, deep * 0.91 + 0.010, p.belly * 0.62, 0.026, _paint(p.leather))
	g.front(0, belt, deep * 0.91 + 0.015, 0.028, 0.030, _paint(p.accent))
	# Folded collar and a contrasting diagonal lapel are readable at isometric scale.
	var collar_y := chest - 0.012
	g.tri(Vector3(-0.087, collar_y, deep + 0.007), Vector3(0.0, collar_y - 0.096, deep * 0.94),
		Vector3(0.092, collar_y, deep + 0.009), _paint(p.leather), Vector3.BACK)
	g.tri(Vector3(-0.058, collar_y, deep + 0.009), Vector3(0.0, collar_y - 0.062, deep * 0.96),
		Vector3(0.056, collar_y, deep + 0.009), _paint(p.accent), Vector3.BACK)
	var neck_w := p.head_w * 0.57
	g.loft([
		Vector3(0, chest - 0.008, 0.008),
		Vector3(0, p.neck + 0.069, 0.015),
	], [Vector2(neck_w * 1.05, neck_w * 0.98), Vector2(neck_w, neck_w * 0.8)], [_paint(p.skin_shade)], 4)

	for side: float in [-1.0, 1.0]:
		var foot_z := side * phase * p.stride
		var leg_x := side * p.belly * 0.50
		var sole := 0.030 if foot_z < -0.02 else 0.0
		var boot_y := 0.112 if p.species == "elf" else 0.136
		g.loft([
			Vector3(leg_x, sole, foot_z + 0.035),
			Vector3(leg_x, boot_y + sole, foot_z + 0.010),
		], [
			Vector2(p.leg_width * 1.14, p.leg_width * 1.45),
			Vector2(p.leg_width * 0.96, p.leg_width * 0.95),
		], [_paint(p.boot)], 4)
		g.loft([
			Vector3(leg_x, boot_y + sole - 0.008, foot_z + 0.009),
			Vector3(leg_x * 0.92, p.hip + 0.036, 0.0),
		], [
			Vector2(p.leg_width * 0.89, p.leg_width * 0.88),
			Vector2(p.leg_width * 1.06, p.leg_width * 1.03),
		], [_paint(p.trousers)], 4)
		var forearm := 0.071 if p.species == "orc" else 0.047
		var top_arm := 0.079 if p.species == "orc" else (0.066 if p.species == "dwarf" else 0.052)
		var sleeve_end := p.hip + 0.190
		var swing := -side * phase * p.stride * 0.9
		var arm_skin := _paint(p.skin_shade if p.species == "orc" else p.skin)
		g.loft([
			Vector3(side * (p.shoulder + 0.065), p.hip + 0.005, swing),
			Vector3(side * (p.shoulder + 0.052), sleeve_end, swing * 0.46),
			Vector3(side * (p.shoulder - 0.016), chest + 0.007, -0.006),
		], [
			Vector2(forearm * 0.84, forearm * 0.91),
			Vector2(forearm, forearm),
			Vector2(top_arm, top_arm * 1.15),
		], [arm_skin, _paint(p.shoulder_cloth, 0.78)], 4)


static func _head(g: Geometry, p: Profile) -> void:
	var jaw := p.neck + 0.038
	var forehead := p.top - 0.060
	var depth := p.head_d
	var width := p.head_w
	var y_eye := jaw + (forehead - jaw) * 0.62
	var front := depth + 0.019
	var skin := _paint(p.skin)
	var shaded := _paint(p.skin_shade)
	var dark := _paint(p.hair.darkened(0.28))
	var hair := _paint(p.hair)
	var hair_light := _paint(p.highlight)
	var jaw_scale := 0.94 if p.species == "orc" else 0.76
	g.loft([
		Vector3(0, jaw, 0.019),
		Vector3(0, jaw + (forehead - jaw) * 0.43, 0.019),
		Vector3(0, forehead + 0.011, 0.010),
	], [Vector2(width * jaw_scale, depth * 0.82), Vector2(width, depth), Vector2(width * 0.90, depth * 0.94)],
	[shaded.lerp(skin, 0.56), skin])
	g.loft([
		Vector3(0, forehead - 0.034, -0.004),
		Vector3(0, p.top, -0.018),
	], [Vector2(width * 1.015, depth * 1.115), Vector2(width * 0.72, depth * 0.77)], [hair])
	var nose := y_eye - 0.050
	var tip := Vector3(0.008, nose - 0.006, front + (0.074 if p.species == "dwarf" else 0.055))
	var left := Vector3(-0.032, nose - 0.031, front - 0.005)
	var right := Vector3(0.032, nose - 0.031, front - 0.005)
	var brow := Vector3(0.0, nose + 0.048, front - 0.002)
	g.tri(left, brow, tip, shaded, Vector3(-1, 0, 1))
	g.tri(brow, right, tip, skin.lightened(0.10), Vector3(1, 0, 1))
	g.tri(right, left, tip, shaded.darkened(0.09), Vector3(0, -1, 1))
	for side: float in [-1.0, 1.0]:
		var x := side * width * 0.48
		g.front(x, y_eye, front + 0.002, 0.029, 0.014, dark)
		g.front(x - side * 0.009, y_eye + 0.002, front + 0.004, 0.010, 0.011, _paint(Color("#f4ead8")))
		var top_brow := y_eye + (0.023 if p.species == "orc" else 0.027)
		g.tri(Vector3(x - side * 0.035, top_brow - 0.008, front + 0.002),
			Vector3(x + side * 0.035, top_brow + 0.011, front + 0.002),
			Vector3(x + side * 0.030, top_brow - 0.005, front + 0.005), dark, Vector3.BACK)
	g.front(0.002, jaw + 0.048, front - 0.008, 0.028, 0.008, shaded.darkened(0.44))
	match p.species:
		"elf":
			_elf_adornments(g, p, jaw, y_eye, front, hair, hair_light, skin, shaded)
		"dwarf":
			_dwarf_beard(g, p, jaw, front, hair, hair_light)
		"orc":
			_orc_details(g, p, jaw, front, hair, hair_light, shaded)
		_:
			# Substantial diagonal forelock and visible ear lobes.
			g.tri(Vector3(-width * 0.92, forehead + 0.015, front - 0.015),
				Vector3(width * 0.55, forehead + 0.010, front + 0.009),
				Vector3(-width * 0.69, y_eye + 0.050, front - 0.005), hair, Vector3.BACK)
			g.tri(Vector3(-width * 0.84, forehead + 0.020, front - 0.012),
				Vector3(width * 0.52, forehead + 0.013, front + 0.010),
				Vector3(-width * 0.27, forehead - 0.019, front + 0.003),
				hair_light.darkened(0.20), Vector3.BACK)


static func _elf_adornments(g: Geometry, p: Profile, jaw: float, y_eye: float, front: float, hair: Color, light: Color, skin: Color, shade: Color) -> void:
	for side: float in [-1.0, 1.0]:
		var base := Vector3(side * (p.head_w - 0.012), y_eye + 0.038, 0.041)
		var edge := Vector3(side * (p.head_w + 0.188), y_eye + 0.139, 0.009)
		var lower := Vector3(side * (p.head_w - 0.004), y_eye - 0.077, 0.056)
		g.prism(base, edge, lower, Vector3(0.0, 0.0, -0.027), skin)
		var middle := (base + edge + lower) / 3.0 + Vector3(0, 0, 0.0015)
		g.tri(base.lerp(middle, 0.28), edge.lerp(middle, 0.21), lower.lerp(middle, 0.32), shade, Vector3.BACK)
		var lock := Vector3(side * p.head_w * 0.94, jaw - 0.073, 0.020)
		g.prism(Vector3(side * p.head_w * 0.74, p.top - 0.071, front - 0.015),
			Vector3(side * p.head_w * 1.05, y_eye + 0.049, 0.018), lock, Vector3(0, 0, -0.036), light)
	g.tri(Vector3(-0.096, p.top - 0.047, front - 0.015), Vector3(0.103, p.top - 0.043, front - 0.009),
		Vector3(0.065, y_eye + 0.055, front + 0.004), hair, Vector3.BACK)


static func _dwarf_beard(g: Geometry, p: Profile, jaw: float, front: float, hair: Color, light: Color) -> void:
	var start := jaw + 0.110
	var beard_tip := Vector3(0.0, maxf(p.hip + 0.22, jaw - 0.213), front + 0.105)
	var bounds: Array[Vector3] = [
		Vector3(-0.155, start + 0.008, front - 0.012),
		Vector3(-0.147, jaw - 0.056, front + 0.033),
		Vector3(-0.090, jaw - 0.149, front + 0.047),
		beard_tip,
		Vector3(0.091, jaw - 0.151, front + 0.051),
		Vector3(0.147, jaw - 0.051, front + 0.034),
		Vector3(0.156, start + 0.012, front - 0.014),
		Vector3(0.0, jaw + 0.033, front + 0.018),
	]
	var ridge := Vector3(0.011, jaw - 0.041, front + 0.122)
	for i in bounds.size():
		var tint := hair.lerp(light, [0.11, 0.38, 0.52, 0.31, 0.50, 0.24, 0.18, 0.34][i])
		g.tri(bounds[i], bounds[(i + 1) % bounds.size()], ridge, tint, Vector3.BACK)
	# Mouth visible under the nose, atop a double-pointed moustache.
	g.tri(Vector3(-0.115, jaw + 0.046, front + 0.032), Vector3(0, jaw + 0.078, front + 0.050),
		Vector3(-0.010, jaw + 0.029, front + 0.075), light, Vector3.BACK)
	g.tri(Vector3(0.115, jaw + 0.046, front + 0.032), Vector3(0, jaw + 0.078, front + 0.050),
		Vector3(0.010, jaw + 0.029, front + 0.075), light, Vector3.BACK)


static func _orc_details(g: Geometry, p: Profile, jaw: float, front: float, hair: Color, light: Color, shade: Color) -> void:
	var fang := _paint(Color("#fff0c6"))
	g.front(0, jaw + 0.061, front - 0.006, 0.077, 0.025, shade.darkened(0.39))
	for side: float in [-1.0, 1.0]:
		var root := Vector3(side * 0.105, jaw + 0.018, front + 0.027)
		var tip := root + Vector3(side * 0.027, 0.136, 0.029)
		var a := root + Vector3(-0.026, 0.0, 0.015)
		var b := root + Vector3(0.026, 0.0, 0.019)
		var c := root + Vector3(0.0, 0.014, -0.024)
		g.tri(a, b, tip, fang, Vector3.BACK)
		g.tri(b, c, tip, fang.darkened(0.16), Vector3.RIGHT)
		g.tri(c, a, tip, fang.darkened(0.22), Vector3.LEFT)
		g.tri(c, b, a, fang.darkened(0.29), Vector3.DOWN)
	var brow := p.top - 0.076
	g.prism(Vector3(-0.068, brow, front + 0.006), Vector3(0.027, p.top - 0.006, front - 0.032),
		Vector3(0.080, brow + 0.011, front - 0.006), Vector3(0, 0, -0.066), hair)
	g.tri(Vector3(-0.039, brow + 0.019, front + 0.011), Vector3(0.022, p.top - 0.015, front - 0.031),
		Vector3(0.052, brow + 0.020, front + 0.004), light, Vector3.BACK)


static func mesh_for(species: String, pose: int = 0) -> ArrayMesh:
	var kind := species.to_lower()
	if kind not in ["elf", "dwarf", "orc"]:
		kind = "human"
	var frame := pose if pose in [1, 2] else 0
	var key := "%s:%d" % [kind, frame]
	if _meshes.has(key):
		return _meshes[key]
	var profile := Profile.new(kind)
	var geometry := Geometry.new()
	var phase := 1.0 if frame == 1 else (-1.0 if frame == 2 else 0.0)
	_body(geometry, profile, phase)
	_head(geometry, profile)
	var mesh := geometry.finish()
	_meshes[key] = mesh
	return mesh


static func model_material() -> ShaderMaterial:
	if _material != null:
		return _material
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode cull_disabled, unshaded;
varying vec3 cloth_dye;
varying vec4 authored;
varying float facet_light;
void vertex() {
	cloth_dye = INSTANCE_CUSTOM.rgb;
	if (dot(cloth_dye, cloth_dye) < 0.0001) { cloth_dye = vec3(1.0); }
	authored = vec4(UV, UV2);
	vec3 scene_normal = normalize(mat3(MODEL_MATRIX) * NORMAL);
	facet_light = 0.66 + 0.43 * max(0.0, dot(scene_normal, normalize(vec3(0.37, 0.84, 0.42))));
}
void fragment() {
	vec3 tint = mix(vec3(0.47), clamp(cloth_dye, vec3(0.0), vec3(1.0)), 0.71);
	if (all(greaterThan(cloth_dye, vec3(0.999)))) { tint = vec3(1.0); }
	ALBEDO = mix(authored.rgb, authored.rgb * tint, clamp(authored.a, 0.0, 1.0)) * facet_light;
}
"""
	_material = ShaderMaterial.new()
	_material.shader = shader
	return _material
