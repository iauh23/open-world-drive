class_name DriveHUD
extends Control
## Minimal diegetic dashboard: analogue speedometer, gear, gearbox mode,
## weather readout and a minimap baked once from the terrain sampler.

## Full scale of the analogue speedometer, in km/h. The car tops out near
## 325 km/h, so the needle still has room above the number the player will see.
const GAUGE_MAX_KMH := 360.0

## Minimap bake: a 512 px image of the whole island (biome colours, hillshade,
## cased roads, circular mask, compass N) built once from the terrain sampler.
## Relief is derived from a coarser 257 px height grid so the bake stays fast.
const MINIMAP_RES := 512
const MINIMAP_GRID := 257

var vehicle: VehicleBody = null
var debug_enabled := false

var _map_texture: ImageTexture = null
var _map_bounds: Rect2 = Rect2()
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
	var center := origin + Vector2(map_size, map_size) * 0.5
	var radius := map_size * 0.5

	# Backing disc and bezel: the baked map is circular, so the corners of the
	# texture are transparent and the dark disc reads as the map's housing.
	draw_circle(center, radius + 7.0, Color(0.03, 0.04, 0.06, 0.72))
	draw_texture_rect(_map_texture, Rect2(origin, Vector2(map_size, map_size)), false)
	draw_arc(center, radius + 5.5, 0.0, TAU, 72, Color(0.15, 0.17, 0.21, 0.95), 3.0, true)
	draw_arc(center, radius + 8.5, 0.0, TAU, 72, Color(0.38, 0.41, 0.47, 0.30), 1.2, true)

	# Compass N at the top of the circle. Image has no draw_string, so the
	# letter rides the CanvasItem draw instead of the baked texture.
	var font := ThemeDB.fallback_font
	if font != null:
		var letter_size := 20
		var letter_w := font.get_string_size("N", HORIZONTAL_ALIGNMENT_LEFT, -1, letter_size).x
		draw_string(
			font,
			origin + Vector2(map_size * 0.5 - letter_w * 0.5, 8.0),
			"N", HORIZONTAL_ALIGNMENT_LEFT, -1, letter_size,
			Color(0.94, 0.95, 0.98, 0.92)
		)

	if vehicle == null or not is_instance_valid(vehicle):
		return
	var bounds := _map_bounds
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

## Bakes the island map once: terrain colour and hillshade from the sampler's
## height field, roads as cased polylines from the network, then a circular
## mask, vignette and compass N. The map frames the whole island rather than
## the road bounds, so the coast and mountains read as geography.
func _build_minimap() -> void:
	if Game.world == null or Game.world.sampler == null:
		return
	var sampler: TerrainSampler = Game.world.sampler
	var network = Game.road_network
	if network != null and network.points.is_empty():
		network = null

	var half := sampler.world_size * 0.55
	var map_bounds := Rect2(Vector2(-half, -half), Vector2(half * 2.0, half * 2.0))
	_map_bounds = map_bounds

	# Coarse height grid. Hillshade normals and biome colours are derived from
	# it, so the per-pixel pass below stays a cheap bilinear lookup.
	var g := MINIMAP_GRID
	var step_x := map_bounds.size.x / float(g - 1)
	var step_z := map_bounds.size.y / float(g - 1)
	var heights := PackedFloat32Array()
	heights.resize(g * g)
	for cz in g:
		var wz := map_bounds.position.y + float(cz) * step_z
		for cx in g:
			heights[cz * g + cx] = sampler.height(
				map_bounds.position.x + float(cx) * step_x, wz)

	var colors := PackedColorArray()
	colors.resize(g * g)
	var light_dir := Vector3(-0.62, 0.68, -0.39).normalized()
	var sea := sampler.sea_level
	for cz in g:
		for cx in g:
			var idx := cz * g + cx
			var h: float = heights[idx]
			var wx := map_bounds.position.x + float(cx) * step_x
			var wz := map_bounds.position.y + float(cz) * step_z
			# Central-difference normal over the grid.
			var hl: float = heights[idx - 1] if cx > 0 else h
			var hr: float = heights[idx + 1] if cx < g - 1 else h
			var hd: float = heights[idx - g] if cz > 0 else h
			var hu: float = heights[idx + g] if cz < g - 1 else h
			var n := Vector3(hl - hr, 2.0 * step_x, hd - hu).normalized()
			var shade := clampf(n.dot(light_dir), 0.0, 1.0)

			var c: Color
			if h < sea:
				# Shallow turquoise into deep water, barely shaded.
				var depth := clampf((sea - h) / 30.0, 0.0, 1.0)
				c = Color(0.22, 0.42, 0.44).lerp(Color(0.05, 0.14, 0.24), depth)
				var wshade := 0.88 + 0.16 * shade
				c = Color(c.r * wshade, c.g * wshade, c.b * wshade, c.a)
			else:
				c = TerrainPalette.ground_color(sampler.climate(wx, wz), h, n, wx, wz)
				var tshade := 0.60 + 0.55 * shade
				c = Color(c.r * tshade, c.g * tshade, c.b * tshade, 1.0)
			colors[idx] = c

	var resolution := MINIMAP_RES
	var image := Image.create(resolution, resolution, false, Image.FORMAT_RGBA8)
	for py in resolution:
		var v := float(py) / float(resolution - 1)
		var gy := v * float(g - 1)
		var y0 := int(gy)
		var fy := gy - float(y0)
		var y1: int = mini(y0 + 1, g - 1)
		for px in resolution:
			var u := float(px) / float(resolution - 1)
			var gx := u * float(g - 1)
			var x0 := int(gx)
			var fx := gx - float(x0)
			var x1: int = mini(x0 + 1, g - 1)
			var c := colors[y0 * g + x0].lerp(colors[y0 * g + x1], fx) \
				.lerp(colors[y1 * g + x0].lerp(colors[y1 * g + x1], fx), fy)

			# Circular mask with a soft rim, plus a gentle edge vignette.
			var rr := (Vector2(u, v) * 2.0 - Vector2.ONE).length()
			var vig := 1.0 - 0.16 * smoothstep(0.60, 0.98, rr)
			c = Color(c.r * vig, c.g * vig, c.b * vig,
				c.a * (1.0 - smoothstep(0.93, 1.0, rr)))
			image.set_pixel(px, py, c)

	# Roads at this map scale are sub-pixel (7.6 m across 9 km of map), so both
	# passes stamp squares along the centrelines: a dark case first, then the
	# lighter fill, following each loop's own seam.
	if network != null:
		var passes := [
			[Color(0.10, 0.10, 0.11), 2],
			[Color(0.90, 0.85, 0.64), 1],
		]
		for layer in passes:
			var col: Color = layer[0]
			var spread: int = layer[1]
			for run in network.loop_runs():
				var start: int = run[0]
				var length: int = run[1]
				for k in length:
					var p: Vector3 = network.points[start + k]
					var ppx := int(round(
						(p.x - map_bounds.position.x) / map_bounds.size.x * float(resolution - 1)))
					var ppy := int(round(
						(p.z - map_bounds.position.y) / map_bounds.size.y * float(resolution - 1)))
					for oy in range(-spread, spread + 1):
						for ox in range(-spread, spread + 1):
							image.set_pixel(
								clampi(ppx + ox, 0, resolution - 1),
								clampi(ppy + oy, 0, resolution - 1),
								col
							)

	# The compass N rides _draw_minimap: Image has no draw_string.
	_map_texture = ImageTexture.create_from_image(image)