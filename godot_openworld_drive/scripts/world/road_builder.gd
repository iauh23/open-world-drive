class_name RoadBuilder
extends RefCounted
## Turns the sampled centreline into drivable geometry.
##
## Two surfaces are produced: the asphalt ribbon (with UVs so the shader can
## paint lane markings) and a gravel verge that hides the seam with the terrain.

const UV_SCALE := 8.0

static func build(network: RoadNetwork, spec: WorldSpec) -> Array:
	var n := network.points.size()
	if n < 3:
		return []

	var asphalt := MeshBuilder.new()
	var verge := MeshBuilder.new()
	var raise_y := spec.road_raise
	var shoulder := spec.road_shoulder
	var distance := 0.0

	for i in n:
		# Closing segment: the last sample of a loop points back at the loop's
		# first one, not at the first sample of the next loop.
		var j := network.next_sample(i)
		if network.loop_ids[i] != network.loop_ids[j]:
			distance = 0.0
			continue

		var a := _frame(network, i, raise_y)
		var b := _frame(network, j, raise_y)
		var pa: Vector3 = a["p"]
		var pb: Vector3 = b["p"]
		var seg := pa.distance_to(pb)
		var v0 := distance / UV_SCALE
		var v1 := (distance + seg) / UV_SCALE
		distance += seg

		var hw_a: float = network.half_widths[i]
		var hw_b: float = network.half_widths[j]
		var right_a: Vector3 = a["right"]
		var right_b: Vector3 = b["right"]
		var normal_a: Vector3 = a["n"]
		var normal_b: Vector3 = b["n"]

		var al: Vector3 = pa - right_a * hw_a
		var ar: Vector3 = pa + right_a * hw_a
		var bl: Vector3 = pb - right_b * hw_b
		var br: Vector3 = pb + right_b * hw_b

		var shade := 0.94 + 0.06 * sin(float(i) * 0.37)
		var color := Color(shade, shade, shade * 1.01)

		asphalt.add_quad(
			al, ar, br, bl, (normal_a + normal_b).normalized(), color,
			Vector2(0.0, v0), Vector2(1.0, v0), Vector2(1.0, v1), Vector2(0.0, v1)
		)

		# Gravel verges on both sides.
		var verge_color := Color(0.72, 0.68, 0.58)
		var al_out := al + right_a * shoulder - Vector3(0, 0.16, 0)
		var ar_out := ar - right_a * shoulder - Vector3(0, 0.16, 0)
		var bl_out := bl + right_b * shoulder - Vector3(0, 0.16, 0)
		var br_out := br - right_b * shoulder - Vector3(0, 0.16, 0)

		verge.add_quad(
			al_out, al, bl, bl_out, normal_a, verge_color,
			Vector2(0.0, v0), Vector2(1.0, v0), Vector2(1.0, v1), Vector2(0.0, v1)
		)
		verge.add_quad(
			ar, ar_out, br_out, br, normal_a, verge_color,
			Vector2(0.0, v0), Vector2(1.0, v0), Vector2(1.0, v1), Vector2(0.0, v1)
		)

	var surfaces: Array = []
	if asphalt.vertex_count() > 0:
		surfaces.append({"arrays": asphalt.to_arrays(true, true), "kind": "asphalt"})
	if verge.vertex_count() > 0:
		surfaces.append({"arrays": verge.to_arrays(true, true), "kind": "verge"})
	return surfaces

static func _frame(network: RoadNetwork, i: int, raise_y: float) -> Dictionary:
	var p: Vector3 = network.points[i] + Vector3(0.0, raise_y, 0.0)
	var t: Vector3 = network.tangents[i]
	var right := t.cross(Vector3.UP).normalized()
	if right.length_squared() < 0.5:
		right = Vector3.RIGHT
	var bank: float = network.bank_angles[i]
	var banked_right := (right * cos(bank) + Vector3.UP * sin(bank)).normalized()
	var normal := banked_right.cross(t).normalized()
	return {"p": p, "t": t, "right": banked_right, "n": normal}
