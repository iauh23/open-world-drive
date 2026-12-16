class_name RoadNetwork
extends RefCounted
## Deterministic road network plus a spatial hash for fast distance queries.
##
## Roads are built as closed Catmull-Rom loops whose height comes from a heavily
## smoothed sample of the terrain field. The terrain is then blended *towards*
## the road, so the driving surface is always flat across its width while the
## surrounding hills still roll naturally.
##
## Everything here is read-only after `build()`, which makes it safe to query
## from several worker threads at once.

const GRID_CELL := 48.0

var points := PackedVector3Array()
var tangents := PackedVector3Array()
var bank_angles := PackedFloat32Array()
var half_widths := PackedFloat32Array()
var loop_ids := PackedInt32Array()

var total_length := 0.0
var bounds := Rect2()
var sea_level := 0.0
var blend_radius := 36.0
## Cut-and-fill shelf: graded width, gradient (as a slope ratio) and fade length.
var shelf_radius := 62.0
var shelf_grade := 0.445
var shelf_fade := 46.0
var max_bank := 0.12

var _grid := {}
var _max_half_width := 4.0
var start_index := 0
var _next := PackedInt32Array()
var _prev := PackedInt32Array()

# ---------------------------------------------------------------- construction

func build(sampler: TerrainSampler, spec: WorldSpec) -> void:
	points.clear()
	tangents.clear()
	bank_angles.clear()
	half_widths.clear()
	loop_ids.clear()
	_grid.clear()
	sea_level = spec.sea_level
	blend_radius = spec.road_shelf + spec.road_shelf_fade
	shelf_radius = spec.road_shelf
	shelf_grade = tan(deg_to_rad(clampf(spec.road_shelf_degrees, 5.0, 45.0)))
	shelf_fade = spec.road_shelf_fade
	max_bank = deg_to_rad(spec.max_bank_degrees)
	_max_half_width = spec.road_width * 0.5
	bounds = Rect2()

	# Two non-intersecting loops: a wide outer ring and a tighter inner ring.
	_add_loop(sampler, spec, spec.world_size * 0.335, 0.26, 34, 0)
	_add_loop(sampler, spec, spec.world_size * 0.170, 0.34, 26, 1)

	_compute_frames()
	_build_grid()
	_build_bounds()

func _add_loop(
	sampler: TerrainSampler,
	spec: WorldSpec,
	base_radius: float,
	wobble: float,
	segments: int,
	loop_id: int
) -> void:
	var ctrl := PackedVector3Array()
	for i in segments:
		var a := TAU * float(i) / float(segments)
		var r := base_radius * (
			1.0
			+ sin(a * 3.0 + float(loop_id) * 1.7) * wobble * 0.55
			+ sin(a * 5.0 + 2.1) * wobble * 0.30
		)
		var x := cos(a) * r
		var z := sin(a) * r
		var y := maxf(sampler.height(x, z), sampler.sea_level + 5.0)
		ctrl.append(Vector3(x, y, z))

	# Catmull-Rom through the control points, closed.
	var dense := PackedVector3Array()
	var steps_per_segment := 22
	for i in ctrl.size():
		var p0 := ctrl[(i - 1 + ctrl.size()) % ctrl.size()]
		var p1 := ctrl[i]
		var p2 := ctrl[(i + 1) % ctrl.size()]
		var p3 := ctrl[(i + 2) % ctrl.size()]
		for s in steps_per_segment:
			var t := float(s) / float(steps_per_segment)
			dense.append(_catmull(p0, p1, p2, p3, t))

	_smooth_heights(dense, sampler, 8)
	_smooth_heights(dense, sampler, 5)

	var loop_points := _resample(dense, spec.road_sample_step)
	if loop_points.is_empty():
		return

	var base_index := points.size()
	points.append_array(loop_points)
	for i in loop_points.size():
		half_widths.append(spec.road_width * 0.5)
		loop_ids.append(loop_id)

