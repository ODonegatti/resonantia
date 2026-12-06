shader_type canvas_item;

// Shader do Piso Circular de Vitral Gotico (Hibrido Top-Down 3/4).
// Inspiracao: Hades (contraste controlado para legibilidade 10/10) + Transistor (paineis reativos sob os pes).
// 100% compativel com WebGL2 (GL Compatibility).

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

const vec3 COL_INK = vec3(0.027, 0.027, 0.048);
const vec3 COL_ABYSS_GLASS = vec3(0.044, 0.046, 0.082);
const vec3 COL_LEAD = vec3(0.056, 0.058, 0.088);
const vec3 COL_STONE_DARK = vec3(0.090, 0.094, 0.136);
const vec3 COL_STONE_LIT = vec3(0.165, 0.175, 0.245);
const vec3 COL_INDIGO = vec3(0.165, 0.145, 0.380);
const vec3 COL_VIOLET = vec3(0.380, 0.185, 0.740);
const vec3 COL_AMETHYST = vec3(0.590, 0.295, 0.910);
const vec3 COL_CYAN = vec3(0.0, 0.898, 1.0);
const vec3 COL_EMERALD = vec3(0.063, 0.690, 0.480);
const vec3 COL_RUBY = vec3(0.880, 0.220, 0.340);
const vec3 COL_BRASS = vec3(0.851, 0.643, 0.255);

