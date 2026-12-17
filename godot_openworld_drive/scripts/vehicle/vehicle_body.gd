class_name VehicleBody
extends RigidBody3D
## Mid-engine supercar built on a custom raycast suspension.
##
## Order of operations per physics tick:
##   1. sample input, steering and the automatic gearbox
##   2. cast one ray per wheel and integrate the spring/damper + anti-roll bar
##   3. resolve tyre forces with a Pacejka magic formula and a friction circle
##   4. add aerodynamic drag, crosswind side force and speed-dependent downforce
##
## Because every wheel force is applied at its contact patch, weight transfer,
## body roll and lift-off oversteer all emerge from the simulation instead of
## being scripted.
##
## Force bookkeeping: `apply_force(force, offset)` takes an offset measured from
## the body origin, in global axes. Passing `basis * local_offset` is therefore
## correct; adding or removing `global_position` turns a 0.3 m lever arm into a
## lever arm the length of the map and launches the car into orbit.
##
## Pedal convention in reverse: S is the reverse throttle and W is the reverse
## brake — the pedals keep their physical slots, the gearbox swaps what they
## mean. Holding W while nearly stopped is how the box returns to 1st. (The
## alternative, W = reverse throttle, is unreachable from a standstill: the
## R→1st gate fires on W before any reverse force can build.)

signal gear_changed(gear: int)
signal request_respawn

const EXTERNAL_CAR_SCENE := preload("res://assets/vehicle/red_sports_car.glb")

## Hill-hold: below this speed with no pedal pressed the car is parked instead
## of being allowed to creep down a gradient.
const HOLD_SPEED := 2.2
const HOLD_GRIP_SPEED := 0.55
const HOLD_DECEL := 9.0

## Engine display tuning: the gauge is allowed a little overhang past the
## redline, and the needle climbs slower than it falls so a downshift reads as
## a sweep rather than a jump. In neutral the throttle only opens the valve
## part way.
const RPM_OVERHANG := 150.0
const NEUTRAL_REV_FRACTION := 0.35
const NEEDLE_RATE_UP := 9.0
const NEEDLE_RATE_DOWN := 12.0

## Time constant of the steering input low-pass, in seconds. A keyboard is a
## binary input, so this filter — together with the proportional rate limiter
## in _update_steering — is what turns 0/1 key presses into the progressive
## wind-in an analog stick has.
const STEER_RESPONSE := 0.05

## Floors on the two proportional steering rates, in degrees per second. The
## wind-in and return rates scale with the distance left to travel (an
## exponential settle), which would otherwise creep toward the target forever
## over the last few degrees; the floors keep the settle snappy.
const STEER_WINDUP_FLOOR := 24.0
const STEER_RETURN_FLOOR := 16.0

## Derivative gain of the stability assist's PD yaw controller, and the clamp
## on the yaw-error rate it sees (teleports and respawns would otherwise spike
## it into the hundreds).
const ASSIST_YAW_DAMP := 0.10
const ASSIST_YAW_RATE_CLAMP := 6.0

## Gearbox guards. The reverse gates are bounded on *road speed* (signed
## speed_ms), not on total velocity, so a car sliding sideways at 150 km/h
## cannot accidentally select R. The R→forward gate also needs an upper
## bound: without it, W out of R at speed engaged 1st while the car was
## still doing 100+ km/h.
const REVERSE_ENGAGE_MAX_SPEED := 1.6
const R_TO_FWD_MAX_SPEED := 4.0
## Total-velocity bound for both gates. A signed speed collapses toward zero
## whenever the car is sideways or spinning, so |speed_ms| alone cannot tell
## "rolling to a stop" from "flung off the causeway at 150 km/h": the playtest
## logged R engaging at 156, 141, 123 and 92 km/h, all of them mid-spin with
## the brakes held. The downshift path already carries this honesty check.
const REVERSE_TOTAL_SPEED_MAX := 4.0
## A downshift re-multiplies engine torque by a taller ratio instantly; the
## 3→2→1 cascade used to deliver two torque snaps inside 0.21 s, which broke
## traction and rolled the car. Every downshift now gets this long a cut.
const DOWNSHIFT_TORQUE_CUT := 0.25
## Flip recovery is hysteretic: the timer only counts while the roof is
## clearly down (up dot < 0.2, no speed condition — crawling on the roof at
## 20 km/h still counts) and only resets once the car is clearly upright
## (up dot > 0.5). The dead band between the two stops the timer from
## flickering on a tilted car.
const FLIP_RECOVER_DOT := 0.2
const UPRIGHT_RESET_DOT := 0.5

@export_group("Chassis")
## Bodywork size. The visible shell is built around these numbers so the
## handling figures and what the player sees never drift apart.
@export var chassis_size := Vector3(1.98, 0.52, 4.56)
@export var curb_mass := 1560.0
@export var wheelbase := 2.72
@export var track_width := 1.72
@export var wheel_radius := 0.35
@export var wheel_width := 0.30
@export var mount_height := 0.0
@export var ride_height := 0.16
@export var centre_of_mass := Vector3(0.0, -0.18, 0.04)

@export_group("Engine")
@export var peak_torque := 720.0
@export var idle_rpm := 950.0
@export var redline_rpm := 8500.0
@export var engine_brake_torque := 70.0
@export var torque_curve_points := PackedVector2Array([
	Vector2(0.00, 0.58), Vector2(0.10, 0.76), Vector2(0.26, 0.90),
	Vector2(0.44, 1.00), Vector2(0.62, 0.99), Vector2(0.78, 0.93),
	Vector2(0.90, 0.82), Vector2(1.00, 0.62),
])
## Ratios are derived from the upshift speeds 55/90/135/185/250/330 km/h
## (ratio = shift_up_rpm / (27.285 * v_upshift * final_drive)). The old
## 3.42…0.71 spread put every upshift point in or past the drag-limited top
## speed of ~178 km/h, so gears 4–7 were dead metal: the box never left
## 1–3 no matter how far the throttle went.
@export var gear_ratios := PackedFloat32Array([5.40, 3.30, 2.20, 1.61, 1.19, 0.90, 0.72])
@export var reverse_ratio := -2.60
@export var final_drive := 3.55
@export var drivetrain_efficiency := 0.92
@export var shift_time := 0.13
@export var auto_shift := true
@export var shift_up_rpm := 8000.0
@export var shift_down_rpm := 2900.0
@export_enum("FWD", "RWD", "AWD") var drive_layout := 2

@export_group("Tyres")
@export var grip := 1.32
## Off-road grip used to be 0.55, which caps the climbable gradient at 29 degrees:
## functionally a hard wall everywhere off the tarmac, since hill terrain runs
## far steeper than that. 0.92 keeps the loose, slidey feel (you still break
## traction sideways) while letting the car climb a graded verge.
@export var offroad_grip := 0.92
@export var pacejka_b := 10.2
@export var pacejka_c := 1.55
@export var pacejka_e := 0.98
@export var rolling_resistance := 0.012
## Tyre relaxation length, in metres (brush model). The contact patch is a
## flexible band, so lateral force does not appear the instant the wheel is
## steered — the slip angle "catches up" over roughly this much travel. It is
## what makes turn-in progressive and filters bump and key-edge jitter out of
## the tyre forces.
@export var tyre_relaxation_length := 0.45

@export_group("Brakes")
@export var max_brake_torque := 5600.0
@export var handbrake_torque := 5200.0
@export var brake_bias := 0.60
@export var abs_enabled := true

@export_group("Aerodynamics")
@export var drag_area_front := 0.80
@export var drag_area_side := 1.35
@export var drag_area_top := 1.10
@export var downforce_area := 2.10
@export var downforce_balance := 0.44
@export var aero_pressure_offset := Vector3(0.0, 0.30, 0.60)

@export_group("Steering")
## Maximum lock of the virtual rack at standstill, in degrees.
@export var max_steer_degrees := 30.0
## Proportional gains of the virtual wheel, in 1/s. The rate at which the rack
## winds in or unwinds scales with the distance left to travel, so a key press
## eases into lock (fast at first, settling softly at full lock) and a release
## unwinds the same way — fast at first, gentle over the last few degrees —
## instead of moving at one fixed rate and stopping dead. A tap, whose target
## is small, therefore winds in slowly: a precise correction, the way an
## analog stick's small deflections do.
@export var steer_windup_gain := 7.0
@export var steer_return_gain := 5.5
## Caps on the two rates, in degrees per second. The return cap scales with
## speed in _update_steering so the rack self-centres at pace like a real car.
@export var steer_rate_up := 135.0
@export var steer_rate_down := 200.0
## Fraction of max lock that survives at the 306 km/h falloff reference.
@export var steer_falloff := 0.26
@export var stability_assist := 0.45
@export_range(0.5, 8.0, 0.1) var steer_wheel_ratio := 4.5

