class_name TerrainJob
extends RefCounted
## One chunk of work, executed on a worker thread.
##
## Produces render arrays for the chunk surface (with skirts hiding LOD seams)
## and the scattered prop instances. Nothing here touches the scene tree, so it
## is safe to run off the main thread; the streamer builds the actual nodes.
##
## Mutation rule: packed arrays are only ever modified inside the function that
## created them. Anything that has to cross a function boundary is returned and
## re-assigned, which keeps the result identical regardless of calling
## convention.

const SKIRT_DEPTH := 16.0

var coord: Vector2i
var lod: int
var spec: WorldSpec
var roads: RoadNetwork
var sampler: TerrainSampler
var res: int

var result: Dictionary = {}
var duration_ms := 0.0

func _init(p_coord: Vector2i, p_lod: int, p_spec: WorldSpec, p_roads: RoadNetwork) -> void:
	coord = p_coord
	lod = p_lod
	spec = p_spec
	roads = p_roads
	sampler = p_spec.create_sampler()
	res = p_spec.resolution_for(p_lod)

func run() -> void:
	var started := Time.get_ticks_usec()
	var step := spec.chunk_size / float(res - 1)
	var ox := float(coord.x) * spec.chunk_size
	var oz := float(coord.y) * spec.chunk_size

	var heights := PackedFloat32Array()
	heights.resize(res * res)
	for iz in res:
		var wz := oz + float(iz) * step
		var row := iz * res
		for ix in res:
			var wx := ox + float(ix) * step
			heights[row + ix] = sampler.height(wx, wz)

	heights = RoadCarver.apply(heights, res, step, ox, oz, roads, spec)

	var mesh_data := _build_surface(heights, res, step, ox, oz)
	var batches := _scatter(heights, mesh_data["normals"], res, step, ox, oz)

	result = {
		"coord": coord,
		"lod": lod,
		"origin": Vector3(ox, 0.0, oz),
		"arrays": mesh_data["arrays"],
		"props": batches,
	}
	duration_ms = float(Time.get_ticks_usec() - started) / 1000.0

# ---------------------------------------------------------------------- surface

func _build_surface(heights: PackedFloat32Array, n: int, step: float, ox: float, oz: float) -> Dictionary:
	var verts := PackedVector3Array()
	verts.resize(n * n)
	var normals := PackedVector3Array()
	normals.resize(n * n)
	var colors := PackedColorArray()
	colors.resize(n * n)

	for iz in n:
		var row := iz * n
		var wz := oz + float(iz) * step
		for ix in n:
			var wx := ox + float(ix) * step
			var h := heights[row + ix]
			verts[row + ix] = Vector3(float(ix) * step, h, float(iz) * step)

			var hl := heights[row + maxi(ix - 1, 0)]
			var hr := heights[row + mini(ix + 1, n - 1)]
			var hd := heights[maxi(iz - 1, 0) * n + ix]
			var hu := heights[mini(iz + 1, n - 1) * n + ix]
			var normal := Vector3(hl - hr, 2.0 * step, hd - hu).normalized()
			normals[row + ix] = normal
			colors[row + ix] = TerrainPalette.ground_color(sampler.climate(wx, wz), h, normal, wx, wz)

	var indices := PackedInt32Array()
	for iz in n - 1:
		for ix in n - 1:
			var i0 := iz * n + ix
			var i1 := i0 + 1
			var i2 := i0 + n + 1
			var i3 := i0 + n
			indices.append(i0)
			indices.append(i1)
			indices.append(i2)
			indices.append(i0)
			indices.append(i2)
			indices.append(i3)

	# Merge the skirts, re-basing their indices onto the main vertex buffer.
	var skirt := _build_skirts(verts, n)
	var skirt_verts: PackedVector3Array = skirt["verts"]
	var skirt_normals: PackedVector3Array = skirt["normals"]
	var skirt_colors: PackedColorArray = skirt["colors"]
	var skirt_indices: PackedInt32Array = skirt["indices"]
	var offset := verts.size()
	verts.append_array(skirt_verts)
	normals.append_array(skirt_normals)
	colors.append_array(skirt_colors)
	for i in skirt_indices.size():
		indices.append(skirt_indices[i] + offset)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	return {"arrays": arrays, "normals": normals}

## Vertical rim around the chunk so neighbouring LODs never show sky through the
## cracks between their different resolutions. Returns fresh arrays; the caller
## merges them.
func _build_skirts(grid_verts: PackedVector3Array, n: int) -> Dictionary:
	var added_verts := PackedVector3Array()
	var added_normals := PackedVector3Array()
	var added_colors := PackedColorArray()
	var added_indices := PackedInt32Array()
	var down := Vector3(0.0, -SKIRT_DEPTH, 0.0)
	var edge_color := Color(0.30, 0.27, 0.24)

	for edge in 4:
		var normal := Vector3.FORWARD
		match edge:
			0:
				normal = Vector3.FORWARD
			1:
				normal = Vector3.BACK
			2:
				normal = Vector3.LEFT
			3:
				normal = Vector3.RIGHT

		for i in n - 1:
			var ia := 0
			var ib := 0
			match edge:
				0:
					ia = i
					ib = i + 1
				1:
					ia = (n - 1) * n + i
					ib = (n - 1) * n + i + 1
				2:
					ia = i * n
					ib = (i + 1) * n
				3:
					ia = i * n + n - 1
					ib = (i + 1) * n + n - 1

			var p0: Vector3 = grid_verts[ia]
			var p1: Vector3 = grid_verts[ib]
			var base := added_verts.size()
			added_verts.append(p0)
			added_verts.append(p1)
			added_verts.append(p0 + down)
			added_verts.append(p1 + down)
			for k in 4:
				added_normals.append(normal)
				added_colors.append(edge_color)

			# (base, base+1, base+3) then (base, base+3, base+2), each flipped
			# if the winding would face the wrong way.
			_append_tri(added_verts, added_indices, base, base + 1, base + 3, normal)
			_append_tri(added_verts, added_indices, base, base + 3, base + 2, normal)

	return {
		"verts": added_verts,
		"normals": added_normals,
		"colors": added_colors,
		"indices": added_indices,
	}

