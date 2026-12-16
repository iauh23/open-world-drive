extends Node
signal lightning_strike
## Dynamic weather, time of day and the atmosphere they drive.
##
## Autoloaded as `Weather`. Owns:
##   * a day/night cycle that rotates the sun and re-tints the sky
##   * rain, snow and fog that ramp smoothly between presets
##   * surface wetness that accumulates in the rain and dries in the sun
##   * the values the vehicle reads back: air density, wind vector and grip
##
## Anything that reacts to weather (road shader, terrain shader, tyres, drag)
## pulls from here instead of keeping its own copy of the state.

const PRESETS := [
	{"name": "Clear", "rain": 0.0, "cloud": 0.12, "fog": 0.0, "snow": 0.0, "dust": 0.0, "wind": 5.0, "temp": 23.0},
	{"name": "Overcast", "rain": 0.0, "cloud": 0.72, "fog": 0.12, "snow": 0.0, "dust": 0.0, "wind": 9.0, "temp": 17.0},
	{"name": "Rain", "rain": 0.55, "cloud": 0.90, "fog": 0.32, "snow": 0.0, "dust": 0.0, "wind": 12.0, "temp": 12.0},
	{"name": "Storm", "rain": 1.0, "cloud": 1.0, "fog": 0.48, "snow": 0.0, "dust": 0.0, "wind": 23.0, "temp": 10.0},
	{"name": "Dust storm", "rain": 0.0, "cloud": 0.30, "fog": 0.80, "snow": 0.0, "dust": 1.0, "wind": 27.0, "temp": 34.0},
	{"name": "Fog", "rain": 0.0, "cloud": 0.55, "fog": 1.0, "snow": 0.0, "dust": 0.0, "wind": 2.0, "temp": 9.0},
	{"name": "Snow", "rain": 0.0, "cloud": 0.85, "fog": 0.38, "snow": 1.0, "dust": 0.0, "wind": 8.0, "temp": -3.0},
]

const DAY_TOP := Color(0.16, 0.33, 0.62)
const DAY_HORIZON := Color(0.64, 0.74, 0.85)
const DUSK_TOP := Color(0.21, 0.19, 0.35)
const DUSK_HORIZON := Color(0.93, 0.48, 0.27)
const NIGHT_TOP := Color(0.032, 0.047, 0.090)
const NIGHT_HORIZON := Color(0.095, 0.125, 0.205)

# --- scene handles, filled by bind_scene()
var sun: DirectionalLight3D = null
var environment: Environment = null
var sky_material: ShaderMaterial = null
var camera: Camera3D = null

# --- live state
var time_of_day := 9.5
var day_length_minutes := 14.0

var preset_index := 0
var rain_intensity := 0.0
var snow_cover := 0.0
var dust_amount := 0.0
var cloud_cover := 0.12
var fog_amount := 0.0
var wind := Vector3.ZERO
var wind_speed := 5.0
var air_density := 1.225
var temperature_c := 23.0
var grip_multiplier := 1.0
var wetness := 0.0
var reference_altitude := 0.0

var _target_rain := 0.0
var _target_snow := 0.0
var _target_dust := 0.0
var _target_cloud := 0.12
var _target_fog := 0.0
var _target_wind := 5.0
var _target_temp := 23.0

var _wind_phase := 0.0
var _disable_volumetric_fog := false
var _minimal_env := false
var _flash := 0.0
var _lightning_timer := 6.0
var _materials: Array = []
var _rain: GPUParticles3D = null
var _snow: GPUParticles3D = null
var _dust: GPUParticles3D = null
var _flash_light: DirectionalLight3D = null

# ---------------------------------------------------------------------- setup