# ------------------------------------------------------------------ runtime

var wheels: Array = []
var road_network: RoadNetwork = null
## Ocean surface height, set by main from WorldSpec.sea_level. Anything the
## car body sinks below is drowned, not merely fallen.
var sea_level := 0.0

var throttle := 0.0
var brake_input := 0.0
var handbrake_input := 0.0
var steer_input := 0.0
var steer_angle := 0.0

var rpm := 950.0
var gear := 1
var shift_timer := 0.0
var speed_ms := 0.0

var on_road := true
var grounded := 0
var aero_drag := 0.0
var air_velocity := Vector3.ZERO
var headlights_on := false
var _headlights_forced_off := false
var _lights_night: bool = false
var _lights_on: bool = false
var _lights_brake_glow: bool = false
var _night_fill_light: OmniLight3D
var _tail_light_material: StandardMaterial3D
var _tail_lights: Array[OmniLight3D] = []
var _headlight_material: StandardMaterial3D
var _headlight_lenses: Array[MeshInstance3D] = []
var _cockpit_nodes: Array[MeshInstance3D] = []
var _cockpit_wheel: MeshInstance3D = null
var _cockpit_wheel_basis: Basis = Basis(Vector3.RIGHT, PI * 0.5)
var _brake_discs: Array[MeshInstance3D] = []
var _brake_disc_material: StandardMaterial3D = null

var _ground_y := -0.59
var _flip_timer := 0.0
var _stuck_timer := 0.0
var _reverse_hold := 0.0
var _prev_yaw_err := 0.0
var _lights: Array = []
var _chassis_visual: MeshInstance3D = null

class WheelState:
	var config: WheelConfig
	var steer := 0.0
	var compression := 0.0
	var grounded := false
	var contact := Vector3.ZERO
	var normal := Vector3.UP
	var load := 0.0
	var arb_force := 0.0
	var spin := 0.0
	## Relaxed (contact-patch) slip angle in radians. Lags the instantaneous
	## slip angle by the tyre relaxation length; see the tyre force pass.
	var alpha_relaxed := 0.0
	var visual: MeshInstance3D = null

# --------------------------------------------------------------------- setup

func _ready() -> void:
	mass = curb_mass
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	center_of_mass = centre_of_mass
	can_sleep = false
	# Godot's world default linear damp is 0.1 and bodies *add* to it. At 170 km/h
	# that is roughly 7 kN of phantom drag, which quietly capped the old car near
	# 90 km/h no matter how much torque the engine made. This car models its own
	# aero, so the engine's damping has to be replaced instead of combined.
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0
	angular_damp = 0.4
	collision_layer = 2
	collision_mask = 1
	set("continuous_cd", true)

	_ground_y = mount_height - p_wheel_rest_length() - wheel_radius
	_build_collision()
	_build_wheels()
	_build_visuals()
	_update_lights()

func p_wheel_rest_length() -> float:
	return 0.24

## How far the body origin has to sit above the road so the tyres just clear it.
func spawn_clearance() -> float:
	return p_wheel_rest_length() + wheel_radius - mount_height + 0.04

## Spring sag with the car at rest: the mesh is built around this offset so the
## wheels sit inside the arches instead of hanging under them.
func _static_sag() -> float:
	var spring := 0.0
	for w in wheels:
		spring += w.config.spring_rate
	spring = maxf(spring / maxf(float(wheels.size()), 1.0), 1.0)
	return clampf(mass * 9.81 / (spring * maxf(float(wheels.size()), 1.0)), 0.0, 0.14)

func _build_collision() -> void:
	if _has_shape():
		return
	# The collider wraps the visible body, not just a thin floor pan, so the car
	# cannot slide its roof through a boulder.
	var height := 0.96
	var shape := BoxShape3D.new()
	shape.size = Vector3(chassis_size.x, height, chassis_size.z)
	var node := CollisionShape3D.new()
	node.name = "Chassis"
	node.shape = shape
	node.position = Vector3(0.0, _ground_y + ride_height + height * 0.5, 0.0)
	add_child(node)

func _has_shape() -> bool:
	for child in get_children():
		if child is CollisionShape3D:
			return true
	return false

func _build_wheels() -> void:
	var half_track := track_width * 0.5
	var half_base := wheelbase * 0.5
	var mounts := [
		Vector3(-half_track, mount_height, -half_base),
		Vector3(half_track, mount_height, -half_base),
		Vector3(-half_track, mount_height, half_base),
		Vector3(half_track, mount_height, half_base),
	]
	var labels := ["FL", "FR", "RL", "RR"]
	wheels.clear()
	for i in 4:
		var config := WheelConfig.new()
		config.label = labels[i]
		config.mount = mounts[i]
		config.radius = wheel_radius
		config.width = wheel_width
		config.rest_length = p_wheel_rest_length()
		config.max_travel = 0.13
		config.is_front = i < 2
		config.is_steering = i < 2
		config.is_driven = _is_driven_wheel(i)
		config.brake_share = (brake_bias if i < 2 else 1.0 - brake_bias) * 0.5
		config.anti_roll = 16000.0 if i < 2 else 12000.0
		config.spring_rate = 54000.0 if i < 2 else 62000.0
		config.damper_rate = 4600.0 if i < 2 else 5200.0
		config.bump_rate = 240000.0
		var state := WheelState.new()
		state.config = config
		wheels.append(state)

func _is_driven_wheel(index: int) -> bool:
	match drive_layout:
		0:
			return index < 2
		2:
			return true
		_:
			return index >= 2

# ------------------------------------------------------------------- physics

func _physics_process(delta: float) -> void:
	_read_continuous_input(delta)
	# Polled rather than event-driven: a reset must work even if some other node
	# swallowed the key event, which is the one control a stuck player needs.
	if Input.is_action_just_pressed("reset_car"):
		request_respawn.emit()
	if Input.is_action_just_pressed("headlights"):
		if Weather.is_night():
			_headlights_forced_off = not _headlights_forced_off
			headlights_on = not _headlights_forced_off
		else:
			headlights_on = not headlights_on
			_headlights_forced_off = false
		_update_lights()
	_update_steering(delta)
	_update_transmission(delta)

	var basis := global_transform.basis
	var up := basis.y.normalized()
	var fwd := (-basis.z).normalized()
	speed_ms = linear_velocity.dot(fwd)

	_update_ground_state()
	_update_engine(delta)
	_simulate_wheels(delta, up, fwd)
	_apply_aero(up, fwd)
	_apply_body_drag(delta)
	_update_visuals(delta)
	_update_lights()
	_apply_hill_hold()
	_check_recovery(delta)

func _read_continuous_input(delta: float) -> void:
	throttle = Input.get_action_strength("accelerate")
	brake_input = Input.get_action_strength("brake")
	handbrake_input = Input.get_action_strength("handbrake")
	# Sign convention: positive steer_input turns the car LEFT, matching the
	# wheel rack and the yaw assist — the original code used left - right.
	var raw := Input.get_action_strength("steer_left") - Input.get_action_strength("steer_right")
	# Light low-pass on the raw input: a tapped key or a twitchy stick no
	# longer jumps the target, and the slew limiter does the rest of the
	# analog feel. A gamepad's fractional stick values pass through as-is.
	steer_input = lerpf(steer_input, raw, 1.0 - exp(-delta / STEER_RESPONSE))

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("shift_up"):
		_manual_shift(1)
	elif event.is_action_pressed("shift_down"):
		_manual_shift(-1)
	elif event.is_action_pressed("toggle_gearbox"):
		auto_shift = not auto_shift

