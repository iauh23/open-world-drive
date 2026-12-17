shader_type sky;
render_mode use_debanding;

uniform vec3 sky_top_color : source_color = vec3(0.16, 0.33, 0.62);
uniform vec3 sky_horizon_color : source_color = vec3(0.64, 0.74, 0.85);
uniform vec3 cloud_color : source_color = vec3(0.88, 0.91, 0.96);
uniform vec3 sun_tint : source_color = vec3(1.0, 0.82, 0.62);
uniform float cloud_cover : hint_range(0.0, 1.0) = 0.12;
uniform float sun_strength : hint_range(0.0, 1.0) = 1.0;

float hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float cloud_noise(vec2 p) {
	float total = 0.0;
	float amplitude = 0.55;
	for (int octave = 0; octave < 4; octave++) {
		total += value_noise(p) * amplitude;
		p = p * 2.03 + vec2(17.1, 9.2);
		amplitude *= 0.5;
	}
	return total;
}

void sky() {
	vec3 view_dir = normalize(EYEDIR);
	vec3 sun_dir = normalize(LIGHT0_DIRECTION);
	float altitude = max(view_dir.y, 0.0);
	float sun_dot = max(dot(view_dir, sun_dir), 0.0);
	float day = clamp(sun_strength, 0.0, 1.0);

	// Base gradient from horizon to zenith.
	float horizon_blend = smoothstep(0.012, 0.78, altitude);
	vec3 sky_color = mix(sky_horizon_color, sky_top_color, horizon_blend);

	// Horizon haze: a brightened, slightly sun-warmed band hugging the
	// horizon line so the sky never meets the terrain on a hard colour edge.
	float haze = 1.0 - smoothstep(0.0, 0.22, altitude);
	sky_color = mix(sky_color, mix(sky_horizon_color, sun_tint, 0.22 * day), haze * haze * 0.55);

	if (altitude > 0.02 && cloud_cover > 0.02) {
		vec2 cloud_uv = view_dir.xz / max(view_dir.y, 0.12);

		// High cirrus: stretched along the wind, thin, and drifting faster
		// than the low deck because it sits higher.
		vec2 uv_high = vec2(cloud_uv.x * 0.55, cloud_uv.y * 1.8) * 2.1
			+ vec2(TIME * 0.016, TIME * 0.0065);
		float n_high = cloud_noise(uv_high);
		float cirrus = smoothstep(0.60 - cloud_cover * 0.16, 0.88 - cloud_cover * 0.16, n_high);
		cirrus *= smoothstep(0.05, 0.38, altitude);
		vec3 cirrus_color = mix(cloud_color * 0.55, mix(cloud_color, sun_tint, 0.45), day);
		sky_color = mix(sky_color, cirrus_color, cirrus * 0.40);

		// Low cumulus deck: the main layer, with a sun-facing scatter rim so
		// cloud edges nearest the sun glow warm instead of staying flat grey.
		vec2 uv_low = cloud_uv * 1.55 + vec2(TIME * 0.010, TIME * 0.0042);
		float n_low = cloud_noise(uv_low);
		float threshold = 0.81 - cloud_cover * 0.38;
		float cloud = smoothstep(threshold, threshold + 0.13, n_low);
		cloud *= smoothstep(0.035, 0.30, altitude);

		float scatter = pow(sun_dot, 5.0);
		float rim = cloud * (1.0 - smoothstep(threshold, threshold + 0.22, n_low));
		vec3 base_lit = mix(cloud_color * 0.36, cloud_color, day);
		base_lit = mix(base_lit, sky_horizon_color * 1.12, 1.0 - smoothstep(0.04, 0.42, altitude));
		vec3 rim_lit = base_lit * 0.62 + sun_tint * 0.72;
		vec3 lit_cloud = mix(base_lit, rim_lit, clamp(rim * 2.4 * scatter * day, 0.0, 0.85));
		sky_color = mix(sky_color, lit_cloud, cloud * 0.88);
	}

	// Sun: tight disk, a mid glow, and a wide warm scatter that tints the sky
	// around the sun without washing out the whole dome.
	float disk = pow(sun_dot, 2600.0) * day;
	float glow = pow(sun_dot, 120.0) * day * 0.14;
	float halo = pow(sun_dot, 12.0) * day * 0.16;
	sky_color += sun_tint * (disk * 3.2 + glow + halo);

	COLOR = sky_color;
}