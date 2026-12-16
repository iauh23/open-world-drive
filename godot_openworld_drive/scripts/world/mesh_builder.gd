class_name MeshBuilder
extends RefCounted
## Small procedural mesh kit used for terrain, roads, props and the car body.
##
## Every triangle is auto-oriented: the caller supplies the intended outward
## normal and the builder flips the winding if it does not match. Godot renders
## clockwise triangles as front faces, so `cross(b - a, c - a)` must point
## *away* from the normal.

var verts := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()
var uvs := PackedVector2Array()
var indices := PackedInt32Array()

func clear() -> void:
	verts.clear()
	normals.clear()
	colors.clear()
	uvs.clear()
	indices.clear()

func vertex_count() -> int:
	return verts.size()

func add_vertex(p: Vector3, n: Vector3, c: Color, uv: Vector2 = Vector2.ZERO) -> int:
	verts.append(p)
	normals.append(n)
	colors.append(c)
	uvs.append(uv)
	return verts.size() - 1

func add_tri(
	p0: Vector3, p1: Vector3, p2: Vector3,
	normal: Vector3, color: Color,
	uv0: Vector2 = Vector2.ZERO, uv1: Vector2 = Vector2.ZERO, uv2: Vector2 = Vector2.ZERO
) -> void:
	# Front faces in Godot are clockwise, so a front-facing triangle has
	# cross(p1 - p0, p2 - p0) pointing opposite to the normal.
	if (p1 - p0).cross(p2 - p0).dot(normal) > 0.0:
		var swap := p1
		p1 = p2
		p2 = swap
		var swap_uv := uv1
		uv1 = uv2
		uv2 = swap_uv
	var base := verts.size()
	verts.append(p0)
	verts.append(p1)
	verts.append(p2)
	normals.append(normal)
	normals.append(normal)
	normals.append(normal)
	colors.append(color)
	colors.append(color)
	colors.append(color)
	uvs.append(uv0)
	uvs.append(uv1)
	uvs.append(uv2)
	indices.append(base)
	indices.append(base + 1)
	indices.append(base + 2)

func add_quad(
	p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3,
	normal: Vector3, color: Color,
	uv0: Vector2 = Vector2.ZERO, uv1: Vector2 = Vector2.ZERO,
	uv2: Vector2 = Vector2.ZERO, uv3: Vector2 = Vector2.ZERO
) -> void:
	# 4 vertices + 6 indices: the two triangles share the p0-p2 diagonal,
	# a third fewer vertices than emitting the triangles separately.
	var base := verts.size()
	verts.append(p0)
	verts.append(p1)
	verts.append(p2)
	verts.append(p3)
	normals.append(normal)
	normals.append(normal)
	normals.append(normal)
	normals.append(normal)
	colors.append(color)
	colors.append(color)
	colors.append(color)
	colors.append(color)
	uvs.append(uv0)
	uvs.append(uv1)
	uvs.append(uv2)
	uvs.append(uv3)
	# Same auto-orientation as add_tri: front faces are clockwise, so the
	# triangle is flipped when its cross product agrees with the normal.
	if (p1 - p0).cross(p2 - p0).dot(normal) > 0.0:
		indices.append(base)
		indices.append(base + 2)
		indices.append(base + 1)
	else:
		indices.append(base)
		indices.append(base + 1)
		indices.append(base + 2)
	if (p2 - p0).cross(p3 - p0).dot(normal) > 0.0:
		indices.append(base)
		indices.append(base + 3)
		indices.append(base + 2)
	else:
		indices.append(base)
		indices.append(base + 2)
		indices.append(base + 3)

func add_box(center: Vector3, size: Vector3, color: Color) -> void:
	var h := size * 0.5
	var p := [
		center + Vector3(-h.x, -h.y, -h.z),
		center + Vector3(h.x, -h.y, -h.z),
		center + Vector3(h.x, -h.y, h.z),
		center + Vector3(-h.x, -h.y, h.z),
		center + Vector3(-h.x, h.y, -h.z),
		center + Vector3(h.x, h.y, -h.z),
		center + Vector3(h.x, h.y, h.z),
		center + Vector3(-h.x, h.y, h.z),
	]
	add_quad(p[4], p[5], p[6], p[7], Vector3.UP, color)
	add_quad(p[3], p[2], p[1], p[0], Vector3.DOWN, color)
	add_quad(p[0], p[1], p[5], p[4], Vector3.FORWARD, color)
	add_quad(p[2], p[3], p[7], p[6], Vector3.BACK, color)
	add_quad(p[1], p[2], p[6], p[5], Vector3.RIGHT, color)
	add_quad(p[3], p[0], p[4], p[7], Vector3.LEFT, color)