func _update_steering(delta: float) -> void:
	# Speed-sensitive lock. The falloff is referenced to a supercar's speed
	# range, not a hatchback's: the wheel still has meaningful lock at 150
	# km/h and only goes vague near 300. The exponent is deliberately above 1
	# (a soft knee): full lock is held close to standstill and the drop-away
	# only really begins past half the falloff reference, so the wheel feels
	# weighted at pace instead of going vague early.
	var speed_ratio := clampf(absf(speed_ms) / 85.0, 0.0, 1.0)
	var limit := deg_to_rad(max_steer_degrees) * (
		1.0 - (1.0 - steer_falloff) * pow(speed_ratio, 1.35))
	var target := steer_input * limit

	# Exponentially eased virtual wheel: the rate is proportional to the
	# distance left to travel, so a key press eases into lock (fast at first,
	# settling softly at full lock) and a release unwinds the same way —
	# fast at first, gentle over the last few degrees — instead of moving at
	# one fixed rate and stopping dead. The floors keep the settle snappy
	# over the final fraction of a degree; the caps bound the worst case.
	var remaining := absf(target - steer_angle)
	var rate: float
	if absf(target) > absf(steer_angle):
		rate = maxf(steer_windup_gain * remaining, deg_to_rad(STEER_WINDUP_FLOOR))
		rate = minf(rate, deg_to_rad(steer_rate_up))
	else:
		rate = maxf(steer_return_gain * remaining, deg_to_rad(STEER_RETURN_FLOOR))
		rate = minf(rate, deg_to_rad(steer_rate_down) * (1.0 + 0.8 * speed_ratio))
	steer_angle = move_toward(steer_angle, target, rate * delta)
	for w in wheels:
		if w.config.is_steering:
			w.steer = steer_angle
	if _cockpit_wheel != null and is_instance_valid(_cockpit_wheel):
		_cockpit_wheel.basis = _cockpit_wheel_basis * Basis(Vector3.UP, steer_angle * steer_wheel_ratio)

func _manual_shift(direction: int) -> void:
	if auto_shift:
		return
	var next := gear + direction
	if next > gear_ratios.size():
		return
	if next < -1:
		return
	gear = next
	shift_timer = shift_time
	gear_changed.emit(gear)

func _update_transmission(delta: float) -> void:
	shift_timer = maxf(0.0, shift_timer - delta)

	# R → 1st: W is the "go" pedal in reverse, but the bound on |speed|
	# matters — without it, a car still rolling forward at 100+ km/h would
	# drop into 1st the moment W was tapped (the gate only asked for
	# "not moving backwards yet").
	if gear == -1 and throttle > 0.15 and absf(speed_ms) < R_TO_FWD_MAX_SPEED \
			and linear_velocity.length() < REVERSE_TOTAL_SPEED_MAX:
		gear = 1
		shift_timer = shift_time * 1.2
		gear_changed.emit(gear)
		return
	# Reverse: a short hold is enough, and the speed window is wide enough to
	# catch a car that is still rolling a little instead of silently braking.
	# The window is on |speed_ms| so braking from 150 km/h — which reads as a
	# big *positive* signed speed, not a big total one — no longer counts.
	# The total-velocity bound covers the opposite failure: a car that leaves
	# the road at 150 km/h and starts spinning has its signed speed collapse
	# while the total velocity is still enormous.
	if gear == 1 and brake_input > 0.6 and throttle < 0.1 \
			and absf(speed_ms) < REVERSE_ENGAGE_MAX_SPEED \
			and linear_velocity.length() < REVERSE_TOTAL_SPEED_MAX:
		_reverse_hold += delta
		if _reverse_hold > 0.25:
			_reverse_hold = 0.0
			gear = -1
			shift_timer = shift_time * 1.4
			gear_changed.emit(gear)
			return
	else:
		_reverse_hold = 0.0

	if not auto_shift or shift_timer > 0.0:
		return
	# Decisions use the rpm the current gear *implies* at this road speed, not
	# the lagging tachometer value. Reading the tachometer made every upshift
	# drop rpm below the downshift threshold, so the box hunted 1-2 forever and
	# the car was stuck at the speed of second gear.
	var implied := _rpm_for_gear(gear)
	if gear >= 1 and gear < gear_ratios.size() and implied > shift_up_rpm:
		gear += 1
		shift_timer = shift_time
		gear_changed.emit(gear)
	elif gear > 1 and implied < shift_down_rpm:
		# A downshift is only honest if the car is actually travelling where
		# it points. Mid-slide (spins, drifts, sideways on the causeway) the
		# signed speed collapses while total velocity is huge, and the old
		# code happily dropped gears and shoved a taller ratio into the
		# contact patch. A car on its roof reads the same way — the speed
		# check alone let the box re-ratio while the flip-respawn was still
		# counting down — so orientation gates it too.
		var aligned := absf(speed_ms) > 0.6 * linear_velocity.length()
		var upright := global_transform.basis.y.dot(Vector3.UP) > FLIP_RECOVER_DOT
		if aligned and upright:
			gear -= 1
			shift_timer = maxf(shift_timer, DOWNSHIFT_TORQUE_CUT)
			gear_changed.emit(gear)

func _current_ratio() -> float:
	if gear == -1:
		return reverse_ratio
	if gear == 0:
		return 0.0
	return gear_ratios[clampi(gear - 1, 0, gear_ratios.size() - 1)]

func _driven_wheel_count() -> int:
	var count := 0
	for w in wheels:
		if w.config.is_driven:
			count += 1
	return maxi(count, 1)

## Engine speed that the current road speed implies in a given gear.
func _rpm_for_gear(g: int) -> float:
	var ratio := 0.0
	if g == -1:
		ratio = absf(reverse_ratio)
	elif g > 0:
		ratio = absf(gear_ratios[clampi(g - 1, 0, gear_ratios.size() - 1)])
	var wheel_rpm := absf(speed_ms) / (TAU * wheel_radius) * 60.0
	return clampf(wheel_rpm * ratio * final_drive, idle_rpm, redline_rpm + RPM_OVERHANG)

func _update_engine(delta: float) -> void:
	var target := _rpm_for_gear(gear)
	if gear == 0:
		target = idle_rpm + throttle * (redline_rpm - idle_rpm) * NEUTRAL_REV_FRACTION
	# The needle lags the wheels a little, but it never falls to idle during a
	# shift: that artefact is what used to trip the downshift logic.
	var rate := NEEDLE_RATE_UP if target > rpm else NEEDLE_RATE_DOWN
	rpm = lerpf(rpm, target, 1.0 - exp(-rate * delta))

func _torque_at(normalised: float) -> float:
	var points := torque_curve_points
	if points.is_empty():
		return 1.0
	if points.size() == 1:
		return points[0].y
	var x := clampf(normalised, 0.0, 1.0)
	for i in range(points.size() - 1):
		var a := points[i]
		var b := points[i + 1]
		if x >= a.x and x <= b.x:
			var span := maxf(b.x - a.x, 0.0001)
			return lerpf(a.y, b.y, (x - a.x) / span)
	return points[points.size() - 1].y

## Longitudinal force at one driven wheel. In reverse S is the throttle and W
## is the brake (see the pedal convention in the class comment), which is why
## the pedal is picked per gear instead of always using `throttle`.
func _drive_force_per_wheel() -> float:
	var ratio := _current_ratio()
	if is_zero_approx(ratio) or shift_timer > 0.0:
		return 0.0
	var pedal: float = brake_input if gear < 1 else throttle
	var norm := clampf((rpm - idle_rpm) / (redline_rpm - idle_rpm), 0.0, 1.0)
	var per_wheel := 1.0 / float(_driven_wheel_count())
	if pedal < 0.03:
		# Closed throttle: engine braking, scaled by rpm so it fades at idle.
		var drag_torque := engine_brake_torque * (0.35 + 0.65 * norm)
		return -signf(ratio) * drag_torque * absf(ratio) * final_drive * 0.12 / wheel_radius * per_wheel
	var torque := _torque_at(norm) * peak_torque * pedal
	if rpm > redline_rpm - 40.0:
		torque = 0.0
	var wheel_torque := torque * ratio * final_drive * drivetrain_efficiency
	return wheel_torque / wheel_radius * per_wheel

func _update_ground_state() -> void:
	if road_network != null:
		var info: Dictionary = road_network.nearest(global_position.x, global_position.z)
		on_road = bool(info["inside"])
	else:
		on_road = true

# ---------------------------------------------------------------- suspension

