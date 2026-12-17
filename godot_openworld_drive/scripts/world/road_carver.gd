class_name RoadCarver
extends RefCounted
## Shared cut-and-fill road corridor applied by the streamed terrain chunks
## (TerrainJob). FarTerrain's background plate is NOT carved — it samples the
## raw height function, so the carved shelf only exists where the car drives.

static func apply(heights: PackedFloat32Array, n: int, step: float, ox: float, oz: float,
		roads: RoadNetwork, spec: WorldSpec) -> PackedFloat32Array:
	var indices := roads.query_indices(ox, oz, ox + step * float(n - 1), oz + step * float(n - 1))
	if indices.is_empty():
		return heights
	var count := n * n
	var target := PackedFloat32Array()
	target.resize(count)
	var best := PackedFloat32Array()
	best.resize(count)
	best.fill(1.0e20)
	var inv_step := 1.0 / step
	var max_x := ox + step * float(n - 1)
	var max_z := oz + step * float(n - 1)
	var shelf: float = roads.shelf_radius
	var fade: float = roads.shelf_fade
	var grade: float = roads.shelf_grade
	var drop: float = spec.road_raise + 0.14
	for idx in indices:
		var p: Vector3 = roads.points[idx]
		var hw: float = roads.half_widths[idx]
		var radius := hw + shelf + fade
		if p.x < ox - radius or p.x > max_x + radius or p.z < oz - radius or p.z > max_z + radius:
			continue
		var rel_x := (p.x - ox) * inv_step
		var rel_z := (p.z - oz) * inv_step
		var span := radius * inv_step + 1.0
		var ix0 := maxi(0, floori(rel_x - span))
		var ix1 := mini(n - 1, ceili(rel_x + span))
		var iz0 := maxi(0, floori(rel_z - span))
		var iz1 := mini(n - 1, ceili(rel_z + span))
		var road_y := p.y - drop
		var radius_sq := radius * radius
		for iz in range(iz0, iz1 + 1):
			var dz := oz + float(iz) * step - p.z
			for ix in range(ix0, ix1 + 1):
				var dx := ox + float(ix) * step - p.x
				var d2 := dx * dx + dz * dz
				if d2 > radius_sq:
					continue
				var slot := iz * n + ix
				var d := sqrt(d2)
				if d >= best[slot]:
					continue
				best[slot] = d
				if d <= hw:
					target[slot] = road_y
					continue
				var allowed := (d - hw) * grade
				var carved := clampf(heights[slot], road_y - allowed, road_y + allowed)
				if d > shelf + hw:
					carved = lerpf(carved, heights[slot], smoothstep(shelf + hw, radius, d))
				target[slot] = carved
	for i in count:
		if best[i] < 1.0e19:
			heights[i] = target[i]
	return heights