func add_cylinder(
	base_center: Vector3, bottom_radius: float, top_radius: float,
	height: float, segments: int, color: Color
) -> void:
	segments = maxi(segments, 3)
	var top := base_center + Vector3(0, height, 0)
	for i in segments:
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		var b0 := base_center + d0 * bottom_radius
		var b1 := base_center + d1 * bottom_radius
		var t0 := top + d0 * top_radius
		var t1 := top + d1 * top_radius
		var mid_dir := (d0 + d1).normalized()
		var slope := (bottom_radius - top_radius) / maxf(height, 0.001)
		var side_normal := (mid_dir + Vector3.UP * slope).normalized()
		add_quad(b0, b1, t1, t0, side_normal, color)
		# Caps.
		add_tri(top, t0, t1, Vector3.UP, color)
		add_tri(base_center, b1, b0, Vector3.DOWN, color)

func add_cone(base_center: Vector3, radius: float, height: float, segments: int, color: Color) -> void:
	segments = maxi(segments, 3)
	var apex := base_center + Vector3(0, height, 0)
	for i in segments:
		var a0 := TAU * float(i) / float(segments)
		var a1 := TAU * float(i + 1) / float(segments)
		var d0 := Vector3(cos(a0), 0, sin(a0))
		var d1 := Vector3(cos(a1), 0, sin(a1))
		var b0 := base_center + d0 * radius
		var b1 := base_center + d1 * radius
		var mid := ((d0 + d1) * 0.5).normalized()
		var n := (mid + Vector3.UP * (radius / maxf(height, 0.001))).normalized()
		add_tri(b0, b1, apex, n, color)
		add_tri(base_center, b1, b0, Vector3.DOWN, color)

func add_sphere(center: Vector3, radius: float, rings: int, segments: int, color: Color) -> void:
	rings = maxi(rings, 2)
	segments = maxi(segments, 3)
	for r in rings:
		var v0 := float(r) / float(rings)
		var v1 := float(r + 1) / float(rings)
		var phi0 := PI * v0
		var phi1 := PI * v1
		for s in segments:
			var u0 := TAU * float(s) / float(segments)
			var u1 := TAU * float(s + 1) / float(segments)
			var p00 := center + Vector3(sin(phi0) * cos(u0), cos(phi0), sin(phi0) * sin(u0)) * radius
			var p01 := center + Vector3(sin(phi0) * cos(u1), cos(phi0), sin(phi0) * sin(u1)) * radius
			var p10 := center + Vector3(sin(phi1) * cos(u0), cos(phi1), sin(phi1) * sin(u0)) * radius
			var p11 := center + Vector3(sin(phi1) * cos(u1), cos(phi1), sin(phi1) * sin(u1)) * radius
			var n := (p00 - center).normalized()
			add_quad(p00, p01, p11, p10, n, color)

func apply_transform(xform: Transform3D) -> void:
	var basis := xform.basis
	for i in verts.size():
		verts[i] = xform * verts[i]
		normals[i] = (basis * normals[i]).normalized()

func to_arrays(use_color: bool = true, use_uv: bool = false) -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	if use_color:
		arrays[Mesh.ARRAY_COLOR] = colors
	if use_uv:
		arrays[Mesh.ARRAY_TEX_UV] = uvs
	return arrays

func to_mesh(use_color: bool = true, use_uv: bool = false) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if verts.is_empty():
		return mesh
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, to_arrays(use_color, use_uv))
	return mesh

static func shade(color: Color, factor: float) -> Color:
	return Color(
		clampf(color.r * factor, 0.0, 1.0),
		clampf(color.g * factor, 0.0, 1.0),
		clampf(color.b * factor, 0.0, 1.0),
		color.a
	)
