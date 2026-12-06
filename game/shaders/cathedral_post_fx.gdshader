shader_type canvas_item;
render_mode unshaded;

// Pos-processamento optico sutil da Catedral (100% WebGL2 Compatibility).
// - Dispersao prismatica (aberracao cromatica optica) APENAS nos cantos externos da tela
// - Micro-granulacao de papel/filme (~2%) unificando arte procedural e shaders sem borrao
// - Vinheta gotica suave conduzindo o foco para a arena iluminada.

uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;
uniform float u_enabled : hint_range(0.0, 1.0) = 1.0;
uniform float u_time = 0.0;
uniform float u_pulse : hint_range(0.0, 1.5) = 0.0;
uniform float u_vignette_strength : hint_range(0.0, 1.0) = 0.28;
uniform float u_grain_strength : hint_range(0.0, 0.08) = 0.022;
uniform float u_prism_edge : hint_range(0.0, 0.006) = 0.0018;

float grain_hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec4 base = texture(screen_texture, uv);

	if (u_enabled <= 0.01) {
		COLOR = base;
	} else {
		vec2 centered = (uv - vec2(0.5)) * 2.0;
		float edge_r = length(centered * vec2(1.0, 0.86));

		// 1. Dispersao prismatica optica sutil apenas nas bordas extremas (centro 100% nitido!)
		float prism_mask = smoothstep(0.68, 1.38, edge_r);
		vec2 shift = normalize(centered + vec2(0.0001)) * (u_prism_edge * prism_mask * (1.0 + 0.45 * u_pulse));
		float r_ch = texture(screen_texture, clamp(uv + shift, vec2(0.0), vec2(1.0))).r;
		float g_ch = base.g;
		float b_ch = texture(screen_texture, clamp(uv - shift, vec2(0.0), vec2(1.0))).b;
		vec3 col = vec3(r_ch, g_ch, b_ch);

		// 2. Micro-granulacao pictorica estavel (quebra aspecto vetorial esteril)
		float static_grain = grain_hash(floor(FRAGCOORD.xy * 0.75)) - 0.5;
		float anim_grain = grain_hash(floor(FRAGCOORD.xy) + vec2(floor(u_time * 12.0) * 1.37, 0.0)) - 0.5;
		col += vec3((static_grain * 0.65 + anim_grain * 0.35) * u_grain_strength);

		// 3. Vinheta gotica cinematografica suave
		float vig = 1.0 - smoothstep(0.74, 1.52, edge_r) * u_vignette_strength;
		col *= vig;

		COLOR = vec4(mix(base.rgb, max(col, vec3(0.0)), u_enabled), 1.0);
	}
}
