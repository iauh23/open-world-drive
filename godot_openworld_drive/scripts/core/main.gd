extends Node3D
## Entry point. Builds the world, the car, the camera and the HUD in code so the
## scene file stays a single node and nothing depends on editor-authored
## resources that could drift out of sync with the scripts.

const TERRAIN_SHADER := preload("res://shaders/terrain.gdshader")
const ROAD_SHADER := preload("res://shaders/road.gdshader")
const WATER_SHADER := preload("res://shaders/water.gdshader")
const ATMOSPHERE_SHADER := preload("res://shaders/atmosphere.gdshader")
const GROUND_TEXTURES := {
	"grass_albedo": preload("res://assets/terrain/grass_albedo.jpg"),
	"grass_normal": preload("res://assets/terrain/grass_normal.jpg"),
	"grass_roughness": preload("res://assets/terrain/grass_roughness.jpg"),
	"dirt_albedo": preload("res://assets/terrain/dirt_albedo.jpg"),
	"dirt_normal": preload("res://assets/terrain/dirt_normal.jpg"),
	"dirt_roughness": preload("res://assets/terrain/dirt_roughness.jpg"),
	"rock_albedo": preload("res://assets/terrain/rock_albedo.jpg"),
	"rock_normal": preload("res://assets/terrain/rock_normal.jpg"),
	"rock_roughness": preload("res://assets/terrain/rock_roughness.jpg"),
}
const ASPHALT_TEXTURES := {
	"asphalt_albedo": preload("res://assets/terrain/asphalt_albedo.jpg"),
	"asphalt_normal": preload("res://assets/terrain/asphalt_normal.jpg"),
	"asphalt_roughness": preload("res://assets/terrain/asphalt_roughness.jpg"),
}
const DrivingAudio := preload("res://scripts/audio/driving_audio.gd")

var spec: WorldSpec
var sampler: TerrainSampler
var roads: RoadNetwork
var streamer: ChunkStreamer
var far_terrain: FarTerrain
var car: VehicleBody
var camera: ChaseCamera
var hud: DriveHUD
var tuning: TuningMenu
var prop_library: PropLibrary

var sun: DirectionalLight3D
var world_env: WorldEnvironment
var sky_material: ShaderMaterial

var terrain_material: ShaderMaterial
var far_material: ShaderMaterial
var road_material: ShaderMaterial
var verge_material: StandardMaterial3D
var water: MeshInstance3D
var road_mesh: MeshInstance3D

var _spawn := Transform3D.IDENTITY
## Last road position the respawn found a valid hit on, so a respawn that
## somehow misses the network falls back here before the spawn point.
var _last_road: Dictionary = {}

func _ready() -> void:
	Game.world = self

	# Take the keyboard on startup. Launched from a terminal the window can open
	# behind it, and an unfocused window receives no keys at all, which looks
	# exactly like "the car does not steer, brake or reset".
	DisplayServer.window_move_to_foreground()
	get_window().grab_focus()

	_build_lighting_stage()
	spec = WorldSpec.new()
	sampler = spec.create_sampler()
	prop_library = PropLibrary.new()

	roads = RoadNetwork.new()
	roads.build(sampler, spec)
	Game.road_network = roads

	_build_materials()
	if not flags_skip("nowater"):
		_build_water()
	if not flags_skip("noroad"):
		await _build_road_geometry()
	if not flags_skip("nofar"):
		_build_far_terrain()

	_spawn_car()
	_build_camera()
	await _build_streamer()
	if not flags_skip("nohud"):
		_build_hud()
	_build_tuning_menu()

	Weather.bind_scene(sun, world_env.environment, sky_material, camera)
	var audio := DrivingAudio.new()
	audio.name = "DrivingAudio"
	add_child(audio)
	audio.setup(car)
	print("[world] %d road samples, %.1f km of road, %d chunks streamed at %d m" % [
		roads.points.size(), roads.total_length / 1000.0, spec.view_radius * 2 + 1, int(spec.chunk_size)
	])

