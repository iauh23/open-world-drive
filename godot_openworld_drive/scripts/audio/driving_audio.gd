extends Node
## Small procedural vehicle and weather soundscape; no external audio assets needed.

const MIX_RATE := 22050

var vehicle: VehicleBody
var players: Dictionary = {}
var playbacks: Dictionary = {}
var phases := {"engine": 0.0, "hum": 0.0, "tire": 0.0}
var noise_state := 0.0
var thunder_left := 0.0
var thunder_lowpass := 0.0

func setup(car: VehicleBody) -> void:
	vehicle = car
	for key in ["engine", "tire", "rain", "hum", "thunder"]:
		var generator := AudioStreamGenerator.new()
		generator.mix_rate = MIX_RATE
		generator.buffer_length = 0.18
		var player := AudioStreamPlayer.new()
		player.name = key.capitalize() + "Audio"
		player.stream = generator
		player.volume_db = {"engine": -7.0, "tire": -4.0, "rain": -9.0, "hum": -19.0, "thunder": -3.0}[key]
		add_child(player)
		player.play()
		players[key] = player
		playbacks[key] = player.get_stream_playback() as AudioStreamGeneratorPlayback
	Weather.lightning_strike.connect(_on_lightning_strike)

func _process(delta: float) -> void:
	if vehicle == null:
		return
	for key in players:
		var playback := playbacks[key] as AudioStreamGeneratorPlayback
		if playback == null:
			continue
		var frames := playback.get_frames_available()
		for _i in frames:
			playback.push_frame(_sample(key, delta))

func _sample(key: String, _delta: float) -> Vector2:
	var speed := absf(vehicle.speed_ms)
	var wet_rain := Weather.rain_intensity
	var drift := _drift_amount()
	var sample := 0.0
	match key:
		"engine":
			var rpm_ratio := clampf((vehicle.rpm - vehicle.idle_rpm) / maxf(vehicle.redline_rpm - vehicle.idle_rpm, 1.0), 0.0, 1.0)
			var freq := 34.0 + vehicle.rpm / 60.0 * 2.5
			phases.engine = fposmod(phases.engine + TAU * freq / MIX_RATE, TAU)
			var pulse := sin(phases.engine) + 0.42 * sin(phases.engine * 2.0) + 0.18 * sin(phases.engine * 3.0)
			var load := 0.28 + vehicle.throttle * 0.72
			sample = pulse * (0.10 + 0.11 * rpm_ratio) * load
			# The pitch follows the actual automatic/manual gearbox RPM with a small
			# combustion flutter so it does not sound like a clean test oscillator.
			sample += sin(phases.engine * 0.5 + sin(phases.engine * 0.11) * 0.12) * 0.035
		"hum":
			var freq := 36.0 + minf(speed, 65.0) * 1.15
			phases.hum = fposmod(phases.hum + TAU * freq / MIX_RATE, TAU)
			sample = (sin(phases.hum) + 0.3 * sin(phases.hum * 1.51)) * (0.035 + minf(speed, 50.0) * 0.0007)
		"tire":
			noise_state = lerpf(noise_state, randf_range(-1.0, 1.0), 0.24)
			phases.tire = fposmod(phases.tire + TAU * (560.0 + speed * 8.0) / MIX_RATE, TAU)
			var intensity := drift * clampf(speed / 14.0, 0.0, 1.0)
			sample = noise_state * intensity * 0.23 + sin(phases.tire) * intensity * 0.10
		"rain":
			noise_state = lerpf(noise_state, randf_range(-1.0, 1.0), 0.43)
			sample = noise_state * wet_rain * (0.11 + Weather.wind_speed * 0.002)
		"thunder":
			if thunder_left > 0.0:
				var progress := 1.0 - thunder_left / 3.0
				var envelope := (1.0 - progress) * minf(progress * 18.0, 1.0)
				noise_state = lerpf(noise_state, randf_range(-1.0, 1.0), 0.025)
				thunder_lowpass = lerpf(thunder_lowpass, noise_state, 0.035)
				sample = (thunder_lowpass * 0.9 + sin(progress * 70.0) * 0.55) * envelope * 0.52
				thunder_left -= 1.0 / MIX_RATE
	return Vector2(sample, sample)

func _drift_amount() -> float:
	var local_velocity := vehicle.global_transform.basis.inverse() * vehicle.linear_velocity
	var speed := absf(vehicle.speed_ms)
	var slip := absf(local_velocity.x) / maxf(absf(local_velocity.z), 2.0)
	var handbrake := vehicle.handbrake_input * 0.65
	return clampf(maxf((slip - 0.13) * 2.4, handbrake) * clampf(speed / 10.0, 0.0, 1.0), 0.0, 1.0)

func _on_lightning_strike() -> void:
	# Thunder rolls in after the flash and lasts about three seconds.
	thunder_left = 3.0

func _exit_tree() -> void:
	# Stop each generator, drop its stream reference, and free the player node.
	# Freeing the player is what makes the AudioServer release its mix voice;
	# without it the voice keeps the AudioStreamGeneratorPlayback (and the
	# generator it points at) alive, leaking all five pairs at shutdown.
	for key in players:
		var player: AudioStreamPlayer = players[key]
		player.stop()
		player.stream = null
		remove_child(player)
		player.free()
	players.clear()
	playbacks.clear()
