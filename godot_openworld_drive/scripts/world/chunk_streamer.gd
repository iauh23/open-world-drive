class_name ChunkStreamer
extends Node3D
## Streaming manager: keeps a ring of terrain chunks around the player alive,
## generates them on worker threads and frees what falls behind.
##
## Chunk content is a pure function of the seed, so nothing needs to be saved:
## a chunk can be thrown away and rebuilt byte-for-byte identical later.

var spec: WorldSpec
var roads: RoadNetwork
var target: Node3D
var prop_library: PropLibrary
var terrain_material: ShaderMaterial

var budget_tasks := 2
var budget_commits := 2
var collision_radius := 2
var spawn_props := true

var _chunks := {}
var _lod_of := {}
var _pending := {}
var _queue: Array = []
var _finished: Array = []
var _center := Vector2i(-999999, -999999)
var _generated := 0
var _build_ms_total := 0.0
var _build_count := 0
var _broken_props: Dictionary = {}
var _last_break_check_position := Vector3.ZERO
var _has_break_check_position := false
var _fence_debris_material: StandardMaterial3D
var _bush_leaf_mesh: SphereMesh
var _bush_leaf_material: StandardMaterial3D
var _obstacle_bodies: Dictionary = {}
var _obstacle_sync_timer := 0.0
var _last_obstacle_sync_position := Vector3.ZERO

func setup(
	p_spec: WorldSpec, p_roads: RoadNetwork, p_target: Node3D,
	p_props: PropLibrary, p_material: ShaderMaterial
) -> void:
	spec = p_spec
	roads = p_roads
	target = p_target
	prop_library = p_props
	terrain_material = p_material

func _process(_delta: float) -> void:
	if spec == null or roads == null or not is_instance_valid(target):
		return

	var coord := chunk_of(target.global_position)
	if coord != _center:
		_center = coord
		_refresh_queue()

	_dispatch()
	_commit()
	_unload()
	_ensure_near_collision()
	_obstacle_sync_timer += _delta
	if _obstacle_sync_timer >= 0.25 or _last_obstacle_sync_position.distance_to(target.global_position) > 6.0:
		_obstacle_sync_timer = 0.0
		_sync_obstacle_colliders()
	_check_breakable_props()

# ------------------------------------------------------------------ public API

func chunk_of(pos: Vector3) -> Vector2i:
	# int(floor(...)), not floori(): floori() clips at i32 range and
	# returns a garbage index once a chunk coord went deeply negative.
	return Vector2i(
		int(floor(pos.x / spec.chunk_size)),
		int(floor(pos.z / spec.chunk_size))
	)

## Blocks until the square of chunks around `pos` exists. Used at spawn so the
## car never starts on thin air.
func prime(pos: Vector3, radius: int) -> void:
	var center := chunk_of(pos)
	for dz in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var coord := Vector2i(center.x + dx, center.y + dz)
			if not _chunks.has(coord):
				_build_now(coord, 0)
			_attach_collision(coord)

func stats() -> Dictionary:
	var instances := 0
	for coord in _chunks:
		var node: Node3D = _chunks[coord]
		for child in node.get_children():
			if child is MultiMeshInstance3D and child.multimesh != null:
				instances += child.multimesh.instance_count
	return {
		"chunks": _chunks.size(),
		"pending": _pending.size(),
		"queue": _queue.size(),
		"instances": instances,
		"generated": _generated,
		"avg_ms": _build_ms_total / maxf(float(_build_count), 1.0),
	}

func loaded_chunks() -> int:
	return _chunks.size()

# --------------------------------------------------------------------- queue

func _refresh_queue() -> void:
	_queue.clear()
	var r: int = spec.view_radius
	for dz in range(-r, r + 1):
		for dx in range(-r, r + 1):
			if dx * dx + dz * dz > r * r + r:
				continue
			var coord := Vector2i(_center.x + dx, _center.y + dz)
			_enqueue(coord)

	# Upgrade chunks that got closer and no longer match their LOD.
	for coord in _lod_of.keys():
		if _pending.has(coord):
			continue
		var wanted := _lod_for(coord)
		if wanted < int(_lod_of[coord]):
			_enqueue(coord)

	_queue.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a["dist"] < b["dist"]
	)

func _enqueue(coord: Vector2i) -> void:
	if _pending.has(coord):
		return
	var lod := _lod_for(coord)
	var dist := _distance_to(coord)
	if _chunks.has(coord):
		if lod >= int(_lod_of[coord]):
			return
		_queue.append({"coord": coord, "dist": dist, "lod": lod, "rebuild": true})
		return
	_queue.append({"coord": coord, "dist": dist, "lod": lod, "rebuild": false})