func flags_skip(flag: String) -> bool:
	return flag in OS.get_environment("OWD_FLAGS").split(" ", false)

# --------------------------------------------------------------------- stage

func _build_lighting_stage() -> void:
	# Temporary bisect switches, read once at startup.
	var forward_plus: bool = RenderingServer.get_current_rendering_method() != "gl_compatibility"

	# Quality knob (Game autoload): LOW drops the heavy effects and halves
	# shadow splits; MEDIUM keeps SSAO; HIGH is everything on.
	var q_low: bool = Game.quality == Game.Quality.LOW
	var q_glow: bool = not q_low
	var q_ssao: bool = not q_low
	var q_gi: bool = Game.quality == Game.Quality.HIGH

	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.shadow_enabled = not flags_skip("noshadow")
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if (flags_skip("lowshadow") or q_low) else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 320.0
	sun.directional_shadow_split_1 = 0.08
	sun.directional_shadow_split_2 = 0.22
	sun.directional_shadow_split_3 = 0.52
	sun.shadow_bias = 0.035
	sun.shadow_normal_bias = 0.8
	sun.shadow_blur = 1.2
	sun.light_energy = 1.4
	sun.light_color = Color(1.0, 0.97, 0.92)
	add_child(sun)

	var sky := Sky.new()
	sky_material = ShaderMaterial.new()
	sky_material.shader = ATMOSPHERE_SHADER
	sky_material.set_shader_parameter("sky_top_color", Color(0.13, 0.32, 0.64))
	sky_material.set_shader_parameter("sky_horizon_color", Color(0.72, 0.80, 0.89))
	sky_material.set_shader_parameter("cloud_color", Color(0.91, 0.93, 0.96))
	sky.sky_material = sky_material
	sky.radiance_size = Sky.RADIANCE_SIZE_256

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_white = 6.0
	env.glow_enabled = q_glow and not flags_skip("noglow")
	env.glow_intensity = 0.45
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.15
	env.ssao_enabled = q_ssao and not flags_skip("nossao")
	env.ssao_radius = 1.0
	env.ssao_intensity = 0.62
	# Forward+ only. Keep the GI volume local enough for a moving-camera game;
	# integrated GPUs can disable it at launch with OWD_FLAGS=lowgi.
	if forward_plus:
		env.sdfgi_enabled = q_gi and not flags_skip("lowgi")
		env.sdfgi_cascades = 4
		env.sdfgi_max_distance = 256.0
		env.sdfgi_energy = 0.65
		env.ssil_enabled = q_gi and not flags_skip("lowgi")
		env.ssil_radius = 3.0
		env.ssil_intensity = 0.45
		env.ssr_enabled = q_gi and not flags_skip("nossr")
		env.ssr_max_steps = 48
		env.ssr_fade_in = 0.12
		env.ssr_fade_out = 1.5
	env.fog_enabled = true
	env.fog_density = 0.0008
	env.fog_aerial_perspective = 0.35
	env.fog_sky_affect = 0.25
	env.volumetric_fog_enabled = forward_plus and not flags_skip("novfog")
	env.volumetric_fog_density = 0.003
	env.volumetric_fog_length = 180.0
	env.volumetric_fog_ambient_inject = 0.25
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.08

	if flags_skip("minenv"):
		env.sky = null
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0.25, 0.35, 0.45)
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color(0.5, 0.55, 0.6)
		env.fog_enabled = false
		env.volumetric_fog_enabled = false
		env.ssao_enabled = false
		env.sdfgi_enabled = false
		env.ssil_enabled = false
		env.ssr_enabled = false
		env.glow_enabled = false

	world_env = WorldEnvironment.new()
	world_env.name = "Atmosphere"
	world_env.environment = env
	add_child(world_env)

