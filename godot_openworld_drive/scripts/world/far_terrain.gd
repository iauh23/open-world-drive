class_name FarTerrain
extends Node3D
## Static background terrain: the whole map at one coarse resolution, plus a ring
## of distant peaks beyond the coast.
##
## The streamed chunks only reach about 1.5 km, so without this the world simply
## ends in a hard edge with sky behind it. This mesh is built once on a worker
## thread and never rebuilt, which costs nothing per frame and gives a horizon
## several kilometres out.
##
## The plate is laid a few metres below the analytic surface and its fragments
## are discarded inside `far_cull_radius`, so the streamed chunks own the near
## field and the two can never z-fight.

var spec: WorldSpec
var material: ShaderMaterial
var peaks_only := false

var _task := -1
var _holder := {}
var _built := false
var _verts := 0
var _build_ms := 0.0

func setup(p_spec: WorldSpec, p_material: ShaderMaterial, p_peaks_only: bool = false) -> void:
	spec = p_spec
	material = p_material
	peaks_only = p_peaks_only

func start() -> void:
	_holder = {}
	_task = WorkerThreadPool.add_task(_build.bind(_holder), false, "far_terrain")

func is_built() -> bool:
	return _built

func vert_count() -> int:
	return _verts

func build_ms() -> float:
	return _build_ms

## Tells the shader where the player is so the plate can be clipped away under
## the streamed chunks.
func set_focus(position: Vector3) -> void:
	if material != null:
		material.set_shader_parameter("focus_pos", position)

func _process(_delta: float) -> void:
	if _task < 0:
		return
	if not WorkerThreadPool.is_task_completed(_task):
		return
	WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1
	_apply()

# ---------------------------------------------------------------------- build

func _build(holder: Dictionary) -> void:
	var started := Time.get_ticks_usec()
	var sampler := spec.create_sampler()
	var plate := {"arrays": [], "verts": 0}
	if not peaks_only:
		plate = _build_plate(sampler)
	var peaks := _build_peaks()
	holder["plate"] = plate["arrays"]
	holder["peaks"] = peaks["arrays"]
	holder["verts"] = int(plate["verts"]) + int(peaks["verts"])
	holder["ms"] = float(Time.get_ticks_usec() - started) / 1000.0

func _build_plate(sampler: TerrainSampler) -> Dictionary:
	var extent: float = spec.half_size() + spec.far_pad
	var step: float = spec.far_step
	var cells: int = int(ceil(extent * 2.0 / step))
	var stride: int = cells + 1
	var count: int = stride * stride

	# Heights first: colours and normals both need the neighbourhood.
	var heights := PackedFloat32Array()
	heights.resize(count)
	for iz in stride:
		var wz := -extent + float(iz) * step
		var row := iz * stride
		for ix in stride:
			heights[row + ix] = sampler.height(-extent + float(ix) * step, wz)

	var verts := PackedVector3Array()
	verts.resize(count)
	var normals := PackedVector3Array()
	normals.resize(count)
	var colors := PackedColorArray()
	colors.resize(count)

	for iz in stride:
		var wz := -extent + float(iz) * step
		var row := iz * stride
		var up_row := maxi(iz - 1, 0) * stride
		var down_row := mini(iz + 1, stride - 1) * stride
		for ix in stride:
			var idx := row + ix
			var wx := -extent + float(ix) * step
			var h := heights[idx]
			verts[idx] = Vector3(wx, h - spec.far_step * 0.14, wz)
			var hl := heights[row + maxi(ix - 1, 0)]
			var hr := heights[row + mini(ix + 1, stride - 1)]
			var hd := heights[up_row + ix]
			var hu := heights[down_row + ix]
			var n := Vector3(hl - hr, 2.0 * step, hd - hu).normalized()
			normals[idx] = n
			colors[idx] = TerrainPalette.ground_color(sampler.climate(wx, wz), h, n, wx, wz)

	var indices := PackedInt32Array()
	indices.resize(cells * cells * 6)
	var w := 0
	for iz in cells:
		var row := iz * stride
		for ix in cells:
			var i0 := row + ix
			var i1 := i0 + 1
			var i2 := i0 + stride + 1
			var i3 := i0 + stride
			indices[w] = i0
			indices[w + 1] = i1
			indices[w + 2] = i2
			indices[w + 3] = i0
			indices[w + 4] = i2
			indices[w + 5] = i3
			w += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	return {"arrays": arrays, "verts": count}

## A ring of peaks beyond the coast. Sampled on a circle so the ring has no
## seam, and faded below sea level at both edges so it reads as a distant range
## rising out of the water rather than a wall.
func _build_peaks() -> Dictionary:
	var builder := MeshBuilder.new()
	var noise := FastNoiseLite.new()
	noise.seed = spec.world_seed + 4409
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.004
	noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	noise.fractal_octaves = 4

	var segments: int = spec.far_peak_segments
	var rings := 8
	var rows: Array = []
	for r in rings + 1:
		var u := float(r) / float(rings)
		var radius := lerpf(spec.far_peak_inner, spec.far_peak_outer, u)
		var arc := sin(PI * clampf(u, 0.0, 1.0))
		var row: Array = []
		for s in segments + 1:
			var angle := TAU * float(s) / float(segments)
			var cx := cos(angle)
			var cz := sin(angle)
			var ridge := noise.get_noise_2d(cx * 640.0, cz * 640.0)
			var peak := 0.22 + 0.78 * pow(clampf(ridge * 0.5 + 0.5, 0.0, 1.0), 1.5)
			var y: float = spec.far_peak_base + spec.far_peak_height * peak * pow(arc, 1.1)
			row.append(Vector3(cx * radius, y, cz * radius))
		rows.append(row)

	var rock_low := Color(0.34, 0.37, 0.43)
	var rock_high := Color(0.41, 0.41, 0.44)
	var snow := Color(0.90, 0.92, 0.96)
	for r in rings:
		var near: Array = rows[r]
		var far: Array = rows[r + 1]
		for s in segments:
			var p00: Vector3 = near[s]
			var p01: Vector3 = near[s + 1]
			var p10: Vector3 = far[s]
			var p11: Vector3 = far[s + 1]
			var n := (p01 - p00).cross(p10 - p00).normalized()
			if n.y < 0.0:
				n = -n
			var altitude := (p00.y + p01.y + p10.y + p11.y) * 0.25
			var color := rock_low.lerp(rock_high, smoothstep(0.0, 320.0, altitude))
			color = color.lerp(snow, smoothstep(520.0, 780.0, altitude))
			builder.add_quad(p00, p01, p11, p10, n, color)

	return {"arrays": builder.to_arrays(true, false), "verts": builder.vertex_count()}

# ---------------------------------------------------------------------- apply

func _apply() -> void:
	if _holder.is_empty():
		return
	if not peaks_only:
		_add_mesh("Background", _holder["plate"])
	_add_mesh("Horizon", _holder["peaks"])
	_built = true
	_verts = int(_holder["verts"])
	_build_ms = float(_holder["ms"])
	_holder = {}
	print("[far] %d verts background terrain + horizon, built in %.0f ms" % [_verts, _build_ms])

func _add_mesh(name: String, arrays: Array) -> void:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if material != null:
		mesh.surface_set_material(0, material)
	var instance := MeshInstance3D.new()
	instance.name = name
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(instance)