func _simulate_wheels(delta: float, up: Vector3, fwd: Vector3) -> void:
	var space := get_world_3d().direct_space_state

	# Pass 1: raycast, compression, anti-roll bar bookkeeping.
	var grounded_count := 0
	for w in wheels:
		var mount: Vector3 = global_transform * w.config.mount
		var ray_len: float = w.config.rest_length + w.config.radius
		var query := PhysicsRayQueryParameters3D.create(mount, mount - up * ray_len, 1, [get_rid()])
		query.collide_with_areas = false
		query.collide_with_bodies = true
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			w.grounded = false
			w.compression = 0.0
			w.load = 0.0
			w.arb_force = 0.0
			continue
		w.grounded = true
		grounded_count += 1
		w.contact = hit["position"]
		w.normal = (hit["normal"] as Vector3).normalized()
		w.compression = clampf(ray_len - mount.distance_to(w.contact), 0.0, w.config.max_travel + 0.10)
	grounded = grounded_count

	for pair in [[0, 1], [2, 3]]:
		var a: WheelState = wheels[pair[0]]
		var b: WheelState = wheels[pair[1]]
		var delta_comp := 0.0
		if a.grounded and b.grounded:
			delta_comp = a.compression - b.compression
		a.arb_force = delta_comp * a.config.anti_roll
		b.arb_force = -delta_comp * b.config.anti_roll

	# Pass 2: springs and contact patch forces.
	var mu_base := (grip if on_road else offroad_grip) * Weather.grip_multiplier

	for w in wheels:
		if not w.grounded:
			continue
		var mount: Vector3 = global_transform * w.config.mount
		var mount_vel: Vector3 = linear_velocity + angular_velocity.cross(mount - global_position)
		var v_up := mount_vel.dot(up)

		var spring: float = w.config.spring_rate * w.compression - w.config.damper_rate * v_up
		if w.compression > w.config.max_travel:
			spring += w.config.bump_rate * (w.compression - w.config.max_travel)
		spring = maxf(spring + w.arb_force, 0.0)
		apply_force(up * spring, mount - global_position)
		w.load = spring

		# --- tyre frame -------------------------------------------------
		var steer_basis := Basis(up, w.steer)
		var wheel_fwd: Vector3 = (steer_basis * fwd).normalized()
		var contact_offset: Vector3 = w.contact - global_position
		var contact_vel: Vector3 = linear_velocity + angular_velocity.cross(contact_offset)
		wheel_fwd = (wheel_fwd - w.normal * wheel_fwd.dot(w.normal)).normalized()
		var wheel_side: Vector3 = wheel_fwd.cross(w.normal).normalized()
		if wheel_side.length_squared() < 0.5:
			continue

		var v_long := contact_vel.dot(wheel_fwd)
		var v_lat := contact_vel.dot(wheel_side)
		w.spin += (v_long / w.config.radius) * delta

		var mu := mu_base
		var is_handbraking: bool = handbrake_input > 0.05 and not w.config.is_front
		if is_handbraking:
			mu *= 0.45

		var max_grip := mu * maxf(w.load, 1.0)

		# Pacejka magic formula for lateral grip.
		#
		# Tyre relaxation length (brush model): the contact patch is a
		# flexible band, so lateral force only appears after the wheel has
		# travelled a fraction of a metre. The instantaneous slip angle is
		# therefore low-passed by the distance covered — a first-order lag
		# whose time constant is exactly the relaxation length — and the
		# *relaxed* angle is what feeds the magic formula. This is the main
		# thing that makes turn-in progressive instead of instantly bitey.
		var denom := maxf(absf(v_long), 1.4)
		var alpha_inst := atan2(v_lat, denom)
		var alpha: float
		if w.grounded and absf(v_long) > 0.35:
			var lag := clampf(absf(v_long) * delta / maxf(tyre_relaxation_length, 0.05), 0.0, 1.0)
			alpha = lerpf(w.alpha_relaxed, alpha_inst, lag)
			w.alpha_relaxed = alpha
		else:
			# Airborne or crawling: the patch has nothing to lag against.
			w.alpha_relaxed = 0.0
			alpha = 0.0
		var bx: float = pacejka_b * alpha
		var magic := sin(pacejka_c * atan(bx - pacejka_e * (bx - atan(bx))))
		var lat_force := -max_grip * magic

		# Longitudinal demand from engine and brakes.
		var long_force := 0.0
		if w.config.is_driven:
			long_force += _drive_force_per_wheel()

		# Brakes work against forward motion; in reverse the pedals swap
		# roles, so W is the brake until the gearbox is back in first. This
		# mirrors `_drive_force_per_wheel` exactly: drive pedal = brake_input
		# in R, brake pedal = throttle in R, never both at once.
		var brake_pedal := 0.0
		if gear >= 1:
			brake_pedal = brake_input
		elif throttle > 0.02:
			brake_pedal = throttle
		var brake_force: float = brake_pedal * max_brake_torque * w.config.brake_share / w.config.radius
		if is_handbraking:
			brake_force += handbrake_input * handbrake_torque * 0.5 / w.config.radius
		if brake_force > 0.0:
			if abs_enabled:
				brake_force = minf(brake_force, max_grip * 1.05)
			long_force -= clampf(v_long * 5200.0, -brake_force, brake_force)

		# Combined slip: nothing can exceed the friction circle.
		var combined := Vector2(lat_force, long_force)
		var max_total := max_grip
		if combined.length() > max_total:
			combined = combined.normalized() * max_total

		apply_force(wheel_side * combined.x + wheel_fwd * combined.y, contact_offset)

	# Stability assist keeps the car pointing where the driver asks; it is a
	# keyboard helper, so it is deliberately gentle. It is a PD controller on
	# the yaw error: the P term aims the car at the target yaw rate, the D
	# term (damped and clamped against respawn spikes) bleeds off oscillation
	# so the assist settles instead of buzzing around the target.
	if stability_assist > 0.0 and grounded >= 3:
		var yaw_target := steer_angle * speed_ms * 0.55
		var yaw_actual := angular_velocity.dot(up)
		var yaw_err_rate := (yaw_actual - _prev_yaw_err) / delta
		_prev_yaw_err = yaw_actual
		yaw_err_rate = clampf(yaw_err_rate, -ASSIST_YAW_RATE_CLAMP, ASSIST_YAW_RATE_CLAMP)
		apply_torque(up * (yaw_target - yaw_actual - ASSIST_YAW_DAMP * yaw_err_rate) * mass * stability_assist * 2.0)

# ---------------------------------------------------------------- aerodynamics

func _apply_aero(up: Vector3, fwd: Vector3) -> void:
	var rho: float = maxf(Weather.air_density, 0.5)
	var wind: Vector3 = Weather.wind
	air_velocity = linear_velocity - wind
	var air_speed := air_velocity.length()
	if air_speed < 0.05:
		aero_drag = 0.0
		return

	var basis := global_transform.basis
	var local := basis.inverse() * air_velocity
	var dynamic := 0.5 * rho * air_speed

	# Each axis gets its own effective area: a car is far slicker head-on than
	# it is sideways, which is what makes a crosswind push it around.
	var side_force := -drag_area_side * local.x * dynamic
	var drag_local := Vector3(
		side_force,
		-drag_area_top * local.y * dynamic,
		-drag_area_front * local.z * dynamic
	)
	aero_drag = drag_local.length()

	# Side force acts at the centre of pressure, not the centre of mass, so the
	# car naturally weathervanes into a crosswind.
	apply_force(basis * Vector3(side_force, 0.0, 0.0), basis * aero_pressure_offset)
	apply_central_force(basis * Vector3(0.0, drag_local.y, drag_local.z))

	# Downforce grows with the square of forward speed and is split between the
	# axles so the aero balance can be tuned. Offsets stay body-relative.
	var forward_speed := absf(local.z)
	var downforce := 0.5 * rho * downforce_area * forward_speed * forward_speed
	if downforce > 0.0:
		var front_offset := basis * Vector3(0.0, 0.05, -wheelbase * 0.5)
		var rear_offset := basis * Vector3(0.0, 0.05, wheelbase * 0.5)
		apply_force(-up * downforce * downforce_balance, front_offset)
		apply_force(-up * downforce * (1.0 - downforce_balance), rear_offset)

func _apply_body_drag(_delta: float) -> void:
	var speed := linear_velocity.length()
	if speed < 0.05:
		return
	var crr := rolling_resistance * (1.0 if on_road else 5.0)
	apply_central_force(-linear_velocity.normalized() * crr * mass * 9.81)

	# Kill the last few centimetres per second so the car settles instead of
	# shivering on its springs.
	if speed < 0.4 and throttle < 0.02 and brake_input < 0.02:
		apply_central_force(-linear_velocity * mass * 2.5)

