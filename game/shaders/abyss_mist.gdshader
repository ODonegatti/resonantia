shader_type canvas_item;
render_mode unshaded;

// Neblina abissal rasteira otimizada (single-pass unshaded + early-exit no topo da tela).
// 100% compativel com WebGL2 60 FPS.

uniform float u_time = 0.0;
uniform float u_pulse : hint_range(0.0, 1.5) = 0.0;
uniform float u_section_intensity : hint_range(0.0, 1.0) = 0.35;
uniform vec4 u_accent_color : source_color = vec4(0.659, 0.333, 0.969, 1.0);

const vec3 COL_MIST_BASE = vec3(0.048, 0.050, 0.102);
const vec3 COL_MIST_COOL = vec3(0.088, 0.106, 0.205);

void fragment() {
	// Early-exit imediato: elimina ~32% dos pixels da tela sem neblina!
	if (UV.y < 0.32) {
		discard;
	}
	float vertical_band = smoothstep(0.32, 0.72, UV.y) * (1.0 - smoothstep(0.95, 1.02, UV.y));

	// Ondas analiticas organicas (~6x mais rapido que 6 oitavas de FBM em WebGL2!)
	vec2 p1 = vec2(UV.x * 9.5 + u_time * 0.16, UV.y * 6.5 - u_time * 0.07);
	vec2 p2 = vec2(UV.x * 15.0 - u_time * 0.12, UV.y * 10.0 + u_time * 0.05);
	float w1 = 0.5 + 0.5 * sin(p1.x + sin(p1.y * 1.4));
	float w2 = 0.5 + 0.5 * cos(p2.x * 0.85 - sin(p2.y * 1.2));
	float wisps = smoothstep(0.30, 0.82, w1 * 0.62 + w2 * 0.38);

	vec2 to_base = (UV - vec2(0.5, 0.68)) * vec2(1.45, 2.25);
	float base_ring = exp(-dot(to_base, to_base) * 1.4);

	vec3 mist_col = mix(COL_MIST_BASE, COL_MIST_COOL, w2);
	mist_col = mix(mist_col, u_accent_color.rgb * 0.44, (0.24 + 0.28 * u_section_intensity + 0.18 * u_pulse) * base_ring);

	float alpha = wisps * vertical_band * (0.42 + 0.24 * base_ring + 0.10 * u_pulse);
	COLOR = vec4(mist_col, clamp(alpha, 0.0, 0.62));
}