func bind_scene(
	p_sun: DirectionalLight3D,
	p_env: Environment,
	p_sky: ShaderMaterial,
	p_camera: Camera3D
) -> void:
	sun = p_sun
	environment = p_env
	sky_material = p_sky
	camera = p_camera
	_disable_volumetric_fog = OS.get_environment("OWD_FLAGS").find("novfog") >= 0
	_minimal_env = OS.get_environment("OWD_FLAGS").find("minenv") >= 0
	_build_fx()
	set_preset(0)
	_update_lighting(0.0)

## Shaders register here instead of polling: the uniforms are pushed once a
## frame for every material that opted in.
func register_material(material: Object) -> void:
	if material != null and not _materials.has(material):
		_materials.append(material)

func set_preset(index: int) -> void:
	preset_index = posmod(index, PRESETS.size())
	var data: Dictionary = PRESETS[preset_index]
	_target_rain = data["rain"]
	_target_snow = data["snow"]
	_target_dust = data.get("dust", 0.0)
	_target_cloud = data["cloud"]
	_target_fog = data["fog"]
	_target_wind = data["wind"]
	_target_temp = data["temp"]

func cycle_preset() -> void:
	set_preset(preset_index + 1)

func preset_name() -> String:
	return PRESETS[preset_index]["name"]

func is_night() -> bool:
	# Same elevation math the lighting uses (dawn 06:00, dusk 18:00):
	# night is simply "the sun is below the horizon line", instead of
	# hard-coded magic-hour literals that can drift out of sync with
	# _update_lighting's sun arc.
	var day_phase := (time_of_day - 6.0) / 12.0
	var elevation := sin(day_phase * PI) * 78.0
	return elevation < 0.0

## Switches between bright midday and midnight. The normal cycle resumes after
## the switch unless the player has paused it with P.
func toggle_day_night() -> void:
	time_of_day = 12.0 if is_night() else 0.0
	_update_lighting(0.0)

func clock_string() -> String:
	var h := int(time_of_day) % 24
	var m := int(fmod(time_of_day, 1.0) * 60.0)
	return "%02d:%02d" % [h, m]

# --------------------------------------------------------------------- update

func _process(delta: float) -> void:
	if sun == null:
		return
	if not Game.time_paused:
		time_of_day = fmod(time_of_day + delta * (24.0 / (day_length_minutes * 60.0)), 24.0)

	_blend_targets(delta)
	_update_wind(delta)
	_update_air()
	_update_lighting(delta)
	_update_fx(delta)
	_push_uniforms()

func _blend_targets(delta: float) -> void:
	rain_intensity = move_toward(rain_intensity, _target_rain, delta * 0.30)
	snow_cover = move_toward(snow_cover, _target_snow, delta * 0.22)
	dust_amount = move_toward(dust_amount, _target_dust, delta * 0.25)
	cloud_cover = move_toward(cloud_cover, _target_cloud, delta * 0.25)
	fog_amount = move_toward(fog_amount, _target_fog, delta * 0.25)
	wind_speed = move_toward(wind_speed, _target_wind, delta * 2.0)
	temperature_c = move_toward(temperature_c, _target_temp, delta * 0.6)

	# Wetness accumulates while it rains and dries out with sun and wind.
	if rain_intensity > 0.05:
		wetness = move_toward(wetness, rain_intensity * 0.95, delta * 0.10)
	else:
		var warmth := clampf((temperature_c - 2.0) / 25.0, 0.15, 1.0)
		var drying := 0.010 * (1.0 + wind_speed * 0.06) * (0.4 + 0.6 * warmth)
		wetness = move_toward(wetness, 0.0, delta * drying)

	var base_grip := lerpf(1.0, 0.66, wetness)
	base_grip = lerpf(base_grip, 0.52, snow_cover * 0.85)
	var temp_factor := clampf(1.0 - maxf(0.0, 6.0 - temperature_c) * 0.014, 0.80, 1.0)
	grip_multiplier = base_grip * temp_factor