func _lod_for(coord: Vector2i) -> int:
	var chebyshev: int = maxi(absi(coord.x - _center.x), absi(coord.y - _center.y))
	if chebyshev <= collision_radius + 1:
		return 0
	var dist := _distance_to(coord)
	for i in spec.lod_distances.size():
		if dist < spec.lod_distances[i]:
			return i
	return maxi(spec.lod_distances.size() - 1, 0)

func _distance_to(coord: Vector2i) -> float:
	var tp := target.global_position
	var cx := (float(coord.x) + 0.5) * spec.chunk_size
	var cz := (float(coord.y) + 0.5) * spec.chunk_size
	return Vector2(cx - tp.x, cz - tp.z).length()

# ------------------------------------------------------------------ dispatch

func _dispatch() -> void:
	var dispatched := 0
	while dispatched < budget_tasks and not _queue.is_empty():
		var entry: Dictionary = _queue.pop_front()
		var coord: Vector2i = entry["coord"]
		if _pending.has(coord):
			continue
		var lod: int = entry["lod"]
		if _chunks.has(coord) and not entry["rebuild"]:
			continue
		var job := TerrainJob.new(coord, lod, spec, roads)
		var task_id := WorkerThreadPool.add_task(job.run, false, "terrain_chunk")
		_pending[coord] = {
			"task": task_id,
			"job": job,
			"lod": lod,
			"rebuild": entry["rebuild"],
		}
		dispatched += 1

func _commit() -> void:
	# Move completed worker tasks into the ready pool.
	var finished: Array = []
	for coord in _pending:
		var rec: Dictionary = _pending[coord]
		if WorkerThreadPool.is_task_completed(rec["task"]):
			finished.append(coord)
	finished.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return _distance_to(a) < _distance_to(b)
	)
	for coord in finished:
		var rec: Dictionary = _pending[coord]
		_pending.erase(coord)
		WorkerThreadPool.wait_for_task_completion(rec["task"])
		_finished.append({"coord": coord, "lod": rec["lod"], "job": rec["job"]})

	# Build the GPU resources for a couple of them per frame to avoid hitches.
	var commits := 0
	while not _finished.is_empty() and commits < budget_commits:
		var item: Dictionary = _finished.pop_front()
		var coord: Vector2i = item["coord"]
		if _distance_to(coord) > float(spec.unload_radius) * spec.chunk_size:
			continue
		_apply(item["job"], item["lod"])
		commits += 1

func _build_now(coord: Vector2i, lod: int) -> void:
	var job := TerrainJob.new(coord, lod, spec, roads)
	job.run()
	_apply(job, lod)

func _apply(job: TerrainJob, lod: int) -> void:
	var data: Dictionary = job.result
	if data.is_empty():
		return
	var coord: Vector2i = data["coord"]
	if _chunks.has(coord):
		var old: Node3D = _chunks[coord]
		_chunks.erase(coord)
		old.queue_free()

	var node := Node3D.new()
	node.name = "Chunk_%d_%d" % [coord.x, coord.y]
	node.position = data["origin"]
	add_child(node)

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, data["arrays"])
	if terrain_material != null:
		mesh.surface_set_material(0, terrain_material)
	var instance := MeshInstance3D.new()
	instance.name = "Surface"
	instance.mesh = mesh
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	node.add_child(instance)

	for batch in data["props"]:
		if not spawn_props:
			break
		if batch.size() == 0:
			continue
		var prop_mesh := prop_library.get_mesh(batch.key)
		if prop_mesh == null:
			continue
		var instance_transforms: Array[Transform3D] = []
		for i in batch.size():
			var world_pos: Vector3 = data["origin"] + batch.positions[i]
			if _broken_props.has(_breakable_key(batch.key, world_pos)):
				continue
			var yaw: float = batch.yaws[i]
			var scale_factor: float = batch.scales[i]
			var basis := Basis(Vector3.UP, yaw).scaled(Vector3.ONE * scale_factor)
			instance_transforms.append(Transform3D(basis, batch.positions[i]))
		if instance_transforms.is_empty():
			continue
		var multimesh := MultiMesh.new()
		multimesh.transform_format = MultiMesh.TRANSFORM_3D
		multimesh.mesh = prop_mesh
		multimesh.instance_count = instance_transforms.size()
		for i in instance_transforms.size():
			multimesh.set_instance_transform(i, instance_transforms[i])
		var mm_instance := MultiMeshInstance3D.new()
		mm_instance.name = "Props_" + batch.key
		mm_instance.set_meta("prop_key", batch.key)
		mm_instance.multimesh = multimesh
		mm_instance.material_override = prop_library.material
		# Dense low-poly foliage casts overlapping silhouette shadows that merge
		# into large black patches on the Compatibility renderer. Keep solid
		# scenery shadowed while letting foliage receive light normally.
		if batch.key == "pine" or batch.key == "oak" or batch.key == "palm" or batch.key == "bush" or batch.key == "grass" or batch.key == "wildflower":
			mm_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		else:
			mm_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mm_instance.visibility_range_end = PropLibrary.visibility_range(batch.key)
		mm_instance.visibility_range_end_margin = 30.0
		node.add_child(mm_instance)

	if mesh != null:
		node.set_meta("mesh", mesh)
	_chunks[coord] = node
	_lod_of[coord] = lod
	_generated += 1
	_build_ms_total += job.duration_ms
	_build_count += 1