## Appends one triangle, flipping the winding so that the geometric normal
## points away from `normal` (Godot treats clockwise faces as front faces).
func _append_tri(
	verts: PackedVector3Array, indices: PackedInt32Array,
	a: int, b: int, c: int, normal: Vector3
) -> void:
	var pa := verts[a]
	var pb := verts[b]
	var pc := verts[c]
	if (pb - pa).cross(pc - pa).dot(normal) > 0.0:
		indices.append(a)
		indices.append(c)
		indices.append(b)
	else:
		indices.append(a)
		indices.append(b)
		indices.append(c)

func _ground_color(wx: float, wz: float, h: float, normal: Vector3) -> Color:
	return TerrainPalette.ground_color(sampler.climate(wx, wz), h, normal, wx, wz)

# ------------------------------------------------------------------------ props

func _scatter(
	heights: PackedFloat32Array, normals: PackedVector3Array,
	n: int, step: float, ox: float, oz: float
) -> Array:
	var rules := PropLibrary.scatter_rules()
	var batches: Array = []
	for rule in rules:
		if lod > int(rule["lod"]):
			continue
		var batch := PropBatch.new(rule["key"])
		var cell: float = rule["cell"]
		var chance: float = float(rule["chance"]) * _density_scale(rule["key"])
		var count := int(ceil(spec.chunk_size / cell))
		var off_x := int(round(ox / cell))
		var off_z := int(round(oz / cell))
		for gz in count:
			for gx in count:
				var seed_a := off_x + gx
				var seed_b := off_z + gz
				if _hash3(seed_a, seed_b, 11) > chance:
					continue
				var jx := (_hash3(seed_a, seed_b, 31) - 0.5) * cell * 0.85
				var jz := (_hash3(seed_a, seed_b, 47) - 0.5) * cell * 0.85
				var x := ox + (float(gx) + 0.5) * cell + jx
				var z := oz + (float(gz) + 0.5) * cell + jz
				if x < ox + 1.0 or x > ox + spec.chunk_size - 1.0:
					continue
				if z < oz + 1.0 or z > oz + spec.chunk_size - 1.0:
					continue

				var gxi := clampi(int((x - ox) / step), 0, n - 1)
				var gzi := clampi(int((z - oz) / step), 0, n - 1)
				var normal := normals[gzi * n + gxi]
				var slope := 1.0 - clampf(normal.y, 0.0, 1.0)
				if slope > float(rule["slope"]):
					continue

				var h := _sample_height(heights, n, step, ox, oz, x, z)
				if h < float(rule["min_h"]) or h > float(rule["max_h"]):
					continue

				var road_info := roads.nearest(x, z)
				if road_info["dist"] < float(road_info["half_width"]) + float(rule["road_clear"]):
					continue
				if rule.has("max_road_dist") and road_info["dist"] > float(rule["max_road_dist"]):
					continue

				# Biomes gate the density, so a pine forest thins out across the
				# border into steppe instead of stopping at a hard line.
				var weight := PropLibrary.biome_weight(
					rule, TerrainPalette.biome(sampler.climate(x, z), h, normal)
				)
				if weight <= 0.0:
					continue
				if _hash3(seed_a, seed_b, 97) > weight:
					continue

				batch.positions.append(Vector3(x - ox, h, z - oz))
				var yaw := _hash3(seed_a, seed_b, 59) * TAU
				if bool(rule.get("align_road", false)) and int(road_info["index"]) >= 0:
					var tangent: Vector3 = roads.tangents[int(road_info["index"])]
					yaw = atan2(-tangent.z, tangent.x)
				batch.yaws.append(yaw)
				batch.scales.append(
					lerpf(float(rule["scale_min"]), float(rule["scale_max"]), _hash3(seed_a, seed_b, 73))
				)
		batches.append(batch)
	return batches

func _density_scale(key: String) -> float:
	match key:
		"pine", "oak":
			return spec.tree_density
		"rock":
			return spec.rock_density
		"grass", "bush", "wildflower":
			return spec.grass_density
	return 1.0

func _sample_height(
	heights: PackedFloat32Array, n: int, step: float, ox: float, oz: float, x: float, z: float
) -> float:
	var fx := (x - ox) / step
	var fz := (z - oz) / step
	var x0 := clampi(floori(fx), 0, n - 2)
	var z0 := clampi(floori(fz), 0, n - 2)
	var tx := clampf(fx - float(x0), 0.0, 1.0)
	var tz := clampf(fz - float(z0), 0.0, 1.0)
	var i := z0 * n + x0
	var a := lerpf(heights[i], heights[i + 1], tx)
	var b := lerpf(heights[i + n], heights[i + n + 1], tx)
	return lerpf(a, b, tz)

## Deterministic 0..1 hash so placement is identical on every rebuild.
static func _hash3(a: int, b: int, c: int) -> float:
	var h := (a * 374761393 + b * 668265263 + c * 2246822519) & 0x7FFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7FFFFFFF
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / 16777215.0
