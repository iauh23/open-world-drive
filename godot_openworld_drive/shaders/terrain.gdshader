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
	return mix(mix(a, b, f.x), mix(c, d, f.y), f.y);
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

// Cheaper 3-octave fbm for the large-scale variation layers.
float fbm3(vec2 p) {
	float sum = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 3; i++) {
		sum += value_noise(p) * amp;
		p *= 2.07;
		amp *= 0.5;
	}
	return sum;
}

// Triplanar side projection: the two vertical walls of the texel box, blended
// by how much the face leans each way. Steep cliffs get wall-projected rock
// instead of smeared top-down texture.
vec3 project_side(sampler2D tex, vec3 n) {
	float side_x = abs(n.x);
	float side_z = abs(n.z);
	vec3 sx = texture(tex, world_pos.zy * terrain_uv_scale).rgb;
	vec3 sz = texture(tex, world_pos.xy * terrain_uv_scale).rgb;
	return (sx * side_x + sz * side_z) / max(side_x + side_z, 0.001);
}

// Top-down sample blended onto the wall projection once the slope gets steep.
vec3 material_albedo(sampler2D tex, vec2 uv, vec3 n, float slope) {
	vec3 top = texture(tex, uv).rgb;
	vec3 side = project_side(tex, n);
	return mix(top, side, smoothstep(0.30, 0.80, slope));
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

	// Macro variation: two broad noise fields (roughly 80 m and 20 m) that
	// drift each material's hue and brightness. This is what stops the 2 m
	// texture tiling from reading as a repeated stamp across the hillside.
	float mac_hue = fbm3(world_pos.xz * 0.013);
	float mac_val = fbm3(world_pos.xz * 0.052 + 41.3);
	vec3 hue_warm = vec3(1.07, 1.02, 0.90);
	vec3 hue_cool = vec3(0.91, 1.03, 0.98);
	vec3 macro_grass = mix(hue_cool, hue_warm, mac_hue) * mix(0.88, 1.12, mac_val);
	vec3 macro_dirt = mix(hue_warm, hue_cool, mac_hue) * mix(0.90, 1.10, 1.0 - mac_val);
	vec3 macro_rock = vec3(mix(0.90, 1.10, mac_val));

	// COLOR.a carries a compact biome ID from TerrainPalette, so these weights
	// remain continuous across chunk borders and match the vertex-colour
	// palette. Two noise fields warp the lookup so biome borders erode into
	// bays and spurs instead of drawing straight contour bands on the ground.
	float erode = fbm3(world_pos.xz * 0.045) - 0.5;
	float erode_fine = fbm3(world_pos.xz * 0.21 + 19.7) - 0.5;
	float biome_id = COLOR.a + erode * 0.13 + erode_fine * 0.05;
	float desert_w = max(1.0 - abs(biome_id - 0.10) * 5.0, 0.0);
	float steppe_w = max(1.0 - abs(biome_id - 0.30) * 5.0, 0.0);
	float forest_w = max(1.0 - abs(biome_id - 0.50) * 5.0, 0.0);
	float alpine_w = max(1.0 - abs(biome_id - 0.70) * 5.0, 0.0);
	float coast_w = max(1.0 - abs(biome_id - 0.90) * 5.0, 0.0);
	float rock_w = max(alpine_w, smoothstep(0.36, 0.76, slope) * 0.88);
	float grass_w = forest_w + steppe_w * 0.34;
	float dirt_w = desert_w + coast_w + steppe_w * 0.66;
	grass_w *= 1.0 - rock_w;
	dirt_w *= 1.0 - rock_w;
	float weight_sum = max(grass_w + dirt_w + rock_w, 0.001);
	grass_w /= weight_sum;
	dirt_w /= weight_sum;
	rock_w /= weight_sum;

	// Per-biome colour grading: ochre desert, dry gold steppe, lush forest,
	// cold grey alpine and warm coastal sand, mixed by the (normalised)
	// weights above.
	vec3 biome_tint =
		vec3(1.15, 1.03, 0.78) * desert_w
		+ vec3(1.08, 1.07, 0.84) * steppe_w
		+ vec3(0.92, 1.04, 0.86) * forest_w
		+ vec3(0.96, 0.97, 1.04) * alpine_w
		+ vec3(1.08, 1.01, 0.86) * coast_w;

	vec3 grass_color = material_albedo(grass_albedo, uv, world_normal, slope) * macro_grass;
	vec3 dirt_color = material_albedo(dirt_albedo, uv, world_normal, slope) * macro_dirt;
	vec3 rock_color = material_albedo(rock_albedo, uv, world_normal, slope) * macro_rock;
	vec3 base = grass_color * grass_w + dirt_color * dirt_w + rock_color * rock_w;

	vec3 palette_tint = clamp(COLOR.rgb * 2.1, vec3(0.62), vec3(1.42));
	base *= mix(vec3(1.0), palette_tint, 0.18) * biome_tint * tint;
	base *= mix(0.90, 1.10, grain);

	// Pseudo ambient occlusion: a broad noise field darkens hollows while the
	// texture's own luminance darkens crevices. Compatibility has no SSAO, so
	// this stands in for the contact shading valleys would otherwise get.
	float cav = fbm3(world_pos.xz * 0.021 + 61.0);
	float lum = dot(base, vec3(0.299, 0.587, 0.114));
	float ao = mix(0.70, 1.06, smoothstep(0.28, 0.72, cav));
	ao *= mix(0.86, 1.0, smoothstep(0.10, 0.42, lum));
	base *= ao;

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
	mapped_roughness = clamp(mapped_roughness + (1.0 - ao) * 0.30, 0.0, 1.0);

	// Two-scale normals: the material maps at tile scale plus a rotated,
	// offset second sample that adds close-range grit the tiling alone would
	// smooth away.
	vec2 uv_detail = vec2(uv.y, -uv.x) * 2.7 + 0.53;
	vec3 n_top = normalize(
		texture(grass_normal, uv).rgb * grass_w
		+ texture(dirt_normal, uv).rgb * dirt_w
		+ texture(rock_normal, uv).rgb * rock_w) * 2.0 - 1.0;
	vec3 n_detail = normalize(
		texture(grass_normal, uv_detail).rgb * grass_w
		+ texture(dirt_normal, uv_detail).rgb * dirt_w
		+ texture(rock_normal, uv_detail).rgb * rock_w) * 2.0 - 1.0;
	vec2 n_xy = n_top.xy + n_detail.xy * 0.55;

	vec3 tangent = vec3(world_normal.z, 0.0, -world_normal.x);
	if (length(tangent) < 0.01) {
		tangent = vec3(1.0, 0.0, 0.0);
	} else {
		tangent = normalize(tangent);
	}
	vec3 bitangent = normalize(cross(world_normal, tangent));
	vec3 mapped_normal = normalize(world_normal + tangent * n_xy.x * 0.58 - bitangent * n_xy.y * 0.58);
	vec3 final_normal = normalize(mix(mapped_normal, world_normal, snow_mask));
	NORMAL = normalize((VIEW_MATRIX * vec4(final_normal, 0.0)).xyz);
	ALBEDO = base;
	ROUGHNESS = mix(mix(mapped_roughness, min(mapped_roughness, 0.12), wet * puddle_mask), 0.88, snow_mask);
	METALLIC = 0.0;
	SPECULAR = mix(0.12, 0.5, wet);
}