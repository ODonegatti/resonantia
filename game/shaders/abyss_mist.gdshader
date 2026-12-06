shader_type canvas_item;

// Neblina abissal rasteira em 2 camadas sob a plataforma circular da arena (estilo Blasphemous / start-screen-concept).
// 100% compativel com WebGL2 (GL Compatibility).

uniform float u_time = 0.0;
uniform float u_pulse : hint_range(0.0, 1.5) = 0.0;
uniform float u_section_intensity : hint_range(0.0, 1.0) = 0.35;
uniform vec4 u_accent_color : source_color = vec4(0.659, 0.333, 0.969, 1.0);

const vec3 COL_MIST_BASE = vec3(0.055, 0.058, 0.115);
const vec3 COL_MIST_COOL = vec3(0.095, 0.115, 0.220);

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm_mist(vec2 p) {
	float v = 0.0;
	v += 0.55 * value_noise(p);
	v += 0.30 * value_noise(p * 2.15 + vec2(3.7, 1.9));
	v += 0.15 * value_noise(p * 4.30 - vec2(1.4, 5.2));
	return v;
}

void fragment() {
	// Concentra a neblina na metade inferior e ao redor da base da plataforma
	float vertical_band = smoothstep(0.32, 0.72, UV.y) * (1.0 - smoothstep(0.95, 1.02, UV.y));
	vec2 uv1 = vec2(UV.x * 3.4 + u_time * 0.032, UV.y * 2.6 - u_time * 0.012);
	vec2 uv2 = vec2(UV.x * 5.2 - u_time * 0.024, UV.y * 3.8 + u_time * 0.008);

	float layer_a = fbm_mist(uv1);
	float layer_b = fbm_mist(uv2);
	float wisps = smoothstep(0.36, 0.78, layer_a * 0.62 + layer_b * 0.38);

	// Halo mais denso envolvendo o perimetro do pedestal da arena
	vec2 to_base = (UV - vec2(0.5, 0.68)) * vec2(1.45, 2.25);
	float base_ring = exp(-dot(to_base, to_base) * 1.4);

	vec3 mist_col = mix(COL_MIST_BASE, COL_MIST_COOL, layer_b);
	mist_col = mix(mist_col, u_accent_color.rgb * 0.42, (0.22 + 0.28 * u_section_intensity + 0.18 * u_pulse) * base_ring);

	float alpha = wisps * vertical_band * (0.42 + 0.24 * base_ring + 0.10 * u_pulse);
	COLOR = vec4(mist_col, clamp(alpha, 0.0, 0.62));
}