## A car with an automatic gearbox must not roll away while the driver is off
## the pedals. The spawn used to sit on a 10 degree grade and the car reached
## 38 km/h untouched; gravity along the slope beats rolling resistance and idle
## engine braking, so an explicit hold is needed rather than a stronger damper.
func _apply_hill_hold() -> void:
	if throttle > 0.02 or brake_input > 0.02:
		return
	if absf(speed_ms) > HOLD_SPEED:
		return
	var horizontal := Vector3(linear_velocity.x, 0.0, linear_velocity.z)
	if horizontal.length() > HOLD_GRIP_SPEED:
		# Still creeping: brake it, hard enough to beat a 15 degree slope.
		apply_central_force(-horizontal.normalized() * mass * HOLD_DECEL)
		return
	# Effectively stopped: pin it. Vertical motion is left alone so the
	# suspension keeps settling, and only yaw is locked — locking pitch and roll
	# would hold the body level on a slope instead of letting it lean.
	linear_velocity = Vector3(0.0, linear_velocity.y, 0.0)
	angular_velocity = Vector3(angular_velocity.x, 0.0, angular_velocity.z)

func _check_recovery(delta: float) -> void:
	var up_dot := global_transform.basis.y.dot(Vector3.UP)
	# Hysteretic: count only while clearly upside down, reset only once
	# clearly upright. The old version required |v| < 3 m/s to count, so a
	# car that flipped and kept crawling on its roof — up_dot stuck below 0.2
	# the whole time — never respawned, and the stuck-timer below never fired
	# either because the car *was* moving.
	if up_dot > UPRIGHT_RESET_DOT:
		_flip_timer = 0.0
	elif up_dot < FLIP_RECOVER_DOT:
		_flip_timer += delta
		if _flip_timer > 2.5:
			_flip_timer = 0.0
			request_respawn.emit()

	# Fell through the world or drove into the sea: the body is drowned once
	# it clears the water surface by a margin (splash and beach shallows do
	# not count). The old -6 m threshold let the car sink six metres under
	# before the road network's nearest-point query could put it back.
	if global_position.y < sea_level - 0.5:
		request_respawn.emit()
		return

	# Wedged against a bank, high-centred or beached on a slope: the player is
	# asking for throttle or brake and the car has not moved for a while, so put
	# it back on the road instead of leaving them stuck off-track.
	var wants_drive := throttle > 0.5 or brake_input > 0.5
	if wants_drive and linear_velocity.length() < 0.7 and angular_velocity.length() < 0.6:
		_stuck_timer += delta
		if _stuck_timer > 4.0:
			_stuck_timer = 0.0
			request_respawn.emit()
	else:
		_stuck_timer = 0.0

# --------------------------------------------------------------------- public

func speed_kmh() -> float:
	return linear_velocity.length() * 3.6

func gear_label() -> String:
	if gear == -1:
		return "R"
	if gear == 0:
		return "N"
	return str(gear)

func respawn_at(xform: Transform3D) -> void:
	global_transform = xform
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	gear = 1
	rpm = idle_rpm
	shift_timer = 0.0
	steer_angle = 0.0
	steer_input = 0.0
	_prev_yaw_err = 0.0
	for w in wheels:
		w.alpha_relaxed = 0.0
	_flip_timer = 0.0
	_stuck_timer = 0.0
	_reverse_hold = 0.0
	gear_changed.emit(gear)

# -------------------------------------------------------------------- visuals

func _build_visuals() -> void:
	if OS.get_environment("OWD_FLAGS").find("nocargeo") >= 0:
		return
	if _build_imported_car_visual():
		_build_brake_discs()
		_build_cockpit_interior()
		_build_vehicle_lights()
		return
	_chassis_visual = MeshInstance3D.new()
	_chassis_visual.name = "Body"
	_chassis_visual.mesh = _make_body_mesh()
	_chassis_visual.material_override = _paint_material()
	add_child(_chassis_visual)

	var wheel_mesh := _make_wheel_mesh(wheel_radius, wheel_width)
	var rubber := StandardMaterial3D.new()
	rubber.vertex_color_use_as_albedo = true
	rubber.metallic = 0.10
	rubber.roughness = 0.78
	for w in wheels:
		var node := MeshInstance3D.new()
		node.name = "Wheel_" + w.config.label
		node.mesh = wheel_mesh
		node.material_override = rubber
		node.transform = Transform3D(Basis(), Vector3(0, w.config.mount.y - w.config.rest_length, 0))
		add_child(node)
		w.visual = node

	_build_brake_discs()
	_build_cockpit_interior()
	_build_vehicle_lights()

func _build_imported_car_visual() -> bool:
	if EXTERNAL_CAR_SCENE == null:
		return false
	var model := EXTERNAL_CAR_SCENE.instantiate()
	if model == null:
		return false
	model.name = "ImportedSportsCar"
	# Source GLB is 1.90 m long. Scale uniformly to the existing 4.56 m chassis.
	var scale_factor := chassis_size.z / 1.900553
	model.scale = Vector3.ONE * scale_factor
	model.rotation.y = PI # GLB faces +Z; this car drives toward -Z.
	model.position.y = _ground_y + 0.268105 * scale_factor
	var source_mesh := _find_mesh_instance(model)
	if source_mesh == null or source_mesh.mesh == null or source_mesh.mesh.get_surface_count() != 1:
		model.queue_free()
		return false
	var arrays := source_mesh.mesh.surface_get_arrays(0)
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if vertices.is_empty() or normals.size() != vertices.size() or uvs.size() != vertices.size() or indices.is_empty():
		model.queue_free()
		return false

	# The source car is one mesh, but its four tyre islands are spatially separate.
	# Split their triangles so the wheels keep steering and suspension animation.
	var source_centers: Array[Vector3] = [
		Vector3(-0.36, -0.15, 0.55), Vector3(0.36, -0.15, 0.55),
		Vector3(-0.36, -0.15, -0.59), Vector3(0.36, -0.15, -0.59),
	]
	var body_tool := SurfaceTool.new()
	body_tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var wheel_tools: Array[SurfaceTool] = []
	var wheel_vertex_counts: Array[int] = [0, 0, 0, 0]
	for _i in 4:
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		wheel_tools.append(tool)
	for tri in range(0, indices.size(), 3):
		var i0 := indices[tri]
		var i1 := indices[tri + 1]
		var i2 := indices[tri + 2]
		var center := (vertices[i0] + vertices[i1] + vertices[i2]) / 3.0
		var wheel_id := _classify_car_wheel(center, source_centers)
		if wheel_id < 0:
			_append_car_triangle(body_tool, vertices, normals, uvs, i0, i1, i2, Vector3.ZERO, scale_factor, false)
		else:
			_append_car_triangle(wheel_tools[wheel_id], vertices, normals, uvs, i0, i1, i2, source_centers[wheel_id], scale_factor, true)
			wheel_vertex_counts[wheel_id] += 3
	body_tool.generate_tangents()
	var body_mesh := body_tool.commit()
	var surface_material: Material = _upgrade_car_material(source_mesh.get_active_material(0))
	if body_mesh.get_surface_count() > 0:
		body_mesh.surface_set_material(0, surface_material)
	source_mesh.mesh = body_mesh
	for wheel_id in 4:
		# Some source wheel islands are absent from the model. Asking an empty
		# SurfaceTool to make tangents logs an error during every game startup.
		if wheel_vertex_counts[wheel_id] == 0:
			continue
		wheel_tools[wheel_id].generate_tangents()
		var wheel_mesh := wheel_tools[wheel_id].commit()
		if wheel_mesh.get_surface_count() == 0:
			continue
		wheel_mesh.surface_set_material(0, surface_material)
		var wheel_instance := MeshInstance3D.new()
		wheel_instance.name = "ImportedWheel_%d" % wheel_id
		wheel_instance.mesh = wheel_mesh
		# Source +Z is rotated to vehicle -Z; the source wheel's left/right is
		# therefore mirrored when mapped to the vehicle's configured corners.
		var vehicle_x := -source_centers[wheel_id].x * scale_factor
		var vehicle_z := -source_centers[wheel_id].z * scale_factor
		var wheel_state: WheelState = _nearest_wheel_state(vehicle_x, vehicle_z)
		if wheel_state != null:
			wheel_state.visual = wheel_instance
			wheel_instance.position = Vector3(vehicle_x, wheel_state.config.mount.y - wheel_state.config.rest_length, vehicle_z)
			add_child(wheel_instance)
	add_child(model)
	return true