func _update_wind(delta: float) -> void:
	_wind_phase += delta * 0.035
	var gust := 1.0 + 0.30 * sin(_wind_phase * 9.1) + 0.18 * sin(_wind_phase * 17.3 + 1.4)
	var direction := Vector3(cos(_wind_phase * 1.7), 0.0, sin(_wind_phase * 1.3)).normalized()
	wind = direction * wind_speed * clampf(gust, 0.2, 1.9)

func _update_air() -> void:
	var altitude := maxf(reference_altitude, 0.0)
	var lapse := 1.0 - 2.25577e-5 * altitude
	var density := 1.225 * pow(clampf(lapse, 0.1, 1.0), 4.2559)
	density *= 288.15 / (273.15 + temperature_c)
	density *= 1.0 - 0.012 * rain_intensity
	air_density = clampf(density, 0.55, 1.35)

# ------------------------------------------------------------------- lighting

func _update_lighting(_delta: float) -> void:
	if environment == null or _minimal_env:
		return

	var day_phase := (time_of_day - 6.0) / 12.0
	var elevation := sin(day_phase * PI) * 78.0
	var azimuth := -100.0 + day_phase * 200.0
	var day_factor := smoothstep(-6.0, 12.0, elevation)
	var dusk := clampf(1.0 - absf(day_factor * 2.0 - 1.0), 0.0, 1.0)

	if day_factor < 0.06:
		# Moonlight: opposite azimuth, cold and dim.
		sun.rotation_degrees = Vector3(-58.0, azimuth + 180.0, 0.0)
		sun.light_color = Color(0.52, 0.63, 0.95)
		# Keep a visible moonlit key on the Compatibility renderer, where the sky
		# contributes little ambient illumination to the streamed terrain.
		sun.light_energy = 0.32 * (1.0 - day_factor / 0.06)
	else:
		sun.rotation_degrees = Vector3(-elevation, azimuth, 0.0)
		sun.light_color = Color(1.0, 0.97, 0.92).lerp(Color(1.0, 0.60, 0.32), dusk * 0.85)
		sun.light_energy = lerpf(0.25, 1.75, day_factor) * lerpf(1.0, 0.28, cloud_cover)

	if sky_material != null:
		var night := 1.0 - day_factor
		var top := DAY_TOP.lerp(NIGHT_TOP, night).lerp(DUSK_TOP, dusk * 0.5)
		var horizon := DAY_HORIZON.lerp(NIGHT_HORIZON, night).lerp(DUSK_HORIZON, dusk * 0.75)
		var grey := lerpf(1.0, 0.32, cloud_cover)
		top = Color(top.r * grey, top.g * grey, top.b * grey)
		horizon = Color(horizon.r * grey, horizon.g * grey, horizon.b * grey)
		if snow_cover > 0.05:
			top = top.lerp(Color(0.62, 0.66, 0.72), snow_cover * 0.5)
			horizon = horizon.lerp(Color(0.78, 0.80, 0.84), snow_cover * 0.5)
		sky_material.set_shader_parameter("sky_top_color", top)
		sky_material.set_shader_parameter("sky_horizon_color", horizon)
		sky_material.set_shader_parameter("sun_tint", sun.light_color)
		sky_material.set_shader_parameter("sun_strength", day_factor)
		sky_material.set_shader_parameter("cloud_cover", cloud_cover)
		var cloud_base := Color(0.91, 0.94, 1.0).lerp(Color(0.49, 0.57, 0.72), cloud_cover * 0.45)
		cloud_base = cloud_base.lerp(Color(0.17, 0.21, 0.31), night * 0.82)
		sky_material.set_shader_parameter("cloud_color", cloud_base)

	var fog := clampf(fog_amount + cloud_cover * 0.10, 0.0, 1.0)
	environment.fog_enabled = true
	environment.fog_light_color = DAY_HORIZON.lerp(NIGHT_HORIZON, 1.0 - day_factor).darkened(0.1)
	if dust_amount > 0.01:
		environment.fog_light_color = environment.fog_light_color.lerp(
			Color(0.70, 0.56, 0.37), clampf(dust_amount, 0.0, 1.0) * 0.75
		)
	environment.fog_light_energy = lerpf(0.6, 1.0, day_factor)
	environment.fog_density = lerpf(0.00018, 0.0135, fog)
	environment.fog_aerial_perspective = 0.35
	environment.fog_sky_affect = 0.25
	environment.volumetric_fog_enabled = not _disable_volumetric_fog and _supports_volumetric_fog()
	environment.volumetric_fog_density = lerpf(0.0025, 0.026, fog)
	environment.volumetric_fog_albedo = Color(0.85, 0.88, 0.92)
	# A nearly black sky made the Compatibility build lose all terrain detail at
	# night. Use a controlled cool ambient fill so mountains and road edges remain
	# readable while the sky itself still looks like night.
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.16, 0.19, 0.27).lerp(Color(0.36, 0.41, 0.49), day_factor)
	environment.ambient_light_energy = lerpf(0.88, 1.0, day_factor)
	environment.tonemap_exposure = lerpf(0.95, 0.70, day_factor)

