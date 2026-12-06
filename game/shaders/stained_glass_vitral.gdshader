shader_type canvas_item;
render_mode unshaded;

// Shader procedural de Vitral Gotico Luminoso — 100% compativel com WebGL2 (GL Compatibility).
// Suporta modo classico (SpikeArena, u_equalizer_mode=0.0) e modo Rosacea-Equalizador Gotica Fixa
// (CathedralArena, u_equalizer_mode=1.0), com traceria de pedra, trifolios e barras radiais por banda.

uniform float u_pulse : hint_range(0.0, 1.5) = 0.0;
uniform float u_beat_phase : hint_range(0.0, 1.0) = 0.0;
uniform float u_bass : hint_range(0.0, 1.0) = 0.4;
uniform float u_mid : hint_range(0.0, 1.0) = 0.3;
uniform float u_high : hint_range(0.0, 1.0) = 0.25;
uniform float u_time = 0.0;
uniform float u_opacity : hint_range(0.0, 1.0) = 1.0;
uniform float u_equalizer_mode : hint_range(0.0, 1.0) = 0.0;
uniform vec4 u_accent_color : source_color = vec4(0.659, 0.333, 0.969, 1.0);

const vec3 COL_INK = vec3(0.032, 0.032, 0.052);
const vec3 COL_LEAD = vec3(0.068, 0.070, 0.104);
const vec3 COL_STONE = vec3(0.118, 0.124, 0.178);
const vec3 COL_VIOLET = vec3(0.455, 0.200, 0.890);
const vec3 COL_AMETHYST = vec3(0.659, 0.333, 0.969);
const vec3 COL_CYAN = vec3(0.0, 0.898, 1.0);
const vec3 COL_EMERALD = vec3(0.063, 0.725, 0.506);
const vec3 COL_RUBY = vec3(0.957, 0.247, 0.369);
const vec3 COL_AMBER = vec3(0.961, 0.620, 0.043);
const vec3 COL_BRASS = vec3(0.851, 0.643, 0.255);