## Fences and bushes are normally cheap MultiMesh batches. Check only the nearby
## chunks and only these breakable batches, using the car's swept path so a fast
## vehicle cannot skip through an instance between frames.
func _check_breakable_props() -> void:
	if not is_instance_valid(target) or not target is VehicleBody:
		return
	var car := target as VehicleBody
	var current := car.global_position
	if not _has_break_check_position:
		_last_break_check_position = current
		_has_break_check_position = true
		return
	var previous := _last_break_check_position
	_last_break_check_position = current
	if previous.distance_to(current) > 24.0:
		return # Respawn/teleport; don't sweep across the map.
	if car.linear_velocity.length() < 2.5:
		return
	var samples := maxi(1, ceili(previous.distance_to(current) / 0.65))
	for chunk_value in _chunks.values():
		var chunk := chunk_value as Node3D
		if not is_instance_valid(chunk):
			continue
		if Vector2(chunk.global_position.x - current.x, chunk.global_position.z - current.z).length() > 48.0:
			continue
		for child in chunk.get_children():
			if not child is MultiMeshInstance3D:
				continue
			var prop_batch := child as MultiMeshInstance3D
			var kind: String = str(prop_batch.get_meta("prop_key", ""))
			if kind != "fence" and kind != "bush":
				continue
			var multimesh := prop_batch.multimesh
			if multimesh == null:
				continue
			for instance_id in multimesh.instance_count:
				var local_transform := multimesh.get_instance_transform(instance_id)
				var world_transform := prop_batch.global_transform * local_transform
				if not _car_path_hits_prop(kind, world_transform, previous, current, samples):
					continue
				var world_pos := world_transform.origin
				var yaw := world_transform.basis.get_euler().y
				var scale_factor := maxf(world_transform.basis.get_scale().x, 0.1)
				_broken_props[_breakable_key(kind, world_pos)] = true
				_remove_multimesh_instance(multimesh, instance_id)
				if kind == "fence":
					_spawn_fence_debris(world_pos, yaw, scale_factor, car.linear_velocity)
				else:
					_spawn_bush_burst(world_pos, scale_factor)
				return # One impact at a time; continue breaking while the car drives on.

func _car_path_hits_prop(kind: String, prop_transform: Transform3D, from: Vector3, to: Vector3, samples: int) -> bool:
	var inverse := prop_transform.affine_inverse()
	var scale_factor := maxf(prop_transform.basis.get_scale().x, 0.1)
	for sample_id in range(samples + 1):
		var p := inverse * from.lerp(to, float(sample_id) / float(samples))
		if kind == "fence":
			if absf(p.x) < 3.9 / scale_factor and absf(p.z) < 1.35 / scale_factor and p.y > -0.30 / scale_factor and p.y < 1.65 / scale_factor:
				return true
		else:
			if Vector2(p.x, p.z).length() < 2.05 / scale_factor and p.y > -0.25 / scale_factor and p.y < 1.75 / scale_factor:
				return true
	return false

func _remove_multimesh_instance(multimesh: MultiMesh, instance_id: int) -> void:
	var last_id := multimesh.instance_count - 1
	if last_id < 0:
		return
	if instance_id != last_id:
		multimesh.set_instance_transform(instance_id, multimesh.get_instance_transform(last_id))
	multimesh.instance_count = last_id

func _breakable_key(kind: String, world_pos: Vector3) -> String:
	return "%s:%d:%d:%d" % [kind, roundi(world_pos.x * 10.0), roundi(world_pos.y * 10.0), roundi(world_pos.z * 10.0)]