# ----------------------------------------------------------------- weather fx

## Volumetric fog needs Forward+; on the Compatibility renderer Godot logs a
## warning the moment the property is touched, so ask first.
func _supports_volumetric_fog() -> bool:
	return RenderingServer.get_current_rendering_method() != "gl_compatibility"

func _build_fx() -> void:
	if _rain != null:
		return
	var flags := OS.get_environment("OWD_FLAGS")
	if flags.find("nofx") >= 0:
		return
	if flags.find("norain") < 0:
		_rain = _make_rain()
		add_child(_rain)
	if flags.find("nosnow") < 0:
		_snow = _make_snow()
		add_child(_snow)
	if flags.find("nodust") < 0:
		_dust = _make_dust()
		add_child(_dust)
	_flash_light = DirectionalLight3D.new()
	_flash_light.name = "Lightning"
	_flash_light.light_energy = 0.0
	_flash_light.shadow_enabled = false
	add_child(_flash_light)

func _make_rain() -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = "Rain"
	particles.amount = 5000
	particles.lifetime = 1.1
	particles.preprocess = 1.0
	particles.local_coords = false
	particles.visibility_aabb = AABB(Vector3(-40, -30, -40), Vector3(80, 60, 80))

	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(30.0, 1.0, 30.0)
	process.direction = Vector3(0.0, -1.0, 0.0)
	process.spread = 3.0
	process.initial_velocity_min = 20.0
	process.initial_velocity_max = 30.0
	process.gravity = Vector3(0.0, -14.0, 0.0)
	process.scale_min = 0.6
	process.scale_max = 1.4
	process.particle_flag_align_y = true
	particles.process_material = process

	var quad := QuadMesh.new()
	quad.size = Vector2(0.03, 0.75)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(0.72, 0.78, 0.90, 0.38)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = material
	particles.draw_pass_1 = quad
	return particles

func _make_snow() -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = "Snow"
	particles.amount = 2600
	particles.lifetime = 6.0
	particles.preprocess = 2.0
	particles.local_coords = false
	particles.visibility_aabb = AABB(Vector3(-40, -20, -40), Vector3(80, 40, 80))

	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(28.0, 1.0, 28.0)
	process.direction = Vector3(0.0, -1.0, 0.0)
	process.spread = 25.0
	process.initial_velocity_min = 1.4
	process.initial_velocity_max = 3.0
	process.gravity = Vector3(0.0, -1.6, 0.0)
	process.scale_min = 0.05
	process.scale_max = 0.12
	process.turbulence_enabled = true
	process.turbulence_noise_strength = 0.6
	particles.process_material = process

	var quad := QuadMesh.new()
	quad.size = Vector2(0.14, 0.14)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(0.95, 0.96, 1.0, 0.9)
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	quad.material = material
	particles.draw_pass_1 = quad
	return particles

