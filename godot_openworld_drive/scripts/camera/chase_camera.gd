class_name ChaseCamera
extends Camera3D
## Four distinct vehicle views: chase, hood, cockpit and cinematic orbit.

enum Mode { CHASE, HOOD, COCKPIT, CINEMATIC }

var target: VehicleBody = null
var mode: int = Mode.CHASE

var base_fov := 68.0
var distance := 6.4
var height := 2.05
var stiffness := 6.0
var look_ahead := 0.075
## Steering-driven camera lead. The chase camera aims slightly into the turn
## (in metres, at full lock) and stiffens while the wheel is turned, so the
## view leads the car through a corner the way a driver's head does instead
## of lagging behind the yaw.
var steer_lead := 0.55
var steer_lead_full_lock := 0.55
var turn_stiffness_boost := 3.5

var _shake := 0.0
var _orbit := 0.0
var _snap_next := false
var _lead_smooth := 0.0

func _ready() -> void:
	near = 0.15
	far = 14000.0
	fov = base_fov
	current = true

func _physics_process(delta: float) -> void:
	if target == null or not is_instance_valid(target):
		return
	target.set_cockpit_view(mode == Mode.COCKPIT)
	var speed := target.linear_velocity.length()
	match mode:
		Mode.CHASE:
			_follow(delta, speed, Vector3(0.0, height + speed * 0.004, distance + speed * 0.028), 1.0)
		Mode.HOOD:
			_vehicle_view(delta, speed, Vector3(0.0, 0.83, -1.15), 34.0, 0.25, 72.0)
		Mode.COCKPIT:
			_vehicle_view(delta, speed, Vector3(0.0, 0.92, 0.10), 28.0, 0.72, 76.0)
		Mode.CINEMATIC:
			_cinematic(delta, speed)
	_apply_shake(delta, speed)
	_snap_next = false

func _follow(delta: float, speed: float, offset: Vector3, look_height: float) -> void:
	var origin := target.global_transform
	var desired := origin * offset
	var ground := _ground_height(desired)
	if ground > -1000.0:
		desired.y = maxf(desired.y, ground + 0.9)
	desired = _avoid_obstacles(origin.origin + Vector3.UP * 1.1, desired)

	# Steering lead: how hard the wheel is turned, normalised to full lock and
	# low-passed so the lead eases in and out with the rack instead of
	# snapping. Signed by steer angle, so the look point swings toward the
	# inside of the turn.
	var lock := maxf(absf(target.max_steer_degrees), 1.0)
	var lead_target := clampf(absf(target.steer_angle) / deg_to_rad(lock), 0.0, 1.0)
	_lead_smooth = lerpf(_lead_smooth, lead_target, 1.0 - exp(-4.0 * delta))
	var steer_sign := 1.0 if target.steer_angle >= 0.0 else -1.0

	var k := 1.0 - exp(-(stiffness + turn_stiffness_boost * _lead_smooth) * delta)
	global_position = desired if _snap_next else global_position.lerp(desired, k)
	var right := origin.basis.x
	var look := target.global_position + target.linear_velocity * look_ahead \
		+ right * (steer_sign * steer_lead_full_lock * _lead_smooth * clampf(speed / 20.0, 0.0, 1.0)) \
		+ Vector3.UP * look_height
	_safe_look_at(look)
	fov = lerpf(fov, base_fov + clampf(speed * 0.20, 0.0, 13.0), 1.0 - exp(-3.0 * delta))

## Hood and cockpit cameras are mounted to the car's local frame. They do not
## use the chase camera's ground clamp or obstacle avoidance, which previously
## pushed the hood camera out of the car and aimed both views back at the body.
func _vehicle_view(delta: float, speed: float, mount: Vector3, look_distance: float, look_height: float, view_fov: float) -> void:
	var vehicle_basis := target.global_transform.basis.orthonormalized()
	global_position = target.global_position + vehicle_basis * mount
	var look_point := target.global_position + vehicle_basis * Vector3(0.0, look_height, -look_distance)
	var up := vehicle_basis.y
	if absf((look_point - global_position).normalized().dot(up)) > 0.995:
		up = Vector3.UP
	look_at(look_point, up)
	fov = lerpf(fov, view_fov + clampf(speed * 0.07, 0.0, 5.0), 1.0 - exp(-4.0 * delta))

func _cinematic(delta: float, speed: float) -> void:
	_orbit += delta * 0.22
	var pivot := target.global_position + Vector3.UP * 0.85
	# Orbit around the car's heading, not the world's X/Z axes, so the camera
	# remains a rear three-quarter movie shot as the driver turns.
	var forward := -target.global_transform.basis.z
	var yaw := atan2(-forward.x, -forward.z)
	var heading := Basis(Vector3.UP, yaw)
	var radius := 11.5 + sin(_orbit * 1.7) * 2.0
	var offset := Vector3(sin(_orbit) * radius, 3.5 + sin(_orbit * 0.9) * 0.8, cos(_orbit) * radius)
	var desired := target.global_position + heading * offset
	var ground := _ground_height(desired)
	if ground > -1000.0:
		desired.y = maxf(desired.y, ground + 1.4)
	global_position = desired if _snap_next else global_position.lerp(desired, 1.0 - exp(-2.8 * delta))
	_safe_look_at(pivot + target.linear_velocity * 0.012)
	fov = lerpf(fov, 60.0 + clampf(speed * 0.045, 0.0, 4.0), 1.0 - exp(-2.5 * delta))

func _apply_shake(delta: float, speed: float) -> void:
	var shake_scale := 1.0
	if mode == Mode.HOOD:
		shake_scale = 0.32
	elif mode == Mode.COCKPIT:
		shake_scale = 0.18
	elif mode == Mode.CINEMATIC:
		shake_scale = 0.48
	var target_shake := clampf(speed / 70.0, 0.0, 1.0) * 0.03 * shake_scale
	_shake = lerpf(_shake, target_shake, 1.0 - exp(-2.0 * delta))
	var t := float(Time.get_ticks_msec()) * 0.001
	h_offset = sin(t * 21.0) * _shake
	v_offset = cos(t * 27.0) * _shake

func _ground_height(point: Vector3) -> float:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(point + Vector3.UP * 60.0, point - Vector3.UP * 40.0, 1)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return -1000.0
	return (hit["position"] as Vector3).y

func _avoid_obstacles(from: Vector3, to: Vector3) -> Vector3:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return to
	var point: Vector3 = hit["position"]
	var normal: Vector3 = hit["normal"]
	return point + normal * 0.45

func _safe_look_at(target_point: Vector3) -> void:
	var dir := target_point - global_position
	if dir.length_squared() < 0.001:
		return
	if absf(dir.normalized().dot(Vector3.UP)) > 0.995:
		look_at(target_point, Vector3.FORWARD)
	else:
		look_at(target_point, Vector3.UP)

func cycle_mode() -> void:
	mode = (mode + 1) % Mode.size()
	_snap_next = true
	if mode == Mode.CINEMATIC:
		_orbit = 0.62