## The imported CC0 car is an exterior-only opaque mesh. These low-cost interior
## pieces sit behind the windshield and make the cockpit camera feel anchored.
func _build_cockpit_interior() -> void:
	var dash_material := StandardMaterial3D.new()
	dash_material.albedo_color = Color(0.035, 0.045, 0.055)
	dash_material.metallic = 0.18
	dash_material.roughness = 0.62
	var dash := MeshInstance3D.new()
	dash.name = "CockpitDashboard"
	var dash_mesh := BoxMesh.new()
	dash_mesh.size = Vector3(1.42, 0.16, 0.40)
	dash.mesh = dash_mesh
	dash.material_override = dash_material
	dash.position = Vector3(0.0, 0.68, -0.40)
	dash.visible = false
	add_child(dash)
	_cockpit_nodes.append(dash)

	var wheel_material := StandardMaterial3D.new()
	wheel_material.albedo_color = Color(0.025, 0.030, 0.034)
	wheel_material.metallic = 0.22
	wheel_material.roughness = 0.38
	var steering_wheel := MeshInstance3D.new()
	steering_wheel.name = "CockpitSteeringWheel"
	var rim := TorusMesh.new()
	rim.inner_radius = 0.135
	rim.outer_radius = 0.175
	rim.rings = 16
	rim.ring_segments = 12
	steering_wheel.mesh = rim
	steering_wheel.material_override = wheel_material
	steering_wheel.transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0.0, 0.79, 0.02))
	steering_wheel.visible = false
	add_child(steering_wheel)
	_cockpit_nodes.append(steering_wheel)
	var hub := MeshInstance3D.new()
	hub.name = "CockpitSteeringHub"
	var hub_mesh := CylinderMesh.new()
	hub_mesh.top_radius = 0.043
	hub_mesh.bottom_radius = 0.052
	hub_mesh.height = 0.07
	hub.mesh = hub_mesh
	hub.material_override = wheel_material
	hub.transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5), Vector3(0.0, 0.79, 0.02))
	hub.visible = false
	add_child(hub)
	_cockpit_nodes.append(hub)

	# Three spokes as children of the torus wheel so they spin with it. The
	# ring lies in the wheel's local XZ plane, so the spokes radiate along it.
	for i in 3:
		var phi := deg_to_rad(120.0 * float(i))
		var spoke := MeshInstance3D.new()
		spoke.name = "CockpitSpoke%d" % i
		var spoke_mesh := BoxMesh.new()
		spoke_mesh.size = Vector3(0.018, 0.016, 0.14)
		spoke.mesh = spoke_mesh
		spoke.material_override = wheel_material
		spoke.transform = Transform3D(Basis(Vector3.UP, phi), Vector3(sin(phi), 0.0, cos(phi)) * 0.095)
		spoke.visible = false
		steering_wheel.add_child(spoke)
		_cockpit_nodes.append(spoke)

	_cockpit_wheel = steering_wheel
	_cockpit_wheel_basis = steering_wheel.basis

func set_cockpit_view(active: bool) -> void:
	for node in _cockpit_nodes:
		if is_instance_valid(node):
			node.visible = active

## Keep the imported PBR texture maps, but give the body a richer red paint tone
## and a soft clearcoat highlight. The source mesh uses one packed material
## atlas, so the small neutral tint also leaves the dark glass, tyres and trim
## recognizable instead of replacing their authored textures.
func _upgrade_car_material(source: Material) -> Material:
	if not source is StandardMaterial3D:
		return source
	var paint := (source as StandardMaterial3D).duplicate() as StandardMaterial3D
	paint.albedo_color = paint.albedo_color * Color(0.96, 0.84, 0.84)
	paint.metallic_specular = 0.82
	paint.clearcoat_enabled = true
	paint.clearcoat = 0.78
	paint.clearcoat_roughness = 0.10
	return paint

