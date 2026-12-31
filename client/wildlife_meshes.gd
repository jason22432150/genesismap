extends RefCounted
## Four original, opaque, joint-tagged low-poly animals. +Z is forward.
const Props = preload("res://object_meshes.gd")
const SPECIES := ["rabbit","deer","boar","fish"]
static var _cache := {}

class Builder:
	var g := Props.Surface.new()
	var joints := PackedColorArray()
	var joint := Color(0,0,0,0)

	func _flush() -> void:
		while joints.size() < g.vertices.size():
			joints.append(joint)

	func part(index: int, pivot := Vector3.ZERO) -> void:
		_flush()
		joint = Color(float(index), pivot.x, pivot.y, pivot.z)

	func ball(center: Vector3, radius: Vector3, tint: Color) -> void:
		# Faceted ellipsoid: two six-sided cross-sections, pointed end caps.
		var a := PackedVector3Array()
		var b := PackedVector3Array()
		for i in 6:
			var theta := TAU*float(i)/6.0
			var off := Vector3(cos(theta)*radius.x,sin(theta)*radius.y,0)
			a.append(center+off+Vector3(0,0,-radius.z*0.52))
			b.append(center+off+Vector3(0,0,radius.z*0.52))
		var rear := center-Vector3(0,0,radius.z)
		var front := center+Vector3(0,0,radius.z)
		for i in 6:
			var j := (i+1)%6
			var outward := (a[i]+a[j])*0.5-center
			g.quad(a[i],a[j],b[j],b[i],tint.darkened(0.04*float(i%3)),outward)
			g.triangle(rear,a[j],a[i],tint.darkened(0.12),outward-Vector3.BACK)
			g.triangle(front,b[i],b[j],tint.lightened(0.05),outward+Vector3.BACK)

	func limb(from: Vector3, to: Vector3, wide: float, narrow: float, tint: Color) -> void:
		g.cylinder(from,to,wide,narrow,5,tint)

	func finish() -> ArrayMesh:
		_flush()
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		tool.set_custom_format(0,SurfaceTool.CUSTOM_RGBA_FLOAT)
		for i in g.vertices.size():
			tool.set_normal(g.normals[i])
			# Compatibility renderer can zero vertex COLOR on a custom-data
			# MultiMesh. Pigment follows the same explicit UV path as residents.
			var dye: Color = g.colors[i]
			tool.set_uv(Vector2(dye.r,dye.g))
			tool.set_uv2(Vector2(dye.b,0.0))
			tool.set_custom(0,joints[i])
			tool.add_vertex(g.vertices[i])
		var mesh := tool.commit()
		mesh.custom_aabb = mesh.get_aabb().grow(0.35)
		return mesh

static func mesh_for(species: String) -> ArrayMesh:
	if _cache.has(species):
		return _cache[species]
	if species not in SPECIES:
		return null
	var b := Builder.new()
	match species:
		"rabbit": _rabbit(b)
		"deer": _deer(b)
		"boar": _boar(b)
		"fish": _fish(b)
	var mesh := b.finish()
	_cache[species] = mesh
	return mesh

static func _eyes(b: Builder, p: Vector3, gap: float, size: float) -> void:
	for side in [-1.0,1.0]:
		b.ball(p+Vector3(gap*side,0,0),Vector3(size,size,size),Color("#282725"))

static func _legs(b: Builder, y: float, sx: float, z: float, radius: float, tint: Color, long_leg: bool) -> void:
	var index := 1
	for end in [-1.0,1.0]:
		for side in [-1.0,1.0]:
			var hip := Vector3(sx*side,y,z*end)
			var knee := Vector3(sx*side,y*0.48,z*end-(0.045 if long_leg else 0.015)*end)
			var foot := Vector3(sx*side,0.025,z*end+0.027)
			b.part(index,hip)
			b.limb(hip,knee,radius,radius*0.68,tint)
			b.limb(knee,foot,radius*0.66,radius*0.48,tint.darkened(0.12))
			b.ball(foot+Vector3(0,0.012,0.015),Vector3(radius*0.68,0.034,radius*0.96),Color("#59443b"))
			index+=1
	b.part(0)

