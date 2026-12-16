shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

// Driven by Weather.register_material().
uniform float wetness : hint_range(0.0, 1.0) = 0.0;
uniform float snow_cover : hint_range(0.0, 1.0) = 0.0;
uniform float rain_amount : hint_range(0.0, 1.0) = 0.0;
uniform float wind_strength = 5.0;
uniform vec2 wind_dir = vec2(1.0, 0.0);
uniform vec3 tint : source_color = vec3(1.0);
uniform float detail_strength = 1.0;
uniform vec2 terrain_uv_scale = vec2(0.48);

uniform sampler2D grass_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D grass_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D grass_roughness : filter_linear_mipmap, repeat_enable;
uniform sampler2D dirt_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D dirt_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D dirt_roughness : filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_albedo : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_normal : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D rock_roughness : filter_linear_mipmap, repeat_enable;

// Used only by the static background mesh: fragments closer to the player than
// `cull_radius` are dropped so the streamed chunks own the near field and the
// two never fight over depth.
uniform vec3 focus_pos = vec3(0.0);
uniform float cull_radius = 0.0;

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
	if (cull_radius > 0.0 && distance(world_pos.xz, focus_pos.xz) < cull_radius) {
		discard;
	}

	float slope = 1.0 - clamp(world_normal.y, 0.0, 1.0);
	vec2 uv = world_pos.xz * terrain_uv_scale;
	float coarse = fbm(world_pos.xz * 0.33);
	float fine = fbm(world_pos.xz * 3.1);
	float micro = fbm(world_pos.xz * 11.0);
	float grain = coarse * 0.55 + fine * 0.30 + micro * 0.15 * detail_strength;

	// COLOR.a carries a compact biome ID from TerrainPalette, so these weights
	// remain continuous across chunk borders and match the vertex-colour palette.
	float desert_w = max(1.0 - abs(COLOR.a - 0.10) * 5.0, 0.0);
	float steppe_w = max(1.0 - abs(COLOR.a - 0.30) * 5.0, 0.0);
	float forest_w = max(1.0 - abs(COLOR.a - 0.50) * 5.0, 0.0);
	float alpine_w = max(1.0 - abs(COLOR.a - 0.70) * 5.0, 0.0);
	float coast_w = max(1.0 - abs(COLOR.a - 0.90) * 5.0, 0.0);
	float rock_w = max(alpine_w, smoothstep(0.36, 0.76, slope) * 0.88);
	float grass_w = forest_w + steppe_w * 0.34;
	float dirt_w = desert_w + coast_w + steppe_w * 0.66;
	grass_w *= 1.0 - rock_w;
	dirt_w *= 1.0 - rock_w;
	float weight_sum = max(grass_w + dirt_w + rock_w, 0.001);
	grass_w /= weight_sum;
	dirt_w /= weight_sum;
	rock_w /= weight_sum;

	// World-space tiled material maps: the rock projection changes on steep
	// faces, preventing stretched ground textures on cliffs and cut banks.
	vec3 rock_x = texture(rock_albedo, world_pos.zy * terrain_uv_scale).rgb;
	vec3 rock_z = texture(rock_albedo, world_pos.xy * terrain_uv_scale).rgb;
	float side_x = abs(world_normal.x);
	float side_z = abs(world_normal.z);
	vec3 rock_side = (rock_x * side_x + rock_z * side_z) / max(side_x + side_z, 0.001);
	vec3 rock_top = texture(rock_albedo, uv).rgb;
	vec3 rock_color = mix(rock_top, rock_side, smoothstep(0.28, 0.78, slope));
	vec3 grass_color = texture(grass_albedo, uv).rgb;
	vec3 dirt_color = texture(dirt_albedo, uv).rgb;
	vec3 base = grass_color * grass_w + dirt_color * dirt_w + rock_color * rock_w;
	vec3 palette_tint = clamp(COLOR.rgb * 2.1, vec3(0.62), vec3(1.42));
	base *= mix(vec3(1.0), palette_tint, 0.28) * tint;
	base *= mix(0.90, 1.10, grain);

	// Dry grass blades, cheaper than instancing another layer.
	float blades = smoothstep(0.58, 0.98, value_noise(world_pos.xz * 24.0));
	base *= mix(1.0, 0.90 + 0.18 * blades, grass_w * (1.0 - wetness));

	// Wet ground: darker, and puddles turn mirror-like.
	float puddle_mask = smoothstep(0.52, 0.70, fbm(world_pos.xz * 0.11));
	float wet = clamp(wetness * mix(0.7, 1.0, puddle_mask), 0.0, 1.0);
	base *= mix(1.0, 0.52, wet);

	float snow_mask = clamp(snow_cover * smoothstep(0.55, 0.88, 1.0 - slope), 0.0, 1.0);
	base = mix(base, vec3(0.92, 0.94, 0.97), snow_mask);

	float mapped_roughness = texture(grass_roughness, uv).r * grass_w
		+ texture(dirt_roughness, uv).r * dirt_w
		+ texture(rock_roughness, uv).r * rock_w;
	vec3 grass_n = texture(grass_normal, uv).rgb * 2.0 - 1.0;
	vec3 dirt_n = texture(dirt_normal, uv).rgb * 2.0 - 1.0;
	vec3 rock_n = texture(rock_normal, uv).rgb * 2.0 - 1.0;
	vec3 map_n = normalize(grass_n * grass_w + dirt_n * dirt_w + rock_n * rock_w);
	vec3 tangent = vec3(world_normal.z, 0.0, -world_normal.x);
	if (length(tangent) < 0.01) {
		tangent = vec3(1.0, 0.0, 0.0);
	} else {
		tangent = normalize(tangent);
	}
	vec3 bitangent = normalize(cross(world_normal, tangent));
	vec3 mapped_normal = normalize(world_normal + tangent * map_n.x * 0.32 - bitangent * map_n.y * 0.32);
	vec3 final_normal = normalize(mix(mapped_normal, world_normal, snow_mask));
	NORMAL = normalize((VIEW_MATRIX * vec4(final_normal, 0.0)).xyz);
	ALBEDO = base;
	ROUGHNESS = mix(mix(mapped_roughness, min(mapped_roughness, 0.12), wet * puddle_mask), 0.88, snow_mask);
	METALLIC = 0.0;
	SPECULAR = mix(0.12, 0.5, wet);
}