func _catmull(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * (
		(2.0 * p1)
		+ (-p0 + p2) * t
		+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
		+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
	)

## Circular moving average over the Y component: gives roads gentle grades and
## removes the noise-driven bumps that would otherwise make every curve a jump.
func _smooth_heights(dense: PackedVector3Array, sampler: TerrainSampler, window: int) -> void:
	var n := dense.size()
	if n == 0:
		return
	var smoothed := PackedFloat32Array()
	smoothed.resize(n)
	for i in n:
		var acc := 0.0
		for k in range(-window, window + 1):
			acc += dense[(i + k + n) % n].y
		smoothed[i] = acc / float(window * 2 + 1)
	for i in n:
		# Never dive under the water plane.
		var y := maxf(smoothed[i], sampler.sea_level + 4.0)
		dense[i] = Vector3(dense[i].x, y, dense[i].z)

func _resample(dense: PackedVector3Array, step: float) -> PackedVector3Array:
	var n := dense.size()
	if n < 2:
		return PackedVector3Array()
	var cumulative := PackedFloat32Array()
	cumulative.resize(n + 1)
	cumulative[0] = 0.0
	for i in n:
		cumulative[i + 1] = cumulative[i] + dense[i].distance_to(dense[(i + 1) % n])
	var total := cumulative[n]
	if total < step * 4.0:
		return PackedVector3Array()

	var count := int(round(total / step))
	var out := PackedVector3Array()
	out.resize(count)
	var cursor := 0
	for i in count:
		var target := float(i) * total / float(count)
		while cursor < n - 1 and cumulative[cursor + 1] < target:
			cursor += 1
		var seg_len := maxf(cumulative[cursor + 1] - cumulative[cursor], 0.0001)
		var t := (target - cumulative[cursor]) / seg_len
		var a := dense[cursor]
		var b := dense[(cursor + 1) % n]
		out[i] = a.lerp(b, clampf(t, 0.0, 1.0))
	return out

func _compute_frames() -> void:
	var n := points.size()
	tangents.resize(n)
	bank_angles.resize(n)
	if n < 3:
		return
	_build_loop_links()
	for i in n:
		tangents[i] = (points[_next[i]] - points[_prev[i]]).normalized()

	var raw := PackedFloat32Array()
	raw.resize(n)
	var v_ref := 24.0
	for i in n:
		var t_prev := tangents[_prev[i]]
		var t_next := tangents[_next[i]]
		var turn := t_prev.signed_angle_to(t_next, Vector3.UP)
		var curvature := turn / 4.8
		var bank := atan(clampf(v_ref * v_ref * curvature / 9.81, -0.65, 0.65)) * 0.8
		raw[i] = clampf(bank, -max_bank, max_bank)

	# Smooth the banking so it eases in and out of corners. The smoothing window
	# has to wrap inside a single loop: letting it bleed into the next loop
	# dragged the banking sideways and twisted the ribbon at the seam.
	var window := 6
	for run in loop_runs():
		var start: int = run[0]
		var length: int = run[1]
		for k in length:
			var acc := 0.0
			for o in range(-window, window + 1):
				acc += raw[start + posmod(k + o, length)]
			bank_angles[start + k] = acc / float(window * 2 + 1)

## Contiguous [start, length] runs of samples that belong to the same loop.
## The generated loops are stored back to back, so the ring index must not be
## allowed to wrap across a loop boundary.
func loop_runs() -> Array:
	var runs: Array = []
	var n := points.size()
	if n == 0:
		return runs
	var start := 0
	for i in range(1, n + 1):
		if i < n and loop_ids[i] == loop_ids[start]:
			continue
		runs.append([start, i - start])
		start = i
	return runs

## Next sample inside the same loop, wrapping at that loop's own seam.
func next_sample(i: int) -> int:
	if i < 0 or i >= _next.size():
		return i
	return _next[i]

func _build_loop_links() -> void:
	var n := points.size()
	_next.resize(n)
	_prev.resize(n)
	for run in loop_runs():
		var start: int = run[0]
		var length: int = run[1]
		for k in length:
			_next[start + k] = start + posmod(k + 1, length)
			_prev[start + k] = start + posmod(k - 1, length)

func _build_grid() -> void:
	for i in points.size():
		var p := points[i]
		var key := Vector2i(floori(p.x / GRID_CELL), floori(p.z / GRID_CELL))
		if _grid.has(key):
			_grid[key].append(i)
		else:
			_grid[key] = [i]

func _build_bounds() -> void:
	if points.is_empty():
		return
	var min_p := points[0]
	var max_p := points[0]
	for p in points:
		min_p.x = minf(min_p.x, p.x)
		min_p.z = minf(min_p.z, p.z)
		max_p.x = maxf(max_p.x, p.x)
		max_p.z = maxf(max_p.z, p.z)
	bounds = Rect2(Vector2(min_p.x, min_p.z), Vector2(max_p.x - min_p.x, max_p.z - min_p.z))
	total_length = 0.0
	for i in points.size():
		total_length += points[i].distance_to(points[(i + 1) % points.size()])

# ---------------------------------------------------------------------- queries

## Closest centreline sample to a world XZ position.
func nearest(x: float, z: float) -> Dictionary:
	var cell := Vector2i(floori(x / GRID_CELL), floori(z / GRID_CELL))
	var best := 1e20
	var best_index := -1
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var key := Vector2i(cell.x + dx, cell.y + dz)
			if not _grid.has(key):
				continue
			for idx in _grid[key]:
				var p: Vector3 = points[idx]
				var ddx := p.x - x
				var ddz := p.z - z
				var d2 := ddx * ddx + ddz * ddz
				if d2 < best:
					best = d2
					best_index = idx
	if best_index < 0:
		return {"dist": 1e9, "half_width": 0.0, "y": 0.0, "index": -1, "inside": false}
	var dist := sqrt(best)
	return {
		"dist": dist,
		"half_width": half_widths[best_index],
		"y": points[best_index].y,
		"index": best_index,
		"inside": dist <= half_widths[best_index],
	}

## Collects the centreline samples whose influence radius overlaps the given
## world-space rectangle. Terrain jobs do the blending themselves so no packed
## array ever crosses a function boundary.
func query_indices(min_x: float, min_z: float, max_x: float, max_z: float) -> PackedInt32Array:
	var out := PackedInt32Array()
	if points.is_empty():
		return out
	var reach := _max_half_width + blend_radius
	var c0 := Vector2i(floori((min_x - reach) / GRID_CELL), floori((min_z - reach) / GRID_CELL))
	var c1 := Vector2i(floori((max_x + reach) / GRID_CELL), floori((max_z + reach) / GRID_CELL))
	var seen := {}
	for cz in range(c0.y, c1.y + 1):
		for cx in range(c0.x, c1.x + 1):
			var key := Vector2i(cx, cz)
			if not _grid.has(key):
				continue
			for idx in _grid[key]:
				if seen.has(idx):
					continue
				seen[idx] = true
				var p: Vector3 = points[idx]
				var radius: float = half_widths[idx] + blend_radius
				if p.x < min_x - radius or p.x > max_x + radius:
					continue
				if p.z < min_z - radius or p.z > max_z + radius:
					continue
				out.append(idx)
	return out

# --------------------------------------------------------------------- helpers

## Picks the flattest, straightest stretch of road for the starting grid. Sample
## 0 landed on a 10 degree grade, and an automatic car left alone there rolled
## away on its own before the player touched a key.
func choose_start() -> void:
	start_index = 0
	var n := points.size()
	if n < 64:
		return
	var best := 1.0e20
	for i in n:
		var tangent: Vector3 = tangents[i]
		var bend := 0.0
		for k in range(2, 12, 3):
			var ahead: Vector3 = tangents[(i + k) % n]
			var behind: Vector3 = tangents[(i - k + n) % n]
			bend = maxf(bend, tangent.angle_to(ahead))
			bend = maxf(bend, tangent.angle_to(behind))
		# Flatness dominates; the small index term keeps the start near the
		# beginning of the first loop instead of hunting the whole network.
		var cost := absf(tangent.y) * 4.0 + bend * 0.5 + float(i) / float(n) * 0.02
		if cost < best:
			best = cost
			start_index = i
	print("[roads] start sample %d of %d, grade %.1f deg" % [
		start_index, n, rad_to_deg(asin(clampf(tangents[start_index].y, -1.0, 1.0)))])

func start_transform() -> Transform3D:
	if points.is_empty():
		return Transform3D.IDENTITY
	var i := clampi(start_index, 0, points.size() - 1)
	var t: Vector3 = tangents[i]
	var yaw := atan2(-t.x, -t.z)
	return Transform3D(Basis(Vector3.UP, yaw), points[i])

## Yaw-aligned transform at a fraction of the total length (0..1).
func transform_at(fraction: float) -> Transform3D:
	if points.is_empty():
		return Transform3D.IDENTITY
	var idx := clampi(int(fraction * points.size()), 0, points.size() - 1)
	var t := tangents[idx]
	var yaw := atan2(-t.x, -t.z)
	return Transform3D(Basis(Vector3.UP, yaw), points[idx])
