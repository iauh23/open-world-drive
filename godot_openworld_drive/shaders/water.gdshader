shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform vec3 deep_color : source_color = vec3(0.014, 0.052, 0.072);
uniform vec3 shallow_color : source_color = vec3(0.055, 0.215, 0.235);
uniform float wave_scale = 1.0;
uniform float wave_strength = 1.0;

varying vec3 world_pos;

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world_pos.xz * 0.045 * wave_scale;
	float t = TIME * 0.5;
	float h1 = sin(dot(p, vec2(1.0, 0.35)) * 7.0 + t * 1.6);
	float h2 = sin(dot(p, vec2(-0.4, 1.0)) * 11.0 - t * 1.1);
	float h3 = sin(dot(p, vec2(0.7, -0.8)) * 19.0 + t * 2.4);

	// Ripples finer than a pixel alias into concentric rings at range, so fade
	// the wave detail out with distance and leave a flat sheen far away.
	float dist = length(world_pos - CAMERA_POSITION_WORLD);
	float detail = 1.0 / (1.0 + dist * 0.0035);

	vec3 n = normalize(vec3(
		(h1 * 0.6 + h2 * 0.3 + h3 * 0.15) * 0.06 * wave_strength * detail,
		1.0,
		(h2 * 0.6 - h1 * 0.3 + h3 * 0.2) * 0.06 * wave_strength * detail
	));
	NORMAL = normalize((VIEW_MATRIX * vec4(n, 0.0)).xyz);

	float fresnel = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
	ALBEDO = mix(deep_color, shallow_color, fresnel);
	ROUGHNESS = mix(0.06, 0.24, fresnel);
	METALLIC = 0.0;
	SPECULAR = 0.62;
}
