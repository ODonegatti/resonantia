shader_type canvas_item;

// Shader procedural do Piso Circular de Vitral Gotico (Hibrido Top-Down 3/4).
// 100% compativel com WebGL2 (GL Compatibility).
// Mantem contraste controlado no piso para destacar o Cavaleiro Ciano (#00E5FF) e futuros inimigos.

uniform float u_pulse : hint_range(0.0, 1.5) = 0.0;
uniform float u_beat_phase : hint_range(0.0, 1.0) = 0.0;
uniform float u_bass : hint_range(0.0, 1.0) = 0.4;
uniform float u_mid : hint_range(0.0, 1.0) = 0.3;
uniform float u_high : hint_range(0.0, 1.0) = 0.25;
uniform float u_section_intensity : hint_range(0.0, 1.0) = 0.35;
uniform float u_time = 0.0;
uniform vec4 u_accent_color : source_color = vec4(0.659, 0.333, 0.969, 1.0);
uniform vec2 u_player_uv = vec2(0.5, 0.5);
uniform float u_player_glow : hint_range(0.0, 1.5) = 0.55;

const vec3 COL_ABYSS = vec3(0.035, 0.035, 0.062);
const vec3 COL_LEAD = vec3(0.071, 0.071, 0.102);
const vec3 COL_STONE = vec3(0.115, 0.118, 0.165);
const vec3 COL_VIOLET = vec3(0.420, 0.200, 0.820);
const vec3 COL_AMETHYST = vec3(0.659, 0.333, 0.969);
const vec3 COL_CYAN = vec3(0.0, 0.898, 1.0);
const vec3 COL_EMERALD = vec3(0.063, 0.725, 0.506);
const vec3 COL_RUBY = vec3(0.957, 0.247, 0.369);
const vec3 COL_BRASS = vec3(0.851, 0.643, 0.255);

void fragment() {
	vec2 p = (UV - vec2(0.5)) * 2.0;
	float r = length(p);
	float angle = (r > 0.0001) ? atan(p.y, p.x) : 0.0;
	float angle_norm = (angle + PI) / TAU;

	// Anel externo de pedra esculpida (0.87..1.0) e mosaico de vitral interno (0.0..0.87)
	float stone_mask = smoothstep(0.865, 0.885, r);
	float sector_count = 16.0;
	float sector_pos = fract(angle_norm * sector_count);
	float sector_id = floor(angle_norm * sector_count);
	float parity = mod(sector_id, 2.0);

	// Sub-setores goticos no anel externo de vitral
	float sub_pos = fract(angle_norm * sector_count * 2.0);
	float arch_curve = 0.032 * sin(sector_pos * PI);
	float r_arch = r - arch_curve * smoothstep(0.20, 0.82, r);

	// Divisorias de chumbo radiais e concentricas
	float spoke_dist = min(sector_pos, 1.0 - sector_pos) * max(r, 0.18);
	float spoke_mask = smoothstep(0.009, 0.020, spoke_dist);
	float sub_spoke_dist = min(sub_pos, 1.0 - sub_pos) * max(r, 0.45);
	float sub_spoke_mask = mix(1.0, smoothstep(0.008, 0.018, sub_spoke_dist), smoothstep(0.50, 0.54, r));

	float ring_core = smoothstep(0.012, 0.024, abs(r - 0.19));
	float ring_mid = smoothstep(0.012, 0.024, abs(r_arch - 0.49));
	float ring_outer = smoothstep(0.013, 0.026, abs(r_arch - 0.78));
	float ring_rim = smoothstep(0.012, 0.022, abs(r - 0.87));
	float lead_mask = min(min(spoke_mask, sub_spoke_mask), min(min(ring_core, ring_mid), min(ring_outer, ring_rim)));

	// Paleta do piso de vitral (base mais sobria para destacar combate e projeteis)
	vec3 glass_base = mix(COL_ABYSS * 2.2, COL_VIOLET, 0.42 + 0.18 * parity);
	vec3 mid_glow = mix(glass_base, COL_EMERALD, u_mid * 0.36 * (1.0 - parity));
	vec3 bass_glow = mix(COL_AMETHYST, COL_RUBY, clamp(u_bass * 0.72, 0.0, 0.85));

	vec3 pane = glass_base;
	if (r < 0.19) {
		pane = mix(COL_VIOLET, COL_CYAN, 0.35 + 0.45 * u_high);
	} else if (r_arch < 0.49) {
		pane = mix(mid_glow, u_accent_color.rgb, 0.24 + 0.16 * u_section_intensity);
	} else if (r_arch < 0.78) {
		pane = mix(glass_base, bass_glow, 0.35 + 0.40 * u_bass);
	} else {
		pane = mix(COL_VIOLET, u_accent_color.rgb, 0.42);
	}

	// Textura facetada interna do vidro
	float facet = 0.78 + 0.22 * sin(sector_pos * PI) * cos(r * 11.0 - u_time * 0.45);
	pane *= facet;

	// Onda luminosa expandindo do centro no ritmo da musica
	float wave_r = mix(0.14, 0.87, u_beat_phase);
	float wave_d = (r - wave_r) * 10.5;
	float beat_wave = exp(-(wave_d * wave_d)) * (0.18 + 0.62 * u_pulse);

	// Iluminacao prismatica sutil nos vitrais sob os pes do Cavaleiro
	vec2 player_delta = (UV - u_player_uv) * 2.0;
	float player_dist = length(player_delta);
	float player_aura = exp(-(player_dist * player_dist) * 12.5) * u_player_glow;

	vec3 lit_glass = pane * (0.48 + 0.36 * u_section_intensity + 0.42 * u_pulse);
	lit_glass += mix(u_accent_color.rgb, COL_CYAN, 0.45) * beat_wave * 0.58;
	lit_glass += COL_CYAN * player_aura * 0.62;

	// Aplica chumbo nas divisorias
	vec3 vitral_rgb = mix(COL_LEAD, lit_glass, lead_mask);

	// Borda circular de pedra esculpida com blocos radiais + filete de latao
	float brick_pos = fract(angle_norm * 36.0);
	float brick_seam = smoothstep(0.03, 0.08, min(brick_pos, 1.0 - brick_pos));
	vec3 stone_rgb = mix(COL_LEAD, COL_STONE * (0.85 + 0.22 * u_pulse), brick_seam);
	vec3 final_rgb = mix(vitral_rgb, stone_rgb, stone_mask);

	// Filetes de latao interno e externo
	float brass_inner = smoothstep(0.858, 0.870, r) * (1.0 - smoothstep(0.874, 0.886, r));
	float brass_outer = smoothstep(0.968, 0.982, r) * (1.0 - smoothstep(0.988, 1.0, r));
	final_rgb = mix(final_rgb, COL_BRASS * (0.80 + 0.55 * u_pulse), max(brass_inner, brass_outer) * 0.88);

	float edge_alpha = 1.0 - smoothstep(0.990, 1.015, r);
	COLOR = vec4(final_rgb, edge_alpha);
}