func _build_materials() -> void:
	terrain_material = ShaderMaterial.new()
	terrain_material.shader = TERRAIN_SHADER
	for parameter in GROUND_TEXTURES:
		terrain_material.set_shader_parameter(parameter, GROUND_TEXTURES[parameter])
	Weather.register_material(terrain_material)

	road_material = ShaderMaterial.new()
	road_material.shader = ROAD_SHADER
	for parameter in ASPHALT_TEXTURES:
		road_material.set_shader_parameter(parameter, ASPHALT_TEXTURES[parameter])
	Weather.register_material(road_material)

	verge_material = StandardMaterial3D.new()
	verge_material.albedo_color = Color(0.42, 0.38, 0.30)
	verge_material.roughness = 0.95
	verge_material.metallic = 0.0
	verge_material.vertex_color_use_as_albedo = false

func _build_water() -> void:
	var plane := PlaneMesh.new()
	# Sized from the world spec so the plane covers the whole driveable range
	# with margin; the aerial-perspective fog swallows the far edge before the
	# sky's dark underside could show through.
	plane.size = Vector2(spec.world_size * 2.0, spec.world_size * 2.0)
	water = MeshInstance3D.new()
	water.name = "Ocean"
	water.mesh = plane
	water.position = Vector3(0.0, spec.sea_level, 0.0)
	var material := ShaderMaterial.new()
	material.shader = WATER_SHADER
	water.material_override = material
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(water)

func _build_road_geometry() -> void:
	var holder := {"surfaces": []}
	var task := WorkerThreadPool.add_task(_road_job.bind(holder), false, "road_mesh")
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)

	var surfaces: Array = holder["surfaces"]
	if surfaces.is_empty():
		push_warning("Road geometry generation returned nothing.")
		return

	var mesh := ArrayMesh.new()
	for surface in surfaces:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface["arrays"])
		var index := mesh.get_surface_count() - 1
		if surface["kind"] == "asphalt":
			mesh.surface_set_material(index, road_material)
		else:
			mesh.surface_set_material(index, verge_material)

	road_mesh = MeshInstance3D.new()
	road_mesh.name = "Roads"
	road_mesh.mesh = mesh
	road_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(road_mesh)

	# The ribbon gets its own collision so the car rides the mesh itself and not
	# the coarser terrain triangles underneath it.
	var body := StaticBody3D.new()
	body.name = "RoadCollision"
	body.collision_layer = 1
	body.collision_mask = 0
	body.add_to_group("road")
	var collision := CollisionShape3D.new()
	collision.shape = mesh.create_trimesh_shape()
	body.add_child(collision)
	add_child(body)

func _road_job(holder: Dictionary) -> void:
	holder["surfaces"] = RoadBuilder.build(roads, spec)

## Background terrain and horizon. Its own material clone carries the view-based
## clip radius, so the streamed chunks (which share the shader but not this
## material) are never clipped.
func _build_far_terrain() -> void:
	far_material = terrain_material.duplicate()
	far_material.set_shader_parameter("cull_radius", spec.far_cull_radius)
	Weather.register_material(far_material)

	far_terrain = FarTerrain.new()
	far_terrain.name = "FarTerrain"
	add_child(far_terrain)
	far_terrain.setup(spec, far_material)
	far_terrain.start()

func far_stats() -> Dictionary:
	if far_terrain == null:
		return {"verts": 0, "ms": 0.0, "built": false}
	return {
		"verts": far_terrain.vert_count(),
		"ms": far_terrain.build_ms(),
		"built": far_terrain.is_built(),
	}

# ------------------------------------------------------------------ gameplay

func _spawn_car() -> void:
	roads.choose_start()
	_spawn = roads.start_transform()
	car = VehicleBody.new()
	car.name = "Player"
	car.road_network = roads
	car.sea_level = spec.sea_level
	add_child(car)
	car.global_transform = Transform3D(_spawn.basis, _spawn.origin + Vector3(0.0, 1.1, 0.0))
	car.request_respawn.connect(_on_respawn)
	Game.player = car
	_place_on_road(_spawn.basis, _spawn.origin)

## Height of the surface the car should sit on. The road ribbon is built at
## `point.y + road_raise` (banking does not move the centreline), so that is used
## directly: a raycast here can hit the carved terrain instead of the ribbon,
## which dropped the car 0.24 m into the asphalt and made the solver eject it.
func _road_surface_y(point: Vector3) -> float:
	return point.y + spec.road_raise

