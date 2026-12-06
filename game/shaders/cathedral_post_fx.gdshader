shader_type canvas_item;
render_mode blend_mix, unshaded;

// Pos-processamento optico leve da Catedral (ZERO hint_screen_texture / ZERO glGenerateMipmap!).
// 100% WebGL2 60 FPS: aplica vinheta gotica cinematografica, sutil brilho prismatico nos cantos
// e micro-granulacao pictorica via blend_mix sem nenhuma copia de framebuffer.

uniform float u_enabled : hint_range(0.0, 1.0) = 1.0;
uniform float u_time = 0.0;
uniform float u_pulse : hint_range(0.0, 1.5) = 0.0;
uniform float u_vignette_strength : hint_range(0.0, 1.0) = 0.34;
uniform float u_grain_strength : hint_range(0.0, 0.08) = 0.024;
uniform float u_prism_edge : hint_range(0.0, 0.006) = 0.0018;

float grain_hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	if (u_enabled <= 0.01) {
		discard;
	}
	vec2 centered = (UV - vec2(0.5)) * 2.0;
	float edge_r = length(centered * vec2(1.0, 0.86));

	// Vinheta gotica suave nos cantos externos
	float vig_alpha = smoothstep(0.72, 1.48, edge_r) * u_vignette_strength;

	// Micro-granulacao de papel/tinta leve sem copia de tela
	float g = grain_hash(floor(FRAGCOORD.xy * 0.75) + vec2(floor(u_time * 8.0) * 1.13, 0.0));
	float grain_alpha = g * u_grain_strength;

	// Sutil reflexo prismatico azul-ametista na moldura externa no pulso da musica
	vec3 edge_tint = mix(vec3(0.015, 0.015, 0.032), vec3(0.12, 0.06, 0.22), clamp(u_prism_edge * 90.0 * (0.4 + u_pulse * 0.6), 0.0, 0.32));
	vec3 out_col = mix(edge_tint, vec3(0.85, 0.90, 1.0), clamp(grain_alpha * 12.0, 0.0, 0.25));
	float total_a = clamp(vig_alpha + grain_alpha, 0.0, 0.55) * u_enabled;

	COLOR = vec4(out_col, total_a);
}