## The vegetation remains instanced for rendering, but trunks, cacti and large
## rocks near the car receive simple primitive colliders. Keeping these within
## 62 m avoids hundreds of distant physics bodies while making the scenery solid.
func _sync_obstacle_colliders() -> void:
	if not is_instance_valid(target):
		return
	var focus := target.global_position
	_last_obstacle_sync_position = focus
	var live_keys: Dictionary = {}
	for chunk_value in _chunks.values():
		var chunk := chunk_value as Node3D
		if not is_instance_valid(chunk):
			continue
		if Vector2(chunk.global_position.x - focus.x, chunk.global_position.z - focus.z).length() > 100.0:
			continue
		for child in chunk.get_children():
			if not child is MultiMeshInstance3D:
				continue
			var prop_batch := child as MultiMeshInstance3D
			var kind: String = str(prop_batch.get_meta("prop_key", ""))
			if kind != "pine" and kind != "oak" and kind != "palm" and kind != "cactus" and kind != "rock":
				continue
			var multimesh := prop_batch.multimesh
			if multimesh == null:
				continue
			for instance_id in multimesh.instance_count:
				var world_transform := prop_batch.global_transform * multimesh.get_instance_transform(instance_id)
				var world_pos := world_transform.origin
				if Vector2(world_pos.x - focus.x, world_pos.z - focus.z).length() > 62.0:
					continue
				var key := _breakable_key(kind, world_pos)
				live_keys[key] = true
				if not _obstacle_bodies.has(key) or not is_instance_valid(_obstacle_bodies[key]):
					_create_obstacle_collider(chunk, kind, world_transform, key)
	var obsolete: Array[String] = []
	for key in _obstacle_bodies:
		if not live_keys.has(key) or not is_instance_valid(_obstacle_bodies[key]):
			obsolete.append(str(key))
	for key in obsolete:
		var body: StaticBody3D = _obstacle_bodies[key]
		if is_instance_valid(body):
			body.queue_free()
		_obstacle_bodies.erase(key)

func _create_obstacle_collider(chunk: Node3D, kind: String, prop_transform: Transform3D, key: String) -> void:
	var scale_factor := maxf(prop_transform.basis.get_scale().x, 0.1)
	var yaw := prop_transform.basis.orthonormalized().get_euler().y
	var body := StaticBody3D.new()
	body.name = "Obstacle_" + kind
	body.collision_layer = 1
	body.collision_mask = 0
	var collision := CollisionShape3D.new()
	match kind:
		"rock":
			var rock := SphereShape3D.new()
			rock.radius = 0.98 * scale_factor
			collision.shape = rock
			collision.position.y = 0.50 * scale_factor
		"cactus":
			var cactus := CapsuleShape3D.new()
			cactus.radius = 0.34 * scale_factor
			cactus.height = 2.7 * scale_factor
			collision.shape = cactus
			collision.position.y = 1.35 * scale_factor
		_:
			var trunk := CapsuleShape3D.new()
			var trunk_height := 2.5 if kind == "oak" else 4.0
			var trunk_radius := 0.30 if kind == "oak" else 0.26
			if kind == "palm":
				trunk_height = 5.8
				trunk_radius = 0.25
			trunk.radius = trunk_radius * scale_factor
			trunk.height = trunk_height * scale_factor
			collision.shape = trunk
			collision.position.y = trunk_height * 0.5 * scale_factor
	body.add_child(collision)
	chunk.add_child(body)
	body.global_transform = Transform3D(Basis(Vector3.UP, yaw), prop_transform.origin)
	_obstacle_bodies[key] = body

