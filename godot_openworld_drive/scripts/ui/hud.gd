class_name DriveHUD
extends Control
## Minimal diegetic dashboard: analogue speedometer, gear, gearbox mode,
## weather readout and a minimap baked once from the road network.

## Full scale of the analogue speedometer, in km/h. The car tops out near
## 325 km/h, so the needle still has room above the number the player will see.
const GAUGE_MAX_KMH := 360.0

var vehicle: VehicleBody = null
var debug_enabled := false

var _map_texture: ImageTexture = null
var _speed_label: Label = null
var _unit_label: Label = null
var _gear_label: Label = null
var _info_label: Label = null
var _hint_label: Label = null
var _debug_label: Label = null

const GAUGE_MARGIN := 148.0
const STEER_WHEEL_RATIO := 4.5

func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_speed_label = _make_label(46, Color(0.97, 0.98, 1.0))
	_speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_unit_label = _make_label(16, Color(0.72, 0.76, 0.82))
	_unit_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gear_label = _make_label(34, Color(1.0, 0.72, 0.32))
	_gear_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_info_label = _make_label(19, Color(0.90, 0.93, 0.97))
	_hint_label = _make_label(15, Color(0.78, 0.82, 0.88, 0.85))
	_debug_label = _make_label(14, Color(0.65, 0.95, 0.75))
	_debug_label.visible = false
	_hint_label.text = "W/S throttle  ·  A/D steer  ·  Space handbrake  ·  E/Q shift  ·  G auto  ·  C camera  ·  T weather  ·  N day/night  ·  L lights  ·  R reset  ·  F1 hud  ·  F2 tune  ·  F3 debug"
	_build_minimap()

func _make_label(font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	label.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.8))
	label.add_theme_constant_override("shadow_offset_x", 2)
	label.add_theme_constant_override("shadow_offset_y", 2)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(label)
	return label

func _process(_delta: float) -> void:
	var s := size

	_speed_label.position = Vector2(s.x - 236.0, s.y - 132.0)
	_speed_label.size = Vector2(180.0, 56.0)
	_unit_label.position = Vector2(s.x - 236.0, s.y - 80.0)
	_unit_label.size = Vector2(180.0, 24.0)
	_gear_label.position = Vector2(s.x - 344.0, s.y - 126.0)
	_gear_label.size = Vector2(72.0, 48.0)
	_info_label.position = Vector2(28.0, 24.0)
	_info_label.size = Vector2(520.0, 30.0)
	_hint_label.position = Vector2(28.0, s.y - 46.0)
	_hint_label.size = Vector2(s.x - 320.0, 24.0)
	_debug_label.position = Vector2(28.0, 58.0)
	_debug_label.size = Vector2(620.0, 220.0)

	if vehicle == null or not is_instance_valid(vehicle):
		return

	_speed_label.text = str(int(round(vehicle.speed_kmh())))
	_unit_label.text = "km/h"
	_gear_label.text = vehicle.gear_label()

	var mode := "AUTO" if vehicle.auto_shift else "MANUAL"
	_info_label.text = "%s · %s · %.0f °C · wind %.0f m/s · grip %d%%" % [
		Weather.preset_name(),
		Weather.clock_string(),
		Weather.temperature_c,
		Weather.wind.length(),
		int(round(Weather.grip_multiplier * 100.0)),
	]
	_info_label.text += "   [%s]" % mode

	if debug_enabled:
		_debug_label.visible = true
		_debug_label.text = _debug_text()
	else:
		_debug_label.visible = false

	queue_redraw()