## Drops the car onto the road instead of guessing an offset: with a ride height
## taller than the static spring compression the body used to start either
## floating or sitting on its own floor pan.
func _place_on_road(basis: Basis, point: Vector3) -> void:
	var surface := _road_surface_y(point)
	var origin := Vector3(point.x, surface + car.spawn_clearance(), point.z)
	car.respawn_at(Transform3D(basis, origin))

func _build_streamer() -> void:
	if flags_skip("noterrain"):
		return
	streamer = ChunkStreamer.new()
	streamer.name = "Terrain"
	add_child(streamer)
	streamer.setup(spec, roads, car, prop_library, terrain_material)
	streamer.spawn_props = not flags_skip("noprops")
	streamer.prime(car.global_position, 1)

func _build_camera() -> void:
	camera = ChaseCamera.new()
	camera.name = "Camera"
	add_child(camera)
	camera.target = car
	camera.global_position = car.global_position + Vector3(0.0, 2.4, 7.5)
	camera.current = true

func _build_hud() -> void:
	var layer := CanvasLayer.new()
	layer.name = "UI"
	add_child(layer)
	hud = DriveHUD.new()
	hud.name = "HUD"
	layer.add_child(hud)
	hud.vehicle = car

func _build_tuning_menu() -> void:
	tuning = TuningMenu.new()
	tuning.name = "TuningMenu"
	add_child(tuning)
	tuning.setup(car)

func streamer_stats() -> Dictionary:
	var stats := {"chunks": 0, "pending": 0, "queue": 0, "instances": 0, "generated": 0}
	if streamer != null:
		stats = streamer.stats()
	return stats

func _on_respawn() -> void:
	if car == null:
		return
	var info: Dictionary = roads.nearest(car.global_position.x, car.global_position.z)
	var basis := _spawn.basis
	var point: Vector3 = _spawn.origin
	if int(info["index"]) >= 0:
		var index: int = info["index"]
		var tangent: Vector3 = roads.tangents[index]
		basis = Basis(Vector3.UP, atan2(-tangent.x, -tangent.z))
		point = roads.points[index]
		_last_road = {"basis": basis, "point": point}
	elif not _last_road.is_empty():
		# No road found from here: prefer the last position the respawn
		# succeeded on over teleporting the car all the way home.
		basis = _last_road["basis"]
		point = _last_road["point"]
	_place_on_road(basis, point)

func _process(_delta: float) -> void:
	if car != null:
		Weather.reference_altitude = maxf(car.global_position.y, 0.0)
		if road_material != null:
			var rear := car.global_position + car.global_transform.basis * Vector3(0.0, 0.10, 2.30)
			road_material.set_shader_parameter("car_rear_position", rear)
			road_material.set_shader_parameter("brake_light_reflection", 0.60 if car.brake_input > 0.12 or car.handbrake_input > 0.12 else 0.28)
		if far_terrain != null:
			far_terrain.set_focus(car.global_position)

func _unhandled_input(event: InputEvent) -> void:
	if camera != null and event.is_action_pressed("camera_mode"):
		camera.cycle_mode()
	elif event.is_action_pressed("cycle_weather"):
		Weather.cycle_preset()
		print("[weather] %s" % Weather.preset_name())
	elif hud != null and event.is_action_pressed("toggle_hud"):
		Game.hud_visible = not Game.hud_visible
		hud.visible = Game.hud_visible
	elif hud != null and event.is_action_pressed("toggle_debug"):
		Game.debug_visible = not Game.debug_visible
		hud.debug_enabled = Game.debug_visible
	elif event.is_action_pressed("pause_time"):
		Game.time_paused = not Game.time_paused
	elif event.is_action_pressed("toggle_day_night"):
		Weather.toggle_day_night()
	elif tuning != null and event.is_action_pressed("toggle_tuning"):
		tuning.toggle()
	elif event.is_action_pressed("ui_cancel"):
		get_tree().quit()