func _find_mesh_instance(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D:
		return node
	for child in node.get_children():
		var found := _find_mesh_instance(child)
		if found != null:
			return found
	return null

func _classify_car_wheel(point: Vector3, centers: Array[Vector3]) -> int:
	if absf(point.x) < 0.27:
		return -1
	var best_id := -1
	var best_distance := 1.0e20
	for i in centers.size():
		var center: Vector3 = centers[i]
		var radius := Vector2(point.y - center.y, point.z - center.z).length()
		if radius < best_distance:
			best_distance = radius
			best_id = i
	return best_id if best_distance < 0.135 else -1

func _append_car_triangle(
	tool: SurfaceTool, vertices: PackedVector3Array, normals: PackedVector3Array,
	uvs: PackedVector2Array, i0: int, i1: int, i2: int, center: Vector3,
	scale_factor: float, wheel: bool
) -> void:
	for index in [i0, i1, i2]:
		var vertex: Vector3 = vertices[index]
		var normal: Vector3 = normals[index]
		if wheel:
			vertex -= center
			vertex = Vector3(-vertex.x, vertex.y, -vertex.z) * scale_factor
			normal = Vector3(-normal.x, normal.y, -normal.z).normalized()
		tool.set_normal(normal)
		tool.set_uv(uvs[index])
		tool.add_vertex(vertex)

func _nearest_wheel_state(x: float, z: float) -> WheelState:
	var best: WheelState
	var best_distance := 1.0e20
	for item in wheels:
		var state: WheelState = item
		var d := Vector2(state.config.mount.x - x, state.config.mount.z - z).length_squared()
		if d < best_distance:
			best_distance = d
			best = state
	return best

func _build_vehicle_lights() -> void:
	_lights.clear()
	_tail_lights.clear()
	_headlight_lenses.clear()
	_night_fill_light = OmniLight3D.new()
	_night_fill_light.name = "NightBodyFill"
	_night_fill_light.position = Vector3(0.0, 1.0, 0.0)
	_night_fill_light.light_color = Color(0.72, 0.82, 1.0)
	_night_fill_light.light_energy = 1.8
	_night_fill_light.omni_range = 7.0
	_night_fill_light.omni_attenuation = 1.4
	_night_fill_light.shadow_enabled = false
	_night_fill_light.visible = false
	add_child(_night_fill_light)
	_tail_light_material = StandardMaterial3D.new()
	_tail_light_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_tail_light_material.albedo_color = Color(0.48, 0.012, 0.008)
	_tail_light_material.emission_enabled = true
	_tail_light_material.emission = Color(1.0, 0.018, 0.006)
	_tail_light_material.emission_energy_multiplier = 1.4
	for side in [-1.0, 1.0]:
		var lens := MeshInstance3D.new()
		lens.name = "TailLamp"
		var lens_mesh := BoxMesh.new()
		lens_mesh.size = Vector3(0.38, 0.075, 0.045)
		lens.mesh = lens_mesh
		lens.material_override = _tail_light_material
		lens.position = Vector3(0.61 * side, -0.015, 2.22)
		add_child(lens)
		var glow := OmniLight3D.new()
		glow.name = "TailLampGlow"
		glow.position = Vector3(0.61 * side, 0.08, 2.28)
		glow.light_color = Color(1.0, 0.018, 0.006)
		glow.light_energy = 0.38
		glow.omni_range = 5.5
		glow.omni_attenuation = 1.7
		glow.shadow_enabled = false
		add_child(glow)
		_tail_lights.append(glow)
	for side in [-1.0, 1.0]:
		var light := SpotLight3D.new()
		light.name = "Headlight"
		light.position = Vector3(0.67 * side, 0.08, -2.05)
		light.spot_range = 100.0
		light.spot_angle = 42.0
		light.spot_attenuation = 1.2
		light.light_energy = 16.0
		light.light_color = Color(1.0, 0.95, 0.85)
		light.shadow_enabled = false
		add_child(light)
		_lights.append(light)
		if _headlight_material == null:
			_headlight_material = StandardMaterial3D.new()
			_headlight_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			_headlight_material.albedo_color = Color(0.78, 0.80, 0.72)
			_headlight_material.emission_enabled = true
			_headlight_material.emission = Color(1.0, 0.86, 0.62)
			_headlight_material.emission_energy_multiplier = 0.08
		var lens := MeshInstance3D.new()
		lens.name = "HeadlightLens"
		var lens_mesh := BoxMesh.new()
		lens_mesh.size = Vector3(0.34, 0.065, 0.035)
		lens.mesh = lens_mesh
		lens.material_override = _headlight_material
		lens.position = Vector3(0.63 * side, 0.48, -2.14)
		add_child(lens)
		_headlight_lenses.append(lens)

func _paint_material() -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.metallic = 0.55
	material.metallic_specular = 0.7
	material.roughness = 0.22
	material.clearcoat_enabled = true
	material.clearcoat = 0.75
	material.clearcoat_roughness = 0.12
	return material

## Lofts a chamfered section through a list of stations.
## Each station is Vector4(z, half_width, y_floor, y_top) in metres above the
## resting road surface. `top_override` and `width_scale` build the two-tone
## lower body band from the same station list.
func _loft(b: MeshBuilder, stations: Array, color: Color, top_override: float = -999.0, width_scale: float = 1.0) -> void:
	var rings: Array = []
	var centres: Array = []
	for s in stations:
		var st: Vector4 = s
		var z: float = st.x
		var hw: float = st.y * width_scale
		var y0: float = st.z
		var y1: float = st.w if top_override < -900.0 else top_override
		var h: float = maxf(y1 - y0, 0.02)
		rings.append(PackedVector3Array([
			Vector3(-0.86 * hw, y0, z),
			Vector3(0.86 * hw, y0, z),
			Vector3(hw, y0 + 0.32 * h, z),
			Vector3(0.99 * hw, y0 + 0.80 * h, z),
			Vector3(0.70 * hw, y1, z),
			Vector3(-0.70 * hw, y1, z),
			Vector3(-0.99 * hw, y0 + 0.80 * h, z),
			Vector3(-hw, y0 + 0.32 * h, z),
		]))
		centres.append(Vector3(0.0, (y0 + y1) * 0.5, z))

	for i in range(rings.size() - 1):
		var a: PackedVector3Array = rings[i]
		var c: PackedVector3Array = rings[i + 1]
		var ca: Vector3 = centres[i]
		var cb: Vector3 = centres[i + 1]
		for k in 8:
			var k2 := (k + 1) % 8
			var p0: Vector3 = a[k]
			var p1: Vector3 = a[k2]
			var p2: Vector3 = c[k2]
			var p3: Vector3 = c[k]
			var n := (p1 - p0).cross(p3 - p0).normalized()
			if n.dot(p0 - (ca + cb) * 0.5) < 0.0:
				n = -n
			b.add_quad(p0, p1, p2, p3, n, color)

	# Nose and tail caps.
	var first: PackedVector3Array = rings[0]
	var last: PackedVector3Array = rings[rings.size() - 1]
	for k in 8:
		b.add_tri(centres[0], first[(k + 1) % 8], first[k], Vector3.FORWARD, color)
		b.add_tri(centres[centres.size() - 1], last[k], last[(k + 1) % 8], Vector3.BACK, color)

## Wheel arch trim: a slim dark ring on the body flank. A fat fender shelf hid
## the tyre from the front, which is exactly the problem it was meant to fix.
func _arch_flare(b: MeshBuilder, x: float, z_centre: float, colour: Color) -> void:
	var cy := wheel_radius
	var steps := 8
	var r_in := wheel_radius + 0.045
	var r_out := wheel_radius + 0.125
	for i in steps:
		var t0 := PI * 0.02 + (PI * 0.96) * float(i) / float(steps)
		var t1 := PI * 0.02 + (PI * 0.96) * float(i + 1) / float(steps)
		var p0 := Vector3(x, cy + sin(t0) * r_in, z_centre + cos(t0) * r_in)
		var p1 := Vector3(x, cy + sin(t0) * r_out, z_centre + cos(t0) * r_out)
		var p2 := Vector3(x, cy + sin(t1) * r_out, z_centre + cos(t1) * r_out)
		var p3 := Vector3(x, cy + sin(t1) * r_in, z_centre + cos(t1) * r_in)
		b.add_quad(p0, p1, p2, p3, Vector3(signf(x), 0.0, 0.0), colour)

## Dark half-disc on the flank behind a wheel. The lofted body is solid, so this
## is what makes the tyre read as sitting in an opening rather than bolted to a
## slab: the exposed crescent above the tread becomes the arch gap.
func _arch_shadow(b: MeshBuilder, x: float, z_centre: float, colour: Color) -> void:
	var cy := wheel_radius
	var r := wheel_radius + 0.115
	var steps := 10
	var apex := Vector3(x, cy, z_centre + r)
	for i in steps:
		var a0 := -PI * 0.12 + (PI * 1.24) * float(i) / float(steps)
		var a1 := -PI * 0.12 + (PI * 1.24) * float(i + 1) / float(steps)
		var p0 := Vector3(x, cy + sin(a0) * r, z_centre + cos(a0) * r)
		var p1 := Vector3(x, cy + sin(a1) * r, z_centre + cos(a1) * r)
		b.add_tri(apex, p0, p1, Vector3(signf(x), 0.0, 0.0), colour)

func _make_body_mesh() -> ArrayMesh:
	var b := MeshBuilder.new()
	var paint := Color(0.92, 0.20, 0.045)
	var carbon := Color(0.05, 0.05, 0.058)
	var glass := Color(0.045, 0.065, 0.09)
	var chrome := Color(0.78, 0.80, 0.84)
	var tail := Color(0.80, 0.05, 0.04)
	var head := Color(0.96, 0.97, 0.93)

	# Hull: nose wedge, fender peaks over each axle, low doors, wide haunches.
	# The flanks between the axles are deliberately narrower than the track so the
	# tyres stand proud of the bodywork and are unmistakably visible.
	var hull := [
		Vector4(-2.30, 0.56, 0.24, 0.36),
		Vector4(-2.12, 0.76, 0.15, 0.46),
		Vector4(-1.92, 0.86, 0.10, 0.58),
		Vector4(-1.66, 0.90, 0.09, 0.72),
		Vector4(-1.40, 0.905, 0.09, 0.80),
		Vector4(-1.16, 0.90, 0.09, 0.74),
		Vector4(-0.80, 0.90, 0.09, 0.70),
		Vector4(-0.30, 0.90, 0.09, 0.72),
		Vector4(0.35, 0.905, 0.09, 0.74),
		Vector4(0.95, 0.91, 0.09, 0.78),
		Vector4(1.40, 0.915, 0.09, 0.84),
		Vector4(1.86, 0.92, 0.12, 0.80),
		Vector4(2.16, 0.86, 0.17, 0.72),
		Vector4(2.30, 0.78, 0.24, 0.62),
	]
	_loft(b, hull, paint)
	# Carbon lower band, a few millimetres proud so it reads as a separate sill.
	_loft(b, hull, carbon, 0.33, 1.008)

	# Greenhouse: raked screen, low roof, fastback engine cover.
	var cabin := [
		Vector4(-0.78, 0.72, 0.695, 0.72),
		Vector4(-0.34, 0.72, 0.705, 0.95),
		Vector4(0.02, 0.70, 0.715, 1.14),
		Vector4(0.48, 0.685, 0.725, 1.17),
		Vector4(0.92, 0.66, 0.735, 0.99),
		Vector4(1.26, 0.62, 0.735, 0.82),
	]
	_loft(b, cabin, glass)
	# Painted roof skin sitting in the roof plateau.
	b.add_box(Vector3(0.0, 1.152, 0.22), Vector3(1.26, 0.028, 0.50), carbon)

	# Rear deck / engine cover with vents.
	b.add_box(Vector3(0.0, 0.815, 1.62), Vector3(1.34, 0.05, 0.62), paint)
	for i in 3:
		b.add_box(Vector3(0.0, 0.842, 1.44 + float(i) * 0.14), Vector3(0.86, 0.012, 0.05), carbon)

	# Front: splitter, intakes, headlights, hood vents.
	b.add_box(Vector3(0.0, 0.115, -2.20), Vector3(1.90, 0.055, 0.34), carbon)
	b.add_box(Vector3(0.0, 0.30, -2.14), Vector3(0.66, 0.16, 0.10), carbon)
	for side in [-1.0, 1.0]:
		b.add_box(Vector3(0.60 * side, 0.29, -2.13), Vector3(0.44, 0.15, 0.09), carbon)
		b.add_box(Vector3(0.60 * side, 0.505, -1.99), Vector3(0.42, 0.085, 0.10), head)
		b.add_box(Vector3(0.60 * side, 0.575, -1.96), Vector3(0.44, 0.045, 0.09), carbon)
		b.add_box(Vector3(0.40 * side, 0.735, -1.34), Vector3(0.26, 0.012, 0.34), carbon)
		# Mirrors.
		b.add_box(Vector3(0.74 * side, 0.78, -0.66), Vector3(0.14, 0.035, 0.07), carbon)
		b.add_box(Vector3(0.90 * side, 0.80, -0.68), Vector3(0.16, 0.075, 0.11), paint)
		# Side sill and side intake.
		b.add_box(Vector3(0.945 * side, 0.175, 0.05), Vector3(0.10, 0.13, 2.30), carbon)
		b.add_box(Vector3(0.935 * side, 0.55, 0.72), Vector3(0.06, 0.17, 0.52), carbon)

	# Wheel arch trim. The tyre stands proud of the flank, so the lip has to sit
	# just outboard of the tread to be visible at all.
	var lip_x := track_width * 0.5 + wheel_width * 0.5 + 0.012
	for side in [-1.0, 1.0]:
		_arch_flare(b, lip_x * side, -wheelbase * 0.5, carbon)
		_arch_flare(b, lip_x * side, wheelbase * 0.5, carbon)

	# Rear: diffuser, light bar, wing, exhausts. Everything sits behind the tail
	# cap (z = 2.30) so it is not swallowed by the hull.
	b.add_box(Vector3(0.0, 0.14, 2.30), Vector3(1.56, 0.14, 0.24), carbon)
	b.add_box(Vector3(0.0, 0.40, 2.315), Vector3(0.92, 0.30, 0.06), carbon)
	for side in [-1.0, 1.0]:
		b.add_box(Vector3(0.86 * side, 0.10, 2.14), Vector3(0.10, 0.20, 0.36), carbon)
		b.add_box(Vector3(0.60 * side, 0.56, 2.335), Vector3(0.38, 0.14, 0.035), tail)
		b.add_box(Vector3(0.30 * side, 0.31, 2.338), Vector3(0.13, 0.10, 0.05), chrome)
		b.add_box(Vector3(0.56 * side, 0.31, 2.338), Vector3(0.13, 0.10, 0.05), chrome)
	b.add_box(Vector3(0.0, 0.615, 2.34), Vector3(1.18, 0.065, 0.03), tail)
	# Wing: pylons, main plane, end plates. The pylons start on the tail deck so
	# nothing appears to float behind the car.
	for side in [-1.0, 1.0]:
		b.add_box(Vector3(0.62 * side, 0.86, 2.05), Vector3(0.07, 0.34, 0.20), carbon)
		b.add_box(Vector3(0.84 * side, 1.00, 2.06), Vector3(0.03, 0.26, 0.40), carbon)
	b.add_box(Vector3(0.0, 1.04, 2.06), Vector3(1.70, 0.055, 0.38), carbon)

	# The mesh is authored with y = 0 on the road; lift it into body space by the
	# resting spring sag so the tyres sit inside the arches.
	b.apply_transform(Transform3D(Basis(), Vector3(0.0, _ground_y + _static_sag(), 0.0)))
	return b.to_mesh()

func _make_wheel_mesh(radius: float, width: float) -> ArrayMesh:
	var b := MeshBuilder.new()
	var rubber := Color(0.135, 0.14, 0.15)
	var rim := Color(0.20, 0.21, 0.23)
	var lip := Color(0.86, 0.88, 0.92)
	var disc := Color(0.38, 0.39, 0.41)

	b.add_cylinder(Vector3(0, -width * 0.5, 0), radius, radius, width, 20, rubber)
	# Rim barrel and outer lip.
	b.add_cylinder(Vector3(0, -width * 0.5 - 0.010, 0), radius * 0.68, radius * 0.68, 0.014, 20, rim)
	b.add_cylinder(Vector3(0, -width * 0.5 - 0.016, 0), radius * 0.70, radius * 0.70, 0.010, 20, lip)
	b.add_cylinder(Vector3(0, -width * 0.5 - 0.020, 0), radius * 0.52, radius * 0.52, 0.006, 18, disc)

	# Five spokes on the outer face.
	var spoke_y := -width * 0.5 - 0.019
	for k in 5:
		var a := TAU * float(k) / 5.0 + 0.3
		var d := Vector3(cos(a), 0.0, sin(a))
		var p := Vector3(-sin(a), 0.0, cos(a))
		var near := radius * 0.16
		var far := radius * 0.60
		var hw := radius * 0.062
		var q0 := d * near + p * hw + Vector3(0, spoke_y, 0)
		var q1 := d * far + p * hw * 0.55 + Vector3(0, spoke_y, 0)
		var q2 := d * far - p * hw * 0.55 + Vector3(0, spoke_y, 0)
		var q3 := d * near - p * hw + Vector3(0, spoke_y, 0)
		b.add_quad(q0, q1, q2, q3, Vector3(0, -1, 0), lip)

	b.add_cylinder(Vector3(0, -width * 0.5 - 0.026, 0), radius * 0.13, radius * 0.13, 0.010, 10, lip)
	b.apply_transform(Transform3D(Basis(Vector3.BACK, PI * 0.5), Vector3.ZERO))
	return b.to_mesh()

func _build_brake_discs() -> void:
	_brake_disc_material = StandardMaterial3D.new()
	_brake_disc_material.albedo_color = Color(0.12, 0.11, 0.11)
	_brake_disc_material.metallic = 0.7
	_brake_disc_material.roughness = 0.45
	_brake_disc_material.emission_enabled = true
	_brake_disc_material.emission = Color(1.0, 0.26, 0.05)
	_brake_disc_material.emission_energy_multiplier = 0.0
	_brake_disc_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mesh := CylinderMesh.new()
	mesh.top_radius = wheel_radius * 0.55
	mesh.bottom_radius = wheel_radius * 0.55
	mesh.height = 0.018
	mesh.radial_segments = 24
	var disc_basis := Basis(Vector3.FORWARD, PI * 0.5)
	for w in wheels:
		var disc := MeshInstance3D.new()
		disc.name = "BrakeDisc_" + w.config.label
		disc.mesh = mesh
		disc.material_override = _brake_disc_material
		disc.transform = Transform3D(disc_basis, w.config.mount)
		add_child(disc)
		_brake_discs.append(disc)

func _update_visuals(_delta: float) -> void:
	var glow := maxf(brake_input, handbrake_input)
	if _brake_disc_material != null:
		_brake_disc_material.emission_energy_multiplier = glow * glow * 7.0
	for wi in wheels.size():
		var w = wheels[wi]
		var drop: float = w.config.rest_length - minf(w.compression, w.config.rest_length)
		var pos: Vector3 = w.config.mount - Vector3(0.0, drop, 0.0)
		if w.visual != null:
			var basis := Basis(Vector3.UP, w.steer) * Basis(Vector3.RIGHT, w.spin)
			w.visual.transform = Transform3D(basis, pos)
		if wi < _brake_discs.size():
			var side := signf(w.config.mount.x) if w.config.mount.x != 0.0 else 1.0
			_brake_discs[wi].position = pos + Vector3(side * (wheel_width * 0.5 + 0.024), 0.0, 0.0)

func _update_lights() -> void:
	var night := Weather.is_night()
	var on := headlights_on or (night and not _headlights_forced_off)
	var brake_glow := brake_input > 0.12 or handbrake_input > 0.12
	if night == _lights_night and on == _lights_on and brake_glow == _lights_brake_glow:
		return
	_lights_night = night
	_lights_on = on
	_lights_brake_glow = brake_glow
	for light in _lights:
		light.visible = on
	if _headlight_material != null:
		_headlight_material.emission_energy_multiplier = 2.4 if on else 0.08
	if _night_fill_light != null:
		_night_fill_light.visible = night
	if _tail_light_material != null:
		_tail_light_material.emission_energy_multiplier = 1.4 if not brake_glow else 3.8
		_tail_light_material.albedo_color = Color(0.48, 0.012, 0.008) if not brake_glow else Color(1.0, 0.025, 0.008)
	for glow in _tail_lights:
		glow.light_energy = 0.38 if not brake_glow else 1.7