func _spawn_fence_debris(origin: Vector3, yaw: float, scale_factor: float, car_velocity: Vector3) -> void:
	if _fence_debris_material == null:
		_fence_debris_material = StandardMaterial3D.new()
		_fence_debris_material.albedo_color = Color(0.34, 0.24, 0.14)
		_fence_debris_material.roughness = 0.92
	var pieces := [
		{"position": Vector3(0.0, 0.57, 0.0), "size": Vector3(3.4, 0.13, 0.13)},
		{"position": Vector3(0.0, 0.91, 0.0), "size": Vector3(3.4, 0.11, 0.12)},
		{"position": Vector3(-1.62, 0.48, 0.0), "size": Vector3(0.16, 0.95, 0.18)},
		{"position": Vector3(0.0, 0.48, 0.0), "size": Vector3(0.16, 0.95, 0.18)},
		{"position": Vector3(1.62, 0.48, 0.0), "size": Vector3(0.16, 0.95, 0.18)},
	]
	var facing := Basis(Vector3.UP, yaw)
	var hit_direction := Vector3(car_velocity.x, 0.0, car_velocity.z).normalized()
	for piece in pieces:
		var piece_size: Vector3 = piece["size"]
		var piece_offset: Vector3 = piece["position"]
		var body := RigidBody3D.new()
		body.name = "FenceDebris"
		body.mass = 2.2 if piece_size.x > 1.0 else 1.2
		body.collision_layer = 1
		body.collision_mask = 1
		body.rotation.y = yaw
		var box_size := piece_size * scale_factor
		var mesh_node := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = box_size
		mesh_node.mesh = box
		mesh_node.material_override = _fence_debris_material
		body.add_child(mesh_node)
		var collision := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = box_size
		collision.shape = shape
		body.add_child(collision)
		add_child(body)
		body.global_position = origin + facing * (piece_offset * scale_factor)
		body.apply_central_impulse((hit_direction * 5.0 + Vector3.UP * 2.8) * body.mass)
		var timer := Timer.new()
		timer.one_shot = true
		timer.wait_time = 9.0
		timer.timeout.connect(body.queue_free)
		body.add_child(timer)
		timer.start()

func _spawn_bush_burst(origin: Vector3, scale_factor: float) -> void:
	if _bush_leaf_mesh == null:
		_bush_leaf_mesh = SphereMesh.new()
		_bush_leaf_mesh.radius = 0.13
		_bush_leaf_mesh.height = 0.22
		_bush_leaf_material = StandardMaterial3D.new()
		_bush_leaf_material.albedo_color = Color(0.16, 0.34, 0.14)
		_bush_leaf_material.roughness = 0.88
	var burst := CPUParticles3D.new()
	burst.name = "BushLeaves"
	burst.amount = 18
	burst.lifetime = 1.3
	burst.one_shot = true
	burst.explosiveness = 1.0
	burst.direction = Vector3.UP
	burst.spread = 180.0
	burst.gravity = Vector3(0.0, -5.0, 0.0)
	burst.initial_velocity_min = 1.2
	burst.initial_velocity_max = 4.2
	burst.scale_amount_min = 0.65 * scale_factor
	burst.scale_amount_max = 1.35 * scale_factor
	burst.draw_pass_1 = _bush_leaf_mesh
	burst.material_override = _bush_leaf_material
	add_child(burst)
	burst.global_position = origin + Vector3.UP * (0.5 * scale_factor)
	burst.emitting = true
	var timer := Timer.new()
	timer.one_shot = true
	timer.wait_time = 2.5
	timer.timeout.connect(burst.queue_free)
	burst.add_child(timer)
	timer.start()

# ---------------------------------------------------------------- collision

func _ensure_near_collision() -> void:
	# The chunk directly under the car is generated immediately: a one-frame
	# gap here would drop the car through the world.
	var under := chunk_of(target.global_position)
	if not _chunks.has(under):
		_build_now(under, 0)
	_attach_collision(under)

	for dz in range(-collision_radius, collision_radius + 1):
		for dx in range(-collision_radius, collision_radius + 1):
			var coord := Vector2i(_center.x + dx, _center.y + dz)
			if _chunks.has(coord):
				_attach_collision(coord)

func _attach_collision(coord: Vector2i) -> void:
	if not _chunks.has(coord):
		return
	var node: Node3D = _chunks[coord]
	if node.has_meta("collision"):
		return
	var mesh: ArrayMesh = node.get_meta("mesh", null)
	if mesh == null:
		return
	var body := StaticBody3D.new()
	body.name = "Collision"
	body.collision_layer = 1
	body.collision_mask = 0
	var shape_node := CollisionShape3D.new()
	shape_node.shape = mesh.create_trimesh_shape()
	body.add_child(shape_node)
	node.add_child(body)
	node.set_meta("collision", true)

# ------------------------------------------------------------------- unload

func _unload() -> void:
	var limit := float(spec.unload_radius) * spec.chunk_size
	var doomed: Array = []
	for coord in _chunks:
		if _distance_to(coord) > limit:
			doomed.append(coord)
	for coord in doomed:
		var node: Node3D = _chunks[coord]
		_chunks.erase(coord)
		_lod_of.erase(coord)
		node.queue_free()

func _exit_tree() -> void:
	for coord in _pending:
		WorkerThreadPool.wait_for_task_completion(_pending[coord]["task"])
	_pending.clear()
	_finished.clear()
