shader_type canvas_item;

// Shader PBR + Iluminacao 2.5D estilo Raytracing do Piso Circular de Vitral Gotico.
// 100% compativel com Godot 4.7 GL Compatibility (WebGL2 Single-Thread).
// Recursos:
// - Normais 3D matematicas por material (vidro martelado brilhante, chumbo chanfrado, cantaria fosca, latao)
// - Iluminacao 3D PBR multi-luz (8 pontos de luz: Rosacea, 4 Braseiros, Orfeu, Cristal, Inimigo/Boss)
//   com reflexo especular Fresnel (estilo GGX) deslizando sobre paineis individuais de vidro e latao
// - Sombras analiticas 2.5D de penumbra suave (6 oclusores dinamicos) + luz rebatida (GI) no piso
// - Causticas cromaticas refrativas projetadas da Rosacea sobre os paineis de vitral.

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

// Parametros da Pipeline de Luz & Sombra 2.5D (sincronizados pelo CathedralLightingRig)
uniform float u_lighting_enabled : hint_range(0.0, 1.0) = 1.0;
uniform vec2 u_arena_center = vec2(640.0, 412.0);
uniform float u_arena_radius = 295.0;
uniform float u_y_scale = 0.82;

// Ate 8 fontes de luz 3D: pos = (world_x, world_y, height_z, radius), col = (r, g, b, energy)
uniform vec4 u_light_pos[8];
uniform vec4 u_light_col[8];

// Ate 6 oclusores/emissores de piso: pos = (world_x, world_y, foot_radius, height_z), col = (r, g, b, bounce)
uniform vec4 u_caster_pos[6];
uniform vec4 u_caster_col[6];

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

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = cell_hash(i);
	float b = cell_hash(i + vec2(1.0, 0.0));
	float c = cell_hash(i + vec2(0.0, 1.0));
	float d = cell_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

// Caustica procedural de vidro gotico refratado
float caustic_pattern(vec2 p, float t) {
	float c1 = sin(p.x * 7.2 + t * 0.65 + sin(p.y * 5.8 - t * 0.42));
	float c2 = sin(p.y * 8.1 - t * 0.55 + cos(p.x * 6.4 + t * 0.38));
	float c3 = sin((p.x + p.y) * 5.5 + t * 0.35);
	float v = abs(c1 + c2 * 0.8 + c3 * 0.5) * 0.42;
	return pow(max(1.0 - clamp(v, 0.0, 1.0), 0.0001), 3.6);
}

// Distancia de um ponto a um segmento 2D (para sombra direcional 2.5D com penumbra suave)
float seg_dist_ratio(vec2 pt, vec2 a, vec2 b, out float t_proj) {
	vec2 ab = b - a;
	float len2 = max(dot(ab, ab), 0.0001);
	t_proj = clamp(dot(pt - a, ab) / len2, 0.0, 1.0);
	vec2 closest = a + ab * t_proj;
	return length(pt - closest);
}