## Wind-blown grit. Same box emitter as the snow, but faster, horizontal and
## tinted so it reads as sand rather than flakes.
func _make_dust() -> GPUParticles3D:
	var particles := GPUParticles3D.new()
	particles.name = "Dust"
	particles.amount = 2400
	particles.lifetime = 4.5
	particles.preprocess = 2.0
	particles.local_coords = false
	particles.visibility_aabb = AABB(Vector3(-45, -25, -45), Vector3(90, 50, 90))

	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(34.0, 3.0, 34.0)
	process.direction = Vector3(1.0, 0.15, 0.0)
	process.spread = 32.0
	process.initial_velocity_min = 6.0
	process.initial_velocity_max = 13.0
	process.gravity = Vector3(0.0, -0.7, 0.0)
	process.scale_min = 0.5
	process.scale_max = 2.0
	process.turbulence_enabled = true
	process.turbulence_noise_strength = 1.4
	particles.process_material = process

	var quad := QuadMesh.new()
	quad.size = Vector2(0.7, 0.7)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(0.76, 0.64, 0.45, 0.20)
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = material
	particles.draw_pass_1 = quad
	return particles

func _update_fx(delta: float) -> void:
	if camera != null:
		var eye := camera.global_position
		if _rain != null:
			_rain.global_position = eye + Vector3(0.0, 18.0, 0.0)
		if _snow != null:
			_snow.global_position = eye + Vector3(0.0, 14.0, 0.0)
		if _dust != null:
			_dust.global_position = eye + Vector3(0.0, 5.0, 0.0)

	if _rain != null:
		_rain.emitting = rain_intensity > 0.02
		_rain.amount_ratio = clampf(rain_intensity, 0.04, 1.0)
	if _snow != null:
		_snow.emitting = snow_cover > 0.02
		_snow.amount_ratio = clampf(snow_cover, 0.04, 1.0)
	if _dust != null:
		_dust.emitting = dust_amount > 0.02
		_dust.amount_ratio = clampf(dust_amount, 0.04, 1.0)

	if rain_intensity > 0.7 and fog_amount > 0.3:
		_lightning_timer -= delta
		if _lightning_timer <= 0.0:
			_lightning_timer = randf_range(3.5, 9.5)
			_flash = 1.0
			# Aim the flash from the same part of the sky as the key
			# light (sun by day, moon by night), with a little jitter
			# so no two strikes look identical. Without this the flash
			# light sat at identity rotation and lit the world from
			# straight-on instead of from the storm.
			if sun != null:
				_flash_light.rotation_degrees = Vector3(
					sun.rotation_degrees.x + randf_range(-6.0, 6.0),
					sun.rotation_degrees.y + randf_range(-25.0, 25.0),
					0.0
				)
			lightning_strike.emit()
	_flash = maxf(_flash - delta * 3.2, 0.0)
	if _flash_light != null:
		_flash_light.light_energy = _flash * 7.0

func _push_uniforms() -> void:
	if _materials.is_empty():
		return
	for material in _materials:
		if material is ShaderMaterial:
			material.set_shader_parameter("wetness", wetness)
			material.set_shader_parameter("snow_cover", snow_cover)
			material.set_shader_parameter("rain_amount", rain_intensity)
			material.set_shader_parameter("wind_strength", wind.length())
		elif material.has_method("set_shader_param"):
			material.set_shader_param("wetness", wetness)
			material.set_shader_param("snow_cover", snow_cover)
			material.set_shader_param("rain_amount", rain_intensity)
			material.set_shader_param("wind_strength", wind.length())
		var flat_wind := Vector2(wind.x, wind.z)
		if flat_wind.length() > 0.01:
			if material is ShaderMaterial:
				material.set_shader_parameter("wind_dir", flat_wind.normalized())
			elif material.has_method("set_shader_param"):
				material.set_shader_param("wind_dir", flat_wind.normalized())
