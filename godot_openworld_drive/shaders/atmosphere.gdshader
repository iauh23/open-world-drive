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
	float altitude = max(EYEDIR.y, 0.0);
	float horizon_blend = smoothstep(0.015, 0.82, altitude);
	vec3 sky_color = mix(sky_horizon_color, sky_top_color, horizon_blend);
	if (EYEDIR.y > 0.035 && cloud_cover > 0.02) {
		vec2 cloud_uv = EYEDIR.xz / max(EYEDIR.y, 0.12);
		// Move clouds at a visible, steady wind-like pace across the sky dome.
		cloud_uv = cloud_uv * 1.65 + vec2(TIME * 0.010, TIME * 0.0042);
		float noise = cloud_noise(cloud_uv);
		float threshold = 0.81 - cloud_cover * 0.38;
		float cloud = smoothstep(threshold, threshold + 0.11, noise);
		cloud *= smoothstep(0.045, 0.35, altitude);
		vec3 illuminated_cloud = mix(cloud_color * 0.36, cloud_color, clamp(sun_strength, 0.0, 1.0));
		illuminated_cloud = mix(illuminated_cloud, sky_horizon_color * 1.15, 1.0 - smoothstep(0.04, 0.42, altitude));
		sky_color = mix(sky_color, illuminated_cloud, cloud * 0.88);
	}
	float sun_dot = max(dot(normalize(EYEDIR), normalize(LIGHT0_DIRECTION)), 0.0);
	float disk = pow(sun_dot, 1800.0) * sun_strength;
	float halo = pow(sun_dot, 48.0) * sun_strength * 0.18;
	sky_color += sun_tint * (disk * 3.0 + halo);
	COLOR = sky_color;
}
