shader_type canvas_item;

// Shader procedural de Vitral Gotico Luminoso — 100% compativel com WebGL2 (GL Compatibility).
// Paleta oficial RESONANTIA (docs/BLUEPRINT.md):
//   Chumbo:    #12121A | Ametista: #A855F7 / #7C3AED | Ciano: #00E5FF
//   Esmeralda: #10B981 | Rubi:     #F43F5E           | Ambar: #F59E0B | Latão: #D9A441

uniform float u_pulse : hint_range(0.0, 1.5) = 0.0;
uniform float u_beat_phase : hint_range(0.0, 1.0) = 0.0;
uniform float u_bass : hint_range(0.0, 1.0) = 0.4;
uniform float u_mid : hint_range(0.0, 1.0) = 0.3;
uniform float u_high : hint_range(0.0, 1.0) = 0.25;
uniform float u_time = 0.0;
uniform float u_opacity : hint_range(0.0, 1.0) = 1.0;
uniform vec4 u_accent_color : source_color = vec4(0.659, 0.333, 0.969, 1.0);

const vec3 COL_LEAD = vec3(0.071, 0.071, 0.102);
const vec3 COL_VIOLET = vec3(0.486, 0.227, 0.929);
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

	// 16 setores radiais de rosacea gotica com leve curvatura ogival
	float sector_count = 16.0;
	float sector_pos = fract(angle_norm * sector_count);
	float sector_id = floor(angle_norm * sector_count);
	float petal_arch = 0.045 * sin(sector_pos * PI);

	// Divisoria radial de chumbo
	float spoke_dist = min(sector_pos, 1.0 - sector_pos) * max(r, 0.22);
	float spoke_mask = smoothstep(0.011, 0.024, spoke_dist);

	// Aneis concentricos com arcos pontiagudos goticos
	float r_arch = r - petal_arch * smoothstep(0.25, 0.85, r);
	float ring1 = smoothstep(0.014, 0.028, abs(r_arch - 0.22));
	float ring2 = smoothstep(0.014, 0.028, abs(r_arch - 0.48));
	float ring3 = smoothstep(0.015, 0.030, abs(r_arch - 0.74));
	float ring4 = smoothstep(0.014, 0.026, abs(r - 0.94));
	float lead_mask = min(spoke_mask, min(min(ring1, ring2), min(ring3, ring4)));

	// Selecao de cor de vidro por anel e paridade do setor (mapeado as bandas PyTorch)
	float parity = mod(sector_id, 2.0);
	vec3 glass_base = mix(COL_VIOLET, COL_AMETHYST, parity);
	vec3 mid_tint = mix(glass_base, COL_EMERALD, u_mid * (0.45 + 0.35 * (1.0 - parity)));
	vec3 bass_tint = mix(COL_RUBY, COL_AMBER, 0.35 + 0.35 * sin(angle * 4.0 + u_time));

	vec3 pane_color = glass_base;
	if (r < 0.22) {
		// Nucleo prismatico ciano/ametista
		pane_color = mix(COL_AMETHYST, COL_CYAN, 0.55 + 0.45 * u_high);
	} else if (r_arch < 0.48) {
		pane_color = mix(mid_tint, u_accent_color.rgb, 0.32);
	} else if (r_arch < 0.74) {
		pane_color = mix(mid_tint, bass_tint, clamp(u_bass * 0.75, 0.0, 0.85));
	} else {
		pane_color = mix(COL_VIOLET, u_accent_color.rgb, 0.45 + 0.35 * parity);
	}

	// Facetas luminosas internas e variacao de vidro texturizado
	float facet = 0.84 + 0.16 * sin(sector_pos * PI) * cos((r * 9.0) - u_time * 0.8);
	pane_color *= facet;

	// Onda luminosa expandindo do centro sincronizada a batida (sem pow com base negativa em WebGL2)
	float wave_radius = mix(0.12, 0.96, u_beat_phase);
	float wave_dist = (r - wave_radius) * 7.5;
	float beat_wave = exp(-(wave_dist * wave_dist)) * (0.28 + 0.72 * u_pulse);
	float core_glow = exp(-r * 3.4) * (0.35 + 0.95 * u_pulse);

	vec3 lit_glass = pane_color * (0.68 + 0.75 * u_pulse);
	lit_glass += mix(u_accent_color.rgb, COL_CYAN, 0.45) * beat_wave * 0.85;
	lit_glass += mix(COL_CYAN, vec3(1.0), 0.35) * core_glow * 0.65;

	// Aplica chumbo nas divisorias e filete de latao na borda externa
	vec3 final_rgb = mix(COL_LEAD, lit_glass, lead_mask);
	float outer_brass = smoothstep(0.92, 0.955, r) * (1.0 - smoothstep(0.965, 1.0, r));
	final_rgb = mix(final_rgb, COL_BRASS * (0.85 + 0.5 * u_pulse), outer_brass * 0.85);

	float edge_alpha = 1.0 - smoothstep(0.985, 1.02, r);
	COLOR = vec4(final_rgb, edge_alpha * u_opacity);
}
