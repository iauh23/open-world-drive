shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float snow_cover : hint_range(0.0, 1.0) = 0.0;
uniform float rain_amount : hint_range(0.0, 1.0) = 0.0;
uniform vec2 wind_dir = vec2(1.0, 0.0);
uniform float wind_strength = 5.0;

// Road paint is done procedurally from the UVs baked into the ribbon:
// U runs across the road (0 = left edge, 1 = right edge), V along it.
uniform vec3 asphalt : source_color = vec3(0.085, 0.088, 0.096);
uniform vec3 paint : source_color = vec3(0.82, 0.82, 0.78);
uniform float mark_dash = 0.5;
uniform float mark_width = 0.013;
uniform float track_strength = 0.35;
uniform vec2 asphalt_uv_scale = vec2(0.52);
uniform float normal_strength = 0.38;
uniform vec3 car_rear_position = vec3(0.0);
uniform float brake_light_reflection = 0.0;
uniform sampler2D asphalt_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D asphalt_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D asphalt_roughness : filter_linear_mipmap, repeat_enable;

varying vec3 world_pos;
varying vec3 world_normal;

float hash21(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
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

float fbm(vec2 p) {
	float sum = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; i++) {
		sum += value_noise(p) * amp;
		p *= 2.03;
		amp *= 0.5;
	}
	return sum;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec2 uv = UV;
	vec2 material_uv = world_pos.xz * asphalt_uv_scale;
	float grain = fbm(world_pos.xz * 3.2);
	float micro = fbm(world_pos.xz * 24.0);

	vec3 asphalt_map = texture(asphalt_albedo, material_uv).rgb;
	vec3 base = asphalt_map * COLOR.rgb * mix(0.84, 1.16, grain * 0.7 + micro * 0.3);

	// Polished wheel tracks where traffic has worn the surface.
	float tracks = (1.0 - smoothstep(0.0, 0.13, abs(uv.x - 0.28)))
	             + (1.0 - smoothstep(0.0, 0.13, abs(uv.x - 0.72)));
	float wear_noise = mix(0.42, 1.0, fbm(vec2(uv.x * 26.0, uv.y * 0.8)));
	float tire_wear = clamp(tracks, 0.0, 1.0) * wear_noise * track_strength;
	base = mix(base, base * vec3(0.72, 0.73, 0.74), tire_wear * 0.72);

	// Lane markings.
	float edge = (1.0 - smoothstep(0.012, 0.030, uv.x)) + smoothstep(0.970, 0.988, uv.x);
	float centre = (1.0 - smoothstep(mark_width * 0.45, mark_width, abs(uv.x - 0.5)))
	             * step(mark_dash, fract(uv.y * 0.5));
	float paint_mask = clamp(edge + centre, 0.0, 1.0);
	paint_mask *= mix(0.58, 0.96, grain);
	// Fine transverse wear breaks the paint into realistic scuffed sections.
	float paint_wear = smoothstep(0.35, 0.82, fbm(vec2(uv.x * 80.0, uv.y * 2.0)));
	paint_mask *= mix(0.72, 1.0, paint_wear);
	base = mix(base, paint * (0.92 + micro * 0.14), paint_mask * 0.92);

	// Standing water fills the ruts first.
	float puddle_noise = fbm(world_pos.xz * 0.075) * 0.68 + micro * 0.32;
	float puddle_mask = smoothstep(0.48, 0.73, puddle_noise);
	float wet = clamp(wetness * mix(0.72, 1.0, puddle_mask), 0.0, 1.0);
	base *= mix(1.0, 0.46, wet);
	// A soft, wet-surface reflection cue from the rear lamps. Compatibility
	// rendering has no screen-space reflections, so this localized sheen keeps
	// the tail lights visible on rain-darkened asphalt.
	float rear_distance = distance(world_pos.xz, car_rear_position.xz);
	float tail_glow = exp(-rear_distance * 0.85) * wet * brake_light_reflection;
	base += vec3(0.72, 0.018, 0.008) * tail_glow;

	float snow_mask = clamp(snow_cover * mix(0.55, 1.0, grain), 0.0, 1.0);
	base = mix(base, vec3(0.90, 0.92, 0.95), snow_mask);

	float mapped_roughness = texture(asphalt_roughness, material_uv).r;
	mapped_roughness = mix(mapped_roughness, 0.48, tire_wear * 0.55);
	mapped_roughness = mix(mapped_roughness, 0.72, paint_mask);
	vec3 map_n = texture(asphalt_normal, material_uv).rgb * 2.0 - 1.0;
	vec3 tangent = vec3(world_normal.z, 0.0, -world_normal.x);
	if (length(tangent) < 0.01) {
		tangent = vec3(1.0, 0.0, 0.0);
	} else {
		tangent = normalize(tangent);
	}
	vec3 bitangent = normalize(cross(world_normal, tangent));
	vec3 mapped_normal = normalize(world_normal + tangent * map_n.x * normal_strength
		- bitangent * map_n.y * normal_strength * (1.0 - paint_mask));
	vec3 final_normal = normalize(mix(mapped_normal, world_normal, max(snow_mask, paint_mask * 0.72)));
	NORMAL = normalize((VIEW_MATRIX * vec4(final_normal, 0.0)).xyz);
	ALBEDO = base;
	ROUGHNESS = mix(mix(mapped_roughness, min(mapped_roughness, 0.025), wet * puddle_mask), 0.85, snow_mask * 0.9);
	METALLIC = mix(0.0, 0.08, wet);
	SPECULAR = mix(0.35, 0.92, wet);

	// A wet road is slightly translucent at grazing angles; fake the sheen.
	if (wet > 0.5) {
		RIM = 0.25 * wet;
		RIM_TINT = 0.4;
	}
}