func _debug_text() -> String:
	var lines: Array[String] = []
	lines.append("speed    %.1f m/s   (%.0f km/h)" % [vehicle.linear_velocity.length(), vehicle.speed_kmh()])
	lines.append("air      rho %.3f kg/m3   wind %.1f m/s" % [Weather.air_density, Weather.wind.length()])
	lines.append("aero     drag %.0f N" % vehicle.aero_drag)
	lines.append("tyres    grip %.2f   grounded %d/4   wet %.2f" % [
		Weather.grip_multiplier, vehicle.grounded, Weather.wetness
	])
	lines.append("engine   %d rpm   gear %s   throttle %.2f   brake %.2f" % [
		int(vehicle.rpm), vehicle.gear_label(), vehicle.throttle, vehicle.brake_input
	])
	lines.append("tyre fwd %.1f m/s   lat %.1f m/s" % [
		vehicle.linear_velocity.dot(-vehicle.global_transform.basis.z),
		vehicle.linear_velocity.dot(vehicle.global_transform.basis.x),
	])
	lines.append("fps      %d   pos %.0f, %.0f" % [
		Engine.get_frames_per_second(), vehicle.global_position.x, vehicle.global_position.z
	])
	lines.append("frame    cpu %.1f ms  physics %.1f ms" % [
		Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0,
	])
	lines.append("render   %d draws   %.0f k tris   %.0f MB vram" % [
		int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME) / 1000.0,
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0,
	])
	if Game.world != null and Game.world.has_method("streamer_stats"):
		var stats: Dictionary = Game.world.streamer_stats()
		lines.append("stream   chunks %d  pending %d  queue %d  props %d" % [
			stats["chunks"], stats["pending"], stats["queue"], stats["instances"]
		])
		lines.append("build    %.1f ms avg per chunk" % float(stats.get("avg_ms", 0.0)))
	if Game.world != null and Game.world.has_method("far_stats"):
		var far: Dictionary = Game.world.far_stats()
		lines.append("far      %d verts background terrain  %.0f ms" % [far["verts"], far["ms"]])
	if Game.world != null and Game.world.sampler != null:
		var pos: Vector3 = vehicle.global_position
		lines.append("biome    %s   weather %s" % [
			TerrainPalette.display_name(TerrainPalette.classify(Game.world.sampler, pos.x, pos.z)),
			Weather.preset_name(),
		])
	return "\n".join(lines)

# ------------------------------------------------------------------ rendering

func _draw() -> void:
	var s := size
	_draw_gauge(Vector2(s.x - GAUGE_MARGIN, s.y - GAUGE_MARGIN), 92.0)
	_draw_steer_wheel(s)
	_draw_minimap(s)

func _draw_steer_wheel(s: Vector2) -> void:
	var center := Vector2(s.x - GAUGE_MARGIN - 210.0, s.y - GAUGE_MARGIN)
	var radius := 84.0
	draw_circle(center, radius + 16.0, Color(0.03, 0.04, 0.06, 0.55))
	draw_circle(center, radius + 16.0, Color(0.14, 0.16, 0.19, 0.9), false, 1.5, true)
	draw_arc(center, radius, 0.0, TAU, 72, Color(0.22, 0.24, 0.28, 0.95), 7.0, true)

	var steer := 0.0
	if vehicle != null and is_instance_valid(vehicle):
		steer = vehicle.steer_angle
	var a := -steer * STEER_WHEEL_RATIO

	# Orange 12-o'clock marker so the rotation reads at a glance.
	var up := Vector2(cos(a - PI * 0.5), sin(a - PI * 0.5))
	draw_line(center + up * (radius - 14.0), center + up * (radius + 1.0),
		Color(0.96, 0.50, 0.16), 3.0, true)

	# Three spokes; one points down at rest so the marker stays distinct.
	for i in 3:
		var spoke_angle := a + PI * 0.5 + TAU * float(i) / 3.0
		var dir := Vector2(cos(spoke_angle), sin(spoke_angle))
		draw_line(center + dir * 12.0, center + dir * (radius - 4.0),
			Color(0.22, 0.24, 0.28, 0.95), 5.0, true)

	draw_circle(center, 12.0, Color(0.14, 0.16, 0.19, 0.9))
	draw_circle(center, 12.0, Color(0.30, 0.33, 0.38, 0.9), false, 1.5, true)