static func _rabbit(b: Builder) -> void:
	var fur := Color("#c6a47b")
	b.ball(Vector3(0,0.19,-0.06),Vector3(0.15,0.16,0.23),fur)
	b.ball(Vector3(0,0.24,0.15),Vector3(0.115,0.115,0.15),fur.lightened(0.07))
	b.ball(Vector3(0,0.17,-0.28),Vector3(0.068,0.07,0.067),Color("#e4d8b9"))
	for s in [-1.0,1.0]:
		var root := Vector3(s*0.055,0.31,0.13)
		b.limb(root,root+Vector3(s*0.025,0.22,-0.045),0.047,0.018,fur)
		b.limb(root+Vector3(0,0.035,0.036),root+Vector3(s*0.02,0.18,-0.005),0.024,0.010,Color("#d6a58e"))
	_eyes(b,Vector3(0,0.26,0.23),0.089,0.025)
	b.ball(Vector3(0,0.22,0.29),Vector3(0.025,0.025,0.019),Color("#855b56"))
	_legs(b,0.12,0.095,0.13,0.04,fur,false)

static func _deer(b: Builder) -> void:
	var fur := Color("#aa7247")
	b.ball(Vector3(0,0.52,-0.04),Vector3(0.18,0.205,0.45),fur)
	b.limb(Vector3(0,0.54,0.25),Vector3(0,0.79,0.37),0.139,0.085,fur)
	b.ball(Vector3(0,0.81,0.40),Vector3(0.105,0.11,0.163),fur.lightened(0.05))
	b.ball(Vector3(0,0.765,0.55),Vector3(0.072,0.054,0.09),Color("#d5ae83"))
	b.ball(Vector3(0,0.765,0.625),Vector3(0.039,0.035,0.024),Color("#40382e"))
	b.ball(Vector3(0,0.55,-0.47),Vector3(0.072,0.07,0.12),Color("#e5d7bb"))
	for s in [-1.0,1.0]:
		b.limb(Vector3(s*0.08,0.85,0.38),Vector3(s*0.19,0.90,0.34),0.045,0.014,fur)
		var root := Vector3(s*0.056,0.89,0.40)
		var fork := Vector3(s*0.15,1.09,0.32)
		b.limb(root,fork,0.027,0.019,Color("#d4bb87"))
		b.limb(fork,Vector3(s*0.19,1.22,0.29),0.019,0.004,Color("#d4bb87"))
		b.limb(fork,Vector3(s*0.13,1.16,0.43),0.014,0.004,Color("#d4bb87"))
	_eyes(b,Vector3(0,0.84,0.49),0.086,0.022)
	_legs(b,0.43,0.12,0.28,0.054,fur,true)

static func _boar(b: Builder) -> void:
	var hide := Color("#70605a")
	b.ball(Vector3(0,0.39,-0.02),Vector3(0.245,0.25,0.43),hide)
	b.ball(Vector3(0,0.35,0.31),Vector3(0.19,0.175,0.24),hide.darkened(0.09))
	b.ball(Vector3(0,0.30,0.50),Vector3(0.125,0.085,0.12),Color("#ad8675"))
	for s in [-1.0,1.0]:
		b.limb(Vector3(s*0.12,0.48,0.36),Vector3(s*0.18,0.63,0.30),0.046,0.008,hide)
		b.limb(Vector3(s*0.105,0.265,0.46),Vector3(s*0.17,0.36,0.50),0.022,0.004,Color("#dfd2ae"))
	b.limb(Vector3(0,0.43,-0.42),Vector3(0,0.47,-0.56),0.024,0.012,hide)
	_eyes(b,Vector3(0,0.42,0.43),0.15,0.023)
	_legs(b,0.24,0.14,0.25,0.06,hide,false)

static func _fish(b: Builder) -> void:
	var fin := Color("#648fb0")
	var scale := Color("#82aab7")
	b.ball(Vector3(0,0.16,0.01),Vector3(0.09,0.14,0.27),scale)
	b.ball(Vector3(0,0.17,0.18),Vector3(0.082,0.103,0.13),scale.lightened(0.12))
	b.g.triangle(Vector3(0,0.26,-0.07),Vector3(0,0.38,-0.14),Vector3(0,0.245,0.11),fin,Vector3.RIGHT)
	for s in [-1.0,1.0]:
		b.g.triangle(Vector3(s*0.07,0.14,0.08),Vector3(s*0.21,0.075,-0.05),Vector3(s*0.08,0.13,-0.10),fin,Vector3.UP)
	_eyes(b,Vector3(0,0.20,0.24),0.067,0.021)
	b.part(5,Vector3(0,0.16,-0.20))
	b.limb(Vector3(0,0.16,-0.18),Vector3(0,0.16,-0.31),0.06,0.035,scale)
	b.g.triangle(Vector3(0,0.16,-0.29),Vector3(0,0.32,-0.48),Vector3(0,0.16,-0.40),fin,Vector3.RIGHT)
	b.g.triangle(Vector3(0,0.16,-0.29),Vector3(0,0.16,-0.40),Vector3(0,0.015,-0.48),fin,Vector3.RIGHT)
	b.part(0)