void fragment() {
	vec2 p = (UV - vec2(0.5)) * 2.0;
	float r = length(p);
	float angle = (r > 0.0001) ? atan(p.y, p.x) : 0.0;
	float angle_norm = (angle + PI) / TAU;
	vec2 radial_dir = (r > 0.0001) ? (p / r) : vec2(0.0, 1.0);
	vec2 tangent_dir = vec2(-radial_dir.y, radial_dir.x);

	// Posicao exata do pixel no mundo (espaco 2D de tela)
	vec2 world_xy = u_arena_center + vec2(p.x * u_arena_radius, p.y * u_arena_radius * u_y_scale);

	// Borda de cantaria esculpida (0.865..1.0) e mosaico de vitral interno (0.0..0.865)
	float stone_mask = smoothstep(0.862, 0.876, r);
	float sector_count = 16.0;
	float sector_pos = fract(angle_norm * sector_count);
	float sector_id = floor(angle_norm * sector_count);
	float parity = mod(sector_id, 2.0);

	// Curvatura ogival gotica nos aneis
	float ogive = 0.036 * (1.0 - abs(sector_pos * 2.0 - 1.0));
	float r_arch = r - ogive * smoothstep(0.20, 0.82, r);

	// Indice discreto de anel (0..3)
	float ring_id = 0.0;
	float ring_local_r = r / 0.18;
	if (r_arch >= 0.74) {
		ring_id = 3.0;
		ring_local_r = (r_arch - 0.74) / 0.125;
	} else if (r_arch >= 0.47) {
		ring_id = 2.0;
		ring_local_r = (r_arch - 0.47) / 0.27;
	} else if (r >= 0.18) {
		ring_id = 1.0;
		ring_local_r = (r_arch - 0.18) / 0.29;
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

	// Contraste sobrio no centro (Hades)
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

	// Micro-facetas artesanais de vidro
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
	float center_tile = step(ring_id, 0.5) * step(p_ring_id, 0.5);
	float tile_highlight = max(max(exact_tile, center_tile), neighbor_tile * 0.34) * clamp(u_player_glow, 0.0, 1.2);

	// Onda ritmica hard-edge na batida
	float wave_r = mix(0.16, 0.86, u_beat_phase);
	float wave_band = 1.0 - smoothstep(0.008, 0.032, abs(r - wave_r));
	float beat_wave = wave_band * (0.28 + 0.72 * u_pulse) * (1.0 - u_beat_phase * 0.55);

	vec3 lit_glass = pane * (0.44 + 0.28 * u_section_intensity + 0.34 * u_pulse);
	lit_glass += mix(u_accent_color.rgb, COL_CYAN, 0.48) * beat_wave * 0.62;
	lit_glass += mix(COL_CYAN, vec3(0.92, 0.98, 1.0), 0.22) * tile_highlight * 0.42;

	vec3 vitral_rgb = mix(COL_LEAD, lit_glass, lead_mask);

	// Anel externo de cantaria esculpida em blocos com textura mineral
	float block_count = 32.0;
	float block_pos = fract(angle_norm * block_count);
	float block_id = floor(angle_norm * block_count);
	float block_seam = smoothstep(0.04, 0.10, min(block_pos, 1.0 - block_pos));
	float bevel = smoothstep(0.875, 0.905, r) * (1.0 - smoothstep(0.955, 0.985, r));
	float stone_grain = 0.86 + 0.28 * vnoise(p * 34.0);
	float block_shade = (0.85 + 0.22 * cell_hash(vec2(block_id, 9.0))) * mix(1.0, stone_grain, u_lighting_enabled);
	vec3 stone_face = mix(COL_STONE_DARK, COL_STONE_LIT, bevel * (0.65 + 0.35 * sin(angle - 1.2))) * block_shade;
	vec3 stone_rgb = mix(COL_INK, stone_face, block_seam);

	vec3 base_rgb = mix(vitral_rgb, stone_rgb, stone_mask);

	// Filetes duplos de latao envelhecido
	float brass_inner = smoothstep(0.855, 0.864, r) * (1.0 - smoothstep(0.868, 0.878, r));
	float brass_outer = smoothstep(0.972, 0.982, r) * (1.0 - smoothstep(0.988, 0.998, r));
	float brass_mask = max(brass_inner, brass_outer);
	base_rgb = mix(base_rgb, COL_BRASS * (0.82 + 0.48 * u_pulse), brass_mask * 0.92);

	vec3 final_rgb = base_rgb;

	// =========================================================================
	// PIPELINE DE ILUMINACAO 2.5D PBR + SOMBRAS RAYTRACED + CAUSTICAS (WebGL2)
	// =========================================================================
	if (u_lighting_enabled > 0.01) {
		// 1. Construcao da Normal 3D Procedural + Rugosidade por Material
		// Vidro antigo martelado: leve abaulamento por painel + ondulacao sutil (roughness ~0.16)
		float ripple_x = vnoise(p * 19.0 + vec2(sector_id * 1.7, ring_id * 3.1)) - 0.5;
		float ripple_y = vnoise(p * 19.0 + vec2(11.3, sector_id * 2.3)) - 0.5;
		float pane_curve_t = (sector_pos - 0.5) * 0.38;
		float pane_curve_r = (clamp(ring_local_r, 0.0, 1.0) - 0.5) * 0.30;
		vec2 glass_tilt = tangent_dir * pane_curve_t + radial_dir * pane_curve_r + vec2(ripple_x, ripple_y) * 0.24;
		vec3 n_glass = normalize(vec3(glass_tilt.x, glass_tilt.y, 1.0));

		// Chumbo elevado entre paineis (chanfro metalico)
		vec3 n_lead = normalize(vec3(tangent_dir * (sector_pos - 0.5) * 0.55, 0.85));

		// Cantaria esculpida (chanfro radial + ruido de pedra)
		float st_n1 = vnoise(p * 42.0) - 0.5;
		float st_n2 = vnoise(p * 42.0 + vec2(7.4, 3.9)) - 0.5;
		float rim_slope = (r - 0.93) * 6.5;
		vec3 n_stone = normalize(vec3(radial_dir * rim_slope + vec2(st_n1, st_n2) * 0.55, 0.88));

		// Latao escovado (alto brilho especular)
		vec3 n_brass = normalize(vec3(radial_dir * 0.35 + vec2(ripple_x, ripple_y) * 0.12, 0.94));

		vec3 surf_n = mix(n_lead, n_glass, lead_mask);
		surf_n = mix(surf_n, n_stone, stone_mask);
		surf_n = mix(surf_n, n_brass, brass_mask);
		surf_n = normalize(surf_n);

		float glass_area = (1.0 - stone_mask) * lead_mask * (1.0 - brass_mask);
		float roughness = mix(0.52, 0.16, lead_mask);
		roughness = mix(roughness, 0.84, stone_mask);
		roughness = mix(roughness, 0.20, brass_mask);
		float spec_power = mix(84.0, 10.0, roughness);
		float spec_strength = mix(1.05, 0.14, roughness);

		// Vetor de visao 3/4 (camera inclinada olhando para a arena)
		vec3 view_dir = normalize(vec3(0.0, 0.34, 0.94));

		// 2. Sombras Analiticas 2.5D (Raytraced Soft Penumbra) + Luz Rebatida (GI) das Entidades
		float shadow_factor = 1.0;
		vec3 gi_bounce = vec3(0.0);
		vec2 key_xy = u_light_pos[0].xy;
		float key_z = max(u_light_pos[0].z, 80.0);

		for (int c_i = 0; c_i < 6; c_i++) {
			vec4 c_pos = u_caster_pos[c_i];
			if (c_pos.z <= 0.1) {
				continue;
			}
			vec2 foot = c_pos.xy;
			float c_rad = c_pos.z;
			float c_h = c_pos.w;

			// Coordenadas euclidianas no plano do piso (desfazendo compressao Y_SCALE)
			vec2 d_foot = vec2(world_xy.x - foot.x, (world_xy.y - foot.y) / u_y_scale);
			float dist_foot = length(d_foot);

			// Ambient Occlusion de contato firme sob os pes
			float contact_ao = smoothstep(c_rad * 0.25, c_rad * 1.45, dist_foot);
			shadow_factor *= mix(0.32, 1.0, contact_ao);

			// Projecao de sombra longa direcional a partir da Luz Principal (Rosacea)
			vec2 away_key = vec2(foot.x - key_xy.x, (foot.y - key_xy.y) / u_y_scale);
			float away_len = max(length(away_key), 1.0);
			vec2 shadow_dir = away_key / away_len;
			float shadow_len = clamp((c_h / key_z) * away_len * 0.62, c_rad * 1.1, 135.0);

			float t_seg = 0.0;
			float d_seg = seg_dist_ratio(
				vec2(world_xy.x, world_xy.y / u_y_scale),
				vec2(foot.x, foot.y / u_y_scale),
				vec2(foot.x, foot.y / u_y_scale) + shadow_dir * shadow_len,
				t_seg
			);
			// Penumbra fisica: sombra mais nitida perto dos pes e mais aberta/suave na ponta!
			float penumbra_r = mix(c_rad * 0.72, c_rad * 1.65, t_seg);
			float cast_occ = smoothstep(penumbra_r * 0.35, penumbra_r * 1.35, d_seg);
			float fade_tip = mix(0.46, 0.90, t_seg);
			shadow_factor *= mix(fade_tip, 1.0, cast_occ);

			// Luz rebatida (GI) + reflexo de cor da entidade no vidro polido
			vec4 c_col = u_caster_col[c_i];
			if (c_col.a > 0.01) {
				float bounce_falloff = exp(-(dist_foot * dist_foot) / max(c_rad * c_rad * 12.5, 400.0));
				float glossy_boost = 0.45 + 0.95 * glass_area;
				gi_bounce += c_col.rgb * c_col.a * bounce_falloff * glossy_boost * 0.42;
			}
		}

		// 3. Iluminacao 3D PBR de todos os 8 Pontos de Luz da Catedral
		vec3 accum_diffuse = vec3(0.0);
		vec3 accum_spec = vec3(0.0);

		for (int i = 0; i < 8; i++) {
			vec4 lp = u_light_pos[i];
			vec4 lc = u_light_col[i];
			if (lc.a <= 0.001 || lp.w <= 1.0) {
				continue;
			}
			vec3 delta_3d = vec3(lp.x - world_xy.x, (lp.y - world_xy.y) / u_y_scale, lp.z);
			float dist = length(delta_3d);
			vec3 l_dir = delta_3d / max(dist, 0.001);

			// Atenuacao fisica suave (inverso quadratico controlado)
			float norm_d = dist / lp.w;
			float atten = clamp(1.0 - norm_d * norm_d, 0.0, 1.0);
			atten = atten * atten / (1.0 + norm_d * norm_d * 1.35);

			float ndotl = max(dot(surf_n, l_dir), 0.0);
			vec3 half_v = normalize(l_dir + view_dir);
			float ndoth = max(dot(surf_n, half_v), 0.0);
			float fresnel = 0.08 + 0.92 * pow(max(1.0 - max(dot(surf_n, view_dir), 0.0), 0.0001), 3.0);

			float spec = pow(max(ndoth, 0.0001), spec_power) * spec_strength * (0.45 + 0.55 * fresnel);

			// Sombra direcional afeta principalmente a luz principal (indice 0) e parcialmente o ambiente
			float l_shadow = (i == 0) ? shadow_factor : mix(1.0, shadow_factor, 0.35);

			vec3 radiance = lc.rgb * lc.a * atten * l_shadow;
			accum_diffuse += radiance * ndotl;
			accum_spec += radiance * spec;
		}

		// 4. Causticas Cromaticas Refrativas da Rosacea projetadas sobre o vidro
		vec2 caust_uv = p * 1.65 + vec2(0.0, -u_time * 0.08);
		float c_r = caustic_pattern(caust_uv + vec2(0.025, 0.0), u_time);
		float c_g = caustic_pattern(caust_uv, u_time);
		float c_b = caustic_pattern(caust_uv - vec2(0.025, 0.0), u_time);
		vec3 caustics = vec3(c_r, c_g, c_b) * mix(u_accent_color.rgb, COL_CYAN, 0.38);
		// Mais forte na metade superior/central do piso onde os god-rays atingem o vidro
		float rosacea_beam_mask = smoothstep(0.95, -0.35, p.y) * (1.0 - smoothstep(0.55, 0.98, abs(p.x)));
		vec3 caustic_contrib = caustics * glass_area * rosacea_beam_mask * shadow_factor * (0.12 + 0.14 * u_section_intensity + 0.16 * u_pulse);

		// 5. Composicao PBR final com compressao filmica suave (preserva vitral rico mesmo no DROP!)
		vec3 ambient_floor = base_rgb * (0.38 + 0.12 * u_section_intensity) * mix(0.46, 1.0, shadow_factor);
		vec3 pbr_rgb = ambient_floor
			+ base_rgb * accum_diffuse * 0.56
			+ accum_spec * mix(vec3(1.0), COL_BRASS, brass_mask * 0.72) * 0.54
			+ caustic_contrib
			+ gi_bounce * 0.78;

		// Soft-shoulder filmico evita estourar para branco/rosa-chiclete quando varias luzes se somam
		pbr_rgb = pbr_rgb / (vec3(1.0) + pbr_rgb * 0.44);

		// O painel sob os pes do Orfeu e a onda ritmica mantem emissao prismatica limpa
		pbr_rgb += mix(COL_CYAN, vec3(0.95, 0.99, 1.0), 0.25) * tile_highlight * 0.26 * glass_area;
		pbr_rgb += mix(u_accent_color.rgb, COL_CYAN, 0.45) * beat_wave * 0.30 * glass_area;

		final_rgb = mix(base_rgb, pbr_rgb, u_lighting_enabled);
	}

	float edge_alpha = 1.0 - smoothstep(0.992, 1.012, r);
	COLOR = vec4(final_rgb, edge_alpha);
}