func _draw_gauge(center: Vector2, radius: float) -> void:
	draw_circle(center, radius + 16.0, Color(0.03, 0.04, 0.06, 0.55))
	draw_circle(center, radius + 16.0, Color(0.14, 0.16, 0.19, 0.9), false, 1.5, true)
	draw_arc(center, radius, deg_to_rad(135.0), deg_to_rad(405.0), 72, Color(0.22, 0.24, 0.28, 0.95), 7.0, true)

	var speed := 0.0
	var rpm := 0.0
	if vehicle != null and is_instance_valid(vehicle):
		speed = clampf(vehicle.speed_kmh(), 0.0, GAUGE_MAX_KMH)
		rpm = clampf(vehicle.rpm / maxf(vehicle.redline_rpm, 1.0), 0.0, 1.0)

	var fraction := speed / GAUGE_MAX_KMH
	if fraction > 0.001:
		draw_arc(
			center, radius, deg_to_rad(135.0), deg_to_rad(135.0 + 270.0 * fraction),
			56, Color(0.96, 0.50, 0.16), 7.0, true
		)

	# Ticks every 45 km/h up to the 360 km/h top of the dial.
	for i in 9:
		var angle := deg_to_rad(135.0 + 270.0 * float(i) / 8.0)
		var dir := Vector2(cos(angle), sin(angle))
		draw_line(center + dir * (radius - 14.0), center + dir * (radius - 2.0),
			Color(0.70, 0.73, 0.78, 0.75), 1.6, true)

	# Needle.
	var needle_angle := deg_to_rad(135.0 + 270.0 * fraction)
	draw_line(center, center + Vector2(cos(needle_angle), sin(needle_angle)) * (radius - 20.0),
		Color(1.0, 0.62, 0.28), 3.0, true)

	# Rev counter as an inner ring.
	var rev_color := Color(0.35, 0.85, 0.55) if rpm < 0.82 else Color(0.95, 0.25, 0.22)
	draw_arc(center, radius - 26.0, deg_to_rad(135.0), deg_to_rad(135.0 + 270.0 * rpm),
		48, rev_color, 4.0, true)

func _draw_minimap(s: Vector2) -> void:
	if _map_texture == null:
		return
	var map_size := 190.0
	var origin := Vector2(s.x - map_size - 26.0, 26.0)
	draw_rect(Rect2(origin - Vector2(7.0, 7.0), Vector2(map_size + 14.0, map_size + 14.0)),
		Color(0.03, 0.04, 0.06, 0.65))
	draw_texture_rect(_map_texture, Rect2(origin, Vector2(map_size, map_size)), false)

	if vehicle == null or not is_instance_valid(vehicle):
		return
	if Game.road_network == null:
		return
	var bounds: Rect2 = Game.road_network.bounds
	if bounds.size.x <= 0.0 or bounds.size.y <= 0.0:
		return
	var rel := Vector2(
		(vehicle.global_position.x - bounds.position.x) / bounds.size.x,
		(vehicle.global_position.z - bounds.position.y) / bounds.size.y
	)
	if rel.x < 0.0 or rel.x > 1.0 or rel.y < 0.0 or rel.y > 1.0:
		return
	var marker := origin + Vector2(rel.x, rel.y) * map_size
	var forward := -vehicle.global_transform.basis.z
	var dir := Vector2(forward.x, forward.z).normalized()
	var side := Vector2(-dir.y, dir.x)
	draw_colored_polygon(
		PackedVector2Array([
			marker + dir * 6.0,
			marker - dir * 3.5 + side * 4.0,
			marker - dir * 3.5 - side * 4.0,
		]),
		Color(1.0, 0.55, 0.15)
	)

func _build_minimap() -> void:
	var network = Game.road_network
	if network == null or network.points.is_empty():
		return
	var resolution := 256
	var image := Image.create(resolution, resolution, false, Image.FORMAT_RGBA8)
	image.fill(Color(0.07, 0.10, 0.08, 0.92))
	var bounds: Rect2 = network.bounds
	if bounds.size.x <= 0.0 or bounds.size.y <= 0.0:
		return
	var road_color := Color(0.85, 0.80, 0.60)
	for point in network.points:
		var p: Vector3 = point
		var u := (p.x - bounds.position.x) / bounds.size.x
		var v := (p.z - bounds.position.y) / bounds.size.y
		var px := int(u * float(resolution - 1))
		var py := int(v * float(resolution - 1))
		for oy in range(-1, 2):
			for ox in range(-1, 2):
				image.set_pixel(
					clampi(px + ox, 0, resolution - 1),
					clampi(py + oy, 0, resolution - 1),
					road_color
				)
	_map_texture = ImageTexture.create_from_image(image)
