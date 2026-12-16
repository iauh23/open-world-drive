shader_type spatial;
render_mode cull_disabled, diffuse_burley, specular_schlick_ggx;

// Shared by every prop type. Vertex colours carry the material identity
// (bark, needles, stone) so a single multi-mesh draw covers a whole forest.
uniform vec2 wind_dir = vec2(1.0, 0.0);
uniform float wind_strength = 5.0;
uniform float sway_scale = 1.0;

varying vec3 world_normal;
varying vec3 world_position;
varying float height_factor;

void vertex() {
	vec3 origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float height = max(VERTEX.y, 0.0);
	vec2 dir = normalize(wind_dir + vec2(0.0001, 0.0001));
	float phase = dot(origin.xz, vec2(0.21, 0.17));
	float speed = 1.1 + wind_strength * 0.06;
	float t = TIME * speed;
	float sway = sin(t + phase) + 0.42 * sin(t * 2.3 + phase * 1.9);
	float amplitude = height * 0.10 * clamp(wind_strength * 0.16, 0.35, 1.9) * COLOR.a;
	VERTEX.xz += dir * sway * amplitude * sway_scale;

	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	height_factor = clamp(height * 0.16, 0.0, 1.0);
}

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

void fragment() {
	vec3 base = COLOR.rgb;
	float up = clamp(world_normal.y, -1.0, 1.0) * 0.5 + 0.5;
	base *= mix(0.62, 1.08, up);
	base *= mix(0.86, 1.0, height_factor);
	float grain = hash31(floor(world_position * 18.0)) - 0.5;
	float broad = hash31(floor(world_position * 2.5)) - 0.5;
	base *= 1.0 + grain * 0.055 + broad * 0.12;

	ALBEDO = base;
	ROUGHNESS = mix(0.93, 0.72, clamp(length(base - COLOR.rgb) * 1.8, 0.0, 1.0));
	SPECULAR = 0.16;
	METALLIC = 0.0;

	// Cheap translucency so backlit canopies glow instead of going flat black.
	BACKLIGHT = base * 0.18;
}