void fragment() {
	vec2 p = (UV - vec2(0.5)) * 2.0;
	float r = length(p);
	float angle = (r > 0.0001) ? atan(p.y, p.x) : 0.0;
	float angle_norm = (angle + PI) / TAU;

	// 16 setores radiais de rosacea gotica com arcos ogivais e sub-lobulos
	float sector_count = 16.0;
	float sector_pos = fract(angle_norm * sector_count);
	float sector_id = floor(angle_norm * sector_count);
	float parity = mod(sector_id, 2.0);

	// Curvatura ogival pontiaguda das petalas
	float ogive = 0.055 * (1.0 - abs(sector_pos * 2.0 - 1.0));
	float petal_arch = mix(0.045 * sin(sector_pos * PI), ogive, u_equalizer_mode);

	// Divisorias de chumbo + sub-nervuras no anel externo
	float spoke_dist = min(sector_pos, 1.0 - sector_pos) * max(r, 0.20);
	float spoke_mask = smoothstep(0.011, 0.023, spoke_dist);

	float sub_pos = fract(angle_norm * sector_count * 2.0);
	float sub_dist = min(sub_pos, 1.0 - sub_pos) * max(r, 0.45);
	float sub_mask = mix(1.0, smoothstep(0.009, 0.019, sub_dist), step(0.56, r) * u_equalizer_mode);

	// Aneis concentricos com traceria ogival
	float r_arch = r - petal_arch * smoothstep(0.22, 0.86, r);
	float ring1 = smoothstep(0.014, 0.027, abs(r_arch - 0.22));
	float ring2 = smoothstep(0.014, 0.027, abs(r_arch - 0.48));
	float ring3 = smoothstep(0.015, 0.029, abs(r_arch - 0.74));
	float ring4 = smoothstep(0.014, 0.026, abs(r - 0.91));

	// Trifolios (pequenos oculos goticos) no anel externo no modo equalizador
	float oculus_r = length(vec2((sector_pos - 0.5) * 0.34, (r - 0.825) * 1.15));
	float oculus_ring = mix(1.0, smoothstep(0.010, 0.020, abs(oculus_r - 0.052)), u_equalizer_mode);

	float lead_mask = min(min(spoke_mask, sub_mask), min(min(ring1, ring2), min(min(ring3, ring4), oculus_ring)));

	// Selecao de cor por anel e equalizador radial por banda (PyTorch bass/mid/high)
	vec3 glass_base = mix(COL_VIOLET, COL_AMETHYST, parity);
	vec3 mid_tint = mix(glass_base, COL_EMERALD, u_mid * (0.45 + 0.38 * (1.0 - parity)));
	vec3 bass_tint = mix(COL_RUBY, COL_AMBER, 0.25 + 0.35 * parity);

	// Nivel de equalizador radial por coluna (suave, simetrico esquerdo/direito como catedral!)
	float sym_sector = abs(sector_id - 7.5);
	float eq_wave = 0.5 + 0.5 * sin(sym_sector * 0.85 - u_time * 2.2);
	float bass_col = clamp(u_bass * (0.62 + 0.55 * eq_wave) + u_pulse * 0.28, 0.15, 1.0);
	float mid_col = clamp(u_mid * (0.65 + 0.50 * (1.0 - eq_wave)) + u_pulse * 0.22, 0.15, 1.0);
	float high_col = clamp(u_high * 0.90 + u_pulse * 0.35, 0.20, 1.0);

	float eq_lit = 1.0;
	vec3 pane_color = glass_base;
	if (r < 0.22) {
		pane_color = mix(COL_AMETHYST, COL_CYAN, 0.52 + 0.48 * high_col);
		eq_lit = mix(1.0, 0.55 + 0.75 * high_col, u_equalizer_mode);
	} else if (r_arch < 0.48) {
		pane_color = mix(mid_tint, u_accent_color.rgb, 0.34);
		float band_progress = clamp((r_arch - 0.22) / 0.26, 0.0, 1.0);
		eq_lit = mix(1.0, mix(0.28, 1.15, step(band_progress, mid_col)), u_equalizer_mode);
	} else if (r_arch < 0.74) {
		pane_color = mix(mid_tint, bass_tint, clamp(u_bass * 0.78, 0.0, 0.88));
		float band_progress_b = clamp((r_arch - 0.48) / 0.26, 0.0, 1.0);
		eq_lit = mix(1.0, mix(0.24, 1.18, step(band_progress_b, bass_col)), u_equalizer_mode);
	} else if (r < 0.91) {
		pane_color = mix(COL_VIOLET, bass_tint, 0.40 + 0.35 * parity);
		pane_color = mix(pane_color, u_accent_color.rgb, 0.42);
		float is_oculus_core = (1.0 - step(0.052, oculus_r)) * u_equalizer_mode;
		pane_color = mix(pane_color, COL_CYAN, is_oculus_core * (0.55 + 0.45 * u_pulse));
		eq_lit = mix(1.0, 0.36 + 0.72 * bass_col + 0.45 * is_oculus_core, u_equalizer_mode);
	} else {
		// Moldura externa de pedra esculpida da janela rosacea
		pane_color = COL_STONE;
		eq_lit = 0.85;
	}

	// Facetas duras de vidro artesanal (sem ruido borrado)
	float pane_step = 0.86 + 0.14 * step(0.5, fract(sector_pos * 2.0 + floor(r * 6.0) * 0.5));
	pane_color *= pane_step;

	// Onda luminosa sincronizada a batida (contida e cortante)
	float wave_radius = mix(0.14, 0.90, u_beat_phase);
	float wave_dist = (r - wave_radius) * 9.5;
	float beat_wave = exp(-(wave_dist * wave_dist)) * (0.24 + 0.66 * u_pulse);
	float core_glow = exp(-r * 3.8) * (0.28 + 0.78 * u_pulse);

	vec3 lit_glass = pane_color * eq_lit * (0.64 + 0.62 * u_pulse);
	lit_glass += mix(u_accent_color.rgb, COL_CYAN, 0.42) * beat_wave * 0.68;
	lit_glass += mix(COL_CYAN, vec3(1.0), 0.35) * core_glow * 0.52;

	// Aplica chumbo duro nas divisorias e pedra esculpida na moldura externa
	float stone_rim_mask = step(0.91, r) * u_equalizer_mode;
	vec3 stone_blocks = mix(COL_INK, COL_STONE, smoothstep(0.04, 0.10, min(fract(angle_norm * 32.0), 1.0 - fract(angle_norm * 32.0))));
	vec3 glass_with_lead = mix(COL_LEAD, lit_glass, lead_mask);
	vec3 final_rgb = mix(glass_with_lead, stone_blocks, stone_rim_mask);

	// Filete de latao envelhecido na moldura
	float brass_r = mix(0.94, 0.91, u_equalizer_mode);
	float outer_brass = smoothstep(brass_r - 0.014, brass_r, r) * (1.0 - smoothstep(brass_r + 0.008, brass_r + 0.022, r));
	final_rgb = mix(final_rgb, COL_BRASS * (0.85 + 0.45 * u_pulse), outer_brass * 0.88);

	float edge_alpha = 1.0 - smoothstep(0.985, 1.015, r);
	COLOR = vec4(final_rgb, edge_alpha * u_opacity);
}