float cell_hash(vec2 id) {
	return fract(sin(dot(id, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec2 p = (UV - vec2(0.5)) * 2.0;
	float r = length(p);
	float angle = (r > 0.0001) ? atan(p.y, p.x) : 0.0;
	float angle_norm = (angle + PI) / TAU;

	// Borda de cantaria esculpida (0.865..1.0) e mosaico de vitral interno (0.0..0.865)
	float stone_mask = smoothstep(0.862, 0.876, r);
	float sector_count = 16.0;
	float sector_pos = fract(angle_norm * sector_count);
	float sector_id = floor(angle_norm * sector_count);
	float parity = mod(sector_id, 2.0);

	// Curvatura ogival gotica nos aneis
	float ogive = 0.036 * (1.0 - abs(sector_pos * 2.0 - 1.0));
	float r_arch = r - ogive * smoothstep(0.20, 0.82, r);

	// Indice discreto de anel (0..3) para acender paineis individuais estilo Transistor!
	float ring_id = 0.0;
	if (r_arch >= 0.74) {
		ring_id = 3.0;
	} else if (r_arch >= 0.47) {
		ring_id = 2.0;
	} else if (r >= 0.18) {
		ring_id = 1.0;
	}

	// Divisorias grossas de chumbo (hard-edge) + sub-divisao no anel externo
	float spoke_dist = min(sector_pos, 1.0 - sector_pos) * max(r, 0.18);
	float spoke_mask = smoothstep(0.012, 0.022, spoke_dist);

	float sub_pos = fract(angle_norm * sector_count * 2.0);
	float sub_dist = min(sub_pos, 1.0 - sub_pos) * max(r, 0.45);
	float sub_mask = mix(1.0, smoothstep(0.009, 0.018, sub_dist), smoothstep(0.47, 0.50, r));

	float ring_core = smoothstep(0.013, 0.024, abs(r - 0.18));
	float ring_mid = smoothstep(0.013, 0.024, abs(r_arch - 0.47));
	float ring_outer = smoothstep(0.014, 0.026, abs(r_arch - 0.74));
	float ring_rim = smoothstep(0.014, 0.024, abs(r - 0.865));
	float lead_mask = min(min(spoke_mask, sub_mask), min(min(ring_core, ring_mid), min(ring_outer, ring_rim)));

	// Contraste sobrio no centro (Hades) para destacar Orfeu, ondas e projeteis
	float tile_var = 0.84 + 0.28 * cell_hash(vec2(sector_id, ring_id));
	vec3 base_glass = mix(COL_ABYSS_GLASS, COL_INDIGO, 0.45 + 0.22 * parity);
	vec3 mid_glass = mix(base_glass, COL_EMERALD, u_mid * 0.28 * (1.0 - parity));
	vec3 outer_glass = mix(COL_VIOLET, COL_RUBY, clamp(u_bass * 0.65, 0.0, 0.78));

	vec3 pane = base_glass;
	if (ring_id < 0.5) {
		pane = mix(COL_INDIGO, COL_CYAN, 0.24 + 0.30 * u_high);
	} else if (ring_id < 1.5) {
		pane = mix(mid_glass, u_accent_color.rgb, 0.16 + 0.14 * u_section_intensity);
	} else if (ring_id < 2.5) {
		pane = mix(base_glass, outer_glass, 0.30 + 0.32 * u_bass);
	} else {
		pane = mix(COL_VIOLET, u_accent_color.rgb, 0.44);
	}
	pane *= tile_var;

	// Micro-facetas artesanais de vidro (degrau sutil, sem borrao)
	float crack_diag = abs(fract((sector_pos * 1.5) + (r * 3.2)) - 0.5);
	float glass_facet = 0.90 + 0.10 * step(0.24, crack_diag);
	pane *= glass_facet;

	// Paineis individuais de vitral acendendo sob os pes do Orfeu (Transistor)
	vec2 pp = (u_player_uv - vec2(0.5)) * 2.0;
	float pr = length(pp);
	float p_ang = (pr > 0.0001) ? atan(pp.y, pp.x) : 0.0;
	float p_sector_id = floor(((p_ang + PI) / TAU) * sector_count);
	float p_ring_id = (pr >= 0.74) ? 3.0 : ((pr >= 0.47) ? 2.0 : ((pr >= 0.18) ? 1.0 : 0.0));

	float sec_diff = abs(sector_id - p_sector_id);
	sec_diff = min(sec_diff, sector_count - sec_diff);
	float ring_diff = abs(ring_id - p_ring_id);

	float exact_tile = step(sec_diff, 0.5) * step(ring_diff, 0.5);
	float neighbor_tile = step(sec_diff + ring_diff, 1.5) * (1.0 - exact_tile);
	// No nucleo (ring 0), ilumina todo o medalhao central quando o jogador pisa nele
	float center_tile = step(ring_id, 0.5) * step(p_ring_id, 0.5);
	float tile_highlight = max(max(exact_tile, center_tile), neighbor_tile * 0.34) * clamp(u_player_glow, 0.0, 1.2);

	// Onda ritmica hard-edge (anel fino e nitido na batida)
	float wave_r = mix(0.16, 0.86, u_beat_phase);
	float wave_band = 1.0 - smoothstep(0.008, 0.032, abs(r - wave_r));
	float beat_wave = wave_band * (0.28 + 0.72 * u_pulse) * (1.0 - u_beat_phase * 0.55);

	// Iluminacao final sobria no piso + pop cristalino no painel sob o jogador
	vec3 lit_glass = pane * (0.44 + 0.28 * u_section_intensity + 0.34 * u_pulse);
	lit_glass += mix(u_accent_color.rgb, COL_CYAN, 0.48) * beat_wave * 0.62;
	lit_glass += mix(COL_CYAN, vec3(0.92, 0.98, 1.0), 0.22) * tile_highlight * 0.42;

	vec3 vitral_rgb = mix(COL_LEAD, lit_glass, lead_mask);

	// Anel externo de cantaria esculpida em 2 tons duros + juntas de tinta preta
	float block_count = 32.0;
	float block_pos = fract(angle_norm * block_count);
	float block_id = floor(angle_norm * block_count);
	float block_seam = smoothstep(0.04, 0.10, min(block_pos, 1.0 - block_pos));
	float bevel = smoothstep(0.875, 0.905, r) * (1.0 - smoothstep(0.955, 0.985, r));
	float block_shade = 0.85 + 0.22 * cell_hash(vec2(block_id, 9.0));
	vec3 stone_face = mix(COL_STONE_DARK, COL_STONE_LIT, bevel * (0.65 + 0.35 * sin(angle - 1.2))) * block_shade;
	vec3 stone_rgb = mix(COL_INK, stone_face, block_seam);

	vec3 final_rgb = mix(vitral_rgb, stone_rgb, stone_mask);

	// Filetes duplos de latao envelhecido
	float brass_inner = smoothstep(0.855, 0.864, r) * (1.0 - smoothstep(0.868, 0.878, r));
	float brass_outer = smoothstep(0.972, 0.982, r) * (1.0 - smoothstep(0.988, 0.998, r));
	final_rgb = mix(final_rgb, COL_BRASS * (0.82 + 0.48 * u_pulse), max(brass_inner, brass_outer) * 0.92);

	float edge_alpha = 1.0 - smoothstep(0.992, 1.012, r);
	COLOR = vec4(final_rgb, edge_alpha);
}
